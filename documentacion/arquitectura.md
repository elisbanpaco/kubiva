# Arquitectura actual

Monorepo local: Next.js, API ASP.NET Core, PostgreSQL/PostGIS, proceso Python/OpenCV y app Flutter/Android con actividad Kotlin/ARCore. Operación y límites en [MVP local](mvp-local.md).

## Servicios y red

`iniciar_local.py` inicia PostgreSQL exclusivamente con `docker --context default compose`, conserva su volumen y ejecuta las aplicaciones nativas en el host. No utiliza Docker Desktop. La API y la web pueden enlazar una IP privada explícita; Python permanece en loopback. No hay exposición pública ni HTTPS configurado.

Navegador → Next.js `/api/*` → API → EF Core → PostgreSQL. Flutter → REST → API. API → REST autenticado con secreto interno → Python. Kotlin ejecuta medición ARCore en el teléfono, sin enviar un stream a la PC.

## Identidad y aislamiento

Identity proporciona cookies HttpOnly para web y tokens bearer opacos para Android. No hay registro público ni emisor JWT propio. Administración crea personal con rol y organización. Operaciones de negocio se filtran por organización; referencias y relaciones compuestas evitan mezclar pedidos/productos.

Las escrituras con cookies requieren antiforgery y origen permitido. El login explícito `useCookies=false` devuelve tokens y no establece sesión de navegador. La sesión móvil exige además una prueba facial protegida con Data Protection, vinculada a usuario, token y versión del enrolamiento, durante una hora. Revocar la referencia invalida esa prueba. La web conserva credenciales para operación supervisada.

El enrolamiento facial es presencial y administrativo, con consentimiento. Python calcula una referencia SFace o compara una captura 1:1; la API cifra la referencia con Data Protection y no persiste la fotografía facial. Las referencias expiran a los 90 días; una tarea horaria elimina las vencidas cuando la API está operativa. No hay prueba de vida. Las claves privadas locales requieren copia de seguridad junto con la base.

## Inspección y trazabilidad

La API es autoridad de estados. Preparar selecciona responsable. Solo evidencia real, reciente, estable y coincidente permite `Verificado`; una discrepancia conserva preparación. La API obtiene de Python el resultado y el JPEG del mismo fotograma. La última inspección se guarda transaccionalmente en la operación del pedido; la foto solo se sirve mediante endpoint autenticado.

Un pedido representa una caja. Medir registra dimensiones en metros y método explícito `arcore_depth` o `cinta_manual`. La app nativa obtiene cuatro vértices mediante hit-tests, comprueba profundidad, seguimiento y perpendicularidad y devuelve dimensiones. La precisión debe contrastarse físicamente.

El planificador organiza cajas medidas en filas sobre el piso, admite giro horizontal, respeta dimensiones y declara no colocados. El plan es provisional y no se persiste como autorización de carga; no considera peso o apilamiento.

Python mantiene una captura única y un hilo de inferencia que consume el último fotograma. El adaptador YOLOX carga ONNX CPU y valida contrato/manifiesto. La estación se reserva por organización y pedido. En modo carga usa una caja seleccionada por sesión y una línea vertical con histéresis; los retrocesos descuentan y varias cajas bloquean. Confirmar el cruce permite preparar despacho. No es tracking multiobjeto ni identificación automática de pedidos.

Despachar asigna repartidor. Flutter guarda coordenadas en una cola privada por servidor/cuenta y envía lotes con UUID; reintentos no duplican ni modifican puntos. Se registra fecha y precisión. La API valida responsable, organización, coordenadas y ventana temporal. La web muestra un mapa local de coordenadas con polling; el hub SignalR está disponible, pero aún no hay suscripción web. Entrega e incidencia son acciones distintas del repartidor. No se promete GPS con app cerrada ni firma de recepción.

## Dependencias y licencias

Versiones directas en `servicios/api/CargoProof.Api.csproj` y `aplicaciones/web/package.json`; resoluciones transitivas en `packages.lock.json` y `pnpm-lock.yaml`. EF Core, ASP.NET Core, Next.js, React, TanStack Query, Tailwind, shadcn/ui, Radix, cva, clsx y tailwind-merge son proyectos con licencia MIT; Lucide usa ISC y Npgsql la licencia PostgreSQL. Los tipos y herramientas conservan sus licencias dentro de los paquetes. PostgreSQL/PostGIS y la imagen Compose tienen sus propias licencias; PostGIS es GPL.

El adaptador de YOLOX se implementó contra el contrato de inferencia oficial, sin incorporar sus pesos ni instalar su repositorio. ONNX Runtime y FastAPI usan MIT, NumPy BSD y OpenCV Apache 2.0. Las versiones del motor están fijadas en su `pyproject.toml` y `uv.lock`. La revisión de pesos y procedencia de datasets sigue pendiente antes de descargarlos. No hay entrenamiento Colab ni material empresarial enviado a terceros.

Fuentes de referencia: [Identity oficial](https://learn.microsoft.com/aspnet/core/security/authentication/identity-api-authorization?view=aspnetcore-10.0), [aviso de actualización de Identity](https://github.com/advisories/GHSA-47j5-f64q-w7xc), [Next.js](https://nextjs.org/docs), [shadcn/ui](https://ui.shadcn.com/docs/components/button), [inferencia ONNX YOLOX](https://github.com/Megvii-BaseDetection/YOLOX/blob/main/demo/ONNXRuntime/onnx_inference.py).
