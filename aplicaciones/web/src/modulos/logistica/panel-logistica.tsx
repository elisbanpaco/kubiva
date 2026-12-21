"use client";
import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { api, json } from "@/servicios/api";
import { estados, type Pedido, type Operador, type Usuario } from "@/tipos/operaciones";

type Operacion = {
  id: string; largoM: number | null; anchoM: number | null; altoM: number | null;
  metodoMedicion: string | null; inspeccionUtc: string | null; cargadoUtc: string | null;
  repartidorId: string | null; incidencia: string | null;
};
type Colocacion = { id: string; x: number; y: number; z: number; largoM: number; anchoM: number; altoM: number };
type Plan = { colocadas: Colocacion[]; noColocadas: string[]; criterio: string };
type Posicion = { id: string; latitud: number; longitud: number; precisionM: number; instanteUtc: string };

export function PanelLogistica({ pedidos, usuario }: { pedidos: Pedido[]; usuario: Usuario }) {
  const cliente = useQueryClient();
  const [seleccion, elegir] = useState("");
  const [trabajadorId, elegirTrabajador] = useState(usuario.id);
  const [repartidor, asignar] = useState("");
  const [incluidos, incluir] = useState<string[]>([]);
  const consulta = useQuery({ queryKey: ["logistica"], queryFn: () => api<Operacion[]>("/logistica"), refetchInterval: 10000 });
  const repartidores = useQuery({ queryKey: ["repartidores"], queryFn: () => api<Operador[]>("/logistica/repartidores") });
  const operadores = useQuery({ queryKey: ["operadores-tracking"], queryFn: () => api<Operador[]>("/usuarios/operadores"),
    enabled: usuario.roles.some(r => ["administrador", "operario"].includes(r)) });
  const trackingTurno = useQuery({ queryKey: ["tracking-turno", trabajadorId],
    queryFn: () => api<Posicion[]>(`/logistica/tracking/${trabajadorId}`),
    enabled: !!trabajadorId && usuario.roles.some(r => ["administrador", "operario"].includes(r)),
    refetchInterval: 5000 });
  const posiciones = useQuery({ queryKey: ["posiciones", seleccion], queryFn: () => api<Posicion[]>(`/logistica/${seleccion}/posiciones`), enabled: !!seleccion, refetchInterval: 5000 });
  const pedido = pedidos.find(p => p.id === seleccion);
  const op = consulta.data?.find(o => o.id === seleccion);
  const guardar = useMutation({
    mutationFn: ({ ruta, datos }: { ruta: string; datos: unknown }) => api(`/logistica/${seleccion}/${ruta}`, json("POST", datos)),
    onSuccess: () => { void cliente.invalidateQueries({ queryKey: ["pedidos"] }); void cliente.invalidateQueries({ queryKey: ["logistica"] }); },
  });
  const plan = useMutation({ mutationFn: (datos: unknown) => api<Plan>("/logistica/plan", json("POST", datos)) });
  const gestionar = usuario.roles.some(r => ["administrador", "operario"].includes(r));

  // Resumen automático de volumen y espacio ocupado (por paquete y total acumulado).
  const medidosConDatos = (consulta.data ?? [])
    .filter(o => o.largoM != null && o.anchoM != null && o.altoM != null)
    .map(o => {
      const p = pedidos.find(x => x.id === o.id);
      const l = o.largoM!, a = o.anchoM!, h = o.altoM!;
      return {
        id: o.id,
        referencia: p?.referencia ?? o.id.slice(0, 8),
        destinatario: p?.destinatario ?? "—",
        estado: p?.estado ?? "",
        largoM: l, anchoM: a, altoM: h,
        volumenM3: l * a * h,
        areaPisoM2: l * a,
        metodo: o.metodoMedicion === "arcore_depth" ? "ARCore Depth" : "Cinta manual",
      };
    });

  const volumenTotalM3 = medidosConDatos.reduce((s, c) => s + c.volumenM3, 0);
  const areaTotalM2 = medidosConDatos.reduce((s, c) => s + c.areaPisoM2, 0);
  const alturaMaximaM = medidosConDatos.reduce((m, c) => Math.max(m, c.altoM), 0);

  const medidos = pedidos.filter(p => p.estado === "Medido");
  const seleccionados = incluidos.filter(id => medidos.some(p => p.id === id));

  return <>
    <div className="resumen">
      <section className="tarjeta">
        <span className="secundario">Paquetes medidos</span>
        <strong>{medidosConDatos.length}</strong>
      </section>
      <section className="tarjeta">
        <span className="secundario">Volumen total estimado</span>
        <strong>{volumenTotalM3.toFixed(3)} m³</strong>
        <small>{(volumenTotalM3 * 1000).toFixed(1)} litros</small>
      </section>
      <section className="tarjeta">
        <span className="secundario">Superficie en piso</span>
        <strong>{areaTotalM2.toFixed(2)} m²</strong>
      </section>
      <section className="tarjeta">
        <span className="secundario">Altura máxima</span>
        <strong>{alturaMaximaM.toFixed(2)} m</strong>
      </section>
    </div>

    <section className="tarjeta">
      <h2>Espacio estimado por paquete</h2>
      <p className="secundario">Cálculo automático a partir de las dimensiones recibidas por odometría ARCore del celular.</p>
      {!medidosConDatos.length ? (
        <p className="vacio">Aún no hay paquetes medidos. Cuando el trabajador mida una caja con el celular, sus dimensiones y volumen aparecerán aquí automáticamente.</p>
      ) : (
        <div className="tabla">
          <table>
            <thead>
              <tr><th>Referencia</th><th>Destinatario</th><th>Dimensiones (L × A × H)</th><th>Volumen</th><th>Área piso</th><th>Método</th></tr>
            </thead>
            <tbody>
              {medidosConDatos.map(c => (
                <tr key={c.id}>
                  <td><strong className="dato">{c.referencia}</strong></td>
                  <td>{c.destinatario}</td>
                  <td className="dato">{c.largoM.toFixed(2)} × {c.anchoM.toFixed(2)} × {c.altoM.toFixed(2)} m</td>
                  <td className="dato">{c.volumenM3.toFixed(4)} m³ <small>{(c.volumenM3 * 1000).toFixed(1)} L</small></td>
                  <td className="dato">{c.areaPisoM2.toFixed(2)} m²</td>
                  <td><span className="etiqueta">{c.metodo}</span></td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>

    <section className="tarjeta">
      <h2>Seguimiento, evidencia y despacho por pedido</h2>
      <label>Seleccionar pedido
        <select value={seleccion} onChange={e => { elegir(e.target.value); guardar.reset(); }}>
          <option value="">Elige un pedido para ver mapa de calor, evidencia o despachar…</option>
          {pedidos.map(p => <option key={p.id} value={p.id}>{p.referencia} — {estados[p.estado] ?? p.estado} ({p.destinatario})</option>)}
        </select>
      </label>
      {consulta.error && <p className="error">{consulta.error.message}</p>}

      {op && (
        <ul className="lista-simple" style={{ marginTop: "1rem" }}>
          {op.inspeccionUtc && (
            <li>
              <span>Última inspección: <span className="dato">{new Date(op.inspeccionUtc).toLocaleString("es-PE")}</span></span>
              <a href={`/api/logistica/${seleccion}/evidencia`} target="_blank" rel="noreferrer" style={{ color: "var(--verde)", fontWeight: 600 }}>
                Ver foto de evidencia
              </a>
            </li>
          )}
          {op.largoM != null && op.anchoM != null && op.altoM != null && (
            <li>
              <span>Dimensiones y volumen</span>
              <span className="dato">
                {op.largoM.toFixed(2)} × {op.anchoM.toFixed(2)} × {op.altoM.toFixed(2)} m · {(op.largoM * op.anchoM * op.altoM * 1000).toFixed(1)} L ({op.metodoMedicion === "arcore_depth" ? "ARCore Depth" : "Cinta manual"})
              </span>
            </li>
          )}
          {op.cargadoUtc && (
            <li>
              <span>Cruce de carga visual</span>
              <span className="dato">{new Date(op.cargadoUtc).toLocaleString("es-PE")}</span>
            </li>
          )}
        </ul>
      )}
      {op?.incidencia && <p className="aviso" style={{ marginTop: ".75rem" }}>Incidencia reportada: {op.incidencia}</p>}

      {gestionar && pedido && ["Verificado", "Medido"].includes(pedido.estado) && (
        <details style={{ marginTop: "1rem" }}>
          <summary style={{ cursor: "pointer", fontWeight: 600, fontSize: ".88rem", color: "var(--tinta-suave)" }}>
            Respaldo manual con cinta (solo si el celular no soporta ARCore Depth)
          </summary>
          <form className="formulario" style={{ marginTop: ".85rem" }} onSubmit={e => {
            e.preventDefault();
            const d = new FormData(e.currentTarget);
            guardar.mutate({ ruta: "medicion", datos: {
              largoM: Number(d.get("largoM")), anchoM: Number(d.get("anchoM")), altoM: Number(d.get("altoM")), metodo: "cinta_manual",
            } });
          }}>
            <p className="secundario ancho">En el flujo normal las medidas llegan automáticamente desde Flutter (ARCore). Usa este respaldo solo si necesitas ingresarlas o corregirlas manualmente:</p>
            {["largoM", "anchoM", "altoM"].map((n, i) => (
              <label key={n}>{["Largo (m)", "Ancho (m)", "Alto (m)"][i]}
                <input name={n} type="number" step="0.001" min="0.01" max="10" placeholder="Ej. 0.40" required />
              </label>
            ))}
            <div style={{ alignSelf: "end" }}>
              <button className="primario" disabled={guardar.isPending}>Guardar medidas manuales</button>
            </div>
          </form>
        </details>
      )}

      {gestionar && pedido?.estado === "PreparadoParaDespacho" && (
        <div className="acciones" style={{ marginTop: "1rem", alignItems: "flex-end" }}>
          <label style={{ minWidth: 240 }}>Asignar repartidor
            <select value={repartidor} onChange={e => asignar(e.target.value)}>
              <option value="">Seleccionar repartidor</option>
              {repartidores.data?.map(r => <option key={r.id} value={r.id}>{r.nombre}</option>)}
            </select>
          </label>
          <button className="primario" disabled={!repartidor || guardar.isPending}
            onClick={() => guardar.mutate({ ruta: "despachar", datos: { repartidorId: repartidor } })}>
            Despachar pedido
          </button>
        </div>
      )}
      {guardar.error && <p className="error" role="alert">{guardar.error.message}</p>}
      {guardar.isSuccess && <p className="exito" role="status">Operación guardada correctamente.</p>}
    </section>

    {gestionar && (
      <section className="tarjeta">
        <div className="tarjeta-cabecera">
          <h2>Tracking y mapa de calor del trabajador (en vivo)</h2>
          <label style={{ minWidth: 220 }}>
            <select aria-label="Seleccionar trabajador" value={trabajadorId} onChange={e => elegirTrabajador(e.target.value)}>
              {(operadores.data ?? [{ id: usuario.id, nombre: usuario.nombre }]).map(o => (
                <option key={o.id} value={o.id}>{o.nombre}</option>
              ))}
            </select>
          </label>
        </div>
        <p className="secundario">Se activa automáticamente desde que el trabajador inicia sesión en el celular. Zonas rojas indican mayor permanencia o detención.</p>
        {trackingTurno.error && <p className="error">{trackingTurno.error.message}</p>}
        {trackingTurno.data?.length
          ? <MapaCalorGps puntos={trackingTurno.data} />
          : <p className="vacio">Aún no se reciben coordenadas de turno de este trabajador. Se registrarán automáticamente al iniciar sesión en Flutter.</p>}
      </section>
    )}

    {seleccion && (
      <section className="tarjeta">
        <h2>Tracking y mapa de calor del pedido seleccionado</h2>
        <p className="secundario">Recorrido registrado específicamente durante la distribución de este pedido.</p>
        {posiciones.error && <p className="error">{posiciones.error.message}</p>}
        {posiciones.data?.length ? <MapaCalorGps puntos={posiciones.data} /> : <p className="vacio">Todavía no se han recibido coordenadas GPS para este pedido.</p>}
      </section>
    )}

    {gestionar && (
      <section className="tarjeta">
        <details>
          <summary style={{ cursor: "pointer", fontWeight: 700, fontSize: "1rem" }}>
            Simulador opcional de distribución en vehículo (vista isométrica)
          </summary>
          <p className="secundario" style={{ marginTop: ".6rem" }}>Opcional: si conoces las medidas interiores de un vehículo, calcula una distribución provisional sobre el piso.</p>
          {!medidos.length ? (
            <p className="vacio">Aún no hay pedidos en estado Medido para simular.</p>
          ) : <>
            <div className="acciones" style={{ marginBottom: "1rem" }}>
              {medidos.map(p => (
                <label key={p.id} className="check" style={{ background: "var(--superficie-suave)", padding: ".45rem .75rem", borderRadius: 8 }}>
                  <input type="checkbox" checked={incluidos.includes(p.id)}
                    onChange={e => { incluir(e.target.checked ? [...incluidos, p.id] : incluidos.filter(id => id !== p.id)); plan.reset(); }} />
                  <span className="dato">{p.referencia}</span>
                </label>
              ))}
            </div>
            <form className="formulario" onSubmit={e => {
              e.preventDefault();
              const d = new FormData(e.currentTarget);
              plan.mutate({ largoM: Number(d.get("largo")), anchoM: Number(d.get("ancho")), altoM: Number(d.get("alto")), pedidos: seleccionados });
            }}>
              {[["largo", "Largo interior (m)", "Ej. 2.50"], ["ancho", "Ancho interior (m)", "Ej. 1.60"], ["alto", "Alto interior (m)", "Ej. 1.40"]].map(([n, et, ph]) => (
                <label key={n}>{et}
                  <input type="number" step="0.01" min="0.1" max={n === "largo" ? 20 : 5} name={n} placeholder={ph} onChange={() => plan.reset()} required />
                </label>
              ))}
              <div style={{ alignSelf: "end" }}>
                <button className="primario" disabled={!seleccionados.length || plan.isPending}>Calcular distribución</button>
              </div>
            </form>
          </>}
          {plan.error && <p className="error" role="alert">{plan.error.message}</p>}
          {plan.data && <>
            <p className="secundario" style={{ marginTop: "1rem" }}>{plan.data.criterio}</p>
            <VistaCarga cajas={plan.data.colocadas} pedidos={pedidos} />
            <p style={{ marginTop: ".75rem" }}>No colocados: <strong>{plan.data.noColocadas.map(id => pedidos.find(p => p.id === id)?.referencia ?? id).join(", ") || "Ninguno"}</strong></p>
          </>}
        </details>
      </section>
    )}
  </>;
}

function VistaCarga({ cajas, pedidos }: { cajas: Colocacion[]; pedidos: Pedido[] }) {
  const proy = (x: number, y: number, z: number) => [x + y * .6, y * .5 - z];
  const puntos = cajas.flatMap(c => [proy(c.x, c.y, c.z + c.altoM), proy(c.x + c.largoM, c.y + c.anchoM, c.z)]);
  const maxX = Math.max(1, ...puntos.map(p => p[0])); const minY = Math.min(0, ...puntos.map(p => p[1])); const maxY = Math.max(1, ...puntos.map(p => p[1]));
  return <svg role="img" aria-label="Vista isométrica de las cajas distribuidas" viewBox={`-.2 ${minY - .2} ${maxX + .4} ${maxY - minY + .4}`}
    style={{ width: "100%", maxHeight: 400, background: "#edf2ef", borderRadius: 12 }}>
    {[...cajas].sort((a, b) => a.y - b.y).map((c, i) => {
      const p = (dx: number, dy: number, dz: number) => proy(c.x + dx, c.y + dy, c.z + dz).join(",");
      return <g key={c.id} stroke="#0f3329" strokeWidth=".008"><title>{pedidos.find(p => p.id === c.id)?.referencia}</title>
        <polygon fill={`hsl(${152 + i * 17} 34% 74%)`} points={`${p(0, 0, c.altoM)} ${p(c.largoM, 0, c.altoM)} ${p(c.largoM, c.anchoM, c.altoM)} ${p(0, c.anchoM, c.altoM)}`} />
        <polygon fill="#69a18c" points={`${p(0, c.anchoM, 0)} ${p(c.largoM, c.anchoM, 0)} ${p(c.largoM, c.anchoM, c.altoM)} ${p(0, c.anchoM, c.altoM)}`} />
        <polygon fill="#3d7562" points={`${p(c.largoM, 0, 0)} ${p(c.largoM, c.anchoM, 0)} ${p(c.largoM, c.anchoM, c.altoM)} ${p(c.largoM, 0, c.altoM)}`} />
      </g>;
    })}
  </svg>;
}

function distanciaMetros(a: Posicion, b: Posicion): number {
  const rad = Math.PI / 180;
  const dLat = (b.latitud - a.latitud) * rad;
  const dLon = (b.longitud - a.longitud) * rad;
  const s = Math.sin(dLat / 2) ** 2 + Math.cos(a.latitud * rad) * Math.cos(b.latitud * rad) * Math.sin(dLon / 2) ** 2;
  return 6371000 * 2 * Math.atan2(Math.sqrt(s), Math.sqrt(1 - s));
}

function MapaCalorGps({ puntos }: { puntos: Posicion[] }) {
  const minLat = Math.min(...puntos.map(p => p.latitud)); const maxLat = Math.max(...puntos.map(p => p.latitud));
  const minLon = Math.min(...puntos.map(p => p.longitud)); const maxLon = Math.max(...puntos.map(p => p.longitud));
  const cos = Math.max(.01, Math.cos((maxLat + minLat) / 2 * Math.PI / 180));
  const escala = Math.min(700 / Math.max((maxLon - minLon) * cos, .0001), 300 / Math.max(maxLat - minLat, .0001));
  const xy = (p: Posicion) => [50 + (p.longitud - minLon) * cos * escala, 345 - (p.latitud - minLat) * escala];

  // Métricas de actividad: distancia recorrida, tiempo en movimiento vs. detenido.
  let distancia = 0, segMovimiento = 0, segDetenido = 0;
  for (let i = 1; i < puntos.length; i++) {
    const d = distanciaMetros(puntos[i - 1], puntos[i]);
    const dt = Math.max(0, (Date.parse(puntos[i].instanteUtc) - Date.parse(puntos[i - 1].instanteUtc)) / 1000);
    distancia += d;
    if (dt > 0 && d / dt >= 0.35) segMovimiento += dt;
    else segDetenido += dt;
  }

  // Agrupación en celdas 24x12 para mapa de calor de permanencia.
  const celdas = new Map<string, { x: number; y: number; cuenta: number }>();
  let maxCuenta = 1;
  for (const p of puntos) {
    const [px, py] = xy(p);
    const gx = Math.round(px / 32) * 32;
    const gy = Math.round(py / 32) * 32;
    const clave = `${gx},${gy}`;
    const actual = celdas.get(clave) ?? { x: gx, y: gy, cuenta: 0 };
    actual.cuenta += 1;
    if (actual.cuenta > maxCuenta) maxCuenta = actual.cuenta;
    celdas.set(clave, actual);
  }

  const ultimo = puntos[puntos.length - 1];
  const final = xy(ultimo);
  const pctActivo = segMovimiento + segDetenido > 0
    ? Math.round((segMovimiento / (segMovimiento + segDetenido)) * 100) : 100;

  return <>
    <div className="acciones" style={{ marginBottom: ".75rem" }}>
      <span className="etiqueta">Distancia: {distancia.toFixed(1)} m</span>
      <span className="etiqueta info-pill">En movimiento: {Math.round(segMovimiento)} s ({pctActivo}%)</span>
      <span className={segDetenido > segMovimiento ? "etiqueta aviso-pill" : "etiqueta neutro-pill"}>
        Detenido: {Math.round(segDetenido)} s
      </span>
      <span className="etiqueta neutro-pill">{puntos.length} puntos</span>
    </div>
    <svg viewBox="0 0 800 400" role="img" aria-label="Mapa de calor y trayectoria GPS del trabajador" style={{ width: "100%", background: "#edf2ef", borderRadius: 12 }}>
      <defs>
        <radialGradient id="calor-alto"><stop offset="0%" stopColor="#dc2626" stopOpacity="0.62" /><stop offset="100%" stopColor="#dc2626" stopOpacity="0" /></radialGradient>
        <radialGradient id="calor-medio"><stop offset="0%" stopColor="#f59e0b" stopOpacity="0.52" /><stop offset="100%" stopColor="#f59e0b" stopOpacity="0" /></radialGradient>
        <radialGradient id="calor-bajo"><stop offset="0%" stopColor="#10b981" stopOpacity="0.42" /><stop offset="100%" stopColor="#10b981" stopOpacity="0" /></radialGradient>
      </defs>
      {Array.from(celdas.values()).map((c, i) => {
        const intensidad = c.cuenta / maxCuenta;
        const grad = intensidad > 0.65 ? "url(#calor-alto)" : intensidad > 0.3 ? "url(#calor-medio)" : "url(#calor-bajo)";
        return <circle key={i} cx={c.x} cy={c.y} r={24 + intensidad * 28} fill={grad} />;
      })}
      <text x="20" y="26" fontSize="13" fill="#4e665e">N ↑ · {minLat.toFixed(5)}…{maxLat.toFixed(5)} lat / {minLon.toFixed(5)}…{maxLon.toFixed(5)} lon</text>
      <polyline points={puntos.map(p => xy(p).join(",")).join(" ")} fill="none" stroke="#0f3329" strokeWidth="2.5" strokeLinecap="round" strokeLinejoin="round" />
      <circle cx={final[0]} cy={final[1]} r="6" fill="#14644e" stroke="#ffffff" strokeWidth="2" />
    </svg>
    <p className="secundario" style={{ marginTop: ".6rem" }}>
      Última señal: <span className="dato">{new Date(ultimo.instanteUtc).toLocaleString("es-PE")}</span> · precisión ±{ultimo.precisionM.toFixed(1)} m.
    </p>
  </>;
}
