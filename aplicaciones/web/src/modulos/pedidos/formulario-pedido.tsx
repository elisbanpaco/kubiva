"use client";
import { useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { api, json } from "@/servicios/api";
import type { Linea, Pedido, Producto } from "@/tipos/operaciones";

export function FormularioPedido({ productos, pedido, terminar }: {
  productos: Producto[]; pedido: Pedido | null; terminar: () => void;
}) {
  const disponibles = productos.filter(p => p.activo);
  const [lineas, cambiar] = useState<Linea[]>(pedido?.lineas.map(l => ({
    productoId: l.productoId,
    cantidadEsperada: l.cantidadEsperada,
  })) ?? [{ productoId: disponibles[0]?.id ?? "", cantidadEsperada: 1 }]);
  const cliente = useQueryClient();
  const guardar = useMutation({
    mutationFn: (datos: unknown) => api(pedido ? `/pedidos/${pedido.id}` : "/pedidos", json(pedido ? "PUT" : "POST", datos)),
    onSuccess: () => { void cliente.invalidateQueries({ queryKey: ["pedidos"] }); terminar(); },
  });

  return (
    <section className="tarjeta">
      <h2>{pedido ? `Editar pedido ${pedido.referencia}` : "Crear nuevo pedido"}</h2>
      {!disponibles.length ? (
        <p className="vacio">Registra al menos un producto activo en Catálogo antes de crear un pedido.</p>
      ) : (
        <form className="formulario" onSubmit={e => {
          e.preventDefault();
          const valores = new FormData(e.currentTarget);
          guardar.mutate({ referencia: valores.get("referencia"), destinatario: valores.get("destinatario"), lineas });
        }}>
          <label>Referencia del pedido
            <input name="referencia" required maxLength={80} placeholder="Ej. PED-2026-001" defaultValue={pedido?.referencia} />
          </label>
          <label>Destinatario
            <input name="destinatario" required maxLength={160} placeholder="Ej. Almacén Norte / Cliente" defaultValue={pedido?.destinatario} />
          </label>
          <div className="ancho">
            {lineas.map((linea, indice) => (
              <div className="linea" key={indice}>
                <label>Producto
                  <select required value={linea.productoId} onChange={e => cambiar(lineas.map((l, i) =>
                    i === indice ? { ...l, productoId: e.target.value } : l))}>
                    <option value="">Seleccionar producto</option>
                    {disponibles.map(p => (
                      <option key={p.id} value={p.id}>{p.sku} · {p.nombre}{p.esDemo ? " (demo)" : ""}</option>
                    ))}
                  </select>
                </label>
                <label>Cantidad
                  <input type="number" required min={1} max={10000} value={linea.cantidadEsperada}
                    onChange={e => cambiar(lineas.map((l, i) => i === indice ? { ...l, cantidadEsperada: Number(e.target.value) } : l))} />
                </label>
                <button type="button" disabled={lineas.length === 1} aria-label={`Quitar línea ${indice + 1}`}
                  onClick={() => cambiar(lineas.filter((_, i) => i !== indice))}>Quitar</button>
              </div>
            ))}
            <button type="button" disabled={lineas.length >= 100} onClick={() => cambiar([...lineas, { productoId: "", cantidadEsperada: 1 }])}>
              + Agregar producto
            </button>
          </div>
          <div className="acciones ancho">
            <button className="primario" disabled={guardar.isPending}>
              {guardar.isPending ? "Guardando…" : "Guardar pedido"}
            </button>
            <button type="button" onClick={terminar}>Cancelar</button>
          </div>
        </form>
      )}
      {guardar.error && <p className="error" role="alert">{guardar.error.message}</p>}
    </section>
  );
}
