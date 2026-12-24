"use client";
import { useEffect, useRef, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { api, json } from "@/servicios/api";
import type { Pedido, Usuario } from "@/tipos/operaciones";

type EstadoEstacion = {
  camara: { activa: boolean; error: string | null; secuencia: number; antiguedadSegundos: number | null };
  sesionId: string | null; contexto: { pedidoId: string; operadorId: string; modo: string } | null;
  roi: number[]; modelo: { version: string; clases: string[]; proveedor: string } | null;
  bloqueoModelo: string | null; error: string | null; esDemo: boolean;
};
type Observacion = {
  id: string; pedidoId: string; cantidades: Record<string, number>; estable: boolean;
  ambiguo: boolean; observaciones: number; instanteUtc: string; inferenciaMs: number;
  versionModelo: string; esDemo: boolean; motivoPendiente?: string;
  detecciones: { id?: number; clase: string; confianza: number; ambiguo: boolean; claseFijada?: boolean; caja: number[] }[];
  enSeguimiento?: { id: number; clase: string; confianza: number; claseFijada?: boolean; caja: number[] }[];
  neto?: number; bloqueado?: boolean;
};

const ROI_DEFECTO = [0.15, 0.12, 0.85, 0.88];
const CLAVE_ROI = "cargoproof.estacion.roi";
const CLAVE_CAMARA_ESTACION = "kubiva.estacion.camara";

type ListaCamaras = { camaras: { id: string; nombre: string }[]; predeterminada: string };

function leerRoiGuardado(): number[] {
  if (typeof window === "undefined") return ROI_DEFECTO;
  try {
    const raw = window.localStorage.getItem(CLAVE_ROI);
    if (!raw) return ROI_DEFECTO;
    const arr = JSON.parse(raw);
    if (Array.isArray(arr) && arr.length === 4 && arr.every(v => typeof v === "number" && v >= 0 && v <= 1)
        && arr[2] - arr[0] >= 0.1 && arr[3] - arr[1] >= 0.1) return arr;
  } catch { /* Usar valor por defecto */ }
  return ROI_DEFECTO;
}

export function PanelEstacion({ pedidos, usuario }: { pedidos: Pedido[]; usuario: Usuario }) {
  const cliente = useQueryClient();
  const esAdmin = usuario.roles.includes("administrador");
  const [pedidoId, elegir] = useState("");
  const [camaraId, setCamaraId] = useState("");
  const [roi, cambiarRoi] = useState<number[]>(ROI_DEFECTO);
  const [calibrando, activarCalibracion] = useState(false);
  const [arrastre, fijarArrastre] = useState<{ x0: number; y0: number; x1: number; y1: number } | null>(null);
  const [falloImagen, imagenFallo] = useState(false);
  const [autoRegistro, cambiarAutoRegistro] = useState(true);
  const [visible, confirmarVisible] = useState(false);
  const ultimoAutoConfirmado = useRef<string | null>(null);
  const marcoRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    cambiarRoi(leerRoiGuardado());
    try {
      const c = window.localStorage.getItem(CLAVE_CAMARA_ESTACION);
      if (c) setCamaraId(c);
    } catch { /* Ignorar */ }
  }, []);

  const camaras = useQuery({
    queryKey: ["vision-camaras"],
    queryFn: () => api<ListaCamaras>("/vision/camaras"),
    staleTime: 30_000,
  });

  useEffect(() => {
    if (!camaraId && camaras.data?.predeterminada) {
      setCamaraId(camaras.data.predeterminada);
    }
  }, [camaraId, camaras.data]);

  const guardarRoiLocal = (nuevo: number[]) => {
    const limpio = nuevo.map(v => Math.round(Math.max(0, Math.min(1, v)) * 100) / 100);
    cambiarRoi(limpio);
    try { window.localStorage.setItem(CLAVE_ROI, JSON.stringify(limpio)); } catch { /* Ignorar */ }
    return limpio;
  };

  const estado = useQuery({ queryKey: ["estacion"], queryFn: () => api<EstadoEstacion>("/vision/estado"), refetchInterval: 2000 });
  const observacion = useQuery({
    queryKey: ["observacion", estado.data?.sesionId],
    queryFn: () => api<Observacion>("/vision/observacion"),
    enabled: !!estado.data?.camara.activa && !!estado.data.modelo,
    refetchInterval: 250,
  });
  const confirmar = useMutation({
    mutationFn: (contenidoVisible: boolean) => api<{ mensaje: string; estado?: string }>("/vision/confirmar", json("POST", {
      pedidoId: estado.data?.contexto?.pedidoId, contenidoVisible,
    })),
    onSuccess: () => { void cliente.invalidateQueries({ queryKey: ["pedidos"] }); void cliente.invalidateQueries({ queryKey: ["logistica"] }); },
  });
  const accion = useMutation({
    mutationFn: async (op: { tipo: "iniciar" | "detener" | "recalibrar"; nuevoRoi?: number[] }) => {
      if (op.tipo === "detener") return api("/vision/detener", json("POST", {}));
      if (op.tipo === "recalibrar") {
        const idActivo = estado.data?.contexto?.pedidoId ?? pedidoId;
        await api("/vision/detener", json("POST", {}));
        return api("/vision/iniciar", json("POST", { pedidoId: idActivo, roi: op.nuevoRoi ?? roi, modo: "inspeccion", fuente: camaraId || undefined }));
      }
      return api("/vision/iniciar", json("POST", { pedidoId, roi: op.nuevoRoi ?? roi, modo: "inspeccion", fuente: camaraId || undefined }));
    },
    onMutate: () => { confirmarVisible(false); confirmar.reset(); ultimoAutoConfirmado.current = null; },
    onSuccess: () => { cliente.removeQueries({ queryKey: ["observacion"] }); void cliente.invalidateQueries({ queryKey: ["estacion"] }); },
  });

  const disponibles = pedidos.filter(p =>
    p.estado === "EnPreparacion" && (esAdmin || p.operadorId === usuario.id));
  const actual = pedidos.find(p => p.id === (estado.data?.contexto?.pedidoId ?? pedidoId));
  const dato = observacion.data;
  const reciente = !!dato && Date.now() - Date.parse(dato.instanteUtc) < 2500;

  const esperados: Record<string, number> = {};
  for (const linea of actual?.lineas ?? []) {
    const clase = linea.producto.claseReconocible;
    if (clase) esperados[clase] = (esperados[clase] ?? 0) + linea.cantidadEsperada;
  }
  const clases = Array.from(new Set([...Object.keys(esperados), ...Object.keys(dato?.cantidades ?? {})]));
  const clasesNoSoportadas = (actual?.lineas ?? [])
    .map(l => l.producto.claseReconocible)
    .filter((c): c is string => Boolean(c && estado.data?.modelo && !estado.data.modelo.clases.includes(c)));

  const todasConClase = Boolean(actual && actual.lineas.every(l => Boolean(l.producto.claseReconocible)));
  const coincideExacto = Boolean(
    reciente && dato?.estable && !dato.ambiguo && todasConClase && !clasesNoSoportadas.length &&
    Object.keys(esperados).length > 0 &&
    clases.every(c => (esperados[c] ?? 0) === (dato.cantidades[c] ?? 0)),
  );

  useEffect(() => {
    if (!autoRegistro || !coincideExacto || !actual || actual.estado !== "EnPreparacion") return;
    if (confirmar.isPending || ultimoAutoConfirmado.current === actual.id) return;
    ultimoAutoConfirmado.current = actual.id;
    confirmar.mutate(true);
  }, [autoRegistro, coincideExacto, actual, confirmar]);

  const coordNormalizada = (e: React.PointerEvent<HTMLDivElement>) => {
    const rect = marcoRef.current?.getBoundingClientRect();
    if (!rect || rect.width <= 0 || rect.height <= 0) return { x: 0, y: 0 };
    return {
      x: Math.max(0, Math.min(1, (e.clientX - rect.left) / rect.width)),
      y: Math.max(0, Math.min(1, (e.clientY - rect.top) / rect.height)),
    };
  };

  const roiVisible = arrastre
    ? [Math.min(arrastre.x0, arrastre.x1), Math.min(arrastre.y0, arrastre.y1), Math.max(arrastre.x0, arrastre.x1), Math.max(arrastre.y0, arrastre.y1)]
    : (estado.data?.roi ?? roi);

  return <>
    {estado.isPending && <p role="status">Conectando con el motor de visión…</p>}
    {estado.error && <p className="error" role="alert">{estado.error.message}</p>}

    <section className="tarjeta" style={{ padding: "1rem 1.2rem", marginBottom: "1rem" }}>
      <div className="barra-estacion">
        <label>Pedido en preparación
          <select value={pedidoId} onChange={e => elegir(e.target.value)} disabled={estado.data?.camara.activa}>
            <option value="">{disponibles.length ? "Seleccionar pedido…" : "Sin pedidos en preparación"}</option>
            {disponibles.map(p => <option key={p.id} value={p.id}>{p.referencia} — {p.destinatario}</option>)}
          </select>
        </label>
        {(camaras.data?.camaras.length ?? 0) > 1 && (
          <label>Cámara
            <select
              value={camaraId}
              disabled={estado.data?.camara.activa}
              onChange={e => {
                setCamaraId(e.target.value);
                try { window.localStorage.setItem(CLAVE_CAMARA_ESTACION, e.target.value); } catch { /* Ignorar */ }
              }}
            >
              {camaras.data!.camaras.map(c => (
                <option key={c.id} value={c.id}>{c.nombre}</option>
              ))}
            </select>
          </label>
        )}
        <div className="acciones">
          {!estado.data?.camara.activa ? (
            <button className="primario" disabled={!pedidoId || !estado.data || accion.isPending} onClick={() => accion.mutate({ tipo: "iniciar" })}>
              {accion.isPending ? "Iniciando…" : "Iniciar cámara"}
            </button>
          ) : (
            <button className="peligro" disabled={accion.isPending} onClick={() => { activarCalibracion(false); accion.mutate({ tipo: "detener" }); }}>
              Detener cámara
            </button>
          )}
        </div>
      </div>

      <div className="acciones" style={{ marginTop: ".7rem", justifyContent: "space-between" }}>
        <div className="acciones">
          <label className="check" style={{ fontSize: ".84rem" }}>
            <input type="checkbox" checked={autoRegistro} onChange={e => cambiarAutoRegistro(e.target.checked)} />
            Auto-verificar al coincidir (dispara trigger al celular)
          </label>
        </div>
        <div className="acciones">
          {estado.data?.modelo && <span className="etiqueta">{estado.data.modelo.version}</span>}
          {estado.data?.camara.activa && (
            <button
              type="button"
              className={calibrando ? "primario" : undefined}
              style={{ padding: ".38rem .7rem", fontSize: ".82rem" }}
              onClick={() => { activarCalibracion(v => !v); fijarArrastre(null); }}
            >
              {calibrando ? "Arrastra sobre el video…" : "Dibujar zona de caja"}
            </button>
          )}
          <button
            type="button"
            style={{ padding: ".38rem .65rem", fontSize: ".82rem" }}
            disabled={accion.isPending}
            onClick={() => {
              const limpio = guardarRoiLocal(ROI_DEFECTO);
              if (estado.data?.camara.activa) accion.mutate({ tipo: "recalibrar", nuevoRoi: limpio });
            }}
          >
            Restablecer zona
          </button>
        </div>
      </div>

      {accion.error && <p className="error" role="alert">{accion.error.message}</p>}
      {estado.data?.camara.error && <p className="error" role="alert">{estado.data.camara.error}</p>}
      {estado.data?.error && <p className="error" role="alert">{estado.data.error}</p>}
      {estado.data?.bloqueoModelo && <p className="aviso" style={{ marginTop: ".6rem", marginBottom: 0 }}>{estado.data.bloqueoModelo}</p>}
    </section>

    <div className="cabina-estacion">
      <section className="tarjeta">
        {estado.data?.camara.activa ? (
          <div
            ref={marcoRef}
            className="marco-camara"
            style={{ cursor: calibrando ? "crosshair" : "default", touchAction: calibrando ? "none" : "auto" }}
            onPointerDown={e => {
              if (!calibrando) return;
              const p = coordNormalizada(e);
              fijarArrastre({ x0: p.x, y0: p.y, x1: p.x, y1: p.y });
              e.currentTarget.setPointerCapture(e.pointerId);
            }}
            onPointerMove={e => {
              if (!calibrando || !arrastre) return;
              const p = coordNormalizada(e);
              fijarArrastre({ ...arrastre, x1: p.x, y1: p.y });
            }}
            onPointerUp={() => {
              if (!calibrando || !arrastre) return;
              const x0 = Math.min(arrastre.x0, arrastre.x1);
              const y0 = Math.min(arrastre.y0, arrastre.y1);
              const x1 = Math.max(arrastre.x0, arrastre.x1);
              const y1 = Math.max(arrastre.y0, arrastre.y1);
              fijarArrastre(null);
              activarCalibracion(false);
              if (x1 - x0 >= 0.12 && y1 - y0 >= 0.12) {
                const limpio = guardarRoiLocal([x0, y0, x1, y1]);
                accion.mutate({ tipo: "recalibrar", nuevoRoi: limpio });
              }
            }}
          >
            <div className="hud-camara">
              <span className="hud-pill dato">
                {calibrando ? "Arrastra el mouse para marcar tu caja" : dato ? `${dato.inferenciaMs} ms · ${dato.observaciones}/5` : "Iniciando visión…"}
              </span>
              <span className={coincideExacto ? "etiqueta" : reciente && dato?.estable ? "etiqueta info-pill" : "etiqueta aviso-pill"}>
                {coincideExacto ? "Coincide · Verificando" : reciente && dato?.estable ? "Escena estable" : "Esperando estabilidad"}
              </span>
            </div>
            <img
              src={`/api/vision/stream?sesion=${encodeURIComponent(estado.data.sesionId ?? "activa")}`}
              alt="Vista cenital en vivo de la estación de inspección"
              draggable={false}
              onError={() => imagenFallo(true)}
              onLoad={() => imagenFallo(false)}
              style={{ width: "100%", maxHeight: "60vh", objectFit: "contain", display: "block", userSelect: "none" }}
            />
            {reciente && dato.enSeguimiento?.map((d) => (
              <div key={`seg-${d.id}`} style={{
                position: "absolute", pointerEvents: "none",
                left: `${d.caja[0] * 100}%`, top: `${d.caja[1] * 100}%`,
                width: `${(d.caja[2] - d.caja[0]) * 100}%`, height: `${(d.caja[3] - d.caja[1]) * 100}%`,
                border: `2px dashed ${d.claseFijada ? "#38bdf8" : "#94a3b8"}`, borderRadius: 4,
              }}>
                <span style={{ background: d.claseFijada ? "#0369a1" : "#334155", color: "#fff", fontSize: 11, padding: "2px 6px", borderRadius: 4 }}>
                  #{d.id} {d.clase}{d.claseFijada ? " ✓" : ""} · {Math.round(d.confianza * 100)}%
                </span>
              </div>
            ))}
            {reciente && dato.detecciones.map((d, i) => (
              <div key={d.id ?? i} style={{
                position: "absolute", pointerEvents: "none",
                left: `${d.caja[0] * 100}%`, top: `${d.caja[1] * 100}%`,
                width: `${(d.caja[2] - d.caja[0]) * 100}%`, height: `${(d.caja[3] - d.caja[1]) * 100}%`,
                border: `2px solid ${d.ambiguo ? "#f59e0b" : "#34d399"}`, borderRadius: 4,
              }}>
                <span style={{ background: "#0f3329", color: "#fff", fontSize: 11, padding: "2px 6px", borderRadius: 4 }}>
                  {d.id ? `#${d.id} ` : ""}{d.clase}{d.claseFijada ? " ✓" : ""} · {Math.round(d.confianza * 100)}%
                </span>
              </div>
            ))}
            <div style={{
              position: "absolute", pointerEvents: "none",
              border: `2px dashed ${calibrando ? "#f59e0b" : "#34d399"}`, borderRadius: 6,
              background: calibrando ? "rgba(245, 158, 11, .12)" : "transparent",
              left: `${roiVisible[0] * 100}%`, top: `${roiVisible[1] * 100}%`,
              width: `${(roiVisible[2] - roiVisible[0]) * 100}%`, height: `${(roiVisible[3] - roiVisible[1]) * 100}%`,
            }}>
              <span style={{ position: "absolute", bottom: 6, left: 8, background: "rgba(15,51,41,.82)", color: "#fff", fontSize: 11, padding: "2px 7px", borderRadius: 4 }}>
                Zona de caja · cuenta si el centro está dentro
              </span>
            </div>
          </div>
        ) : (
          <div className="vacio" style={{ padding: "3rem 1.5rem" }}>
            <img src="/marca/vacio.webp" alt="" width={84} height={84} style={{ margin: "0 auto .75rem", borderRadius: 12, display: "block" }} />
            <strong>Cámara en espera</strong>
            <p className="secundario" style={{ margin: ".35rem auto 0" }}>
              Elige un pedido arriba y pulsa <strong>Iniciar cámara</strong> para ver la mesa en vivo.
            </p>
          </div>
        )}
        {falloImagen && estado.data?.camara.activa && <p role="status" className="secundario" style={{ marginTop: ".5rem" }}>Esperando fotograma…</p>}
        {observacion.error && <p className="aviso" style={{ marginTop: ".6rem", marginBottom: 0 }}>{observacion.error.message}</p>}
      </section>

      <section className="tarjeta">
        <div className="tarjeta-cabecera" style={{ marginBottom: ".7rem" }}>
          <h2>{actual ? `Pedido ${actual.referencia}` : "Contenido esperado"}</h2>
          {actual && <span className="etiqueta neutro-pill">{actual.destinatario}</span>}
        </div>

        {clasesNoSoportadas.length > 0 && (
          <p className="aviso">
            <strong>Clase no soportada por COCO:</strong> <span className="dato">{clasesNoSoportadas.join(", ")}</span>. Usa un pedido con <span className="dato">cell phone</span>, <span className="dato">mouse</span>, <span className="dato">keyboard</span> o <span className="dato">laptop</span>.
          </p>
        )}
        {dato?.motivoPendiente && <p className="aviso">{dato.motivoPendiente}</p>}

        {!actual ? (
          <p className="secundario">Selecciona un pedido en la barra superior para ver los productos requeridos.</p>
        ) : (
          <div className="tabla">
            <table>
              <thead><tr><th>Clase IA</th><th>Pedido</th><th>En caja</th><th>Estado</th></tr></thead>
              <tbody>
                {clases.map(clase => {
                  const esperado = esperados[clase] ?? 0;
                  const observado = dato?.cantidades[clase] ?? 0;
                  const ok = reciente && observado === esperado;
                  return (
                    <tr key={clase}>
                      <td className="dato">{clase}</td>
                      <td className="num">{esperado}</td>
                      <td className="num">{!estado.data?.camara.activa ? "—" : reciente ? observado : "…"}</td>
                      <td>
                        <span className={!estado.data?.camara.activa ? "etiqueta neutro-pill" : ok ? "etiqueta" : "etiqueta aviso-pill"}>
                          {!estado.data?.camara.activa ? "En espera" : !reciente ? "Analizando" : ok ? "Coincide" : observado < esperado ? `Faltan ${esperado - observado}` : `+${observado - esperado} extra`}
                        </span>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}

        {actual?.lineas.some(l => !l.producto.claseReconocible) && (
          <p className="aviso" style={{ marginTop: ".75rem" }}>Hay productos sin clase IA asignada; no se aprobará automáticamente.</p>
        )}

        {!autoRegistro && estado.data?.camara.activa && (
          <div style={{ marginTop: ".85rem" }}>
            <label className="check" style={{ marginBottom: ".65rem" }}>
              <input type="checkbox" checked={visible} onChange={e => confirmarVisible(e.target.checked)} />
              Confirmo visibilidad dentro de la caja.
            </label>
            <button className="primario" style={{ width: "100%" }}
              disabled={!visible || !reciente || confirmar.isPending || !actual || actual.estado !== "EnPreparacion"}
              onClick={() => confirmar.mutate(visible)}>
              Guardar inspección y evidencia
            </button>
          </div>
        )}

        {confirmar.error && <p className="error" role="alert">{confirmar.error.message}</p>}
        {confirmar.data && (
          <p className="exito" role="status">
            {confirmar.data.mensaje} {confirmar.data.estado === "Verificado" ? "· Trigger enviado al celular." : ""}
          </p>
        )}
      </section>
    </div>
  </>;
}
