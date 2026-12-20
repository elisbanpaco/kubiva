"use client";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { api, json } from "@/servicios/api";
import type { Auditoria, Usuario } from "@/tipos/operaciones";

export function PanelUsuarios() {
  const cliente = useQueryClient();
  const usuarios = useQuery({ queryKey: ["usuarios"], queryFn: () => api<Usuario[]>("/usuarios") });
  const crear = useMutation({ mutationFn: (datos: unknown) => api("/usuarios", json("POST", datos)),
    onSuccess: () => { void cliente.invalidateQueries({ queryKey: ["usuarios"] }); void cliente.invalidateQueries({ queryKey: ["operadores"] }); } });
  return <>
    <section className="tarjeta"><h2>Alta controlada de personal</h2>
      <form className="formulario" onSubmit={async e => {
        e.preventDefault(); const formulario = e.currentTarget;
        try { await crear.mutateAsync(Object.fromEntries(new FormData(formulario))); formulario.reset(); } catch { /* Error visible debajo. */ }
      }}>
        <label>Nombre<input name="nombre" required maxLength={160} /></label>
        <label>Correo<input name="correo" type="email" required autoComplete="off" /></label>
        <label>Contraseña inicial<input name="clave" type="password" required minLength={12} maxLength={128} autoComplete="new-password" /></label>
        <label>Rol<select name="rol"><option value="operario">Operario</option><option value="repartidor">Repartidor</option><option value="administrador">Administrador</option></select></label>
        <div className="ancho"><button className="primario" disabled={crear.isPending}>Crear cuenta</button></div>
      </form>{crear.error && <p className="error" role="alert">{crear.error.message}</p>}
      {crear.isSuccess && <p role="status">Cuenta creada.</p>}
    </section>
    <section className="tarjeta"><h2>Personal</h2>{usuarios.isPending && <p>Cargando personal…</p>}
      {usuarios.error && <p className="error" role="alert">{usuarios.error.message}</p>}
      <ul>{usuarios.data?.map(u => <li key={u.id}>{u.nombre} · {u.email}</li>)}</ul>
    </section>
  </>;
}

export function PanelAuditoria() {
  const consulta = useQuery({ queryKey: ["auditoria"], queryFn: () => api<Auditoria[]>("/auditoria") });
  return <section className="tarjeta"><h2>Últimos 200 registros</h2>
    {consulta.isPending && <p>Cargando auditoría…</p>}
    {consulta.error && <p className="error" role="alert">{consulta.error.message}</p>}
    {consulta.data?.length === 0 && <p className="vacio">Todavía no hay acciones registradas.</p>}
    {!!consulta.data?.length && <div className="tabla"><table><thead><tr><th>Fecha</th><th>Acción</th><th>Usuario</th><th>Entidad</th></tr></thead>
      <tbody>{consulta.data.map(a => <tr key={a.id}><td>{new Date(a.instanteUtc).toLocaleString("es-PE")}</td>
        <td>{a.accion}</td><td>{a.usuarioId}</td><td>{a.entidadId}</td></tr>)}</tbody>
    </table></div>}
  </section>;
}
