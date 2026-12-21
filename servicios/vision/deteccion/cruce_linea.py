from uuid import uuid4


class CruceLinea:
    """Una caja por sesión; la zona debe estar vacía antes de introducirla por la izquierda."""
    # shortcut: identidad seleccionada por el operario, usar etiquetas y tracking multiobjeto para carga simultánea.

    def __init__(self, linea: float):
        self.linea = linea
        self.lado = None
        self.candidato = None
        self.repeticiones = 0
        self.ultimo = None
        self.cruces = []
        self.bloqueado = False

    def observar(self, detecciones: list[dict], clase: str, reloj: float):
        cajas = [d for d in detecciones if d["clase"] == clase]
        if len(cajas) > 1 or any(d["ambiguo"] for d in cajas):
            self.bloqueado = True
        if self.ultimo is not None and reloj - self.ultimo > 1:
            self.lado = None
            self.candidato = None
            self.repeticiones = 0
        if len(cajas) == 1:
            self.ultimo = reloj
            caja = cajas[0]["caja"]
            centro = (caja[0] + caja[2]) / 2
            lado = -1 if centro < self.linea - .04 else 1 if centro > self.linea + .04 else 0
            if lado:
                self.repeticiones = self.repeticiones + 1 if lado == self.candidato else 1
                self.candidato = lado
                if self.repeticiones >= 2:
                    if self.lado is not None and lado != self.lado and not self.bloqueado:
                        self.cruces.append({"id": str(uuid4()), "direccion": "entrada" if lado == 1 else "salida"})
                    self.lado = lado
        if len(self.cruces) > 20:
            self.bloqueado = True
        return {"cruces": self.cruces[-20:], "bloqueado": self.bloqueado,
                "neto": sum(1 if c["direccion"] == "entrada" else -1 for c in self.cruces)}
