"use client";

import { useEffect, useRef, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { Flame, RotateCcw, Route, SquareDashedMousePointer, Trash2, Users, Video, VideoOff } from "lucide-react";
import { api, json } from "@/servicios/api";

type ZonaDefinida = { id: string; nombre: string; rect: number[] };
type CamaraDisponible = { id: string; nombre: string };
type ListaCamaras = { camaras: CamaraDisponible[]; predeterminada: string };

type EstadoVision = {
  camara: { activa: boolean; error: string | null; secuencia: number };
  sesionId: string | null;
  contexto: { modo: string; pedidoId: string | null; zonas?: ZonaDefinida[] } | null;
  modelo: { version: string; clases: string[] } | null;
  bloqueoModelo: string | null;
  error: string | null;
};

type ObservacionPersonal = {
  modo: string;
  personasActivas: number;
  personasUnicas: number;
  segundosAcumulados: number;
  inferenciaMs: number;
  zonas: { id: string; nombre: string; rect: number[]; visitas: number; segundos: number }[];
};

type ModoVista = "ambos" | "calor" | "trayectorias";

const CLAVE_ZONAS = "kubiva.personal.zonas";
const CLAVE_CAMARA_PERSONAL = "kubiva.personal.camara";

function leerZonas(): ZonaDefinida[] {
  if (typeof window === "undefined") return [];
  try {
    const raw = window.localStorage.getItem(CLAVE_ZONAS);
    if (!raw) return [];
    const arr = JSON.parse(raw);
    if (Array.isArray(arr)) return arr;
  } catch {
    /* ignorar */
  }
  return [];
}

function formatoSeg(seg: number): string {
  const s = Math.max(0, Math.round(seg));
  if (s < 60) return `${s} s`;
  const m = Math.floor(s / 60);
  const r = s % 60;
  return `${m}m ${r}s`;
}

export function MonitorPersonalCamara({ pausado }: { pausado?: boolean }) {
  const cliente = useQueryClient();
  const [vista, setVista] = useState<ModoVista>("ambos");
  const [zonas, setZonas] = useState<ZonaDefinida[]>([]);
  const [camaraId, setCamaraId] = useState<string>("");
  const [dibujando, setDibujando] = useState(false);
  const [nombreZona, setNombreZona] = useState("Zona 1");
  const [arrastre, setArrastre] = useState<{ x0: number; y0: number; x1: number; y1: number } | null>(null);
  const marcoRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    const guardadas = leerZonas();
    setZonas(guardadas);
    setNombreZona(`Zona ${guardadas.length + 1}`);
    try {
      const camGuardada = window.localStorage.getItem(CLAVE_CAMARA_PERSONAL);
      if (camGuardada) setCamaraId(camGuardada);
    } catch {
      /* ignorar */
    }
  }, []);

  const camaras = useQuery({
    queryKey: ["vision-camaras"],
    queryFn: () => api<ListaCamaras>("/vision/camaras"),
    staleTime: 30_000,
  });

  useEffect(() => {
    if (!camaraId && camaras.data?.camaras.length) {
      // Si hay más de una cámara, sugerir la primera que no sea la predeterminada de caja (normalmente la de la PC).
      const alterna = camaras.data.camaras.find(c => c.id !== camaras.data.predeterminada);
      setCamaraId(alterna?.id ?? camaras.data.camaras[0].id);
    }
  }, [camaraId, camaras.data]);

  const estado = useQuery({
    queryKey: ["estacion-personal"],
    queryFn: () => api<EstadoVision>("/vision/personal/estado"),
    refetchInterval: 2500,
  });

  const activoEnPersonal = Boolean(estado.data?.camara.activa);

  const observacion = useQuery({
    queryKey: ["observacion-personal", estado.data?.sesionId],
    queryFn: () => api<ObservacionPersonal>("/vision/personal/observacion"),
    enabled: activoEnPersonal && Boolean(estado.data?.modelo),
    refetchInterval: 450,
  });

  const iniciar = useMutation({
    mutationFn: () => api("/vision/personal/iniciar", json("POST", { zonas, fuente: camaraId || undefined })),
    onSuccess: () => void cliente.invalidateQueries({ queryKey: ["estacion-personal"] }),
  });

  const detener = useMutation({
    mutationFn: () => api("/vision/personal/detener", json("POST", {})),
    onSuccess: () => {
      cliente.removeQueries({ queryKey: ["observacion-personal"] });
      void cliente.invalidateQueries({ queryKey: ["estacion-personal"] });
    },
  });

  const reiniciar = useMutation({
    mutationFn: () => api("/vision/personal/reiniciar", json("POST", {})),
    onSuccess: () => void cliente.invalidateQueries({ queryKey: ["observacion-personal"] }),
  });

  const sincronizarZonas = useMutation({
    mutationFn: (nuevas: ZonaDefinida[]) => api("/vision/personal/zonas", json("POST", { zonas: nuevas })),
  });

  const guardarZonas = (nuevas: ZonaDefinida[]) => {
    setZonas(nuevas);
    setNombreZona(`Zona ${nuevas.length + 1}`);
    try {
      window.localStorage.setItem(CLAVE_ZONAS, JSON.stringify(nuevas));
    } catch {
      /* ignorar */
    }
    if (activoEnPersonal) sincronizarZonas.mutate(nuevas);
  };

  const coord = (e: React.PointerEvent<HTMLDivElement>) => {
    const rect = marcoRef.current?.getBoundingClientRect();
    if (!rect || rect.width <= 0 || rect.height <= 0) return { x: 0, y: 0 };
    return {
      x: Math.max(0, Math.min(1, (e.clientX - rect.left) / rect.width)),
      y: Math.max(0, Math.min(1, (e.clientY - rect.top) / rect.height)),
    };
  };

  const dato = observacion.data?.modo === "personal" ? observacion.data : undefined;

  return (
    <section className="tarjeta" style={{ marginBottom: "1rem" }}>
      <div className="tarjeta-cabecera">
        <div>
          <h2>Tracking de personal y mapa de calor por cámara (en vivo)</h2>
          <p className="secundario" style={{ marginTop: ".15rem" }}>
            Detecta personas con YOLOX-s sobre la cámara fija, dibuja sus trayectorias y acumula el mapa térmico sobre el espacio real.
          </p>
        </div>
        <div className="acciones">
          {!activoEnPersonal && (camaras.data?.camaras.length ?? 0) > 0 && (
            <select
              value={camaraId}
              aria-label="Seleccionar cámara para tracking de personal"
              onChange={e => {
                setCamaraId(e.target.value);
                try { window.localStorage.setItem(CLAVE_CAMARA_PERSONAL, e.target.value); } catch { /* ignorar */ }
              }}
              style={{ maxWidth: 260, fontSize: ".84rem", padding: ".38rem .6rem" }}
            >
              {camaras.data!.camaras.map(c => (
                <option key={c.id} value={c.id}>{c.nombre}</option>
              ))}
            </select>
          )}
          {!activoEnPersonal ? (
            <button
              className="primario"
              disabled={pausado || iniciar.isPending || !estado.data}
              onClick={() => iniciar.mutate()}
            >
              <Video size={15} style={{ marginRight: 6, verticalAlign: "-2px" }} />
              {iniciar.isPending ? "Iniciando…" : "Activar cámara de personal"}
            </button>
          ) : (
            <>
              <button
                type="button"
                disabled={reiniciar.isPending}
                onClick={() => reiniciar.mutate()}
                title="Limpiar calor y trayectorias acumuladas"
              >
                <RotateCcw size={14} style={{ marginRight: 5, verticalAlign: "-2px" }} />
                Reiniciar mapa
              </button>
              <button className="peligro" disabled={detener.isPending} onClick={() => detener.mutate()}>
                <VideoOff size={15} style={{ marginRight: 6, verticalAlign: "-2px" }} />
                Detener
              </button>
            </>
          )}
        </div>
      </div>

      {iniciar.error && <p className="error" role="alert">{iniciar.error.message}</p>}
      {detener.error && <p className="error" role="alert">{detener.error.message}</p>}

      {activoEnPersonal && (
        <>
          <div className="franja-metricas" style={{ marginBottom: ".85rem" }}>
            <div className="metrica-item">
              <span className="secundario"><Users size={14} /> En escena ahora</span>
              <strong className="num">{dato?.personasActivas ?? 0}</strong>
              <small>personas detectadas</small>
            </div>
            <div className="metrica-item">
              <span className="secundario"><Route size={14} /> Trayectorias únicas</span>
              <strong className="num">{dato?.personasUnicas ?? 0}</strong>
              <small>IDs rastreados</small>
            </div>
            <div className="metrica-item">
              <span className="secundario"><Flame size={14} /> Tiempo acumulado</span>
              <strong className="num">{formatoSeg(dato?.segundosAcumulados ?? 0)}</strong>
              <small>{dato ? `${dato.inferenciaMs} ms / frame` : "Midiendo…"}</small>
            </div>
          </div>

          <div className="acciones" style={{ justifyContent: "space-between", marginBottom: ".75rem", flexWrap: "wrap", gap: ".5rem" }}>
            <div className="acciones">
              {(["ambos", "calor", "trayectorias"] as ModoVista[]).map(m => (
                <button
                  key={m}
                  type="button"
                  className={vista === m ? "primario" : undefined}
                  style={{ padding: ".38rem .75rem", fontSize: ".82rem" }}
                  onClick={() => setVista(m)}
                >
                  {m === "ambos" ? "Trayectorias + Calor" : m === "calor" ? "Solo mapa térmico" : "Solo trayectorias"}
                </button>
              ))}
            </div>
            <div className="acciones">
              <input
                type="text"
                value={nombreZona}
                onChange={e => setNombreZona(e.target.value)}
                placeholder="Nombre de zona"
                aria-label="Nombre de la zona a dibujar"
                style={{ maxWidth: 160, padding: ".35rem .55rem", fontSize: ".82rem" }}
              />
              <button
                type="button"
                className={dibujando ? "primario" : undefined}
                style={{ padding: ".38rem .75rem", fontSize: ".82rem" }}
                onClick={() => { setDibujando(v => !v); setArrastre(null); }}
              >
                <SquareDashedMousePointer size={14} style={{ marginRight: 5, verticalAlign: "-2px" }} />
                {dibujando ? "Arrastra en el video…" : "Dibujar zona"}
              </button>
            </div>
          </div>

          <div
            ref={marcoRef}
            className="marco-camara"
            style={{ cursor: dibujando ? "crosshair" : "default", touchAction: dibujando ? "none" : "auto" }}
            onPointerDown={e => {
              if (!dibujando) return;
              const p = coord(e);
              setArrastre({ x0: p.x, y0: p.y, x1: p.x, y1: p.y });
              e.currentTarget.setPointerCapture(e.pointerId);
            }}
            onPointerMove={e => {
              if (!dibujando || !arrastre) return;
              const p = coord(e);
              setArrastre({ ...arrastre, x1: p.x, y1: p.y });
            }}
            onPointerUp={() => {
              if (!dibujando || !arrastre) return;
              const x0 = Math.min(arrastre.x0, arrastre.x1);
              const y0 = Math.min(arrastre.y0, arrastre.y1);
              const x1 = Math.max(arrastre.x0, arrastre.x1);
              const y1 = Math.max(arrastre.y0, arrastre.y1);
              setArrastre(null);
              setDibujando(false);
              if (x1 - x0 >= 0.06 && y1 - y0 >= 0.06) {
                const nueva: ZonaDefinida = {
                  id: `z-${Date.now()}`,
                  nombre: nombreZona.trim() || `Zona ${zonas.length + 1}`,
                  rect: [x0, y0, x1, y1].map(v => Math.round(v * 1000) / 1000),
                };
                guardarZonas([...zonas, nueva]);
              }
            }}
          >
            <div className="hud-camara">
              <span className="hud-pill dato">
                {dibujando ? `Arrastra para marcar "${nombreZona || "Zona"}"` : `Vista: ${vista}`}
              </span>
              <span className="etiqueta">Tracking visual en vivo</span>
            </div>
            <img
              key={`${estado.data?.sesionId}-${vista}`}
              src={`/api/vision/personal/stream?vista=${vista}&sesion=${encodeURIComponent(estado.data?.sesionId ?? "personal")}`}
              alt="Tracking de personal y mapa de calor térmico en vivo"
              draggable={false}
              style={{ width: "100%", maxHeight: "62vh", objectFit: "contain", display: "block", userSelect: "none" }}
            />
            {arrastre && (
              <div
                style={{
                  position: "absolute",
                  pointerEvents: "none",
                  border: "2px dashed #f59e0b",
                  background: "rgba(245, 158, 11, 0.16)",
                  left: `${Math.min(arrastre.x0, arrastre.x1) * 100}%`,
                  top: `${Math.min(arrastre.y0, arrastre.y1) * 100}%`,
                  width: `${Math.abs(arrastre.x1 - arrastre.x0) * 100}%`,
                  height: `${Math.abs(arrastre.y1 - arrastre.y0) * 100}%`,
                }}
              />
            )}
          </div>

          <div className="pie-calor" style={{ marginTop: ".6rem" }}>
            <div className="leyenda-calor">
              <span><i className="punto-leyenda" style={{ background: "#2563eb" }} /> Tránsito bajo</span>
              <span><i className="punto-leyenda" style={{ background: "#10b981" }} /> Medio</span>
              <span><i className="punto-leyenda" style={{ background: "#f59e0b" }} /> Alto</span>
              <span><i className="punto-leyenda" style={{ background: "#dc2626" }} /> Zona caliente</span>
            </div>
          </div>

          {zonas.length > 0 && (
            <div className="tabla" style={{ marginTop: ".85rem" }}>
              <table>
                <thead>
                  <tr>
                    <th>Zona monitoreada</th>
                    <th>Visitas únicas</th>
                    <th>Permanencia</th>
                    <th />
                  </tr>
                </thead>
                <tbody>
                  {zonas.map(z => {
                    const m = dato?.zonas.find(x => x.id === z.id);
                    return (
                      <tr key={z.id}>
                        <td><strong>{z.nombre}</strong></td>
                        <td className="dato">{m?.visitas ?? 0}</td>
                        <td className="dato">{formatoSeg(m?.segundos ?? 0)}</td>
                        <td style={{ textAlign: "right" }}>
                          <button
                            type="button"
                            style={{ padding: ".25rem .45rem" }}
                            title="Eliminar zona"
                            onClick={() => guardarZonas(zonas.filter(item => item.id !== z.id))}
                          >
                            <Trash2 size={14} />
                          </button>
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          )}
        </>
      )}
    </section>
  );
}
