package pe.cargoproof.cargoproof

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.*
import android.hardware.camera2.*
import android.hardware.camera2.params.Face
import android.media.FaceDetector
import android.os.*
import android.util.Size
import android.view.*
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import java.io.File
import java.io.FileOutputStream
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/**
 * Captura facial en tiempo real 100% local (on-device) usando Camera2 + detector facial nativo.
 * Solo devuelve la fotografía a Flutter cuando el rostro pasa los controles de encuadre,
 * iluminación, contraste y nitidez de forma estable, eliminando viajes inútiles a la API.
 */
class CapturaRostroActivity : Activity() {
    private lateinit var textura: TextureView
    private lateinit var guia: GuiaRostroView
    private lateinit var tituloVista: TextView
    private lateinit var estadoVista: TextView

    private var hiloCamara: HandlerThread? = null
    private var handlerCamara: Handler? = null
    private val handlerUi = Handler(Looper.getMainLooper())

    private var camara: CameraDevice? = null
    private var sesion: CameraCaptureSession? = null
    private var tamanoPreview: Size = Size(720, 1280)
    private var sensorRect: Rect = Rect(0, 0, 1, 1)
    private var orientacionSensor: Int = 270
    private var esFrontal: Boolean = true
    private var modoDeteccionHw: Int = CaptureRequest.STATISTICS_FACE_DETECT_MODE_OFF

    @Volatile private var ultimasCarasHw: Array<Face> = emptyArray()
    @Volatile private var ultimoAnalisisMs: Long = 0L
    @Volatile private var analizando: Boolean = false
    @Volatile private var terminado: Boolean = false
    private var framesValidos: Int = 0
    private val requeridosEstables = 4

    private fun dp(valor: Int): Int = (valor * resources.displayMetrics.density).toInt()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        val titulo = intent.getStringExtra("titulo") ?: "Verificación facial"
        val subtitulo = intent.getStringExtra("subtitulo") ?: "Centra tu rostro dentro del óvalo"

        textura = TextureView(this)
        guia = GuiaRostroView(this)

        tituloVista = TextView(this).apply {
            text = titulo
            setTextColor(Color.WHITE)
            textSize = 18f
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
        }

        estadoVista = TextView(this).apply {
            text = subtitulo
            setTextColor(Color.WHITE)
            textSize = 14f
            gravity = Gravity.CENTER
            setPadding(dp(16), dp(10), dp(16), dp(10))
            background = android.graphics.drawable.GradientDrawable().apply {
                setColor(Color.parseColor("#CC0F3329"))
                cornerRadius = dp(20).toFloat()
            }
        }

        val cancelar = TextView(this).apply {
            text = "Cancelar"
            setTextColor(Color.WHITE)
            textSize = 14f
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            setPadding(dp(22), dp(12), dp(22), dp(12))
            background = android.graphics.drawable.GradientDrawable().apply {
                setColor(Color.parseColor("#88000000"))
                cornerRadius = dp(24).toFloat()
                setStroke(dp(1), Color.parseColor("#66FFFFFF"))
            }
            setOnClickListener {
                setResult(RESULT_CANCELED)
                finish()
            }
        }

        val cabecera = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(20), dp(42), dp(20), dp(12))
            addView(tituloVista)
            addView(estadoVista, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply { topMargin = dp(10) })
        }

        val raiz = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            addView(textura, FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            ))
            addView(guia, FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            ))
            addView(cabecera, FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.TOP,
            ))
            addView(cancelar, FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL,
            ).apply { bottomMargin = dp(36) })
        }
        setContentView(raiz)

        textura.surfaceTextureListener = object : TextureView.SurfaceTextureListener {
            override fun onSurfaceTextureAvailable(surface: SurfaceTexture, width: Int, height: Int) {
                abrirCamara(width, height)
            }

            override fun onSurfaceTextureSizeChanged(surface: SurfaceTexture, width: Int, height: Int) {
                configurarTransformacion(width, height)
            }

            override fun onSurfaceTextureDestroyed(surface: SurfaceTexture): Boolean = true

            override fun onSurfaceTextureUpdated(surface: SurfaceTexture) {
                programarAnalisis()
            }
        }
    }

    override fun onResume() {
        super.onResume()
        iniciarHilo()
        if (textura.isAvailable) {
            abrirCamara(textura.width, textura.height)
        }
    }

    override fun onPause() {
        cerrarCamara()
        detenerHilo()
        super.onPause()
    }

    private fun iniciarHilo() {
        hiloCamara = HandlerThread("KubivaCamaraRostro").apply { start() }
        handlerCamara = Handler(hiloCamara!!.looper)
    }

    private fun detenerHilo() {
        hiloCamara?.quitSafely()
        try {
            hiloCamara?.join(400)
        } catch (_: InterruptedException) {
        }
        hiloCamara = null
        handlerCamara = null
    }

    @SuppressLint("MissingPermission")
    private fun abrirCamara(anchoVista: Int, altoVista: Int) {
        if (camara != null || terminado) return
        val gestor = getSystemService(Context.CAMERA_SERVICE) as CameraManager
        try {
            val idCamara = elegirCamaraFrontal(gestor)
            if (idCamara == null) {
                devolverError("No se encontró una cámara disponible.")
                return
            }
            val car = gestor.getCameraCharacteristics(idCamara)
            esFrontal = car.get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_FRONT
            orientacionSensor = car.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 270
            sensorRect = car.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE) ?: Rect(0, 0, 1, 1)

            val modos = car.get(CameraCharacteristics.STATISTICS_INFO_AVAILABLE_FACE_DETECT_MODES) ?: intArrayOf()
            modoDeteccionHw = when {
                modos.contains(CaptureRequest.STATISTICS_FACE_DETECT_MODE_FULL) -> CaptureRequest.STATISTICS_FACE_DETECT_MODE_FULL
                modos.contains(CaptureRequest.STATISTICS_FACE_DETECT_MODE_SIMPLE) -> CaptureRequest.STATISTICS_FACE_DETECT_MODE_SIMPLE
                else -> CaptureRequest.STATISTICS_FACE_DETECT_MODE_OFF
            }

            val mapa = car.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
            val tamanos = mapa?.getOutputSizes(SurfaceTexture::class.java) ?: arrayOf(Size(1280, 720))
            tamanoPreview = elegirTamanoPreview(tamanos)
            configurarTransformacion(anchoVista, altoVista)

            gestor.openCamera(idCamara, object : CameraDevice.StateCallback() {
                override fun onOpened(device: CameraDevice) {
                    camara = device
                    iniciarPreview()
                }

                override fun onDisconnected(device: CameraDevice) {
                    device.close()
                    camara = null
                }

                override fun onError(device: CameraDevice, error: Int) {
                    device.close()
                    camara = null
                    devolverError("No se pudo iniciar la cámara frontal (código $error).")
                }
            }, handlerCamara)
        } catch (e: Exception) {
            devolverError("Error al abrir la cámara: ${e.message ?: "desconocido"}")
        }
    }

    private fun elegirCamaraFrontal(gestor: CameraManager): String? {
        var respaldo: String? = null
        for (id in gestor.cameraIdList) {
            val car = gestor.getCameraCharacteristics(id)
            val orient = car.get(CameraCharacteristics.LENS_FACING)
            if (orient == CameraCharacteristics.LENS_FACING_FRONT) return id
            if (respaldo == null) respaldo = id
        }
        return respaldo
    }

    private fun elegirTamanoPreview(disponibles: Array<Size>): Size {
        // Priorizar resolución equilibrada (~720p–1080p) para preview fluido y nitidez suficiente.
        val candidatos = disponibles.filter { max(it.width, it.height) in 640..1440 }
        val base = if (candidatos.isNotEmpty()) candidatos else disponibles.toList()
        return base.minByOrNull { abs(max(it.width, it.height) - 960) } ?: disponibles.first()
    }

    private fun configurarTransformacion(anchoVista: Int, altoVista: Int) {
        if (anchoVista <= 0 || altoVista <= 0) return
        val matriz = Matrix()
        val centroX = anchoVista / 2f
        val centroY = altoVista / 2f

        // En portrait el preview viene rotado respecto al sensor landscape.
        val previewW = tamanoPreview.height.toFloat()
        val previewH = tamanoPreview.width.toFloat()
        val escala = max(anchoVista / previewW, altoVista / previewH)
        val sx = (previewW * escala) / anchoVista
        val sy = (previewH * escala) / altoVista
        matriz.postScale(sx, sy, centroX, centroY)
        handlerUi.post { textura.setTransform(matriz) }
    }

    @Suppress("DEPRECATION")
    private fun iniciarPreview() {
        val device = camara ?: return
        val st = textura.surfaceTexture ?: return
        st.setDefaultBufferSize(tamanoPreview.width, tamanoPreview.height)
        val superficie = Surface(st)

        try {
            val builder = device.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                addTarget(superficie)
                set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
                set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_ON)
                if (modoDeteccionHw != CaptureRequest.STATISTICS_FACE_DETECT_MODE_OFF) {
                    set(CaptureRequest.STATISTICS_FACE_DETECT_MODE, modoDeteccionHw)
                }
            }

            device.createCaptureSession(
                listOf(superficie),
                object : CameraCaptureSession.StateCallback() {
                    override fun onConfigured(session: CameraCaptureSession) {
                        if (camara == null || terminado) return
                        sesion = session
                        try {
                            session.setRepeatingRequest(
                                builder.build(),
                                object : CameraCaptureSession.CaptureCallback() {
                                    override fun onCaptureCompleted(
                                        s: CameraCaptureSession,
                                        request: CaptureRequest,
                                        result: TotalCaptureResult,
                                    ) {
                                        if (modoDeteccionHw != CaptureRequest.STATISTICS_FACE_DETECT_MODE_OFF) {
                                            ultimasCarasHw = result.get(CaptureResult.STATISTICS_FACES) ?: emptyArray()
                                        }
                                    }
                                },
                                handlerCamara,
                            )
                        } catch (e: Exception) {
                            devolverError("No se pudo iniciar la vista previa.")
                        }
                    }

                    override fun onConfigureFailed(session: CameraCaptureSession) {
                        devolverError("No se pudo configurar la sesión de cámara.")
                    }
                },
                handlerCamara,
            )
        } catch (e: Exception) {
            devolverError("Error iniciando captura: ${e.message ?: "desconocido"}")
        }
    }

    private fun programarAnalisis() {
        if (terminado || analizando) return
        val ahora = SystemClock.elapsedRealtime()
        if (ahora - ultimoAnalisisMs < 150L) return
        ultimoAnalisisMs = ahora
        analizando = true

        // Extraer copia reducida en UI (rápida: 240x320) para validar calidad local sin bloquear.
        val muestra = textura.getBitmap(240, 320)
        if (muestra == null) {
            analizando = false
            return
        }

        val carasHwCopia = ultimasCarasHw
        handlerCamara?.post {
            try {
                evaluarFrame(muestra, carasHwCopia)
            } finally {
                muestra.recycle()
                analizando = false
            }
        }
    }

    private fun evaluarFrame(muestra: Bitmap, carasHw: Array<Face>) {
        if (terminado) return

        val rectNorm: RectF?
        val totalCaras: Int

        if (modoDeteccionHw != CaptureRequest.STATISTICS_FACE_DETECT_MODE_OFF) {
            totalCaras = carasHw.size
            rectNorm = if (totalCaras == 1) mapearCaraSensor(carasHw[0].bounds) else null
        } else {
            val detectadas = detectarCarasSoftware(muestra)
            totalCaras = detectadas.size
            rectNorm = if (totalCaras == 1) detectadas[0] else null
        }

        if (totalCaras == 0) {
            actualizarEstado("Centra tu rostro dentro del óvalo", false, 0f)
            framesValidos = 0
            return
        }
        if (totalCaras > 1) {
            actualizarEstado("Asegúrate de estar solo frente a la cámara", false, 0f)
            framesValidos = 0
            return
        }

        val r = rectNorm!!
        val w = r.width()
        val h = r.height()
        if (w < 0.20f || h < 0.16f) {
            actualizarEstado("Acércate un poco más a la cámara", false, 0f)
            framesValidos = 0
            return
        }
        if (w > 0.85f || h > 0.82f || r.left < 0.02f || r.right > 0.98f || r.top < 0.02f || r.bottom > 0.98f) {
            actualizarEstado("Aléjate ligeramente y centra tu rostro", false, 0f)
            framesValidos = 0
            return
        }

        val cx = r.centerX()
        val cy = r.centerY()
        if (abs(cx - 0.5f) > 0.22f || abs(cy - 0.48f) > 0.24f) {
            actualizarEstado("Centra tu rostro dentro del óvalo", false, 0f)
            framesValidos = 0
            return
        }

        val (brillo, contraste, nitidez) = medirCalidadRecorte(muestra, r)
        if (brillo < 38.0) {
            actualizarEstado("Hay poca luz. Busca un lugar más iluminado", false, 0f)
            framesValidos = 0
            return
        }
        if (brillo > 238.0) {
            actualizarEstado("Demasiada luz o reflejo. Evita contraluz", false, 0f)
            framesValidos = 0
            return
        }
        if (contraste < 14.0) {
            actualizarEstado("Poco contraste. Mejora la iluminación frontal", false, 0f)
            framesValidos = 0
            return
        }
        if (nitidez < 12.0) {
            actualizarEstado("Mantén el celular firme un segundo…", false, 0f)
            framesValidos = 0
            return
        }

        framesValidos += 1
        val progreso = min(1f, framesValidos.toFloat() / requeridosEstables.toFloat())
        actualizarEstado(
            if (framesValidos >= requeridosEstables) "Capturando rostro…" else "Perfecto, mantén firme…",
            true,
            progreso,
        )

        if (framesValidos >= requeridosEstables && !terminado) {
            terminado = true
            capturarYFinalizar()
        }
    }

    private fun mapearCaraSensor(bounds: Rect): RectF {
        val sw = max(1f, sensorRect.width().toFloat())
        val sh = max(1f, sensorRect.height().toFloat())
        val x1 = (bounds.left - sensorRect.left) / sw
        val y1 = (bounds.top - sensorRect.top) / sh
        val x2 = (bounds.right - sensorRect.left) / sw
        val y2 = (bounds.bottom - sensorRect.top) / sh

        return when (orientacionSensor) {
            270 -> {
                val left = if (esFrontal) 1f - y2 else y1
                val right = if (esFrontal) 1f - y1 else y2
                val top = 1f - x2
                val bottom = 1f - x1
                RectF(
                    min(left, right).coerceIn(0f, 1f),
                    min(top, bottom).coerceIn(0f, 1f),
                    max(left, right).coerceIn(0f, 1f),
                    max(top, bottom).coerceIn(0f, 1f),
                )
            }
            90 -> {
                val left = if (esFrontal) y1 else 1f - y2
                val right = if (esFrontal) y2 else 1f - y1
                val top = x1
                val bottom = x2
                RectF(
                    min(left, right).coerceIn(0f, 1f),
                    min(top, bottom).coerceIn(0f, 1f),
                    max(left, right).coerceIn(0f, 1f),
                    max(top, bottom).coerceIn(0f, 1f),
                )
            }
            else -> RectF(
                x1.coerceIn(0f, 1f),
                y1.coerceIn(0f, 1f),
                x2.coerceIn(0f, 1f),
                y2.coerceIn(0f, 1f),
            )
        }
    }

    private fun detectarCarasSoftware(muestra: Bitmap): List<RectF> {
        val w = muestra.width - (muestra.width % 2)
        val h = muestra.height
        val rgb565 = Bitmap.createBitmap(w, h, Bitmap.Config.RGB_565)
        val canvas = Canvas(rgb565)
        canvas.drawBitmap(muestra, 0f, 0f, null)
        return try {
            val detector = FaceDetector(w, h, 3)
            val resultados = arrayOfNulls<FaceDetector.Face>(3)
            val encontradas = detector.findFaces(rgb565, resultados)
            val salida = mutableListOf<RectF>()
            val punto = PointF()
            for (i in 0 until encontradas) {
                val f = resultados[i] ?: continue
                if (f.confidence() < 0.4f) continue
                f.getMidPoint(punto)
                val distOjos = f.eyesDistance()
                val radioX = distOjos * 1.15f
                val radioY = distOjos * 1.45f
                salida.add(
                    RectF(
                        ((punto.x - radioX) / w).coerceIn(0f, 1f),
                        ((punto.y - radioY * 0.85f) / h).coerceIn(0f, 1f),
                        ((punto.x + radioX) / w).coerceIn(0f, 1f),
                        ((punto.y + radioY * 1.15f) / h).coerceIn(0f, 1f),
                    ),
                )
            }
            salida
        } finally {
            rgb565.recycle()
        }
    }

    private fun medirCalidadRecorte(bmp: Bitmap, r: RectF): Triple<Double, Double, Double> {
        val x0 = (r.left * bmp.width).toInt().coerceIn(0, bmp.width - 1)
        val y0 = (r.top * bmp.height).toInt().coerceIn(0, bmp.height - 1)
        val x1 = (r.right * bmp.width).toInt().coerceIn(x0 + 1, bmp.width)
        val y1 = (r.bottom * bmp.height).toInt().coerceIn(y0 + 1, bmp.height)
        val w = x1 - x0
        val h = y1 - y0
        if (w < 8 || h < 8) return Triple(0.0, 0.0, 0.0)

        val pixeles = IntArray(w * h)
        bmp.getPixels(pixeles, 0, w, x0, y0, w, h)
        val gris = DoubleArray(pixeles.size)
        var suma = 0.0
        for (i in pixeles.indices) {
            val p = pixeles[i]
            val luma = 0.299 * ((p shr 16) and 0xFF) + 0.587 * ((p shr 8) and 0xFF) + 0.114 * (p and 0xFF)
            gris[i] = luma
            suma += luma
        }
        val media = suma / gris.size
        var varLuma = 0.0
        for (g in gris) {
            val d = g - media
            varLuma += d * d
        }
        val contraste = sqrt(varLuma / gris.size)

        // Varianza del Laplaciano 4-vecinos (indicador rápido de nitidez).
        var sumaLap = 0.0
        var sumaLap2 = 0.0
        var nLap = 0
        for (y in 1 until h - 1) {
            val fila = y * w
            for (x in 1 until w - 1) {
                val c = gris[fila + x]
                val lap = gris[fila + x - 1] + gris[fila + x + 1] + gris[fila - w + x] + gris[fila + w + x] - 4.0 * c
                sumaLap += lap
                sumaLap2 += lap * lap
                nLap++
            }
        }
        val nitidez = if (nLap > 0) {
            val mLap = sumaLap / nLap
            max(0.0, (sumaLap2 / nLap) - mLap * mLap)
        } else 0.0

        return Triple(media, contraste, nitidez)
    }

    private fun capturarYFinalizar() {
        handlerUi.post {
            guia.performHapticFeedback(HapticFeedbackConstants.CONFIRM)
            val anchoObj = min(720, max(480, textura.width))
            val altoObj = min(960, max(640, textura.height))
            val captura = textura.getBitmap(anchoObj, altoObj)
            if (captura == null) {
                terminado = false
                framesValidos = 0
                return@post
            }
            handlerCamara?.post {
                try {
                    val archivo = File(cacheDir, "rostro_${System.currentTimeMillis()}.jpg")
                    FileOutputStream(archivo).use { out ->
                        captura.compress(Bitmap.CompressFormat.JPEG, 86, out)
                    }
                    captura.recycle()
                    handlerUi.post {
                        setResult(RESULT_OK, Intent().putExtra("ruta", archivo.absolutePath))
                        finish()
                    }
                } catch (e: Exception) {
                    captura.recycle()
                    devolverError("No se pudo guardar la captura facial.")
                }
            }
        }
    }

    private fun actualizarEstado(texto: String, ok: Boolean, progreso: Float) {
        handlerUi.post {
            estadoVista.text = texto
            guia.actualizar(ok, progreso)
        }
    }

    private fun devolverError(mensaje: String) {
        if (terminado) return
        terminado = true
        handlerUi.post {
            setResult(RESULT_CANCELED, Intent().putExtra("error", mensaje))
            finish()
        }
    }

    private fun cerrarCamara() {
        try {
            sesion?.close()
        } catch (_: Exception) {
        }
        sesion = null
        try {
            camara?.close()
        } catch (_: Exception) {
        }
        camara = null
    }

    private class GuiaRostroView(context: Context) : View(context) {
        private var alineado = false
        private var progreso = 0f

        private val fondoOscuro = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#99081A15")
            style = Paint.Style.FILL
        }
        private val bordeOvalo = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#CCFFFFFF")
            style = Paint.Style.STROKE
            strokeWidth = 6f
        }
        private val arcoProgreso = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#2ECC71")
            style = Paint.Style.STROKE
            strokeWidth = 10f
            strokeCap = Paint.Cap.ROUND
        }
        private val recorte = Path()
        private val ovalo = RectF()

        fun actualizar(ok: Boolean, p: Float) {
            alineado = ok
            progreso = p.coerceIn(0f, 1f)
            bordeOvalo.color = if (ok) Color.parseColor("#662ECC71") else Color.parseColor("#CCFFFFFF")
            invalidate()
        }

        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            val w = width.toFloat()
            val h = height.toFloat()
            val ow = w * 0.68f
            val oh = min(h * 0.48f, ow * 1.32f)
            val left = (w - ow) / 2f
            val top = h * 0.47f - oh / 2f
            ovalo.set(left, top, left + ow, top + oh)

            recorte.reset()
            recorte.addRect(0f, 0f, w, h, Path.Direction.CW)
            recorte.addOval(ovalo, Path.Direction.CCW)
            canvas.drawPath(recorte, fondoOscuro)
            canvas.drawOval(ovalo, bordeOvalo)

            if (progreso > 0f) {
                canvas.drawArc(ovalo, -90f, 360f * progreso, false, arcoProgreso)
            }
        }
    }
}
