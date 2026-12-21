"""Descarga YOLOX ONNX oficial de Megvii (Apache-2.0) y genera su manifiesto local."""
import argparse
import hashlib
import json
from pathlib import Path
import urllib.request

RAIZ = Path(__file__).resolve().parents[1]
URL_LICENCIA = "https://raw.githubusercontent.com/Megvii-BaseDetection/YOLOX/main/LICENSE"
VARIANTES = {
    "nano": ("yolox_nano.onnx", 416, 0.50, "yolox-nano-0.1.1rc0-coco"),
    "tiny": ("yolox_tiny.onnx", 416, 0.52, "yolox-tiny-0.1.1rc0-coco"),
    "s": ("yolox_s.onnx", 640, 0.55, "yolox-s-0.1.1rc0-coco"),
}

# 80 clases oficiales de COCO 2017 en el orden exacto de Megvii YOLOX (yolox/data/datasets/coco_classes.py).
CLASES_COCO = [
    "person", "bicycle", "car", "motorcycle", "airplane", "bus", "train", "truck", "boat", "traffic light",
    "fire hydrant", "stop sign", "parking meter", "bench", "bird", "cat", "dog", "horse", "sheep", "cow",
    "elephant", "bear", "zebra", "giraffe", "backpack", "umbrella", "handbag", "tie", "suitcase", "frisbee",
    "skis", "snowboard", "sports ball", "kite", "baseball bat", "baseball glove", "skateboard", "surfboard",
    "tennis racket", "bottle", "wine glass", "cup", "fork", "knife", "spoon", "bowl", "banana", "apple",
    "sandwich", "orange", "broccoli", "carrot", "hot dog", "pizza", "donut", "cake", "chair", "couch",
    "potted plant", "bed", "dining table", "toilet", "tv", "laptop", "mouse", "remote", "keyboard",
    "cell phone", "microwave", "oven", "toaster", "sink", "refrigerator", "book", "clock", "vase",
    "scissors", "teddy bear", "hair drier", "toothbrush",
]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--variante", choices=VARIANTES.keys(), default="s",
                        help="Variante oficial Megvii YOLOX (default: s · 640x640 · 40.5 mAP)")
    args = parser.parse_args()
    archivo, entrada_px, umbral, version = VARIANTES[args.variante]
    url_modelo = f"https://github.com/Megvii-BaseDetection/YOLOX/releases/download/0.1.1rc0/{archivo}"

    carpeta = RAIZ / "aprendizaje/modelos/yolox"
    carpeta.mkdir(parents=True, exist_ok=True)
    destino = carpeta / archivo
    if not destino.exists():
        temporal = destino.with_suffix(".descarga")
        try:
            with urllib.request.urlopen(url_modelo, timeout=90) as respuesta, temporal.open("wb") as salida:
                total = 0
                while bloque := respuesta.read(1024 * 1024):
                    total += len(bloque)
                    if total > 150_000_000:
                        raise ValueError("El archivo supera el límite de descarga.")
                    salida.write(bloque)
            if total < 1_000_000:
                raise ValueError("La descarga no parece contener el modelo ONNX completo.")
            temporal.replace(destino)
        finally:
            temporal.unlink(missing_ok=True)
    with urllib.request.urlopen(URL_LICENCIA, timeout=30) as respuesta:
        (carpeta / "LICENSE-yolox").write_bytes(respuesta.read(100_000))
    with destino.open("rb") as entrada:
        sha256 = hashlib.file_digest(entrada, "sha256").hexdigest()
    manifiesto = {
        "version": version,
        "archivo": archivo,
        "sha256": sha256,
        "arquitectura": "yolox",
        "entrada": entrada_px,
        "salida_decodificada": False,
        "clases": CLASES_COCO,
        "licencia_codigo": "Apache-2.0",
        "licencia_pesos": "Apache-2.0",
        "procedencia_pesos": url_modelo,
        "dataset": f"COCO 2017 (80 clases, pesos oficiales Megvii {version})",
        "umbral": umbral,
        "nms": 0.45,
    }
    ruta_manifiesto = carpeta / "manifiesto.json"
    ruta_manifiesto.write_text(json.dumps(manifiesto, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"Modelo local preparado: {destino}")
    print(f"Manifiesto actualizado: {ruta_manifiesto}")


if __name__ == "__main__":
    main()
