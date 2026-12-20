from collections import Counter
from collections import deque


def interseccion(a, b):
    ancho = max(0, min(a[2], b[2]) - max(a[0], b[0]))
    alto = max(0, min(a[3], b[3]) - max(a[1], b[1]))
    area = ancho * alto
    union = (a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - area
    return area / union if union > 0 else 0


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
            if caja[2] <= roi[0] or caja[0] >= roi[2] or caja[3] <= roi[1] or caja[1] >= roi[3]:
                continue
            if caja[0] < roi[0] or caja[1] < roi[1] or caja[2] > roi[2] or caja[3] > roi[3]:
                borde = True
            else:
                dentro.append(deteccion)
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
                "limitacion": "Solo objetos visibles; las clases desconocidas pueden no detectarse."}
