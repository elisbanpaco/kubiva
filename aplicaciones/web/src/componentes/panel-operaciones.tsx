"use client";
import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { Boxes, Camera, ClipboardList, LayoutDashboard, LogOut, PackageCheck, Pause, Play, RefreshCw, ScrollText, Users } from "lucide-react";
import { api, ErrorApi, json } from "@/servicios/api";
import type { Pedido, Producto, Usuario } from "@/tipos/operaciones";
import { PanelCatalogo } from "@/modulos/catalogo/panel-catalogo";
import { PanelPedidos } from "@/modulos/pedidos/panel-pedidos";
import { PanelAuditoria, PanelUsuarios } from "@/modulos/usuarios/panel-usuarios";
import { PanelEstacion } from "@/modulos/inspeccion/panel-estacion";
import { PanelLogistica } from "@/modulos/logistica/panel-logistica";
import { PanelActividadTrabajador } from "@/modulos/logistica/mapa-calor-actividad";

export function PanelOperaciones() {
  const cliente = useQueryClient();
  const [seccion, seleccionar] = useState("Resumen");
  const yo = useQuery({ queryKey: ["yo"], queryFn: () => api<Usuario>("/autenticacion/yo") });
  const productos = useQuery({ queryKey: ["productos"], queryFn: () => api<Producto[]>("/productos"), enabled: !!yo.data });
  const pedidos = useQuery({ queryKey: ["pedidos"], queryFn: () => api<Pedido[]>("/pedidos"), enabled: !!yo.data, refetchInterval: 20_000 });
  const pausa = useQuery({ queryKey: ["operacion-pausa"], queryFn: () => api<{ pausado: boolean }>("/logistica/pausa"), enabled: !!yo.data, refetchInterval: 10_000 });
  const cambiarPausa = useMutation({
    mutationFn: (pausado: boolean) => api<{ pausado: boolean }>("/logistica/pausa", json("POST", { pausado })),
    onSuccess: () => { void cliente.invalidateQueries({ queryKey: ["operacion-pausa"] }); },
  });
  const entrar = useMutation({ mutationFn: (datos: unknown) => api("/autenticacion/login?useCookies=true", json("POST", datos)),
    onSuccess: () => { cliente.clear(); void yo.refetch(); } });
  const salir = useMutation({ mutationFn: () => api("/autenticacion/salir", { method: "POST" }),
    onSuccess: () => { cliente.clear(); seleccionar("Resumen"); void yo.refetch(); } });
  const sinSesion = yo.error instanceof ErrorApi && yo.error.estado === 401;

  if (yo.isPending) return <main><p role="status">Conectando con Kubiva…</p></main>;

  if (!yo.data) return (
    <main className="acceso">
      <div className="marca">
        <img src="/marca/logo.webp" alt="" className="marca-icono" width={30} height={30} />
        Kubiva
      </div>
      <h1>Iniciar sesión</h1>
      <p className="secundario">Ingresa con la cuenta asignada por tu administrador.</p>
      <img src="/marca/hero.webp" alt="Estación de inspección visual Kubiva" className="hero-imagen" style={{ marginBottom: "1rem" }} />
      {!sinSesion && <p className="error" role="alert">{yo.error?.message ?? "No se pudo consultar la sesión."}</p>}
      <section className="tarjeta">
        <form onSubmit={e => { e.preventDefault(); entrar.mutate(Object.fromEntries(new FormData(e.currentTarget))); }}>
          <label>Correo electrónico
            <input name="email" type="email" placeholder="nombre@empresa.local" autoComplete="username" required />
          </label>
          <label>Contraseña
            <input name="password" type="password" placeholder="Tu contraseña" autoComplete="current-password" required />
          </label>
          <button className="primario" disabled={entrar.isPending}>
            {entrar.isPending ? "Verificando…" : "Entrar al panel"}
          </button>
        </form>
        {entrar.error && <p className="error" role="alert">{entrar.error.message}</p>}
      </section>
    </main>
  );

  const admin = yo.data.roles.includes("administrador");
  const opciones = [
    { nombre: "Resumen", Icono: LayoutDashboard },
    { nombre: "Pedidos", Icono: ClipboardList },
    { nombre: "Actividad y Medidas", Icono: PackageCheck },
    { nombre: "Catálogo", Icono: Boxes },
    ...(yo.data.roles.some(r => ["administrador", "operario"].includes(r)) ? [{ nombre: "Estación", Icono: Camera }] : []),
    ...(admin ? [{ nombre: "Personal", Icono: Users }, { nombre: "Auditoría", Icono: ScrollText }] : []),
  ];
  const cargando = productos.isPending || pedidos.isPending;
  const error = productos.error ?? pedidos.error;
  const listaPedidos = pedidos.data ?? [];
  const listaProductos = productos.data ?? [];

  return (
    <div className="estructura">
      <aside>
        <div className="marca">
          <img src="/marca/logo.webp" alt="" className="marca-icono" width={30} height={30} />
          Kubiva
        </div>
        <nav aria-label="Secciones de operaciones">
          {opciones.map(({ nombre, Icono }) => (
            <button key={nombre} aria-current={seccion === nombre ? "page" : undefined} onClick={() => seleccionar(nombre)}>
              <Icono size={18} strokeWidth={1.9} />{nombre}
            </button>
          ))}
        </nav>
        <div className="pie-lateral">
          Control y trazabilidad<br />Entorno local
        </div>
      </aside>
      <main>
        <header>
          <div>
            <h1>{seccion === "Resumen" ? "Centro de operaciones" : seccion}</h1>
            <span className="secundario">{yo.data.nombre} · {yo.data.roles.join(", ")}</span>
          </div>
          <div className="acciones">
            {admin && (
              <button
                className={pausa.data?.pausado ? "primario" : undefined}
                disabled={cambiarPausa.isPending}
                onClick={() => cambiarPausa.mutate(!pausa.data?.pausado)}
              >
                {pausa.data?.pausado ? <><Play size={16} /> Reanudar operación</> : <><Pause size={16} /> Pausar (receso)</>}
              </button>
            )}
            <button aria-label="Actualizar datos" title="Actualizar datos" onClick={() => { void cliente.invalidateQueries(); }}>
              <RefreshCw size={16} /> Actualizar
            </button>
            <button disabled={salir.isPending} onClick={() => salir.mutate()}>
              <LogOut size={16} /> Salir
            </button>
          </div>
        </header>

        {pausa.data?.pausado && (
          <div className="aviso" role="status">
            <strong>Operación en pausa (receso):</strong> la detección visual y la recopilación de tracking GPS están pausadas sin apagar el sistema. Pulsa «Reanudar operación» al volver.
          </div>
        )}
        {cambiarPausa.error && <p className="error" role="alert">{cambiarPausa.error.message}</p>}

        {salir.error && <p className="error" role="alert">{salir.error.message}</p>}
        {error && <p className="error" role="alert">{error.message}</p>}
        {cargando && <p role="status">Cargando registros de la organización…</p>}

        {!cargando && !error && seccion === "Resumen" && <>
          <div className="resumen">
            {[
              { nombre: "Pedidos totales", valor: listaPedidos.length },
              { nombre: "En preparación", valor: listaPedidos.filter(p => p.estado === "EnPreparacion").length },
              { nombre: "Verificados", valor: listaPedidos.filter(p => p.estado === "Verificado").length },
              { nombre: "Medidos y guardados", valor: listaPedidos.filter(p => p.estado === "Medido").length },
            ].map(x => (
              <section className="tarjeta" key={x.nombre}>
                <span className="secundario">{x.nombre}</span>
                <strong>{x.valor}</strong>
              </section>
            ))}
          </div>
          {yo.data.roles.some(r => ["administrador", "operario"].includes(r)) && (
            <PanelActividadTrabajador
              usuario={yo.data}
              pedidos={listaPedidos}
              pausado={!!pausa.data?.pausado}
              titulo="Monitor de actividad y mapa de calor en vivo"
            />
          )}
          <section className="tarjeta">
            <div className="hero-flujo">
              <div>
                <div className="acciones" style={{ marginBottom: ".75rem" }}>
                  <div className="mosaico-animado" role="img" aria-label="Secuencia animada de escaneo y verificación de caja" />
                  <div>
                    <h2 style={{ marginBottom: ".2rem" }}>Flujo de operación</h2>
                    <small>Acceso biométrico → Inspección visual → Medición ARCore → Tracking</small>
                  </div>
                </div>
                <p className="secundario">
                  El trabajador ingresa con rostro o credenciales, activa su tracking de jornada, verifica los productos con cámara USB y guarda las dimensiones de cada caja desde el celular.
                </p>
                <div className="acciones" style={{ marginTop: "1rem" }}>
                  <button className="primario" onClick={() => seleccionar("Pedidos")}>Ir a Pedidos</button>
                  <button onClick={() => seleccionar("Catálogo")}>Configurar Catálogo</button>
                  {yo.data.roles.some(r => ["administrador", "operario"].includes(r)) && (
                    <button onClick={() => seleccionar("Estación")}>Abrir Estación</button>
                  )}
                  <button onClick={() => seleccionar("Actividad y Medidas")}>Ver Medidas y Actividad</button>
                </div>
              </div>
              <img src="/marca/hero.webp" alt="Ilustración de inspección visual de paquetes electrónicos" className="hero-imagen" />
            </div>
          </section>
        </>}

        {!cargando && !error && seccion === "Pedidos" && <PanelPedidos pedidos={listaPedidos} productos={listaProductos} usuario={yo.data} />}
        {!cargando && !error && seccion === "Catálogo" && <PanelCatalogo productos={listaProductos} administrador={admin} />}
        {!cargando && !error && seccion === "Estación" && <PanelEstacion pedidos={listaPedidos} usuario={yo.data} />}
        {!cargando && !error && seccion === "Actividad y Medidas" && <PanelLogistica pedidos={listaPedidos} usuario={yo.data} pausado={!!pausa.data?.pausado} />}
        {admin && seccion === "Personal" && <PanelUsuarios />}
        {admin && seccion === "Auditoría" && <PanelAuditoria />}
      </main>
    </div>
  );
}
