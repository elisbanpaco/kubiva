<div align="center">
  <img src="aplicaciones/web/public/marca/logo.webp" alt="Kubiva Logo" width="84" height="84" />
  <h1>Kubiva</h1>
  <p>
    <strong>Control de pedidos, verificación visual con IA, medición de cajas y mapa de calor de actividad en tiempo real.</strong>
    <br />
    100% local en tu propia red — sin enviar fotos ni datos biométricos a la nube.
  </p>

  <p>
    <img src="https://img.shields.io/badge/.NET_10-ASP.NET_Core-0F3329?style=flat-square&logo=dotnet&logoColor=white" alt=".NET 10" />
    <img src="https://img.shields.io/badge/Next.js_16-Web_Admin-14644E?style=flat-square&logo=nextdotjs&logoColor=white" alt="Next.js" />
    <img src="https://img.shields.io/badge/Flutter-Android_+_ARCore-0F3329?style=flat-square&logo=flutter&logoColor=white" alt="Flutter" />
    <img src="https://img.shields.io/badge/Python_3.13-YOLOX_%C2%B7_YuNet_%C2%B7_SFace-14644E?style=flat-square&logo=python&logoColor=white" alt="Python Vision" />
    <img src="https://img.shields.io/badge/PostgreSQL_17-PostGIS-0F3329?style=flat-square&logo=postgresql&logoColor=white" alt="PostgreSQL" />
  </p>

  <p>
    <a href="#-por-qué-kubiva">Por qué existe</a> ·
    <a href="#-flujo-en-4-pasos">Flujo en 4 pasos</a> ·
    <a href="#-arquitectura">Arquitectura</a> ·
    <a href="#-arranque-rápido-en-3-minutos">Arranque rápido</a> ·
    <a href="#-primera-prueba-en-vivo">Prueba en vivo</a>
  </p>

  <br />
  <img src="aplicaciones/web/public/marca/hero.webp" alt="Estación de inspección visual cenital Kubiva" width="680" />
</div>

---

## 🎯 Por qué Kubiva

En almacenes pequeños y medianos, los errores al armar pedidos, la falta de evidencia fotográfica y la poca visibilidad del trabajo en piso generan reclamos y pérdidas diarias. **Kubiva** resuelve todo el ciclo operativo desde la computadora de despacho y el celular del trabajador:

| Sin Kubiva | Con Kubiva |
|---|---|
| Conteo manual propenso a olvidos o productos cambiados | **Conteo automático en video MJPEG en vivo (YOLOX-s + tracker híbrido)** que bloquea cajas incompletas |
| Sin prueba real de qué salió en cada caja | **Foto JPEG + registro de inspección** guardados por cada pedido |
| Acceso lento o compartido entre trabajadores | **Identificación facial 1:N con detección en vivo** (YuNet + SFace, sin guardar fotos) |
| Medidas estimadas a ojo o sin registrar volumen | **Medición universal desde el celular:** ARCore Depth 3D, 2 fotos con ArUco o cinta en cm |
| Cero visibilidad de tiempos activos o cuellos de botella | **Mapa de calor térmico 2D por cámara fija** (trayectorias y zonas) + **tracking GPS móvil** en vivo |

---

## ⚡ Flujo en 4 pasos

| Paso | Dónde ocurre | Qué hace el usuario |
|---|---|---|
| **1. Acceso biométrico y turno en vivo** | **App Android** | Flujos separados de **registro facial** e **ingreso 1:N en 2 segundos** (sin escribir correo) con detección facial local en vivo que valida iluminación, encuadre y nitidez. Al iniciar sesión activa el tracking de turno con opción de pausa. |
| **2. Catálogo IA y pedidos** | **Panel Web** | Incluye **23 productos pre-cargados** mapeados 1:1 a clases reales de COCO (celular, mouse, teclado, tijera, libro, botella, taza, manzana, etc.). El administrador asigna cada pedido (`1 pedido = 1 caja`). |
| **3. Estación de inspección IA** | **Web + Cámara USB** | Video **MJPEG en vivo** con **tracker híbrido de objetos** (reconocimiento directo en ROI o *mostrar y soltar* con bloqueo de clase) y selector multicámara. Tras lecturas estables, guarda la evidencia JPEG y envía un **aviso en tiempo real al celular**. |
| **4. Medición universal y Mapas de Calor** | **Android + Web Admin** | El operario mide la caja con **ARCore Depth**, **2 fotos + marcador ArUco (`10×10 cm`)** o **cajas estándar**. El administrador monitorea en vivo el **mapa de calor térmico 2D, trayectorias y permanencia por zonas** (cámara fija independiente) junto al **tracking GPS móvil**. |

---

## 🧩 Arquitectura

```mermaid
flowchart LR
  Web["Panel Web\nNext.js 16 · :3000"] -->|/api/* cookies + CSRF + MJPEG| Api["API Central\nASP.NET Core .NET 10 · :5050"]
  Movil["App Android\nFlutter + ARCore / ArUco"] -->|REST Bearer + SSE| Api
  Api -->|EF Core| Db[("PostgreSQL 17\n+ PostGIS · :5434")]
  Api -->|HTTP + Secreto interno| Vision["Motor de Visión\nPython · FastAPI · :8001"]
  Vision --> Cam["Estación · Cámara USB\nYOLOX-s + Tracker objetos"]
  Vision --> Pers["Personal · Cámara fija\nMapa de calor 2D + Zonas"]
  Vision --> Face["Biometría 1:N\nYuNet + SFace"]
  Vision --> Aruco["Medición Foto\nOpenCV ArUco"]
```

<details>
<summary><strong>Ver estructura completa del repositorio</strong></summary>

```text
app-vision-artificial/
├── aplicaciones/
│   ├── web/              # Panel administrativo Next.js + React + TanStack Query
│   └── movil/            # App Flutter Android + actividad nativa Kotlin/ARCore
├── servicios/
│   ├── api/              # API .NET 10, Identity, Data Protection, EF Core y auditoría
│   └── vision/           # FastAPI + OpenCV + ONNX Runtime (MJPEG, YOLOX, trackers, YuNet/SFace, ArUco)
├── aprendizaje/          # Descargadores oficiales de modelos ONNX open-source
├── documentacion/        # Arquitectura detallada y notas del MVP local
├── compose.yaml          # PostgreSQL 17 + PostGIS en Docker
└── iniciar_local.py      # Orquestador inteligente que levanta todo en un comando
```

</details>

---

## 🚀 Arranque rápido en 3 minutos

### Requisitos
- **Docker Engine** (`docker --context default`) · **.NET 10 SDK** (runtime `10.0.16+`) · **Node.js 24** + **pnpm 12** · **Python 3.13** + **uv**
- *(Opcional para app móvil)* **Flutter SDK** + **Android SDK** + teléfono Android *(ARCore no es obligatorio)*
- *(Opcional para inspección IA y mapa de calor por cámara)* **1 o 2 cámaras USB / webcam** conectadas a la PC *(permite operar la estación de inspección y el monitor de personal en simultáneo)*

### 1. Generar configuración local (`.env`)
Crea credenciales locales aleatorias y la cuenta administradora inicial (`admin@cargoproof.local`):

```bash
python3 iniciar_local.py --preparar
```

### 2. Descargar los modelos open-source (YOLOX-s + YuNet/SFace)
Los pesos ONNX no se suben a Git; se descargan directo de sus repositorios oficiales:

```bash
python3 aprendizaje/descargar_yolox.py
python3 aprendizaje/descargar_rostro.py
```

Abre `.env` y asigna las **rutas absolutas** de los archivos descargados:

```env
VISION_MANIFIESTO=/ruta/absoluta/aprendizaje/modelos/yolox/manifiesto.json
ROSTRO_YUNET=/ruta/absoluta/aprendizaje/modelos/rostro/face_detection_yunet_2023mar.onnx
ROSTRO_SFACE=/ruta/absoluta/aprendizaje/modelos/rostro/face_recognition_sface_2021dec.onnx
```

### 3. Levantar PostgreSQL, Visión, API y Web
Usa la **IP privada de tu PC** si vas a conectar tu celular por Wi-Fi (o omite `--ip` para probar solo en la PC):

```bash
python3 iniciar_local.py --ip 192.168.1.10
```

> El orquestador detecta automáticamente tu cámara USB, aplica migraciones, levanta **Visión (`:8001`) → API (`:5050`) → Web (`:3000`)** y al pulsar `Ctrl+C` detiene las apps conservando la base de datos.

Abre **`http://192.168.1.10:3000`** e inicia sesión con `Administrador__Correo` y `Administrador__Clave` de tu `.env`.

### 4. Instalar la App Android en tu teléfono
Con el celular conectado por cable USB (depuración USB activada):

```bash
cd aplicaciones/movil
flutter pub get
flutter build apk --debug
flutter install --debug
```

- Toca el ícono de **configuración** (esquina superior derecha del login) y coloca `http://192.168.1.10:5050`.
- *¿Sin Wi-Fi compartido?* Ejecuta `adb reverse tcp:5050 tcp:5050` y usa `http://127.0.0.1:5050`.

---

## 🧪 Primera prueba en vivo

No necesitas productos especiales: el sistema ya siembra pedidos listos en **Estación** con objetos comunes de escritorio que YOLOX-s detecta con alta precisión:

| Pedido listo | Objetos que puedes poner frente a la cámara | Clases COCO |
|---|---|---|
| `PED-OFIC-001` | 1 tijera + 1 libro/cuaderno + 1 botella | `scissors`, `book`, `bottle` |
| `PED-HOG-001` | 1 botella + 1 taza o vaso | `bottle`, `cup` |
| `PED-ELEC-001` | 1 celular + 1 mouse | `cell phone`, `mouse` |
| `PED-FRUT-001` | 1 manzana + 1 plátano + 1 botella | `apple`, `banana`, `bottle` |

> **Tip para teléfonos sin ARCore:** entra en **Actividad y Medidas** en la web y descarga el **Marcador ArUco (`10×10 cm`)**. Imprímelo al 100%, colócalo junto a la caja y usa la opción **«Medir con 2 fotos + marcador ArUco»** desde cualquier celular Android.

---

<details>
<summary><strong>🔒 Seguridad, privacidad y límites de este MVP</strong></summary>

- **Uso en red local:** el entorno actual funciona sobre HTTP en red privada (`--ip`). Para exposición pública o producción se requiere HTTPS/TLS con certificados confiables.
- **Privacidad biométrica:** las fotografías faciales se analizan en memoria y se eliminan inmediatamente; solo se almacena el descriptor SFace cifrado con ASP.NET Data Protection (`datos_privados/claves/`), con vencimiento automático a los **90 días** o revocación manual. No incluye prueba de vida anti-spoofing avanzada: úsese en operación supervisada.
- **Respaldos locales:** las claves de cifrado (`datos_privados/claves/`) y el historial de tracking (`datos_privados/tracking/`) quedan fuera de Git.
- **Documentación extendida:** revisa [documentacion/arquitectura.md](documentacion/arquitectura.md) y [documentacion/mvp-local.md](documentacion/mvp-local.md).

</details>

<details>
<summary><strong>🛠️ Solución de problemas frecuentes</strong></summary>

- **Docker devuelve error al iniciar:** asegúrate de tener corriendo Docker Engine en el contexto `default` (`docker --context default ps`).
- **El celular no conecta con la PC:** verifica que ambos estén en la misma red Wi-Fi y que el firewall permita los puertos `3000` y `5050`, o usa `adb reverse tcp:5050 tcp:5050`.
- **La cámara USB no aparece en Linux:** comprueba permisos de `/dev/video0` (pertenecer al grupo `video`) o fija `VISION_FUENTE=/dev/video0` en `.env`.

</details>
