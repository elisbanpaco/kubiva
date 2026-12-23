import hashlib
import json
from pathlib import Path

import cv2
import numpy as np
import onnxruntime as ort
from pydantic import BaseModel, Field, model_validator


class ManifiestoModelo(BaseModel):
    version: str = Field(min_length=1, max_length=100)
    archivo: str
    sha256: str = Field(pattern=r"^[0-9a-f]{64}$")
    arquitectura: str = "yolox"
    entrada: int = Field(default=416, ge=256, le=1280, multiple_of=32)
    salida_decodificada: bool = False
    clases: list[str] = Field(min_length=1, max_length=100)
    licencia_codigo: str = Field(min_length=1)
    licencia_pesos: str = Field(min_length=1)
    procedencia_pesos: str = Field(min_length=1)
    dataset: str = Field(min_length=1)
    umbral: float = Field(default=0.5, ge=0.1, le=0.95)
    nms: float = Field(default=0.45, ge=0.1, le=0.9)

    @model_validator(mode="after")
    def validar(self):
        if self.arquitectura != "yolox":
            raise ValueError("Solo se admite el contrato YOLOX en esta versión.")
        if len(self.clases) != len(set(self.clases)) or any(not x.strip() for x in self.clases):
            raise ValueError("Las clases deben ser únicas y no vacías.")
        metadatos = [self.version, self.licencia_codigo, self.licencia_pesos, self.procedencia_pesos, self.dataset, *self.clases]
        if any(any(marca in valor.upper() for marca in ("REEMPLAZAR", "VERIFICAR", "URL-O-REGISTRO", "VERSION-Y-PROCEDENCIA"))
               for valor in metadatos):
            raise ValueError("Complete y revise procedencia, clases y licencias antes de cargar el modelo.")
        return self


class DetectorObjetos:
    """YOLOX oficial: BGR float32 NCHW sin normalizar y padding 114 arriba/izquierda."""

    def __init__(self, ruta: Path, hilos: int):
        self.modelo = ManifiestoModelo.model_validate(json.loads(ruta.read_text(encoding="utf-8")))
        archivo = (ruta.parent / self.modelo.archivo).resolve()
        with archivo.open("rb") as pesos:
            if hashlib.file_digest(pesos, "sha256").hexdigest() != self.modelo.sha256:
                raise ValueError("El archivo ONNX no coincide con el manifiesto.")
        opciones = ort.SessionOptions()
        opciones.intra_op_num_threads = hilos
        opciones.inter_op_num_threads = 1
        self.sesion = ort.InferenceSession(str(archivo), sess_options=opciones, providers=["CPUExecutionProvider"])
        entradas = self.sesion.get_inputs()
        if len(entradas) != 1 or entradas[0].type != "tensor(float)":
            raise ValueError("Se requiere una entrada float32 YOLOX.")
        self.entrada = entradas[0].name
        self.tamano = self.modelo.entrada
        for actual, esperado in zip(entradas[0].shape, [1, 3, self.tamano, self.tamano], strict=True):
            if isinstance(actual, int) and actual != esperado:
                raise ValueError("La resolución/tipo de entrada no coincide con el manifiesto.")
        rejillas, escalas = [], []
        for paso in (8, 16, 32):
            lado = self.tamano // paso
            y, x = np.indices((lado, lado))
            rejillas.append(np.column_stack((x.ravel(), y.ravel())))
            escalas.extend([paso] * (lado * lado))
        self.rejilla = np.concatenate(rejillas)
        self.escalas = np.asarray(escalas, dtype=np.float32)[:, None]
        self._clahe = cv2.createCLAHE(clipLimit=2.0, tileGridSize=(8, 8))

    def _compensar_iluminacion(self, imagen: np.ndarray) -> np.ndarray:
        """Mejora contraste local con CLAHE solo en escenas oscuras o con poca dinámica lumínica."""
        gris = cv2.cvtColor(imagen, cv2.COLOR_BGR2GRAY)
        media, desv = float(gris.mean()), float(gris.std())
        if 85.0 <= media <= 205.0 and desv >= 38.0:
            return imagen
        lab = cv2.cvtColor(imagen, cv2.COLOR_BGR2LAB)
        l, a, b = cv2.split(lab)
        lab_mejorado = cv2.merge((self._clahe.apply(l), a, b))
        return cv2.cvtColor(lab_mejorado, cv2.COLOR_LAB2BGR)

    def detectar(self, imagen: np.ndarray) -> list[dict]:
        alto, ancho = imagen.shape[:2]
        escala = min(self.tamano / alto, self.tamano / ancho)
        redimensionada = cv2.resize(imagen, (max(1, int(ancho * escala)), max(1, int(alto * escala))))
        # Compensar iluminación sobre la imagen ya reducida (~3x más rápido que a 720p).
        redimensionada = self._compensar_iluminacion(redimensionada)
        lienzo = np.full((self.tamano, self.tamano, 3), 114, dtype=np.uint8)
        lienzo[:redimensionada.shape[0], :redimensionada.shape[1]] = redimensionada
        tensor = np.ascontiguousarray(lienzo.transpose(2, 0, 1)[None], dtype=np.float32)
        salidas = self.sesion.run(None, {self.entrada: tensor})
        if len(salidas) != 1 or salidas[0].shape != (1, len(self.rejilla), 5 + len(self.modelo.clases)):
            raise ValueError("Salida ONNX incompatible: se requiere [1,N,5+clases] YOLOX sin NMS.")
        predicciones = salidas[0][0].copy()
        if not np.isfinite(predicciones).all():
            raise ValueError("El modelo produjo valores no finitos.")
        if np.any(predicciones[:, 4:] < 0) or np.any(predicciones[:, 4:] > 1):
            raise ValueError("Se requieren probabilidades YOLOX, no logits sin activar.")
        if not self.modelo.salida_decodificada:
            predicciones[:, :2] = (predicciones[:, :2] + self.rejilla) * self.escalas
            predicciones[:, 2:4] = np.exp(np.clip(predicciones[:, 2:4], -20, 20)) * self.escalas
        probabilidades = predicciones[:, 4:5] * predicciones[:, 5:]
        clases = probabilidades.argmax(axis=1)
        puntuaciones = probabilidades.max(axis=1)
        candidatas = np.flatnonzero(puntuaciones >= self.modelo.umbral)
        cajas, puntuacion, seleccion = [], [], []
        for indice in candidatas:
            cx, cy, w, h = predicciones[indice, :4] / escala
            izquierda, arriba = max(0., float(cx - w / 2)), max(0., float(cy - h / 2))
            derecha, abajo = min(float(ancho), float(cx + w / 2)), min(float(alto), float(cy + h / 2))
            if derecha <= izquierda or abajo <= arriba:
                continue
            cajas.append([izquierda, arriba, derecha - izquierda, abajo - arriba])
            puntuacion.append(float(puntuaciones[indice]))
            seleccion.append(int(indice))
        if not cajas:
            return []
        # NMS independiente de clase evita contar dos clases superpuestas como dos objetos.
        indices = cv2.dnn.NMSBoxes(cajas, puntuacion, self.modelo.umbral, self.modelo.nms)
        if np.size(indices) > 100:
            raise ValueError("Demasiados objetos para inspeccionar de forma segura en esta estación.")
        resultados = []
        for posicion in np.asarray(indices).reshape(-1):
            indice = seleccion[int(posicion)]
            alternativas = np.sort(probabilidades[indice])
            ambiguo = len(alternativas) > 1 and alternativas[-1] - alternativas[-2] < 0.12
            x, y, w, h = cajas[int(posicion)]
            resultados.append({"clase": self.modelo.clases[int(clases[indice])],
                "confianza": puntuacion[int(posicion)], "ambiguo": bool(ambiguo),
                "caja": [x / ancho, y / alto, (x + w) / ancho, (y + h) / alto]})
        return resultados
