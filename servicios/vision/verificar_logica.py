"""Comprobación pequeña de cruces; no usa cámara ni inventa resultados de inferencia."""
from deteccion.cruce_linea import CruceLinea


def caja(x):
    return {"clase": "caja", "caja": [x - .08, .2, x + .08, .8], "ambiguo": False}


def main():
    cruce = CruceLinea(.5)
    for reloj, x in enumerate([.2, .2, .49, .51, .8, .8]):
        resultado = cruce.observar([caja(x)], "caja", reloj * .2)
    assert resultado["neto"] == 1 and len(resultado["cruces"]) == 1
    for reloj, x in enumerate([.8, .49, .2, .2], 6):
        resultado = cruce.observar([caja(x)], "caja", reloj * .2)
    assert resultado["neto"] == 0 and len(resultado["cruces"]) == 2
    ambiguo = CruceLinea(.5)
    assert ambiguo.observar([caja(.2), caja(.8)], "caja", 0)["bloqueado"]
    assert ambiguo.observar([caja(.8)], "caja", .2)["neto"] == 0
    perdido = CruceLinea(.5)
    perdido.observar([caja(.2)], "caja", 0)
    perdido.observar([caja(.2)], "caja", .2)
    perdido.observar([caja(.8)], "caja", 3)
    assert perdido.observar([caja(.8)], "caja", 3.2)["neto"] == 0
    print("Cruce, retroceso, ambigüedad y pérdida de seguimiento: correctos.")


if __name__ == "__main__":
    main()
