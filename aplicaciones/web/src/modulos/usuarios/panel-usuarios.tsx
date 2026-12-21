"use client";
import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { api, json } from "@/servicios/api";
import type { Auditoria } from "@/tipos/operaciones";

type UsuarioLista = { id: string; nombre: string; email: string; rol: string; enrolado: boolean };

export function PanelUsuarios() {
  const cliente = useQueryClient();
  const [edicion, editar] = useState<UsuarioLista | null>(null);
  const usuarios = useQuery({ queryKey: ["usuarios"], queryFn: () => api<UsuarioLista[]>("/usuarios") });

  const guardar = useMutation({
    mutationFn: (datos: { nombre: string; correo: string; rol: string; clave?: string }) =>
      edicion
        ? api(`/usuarios/${edicion.id}`, json("PUT", { ...datos, clave: datos.clave || null }))
        : api("/usuarios", json("POST", datos)),
    onSuccess: () => {
      editar(null);
      void cliente.invalidateQueries({ queryKey: ["usuarios"] });
      void cliente.invalidateQueries({ queryKey: ["operadores"] });
      void cliente.invalidateQueries({ queryKey: ["repartidores"] });
    },
  });

  const eliminar = useMutation({
    mutationFn: (id: string) => api(`/usuarios/${id}`, { method: "DELETE" }),
    onSuccess: () => {
      void cliente.invalidateQueries({ queryKey: ["usuarios"] });
      void cliente.invalidateQueries({ queryKey: ["operadores"] });
      void cliente.invalidateQueries({ queryKey: ["repartidores"] });
    },
  });

  const rostro = useMutation({
    mutationFn: async (formulario: HTMLFormElement) => {
      const datos = new FormData(formulario); const foto = datos.get("foto") as File;
      if (foto.size > 2_000_000) throw new Error("Utilice una foto JPEG de hasta 2 MB.");
      const contenido = await new Promise<string>((resolve, reject) => {
        const lector = new FileReader(); lector.onload = () => resolve(String(lector.result).split(",")[1]);
        lector.onerror = () => reject(new Error("No se pudo leer la fotografía.")); lector.readAsDataURL(foto);
      });
      return api(`/rostro/enrolar/${datos.get("usuarioId")}`, json("POST", { fotoBase64: contenido, consentimiento: datos.get("consentimiento") === "on" }));
    },
    onSuccess: () => { void cliente.invalidateQueries({ queryKey: ["usuarios"] }); },
  });

  return <>
    <section className="tarjeta">
      <h2>{edicion ? `Editar cuenta · ${edicion.nombre}` : "Crear cuenta de personal"}</h2>
      <form key={edicion?.id ?? String(guardar.isSuccess)} className="formulario" onSubmit={async e => {
        e.preventDefault();
        const formulario = e.currentTarget;
        const fd = new FormData(formulario);
        const clave = String(fd.get("clave") ?? "").trim();
        try {
          await guardar.mutateAsync({
            nombre: String(fd.get("nombre") ?? ""),
            correo: String(fd.get("correo") ?? ""),
            rol: String(fd.get("rol") ?? "operario"),
            ...(clave ? { clave } : {}),
          });
          formulario.reset();
        } catch { /* Error visible debajo. */ }
      }}>
        <label>Nombre completo
          <input name="nombre" required maxLength={160} placeholder="Ej. Carlos Mendoza" defaultValue={edicion?.nombre ?? ""} />
        </label>
        <label>Correo electrónico
          <input name="correo" type="email" required autoComplete="off" placeholder="carlos@cargoproof.local" defaultValue={edicion?.email ?? ""} />
        </label>
        <label>{edicion ? "Nueva contraseña (opcional, mín. 12 caracteres)" : "Contraseña inicial (mín. 12 caracteres)"}
          <input name="clave" type="password" required={!edicion} minLength={12} maxLength={128} autoComplete="new-password"
            placeholder={edicion ? "Déjelo vacío para mantener la actual" : "Mín. 12 caracteres, mayúscula, número y símbolo"} />
        </label>
        <label>Rol asignado
          <select name="rol" defaultValue={edicion?.rol ?? "operario"}>
            <option value="operario">Operario (inspección y medición)</option>
            <option value="repartidor">Repartidor (GPS y entrega)</option>
            <option value="administrador">Administrador (control total)</option>
          </select>
        </label>
        <div className="acciones ancho">
          <button className="primario" disabled={guardar.isPending}>
            {guardar.isPending ? "Guardando…" : edicion ? "Guardar cambios" : "Crear cuenta"}
          </button>
          {edicion && <button type="button" onClick={() => { editar(null); guardar.reset(); }}>Cancelar edición</button>}
        </div>
      </form>
      {guardar.error && <p className="error" role="alert">{guardar.error.message}</p>}
      {guardar.isSuccess && <p className="exito" role="status">Personal actualizado correctamente.</p>}
    </section>

    <section className="tarjeta">
      <h2>Personal registrado ({usuarios.data?.length ?? 0})</h2>
      {usuarios.isPending && <p className="secundario">Cargando personal…</p>}
      {usuarios.error && <p className="error" role="alert">{usuarios.error.message}</p>}
      {eliminar.error && <p className="error" role="alert">{eliminar.error.message}</p>}
      {!!usuarios.data?.length && (
        <div className="tabla">
          <table>
            <thead>
              <tr><th>Nombre</th><th>Correo</th><th>Rol</th><th>Rostro</th><th>Acciones</th></tr>
            </thead>
            <tbody>
              {usuarios.data.map(u => (
                <tr key={u.id}>
                  <td><strong>{u.nombre}</strong></td>
                  <td className="dato">{u.email}</td>
                  <td><span className={u.rol === "administrador" ? "etiqueta info-pill" : "etiqueta neutro-pill"}>{u.rol}</span></td>
                  <td><span className={u.enrolado ? "etiqueta" : "etiqueta aviso-pill"}>{u.enrolado ? "Enrolado" : "Sin enrolar"}</span></td>
                  <td>
                    <div className="acciones">
                      <button onClick={() => { editar(u); guardar.reset(); eliminar.reset(); }}>Editar</button>
                      <button className="peligro" disabled={eliminar.isPending} onClick={() => {
                        if (window.confirm(`¿Eliminar la cuenta de ${u.nombre} (${u.email})?`)) eliminar.mutate(u.id);
                      }}>Eliminar</button>
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>

    <section className="tarjeta">
      <h2>Enrolamiento facial presencial</h2>
      <p className="secundario">Compruebe la identidad de la persona presente y su consentimiento. La referencia cifrada dura 90 días o hasta revocación.</p>
      <form className="formulario" onSubmit={e => { e.preventDefault(); rostro.mutate(e.currentTarget); }}>
        <label>Persona
          <select name="usuarioId" required>
            <option value="">Seleccionar trabajador</option>
            {usuarios.data?.map(u => <option value={u.id} key={u.id}>{u.nombre} ({u.rol})</option>)}
          </select>
        </label>
        <label>Fotografía actual (JPEG, máx. 2 MB)
          <input name="foto" type="file" accept="image/jpeg" capture="user" required />
        </label>
        <label className="check ancho">
          <input type="checkbox" name="consentimiento" required />
          La persona está presente y acepta el uso y la retención indicados.
        </label>
        <div><button className="primario" disabled={rostro.isPending}>Registrar referencia facial</button></div>
      </form>
      {rostro.error && <p className="error" role="alert">{rostro.error.message}</p>}
      {rostro.isSuccess && <p className="exito" role="status">Referencia facial registrada.</p>}
    </section>
  </>;
}

export function PanelAuditoria() {
  const consulta = useQuery({ queryKey: ["auditoria"], queryFn: () => api<Auditoria[]>("/auditoria") });
  return (
    <section className="tarjeta">
      <h2>Registro de auditoría (últimos 200 eventos)</h2>
      {consulta.isPending && <p className="secundario">Cargando auditoría…</p>}
      {consulta.error && <p className="error" role="alert">{consulta.error.message}</p>}
      {consulta.data?.length === 0 && <p className="vacio">Todavía no hay acciones registradas.</p>}
      {!!consulta.data?.length && (
        <div className="tabla">
          <table>
            <thead><tr><th>Fecha</th><th>Acción</th><th>Usuario</th><th>Entidad</th></tr></thead>
            <tbody>
              {consulta.data.map(a => (
                <tr key={a.id}>
                  <td className="dato">{new Date(a.instanteUtc).toLocaleString("es-PE")}</td>
                  <td><span className="etiqueta neutro-pill">{a.accion}</span></td>
                  <td className="dato">{a.usuarioId.slice(0, 8)}…</td>
                  <td className="dato">{a.entidadId.slice(0, 8)}…</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}
