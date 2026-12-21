"use client";
import { useMemo, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { api, json } from "@/servicios/api";
import type { Producto } from "@/tipos/operaciones";

type ModeloVision = { modelo: { version: string; clases: string[] } | null };

export function PanelCatalogo({ productos, administrador }: { productos: Producto[]; administrador: boolean }) {
  const cliente = useQueryClient();
  const [edicion, editar] = useState<Producto | null>(null);
  const [clase, fijarClase] = useState("");
  const [sugerenciasAbiertas, abrirSugerencias] = useState(false);

  const vision = useQuery({
    queryKey: ["vision-estado-catalogo"],
    queryFn: () => api<ModeloVision>("/vision/estado"),
    enabled: administrador,
    retry: false,
    staleTime: 60_000,
  });

  const clasesModelo = vision.data?.modelo?.clases ?? [];
  const sugerencias = useMemo(() => {
    const q = clase.trim().toLowerCase();
    if (!clasesModelo.length) return [];
    if (!q) return clasesModelo.slice(0, 6);
    const inicio = clasesModelo.filter(c => c.toLowerCase().startsWith(q));
    const contiene = clasesModelo.filter(c => !c.toLowerCase().startsWith(q) && c.toLowerCase().includes(q));
    return [...inicio, ...contiene].slice(0, 6);
  }, [clase, clasesModelo]);

  const claseInvalida = Boolean(clase.trim() && clasesModelo.length && !clasesModelo.includes(clase.trim()));

  const iniciarEdicion = (producto: Producto | null) => {
    editar(producto);
    fijarClase(producto?.claseReconocible ?? "");
    abrirSugerencias(false);
    guardar.reset();
  };

  const guardar = useMutation({
    mutationFn: (datos: unknown) => api(edicion ? `/productos/${edicion.id}` : "/productos", json(edicion ? "PUT" : "POST", datos)),
    onSuccess: () => { editar(null); fijarClase(""); abrirSugerencias(false); void cliente.invalidateQueries({ queryKey: ["productos"] }); },
  });
  const desactivar = useMutation({ mutationFn: (id: string) => api(`/productos/${id}`, { method: "DELETE" }),
    onSuccess: () => { void cliente.invalidateQueries({ queryKey: ["productos"] }); } });

  return <>
    {administrador && <section className="tarjeta">
      <h2>{edicion ? `Editar ${edicion.sku}` : "Nuevo producto"}</h2>
      <form key={edicion?.id ?? String(guardar.isSuccess)} className="formulario" onSubmit={async e => {
        e.preventDefault();
        if (claseInvalida) return;
        const formulario = e.currentTarget; const valores = new FormData(formulario);
        try { await guardar.mutateAsync({ sku: valores.get("sku"), nombre: valores.get("nombre"),
          claseReconocible: clase.trim() || null, esDemo: valores.get("demo") === "on" }); formulario.reset(); } catch { /* Se muestra el error de la mutación. */ }
      }}>
        <label>Código de producto (SKU)
          <input name="sku" required maxLength={60} placeholder="Ej. BOT-001" defaultValue={edicion?.sku} />
        </label>
        <label>Nombre del producto
          <input name="nombre" required maxLength={160} placeholder="Ej. Botella de agua 500 ml" defaultValue={edicion?.nombre} />
        </label>
        <label className="sugerencias-caja">Clase reconocible (modelo IA)
          <input
            name="clase"
            maxLength={80}
            autoComplete="off"
            value={clase}
            placeholder={clasesModelo.length ? "Escriba para buscar (ej. bottle, cup, book…)" : "Opcional: sin modelo cargado"}
            aria-describedby="ayuda-clase"
            onFocus={() => abrirSugerencias(true)}
            onBlur={() => setTimeout(() => abrirSugerencias(false), 150)}
            onKeyDown={e => {
              if (e.key === "Escape") abrirSugerencias(false);
            }}
            onChange={e => { fijarClase(e.target.value); abrirSugerencias(true); }}
          />
          {sugerenciasAbiertas && sugerencias.length > 0 && (
            <div className="sugerencias" role="listbox" aria-label="Clases sugeridas del modelo">
              {sugerencias.map(opcion => (
                <button
                  key={opcion}
                  type="button"
                  role="option"
                  aria-selected={clase === opcion}
                  onMouseDown={e => { e.preventDefault(); fijarClase(opcion); abrirSugerencias(false); }}
                >
                  {opcion}
                </button>
              ))}
            </div>
          )}
        </label>
        <label className="check"><input type="checkbox" name="demo" defaultChecked={edicion?.esDemo} /> Catálogo de demostración</label>
        <small id="ayuda-clase" className="ancho">
          {claseInvalida
            ? `«${clase.trim()}» no existe en el modelo activo (${vision.data?.modelo?.version}). Seleccione una sugerencia o déjelo vacío.`
            : vision.data?.modelo
              ? `Modelo activo: ${vision.data.modelo.version} (${clasesModelo.length} clases). Escriba para filtrar hasta 6 sugerencias o déjelo vacío.`
              : "Asignar una clase no entrena el detector. Déjela vacía hasta disponer de un modelo compatible."}
        </small>
        <div className="acciones ancho"><button className="primario" disabled={guardar.isPending || claseInvalida}>Guardar producto</button>
          {edicion && <button type="button" onClick={() => iniciarEdicion(null)}>Cancelar edición</button>}</div>
      </form>
      {guardar.error && <p role="alert" className="error">{guardar.error.message}</p>}
    </section>}
    <section className="tarjeta"><h2>Catálogo · {productos.length} productos</h2>
      {desactivar.error && <p role="alert" className="error">{desactivar.error.message}</p>}
      {!productos.length ? <p className="vacio">Todavía no hay productos registrados.</p> : <div className="tabla"><table>
        <thead><tr><th>Código (SKU)</th><th>Producto</th><th>Clase</th><th>Estado</th>{administrador && <th>Acciones</th>}</tr></thead>
        <tbody>{productos.map(p => <tr key={p.id}><td>{p.sku}</td><td>{p.nombre}{p.esDemo && <small>Demostración</small>}</td>
          <td>{p.claseReconocible ?? "Sin modelo asociado"}</td><td>{p.activo ? "Activo" : "Inactivo"}</td>
          {administrador && <td><div className="acciones"><button onClick={() => iniciarEdicion(p)}>Editar</button>
            {p.activo && <button disabled={desactivar.isPending} onClick={() => {
              if (window.confirm(`¿Desactivar ${p.sku} para pedidos nuevos?`)) desactivar.mutate(p.id);
            }}>Desactivar</button>}</div></td>}</tr>)}</tbody>
      </table></div>}
    </section>
  </>;
}
