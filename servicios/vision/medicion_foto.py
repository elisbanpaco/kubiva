import base64
import cv2
import numpy as np


_DICCIONARIO = cv2.aruco.getPredefinedDictionary(cv2.aruco.DICT_4X4_50)
_DETECTOR = cv2.aruco.ArucoDetector(_DICCIONARIO, cv2.aruco.DetectorParameters())


def generar_marcador_png() -> bytes:
    """Genera un marcador ArUco 4x4 (ID 0) listo para imprimir a 10x10 cm."""
    marcador = cv2.aruco.generateImageMarker(_DICCIONARIO, 0, 500)
    lienzo = np.full((640, 600, 3), 255, dtype=np.uint8)
    lienzo[40:540, 50:550] = cv2.cvtColor(marcador, cv2.COLOR_GRAY2BGR)
    cv2.rectangle(lienzo, (48, 38), (552, 542), (15, 51, 41), 2)
    cv2.putText(
        lienzo,
        "Kubiva - Marcador 10 x 10 cm",
        (68, 588),
        cv2.FONT_HERSHEY_SIMPLEX,
        0.72,
        (19, 42, 35),
        2,
        cv2.LINE_AA,
    )
    cv2.putText(
        lienzo,
        "Imprimir al 100% y colocar junto a la caja",
        (82, 618),
        cv2.FONT_HERSHEY_SIMPLEX,
        0.55,
        (78, 102, 94),
        1,
        cv2.LINE_AA,
    )
    ok, png = cv2.imencode(".png", lienzo)
    if not ok:
        raise ValueError("No se pudo generar el marcador ArUco.")
    return png.tobytes()


def _decodificar(foto_b64: str) -> np.ndarray:
    try:
        datos = base64.b64decode(foto_b64, validate=True)
        if len(datos) > 4_000_000:
            raise ValueError("La fotografía es demasiado pesada.")
        imagen = cv2.imdecode(np.frombuffer(datos, dtype=np.uint8), cv2.IMREAD_COLOR)
    except ValueError:
        raise
    except Exception as error:
        raise ValueError("Fotografía inválida.") from error
    if imagen is None or imagen.shape[0] * imagen.shape[1] > 16_000_000:
        raise ValueError("Fotografía no válida o demasiado grande.")
    escala = min(1.0, 1400 / max(imagen.shape[:2]))
    if escala < 1.0:
        imagen = cv2.resize(imagen, None, fx=escala, fy=escala)
    return imagen


def _medir_plano(imagen: np.ndarray, marcador_cm: float, etiqueta: str) -> tuple[float, float, float]:
    esquinas, ids, _ = _DETECTOR.detectMarkers(imagen)
    if ids is None or len(esquinas) == 0:
        raise ValueError(
            f"No se detectó el marcador ArUco en la foto {etiqueta}. Coloca el marcador impreso plano y visible junto a la caja."
        )

    pts = esquinas[0].reshape(4, 2)
    lados = [float(np.linalg.norm(pts[(i + 1) % 4] - pts[i])) for i in range(4)]
    lado_promedio = sum(lados) / 4.0
    if lado_promedio < 24:
        raise ValueError(f"El marcador en la foto {etiqueta} se ve muy pequeño. Acércate un poco más.")
    if max(lados) / max(1.0, min(lados)) > 1.45:
        raise ValueError(f"La foto {etiqueta} está muy inclinada. Toma la foto paralela a la caja y al marcador.")

    px_por_cm = lado_promedio / marcador_cm
    alto_img, ancho_img = imagen.shape[:2]

    gris = cv2.cvtColor(imagen, cv2.COLOR_BGR2GRAY)
    suave = cv2.GaussianBlur(gris, (5, 5), 0)
    bordes = cv2.Canny(suave, 40, 130)
    kernel = cv2.getStructuringElement(cv2.MORPH_RECT, (7, 7))
    bordes = cv2.morphologyEx(bordes, cv2.MORPH_CLOSE, kernel, iterations=2)

    # Ocultar el marcador ArUco para no medirlo como si fuera la caja.
    mx, my, mw, mh = cv2.boundingRect(pts.astype(np.int32))
    margen = int(lado_promedio * 0.25)
    cv2.rectangle(
        bordes,
        (max(0, mx - margen), max(0, my - margen)),
        (min(ancho_img, mx + mw + margen), min(alto_img, my + mh + margen)),
        0,
        -1,
    )

    contornos, _ = cv2.findContours(bordes, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    area_img = alto_img * ancho_img
    mejor = None
    mejor_area = 0.0
    for c in contornos:
        area = cv2.contourArea(c)
        if area < area_img * 0.025 or area > area_img * 0.88:
            continue
        if area > mejor_area:
            mejor_area = area
            mejor = c

    if mejor is None:
        raise ValueError(
            f"No se distinguió el contorno de la caja en la foto {etiqueta}. Colócala sobre una superficie despejada y con contraste."
        )

    (_, _), (w_px, h_px), _ = cv2.minAreaRect(mejor)
    _, _, _, h_vert = cv2.boundingRect(mejor)
    dim1_cm = max(w_px, h_px) / px_por_cm
    dim2_cm = min(w_px, h_px) / px_por_cm
    alto_cm = h_vert / px_por_cm
    return dim1_cm, dim2_cm, alto_cm


def medir_por_fotos(foto_superior_b64: str, foto_lateral_b64: str, marcador_cm: float = 10.0) -> dict:
    if not (3.0 <= marcador_cm <= 30.0):
        raise ValueError("El tamaño del marcador debe estar entre 3 y 30 cm.")

    img_sup = _decodificar(foto_superior_b64)
    img_lat = _decodificar(foto_lateral_b64)

    largo_cm, ancho_cm, _ = _medir_plano(img_sup, marcador_cm, "superior")
    _, _, alto_cm = _medir_plano(img_lat, marcador_cm, "lateral")

    for nombre, valor in (("largo", largo_cm), ("ancho", ancho_cm), ("alto", alto_cm)):
        if valor < 3.0 or valor > 300.0:
            raise ValueError(
                f"La dimensión calculada ({nombre}: {valor:.1f} cm) está fuera de rango. Revisa que el marcador mida {marcador_cm:.1f} cm."
            )

    return {
        "largoM": round(largo_cm / 100.0, 3),
        "anchoM": round(ancho_cm / 100.0, 3),
        "altoM": round(alto_cm / 100.0, 3),
        "metodo": "foto_aruco",
    }
