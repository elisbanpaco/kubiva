"use client";
import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { api, json } from "@/servicios/api";
import { estados, type Operador, type Pedido, type Producto, type Usuario } from "@/tipos/operaciones";
import { FormularioPedido } from "./formulario-pedido";

export function PanelPedidos({ pedidos, productos, usuario }: { pedidos: Pedido[]; productos: Producto[]; usuario: Usuario }) {
  const cliente = useQueryClient();
  const puedePreparar = usuario.roles.some(r => ["administrador", "operario"].includes(r));
  const [formulario, mostrar] = useState(false);
  const [edicion, editar] = useState<Pedido | null>(null);
  const [seleccion, seleccionar] = useState<Pedido | null>(null);
  const [operadorId, elegirOperador] = useState(usuario.id);
  const operadores = useQuery({ queryKey: ["operadores"], queryFn: () => api<Operador[]>("/usuarios/operadores"), enabled: puedePreparar });
  const accion = useMutation({ mutationFn: ({ id, eliminar }: { id: string; eliminar: boolean }) =>
    eliminar ? api(`/pedidos/${id}`, { method: "DELETE" }) : api(`/pedidos/${id}/preparar`, json("POST", { operadorId })),
    onSuccess: () => { seleccionar(null); void cliente.invalidateQueries({ queryKey: ["pedidos"] }); } });
  return <>
    {formulario && <FormularioPedido key={edicion?.id ?? "nuevo"} productos={productos} pedido={edicion} terminar={() => { mostrar(false); editar(null); }} />}
    <section className="tarjeta"><div className="acciones" style={{ justifyContent: "space-between", marginBottom: "1rem" }}>
      <h2>Pedidos · {pedidos.length}</h2>{puedePreparar && <button className="primario" onClick={() => { editar(null); mostrar(true); }}>Nuevo pedido</button>}
    </div>
      {accion.error && <p className="error" role="alert">{accion.error.message}</p>}
      {!pedidos.length ? <p className="vacio">Cree el primer pedido para preparar sus productos.</p> : <div className="tabla"><table>
        <thead><tr><th>Referencia</th><th>Destinatario</th><th>Productos</th><th>Estado</th><th>Acciones</th></tr></thead>
        <tbody>{pedidos.map(p => <tr key={p.id}><td><strong>{p.referencia}</strong><small>{new Date(p.creadoUtc).toLocaleDateString("es-PE")}</small>
          {p.esDemo && <small>Demostración · sin aprobación real</small>}</td><td>{p.destinatario}</td><td>{p.lineas.reduce((n, l) => n + l.cantidadEsperada, 0)} unidades</td>
          <td><span className="etiqueta">{estados[p.estado] ?? p.estado}</span></td><td><div className="acciones">
            <button onClick={() => { seleccionar(p); accion.reset(); }}>Ver detalle</button>
            {puedePreparar && p.estado === "Creado" && <button onClick={() => { editar(p); mostrar(true); }}>Editar</button>}
            {usuario.roles.includes("administrador") && p.estado === "Creado" && <button className="peligro" disabled={accion.isPending}
              onClick={() => { if (window.confirm(`¿Eliminar el pedido creado ${p.referencia}?`)) accion.mutate({ id: p.id, eliminar: true }); }}>Eliminar</button>}
          </div></td></tr>)}</tbody>
      </table></div>}
    </section>
    {seleccion && <section className="tarjeta"><div className="acciones"><h2>Pedido {seleccion.referencia}</h2>
      <button onClick={() => seleccionar(null)}>Cerrar detalle</button></div>
      <p>{seleccion.destinatario} · {estados[seleccion.estado]}</p>
      <ul>{seleccion.lineas.map(l => <li key={l.productoId}>{l.producto.sku} · {l.producto.nombre}: {l.cantidadEsperada} esperados</li>)}</ul>
      {puedePreparar && seleccion.estado === "Creado" && <div className="acciones">
        <label>Responsable<select value={operadorId} onChange={e => elegirOperador(e.target.value)}>
          <option value="">Seleccionar operario</option>{operadores.data?.map(o => <option key={o.id} value={o.id}>{o.nombre}</option>)}
        </select></label><button className="primario" disabled={!operadorId || accion.isPending || !operadores.data}
          onClick={() => accion.mutate({ id: seleccion.id, eliminar: false })}>Iniciar preparación</button>
      </div>}
      {operadores.error && <p role="alert">{operadores.error.message}</p>}
      <p className="secundario">La verificación exige inspección y evidencia. Este panel no permite aprobar el pedido manualmente.</p>
    </section>}
  </>;
}
