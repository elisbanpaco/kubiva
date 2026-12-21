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

    def extraer(self, foto: str, referencia: list[float] | None):
        with self.control:
            if self.detector is None:
                yunet, sface = os.getenv("ROSTRO_YUNET"), os.getenv("ROSTRO_SFACE")
                if not yunet or not sface:
                    raise ValueError("Configure modelos locales YuNet y SFace antes de verificar rostros.")
                try:
                    detector = cv2.FaceDetectorYN.create(yunet, "", (320, 320), .9)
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
            escala = min(1., 1280 / max(imagen.shape[:2]))
            if escala < 1:
                imagen = cv2.resize(imagen, None, fx=escala, fy=escala)
            self.detector.setInputSize((imagen.shape[1], imagen.shape[0]))
            _, caras = self.detector.detect(imagen)
            if caras is None or len(caras) != 1:
                raise ValueError("Se requiere exactamente un rostro visible.")
            alineada = self.reconocedor.alignCrop(imagen, caras[0])
            descriptor = self.reconocedor.feature(alineada).reshape(-1)
            if referencia is None:
                return {"descriptor": descriptor.tolist(), "modelo": "sface"}
            vector = np.asarray(referencia, dtype=np.float32)
            if vector.shape != descriptor.shape or not np.isfinite(vector).all():
                raise ValueError("Referencia facial incompatible; vuelva a enrolar.")
            puntuacion = float(self.reconocedor.match(descriptor[None], vector[None], cv2.FaceRecognizerSF_FR_COSINE))
            return {"coincide": puntuacion >= .363, "puntuacion": puntuacion, "modelo": "sface",
                    "limitacion": "Verificación 1:1 sin prueba de vida; requiere supervisión en este MVP."}
