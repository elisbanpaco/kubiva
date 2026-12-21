export class ErrorApi extends Error {
  constructor(public estado: number, mensaje: string) { super(mensaje); }
}

export async function api<T>(ruta: string, opciones?: RequestInit): Promise<T> {
  const cabeceras = new Headers(opciones?.headers);
  if (opciones?.body) cabeceras.set("Content-Type", "application/json");
  if (opciones?.method && !["GET", "HEAD"].includes(opciones.method)) {
    const csrf = await fetch("/api/autenticacion/csrf", { cache: "no-store" });
    if (!csrf.ok) throw new ErrorApi(csrf.status, "No se pudo proteger el formulario.");
    cabeceras.set("X-CSRF-TOKEN", (await csrf.json()).token);
  }
  const respuesta = await fetch(`/api${ruta}`, { ...opciones, headers: cabeceras, cache: "no-store" });
  const texto = await respuesta.text();
  if (!respuesta.ok) {
    const credencialesRechazadas = respuesta.status === 401 && ruta.startsWith("/autenticacion/login");
    let mensaje = credencialesRechazadas ? "Correo o contraseña incorrectos. Si realizó varios intentos, espere unos minutos."
      : respuesta.status === 401 ? "Inicie sesión con sus credenciales."
      : respuesta.status === 403 ? "Su cuenta no tiene permiso para esta acción."
      : respuesta.status === 429 ? "Demasiados intentos. Espere un minuto y vuelva a intentarlo."
      : respuesta.status >= 500 ? "La API no está disponible. Revise el servicio y PostgreSQL."
      : "No se pudo completar la operación.";
    if (respuesta.status < 500 && texto && !credencialesRechazadas) {
      try {
        const problema = JSON.parse(texto);
        mensaje = problema.detail ?? problema.errores?.join("; ") ??
          (problema.errors ? Object.values(problema.errors).flat().join("; ") : mensaje);
      } catch { if (!texto.startsWith("<")) mensaje = texto.slice(0, 300); }
    }
    throw new ErrorApi(respuesta.status, mensaje);
  }
  return texto.trim() ? JSON.parse(texto) as T : undefined as T;
}

export const json = (method: string, datos: unknown): RequestInit => ({ method, body: JSON.stringify(datos) });
