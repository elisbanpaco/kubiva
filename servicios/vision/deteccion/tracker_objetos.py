"""Tracker híbrido de objetos para la estación de inspección de cajas.

Permite dos modos naturales al mismo tiempo:
1. Reconocimiento directo: si un objeto ya se ve claro dentro de la caja (ROI), recibe un ID
   y se cuenta normalmente sin necesidad de acercarlo a la cámara.
2. Mostrar y soltar: si un objeto genera confusión dentro de la caja, el operario lo muestra
   un instante frente a la cámara; al lograr alta confianza, el tracker bloquea su clase en ese ID
   y lo sigue hasta que entra a la caja, manteniendo su clase correcta ante sombras o cambios de ángulo.
"""
from __future__ import annotations

from dataclasses import dataclass, field
import math

from deteccion.escena_estable import fraccion_en_roi, interseccion


@dataclass
class _PistaObjeto:
    id: int
    caja: list[float]
    centro: tuple[float, float]
    velocidad: tuple[float, float]
    ultimo_reloj: float
    votos: dict[str, float] = field(default_factory=dict)
    frames_alta_conf: int = 0
    clase_fijada: str | None = None
    confianza_max: float = 0.0
    ultima_confianza: float = 0.0
    en_roi: bool = False
    frames_sin_ver: int = 0

    @property
    def clase_actual(self) -> str:
        if self.clase_fijada is not None:
            return self.clase_fijada
        return max(self.votos.items(), key=lambda kv: kv[1])[0]


class TrackerObjetos:
    """Seguimiento frame a frame con memoria de clase ponderada por confianza."""

    def __init__(self):
        self._siguiente_id = 1
        self._pistas: dict[int, _PistaObjeto] = {}

    @staticmethod
    def _centro(caja: list[float]) -> tuple[float, float]:
        return ((caja[0] + caja[2]) * 0.5, (caja[1] + caja[3]) * 0.5)

    @staticmethod
    def _esta_en_roi(caja: list[float], roi: list[float]) -> bool:
        cx, cy = (caja[0] + caja[2]) * 0.5, (caja[1] + caja[3]) * 0.5
        return (roi[0] <= cx <= roi[2] and roi[1] <= cy <= roi[3]) and fraccion_en_roi(caja, roi) >= 0.50

    def actualizar(self, detecciones: list[dict], roi: list[float], reloj: float) -> tuple[list[dict], list[dict]]:
        """Devuelve (detecciones_enriquecidas, pistas_fuera_roi_en_seguimiento)."""
        # Ignorar personas (manos/operario) para no confundirlas con productos.
        objetos = [d for d in detecciones if d.get("clase") != "person"]
        usadas_pistas: set[int] = set()
        enriquecidas: list[dict] = []

        for det in objetos:
            caja = det["caja"]
            centro = self._centro(caja)
            clase_det = det["clase"]
            conf_det = float(det.get("confianza", 0.5))

            mejor_id = None
            mejor_puntaje = -1.0

            for pid, pista in self._pistas.items():
                if pid in usadas_pistas:
                    continue
                dt = max(0.0, min(0.8, reloj - pista.ultimo_reloj))
                pred_x = max(0.0, min(1.0, pista.centro[0] + pista.velocidad[0] * dt))
                pred_y = max(0.0, min(1.0, pista.centro[1] + pista.velocidad[1] * dt))
                iou = interseccion(caja, pista.caja)
                dist = math.hypot(centro[0] - pred_x, centro[1] - pred_y)

                # Asociar por solapamiento o cercanía (incluso si YOLOX dudó de la clase en este frame).
                misma_clase = (clase_det == pista.clase_actual)
                if iou < 0.15 and dist > (0.22 if misma_clase else 0.15):
                    continue
                puntaje = iou * 2.5 + max(0.0, 1.0 - dist / 0.25) + (0.35 if misma_clase else 0.0)
                if puntaje > mejor_puntaje:
                    mejor_puntaje = puntaje
                    mejor_id = pid

            if mejor_id is None:
                pid = self._siguiente_id
                self._siguiente_id += 1
                pista = _PistaObjeto(
                    id=pid,
                    caja=list(caja),
                    centro=centro,
                    velocidad=(0.0, 0.0),
                    ultimo_reloj=reloj,
                    votos={clase_det: conf_det * conf_det},
                    frames_alta_conf=1 if conf_det >= 0.72 else 0,
                    confianza_max=conf_det,
                    ultima_confianza=conf_det,
                    en_roi=self._esta_en_roi(caja, roi),
                )
                self._pistas[pid] = pista
            else:
                pista = self._pistas[mejor_id]
                dt = max(0.05, min(1.0, reloj - pista.ultimo_reloj))
                vx = (centro[0] - pista.centro[0]) / dt
                vy = (centro[1] - pista.centro[1]) / dt
                # Suavizado exponencial de velocidad para seguir el movimiento de la mano.
                pista.velocidad = (pista.velocidad[0] * 0.4 + vx * 0.6, pista.velocidad[1] * 0.4 + vy * 0.6)
                pista.caja = list(caja)
                pista.centro = centro
                pista.ultimo_reloj = reloj
                pista.frames_sin_ver = 0
                pista.ultima_confianza = conf_det
                pista.en_roi = self._esta_en_roi(caja, roi)

                # Acumular votos ponderados (las lecturas nítidas pesan mucho más que las dudosas).
                pista.votos[clase_det] = pista.votos.get(clase_det, 0.0) + (conf_det * conf_det)
                if conf_det > pista.confianza_max:
                    pista.confianza_max = conf_det

                ganadora, puntaje_ganadora = max(pista.votos.items(), key=lambda kv: kv[1])
                if clase_det == ganadora and conf_det >= 0.70:
                    pista.frames_alta_conf += 1

                # Bloquear clase cuando se vio con alta confianza 2+ frames o alta evidencia acumulada.
                if pista.clase_fijada is None and (pista.frames_alta_conf >= 2 or puntaje_ganadora >= 1.35):
                    pista.clase_fijada = ganadora

            usadas_pistas.add(pista.id)
            fijada = pista.clase_fijada is not None
            enriquecidas.append({
                **det,
                "id": pista.id,
                "clase": pista.clase_actual,
                "confianza": round(max(conf_det, pista.confianza_max) if fijada else conf_det, 3),
                "ambiguo": False if fijada else bool(det.get("ambiguo", False)),
                "claseFijada": fijada,
            })

        # Mantener brevemente pistas bloqueadas dentro de la caja si la mano las tapa 1-2 frames.
        expiradas = []
        for pid, pista in self._pistas.items():
            if pid in usadas_pistas:
                continue
            pista.frames_sin_ver += 1
            antiguedad = reloj - pista.ultimo_reloj
            if pista.en_roi and pista.clase_fijada is not None and antiguedad <= 1.2:
                enriquecidas.append({
                    "id": pista.id,
                    "clase": pista.clase_actual,
                    "confianza": round(pista.confianza_max, 3),
                    "caja": list(pista.caja),
                    "ambiguo": False,
                    "claseFijada": True,
                })
            elif antiguedad > 1.8:
                expiradas.append(pid)

        for pid in expiradas:
            self._pistas.pop(pid, None)

        fuera_roi = [
            {
                "id": p.id,
                "clase": p.clase_actual,
                "confianza": round(p.confianza_max, 3),
                "caja": list(p.caja),
                "claseFijada": p.clase_fijada is not None,
            }
            for p in self._pistas.values()
            if not p.en_roi and (reloj - p.ultimo_reloj) <= 0.6
        ]
        return enriquecidas, fuera_roi
