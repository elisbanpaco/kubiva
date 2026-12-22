import base64
import os
from threading import Lock

import cv2
import numpy as np


class Rostro:
    def __init__(self):
        self.control = Lock()
        self.detector = None
        self.reconocedor = None

    def _detectar_rostro(self, imagen: np.ndarray) -> tuple[np.ndarray, np.ndarray | None]:
        """Detecta rostros con YuNet a escala óptima (<= 640px) y reescala landmarks a la imagen original.
        Si no detecta nada, prueba rotaciones 90/270 por posibles fotos móviles con orientación EXIF sin aplicar."""
        rotaciones = [
            (imagen, None),
            (cv2.rotate(imagen, cv2.ROTATE_90_CLOCKWISE), "90cw"),
            (cv2.rotate(imagen, cv2.ROTATE_90_COUNTERCLOCKWISE), "90ccw"),
        ]
        for img_actual, _ in rotaciones:
            escala = min(1.0, 640.0 / max(img_actual.shape[:2]))
            img_det = (
                cv2.resize(img_actual, None, fx=escala, fy=escala, interpolation=cv2.INTER_AREA)
                if escala < 1.0
                else img_actual
            )
            self.detector.setInputSize((img_det.shape[1], img_det.shape[0]))
            _, caras = self.detector.detect(img_det)
            if caras is not None and len(caras) > 0:
                # Reescalar bounding box y los 5 landmarks (indices 0..13) a la imagen de alta resolución.
                escaladas = caras.copy()
                if escala < 1.0:
                    inv = 1.0 / escala
                    escaladas[:, :14] *= inv
                return img_actual, escaladas
        return imagen, None

    def extraer(self, foto: str, referencia: list[float] | None):
        with self.control:
            if self.detector is None:
                yunet, sface = os.getenv("ROSTRO_YUNET"), os.getenv("ROSTRO_SFACE")
                if not yunet or not sface:
                    raise ValueError("Configure modelos locales YuNet y SFace antes de verificar rostros.")
                try:
                    # Umbral 0.72 permite detectar selfies cercanos y con lentes con alta fiabilidad.
                    detector = cv2.FaceDetectorYN.create(yunet, "", (320, 320), 0.72)
                    reconocedor = cv2.FaceRecognizerSF.create(sface, "")
                except cv2.error as error:
                    raise ValueError("No se pudieron cargar los modelos faciales configurados.") from error
                self.detector, self.reconocedor = detector, reconocedor
            try:
                datos = base64.b64decode(foto, validate=True)
                if len(datos) > 2_000_000:
                    raise ValueError("Fotografía demasiado grande.")
                imagen = cv2.imdecode(np.frombuffer(datos, dtype=np.uint8), cv2.IMREAD_COLOR)
            except Exception as error:
                raise ValueError("Fotografía inválida.") from error
            if imagen is None or imagen.shape[0] * imagen.shape[1] > 16_000_000:
                raise ValueError("Fotografía no válida o demasiado grande.")
            escala = min(1.0, 1280.0 / max(imagen.shape[:2]))
            if escala < 1.0:
                imagen = cv2.resize(imagen, None, fx=escala, fy=escala, interpolation=cv2.INTER_AREA)

            imagen, caras = self._detectar_rostro(imagen)
            if caras is None or len(caras) == 0:
                raise ValueError("No se detectó ningún rostro. Aléjate ligeramente (30–40 cm) y centra tu cara.")
            if len(caras) > 1:
                raise ValueError("Se detectó más de una persona. Asegúrate de estar solo frente a la cámara.")

            cara = caras[0]
            calidad = self._validar_calidad(imagen, cara)

            alineada = self.reconocedor.alignCrop(imagen, cara)
            descriptor = self.reconocedor.feature(alineada).reshape(-1)
            if referencia is None:
                return {"descriptor": descriptor.tolist(), "modelo": "sface", "calidad": calidad}
            vector = np.asarray(referencia, dtype=np.float32)
            if vector.shape != descriptor.shape or not np.isfinite(vector).all():
                raise ValueError("Referencia facial incompatible; vuelva a enrolar.")
            puntuacion = float(self.reconocedor.match(descriptor[None], vector[None], cv2.FaceRecognizerSF_FR_COSINE))
            return {
                "coincide": puntuacion >= .363,
                "puntuacion": round(puntuacion, 4),
                "modelo": "sface",
                "calidad": calidad,
                "limitacion": "Verificación 1:1 con controles de calidad geométrica y nitidez; uso supervisado.",
            }

    @staticmethod
    def _validar_calidad(imagen: np.ndarray, cara: np.ndarray) -> dict:
        alto_img, ancho_img = imagen.shape[:2]
        x, y, w, h = float(cara[0]), float(cara[1]), float(cara[2]), float(cara[3])
        confianza = float(cara[14]) if len(cara) > 14 else 1.0

        if confianza < 0.75:
            raise ValueError("Rostro poco claro. Mejora la iluminación y mira directo a la cámara.")

        if w < 60 or h < 60 or min(w / ancho_img, h / alto_img) < 0.10:
            raise ValueError("Acércate un poco más a la cámara para verificar tu rostro.")

        # Permitir selfies cercanos mientras el rostro no salga gravemente cortado.
        if x < -w * 0.15 or y < -h * 0.15 or (x + w) > ancho_img + w * 0.15 or (y + h) > alto_img + h * 0.15:
            raise ValueError("Tu rostro quedó cortado en el borde. Aléjate ligeramente y céntralo.")

        # Landmarks YuNet: ojo derecho (4,5), ojo izquierdo (6,7), nariz (8,9).
        oj_der_x, oj_der_y = float(cara[4]), float(cara[5])
        oj_izq_x, oj_izq_y = float(cara[6]), float(cara[7])
        nariz_x = float(cara[8])
        dist_ojos = abs(oj_izq_x - oj_der_x)
        if dist_ojos < 16:
            raise ValueError("Acércate un poco más y mira de frente a la cámara.")

        inclinacion = abs(oj_izq_y - oj_der_y) / dist_ojos
        if inclinacion > 0.35:
            raise ValueError("Mantén la cabeza recta frente a la cámara.")

        izq_ojo = min(oj_der_x, oj_izq_x)
        der_ojo = max(oj_der_x, oj_izq_x)
        posicion_nariz = (nariz_x - izq_ojo) / max(1.0, der_ojo - izq_ojo)
        if posicion_nariz < 0.15 or posicion_nariz > 0.85:
            raise ValueError("Mira de frente a la cámara sin girar demasiado el rostro.")

        x0, y0 = max(0, int(x)), max(0, int(y))
        x1, y1 = min(ancho_img, int(x + w)), min(alto_img, int(y + h))
        recorte = imagen[y0:y1, x0:x1]
        gris = cv2.cvtColor(recorte, cv2.COLOR_BGR2GRAY)
        brillo = float(np.mean(gris))
        contraste = float(np.std(gris))
        nitidez = float(cv2.Laplacian(gris, cv2.CV_64F).var())

        if brillo < 35:
            raise ValueError("Hay poca luz. Busca un lugar más iluminado e inténtalo de nuevo.")
        if brillo > 242:
            raise ValueError("Hay demasiada luz o reflejo sobre tu rostro. Evita contraluz directa.")
        if contraste < 14:
            raise ValueError("La imagen tiene muy poco contraste. Evita reflejos o fotos de pantalla.")
        if nitidez < 15:
            raise ValueError("La foto salió borrosa. Mantén el celular firme un segundo al capturar.")

        return {
            "confianza": round(confianza, 3),
            "brillo": round(brillo, 1),
            "nitidez": round(nitidez, 1),
        }
