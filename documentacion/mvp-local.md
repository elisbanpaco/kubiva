# MVP local: operación y límites

El código conecta pedidos, inspección con fotografía, medición, planificación provisional, cruce visual, despacho, GPS y cierre de envío. Una caja equivale a un pedido. La validación física requiere cámara USB, teléfono Android con ARCore Depth y productos reconocibles por un modelo configurado. Compilar no acredita precisión ni funcionamiento integral.

## Arranque

Requisitos: .NET 10 con runtime ASP.NET Core 10.0.16 o posterior, Node 24/pnpm, Python 3.13/uv, Docker con Compose operativo y Flutter con SDK Android. La primera preparación genera credenciales aleatorias en `.env`, ignorado por Git; el correo inicial es `admin@cargoproof.local`.

```bash
python3 iniciar_local.py --preparar
python3 aprendizaje/descargar_rostro.py
# Configurar ROSTRO_YUNET y ROSTRO_SFACE en .env con rutas absolutas.
# Configurar VISION_MANIFIESTO con un detector YOLOX ONNX y clases reales.
python3 iniciar_local.py --ip 192.168.1.10
```

Sustituir la IP por la dirección privada de la PC. En Windows usar `python` si no existe `python3`. El arranque aplica migraciones, inicia PostgreSQL, compila la web para producción y ejecuta API, visión y web; Ctrl+C detiene las aplicaciones y conserva la base. Usa explícitamente `docker --context default`; no utiliza Docker Desktop ni depende del contexto global seleccionado. No cambia configuraciones de firewall ni publica el sistema en internet. Si Docker devuelve error 500, hay que reparar/iniciar el motor antes de arrancar.

La web se abre en `http://IP_PC:3000`; Flutter usa `http://IP_PC:5050`. El secreto de Python permanece en la PC y Python solo escucha en loopback. Abrir únicamente 3000/5050 a la subred de demostración. HTTP solo está habilitado en la compilación debug de Android: emplearlo en una red de confianza; los tokens y las fotos viajan sin cifrado de transporte. Para distribución se requiere HTTPS con certificado confiable, sin desactivar validación TLS.

## Flutter Android

```bash
cd aplicaciones/movil
flutter pub get
flutter build apk --debug
flutter install --debug
# O ejecutar directamente en un teléfono conectado:
flutter run
```

APK: `aplicaciones/movil/build/app/outputs/flutter-apk/app-debug.apk`. En el emulador, `10.0.2.2` representa la PC; no acredita profundidad o GPS físico. En un teléfono usar IP privada o `adb reverse tcp:5050 tcp:5050` y origen `http://127.0.0.1:5050`. La versión actual es Android; no incluye plataforma iOS.

## Recorrido de operación

1. Entrar por la web con las credenciales de `.env`. Crear personal y productos, asociando una clase distinta del modelo a cada SKU visualmente distinguible. Crear pedido y asignar responsable.
2. Administración enrola presencialmente a cada trabajador en Personal con consentimiento y una foto actual. Los administradores también pueden enrolarse desde Flutter. La referencia facial se protege con ASP.NET Data Protection y expira a los 90 días y una limpieza horaria elimina referencias vencidas cuando la API está operativa; su revocación invalida pruebas móviles. No se guarda la foto facial en la base. Los archivos temporales capturados por la app se eliminan tras procesarlos.
3. El trabajador inicia sesión en Flutter y compara su rostro. El servidor exige prueba facial vinculada al token móvil para pedidos, visión y logística. Dura una hora y se puede renovar; al expirar el token hay que iniciar sesión nuevamente. La sesión web conserva credenciales y roles para la estación supervisada.
4. En la web, el responsable abre Estación en modo Inspección, selecciona el pedido y la región. Coloca todos los productos separados, sin contenido oculto. Tras estabilizar el conteo, confirma visibilidad y guarda la inspección. La API obtiene evidencia directamente de Python; no acepta cantidades declaradas por el navegador. Una discrepancia guarda la última foto y mantiene preparación; una coincidencia permite `Verificado`. Las fuentes y pedidos demo no aprueban operaciones reales.
5. Desde Flutter, el responsable mide la caja. Mueve el teléfono para obtener tracking/profundidad y marca cuatro vértices: origen O y los tres vecinos a lo largo de las aristas desde O. Los puntos usan anclas ARCore; la medición se bloquea si se pierde tracking, falta profundidad o las aristas no son aproximadamente perpendiculares. Guarda tras contrastar con cinta. La web permite registrar una medición manual, identificada como `cinta_manual`.
6. En Logística, seleccionar pedidos medidos e introducir largo/ancho/alto interiores del vehículo en metros. El algoritmo devuelve colocaciones orientadas en filas, una vista isométrica y los pedidos no colocados. Es un cálculo provisional sin apilamiento, peso, fragilidad ni restricciones de eje. No se presenta como una solución óptima ni como autorización de transporte.
7. Detener la cámara y moverla a la entrada simulada. Iniciar otra sesión en modo Carga, seleccionando el pedido medido y una clase de caja soportada por el modelo. Presentar una única caja a la izquierda y cruzarla lentamente hacia la derecha por la línea vertical central. Confirmar mientras sigue visible. Los retrocesos descuentan; varias cajas o detecciones ambiguas bloquean la sesión. La confirmación guarda el identificador del cruce y permite `PreparadoParaDespacho`.
8. En Logística, asignar repartidor y despachar. En Flutter, el repartidor activa GPS con la app abierta. Cada posición tiene UUID, fecha y precisión; se guarda en almacenamiento privado antes de enviarse. La cola persiste entre reinicios y queda separada por servidor/cuenta. El servidor acepta lotes de hasta 100 y rechaza reintentos que cambien datos. La web muestra las últimas 2.000 posiciones en un mapa local de coordenadas sin mapas de calles externos.
9. Sincronizar pendientes y registrar Entregado o Incidencia con motivo. El seguimiento requiere red con la PC para actualización en vivo; fuera de cobertura se acumula localmente. No se promete captura en segundo plano ni con la app cerrada. El cierre registrado por el repartidor no constituye firma del destinatario.

## Modelos y evidencias

- Productos/cajas: completar `aprendizaje/manifiesto-modelo.ejemplo.json`. No se incluyen pesos entrenados para un catálogo desconocido. El adaptador existente acepta YOLOX P5 ONNX con el contrato del README. Para la carga, el mismo modelo debe reconocer la clase de caja seleccionada. Un modelo genérico no prueba distinción entre SKUs similares.
- Rostro: descargador desde [OpenCV Zoo YuNet](https://github.com/opencv/opencv_zoo/tree/main/models/face_detection_yunet) y [SFace](https://github.com/opencv/opencv_zoo/tree/main/models/face_recognition_sface), con licencia local y hashes en `aprendizaje/modelos/rostro/procedencia.json`. YuNet usa MIT y SFace Apache 2.0. Umbral inicial de coseno 0,363 según el [ejemplo oficial de SFace](https://github.com/opencv/opencv_zoo/blob/main/models/face_recognition_sface/sface.py); requiere calibración con personas autorizadas. No hay prueba de vida y una fotografía podría engañarlo: uso supervisado.
- Medición: [Depth hit-tests de ARCore](https://developers.google.com/ar/develop/java/depth/developer-guide), comprobación de compatibilidad en ejecución y ARCore 1.56.0. No se ha fijado una precisión garantizada; registrar error absoluto/relativo contra cinta en varias cajas y ángulos antes de aceptar su uso.
- La última inspección y su JPEG se guardan juntos en PostgreSQL, disponibles únicamente mediante endpoint autenticado y filtro de organización. Las claves de Data Protection quedan en `datos_privados/claves`. Copiar base y claves juntas en backups privados; perder las claves impide leer referencias faciales.
- El conteo actual es un protocolo supervisado de una caja por sesión, con histéresis temporal; no es ByteTrack ni seguimiento multiobjeto. La identidad del paquete la selecciona el operario; la cámara acredita el cruce, no reconoce por sí sola qué pedido contiene. Ampliar a identificación etiquetada y tracking multiobjeto si se requiere carga simultánea.

## Comprobaciones acotadas

Compilar API y web, ejecutar `flutter analyze`, compilar APK y verificar manualmente el recorrido con dispositivos. `python3 servicios/vision/verificar_logica.py` comprueba cruces y retrocesos sin cámara. No confundir estos casos de lógica con evidencia de detección real. El diagnóstico registra qué comandos llegaron a completarse en esta máquina.
