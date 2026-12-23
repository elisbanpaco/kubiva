import os
import re
from pathlib import Path

from pydantic import BaseModel, ConfigDict, Field, model_validator


class Configuracion(BaseModel):
    model_config = ConfigDict(hide_input_in_errors=True)
    secreto: str = Field(min_length=32)
    fuente: str = "0"
    backend: str = "auto"
    es_demo: bool = False
    ancho: int = Field(default=1280, ge=320, le=3840)
    alto: int = Field(default=720, ge=240, le=2160)
    fps_inferencia: float = Field(default=6, ge=0.2, le=20)
    hilos: int = Field(default=4, ge=1, le=16)
    manifiesto: Path | None = None

    @model_validator(mode="after")
    def validar_fuente(self):
        if self.backend not in {"auto", "v4l2", "msmf", "dshow"}:
            raise ValueError("Backend de captura no admitido.")
        if not self.es_demo and not (self.fuente.isdecimal() or re.fullmatch(r"/dev/video[0-9]+", self.fuente)):
            raise ValueError("Una operación real requiere una cámara USB local; marque los archivos de video como demo.")
        return self

    @classmethod
    def desde_entorno(cls):
        hilos_defecto = str(max(2, min(4, os.cpu_count() or 4)))
        return cls(
            secreto=os.environ.get("VISION_SECRETO", ""),
            fuente=os.environ.get("VISION_FUENTE", "0"),
            backend=os.environ.get("VISION_BACKEND", "auto").lower(),
            es_demo=os.environ.get("VISION_DEMO", "false").lower() == "true",
            ancho=os.environ.get("VISION_ANCHO", "1280"),
            alto=os.environ.get("VISION_ALTO", "720"),
            fps_inferencia=os.environ.get("VISION_FPS", "6"),
            hilos=os.environ.get("VISION_HILOS", hilos_defecto),
            manifiesto=os.environ.get("VISION_MANIFIESTO") or None,
        )
