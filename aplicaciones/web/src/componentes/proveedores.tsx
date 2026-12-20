"use client";
import { useState } from "react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

export function Proveedores({ children }: { children: React.ReactNode }) {
  const [cliente] = useState(() => new QueryClient({ defaultOptions: {
    queries: { retry: false, staleTime: 15_000 }, mutations: { retry: false },
  } }));
  return <QueryClientProvider client={cliente}>{children}</QueryClientProvider>;
}
