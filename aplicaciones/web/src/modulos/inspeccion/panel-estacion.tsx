"use client";
import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { api, json } from "@/servicios/api";
import type { Pedido, Usuario } from "@/tipos/operaciones";

type EstadoEstacion = {
  camara: { activa: boolean; error: string | null; secuencia: number; antiguedadSegundos: number | null };
  sesionId: string | null; contexto: { pedidoId: string; operadorId: string } | null;
  roi: number[]; modelo: { version: string; clases: string[]; proveedor: string } | null;
  bloqueoModelo: string | null; error: string | null; esDemo: boolean;
};
type Observacion = {
  id: string; pedidoId: string; cantidades: Record<string, number>; estable: boolean;
  ambiguo: boolean; observaciones: number; instanteUtc: string; inferenciaMs: number;
  versionModelo: string; esDemo: boolean; motivoPendiente?: string;
  detecciones: { clase: string; confianza: number; ambiguo: boolean; caja: number[] }[];
};

export function PanelEstacion({ pedidos, usuario }: { pedidos: Pedido[]; usuario: Usuario }) {
  const cliente = useQueryClient();
  const [pedidoId, elegir] = useState("");
  const [roi, cambiarRoi] = useState([0, 0, 1, 1]);
  const [falloImagen, imagenFallo] = useState(false);
  const estado = useQuery({ queryKey: ["estacion"], queryFn: () => api<EstadoEstacion>("/vision/estado"), refetchInterval: 2000 });
  const observacion = useQuery({ queryKey: ["observacion", estado.data?.sesionId],
    queryFn: () => api<Observacion>("/vision/observacion"),
    enabled: !!estado.data?.camara.activa && !!estado.data.modelo, refetchInterval: 1000 });
  const accion = useMutation({ mutationFn: (iniciar: boolean) => iniciar ? api("/vision/iniciar", json("POST", { pedidoId, roi }))
    : api("/vision/detener", json("POST", {})), onSuccess: () => {
      cliente.removeQueries({ queryKey: ["observacion"] }); void cliente.invalidateQueries({ queryKey: ["estacion"] });
    } });
  const disponibles = pedidos.filter(p => p.estado === "EnPreparacion" && p.operadorId === usuario.id);
  const actual = pedidos.find(p => p.id === estado.data?.contexto?.pedidoId);
  const dato = observacion.data;
  const reciente = !!dato && Date.now() - Date.parse(dato.instanteUtc) < 2500;
  const esperados: Record<string, number> = {};
  for (const linea of actual?.lineas ?? []) {
    const clase = linea.producto.claseReconocible;
    if (clase) esperados[clase] = (esperados[clase] ?? 0) + linea.cantidadEsperada;
  }
  const clases = Array.from(new Set([...Object.keys(esperados), ...Object.keys(dato?.cantidades ?? {})]));
  return <>
    <div className="aviso">La estación muestra observaciones. La confirmación y el almacenamiento de evidencia están pendientes de integración; este panel no verifica pedidos.</div>
    {estado.isPending && <p role="status">Consultando motor de visión…</p>}
    {estado.error && <p className="error" role="alert">{estado.error.message}</p>}
    <section className="tarjeta"><h2>Estación de inspección</h2>
      <div className="formulario">
        <label>Pedido bajo su responsabilidad<select value={pedidoId} onChange={e => elegir(e.target.value)} disabled={estado.data?.camara.activa}>
          <option value="">Seleccionar pedido en preparación</option>{disponibles.map(p => <option key={p.id} value={p.id}>{p.referencia}{p.esDemo ? " (demo)" : ""}</option>)}
        </select></label><label>Operador<input readOnly value={usuario.nombre} /></label>
        <div className="ancho"><small>Región de la caja, coordenadas normalizadas entre 0 y 1.</small><div className="formulario">
          {["Izquierda", "Arriba", "Derecha", "Abajo"].map((nombre, indice) => <label key={nombre}>{nombre}
            <input type="number" min={0} max={1} step={0.01} value={roi[indice]} disabled={estado.data?.camara.activa}
              onChange={e => cambiarRoi(roi.map((v, i) => i === indice ? Number(e.target.value) : v))} /></label>)}
        </div></div>
        <div className="acciones ancho"><button className="primario" disabled={!pedidoId || !estado.data || estado.data.camara.activa || accion.isPending}
          onClick={() => accion.mutate(true)}>Iniciar cámara</button>
          <button disabled={!estado.data?.sesionId || accion.isPending} onClick={() => accion.mutate(false)}>Detener y liberar estación</button></div>
      </div>
      {accion.error && <p className="error" role="alert">{accion.error.message}</p>}
      {estado.data?.camara.error && <p className="error" role="alert">{estado.data.camara.error}</p>}
      {estado.data?.error && <p className="error" role="alert">{estado.data.error}</p>}
      {estado.data?.bloqueoModelo && <p className="aviso">{estado.data.bloqueoModelo}</p>}
      {estado.data?.esDemo && <p className="aviso">Fuente de demostración: sus imágenes no pueden aprobar una operación real.</p>}
      {estado.data?.modelo && <p className="secundario">Modelo {estado.data.modelo.version} · {estado.data.modelo.proveedor} · Clases: {estado.data.modelo.clases.join(", ")}</p>}
    </section>
    {estado.data?.camara.activa && <section className="tarjeta"><h2>{actual ? `Pedido ${actual.referencia}` : "Previsualización de la cámara"}</h2>
      <div style={{ position: "relative", maxWidth: 960, background: "#13281f", borderRadius: 8, overflow: "hidden" }}>
        <img src={`/api/vision/fotograma?secuencia=${estado.data.camara.secuencia}`} alt="Contenido actual de la región de inspección"
          onError={() => imagenFallo(true)} onLoad={() => imagenFallo(false)} style={{ width: "100%", display: "block" }} />
        {reciente && dato.detecciones.map((d, i) => <div key={i} style={{ position: "absolute", pointerEvents: "none",
          left: `${d.caja[0] * 100}%`, top: `${d.caja[1] * 100}%`, width: `${(d.caja[2] - d.caja[0]) * 100}%`,
          height: `${(d.caja[3] - d.caja[1]) * 100}%`, border: `2px solid ${d.ambiguo ? "#ffb53f" : "#3ce29f"}` }}>
          <span style={{ background: "#123c30", color: "white", fontSize: 12 }}>{d.clase} · {d.confianza.toFixed(2)}</span>
        </div>)}
        <div style={{ position: "absolute", pointerEvents: "none", border: "2px dashed white", left: `${estado.data.roi[0] * 100}%`,
          top: `${estado.data.roi[1] * 100}%`, width: `${(estado.data.roi[2] - estado.data.roi[0]) * 100}%`, height: `${(estado.data.roi[3] - estado.data.roi[1]) * 100}%` }} />
      </div>
      {falloImagen && <p role="status">La cámara todavía no entregó una imagen disponible.</p>}
      {observacion.error && <p className="aviso">{observacion.error.message}</p>}
      {dato && <><p><span className="etiqueta">{reciente && dato.estable ? "Escena estable" : "Observación pendiente"}</span>
        {" "}{dato.observaciones}/5 observaciones · {dato.inferenciaMs} ms de inferencia</p>
        {dato.motivoPendiente && <p className="aviso">{dato.motivoPendiente}</p>}
        <div className="tabla"><table><thead><tr><th>Clase</th><th>Esperado</th><th>Observado</th><th>Diferencia</th></tr></thead>
          <tbody>{clases.map(clase => { const esperado = esperados[clase] ?? 0; const observado = dato.cantidades[clase] ?? 0;
            return <tr key={clase}><td>{clase}</td><td>{esperado}</td><td>{reciente ? observado : "Desactualizado"}</td>
              <td>{!reciente ? "Pendiente" : observado === esperado ? "Coincide" : observado < esperado ? `${esperado - observado} faltantes` : `${observado - esperado} sobrantes / inesperados`}</td></tr>; })}</tbody>
        </table></div></>}
      {actual?.lineas.some(l => !l.producto.claseReconocible) && <p className="aviso">Hay productos sin clase reconocible. La inspección no puede aprobarse automáticamente.</p>}
      <p className="secundario">Muestre objetos separados y visibles. El detector puede omitir clases desconocidas y no ve contenido oculto; una clase tampoco distingue SKUs de aspecto idéntico.</p>
    </section>}
  </>;
}
