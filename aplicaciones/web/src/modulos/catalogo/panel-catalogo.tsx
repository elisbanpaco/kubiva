"use client";
import { useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { api, json } from "@/servicios/api";
import type { Producto } from "@/tipos/operaciones";

export function PanelCatalogo({ productos, administrador }: { productos: Producto[]; administrador: boolean }) {
  const cliente = useQueryClient();
  const [edicion, editar] = useState<Producto | null>(null);
  const guardar = useMutation({
    mutationFn: (datos: unknown) => api(edicion ? `/productos/${edicion.id}` : "/productos", json(edicion ? "PUT" : "POST", datos)),
    onSuccess: () => { editar(null); void cliente.invalidateQueries({ queryKey: ["productos"] }); },
  });
  const desactivar = useMutation({ mutationFn: (id: string) => api(`/productos/${id}`, { method: "DELETE" }),
    onSuccess: () => { void cliente.invalidateQueries({ queryKey: ["productos"] }); } });
  return <>
    {administrador && <section className="tarjeta">
      <h2>{edicion ? `Editar ${edicion.sku}` : "Nuevo producto"}</h2>
      <form key={edicion?.id ?? String(guardar.isSuccess)} className="formulario" onSubmit={async e => {
        e.preventDefault(); const formulario = e.currentTarget; const valores = new FormData(formulario);
        try { await guardar.mutateAsync({ sku: valores.get("sku"), nombre: valores.get("nombre"),
          claseReconocible: valores.get("clase") || null, esDemo: valores.get("demo") === "on" }); formulario.reset(); } catch { /* Se muestra el error de la mutación. */ }
      }}>
        <label>SKU<input name="sku" required maxLength={60} defaultValue={edicion?.sku} /></label>
        <label>Nombre<input name="nombre" required maxLength={160} defaultValue={edicion?.nombre} /></label>
        <label>Clase reconocible<input name="clase" maxLength={80} defaultValue={edicion?.claseReconocible ?? ""} aria-describedby="ayuda-clase" /></label>
        <label className="check"><input type="checkbox" name="demo" defaultChecked={edicion?.esDemo} /> Catálogo de demostración</label>
        <small id="ayuda-clase" className="ancho">Asignar una clase no entrena el detector. Déjela vacía hasta disponer de un modelo compatible.</small>
        <div className="acciones ancho"><button className="primario" disabled={guardar.isPending}>Guardar producto</button>
          {edicion && <button type="button" onClick={() => editar(null)}>Cancelar edición</button>}</div>
      </form>
      {guardar.error && <p role="alert" className="error">{guardar.error.message}</p>}
    </section>}
    <section className="tarjeta"><h2>Catálogo · {productos.length} productos</h2>
      {desactivar.error && <p role="alert" className="error">{desactivar.error.message}</p>}
      {!productos.length ? <p className="vacio">Todavía no hay productos registrados.</p> : <div className="tabla"><table>
        <thead><tr><th>SKU</th><th>Producto</th><th>Clase</th><th>Estado</th>{administrador && <th>Acciones</th>}</tr></thead>
        <tbody>{productos.map(p => <tr key={p.id}><td>{p.sku}</td><td>{p.nombre}{p.esDemo && <small>Demostración</small>}</td>
          <td>{p.claseReconocible ?? "Sin modelo asociado"}</td><td>{p.activo ? "Activo" : "Inactivo"}</td>
          {administrador && <td><div className="acciones"><button onClick={() => { editar(p); guardar.reset(); }}>Editar</button>
            {p.activo && <button disabled={desactivar.isPending} onClick={() => {
              if (window.confirm(`¿Desactivar ${p.sku} para pedidos nuevos?`)) desactivar.mutate(p.id);
            }}>Desactivar</button>}</div></td>}</tr>)}</tbody>
      </table></div>}
    </section>
  </>;
}
