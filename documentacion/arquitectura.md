# Arquitectura inicial

Monorepo con una API modular .NET, una web Next.js y un proceso Python de visión. El motor tiene manifiesto, lockfile, versión de Python y entorno propios en `servicios/vision`; se retiró de la raíz la inicialización Python duplicada. La aplicación móvil aún no se implementó.

## Flujo actual

Navegador → Next.js `/api/*` → controladores .NET → EF Core → PostgreSQL/PostGIS.

La API es la única autoridad de negocio. Identity proporciona cookies web y tokens bearer opacos; no existe un emisor JWT propio. `/api/autenticacion/register` devuelve 404. `/api/usuarios` exige administrador y crea cuentas dentro de su organización con un rol permitido, usando una transacción.

Los datos empresariales se filtran por la organización incluida en claims firmados por Identity. Las referencias de SKU y pedido son únicas por organización; las relaciones de detalles usan claves compuestas para impedir mezclar productos/pedidos de otras organizaciones. Los roles y usuarios de Identity son globales; sus consultas de administración se limitan explícitamente a la organización del actor.

Catálogo y pedidos registran auditoría en el mismo `SaveChanges` que la mutación. Los pedidos usan una versión de concurrencia para rechazar escrituras simultáneas. Solo se permite `Creado → EnPreparacion` mediante selección de responsable; las otras transiciones se implementarán junto con sus requisitos y evidencias. Los productos usados en pedidos no se pueden renombrar/reclasificar. La baja de producto es lógica; la eliminación de pedidos solo se admite antes de iniciar preparación y conserva la auditoría.

La web mantiene el estado remoto en TanStack Query. No almacena tokens en localStorage. Cada escritura obtiene token antiforgery, además de comprobarse el origen en la API para clientes de navegador. El login de Identity limita diez solicitudes por IP/minuto. Android usará el mismo login con tokens de Identity y Secure Storage cuando exista la app.

SignalR agrega conexiones exclusivamente al grupo de la organización autenticada y publica identificadores de pedidos cambiados. El dashboard y la estación actual consultan snapshots REST periódicamente; la suscripción web y reconexión SignalR se incorporarán con la persistencia de observaciones y los siguientes módulos.

La estación usa REST hacia un proceso Python autenticado con secreto interno, sin acceso a PostgreSQL. Para iniciar captura, la API valida pedido en preparación y que el usuario sea el responsable seleccionado. Python reserva la estación por organización y contexto; se comprueba la organización bajo bloqueo al consultar imágenes/observaciones o detener, evitando mezclar capturas en cambios concurrentes. El cliente recibe JPEG limitado mediante la API, con límite de seis solicitudes por usuario/segundo; el secreto nunca llega al navegador. La cámara es un único `VideoCapture`; otro hilo consume exclusivamente el último frame. El adaptador YOLOX carga una sesión ONNX CPU una sola vez y valida manifiesto/hash/contrato. Sin pesos no hay detecciones. No se ha implementado todavía la confirmación ni la persistencia de inspecciones/fotos.

## Límites pendientes

- No existen aún entidades/evidencias de inspección, paquetes, mediciones, sesiones de carga, eventos, envíos, posiciones o entregas. No se sustituyen por contadores ni estados inventados.
- Falta la verificación facial posterior al login, el consentimiento/retención y la alternativa autorizada. La sesión actual representa únicamente credenciales de cuenta.
- PostGIS se declara en la migración; las coordenadas e índices espaciales se incorporarán con envíos reales.
- No se ha verificado todavía la migración en PostgreSQL ni las acciones autenticadas, porque no hay servidor de base de datos arrancado.
- Faltan almacenamiento privado de fotos, autenticación Python, idempotencia de eventos/GPS y revisión integral de despliegue.
- No se sirve contenido privado desde una carpeta estática ni se ha publicado el sistema en internet.

## Dependencias y licencias

Versiones directas en `servicios/api/CargoProof.Api.csproj` y `aplicaciones/web/package.json`; resoluciones transitivas en `packages.lock.json` y `pnpm-lock.yaml`. EF Core, ASP.NET Core, Next.js, React, TanStack Query, Tailwind, shadcn/ui, Radix, cva, clsx y tailwind-merge son proyectos con licencia MIT; Lucide usa ISC y Npgsql la licencia PostgreSQL. Los tipos y herramientas conservan sus licencias dentro de los paquetes. PostgreSQL/PostGIS y la imagen Compose tienen sus propias licencias; PostGIS es GPL.

El adaptador de YOLOX se implementó contra el contrato de inferencia oficial, sin incorporar sus pesos ni instalar su repositorio. ONNX Runtime y FastAPI usan MIT, NumPy BSD y OpenCV Apache 2.0. Las versiones del motor están fijadas en su `pyproject.toml` y `uv.lock`. La revisión de pesos y procedencia de datasets sigue pendiente antes de descargarlos. No hay entrenamiento Colab ni material empresarial enviado a terceros.

Fuentes de referencia: [Identity oficial](https://learn.microsoft.com/aspnet/core/security/authentication/identity-api-authorization?view=aspnetcore-10.0), [aviso de actualización de Identity](https://github.com/advisories/GHSA-47j5-f64q-w7xc), [Next.js](https://nextjs.org/docs), [shadcn/ui](https://ui.shadcn.com/docs/components/button), [inferencia ONNX YOLOX](https://github.com/Megvii-BaseDetection/YOLOX/blob/main/demo/ONNXRuntime/onnx_inference.py).
