export type Usuario = { id: string; nombre: string; email: string; roles: string[] };
export type Operador = { id: string; nombre: string };
export type Producto = {
  id: string; sku: string; nombre: string; claseReconocible: string | null;
  esDemo: boolean; activo: boolean;
};
export type Linea = { productoId: string; cantidadEsperada: number };
export type Pedido = {
  id: string; referencia: string; destinatario: string; estado: string;
  esDemo: boolean; creadoUtc: string; operadorId: string | null;
  lineas: (Linea & { producto: Producto })[];
};
export type Auditoria = { id: string; accion: string; entidadId: string; usuarioId: string; instanteUtc: string };
export const estados: Record<string, string> = {
  Creado: "Creado", EnPreparacion: "En preparación", Verificado: "Verificado", Empaquetado: "Empaquetado",
  Medido: "Medido", PreparadoParaDespacho: "Preparado para despacho", EnDistribucion: "En distribución",
  Entregado: "Entregado", ConIncidencia: "Con incidencia",
};
