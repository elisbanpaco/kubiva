"use client";
import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Activity, Clock, Footprints, MapPin, PackageCheck, Radio } from "lucide-react";
import { api } from "@/servicios/api";
import type { Operador, Pedido, Usuario } from "@/tipos/operaciones";

type Posicion = {
  id: string;
  latitud: number;
  longitud: number;
  precisionM: number;
  instanteUtc: string;
};

const PRECISION_MAX_M = 25;
const ESCALA_MIN_M = 20;
const MAX_DELTA_SEG = 60;

function distanciaMetros(a: Posicion, b: Posicion): number {
  const rad = Math.PI / 180;
  const dLat = (b.latitud - a.latitud) * rad;
  const dLon = (b.longitud - a.longitud) * rad;
  const s =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(a.latitud * rad) * Math.cos(b.latitud * rad) * Math.sin(dLon / 2) ** 2;
  return 6371000 * 2 * Math.atan2(Math.sqrt(s), Math.sqrt(1 - s));
}

function formatoDuracion(segundos: number): string {
  const total = Math.max(0, Math.round(segundos));
  if (total < 60) return `${total} s`;
  const min = Math.floor(total / 60);
  const seg = total % 60;
  if (min < 60) return seg > 0 ? `${min} min ${seg} s` : `${min} min`;
  const hrs = Math.floor(min / 60);
  const remMin = min % 60;
  return `${hrs} h ${remMin} min`;
}

export function PanelActividadTrabajador({
  usuario,
  pedidos,
  pausado = false,
  titulo = "Actividad y mapa de calor del personal",
}: {
  usuario: Usuario;
  pedidos: Pedido[];
  pausado?: boolean;
  titulo?: string;
}) {
  const [trabajadorId, elegirTrabajador] = useState(usuario.id);
  const [ventanaHoras, cambiarVentana] = useState<number>(8);

  const operadores = useQuery({
    queryKey: ["operadores-tracking"],
    queryFn: () => api<Operador[]>("/usuarios/operadores"),
  });

  const trackingTurno = useQuery({
    queryKey: ["tracking-turno", trabajadorId, ventanaHoras],
    queryFn: () =>
      api<Posicion[]>(
        `/logistica/tracking/${trabajadorId}${ventanaHoras > 0 ? `?horas=${ventanaHoras}` : ""}`,
      ),
    enabled: !!trabajadorId,
    refetchInterval: 2000,
  });

  const listaOperadores = operadores.data?.length
    ? operadores.data
    : [{ id: usuario.id, nombre: usuario.nombre }];

  const trabajadorActual =
    listaOperadores.find(o => o.id === trabajadorId)?.nombre ?? usuario.nombre;

  const pedidosTrabajador = pedidos.filter(p => p.operadorId === trabajadorId);
  const verificados = pedidosTrabajador.filter(p =>
    ["Verificado", "Medido"].includes(p.estado),
  ).length;
  const medidos = pedidosTrabajador.filter(p => p.estado === "Medido").length;

  return (
    <section className="tarjeta">
      <div className="tarjeta-cabecera">
        <div>
          <h2>{titulo}</h2>
          <p className="secundario" style={{ marginTop: ".15rem" }}>
            Seguimiento automático desde el ingreso en el celular · zonas cálidas muestran mayor permanencia.
          </p>
        </div>
        <div className="acciones">
          <div className="grupo-segmento" role="group" aria-label="Ventana de tiempo">
            {[
              { horas: 8, texto: "Turno 8 h" },
              { horas: 24, texto: "Hoy 24 h" },
              { horas: 0, texto: "Todo" },
            ].map(op => (
              <button
                key={op.horas}
                type="button"
                className={ventanaHoras === op.horas ? "segmento activo" : "segmento"}
                onClick={() => cambiarVentana(op.horas)}
              >
                {op.texto}
              </button>
            ))}
          </div>
          <label style={{ minWidth: 210 }}>
            <select
              aria-label="Seleccionar trabajador"
              value={trabajadorId}
              onChange={e => elegirTrabajador(e.target.value)}
            >
              {listaOperadores.map(o => (
                <option key={o.id} value={o.id}>
                  {o.nombre}
                </option>
              ))}
            </select>
          </label>
        </div>
      </div>

      {pausado && (
        <div className="aviso" role="status">
          El seguimiento está en pausa por receso. Los nuevos desplazamientos volverán a registrarse al reanudar.
        </div>
      )}

      {trackingTurno.error && (
        <p className="error" role="alert">
          {trackingTurno.error.message}
        </p>
      )}

      {trackingTurno.isPending ? (
        <p className="vacio" role="status">
          Cargando actividad de {trabajadorActual}…
        </p>
      ) : trackingTurno.data?.length ? (
        <MapaCalorActividad
          puntosBrutos={trackingTurno.data}
          verificados={verificados}
          medidos={medidos}
        />
      ) : (
        <div className="vacio">
          <p style={{ margin: "0 auto .35rem", fontWeight: 600, color: "var(--tinta)" }}>
            Sin registros de ubicación para {trabajadorActual}
          </p>
          <p className="secundario" style={{ margin: "0 auto" }}>
            El mapa de calor comenzará a dibujarse automáticamente en cuanto el trabajador inicie sesión en la app móvil.
          </p>
        </div>
      )}
    </section>
  );
}

function MapaCalorActividad({
  puntosBrutos,
  verificados,
  medidos,
}: {
  puntosBrutos: Posicion[];
  verificados: number;
  medidos: number;
}) {
  // Filtrar lecturas con mala precisión GPS para evitar saltos falsos en interiores.
  const puntosFiltrados = puntosBrutos.filter(p => p.precisionM <= PRECISION_MAX_M);
  const puntos = puntosFiltrados.length >= 2 ? puntosFiltrados : puntosBrutos;
  const descartados = puntosBrutos.length - puntosFiltrados.length;

  // Convertir coordenadas a metros locales relativos al centro para respetar escala real.
  const latRef = puntos.reduce((s, p) => s + p.latitud, 0) / puntos.length;
  const lonRef = puntos.reduce((s, p) => s + p.longitud, 0) / puntos.length;
  const cosLat = Math.max(0.01, Math.cos((latRef * Math.PI) / 180));
  const metrosPorGrado = 111_320;

  const locales = puntos.map(p => ({
    ...p,
    mx: (p.longitud - lonRef) * metrosPorGrado * cosLat,
    my: (p.latitud - latRef) * metrosPorGrado,
  }));

  let minX = Math.min(...locales.map(p => p.mx));
  let maxX = Math.max(...locales.map(p => p.mx));
  let minY = Math.min(...locales.map(p => p.my));
  let maxY = Math.max(...locales.map(p => p.my));

  // Mantener escala mínima de 20 m para que pequeños saltos de GPS no se estiren en toda la pantalla.
  const centroX = (minX + maxX) / 2;
  const centroY = (minY + maxY) / 2;
  const anchoM = Math.max(ESCALA_MIN_M, (maxX - minX) * 1.25);
  const altoM = Math.max(ESCALA_MIN_M * 0.55, (maxY - minY) * 1.25);
  minX = centroX - anchoM / 2;
  maxX = centroX + anchoM / 2;
  minY = centroY - altoM / 2;
  maxY = centroY + altoM / 2;

  const viewW = 840;
  const viewH = 380;
  const padX = 48;
  const padY = 38;
  const escala = Math.min((viewW - padX * 2) / anchoM, (viewH - padY * 2) / altoM);
  const offsetX = (viewW - anchoM * escala) / 2;
  const offsetY = (viewH - altoM * escala) / 2;

  const xy = (p: { mx: number; my: number }): [number, number] => [
    offsetX + (p.mx - minX) * escala,
    viewH - offsetY - (p.my - minY) * escala,
  ];

  // Métricas reales de actividad y permanencia por celda (ponderadas por tiempo en segundos).
  let distancia = 0;
  let segMovimiento = 0;
  let segDetenido = 0;
  const celdas = new Map<string, { x: number; y: number; segundos: number }>();
  let maxSegundos = 1;

  for (let i = 0; i < locales.length; i++) {
    const p = locales[i];
    const [px, py] = xy(p);
    let dt = 8;
    if (i > 0) {
      const anterior = locales[i - 1];
      const crudoDt = (Date.parse(p.instanteUtc) - Date.parse(anterior.instanteUtc)) / 1000;
      dt = Math.max(0, Math.min(MAX_DELTA_SEG, crudoDt));
      const d = distanciaMetros(anterior, p);
      const umbralRuido = Math.max(1.8, ((p.precisionM + anterior.precisionM) / 2) * 0.35);
      if (dt > 0 && d >= umbralRuido && d / dt >= 0.35) {
        distancia += d;
        segMovimiento += dt;
      } else {
        segDetenido += dt;
      }
    }

    const gx = Math.round(px / 30) * 30;
    const gy = Math.round(py / 30) * 30;
    const clave = `${gx},${gy}`;
    const actual = celdas.get(clave) ?? { x: gx, y: gy, segundos: 0 };
    actual.segundos += Math.max(1, dt);
    if (actual.segundos > maxSegundos) maxSegundos = actual.segundos;
    celdas.set(clave, actual);
  }

  const totalSeg = segMovimiento + segDetenido;
  const pctActivo = totalSeg > 0 ? Math.round((segMovimiento / totalSeg) * 100) : 0;
  const ultimo = locales[locales.length - 1];
  const primero = locales[0];
  const puntoInicio = xy(primero);
  const puntoFinal = xy(ultimo);
  const barraMetros = anchoM <= 30 ? 5 : anchoM <= 80 ? 10 : 25;
  const barraPx = barraMetros * escala;

  return (
    <div>
      <div className="franja-metricas">
        <div className="metrica-item">
          <span className="secundario">
            <Activity size={14} strokeWidth={2} /> Actividad en turno
          </span>
          <strong className="num">{pctActivo}%</strong>
          <small>
            {formatoDuracion(segMovimiento)} activo · {formatoDuracion(segDetenido)} detenido
          </small>
        </div>
        <div className="metrica-item">
          <span className="secundario">
            <Footprints size={14} strokeWidth={2} /> Distancia filtrada
          </span>
          <strong className="num">{distancia.toFixed(1)} m</strong>
          <small>{puntos.length} puntos válidos</small>
        </div>
        <div className="metrica-item">
          <span className="secundario">
            <PackageCheck size={14} strokeWidth={2} /> Productividad
          </span>
          <strong className="num">
            {medidos} <span style={{ fontSize: ".9rem", fontWeight: 500, color: "var(--tinta-suave)" }}>medidos</span>
          </strong>
          <small>{verificados} verificados en total</small>
        </div>
        <div className="metrica-item">
          <span className="secundario">
            <Radio size={14} strokeWidth={2} /> Señal GPS
          </span>
          <strong className="num">±{ultimo.precisionM.toFixed(1)} m</strong>
          <small>
            <Clock size={12} style={{ display: "inline", verticalAlign: "-1px" }} />{" "}
            {new Date(ultimo.instanteUtc).toLocaleTimeString("es-PE")}
          </small>
        </div>
      </div>

      <div className="lienzo-calor">
        <svg
          viewBox={`0 0 ${viewW} ${viewH}`}
          role="img"
          aria-label="Mapa de calor de permanencia y recorrido del trabajador"
          style={{ width: "100%", display: "block" }}
        >
          <defs>
            <pattern id="cuadricula-calor" width="40" height="40" patternUnits="userSpaceOnUse">
              <path d="M 40 0 L 0 0 0 40" fill="none" stroke="#dce6e1" strokeWidth="1" />
            </pattern>
            <radialGradient id="calor-alto">
              <stop offset="0%" stopColor="#dc2626" stopOpacity="0.62" />
              <stop offset="55%" stopColor="#f97316" stopOpacity="0.28" />
              <stop offset="100%" stopColor="#dc2626" stopOpacity="0" />
            </radialGradient>
            <radialGradient id="calor-medio">
              <stop offset="0%" stopColor="#f59e0b" stopOpacity="0.52" />
              <stop offset="100%" stopColor="#f59e0b" stopOpacity="0" />
            </radialGradient>
            <radialGradient id="calor-bajo">
              <stop offset="0%" stopColor="#10b981" stopOpacity="0.40" />
              <stop offset="100%" stopColor="#10b981" stopOpacity="0" />
            </radialGradient>
          </defs>

          <rect width={viewW} height={viewH} fill="#f1f5f3" />
          <rect width={viewW} height={viewH} fill="url(#cuadricula-calor)" />

          {Array.from(celdas.values()).map((c, i) => {
            const intensidad = c.segundos / maxSegundos;
            const grad =
              intensidad > 0.62
                ? "url(#calor-alto)"
                : intensidad > 0.28
                  ? "url(#calor-medio)"
                  : "url(#calor-bajo)";
            return <circle key={i} cx={c.x} cy={c.y} r={24 + intensidad * 32} fill={grad} />;
          })}

          <polyline
            points={locales.map(p => xy(p).join(",")).join(" ")}
            fill="none"
            stroke="#0f3329"
            strokeWidth="2.2"
            strokeOpacity="0.72"
            strokeLinecap="round"
            strokeLinejoin="round"
          />

          <circle cx={puntoInicio[0]} cy={puntoInicio[1]} r="5" fill="#ffffff" stroke="#0f3329" strokeWidth="2.2">
            <title>Inicio del recorrido</title>
          </circle>
          <circle
            cx={puntoFinal[0]}
            cy={puntoFinal[1]}
            r="12"
            fill="#14644e"
            fillOpacity="0.22"
            style={{ transition: "cx 0.6s ease, cy 0.6s ease" }}
          />
          <circle
            cx={puntoFinal[0]}
            cy={puntoFinal[1]}
            r="6"
            fill="#14644e"
            stroke="#ffffff"
            strokeWidth="2.2"
            style={{ transition: "cx 0.6s ease, cy 0.6s ease" }}
          >
            <title>Posición más reciente (actualiza cada 2 s)</title>
          </circle>

          <g transform={`translate(18, ${viewH - 22})`}>
            <line x1="0" y1="0" x2={Math.min(140, Math.max(36, barraPx))} y2="0" stroke="#4e665e" strokeWidth="2" />
            <line x1="0" y1="-4" x2="0" y2="4" stroke="#4e665e" strokeWidth="2" />
            <line
              x1={Math.min(140, Math.max(36, barraPx))}
              y1="-4"
              x2={Math.min(140, Math.max(36, barraPx))}
              y2="4"
              stroke="#4e665e"
              strokeWidth="2"
            />
            <text x={Math.min(140, Math.max(36, barraPx)) + 8} y="4" fontSize="12" fill="#4e665e" fontFamily="var(--font-mono), monospace">
              {barraMetros} m
            </text>
          </g>
        </svg>
      </div>

      <div className="pie-calor">
        <div className="leyenda-calor">
          <span>
            <i className="punto-leyenda" style={{ background: "#10b981" }} /> Paso breve
          </span>
          <span>
            <i className="punto-leyenda" style={{ background: "#f59e0b" }} /> Permanencia media
          </span>
          <span>
            <i className="punto-leyenda" style={{ background: "#dc2626" }} /> Alta permanencia / detenido
          </span>
          <span>
            <MapPin size={13} style={{ color: "var(--verde)" }} /> Posición actual
          </span>
        </div>
        {descartados > 0 && (
          <small>
            Se filtraron {descartados} lecturas con precisión &gt; {PRECISION_MAX_M} m para evitar saltos en interiores.
          </small>
        )}
      </div>
    </div>
  );
}
