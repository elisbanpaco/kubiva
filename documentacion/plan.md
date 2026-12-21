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
- Priorizar compilación y comprobaciones manuales acotadas; la instrucción actual permite comprobaciones pequeñas de lógica y acceso, sin una suite extensa.
- La API es autoridad de estados y organización; visión solamente aporta observaciones.
- Cuenta inicial por entorno, sin contraseña incorporada ni registro público. Datos demo identificados y sin aprobar operaciones reales.
- YOLOX-Nano es el candidato CPU inicial. No activar inferencia sin pesos/clases y procedencia verificadas.
- Sin cámara/teléfono/datos autorizados no se puede acreditar biometría, medición, reconocimiento o GPS. Mantenerlos pendientes, sin resultados sintéticos.
- No instalar servicios adicionales ni publicar puertos a internet. Compose enlaza PostgreSQL a loopback.

## Estado

Base PostgreSQL/PostGIS operativa en Docker `default`, migraciones aplicadas, administrador inicializado y comprobaciones HTTP autenticadas correctas. API y web de producción compilan. Flutter/Android y Kotlin/ARCore compilan y generan APK debug; análisis Dart y comprobación mínima de acceso correctos.

La inspección tiene confirmación y última evidencia persistida, pero requiere cámara y modelo de productos/cajas para acreditarse físicamente. Rostro usa YuNet/SFace con enrolamiento administrativo y sin prueba de vida; medición usa ARCore Depth con cuatro vértices y requiere contraste con cinta. El planificador provisional sin apilamiento pasó comprobaciones geométricas. La carga actual es supervisada y de una caja por sesión, sin ByteTrack multiobjeto. GPS/offline, mapa de coordenadas y cierre están implementados; falta recorrido real. No se acredita el flujo físico integral hasta disponer de hardware y datos autorizados.

## Incremento local del 20/12/2026

Se añade código para evidencia y confirmación, enrolamiento y comparación facial supervisada, Flutter/Android y medición Kotlin/ARCore, planificación sin apilamiento, cruce de una caja por sesión y despacho/GPS/cierre. Ver [MVP local](mvp-local.md) para los límites y la operación. El estado de una fase depende de las verificaciones reales del diagnóstico; no se marca completada por tener código. La instrucción actual permite comprobaciones pequeñas sin una suite extensa.
