"use client";
import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { api, json } from "@/servicios/api";
import { estados, type Operador, type Pedido, type Producto, type Usuario } from "@/tipos/operaciones";
import { FormularioPedido } from "./formulario-pedido";

function claseEstado(estado: string): string {
  if (estado === "Incidencia") return "etiqueta error-pill";
  if (estado === "EnPreparacion" || estado === "Creado") return "etiqueta aviso-pill";
  if (estado === "EnDistribucion" || estado === "PreparadoParaDespacho") return "etiqueta info-pill";
  return "etiqueta";
}

export function PanelPedidos({ pedidos, productos, usuario }: { pedidos: Pedido[]; productos: Producto[]; usuario: Usuario }) {
  const cliente = useQueryClient();
  const puedePreparar = usuario.roles.some(r => ["administrador", "operario"].includes(r));
  const [formulario, mostrar] = useState(false);
  const [edicion, editar] = useState<Pedido | null>(null);
  const [seleccion, seleccionar] = useState<Pedido | null>(null);
  const [operadorId, elegirOperador] = useState(usuario.id);
  const operadores = useQuery({ queryKey: ["operadores"], queryFn: () => api<Operador[]>("/usuarios/operadores"), enabled: puedePreparar });
  const accion = useMutation({
    mutationFn: ({ id, eliminar }: { id: string; eliminar: boolean }) =>
      eliminar ? api(`/pedidos/${id}`, { method: "DELETE" }) : api(`/pedidos/${id}/preparar`, json("POST", { operadorId })),
    onSuccess: () => { seleccionar(null); void cliente.invalidateQueries({ queryKey: ["pedidos"] }); },
  });

  return <>
    {formulario && <FormularioPedido key={edicion?.id ?? "nuevo"} productos={productos} pedido={edicion} terminar={() => { mostrar(false); editar(null); }} />}
    <section className="tarjeta">
      <div className="tarjeta-cabecera">
        <h2>Pedidos ({pedidos.length})</h2>
        {puedePreparar && <button className="primario" onClick={() => { editar(null); mostrar(true); }}>Nuevo pedido</button>}
      </div>
      {accion.error && <p className="error" role="alert">{accion.error.message}</p>}
      {!pedidos.length ? <p className="vacio">Todavía no hay pedidos. Crea el primero para iniciar la inspección y despacho.</p> : (
        <div className="tabla">
          <table>
            <thead>
              <tr><th>Referencia</th><th>Destinatario</th><th>Cantidad</th><th>Estado</th><th>Acciones</th></tr>
            </thead>
            <tbody>
              {pedidos.map(p => (
                <tr key={p.id}>
                  <td>
                    <strong className="dato">{p.referencia}</strong>
                    <small>{new Date(p.creadoUtc).toLocaleDateString("es-PE")}</small>
                    {p.esDemo && <small>Demostración · sin aprobación real</small>}
                  </td>
                  <td>{p.destinatario}</td>
                  <td className="num">{p.lineas.reduce((n, l) => n + l.cantidadEsperada, 0)} uds.</td>
                  <td><span className={claseEstado(p.estado)}>{estados[p.estado] ?? p.estado}</span></td>
                  <td>
                    <div className="acciones">
                      <button onClick={() => { seleccionar(p); accion.reset(); }}>Ver detalle</button>
                      {puedePreparar && p.estado === "Creado" && <button onClick={() => { editar(p); mostrar(true); }}>Editar</button>}
                      {usuario.roles.includes("administrador") && p.estado === "Creado" && (
                        <button className="peligro" disabled={accion.isPending}
                          onClick={() => { if (window.confirm(`¿Eliminar el pedido ${p.referencia}?`)) accion.mutate({ id: p.id, eliminar: true }); }}>
                          Eliminar
                        </button>
                      )}
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>

    {seleccion && (
      <section className="tarjeta">
        <div className="tarjeta-cabecera">
          <h2>Pedido <span className="dato">{seleccion.referencia}</span></h2>
          <button onClick={() => seleccionar(null)}>Cerrar detalle</button>
        </div>
        <p><strong>{seleccion.destinatario}</strong> · <span className={claseEstado(seleccion.estado)}>{estados[seleccion.estado] ?? seleccion.estado}</span></p>
        <ul className="lista-simple">
          {seleccion.lineas.map(l => (
            <li key={l.productoId}>
              <span><strong className="dato">{l.producto.sku}</strong> — {l.producto.nombre}</span>
              <span className="num"><strong>{l.cantidadEsperada}</strong> esperados</span>
            </li>
          ))}
        </ul>
        {puedePreparar && seleccion.estado === "Creado" && (
          <div className="acciones" style={{ marginTop: "1rem", alignItems: "flex-end" }}>
            <label style={{ minWidth: 240 }}>Responsable de preparación
              <select value={operadorId} onChange={e => elegirOperador(e.target.value)}>
                <option value="">Seleccionar operario</option>
                {operadores.data?.map(o => <option key={o.id} value={o.id}>{o.nombre}</option>)}
              </select>
            </label>
            <button className="primario" disabled={!operadorId || accion.isPending || !operadores.data}
              onClick={() => accion.mutate({ id: seleccion.id, eliminar: false })}>
              Iniciar preparación
            </button>
          </div>
        )}
        {operadores.error && <p className="error" role="alert">{operadores.error.message}</p>}
        <p className="secundario" style={{ marginTop: ".85rem" }}>
          La verificación exige inspección visual con evidencia fotográfica desde la pestaña Estación.
        </p>
      </section>
    )}
  </>;
}
