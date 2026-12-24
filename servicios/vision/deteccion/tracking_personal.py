"""Tracking multipersona y mapa de calor térmico 2D sobre cámara fija.

Usa detecciones de clase `person` (YOLOX COCO), proyecta cada persona al piso mediante el punto
de sus pies `(cx, y2)`, mantiene trayectorias individuales por ID y acumula una matriz térmica
continua renderizada con `COLORMAP_JET` sobre la escena real.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from threading import Lock
import math

import cv2
import numpy as np


_PALETA_BGR = [
    (255, 110, 215),  # fucsia
    (255, 185, 65),   # celeste
    (95, 225, 120),   # verde menta
    (80, 175, 255),   # naranja cálido
    (235, 130, 145),  # lila
    (110, 235, 245),  # amarillo
    (165, 130, 255),  # coral
    (220, 215, 90),   # turquesa
]


@dataclass
class _PistaPersona:
    id: int
    color_bgr: tuple[int, int, int]
    caja: list[float]
    pie: tuple[float, float]
    ultimo_reloj: float
    trayectoria: list[tuple[float, float]] = field(default_factory=list)


class TrackerPersonal:
    """Seguimiento de personas por proximidad/IoU, mapa de calor térmico y permanencia por zonas."""

    def __init__(self, zonas: list[dict] | None = None, ancho_mapa: int = 320, alto_mapa: int = 180):
        self._lock = Lock()
        self.ancho_mapa = ancho_mapa
        self.alto_mapa = alto_mapa
        self._siguiente_id = 1
        self._activas: dict[int, _PistaPersona] = {}
        self._historial: list[tuple[tuple[int, int, int], list[tuple[float, float]]]] = []
        self._mapa = np.zeros((alto_mapa, ancho_mapa), dtype=np.float32)
        self._ultimo_reloj: float | None = None
        self._total_segundos_persona = 0.0
        self._unicas_ids: set[int] = set()
        self._zonas: list[dict] = []
        self._visitas_zona: dict[str, set[int]] = {}
        self._segundos_zona: dict[str, float] = {}
        self.actualizar_zonas(zonas or [])

        # Kernel gaussiano precomputado para acumular calor suave en el piso.
        radio = 15
        g1d = cv2.getGaussianKernel(radio * 2 + 1, sigma=radio * 0.45)
        kernel = (g1d @ g1d.T).astype(np.float32)
        self._kernel = kernel / max(1e-6, float(kernel.max()))
        self._radio = radio

    def actualizar_zonas(self, zonas: list[dict]):
        limpias = []
        for idx, z in enumerate(zonas[:12]):
            rect = z.get("rect")
            if not isinstance(rect, list) or len(rect) != 4:
                continue
            x1, y1, x2, y2 = [float(v) for v in rect]
            if not all(0.0 <= v <= 1.0 for v in (x1, y1, x2, y2)) or x2 <= x1 or y2 <= y1:
                continue
            zid = str(z.get("id") or f"zona-{idx + 1}")[:40]
            nombre = str(z.get("nombre") or f"Zona {idx + 1}").strip()[:40]
            limpias.append({"id": zid, "nombre": nombre, "rect": [x1, y1, x2, y2]})
        with self._lock:
            self._zonas = limpias
            for z in limpias:
                self._visitas_zona.setdefault(z["id"], set())
                self._segundos_zona.setdefault(z["id"], 0.0)

    def reiniciar(self):
        with self._lock:
            self._activas.clear()
            self._historial.clear()
            self._mapa.fill(0.0)
            self._ultimo_reloj = None
            self._total_segundos_persona = 0.0
            self._unicas_ids.clear()
            for z in self._zonas:
                self._visitas_zona[z["id"]] = set()
                self._segundos_zona[z["id"]] = 0.0

    @staticmethod
    def _iou(a: list[float], b: list[float]) -> float:
        x1 = max(a[0], b[0])
        y1 = max(a[1], b[1])
        x2 = min(a[2], b[2])
        y2 = min(a[3], b[3])
        inter = max(0.0, x2 - x1) * max(0.0, y2 - y1)
        if inter <= 0.0:
            return 0.0
        area_a = max(1e-6, (a[2] - a[0]) * (a[3] - a[1]))
        area_b = max(1e-6, (b[2] - b[0]) * (b[3] - b[1]))
        return inter / max(1e-6, area_a + area_b - inter)

    def _sumar_calor(self, nx: float, ny: float, peso: float):
        cx = int(round(nx * (self.ancho_mapa - 1)))
        cy = int(round(ny * (self.alto_mapa - 1)))
        r = self._radio
        x0, x1 = max(0, cx - r), min(self.ancho_mapa, cx + r + 1)
        y0, y1 = max(0, cy - r), min(self.alto_mapa, cy + r + 1)
        if x1 <= x0 or y1 <= y0:
            return
        kx0 = x0 - (cx - r)
        ky0 = y0 - (cy - r)
        self._mapa[y0:y1, x0:x1] += self._kernel[ky0:ky0 + (y1 - y0), kx0:kx0 + (x1 - x0)] * peso

    def observar(self, detecciones: list[dict], reloj: float) -> dict:
        personas = [d for d in detecciones if d.get("clase") == "person"]
        with self._lock:
            dt = 0.2 if self._ultimo_reloj is None else max(0.05, min(1.0, reloj - self._ultimo_reloj))
            self._ultimo_reloj = reloj

            usados_ids: set[int] = set()
            asociadas: list[tuple[int, dict, tuple[float, float]]] = []

            for det in personas:
                caja = det["caja"]
                pie = ((caja[0] + caja[2]) * 0.5, min(1.0, caja[3]))
                mejor_id = None
                mejor_score = -1.0
                for pid, pista in self._activas.items():
                    if pid in usados_ids:
                        continue
                    iou = self._iou(caja, pista.caja)
                    dist = math.hypot(pie[0] - pista.pie[0], pie[1] - pista.pie[1])
                    if iou < 0.12 and dist > 0.16:
                        continue
                    score = iou * 2.0 + max(0.0, 1.0 - dist / 0.18)
                    if score > mejor_score:
                        mejor_score = score
                        mejor_id = pid

                if mejor_id is None:
                    pid = self._siguiente_id
                    self._siguiente_id += 1
                    color = _PALETA_BGR[(pid - 1) % len(_PALETA_BGR)]
                    self._activas[pid] = _PistaPersona(
                        id=pid,
                        color_bgr=color,
                        caja=list(caja),
                        pie=pie,
                        ultimo_reloj=reloj,
                        trayectoria=[pie],
                    )
                    mejor_id = pid
                else:
                    pista = self._activas[mejor_id]
                    pista.caja = list(caja)
                    pista.pie = pie
                    pista.ultimo_reloj = reloj
                    if not pista.trayectoria or math.hypot(
                        pie[0] - pista.trayectoria[-1][0], pie[1] - pista.trayectoria[-1][1]
                    ) >= 0.008:
                        pista.trayectoria.append(pie)
                        if len(pista.trayectoria) > 240:
                            pista.trayectoria.pop(0)

                usados_ids.add(mejor_id)
                self._unicas_ids.add(mejor_id)
                asociadas.append((mejor_id, det, pie))
                self._sumar_calor(pie[0], pie[1], dt)
                self._total_segundos_persona += dt

                for z in self._zonas:
                    x1, y1, x2, y2 = z["rect"]
                    if x1 <= pie[0] <= x2 and y1 <= pie[1] <= y2:
                        self._visitas_zona[z["id"]].add(mejor_id)
                        self._segundos_zona[z["id"]] = self._segundos_zona.get(z["id"], 0.0) + dt

            # Archivar pistas que llevan más de 1.8 s sin reaparecer.
            expiradas = [pid for pid, p in self._activas.items() if reloj - p.ultimo_reloj > 1.8]
            for pid in expiradas:
                pista = self._activas.pop(pid)
                if len(pista.trayectoria) >= 2:
                    self._historial.append((pista.color_bgr, pista.trayectoria))
                    if len(self._historial) > 35:
                        self._historial.pop(0)

            zonas_resumen = [
                {
                    "id": z["id"],
                    "nombre": z["nombre"],
                    "rect": z["rect"],
                    "visitas": len(self._visitas_zona.get(z["id"], set())),
                    "segundos": round(self._segundos_zona.get(z["id"], 0.0), 1),
                }
                for z in self._zonas
            ]

            return {
                "modo": "personal",
                "personasActivas": len(asociadas),
                "personasUnicas": len(self._unicas_ids),
                "segundosAcumulados": round(self._total_segundos_persona, 1),
                "zonas": zonas_resumen,
                "cantidades": {"person": len(asociadas)},
                "estable": True,
                "ambiguo": False,
                "observaciones": len(self._unicas_ids),
                "detecciones": [
                    {
                        "id": pid,
                        "clase": "person",
                        "confianza": round(float(det["confianza"]), 3),
                        "ambiguo": False,
                        "caja": det["caja"],
                        "pie": [round(pie[0], 4), round(pie[1], 4)],
                    }
                    for pid, det, pie in asociadas
                ],
            }

    def renderizar(self, imagen: np.ndarray, vista: str = "ambos") -> np.ndarray:
        """Superpone mapa de calor térmico y/o trayectorias de personas sobre el frame."""
        if vista == "crudo":
            return imagen

        h, w = imagen.shape[:2]
        with self._lock:
            mapa_copia = self._mapa.copy()
            zonas_copia = list(self._zonas)
            historial_copia = list(self._historial)
            activas_copia = [
                (p.id, p.color_bgr, p.pie, list(p.trayectoria))
                for p in self._activas.values()
            ]

        # Base ligeramente desaturada cuando se muestra el mapa térmico para que resalten los colores.
        if vista in ("calor", "ambos"):
            gris = cv2.cvtColor(imagen, cv2.COLOR_BGR2GRAY)
            base = cv2.addWeighted(imagen, 0.35, cv2.cvtColor(gris, cv2.COLOR_GRAY2BGR), 0.65, 0)
        else:
            base = imagen.copy()

        # 1. Capa de mapa de calor térmico (azul -> verde -> amarillo -> rojo).
        if vista in ("calor", "ambos"):
            max_val = float(mapa_copia.max())
            if max_val > 1e-4:
                norm = np.clip(mapa_copia / max_val, 0.0, 1.0)
                # Compresión gamma suave para que las zonas medias sean bien visibles.
                norm = np.power(norm, 0.72)
                suave = cv2.GaussianBlur(norm, (0, 0), sigmaX=4.0, sigmaY=4.0)
                suave = np.clip(suave / max(1e-5, float(suave.max())), 0.0, 1.0)
                termico = cv2.applyColorMap((suave * 255).astype(np.uint8), cv2.COLORMAP_JET)
                termico = cv2.resize(termico, (w, h), interpolation=cv2.INTER_LINEAR)
                alfa = cv2.resize(suave, (w, h), interpolation=cv2.INTER_LINEAR)
                # Solo pintar donde realmente hubo presencia (umbral > 0.06).
                mascara = np.clip((alfa - 0.06) / 0.94, 0.0, 1.0) * 0.72
                mascara3 = mascara[:, :, None]
                base = (base.astype(np.float32) * (1.0 - mascara3) + termico.astype(np.float32) * mascara3).astype(np.uint8)

        # 2. Zonas marcadas (rectángulos amarillos con etiqueta).
        for z in zonas_copia:
            x1, y1, x2, y2 = z["rect"]
            p1 = (int(x1 * w), int(y1 * h))
            p2 = (int(x2 * w), int(y2 * h))
            cv2.rectangle(base, p1, p2, (25, 195, 250), 2, cv2.LINE_AA)
            cv2.putText(
                base,
                z["nombre"],
                (p1[0] + 6, max(18, p1[1] + 18)),
                cv2.FONT_HERSHEY_SIMPLEX,
                0.52,
                (25, 195, 250),
                2,
                cv2.LINE_AA,
            )

        # 3. Trayectorias individuales + puntos de personas activas.
        if vista in ("trayectorias", "ambos"):
            for color, ruta in historial_copia:
                pts = np.array([[int(x * w), int(y * h)] for x, y in ruta], dtype=np.int32)
                if len(pts) >= 2:
                    cv2.polylines(base, [pts], False, color, 2, cv2.LINE_AA)

            for pid, color, pie, ruta in activas_copia:
                pts = np.array([[int(x * w), int(y * h)] for x, y in ruta], dtype=np.int32)
                if len(pts) >= 2:
                    cv2.polylines(base, [pts], False, color, 2, cv2.LINE_AA)
                px, py = int(pie[0] * w), int(pie[1] * h)
                cv2.circle(base, (px, py), 9, (255, 255, 255), -1, cv2.LINE_AA)
                cv2.circle(base, (px, py), 7, color, -1, cv2.LINE_AA)
                cv2.putText(
                    base,
                    f"#{pid}",
                    (px + 10, max(16, py - 6)),
                    cv2.FONT_HERSHEY_SIMPLEX,
                    0.5,
                    (255, 255, 255),
                    2,
                    cv2.LINE_AA,
                )

        return base
