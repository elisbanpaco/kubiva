from collections import Counter
from collections import deque


def interseccion(a, b):
    ancho = max(0, min(a[2], b[2]) - max(a[0], b[0]))
    alto = max(0, min(a[3], b[3]) - max(a[1], b[1]))
    area = ancho * alto
    union = (a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - area
    return area / union if union > 0 else 0


def fraccion_en_roi(caja, roi):
    area_caja = max(0.0, caja[2] - caja[0]) * max(0.0, caja[3] - caja[1])
    if area_caja <= 0:
        return 0.0
    ancho = max(0.0, min(caja[2], roi[2]) - max(caja[0], roi[0]))
    alto = max(0.0, min(caja[3], roi[3]) - max(caja[1], roi[1]))
    return (ancho * alto) / area_caja


class EscenaEstable:
    def __init__(self):
        self.observaciones = deque(maxlen=5)
        self.desde = None

    def observar(self, secuencia: int, reloj: float, detecciones: list[dict], roi: list[float]):
        if self.observaciones and secuencia <= self.observaciones[-1][0]:
            raise ValueError("El fotograma ya fue observado.")
        dentro, borde = [], False
        for deteccion in detecciones:
            caja = deteccion["caja"]
            cx = (caja[0] + caja[2]) * 0.5
            cy = (caja[1] + caja[3]) * 0.5
            centro_dentro = roi[0] <= cx <= roi[2] and roi[1] <= cy <= roi[3]
            fraccion = fraccion_en_roi(caja, roi)
            if fraccion < 0.20 and not centro_dentro:
                # Fuera de la caja: se ignora completamente.
                continue
            if centro_dentro and fraccion >= 0.50:
                # Centro del objeto dentro de la caja y al menos 50% de su área dentro.
                dentro.append(deteccion)
            else:
                # Parcialmente en el borde: pedir centrar el objeto.
                borde = True
        conteo = dict(Counter(x["clase"] for x in dentro))
        ambiguo = borde or any(x["ambiguo"] for x in dentro)
        if ambiguo:
            self.observaciones.clear()
            self.desde = None
        elif self.observaciones:
            restantes = list(self.observaciones[-1][2])
            coincide = len(restantes) == len(dentro)
            for actual in dentro:
                candidatas = [(i, interseccion(actual["caja"], anterior["caja"]))
                    for i, anterior in enumerate(restantes) if anterior["clase"] == actual["clase"]]
                if not candidatas:
                    coincide = False
                    break
                indice, iou = max(candidatas, key=lambda x: x[1])
                if iou < 0.5:
                    coincide = False
                    break
                restantes.pop(indice)
            if not coincide:
                self.observaciones.clear()
                self.desde = None
        if not ambiguo:
            if self.desde is None:
                self.desde = reloj
            self.observaciones.append((secuencia, reloj, dentro))
        estable = len(self.observaciones) == 5 and reloj - self.desde >= 0.8
        return {"cantidades": conteo, "estable": estable, "ambiguo": ambiguo,
                "observaciones": len(self.observaciones), "detecciones": dentro,
                "motivoPendiente": "Centra el objeto dentro de la zona de la caja." if borde else None,
                "limitacion": "Cuenta objetos cuyo centro esté dentro de la zona de la caja."}
