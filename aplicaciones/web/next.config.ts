import type { NextConfig } from "next";

const configuracion: NextConfig = {
  poweredByHeader: false,
  async rewrites() {
    const api = process.env.API_ORIGEN ?? "http://127.0.0.1:5050";
    return [{ source: "/api/:ruta*", destination: `${api}/api/:ruta*` }];
  },
};
export default configuracion;
