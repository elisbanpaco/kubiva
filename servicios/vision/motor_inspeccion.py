from threading import Event, Lock, Thread
from time import monotonic
from uuid import uuid4

import cv2
import base64

from captura.fuente_camara import FuenteCamara
from configuracion import Configuracion
from deteccion.detector_objetos import DetectorObjetos
from deteccion.escena_estable import EscenaEstable
from deteccion.cruce_linea import CruceLinea
from deteccion.tracker_objetos import TrackerObjetos
from deteccion.tracking_personal import TrackerPersonal


class MotorInspeccion:
    def __init__(
        self,
        configuracion: Configuracion,
        detector: DetectorObjetos | None = None,
        lock_detector: Lock | None = None,
        fps_inferencia: float | None = None,
    ):
        self.configuracion = configuracion
        self.camara = FuenteCamara(configuracion)
        self.lock_detector = lock_detector or Lock()
        self.fps_inferencia = fps_inferencia or configuracion.fps_inferencia
        if detector is not None:
            self.detector = detector
            self.error_modelo = None
        else:
            self.detector = None
            self.error_modelo = "Modelo ONNX no configurado; reconocimiento pendiente."
            if configuracion.manifiesto:
                self.detector = DetectorObjetos(configuracion.manifiesto, configuracion.hilos)
                self.error_modelo = None
        self.control = Lock()
        self.datos = Lock()
        self.parar = Event()
        self.hilo = None
        self.sesion = None
        self.contexto = None
        self.roi = [0., 0., 1., 1.]
        self.resultado = None
        self.imagen_resultado = None
        self.tracker_personal: TrackerPersonal | None = None
        self.error = None

    def iniciar(self, roi: list[float], contexto: dict, fuente: str | None = None):
        with self.control:
            if self.hilo and self.hilo.is_alive():
                raise ValueError("La estación está en uso. Deténgala antes de cambiar de pedido o región.")
            with self.datos:
                self._verificar_organizacion(contexto["organizacionId"])
                self.sesion = str(uuid4())
                self.contexto = contexto
                self.roi = list(roi)
                self.resultado = None
                self.imagen_resultado = None
                self.tracker_personal = (
                    TrackerPersonal(zonas=contexto.get("zonas", []))
                    if contexto.get("modo") == "personal"
                    else None
                )
                self.error = None
                self.camara.iniciar(fuente)
            self.parar.clear()
            self.hilo = Thread(target=self._inferir, daemon=True, name="inferencia-cpu")
            self.hilo.start()
        return self.estado(contexto["organizacionId"])

    def detener(self, organizacion_id: str | None = None):
        with self.control:
            with self.datos:
                if organizacion_id is not None:
                    self._verificar_organizacion(organizacion_id)
            self.parar.set()
            if self.hilo:
                self.hilo.join(timeout=10)
                if self.hilo.is_alive():
                    raise ValueError("La inferencia no respondió. La estación sigue ocupada.")
            self.camara.detener()
            with self.datos:
                self.resultado = None
                self.tracker_personal = None
                self.sesion = None
                self.contexto = None

    def verificar_organizacion(self, organizacion_id: str):
        with self.datos:
            self._verificar_organizacion(organizacion_id)

    def _verificar_organizacion(self, organizacion_id: str):
        if self.contexto and self.contexto["organizacionId"] != organizacion_id:
            raise ValueError("La estación está reservada por otra organización.")

    def estado(self, organizacion_id: str):
        with self.datos:
            self._verificar_organizacion(organizacion_id)
            return {"camara": self.camara.estado(), "sesionId": self.sesion, "contexto": self.contexto, "roi": self.roi,
                "modelo": None if self.detector is None else {
                    "version": self.detector.modelo.version, "clases": self.detector.modelo.clases,
                    "proveedor": "CPUExecutionProvider"},
                "bloqueoModelo": self.error_modelo, "error": self.error, "esDemo": self.configuracion.es_demo}

    def observacion(self, organizacion_id: str):
        with self.datos:
            self._verificar_organizacion(organizacion_id)
            if self.resultado is None or monotonic() - self.resultado[1] > 2:
                raise ValueError(self.error or self.error_modelo or "No hay observación reciente.")
            return self.resultado[0]

    @staticmethod
    def _codificar_jpeg(imagen, calidad: int = 75) -> bytes:
        escala = min(1., 960 / imagen.shape[1], 720 / imagen.shape[0])
        if escala < 1:
            imagen = cv2.resize(imagen, (int(imagen.shape[1] * escala), int(imagen.shape[0] * escala)))
        correcto, jpg = cv2.imencode(".jpg", imagen, [cv2.IMWRITE_JPEG_QUALITY, calidad])
        if not correcto or jpg.nbytes > 1_000_000:
            raise ValueError("No se pudo codificar la previsualización dentro del límite.")
        return jpg.tobytes()

    def fotograma(self, organizacion_id: str):
        with self.datos:
            self._verificar_organizacion(organizacion_id)
            ultimo = self.camara.obtener()
        if ultimo is None or monotonic() - ultimo[3] > 2:
            raise ValueError("No hay imagen reciente de la cámara.")
        return self._codificar_jpeg(ultimo[1], calidad=75)

    def reiniciar_personal(self, organizacion_id: str):
        with self.datos:
            self._verificar_organizacion(organizacion_id)
            if self.tracker_personal is None:
                raise ValueError("El modo de tracking de personal no está activo.")
            self.tracker_personal.reiniciar()

    def actualizar_zonas_personal(self, organizacion_id: str, zonas: list[dict]):
        with self.datos:
            self._verificar_organizacion(organizacion_id)
            if self.tracker_personal is None:
                raise ValueError("El modo de tracking de personal no está activo.")
            self.tracker_personal.actualizar_zonas(zonas)
            if self.contexto is not None:
                self.contexto["zonas"] = zonas

    def generar_mjpeg(self, organizacion_id: str, fps_objetivo: float = 20.0, vista: str = "ambos"):
        """Stream MJPEG en vivo sincronizado con la cámara para evitar polling lento en la web."""
        self.verificar_organizacion(organizacion_id)
        secuencia = -1
        intervalo = 1.0 / max(1.0, fps_objetivo)
        while not self.parar.is_set():
            inicio = monotonic()
            ultimo = self.camara.obtener(secuencia, espera=0.5)
            if ultimo is None:
                if not self.camara.estado()["activa"]:
                    break
                continue
            secuencia, imagen, _, _ = ultimo
            tracker = self.tracker_personal
            if tracker is not None:
                imagen = tracker.renderizar(imagen, vista=vista)
            try:
                jpg = self._codificar_jpeg(imagen, calidad=70)
            except ValueError:
                continue
            yield (
                b"--frame\r\n"
                b"Content-Type: image/jpeg\r\n"
                b"Content-Length: " + str(len(jpg)).encode("ascii") + b"\r\n\r\n"
                + jpg + b"\r\n"
            )
            espera = intervalo - (monotonic() - inicio)
            if espera > 0:
                self.parar.wait(espera)

    def evidencia(self, organizacion_id: str):
        with self.datos:
            self._verificar_organizacion(organizacion_id)
            if self.resultado is None or monotonic() - self.resultado[1] > 2 or self.imagen_resultado is None:
                raise ValueError("No hay evidencia reciente. Mantenga la escena visible.")
            observacion = self.resultado[0]
            imagen = self.imagen_resultado
        jpg = self._codificar_jpeg(imagen, calidad=78)
        return {"observacion": observacion, "fotoBase64": base64.b64encode(jpg).decode("ascii")}

    def _inferir(self):
        secuencia = -1
        escena = EscenaEstable()
        tracker_objetos = TrackerObjetos()
        cruce = CruceLinea(self.contexto.get("linea", .5))
        while not self.parar.is_set():
            inicio = monotonic()
            ultimo = self.camara.obtener(secuencia, espera=1)
            if ultimo is None:
                if self.camara.estado()["error"]:
                    with self.datos:
                        self.resultado = None
                    return
                continue
            secuencia, imagen, instante, reloj = ultimo
            if self.detector is not None:
                try:
                    with self.lock_detector:
                        detecciones = self.detector.detectar(imagen)
                    if self.tracker_personal is not None:
                        resultado = self.tracker_personal.observar(detecciones, reloj)
                    else:
                        detecciones_seguidas, en_seguimiento = tracker_objetos.actualizar(detecciones, self.roi, reloj)
                        resultado = escena.observar(secuencia, reloj, detecciones_seguidas, self.roi)
                        resultado["enSeguimiento"] = en_seguimiento
                        if self.contexto.get("modo") == "carga":
                            resultado.update(cruce.observar(resultado["detecciones"], self.contexto["claseCarga"], reloj))
                    duracion = monotonic() - inicio
                    # Un procesamiento atrasado nunca se publica como escena estable actual.
                    if monotonic() - reloj > 2:
                        resultado["estable"] = False
                        resultado["motivoPendiente"] = "Inferencia atrasada; reduzca resolución o frecuencia."
                    resultado.update({"id": str(uuid4()), "sesionId": self.sesion,
                        **self.contexto,
                        "secuencia": secuencia, "instanteUtc": instante, "esDemo": self.configuracion.es_demo,
                        "versionModelo": self.detector.modelo.version, "inferenciaMs": round(duracion * 1000, 1)})
                    with self.datos:
                        # Guardar el frame en memoria y comprimir JPEG solo cuando se solicite /evidencia.
                        self.imagen_resultado = imagen
                        self.resultado = resultado, reloj
                except Exception:
                    with self.datos:
                        self.error = "Falló la inferencia. Revise contrato y archivo ONNX antes de reanudar."
                        self.resultado = None
                    return
            self.parar.wait(max(0, 1 / self.fps_inferencia - (monotonic() - inicio)))
