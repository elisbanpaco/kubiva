# Diagnóstico y comprobaciones

Fecha local: 19/12/2026 (America/Lima). Migraciones y fechas de operaciones usan UTC.

## Equipo

- Fedora 43, kernel 6.17.1; AMD Ryzen 7 5700U, 16 CPU lógicas.
- RAM total informada: 13 GiB; aproximadamente 7,3 GiB disponibles durante la inspección. Disco disponible: 152 GiB.
- No se encontró `nvidia-smi`; no se asume CUDA. Perfil de inferencia previsto: CPU, YOLOX-Nano sujeto a datos/modelo verificados.
- No aparecen dispositivos `/dev/video*`. ADB 37.0.0 arranca fuera del aislamiento y devuelve una lista vacía. ARCore/Depth, cámara y GPS sin verificar.
- Flutter 3.47.6 estable, Dart 3.13.5. Su consulta necesitó acceso a la caché del SDK fuera del repositorio; no se actualizó Flutter.
- SDK .NET 10.0.104; runtime global 10.0.4. Se descargó ASP.NET Core/.NET 10.0.16 a `.herramientas/dotnet` para ejecutar con el parche requerido, sin modificar el global.
- Node 24.14.1, pnpm 12.18.0; Python de sistema 3.14.3, uv 0.11.3. El proyecto de visión utiliza Python 3.13 y su entorno propio; la inicialización Python duplicada de la raíz se retiró durante la limpieza del monorepo.
- Cliente Docker 29.3.0, PostgreSQL cliente 18.6. Los sockets de los contextos `default` y `desktop-linux` no existen; no hay daemon Docker accesible ni servidor PostgreSQL detectado por comando.
- Colab CLI 0.8.1: ayuda y consulta de sesiones operativas; `colab sessions` devuelve que no hay sesiones activas. No se lanzó GPU ni se transmitieron datos.

## Evidencia obtenida

- `dotnet build servicios/api/CargoProof.Api.csproj --nologo --no-restore`: compilación correcta, cero advertencias y errores tras actualizar Identity/EF a 10.0.16 y Npgsql a 10.0.4.
- Migración `Inicial` generada con EF, snapshot incluido. Se revisaron la extensión PostGIS, índices únicos por organización, FK compuestas y restricción de cantidad positiva. **Aún no aplicada a una base**.
- `pnpm install`: instalación correcta con pnpm 12.18.0 y lockfile generado. Dependencias directas fijadas.
- `pnpm build` (Webpack): compilación y comprobación TypeScript correctas; ruta `/` prerenderizada. Turbopack no pudo abrir su puerto auxiliar incluso al reintentar con permisos; se eligió Webpack soportado por Next.js.
- API arrancada con runtime local 10.0.16 en `127.0.0.1:5050`; web de producción arrancada en `127.0.0.1:3000`.
- Solicitudes HTTP manuales: `/salud` → 200; `/api/productos` sin sesión → 401; POST `/api/autenticacion/register` → 404; `/api/autenticacion/csrf` a través de Next.js → 200; inicio web → 200.
- `/salud/listo` devuelve 503 con PostgreSQL ausente, diferenciando proceso vivo de servicio preparado.
- Motor Python: dependencias instaladas con `uv` y lock propio; compilación de los módulos con Python 3.13 correcta. Uvicorn arrancó en `127.0.0.1:8001` sin pesos ni cámara. Consulta manual `/salud` → 200; `/estado` sin credencial → 401; `/estado` autenticado informa cámara inactiva y modelo no configurado; `/observacion` → 409. No se inició una captura ni se generaron detecciones falsas.
- La compilación Next.js se repitió tras incorporar Estación; TypeScript y build siguen correctos.
- No se crearon ni ejecutaron tests automatizados.

## Pendiente de comprobar

- Aplicación de la migración, creación del administrador y CRUD/roles con PostgreSQL real. Para ello debe arrancarse un daemon Docker o proporcionarse una base dedicada con PostGIS.
- Inspección visual de la interfaz: no hay navegador disponible mediante el conector de uso del ordenador. La compilación y las respuestas HTTP no acreditan su aspecto visual ni la interacción completa.
- Windows/PowerShell: instrucciones preparadas, sin máquina Windows disponible para ejecución.
- Cámara USB, dataset, detector y pesos con licencia/procedencia, rostro consentido, teléfono físico ARCore Depth, GPS y recorrido real.
- Integración autenticada pedido → estación → cámara/ONNX con datos reales; confirmación de inspección y persistencia de foto aún no implementadas.
- Compilación Android, medición/carga/conteo/envíos/entrega y demostración integral.

La carpeta de claves de sesión es privada en Linux, pero el almacén no tiene aún cifrado configurado para producción. El sistema sigue siendo un entorno local en construcción.
