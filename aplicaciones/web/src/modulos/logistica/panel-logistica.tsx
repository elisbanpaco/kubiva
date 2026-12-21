"use client";
import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { api, json } from "@/servicios/api";
import type { Pedido, Operador, Usuario } from "@/tipos/operaciones";

type Operacion = { id: string; largoM: number | null; anchoM: number | null; altoM: number | null;
  metodoMedicion: string | null; inspeccionUtc: string | null; cargadoUtc: string | null; repartidorId: string | null; incidencia: string | null };
type Colocacion = { id: string; x: number; y: number; z: number; largoM: number; anchoM: number; altoM: number };
type Plan = { colocadas: Colocacion[]; noColocadas: string[]; criterio: string };
type Posicion = { id: string; latitud: number; longitud: number; precisionM: number; instanteUtc: string };

export function PanelLogistica({ pedidos, usuario }: { pedidos: Pedido[]; usuario: Usuario }) {
  const cliente = useQueryClient();
  const [seleccion, elegir] = useState("");
  const [repartidor, asignar] = useState("");
  const [incluidos, incluir] = useState<string[]>([]);
  const consulta = useQuery({ queryKey: ["logistica"], queryFn: () => api<Operacion[]>("/logistica"), refetchInterval: 10000 });
  const repartidores = useQuery({ queryKey: ["repartidores"], queryFn: () => api<Operador[]>("/logistica/repartidores") });
  const posiciones = useQuery({ queryKey: ["posiciones", seleccion], queryFn: () => api<Posicion[]>(`/logistica/${seleccion}/posiciones`), enabled: !!seleccion, refetchInterval: 5000 });
  const pedido = pedidos.find(p => p.id === seleccion);
  const op = consulta.data?.find(o => o.id === seleccion);
  const guardar = useMutation({ mutationFn: ({ ruta, datos }: { ruta: string; datos: unknown }) => api(`/logistica/${seleccion}/${ruta}`, json("POST", datos)),
    onSuccess: () => { void cliente.invalidateQueries({ queryKey: ["pedidos"] }); void cliente.invalidateQueries({ queryKey: ["logistica"] }); } });
  const plan = useMutation({ mutationFn: (datos: unknown) => api<Plan>("/logistica/plan", json("POST", datos)) });
  const gestionar = usuario.roles.some(r => ["administrador", "operario"].includes(r));
  const seleccionados = incluidos.filter(id => pedidos.some(p => p.id === id && p.estado === "Medido"));
  return <>
    <section className="tarjeta"><h2>Paquetes y transporte</h2>
      <label>Pedido<select value={seleccion} onChange={e => { elegir(e.target.value); guardar.reset(); }}><option value="">Seleccione un pedido</option>
        {pedidos.map(p => <option key={p.id} value={p.id}>{p.referencia} · {p.estado}</option>)}</select></label>
      {consulta.error && <p className="error">{consulta.error.message}</p>}
      {op?.inspeccionUtc && <p>Última inspección: {new Date(op.inspeccionUtc).toLocaleString("es-PE")} · <a href={`/api/logistica/${seleccion}/evidencia`} target="_blank" rel="noreferrer">Abrir foto privada</a></p>}
      {op?.largoM && <p>Medidas: {op.largoM} × {op.anchoM} × {op.altoM} m · {op.metodoMedicion}</p>}
      {op?.cargadoUtc && <p>Carga visual registrada: {new Date(op.cargadoUtc).toLocaleString("es-PE")}</p>}
      {op?.incidencia && <p className="aviso">Incidencia: {op.incidencia}</p>}
      {gestionar && pedido && ["Verificado", "Medido"].includes(pedido.estado) && <form className="formulario" onSubmit={e => {
        e.preventDefault(); const d = new FormData(e.currentTarget); guardar.mutate({ ruta: "medicion", datos: {
          largoM: Number(d.get("largoM")), anchoM: Number(d.get("anchoM")), altoM: Number(d.get("altoM")), metodo: "cinta_manual" } });
      }}><p className="ancho">Medición con cinta para contrastar el resultado del celular. Se registra explícitamente como manual.</p>
        {["largoM", "anchoM", "altoM"].map((n, i) => <label key={n}>{["Largo", "Ancho", "Alto"][i]} en metros<input name={n} type="number" step="0.001" min="0.01" max="10" required /></label>)}
        <div><button disabled={guardar.isPending}>Guardar medición manual</button></div></form>}
      {gestionar && pedido?.estado === "PreparadoParaDespacho" && <div className="acciones"><label>Repartidor<select value={repartidor} onChange={e => asignar(e.target.value)}>
        <option value="">Seleccionar</option>{repartidores.data?.map(r => <option key={r.id} value={r.id}>{r.nombre}</option>)}</select></label>
        <button disabled={!repartidor || guardar.isPending} onClick={() => guardar.mutate({ ruta: "despachar", datos: { repartidorId: repartidor } })}>Despachar</button></div>}
      {guardar.error && <p className="error" role="alert">{guardar.error.message}</p>}{guardar.isSuccess && <p role="status">Operación guardada.</p>}
    </section>
    {gestionar && <section className="tarjeta"><h2>Distribución provisional del vehículo</h2><p>Una caja por pedido, sobre el piso. Seleccione pedidos medidos.</p>
      {pedidos.filter(p => p.estado === "Medido").map(p => <label key={p.id} className="check"><input type="checkbox" checked={incluidos.includes(p.id)}
        onChange={e => { incluir(e.target.checked ? [...incluidos, p.id] : incluidos.filter(id => id !== p.id)); plan.reset(); }} />{p.referencia}</label>)}
      <form className="formulario" onSubmit={e => { e.preventDefault(); const d = new FormData(e.currentTarget);
        plan.mutate({ largoM: Number(d.get("largo")), anchoM: Number(d.get("ancho")), altoM: Number(d.get("alto")), pedidos: seleccionados }); }}>
        {["largo", "ancho", "alto"].map(n => <label key={n}>{n} interior en metros<input type="number" step="0.01" min="0.1" max={n === "largo" ? 20 : 5} name={n} onChange={() => plan.reset()} required /></label>)}
        <div><button className="primario" disabled={!seleccionados.length || plan.isPending}>Calcular distribución</button></div></form>
      {plan.error && <p className="error" role="alert">{plan.error.message}</p>}
      {plan.data && <><p>{plan.data.criterio}</p><VistaCarga cajas={plan.data.colocadas} pedidos={pedidos} />
        <p>No colocados: {plan.data.noColocadas.map(id => pedidos.find(p => p.id === id)?.referencia ?? id).join(", ") || "Ninguno"}</p>
        <ul>{plan.data.colocadas.map(c => <li key={c.id}>{pedidos.find(p => p.id === c.id)?.referencia}: posición ({c.x.toFixed(2)}, {c.y.toFixed(2)}, {c.z.toFixed(2)}) m · {c.largoM} × {c.anchoM} × {c.altoM} m</li>)}</ul></>}
    </section>}
    {seleccion && <section className="tarjeta"><h2>Seguimiento GPS</h2><p>Mapa local de coordenadas, sin cartografía externa. Últimas 2.000 posiciones; actualización cada 5 segundos.</p>
      {posiciones.error && <p className="error">{posiciones.error.message}</p>}
      {posiciones.data?.length ? <RutaGps puntos={posiciones.data} /> : <p>No hay posiciones recibidas para este pedido.</p>}
    </section>}
  </>;
}

function VistaCarga({ cajas, pedidos }: { cajas: Colocacion[]; pedidos: Pedido[] }) {
  const proy = (x: number, y: number, z: number) => [x + y * .6, y * .5 - z];
  const puntos = cajas.flatMap(c => [proy(c.x, c.y, c.z + c.altoM), proy(c.x + c.largoM, c.y + c.anchoM, c.z)]);
  const maxX = Math.max(1, ...puntos.map(p => p[0])); const minY = Math.min(0, ...puntos.map(p => p[1])); const maxY = Math.max(1, ...puntos.map(p => p[1]));
  return <svg role="img" aria-label="Vista isométrica de las cajas distribuidas" viewBox={`-.2 ${minY - .2} ${maxX + .4} ${maxY - minY + .4}`} style={{ width: "100%", maxHeight: 420, background: "#f4f7f5" }}>
    {[...cajas].sort((a, b) => a.y - b.y).map((c, i) => {
      const p = (dx: number, dy: number, dz: number) => proy(c.x + dx, c.y + dy, c.z + dz).join(",");
      return <g key={c.id} stroke="#184d40" strokeWidth=".008"><title>{pedidos.find(p => p.id === c.id)?.referencia}</title>
        <polygon fill={`hsl(${145 + i * 19} 35% 75%)`} points={`${p(0, 0, c.altoM)} ${p(c.largoM, 0, c.altoM)} ${p(c.largoM, c.anchoM, c.altoM)} ${p(0, c.anchoM, c.altoM)}`} />
        <polygon fill="#69a18c" points={`${p(0, c.anchoM, 0)} ${p(c.largoM, c.anchoM, 0)} ${p(c.largoM, c.anchoM, c.altoM)} ${p(0, c.anchoM, c.altoM)}`} />
        <polygon fill="#427c69" points={`${p(c.largoM, 0, 0)} ${p(c.largoM, c.anchoM, 0)} ${p(c.largoM, c.anchoM, c.altoM)} ${p(c.largoM, 0, c.altoM)}`} />
      </g>;
    })}
  </svg>;
}

function RutaGps({ puntos }: { puntos: Posicion[] }) {
  const minLat = Math.min(...puntos.map(p => p.latitud)); const maxLat = Math.max(...puntos.map(p => p.latitud));
  const minLon = Math.min(...puntos.map(p => p.longitud)); const maxLon = Math.max(...puntos.map(p => p.longitud));
  const cos = Math.max(.01, Math.cos((maxLat + minLat) / 2 * Math.PI / 180));
  const escala = Math.min(700 / Math.max((maxLon - minLon) * cos, .0001), 300 / Math.max(maxLat - minLat, .0001));
  const xy = (p: Posicion) => [40 + (p.longitud - minLon) * cos * escala, 340 - (p.latitud - minLat) * escala];
  const ultimo = puntos[puntos.length - 1]; const final = xy(ultimo);
  return <><svg viewBox="0 0 800 400" role="img" aria-label="Trayectoria GPS recibida, norte hacia arriba" style={{ width: "100%", background: "#edf4ef" }}>
    <text x="20" y="25" fontSize="15">N ↑ · {minLat.toFixed(5)}…{maxLat.toFixed(5)} lat / {minLon.toFixed(5)}…{maxLon.toFixed(5)} lon</text>
    <polyline points={puntos.map(p => xy(p).join(",")).join(" ")} fill="none" stroke="#14644e" strokeWidth="3" />
    <circle cx={final[0]} cy={final[1]} r="6" fill="#cb612c" />
  </svg><p>Última recepción: {new Date(ultimo.instanteUtc).toLocaleString("es-PE")} · precisión declarada ±{ultimo.precisionM.toFixed(1)} m.</p></>;
}
