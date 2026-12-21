# CargoProof AI

MVP en construcción para control de pedidos, inspección visual y trazabilidad logística. El alcance y las fases están en [documentacion/plan.md](documentacion/plan.md). Para arrancar el incremento actual y usar Flutter, siga [MVP local](documentacion/mvp-local.md).

Base inicial (el incremento local actual se detalla en [MVP local](documentacion/mvp-local.md)): API .NET 10 con Identity, roles, organización, catálogo, pedidos, selección de responsable, auditoría y migración inicial; web Next.js y estación conectadas mediante proxy del mismo origen; motor Python con captura única, previsualización y adaptador ONNX YOLOX. **El flujo integral aún requiere validación con base y dispositivos físicos.** No hay reconocimiento, mediciones ni posiciones simuladas.

## Estructura del repositorio

```text
aplicaciones/web/    Next.js y pnpm
servicios/api/       ASP.NET Core y NuGet
servicios/vision/    Python y uv
aprendizaje/         Configuración de modelos
documentacion/      Plan, arquitectura y verificaciones
```

La raíz organiza el monorepo y la configuración compartida. El proyecto Python está en `servicios/vision`, con su propio `pyproject.toml`, `uv.lock`, `.python-version` y entorno `.venv`. Los comandos de uv de este README se ejecutan desde esa carpeta; los de pnpm, desde `aplicaciones/web`.

## Requisitos

- SDK .NET 10 compatible con `global.json` y runtime **ASP.NET Core 10.0.16 o parche posterior de .NET 10**. El proyecto exige esa versión mínima; el runtime global 10.0.4 de la máquina de diagnóstico no alcanza.
- Node.js 24 y **pnpm 12.18.0**. No usar npm para instalar o generar lockfiles.
- Docker Engine de la terminal, contexto `default`, arrancado con Compose, o PostgreSQL con extensión PostGIS existente. El arranque del MVP no usa Docker Desktop.
- Python 3.13 y uv para el motor de visión. La app Flutter/Android está en `aplicaciones/movil`; requiere SDK Android y un teléfono ARCore Depth para medición.

Se priorizan compilaciones, comprobaciones manuales y verificaciones pequeñas de lógica; no se añade una suite extensa en esta etapa. Los lockfiles de NuGet y pnpm fijan las resoluciones.

## PostgreSQL, Linux y Windows

En la raíz, copiar `.env.ejemplo` a `.env` y definir `POSTGRES_PASSWORD` con una contraseña local nueva. No publicar ese archivo.

Bash:

```bash
cp .env.ejemplo .env
# Editar .env y definir POSTGRES_PASSWORD antes del siguiente comando.
docker --context default compose up -d base-datos
docker --context default compose ps
```

PowerShell:

```powershell
Copy-Item .env.ejemplo .env
# Editar .env y definir POSTGRES_PASSWORD antes del siguiente comando.
docker --context default compose up -d base-datos
docker --context default compose ps
```

Compose publica PostgreSQL únicamente en `127.0.0.1:5434` y conserva datos en un volumen. No ejecutar `down -v` si desea conservarlos. Con una instancia existente, usar una base dedicada; la cuenta de inicialización debe poder crear la extensión PostGIS. La API no inicia ni instala Docker automáticamente.

## API y creación del administrador

`.env` se usa por Compose; **dotnet no lo importa automáticamente**. Exportar configuración en la terminal que arrancará la API. Usar los mismos datos de PostgreSQL de `.env`. Elegir correo real de administración y contraseña de al menos 12 caracteres, con mayúscula, minúscula, número y símbolo. Evitar escribir secretos en terminales compartidas o guardar su historial.

Bash (valores entre `<...>` deben sustituirse):

```bash
export ASPNETCORE_ENVIRONMENT=Development
export ASPNETCORE_URLS=http://127.0.0.1:5050
export ConnectionStrings__Principal='Host=127.0.0.1;Port=5434;Database=cargoproof;Username=cargoproof;Password=<contraseña-db>'
export Administrador__Correo='<correo-admin>'
read -rs -p 'Contraseña inicial: ' Administrador__Clave
export Administrador__Clave
export Inicializacion__Migrar=true
export Inicializacion__CatalogoDemo=false
dotnet build servicios/api/CargoProof.Api.csproj
dotnet run --project servicios/api --no-build
```

En zsh, sustituir la lectura de contraseña por `read -rs 'Administrador__Clave?Contraseña inicial: '`.

PowerShell:

```powershell
$env:ASPNETCORE_ENVIRONMENT = 'Development'
$env:ASPNETCORE_URLS = 'http://127.0.0.1:5050'
$env:ConnectionStrings__Principal = 'Host=127.0.0.1;Port=5434;Database=cargoproof;Username=cargoproof;Password=<contraseña-db>'
$env:Administrador__Correo = '<correo-admin>'
$clave = Read-Host 'Contraseña inicial' -AsSecureString
$env:Administrador__Clave = [System.Net.NetworkCredential]::new('', $clave).Password
$env:Inicializacion__Migrar = 'true'
$env:Inicializacion__CatalogoDemo = 'false'
dotnet build servicios/api/CargoProof.Api.csproj
dotnet run --project servicios/api --no-build
```

Con `Inicializacion__Migrar=true`, se aplica la migración versionada antes de dar servicio. Usarlo en el primer arranque local; después se puede volver a `false`. La cuenta inicial se crea una sola vez y la configuración no restablece contraseñas de cuentas existentes. Tras inicializar, retirar `Administrador__Clave` del entorno. No hay registro público; un administrador da de alta al personal desde la web.

El catálogo demo es optativo (`Inicializacion__CatalogoDemo=true`), crea tres productos claramente identificados si el catálogo está vacío y **no asigna clases entrenadas**. Los pedidos que contengan productos demo quedan marcados como tales.

Para administrar migraciones con un SDK/runtime actualizado:

```text
dotnet tool restore
dotnet ef database update --project servicios/api
```

En esta máquina se descargó además un runtime local ignorado por Git en `.herramientas/dotnet`. Si el runtime global sigue siendo 10.0.4, después de compilar se puede arrancar desde `servicios/api` con:

```bash
../../.herramientas/dotnet/dotnet bin/Debug/net10.0/CargoProof.Api.dll
```

Ese runtime local no se distribuye con Git; en otro equipo instalar el runtime oficial compatible. No se cambió el runtime global.

Las claves de sesión se conservan en `datos_privados/claves` (ignorado por Git), con acceso solo al propietario en Linux. `Almacenamiento__Ruta` permite usar una carpeta privada persistente fuera del repositorio. En Windows limitar la ACL a la cuenta del servicio. No borrar ni compartir las claves; aún no se configuró cifrado de ese almacenamiento para producción.

## Web con pnpm

En otra terminal (mismos comandos Bash/PowerShell):

```text
cd aplicaciones/web
pnpm install --frozen-lockfile
pnpm dev
```

Abrir `http://localhost:3000`. La web envía `/api/*` al backend `http://127.0.0.1:5050`, usa cookies HttpOnly y solicita un token antiforgery antes de cada escritura. Para cambiar la API, copiar `aplicaciones/web/.env.ejemplo` a `.env.local`, modificar `API_ORIGEN` y reiniciar Next.js. `Web__Origen` de la API debe coincidir exactamente con el origen que abre el usuario, incluido el puerto.

Compilación de producción:

```text
pnpm build
pnpm start
```

Se utiliza Webpack, soportado por Next.js, porque Turbopack no logró abrir su puerto de procesamiento de CSS en este entorno. No se añaden bundlers externos. El código de interfaz utiliza Tailwind, un botón basado en shadcn/ui, Lucide y TanStack Query.

## Uso disponible

1. Iniciar PostgreSQL, API y web e ingresar con la cuenta inicial.
2. Registrar productos en Catálogo. Marcar demostraciones. No asignar clases que un modelo real no soporte.
3. Crear un pedido con referencia, destinatario y cantidades; se pueden editar/eliminar pedidos creados. Desactivar productos conserva el historial.
4. Abrir el detalle y seleccionar al responsable; iniciar preparación. La API valida organización, rol y estado.
5. Administración puede crear cuentas de operario/repartidor/administrador y consultar auditoría. Los otros roles no tienen esas acciones.
6. El responsable del pedido puede abrir Estación, seleccionar su pedido en preparación, ajustar la región de inspección e iniciar/detener la captura. Configurar primero el motor según la sección siguiente. La confirmación guarda la última inspección y su JPEG en PostgreSQL; ver el recorrido actualizado en `documentacion/mvp-local.md`.

La lista limita a 200 pedidos recientes, 500 productos y 200 entradas de auditoría; el resumen declara ese alcance. La web actualiza pedidos por REST cada 20 segundos. El hub SignalR por organización está en la API, pero su consumo en la web se integrará con las observaciones de la estación. No hay aprobación manual genérica: la verificación requiere observación real estable y evidencia.

## Motor de visión local

El motor es el único que abre la cámara. Ejecutar **un solo proceso/worker**, nativo en el host. Utiliza dos hilos: captura del fotograma más reciente e inferencia limitada; no mantiene una cola de video ni guarda todo el stream.

Preparar dependencias (Bash y PowerShell):

```text
cd servicios/vision
uv sync --frozen
```

Generar un secreto local de al menos 32 caracteres con un gestor de secretos o `python -c "import secrets; print(secrets.token_urlsafe(48))"`. Configurar exactamente el mismo valor en `VISION_SECRETO` del proceso Python y `Vision__Secreto` de la API. No ponerlo en Next.js ni subirlo a Git. `.env.ejemplo` documenta las variables, pero no se carga automáticamente.

Bash:

```bash
read -rs -p 'Secreto interno de visión: ' VISION_SECRETO
export VISION_SECRETO
export VISION_FUENTE=0
export VISION_BACKEND=auto
export VISION_FPS=3
export VISION_HILOS=2
uv run --frozen uvicorn main:app --host 127.0.0.1 --port 8001 --workers 1
```

PowerShell:

```powershell
$secreto = Read-Host 'Secreto interno de visión' -AsSecureString
$env:VISION_SECRETO = [System.Net.NetworkCredential]::new('', $secreto).Password
$env:VISION_FUENTE = '0'
$env:VISION_BACKEND = 'auto'
$env:VISION_FPS = '3'
$env:VISION_HILOS = '2'
uv run --frozen uvicorn main:app --host 127.0.0.1 --port 8001 --workers 1
```

En la terminal de la API configurar `Vision__Secreto` con ese mismo secreto y `Vision__Url=http://127.0.0.1:8001/`, y reiniciar la API. La comunicación está limitada al host; fuera del host debe protegerse también con TLS y acceso de red restringido.

Linux: `VISION_BACKEND=auto` o `v4l2`, fuente `0` o `/dev/video0`, con permisos locales de cámara. Windows: índice de cámara con backend `auto`, `msmf` o `dshow`. La captura real solo admite dispositivos locales; un archivo requiere `VISION_DEMO=true`. El modo demo siempre se identifica en estado y observaciones. El navegador recibe JPEG mediante la API y no abre la webcam.

Sin `VISION_MANIFIESTO`, la cámara puede previsualizarse, pero el reconocimiento devuelve pendiente. Para un modelo real, completar [aprendizaje/manifiesto-modelo.ejemplo.json](aprendizaje/manifiesto-modelo.ejemplo.json) con ONNX, hash, resolución, clases ordenadas y procedencia/licencias revisadas; apuntar `VISION_MANIFIESTO` a su ruta. La plantilla intencionalmente no es un modelo válido. Un error de manifiesto/pesos impide iniciar el motor.

Contrato soportado: YOLOX P5, entrada float32 BGR NCHW con letterbox arriba/izquierda y padding 114, salida `[1,N,5+C]` sin NMS, strides 8/16/32. `salida_decodificada` debe coincidir con la exportación oficial. No se intenta adivinar formatos de otros detectores. CPU obligatorio; no se descargaron pesos de productos ni se acreditó rendimiento. Los modelos faciales se preparan con `aprendizaje/descargar_rostro.py`. RT-DETR, ByteTrack y entrenamiento/exportación Colab siguen pendientes.

El conteo de inspección compara cinco observaciones con posiciones compatibles durante al menos 0,8 segundos, sin acumular frames. Objetos ambiguos/en el borde de la región mantienen pendiente. La interfaz compara esperado/observado por clase; la coincidencia requiere confirmar visibilidad y guardar evidencia en la API; no prueba ausencia de objetos desconocidos. Las observaciones atrasadas no se muestran como estables actuales. El preview web se actualiza cada dos segundos; no promete video a 30 FPS.

## Red, hardware y siguientes fases

Los servicios enlazan loopback por defecto. `iniciar_local.py --ip IP_PRIVADA` habilita el acceso LAN para la app. No hay HTTPS ni despliegue público configurados. También se puede usar ADB reverse; `localhost` del teléfono no es la PC. Abrir solo los puertos necesarios a la subred de demostración y configurar certificados confiables antes de compartirlo. Producción requerirá HTTPS, cookies Secure y autenticación interna del motor de visión. Nunca desactivar validación TLS; HTTP Android solo podrá habilitarse en debug.

Faltan cámara USB, teléfono ARCore/Depth, datos autorizados y modelos con clases verificadas; no se ha acreditado detección, rostro, VIO, GPS ni entrega. La app Android y su integración Kotlin/ARCore ya tienen código; el entrenamiento de productos y la validación física siguen pendientes.

Diagnóstico, comprobaciones y pendientes: [documentacion/diagnostico.md](documentacion/diagnostico.md). Arquitectura inicial y límites: [documentacion/arquitectura.md](documentacion/arquitectura.md).
