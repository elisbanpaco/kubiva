"use client";
import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { ExternalLink, Ruler } from "lucide-react";
import { api, json } from "@/servicios/api";
import { estados, type Pedido, type Usuario } from "@/tipos/operaciones";
import { PanelActividadTrabajador } from "./mapa-calor-actividad";
import { MonitorPersonalCamara } from "./monitor-personal-camara";

type Operacion = {
  id: string;
  largoM: number | null;
  anchoM: number | null;
  altoM: number | null;
  metodoMedicion: string | null;
  inspeccionUtc: string | null;
};

export function PanelLogistica({
  pedidos,
  usuario,
  pausado = false,
}: {
  pedidos: Pedido[];
  usuario: Usuario;
  pausado?: boolean;
}) {
  const cliente = useQueryClient();
  const [seleccion, elegir] = useState("");
  const consulta = useQuery({
    queryKey: ["logistica"],
    queryFn: () => api<Operacion[]>("/logistica"),
    refetchInterval: 10000,
  });

  const pedido = pedidos.find(p => p.id === seleccion);
  const op = consulta.data?.find(o => o.id === seleccion);
  const guardar = useMutation({
    mutationFn: (datos: unknown) => api(`/logistica/${seleccion}/medicion`, json("POST", datos)),
    onSuccess: () => {
      void cliente.invalidateQueries({ queryKey: ["pedidos"] });
      void cliente.invalidateQueries({ queryKey: ["logistica"] });
    },
  });

  const gestionar = usuario.roles.some(r => ["administrador", "operario"].includes(r));

  const medidosConDatos = (consulta.data ?? [])
    .filter(o => o.largoM != null && o.anchoM != null && o.altoM != null)
    .map(o => {
      const p = pedidos.find(x => x.id === o.id);
      const l = o.largoM!;
      const a = o.anchoM!;
      const h = o.altoM!;
      return {
        id: o.id,
        referencia: p?.referencia ?? o.id.slice(0, 8),
        destinatario: p?.destinatario ?? "—",
        largoM: l,
        anchoM: a,
        altoM: h,
        volumenM3: l * a * h,
        areaPisoM2: l * a,
        metodo:
          o.metodoMedicion === "arcore_depth"
            ? "ARCore Depth"
            : o.metodoMedicion === "foto_aruco"
              ? "Foto ArUco"
              : "Cinta manual",
        tieneFoto: !!o.inspeccionUtc,
      };
    });

  const volumenTotalM3 = medidosConDatos.reduce((s, c) => s + c.volumenM3, 0);
  const areaTotalM2 = medidosConDatos.reduce((s, c) => s + c.areaPisoM2, 0);
  const alturaMaximaM = medidosConDatos.reduce((m, c) => Math.max(m, c.altoM), 0);

  return (
    <>
      <div className="resumen">
        <section className="tarjeta">
          <span className="secundario">Paquetes medidos</span>
          <strong>{medidosConDatos.length}</strong>
        </section>
        <section className="tarjeta">
          <span className="secundario">Volumen acumulado</span>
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

      {gestionar && (
        <>
          <MonitorPersonalCamara pausado={pausado} />
          <PanelActividadTrabajador
            usuario={usuario}
            pedidos={pedidos}
            pausado={pausado}
            titulo="Tracking GPS del trabajador (app móvil)"
          />
        </>
      )}

      <section className="tarjeta">
        <div className="tarjeta-cabecera">
          <div>
            <h2>Paquetes medidos y evidencias</h2>
            <p className="secundario" style={{ marginTop: ".15rem" }}>
              Dimensiones registradas desde la app móvil (ARCore Depth, Foto ArUco o respaldo manual).
            </p>
          </div>
          <a
            href="/api/logistica/marcador-aruco"
            target="_blank"
            rel="noreferrer"
            className="enlace-accion"
          >
            Descargar marcador ArUco (10×10 cm) <ExternalLink size={14} />
          </a>
        </div>
        {!medidosConDatos.length ? (
          <p className="vacio">
            Aún no hay paquetes medidos. Cuando un operario mida una caja verificada desde el celular, sus dimensiones se guardarán aquí.
          </p>
        ) : (
          <div className="tabla">
            <table>
              <thead>
                <tr>
                  <th>Referencia</th>
                  <th>Destinatario</th>
                  <th>Dimensiones (L × A × H)</th>
                  <th>Volumen</th>
                  <th>Método</th>
                  <th>Evidencia</th>
                </tr>
              </thead>
              <tbody>
                {medidosConDatos.map(c => (
                  <tr key={c.id}>
                    <td><strong className="dato">{c.referencia}</strong></td>
                    <td>{c.destinatario}</td>
                    <td className="dato">
                      {c.largoM.toFixed(2)} × {c.anchoM.toFixed(2)} × {c.altoM.toFixed(2)} m
                    </td>
                    <td className="dato">
                      {c.volumenM3.toFixed(4)} m³ <small>{(c.volumenM3 * 1000).toFixed(1)} L</small>
                    </td>
                    <td><span className="etiqueta">{c.metodo}</span></td>
                    <td>
                      {c.tieneFoto ? (
                        <a
                          href={`/api/logistica/${c.id}/evidencia`}
                          target="_blank"
                          rel="noreferrer"
                          className="enlace-accion"
                        >
                          Ver foto <ExternalLink size={13} />
                        </a>
                      ) : (
                        <span className="secundario">—</span>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      {gestionar && (
        <section className="tarjeta">
          <div className="tarjeta-cabecera">
            <h2>
              <Ruler size={17} style={{ display: "inline", verticalAlign: "-2px", marginRight: ".4rem" }} />
              Respaldo manual de medidas y consulta de evidencia
            </h2>
          </div>
          <label>
            Seleccionar pedido
            <select
              value={seleccion}
              onChange={e => {
                elegir(e.target.value);
                guardar.reset();
              }}
            >
              <option value="">Elige un pedido verificado o medido…</option>
              {pedidos
                .filter(p => ["Verificado", "Medido"].includes(p.estado))
                .map(p => (
                  <option key={p.id} value={p.id}>
                    {p.referencia} — {estados[p.estado] ?? p.estado} ({p.destinatario})
                  </option>
                ))}
            </select>
          </label>
          {consulta.error && <p className="error">{consulta.error.message}</p>}

          {op?.inspeccionUtc && (
            <ul className="lista-simple" style={{ marginTop: "1rem" }}>
              <li>
                <span>
                  Inspección registrada:{" "}
                  <span className="dato">{new Date(op.inspeccionUtc).toLocaleString("es-PE")}</span>
                </span>
                <a
                  href={`/api/logistica/${seleccion}/evidencia`}
                  target="_blank"
                  rel="noreferrer"
                  className="enlace-accion"
                >
                  Ver foto de inspección <ExternalLink size={13} />
                </a>
              </li>
            </ul>
          )}

          {pedido && ["Verificado", "Medido"].includes(pedido.estado) && (
            <form
              className="formulario"
              style={{ marginTop: "1rem" }}
              onSubmit={e => {
                e.preventDefault();
                const d = new FormData(e.currentTarget);
                guardar.mutate({
                  largoM: Number(d.get("largoM")),
                  anchoM: Number(d.get("anchoM")),
                  altoM: Number(d.get("altoM")),
                  metodo: "cinta_manual",
                });
              }}
            >
              <p className="secundario ancho">
                Usa este formulario solo si necesitas corregir o ingresar las dimensiones manualmente con cinta métrica.
              </p>
              {["largoM", "anchoM", "altoM"].map((n, i) => (
                <label key={n}>
                  {["Largo (m)", "Ancho (m)", "Alto (m)"][i]}
                  <input
                    name={n}
                    type="number"
                    step="0.001"
                    min="0.01"
                    max="10"
                    placeholder="Ej. 0.40"
                    required
                  />
                </label>
              ))}
              <div style={{ alignSelf: "end" }}>
                <button className="primario" disabled={guardar.isPending}>
                  Guardar medidas manuales
                </button>
              </div>
            </form>
          )}
          {guardar.error && (
            <p className="error" role="alert">
              {guardar.error.message}
            </p>
          )}
          {guardar.isSuccess && (
            <p className="exito" role="status">
              Medidas guardadas correctamente.
            </p>
          )}
        </section>
      )}
    </>
  );
}
