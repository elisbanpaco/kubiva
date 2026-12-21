import type { Metadata } from "next";
import { Proveedores } from "@/componentes/proveedores";
import "./globals.css";

export const metadata: Metadata = {
  title: "CargoProof AI · Operaciones",
  description: "Control de pedidos, inspección visual y trazabilidad logística",
};

export default function Layout({ children }: Readonly<{ children: React.ReactNode }>) {
  return (
    <html lang="es">
      <body>
        <Proveedores>{children}</Proveedores>
      </body>
    </html>
  );
}
