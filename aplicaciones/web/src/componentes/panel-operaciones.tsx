"use client";
import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { Boxes, Camera, ClipboardList, LayoutDashboard, LogOut, PackageCheck, RefreshCw, ScrollText, Users } from "lucide-react";
import { api, ErrorApi, json } from "@/servicios/api";
import type { Pedido, Producto, Usuario } from "@/tipos/operaciones";
import { PanelCatalogo } from "@/modulos/catalogo/panel-catalogo";
import { PanelPedidos } from "@/modulos/pedidos/panel-pedidos";
import { PanelAuditoria, PanelUsuarios } from "@/modulos/usuarios/panel-usuarios";
import { Button } from "@/componentes/ui/button";
import { PanelEstacion } from "@/modulos/inspeccion/panel-estacion";
import { PanelLogistica } from "@/modulos/logistica/panel-logistica";

export function PanelOperaciones() {
  const cliente = useQueryClient();
  const [seccion, seleccionar] = useState("Resumen");
  const yo = useQuery({ queryKey: ["yo"], queryFn: () => api<Usuario>("/autenticacion/yo") });
  const productos = useQuery({ queryKey: ["productos"], queryFn: () => api<Producto[]>("/productos"), enabled: !!yo.data });
  const pedidos = useQuery({ queryKey: ["pedidos"], queryFn: () => api<Pedido[]>("/pedidos"), enabled: !!yo.data, refetchInterval: 20_000 });
  const entrar = useMutation({ mutationFn: (datos: unknown) => api("/autenticacion/login?useCookies=true", json("POST", datos)),
    onSuccess: () => { cliente.clear(); void yo.refetch(); } });
  const salir = useMutation({ mutationFn: () => api("/autenticacion/salir", { method: "POST" }),
    onSuccess: () => { cliente.clear(); seleccionar("Resumen"); void yo.refetch(); } });
  const sinSesion = yo.error instanceof ErrorApi && yo.error.estado === 401;
  if (yo.isPending) return <main><p role="status">Conectando con CargoProof…</p></main>;
  if (!yo.data) return <main className="acceso"><div className="marca"><PackageCheck /> CargoProof AI</div>
    <h1>Control de operaciones</h1><p className="secundario">Acceda con la cuenta creada por su administrador.</p>
    {!sinSesion && <p className="error" role="alert">{yo.error?.message ?? "No se pudo consultar la sesión."}</p>}
    <section className="tarjeta"><form onSubmit={e => { e.preventDefault(); entrar.mutate(Object.fromEntries(new FormData(e.currentTarget))); }}>
      <label>Correo<input name="email" type="email" autoComplete="username" required /></label>
      <label>Contraseña<input name="password" type="password" autoComplete="current-password" required /></label>
      <Button disabled={entrar.isPending}>Iniciar sesión</Button>
    </form>{entrar.error && <p className="error" role="alert">{entrar.error.message}</p>}</section>
  </main>;
  const admin = yo.data.roles.includes("administrador");
  const opciones = [{ nombre: "Resumen", Icono: LayoutDashboard }, { nombre: "Pedidos", Icono: ClipboardList },
    { nombre: "Logística", Icono: PackageCheck },
    { nombre: "Catálogo", Icono: Boxes }, ...(yo.data.roles.some(r => ["administrador", "operario"].includes(r))
      ? [{ nombre: "Estación", Icono: Camera }] : []), ...(admin ? [{ nombre: "Personal", Icono: Users }, { nombre: "Auditoría", Icono: ScrollText }] : [])];
  const cargando = productos.isPending || pedidos.isPending;
  const error = productos.error ?? pedidos.error;
  return <div className="estructura">
    <aside><div className="marca"><PackageCheck /> CargoProof AI</div><nav aria-label="Secciones de operaciones">
      {opciones.map(({ nombre, Icono }) => <button key={nombre} aria-current={seccion === nombre ? "page" : undefined}
        onClick={() => seleccionar(nombre)}><Icono size={18} />{nombre}</button>)}
    </nav><div className="pie-lateral">Control y trazabilidad<br />Entorno local de desarrollo</div></aside>
    <main><header><div><small>OPERACIONES / {seccion.toUpperCase()}</small><h1>{seccion === "Resumen" ? "Centro de operaciones" : seccion}</h1>
      <span className="secundario">{yo.data.nombre} · {yo.data.roles.join(", ")}</span></div>
      <div className="acciones"><button aria-label="Actualizar datos" onClick={() => { void cliente.invalidateQueries(); }}><RefreshCw size={18} /></button>
        <Button variant="outline" disabled={salir.isPending} onClick={() => salir.mutate()}><LogOut size={16} /> Salir</Button></div>
    </header>
      <div className="aviso">MVP local · Una caja por pedido. Reconocimiento y medición requieren modelos y dispositivos reales; valide las medidas con cinta antes de utilizarlas.</div>
      {salir.error && <p className="error" role="alert">{salir.error.message}</p>}
      {error && <p className="error" role="alert">{error.message}</p>}
      {cargando && <p role="status">Cargando registros de la organización…</p>}
      {!cargando && !error && seccion === "Resumen" && <>
        <div className="resumen">
          {[{ nombre: "Pedidos registrados", valor: pedidos.data?.length ?? 0 },
            { nombre: "En preparación", valor: pedidos.data?.filter(p => p.estado === "EnPreparacion").length ?? 0 },
            { nombre: "Productos activos", valor: productos.data?.filter(p => p.activo).length ?? 0 }].map(x =>
              <section className="tarjeta" key={x.nombre}><span className="secundario">{x.nombre}</span><strong>{x.valor}</strong></section>)}
        </div><section className="tarjeta"><h2>Preparar un pedido</h2><p>Registre el catálogo, cree un pedido con sus cantidades esperadas y seleccione al responsable de preparación.</p>
          <div className="acciones"><Button onClick={() => seleccionar("Pedidos")}>Ver pedidos</Button>
            <button onClick={() => seleccionar("Catálogo")}>Abrir catálogo</button></div>
          <p className="secundario">Resumen de los últimos 200 pedidos y hasta 500 productos. La lista se actualiza cada 20 segundos.</p></section>
      </>}
      {!cargando && !error && seccion === "Pedidos" && <PanelPedidos pedidos={pedidos.data ?? []} productos={productos.data ?? []} usuario={yo.data} />}
      {!cargando && !error && seccion === "Catálogo" && <PanelCatalogo productos={productos.data ?? []} administrador={admin} />}
      {!cargando && !error && seccion === "Estación" && <PanelEstacion pedidos={pedidos.data ?? []} usuario={yo.data} />}
      {!cargando && !error && seccion === "Logística" && <PanelLogistica pedidos={pedidos.data ?? []} usuario={yo.data} />}
      {admin && seccion === "Personal" && <PanelUsuarios />}
      {admin && seccion === "Auditoría" && <PanelAuditoria />}
    </main>
  </div>;
}
