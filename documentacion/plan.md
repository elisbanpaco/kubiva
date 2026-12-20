# Plan de implementación

El objetivo completo incluye autenticación del personal, pedidos, inspección y evidencia, medición ARCore, planificación de carga, conteo visual, GPS y entrega. No se considera terminado por compilar ni por disponer de pantallas.

| Fase | Incremento y dependencia | Evidencia requerida |
| --- | --- | --- |
| 1 | Diagnóstico y arranque portable | Versiones, dispositivos, recursos y comandos reales |
| 2 | PostgreSQL/PostGIS → API .NET/Identity → catálogo/pedidos → Next.js | Migración, compilación e interacción manual autenticada |
| 3 | Captura única USB → detector ONNX → inspección/evidencia privada | Cámara real, clases soportadas, foto y discrepancias persistidas |
| 4 | Flutter/Identity → rostro 1:1 y Kotlin/Pigeon/ARCore Depth | Consentimiento, captura real, tracking/profundidad y comparación con cinta |
| 5 | Paquetes medidos → heurística determinista → visor 3D | Colocaciones dentro de límites sin superposición y no colocados |
| 6 | Cámara compartida → ByteTrack → cruces → conciliación | Cruces reales, rebotes y reintentos sin duplicados |
| 7 | Despacho → GPS/offline → SignalR/mapa → entrega/portal privado | Recorrido real, sincronización, recepción e incidencia diferenciadas |
| 8 | Arranque integral, errores y documentación Linux/Windows | Compilaciones y comprobaciones manuales; pendientes explícitos |

## Decisiones y riesgos

- Cada aplicación mantiene su manifiesto y entorno propios; se retiró de la raíz la inicialización Python duplicada, conservando el proyecto de visión.
- No crear ni ejecutar tests automatizados, por instrucción expresa del plan maestro. Usar compilación y comprobaciones manuales acotadas.
- La API es autoridad de estados y organización; visión solamente aporta observaciones.
- Cuenta inicial por entorno, sin contraseña incorporada ni registro público. Datos demo identificados y sin aprobar operaciones reales.
- YOLOX-Nano es el candidato CPU inicial. No activar inferencia sin pesos/clases y procedencia verificadas.
- Sin cámara/teléfono/datos autorizados no se puede acreditar biometría, medición, reconocimiento o GPS. Mantenerlos pendientes, sin resultados sintéticos.
- No instalar servicios adicionales ni publicar puertos a internet. Compose enlaza PostgreSQL a loopback.

## Estado

Inicio: repositorio sin implementación; README vacío, manifiesto Python y lockfile existentes. Diagnóstico documentado. Fase 2: API/web compilan y arrancan; migración generada, CRUD autenticado pendiente de servidor PostgreSQL. Fase 3 en curso: motor de captura/ONNX, proxy autenticado y estación web compilados; servicio Python arranca y comunica bloqueo sin cámara/pesos. Faltan persistencia/confirmación de inspección y foto, captura/dataset/entrenamiento Colab y verificación física. Fases 4–8 pendientes.
