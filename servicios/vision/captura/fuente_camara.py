from datetime import datetime, timezone
from pathlib import Path
from threading import Condition, Event, Lock, Thread
from time import monotonic
import re

import cv2

from configuracion import Configuracion


def listar_camaras() -> list[dict]:
    """Lista cámaras locales disponibles sin interrumpir capturas activas."""
    encontradas: list[dict] = []
    v4l = Path("/sys/class/video4linux")
    if v4l.is_dir():
        def _orden(p: Path):
            m = re.search(r"(\d+)$", p.name)
            return int(m.group(1)) if m else 999

        for nodo in sorted(v4l.glob("video*"), key=_orden):
            # En Linux cada cámara suele crear 2 nodos: index 0 es video real, index 1 es metadata.
            idx_archivo = nodo / "index"
            if idx_archivo.is_file():
                try:
                    if idx_archivo.read_text(encoding="utf-8").strip() != "0":
                        continue
                except OSError:
                    pass
            dev = f"/dev/{nodo.name}"
            nombre = nodo.name
            nombre_archivo = nodo / "name"
            if nombre_archivo.is_file():
                try:
                    texto = nombre_archivo.read_text(encoding="utf-8").strip()
                    if texto:
                        nombre = texto
                except OSError:
                    pass
            encontradas.append({"id": dev, "nombre": f"{nombre} ({dev})"})
    if not encontradas:
        for i in range(4):
            encontradas.append({"id": str(i), "nombre": f"Cámara {i}"})
    return encontradas


class FuenteCamara:
    """Un único hilo posee la captura; los consumidores reciben el último frame."""

    def __init__(self, configuracion: Configuracion):
        self.configuracion = configuracion
        self.condicion = Condition()
        self.ciclo = Lock()
        self.detener_evento = Event()
        self.hilo: Thread | None = None
        self.ultimo = None
        self.secuencia = 0
        self.fuente_actual: str = configuracion.fuente
        self.error: str | None = None

    def iniciar(self, fuente: str | None = None):
        with self.ciclo:
            if self.hilo and self.hilo.is_alive():
                raise ValueError("La cámara ya está ocupada.")
            self.detener_evento.clear()
            elegida = (fuente or "").strip() or self.configuracion.fuente
            if not self.configuracion.es_demo and not (elegida.isdecimal() or re.fullmatch(r"/dev/video[0-9]+", elegida)):
                raise ValueError("Fuente de cámara no válida.")
            with self.condicion:
                self.ultimo = None
                self.error = None
                self.fuente_actual = elegida
            self.hilo = Thread(target=self._capturar, args=(elegida,), name="captura-unica", daemon=True)
            self.hilo.start()

    def detener(self):
        with self.ciclo:
            self.detener_evento.set()
            if self.hilo:
                self.hilo.join(timeout=5)
                if self.hilo.is_alive():
                    raise ValueError("La cámara no respondió al cierre; no se abrirá otra captura.")
            with self.condicion:
                self.ultimo = None
                self.condicion.notify_all()

    def obtener(self, posterior_a: int = -1, espera: float = 0):
        with self.condicion:
            self.condicion.wait_for(lambda: self.error or
                (self.ultimo is not None and self.secuencia > posterior_a) or self.detener_evento.is_set(), timeout=espera)
            if self.ultimo is None or self.secuencia <= posterior_a:
                return None
            imagen, instante, reloj = self.ultimo
            return self.secuencia, imagen.copy(), instante, reloj

    def estado(self):
        with self.condicion:
            return {"activa": bool(self.hilo and self.hilo.is_alive()), "error": self.error,
                    "secuencia": self.secuencia, "fuente": self.fuente_actual, "esDemo": self.configuracion.es_demo,
                    "antiguedadSegundos": None if self.ultimo is None else round(monotonic() - self.ultimo[2], 2)}

    def _capturar(self, fuente_solicitada: str):
        camara = None
        try:
            backends = {"auto": cv2.CAP_ANY, "v4l2": cv2.CAP_V4L2,
                        "msmf": cv2.CAP_MSMF, "dshow": cv2.CAP_DSHOW}
            if self.configuracion.backend not in backends:
                raise ValueError("Backend no válido: usar auto, v4l2, msmf o dshow.")
            fuente = int(fuente_solicitada) if fuente_solicitada.isdecimal() else fuente_solicitada
            camara = cv2.VideoCapture(fuente, backends[self.configuracion.backend])
            if not camara.isOpened():
                raise ValueError("No se pudo abrir la fuente. Revise conexión, índice, backend y permisos.")
            if not self.configuracion.es_demo:
                # Forzar MJPG en webcams USB evita caer en YUYV sin comprimir (5-10 FPS en V4L2).
                camara.set(cv2.CAP_PROP_FOURCC, cv2.VideoWriter_fourcc(*"MJPG"))
                camara.set(cv2.CAP_PROP_FRAME_WIDTH, self.configuracion.ancho)
                camara.set(cv2.CAP_PROP_FRAME_HEIGHT, self.configuracion.alto)
                camara.set(cv2.CAP_PROP_FPS, 30)
                camara.set(cv2.CAP_PROP_BUFFERSIZE, 1)
            fps = camara.get(cv2.CAP_PROP_FPS)
            pausa = 1 / fps if self.configuracion.es_demo and 0 < fps <= 240 else 1 / 30
            while not self.detener_evento.is_set():
                correcto, imagen = camara.read()
                if not correcto or imagen is None or imagen.size == 0:
                    raise ValueError("No hay fotogramas nuevos; fuente desconectada o video terminado.")
                with self.condicion:
                    self.secuencia += 1
                    self.ultimo = imagen, datetime.now(timezone.utc).isoformat(), monotonic()
                    self.condicion.notify_all()
                if self.configuracion.es_demo:
                    self.detener_evento.wait(pausa)
        except (ValueError, cv2.error):
            with self.condicion:
                self.error = "Captura no disponible. Revise dispositivo, backend, permisos o fin del video demo."
                self.ultimo = None
                self.condicion.notify_all()
        finally:
            if camara is not None:
                camara.release()
