"""Descarga modelos públicos de OpenCV Zoo; no envía fotos ni datos del proyecto."""
import hashlib
import json
from pathlib import Path
import urllib.request

RAIZ = Path(__file__).resolve().parents[1]
MODELOS = {
    "yunet": ("face_detection_yunet", "face_detection_yunet_2023mar.onnx"),
    "sface": ("face_recognition_sface", "face_recognition_sface_2021dec.onnx"),
}


def main():
    carpeta = RAIZ / "aprendizaje/modelos/rostro"
    carpeta.mkdir(parents=True, exist_ok=True)
    procedencia = {}
    for nombre, (directorio, archivo) in MODELOS.items():
        url = f"https://media.githubusercontent.com/media/opencv/opencv_zoo/main/models/{directorio}/{archivo}"
        destino = carpeta / archivo
        if not destino.exists():
            temporal = destino.with_suffix(".descarga")
            try:
                with urllib.request.urlopen(url, timeout=60) as respuesta, temporal.open("wb") as salida:
                    total = 0
                    while bloque := respuesta.read(1024 * 1024):
                        total += len(bloque)
                        if total > 100_000_000:
                            raise ValueError("El archivo supera el límite de descarga.")
                        salida.write(bloque)
                if total < 100_000:
                    raise ValueError("La descarga no parece contener el modelo ONNX completo.")
                temporal.replace(destino)
            finally:
                temporal.unlink(missing_ok=True)
        licencia = f"https://raw.githubusercontent.com/opencv/opencv_zoo/main/models/{directorio}/LICENSE"
        with urllib.request.urlopen(licencia, timeout=30) as respuesta:
            (carpeta / f"LICENSE-{nombre}").write_bytes(respuesta.read(100_000))
        with destino.open("rb") as entrada:
            procedencia[nombre] = {"archivo": archivo, "fuente": url, "licencia": licencia,
                "sha256": hashlib.file_digest(entrada, "sha256").hexdigest()}
        print(f"Modelo local preparado: {archivo}")
    (carpeta / "procedencia.json").write_text(json.dumps(procedencia, indent=2), encoding="utf-8")
    print("Configure ROSTRO_YUNET y ROSTRO_SFACE en .env con las rutas absolutas de estos archivos.")


if __name__ == "__main__":
    main()
