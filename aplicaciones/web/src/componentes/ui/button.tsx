import { Slot } from "@radix-ui/react-slot";
import { cva, type VariantProps } from "class-variance-authority";
import { clsx } from "clsx";
import { twMerge } from "tailwind-merge";
import type { ComponentProps } from "react";

// Patrón Button de shadcn/ui (MIT), adaptado a los colores de CargoProof.
const variantes = cva("inline-flex items-center justify-center gap-2 whitespace-nowrap disabled:pointer-events-none [&_svg]:shrink-0", {
  variants: { variant: { default: "primario", outline: "bg-white" } },
  defaultVariants: { variant: "default" },
});

export function Button({ className, variant, asChild = false, ...props }:
  ComponentProps<"button"> & VariantProps<typeof variantes> & { asChild?: boolean }) {
  const Componente = asChild ? Slot : "button";
  return <Componente data-slot="button" className={twMerge(clsx(variantes({ variant }), className))} {...props} />;
}
