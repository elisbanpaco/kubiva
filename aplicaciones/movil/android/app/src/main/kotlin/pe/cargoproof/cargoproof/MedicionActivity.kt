package pe.cargoproof.cargoproof

import android.app.Activity
import android.content.Intent
import android.content.res.ColorStateList
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.drawable.GradientDrawable
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.opengl.GLSurfaceView
import android.os.Bundle
import android.os.SystemClock
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.View
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import com.google.ar.core.*
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

class MedicionActivity : Activity(), GLSurfaceView.Renderer {
    private lateinit var vista: GLSurfaceView
    private lateinit var texto: TextView
    private lateinit var textoMedida: TextView
    private lateinit var barraProgreso: ProgressBar
    private var sesion: Session? = null
    private var solicitarInstalacion = true
    private var ancho = 1
    private var alto = 1
    private var textura = 0
    private var programa = 0
    private var ultimaIndicacion = ""
    private val vertices = buffer(floatArrayOf(-1f, -1f, 1f, -1f, -1f, 1f, 1f, 1f))
    private val uv = buffer(FloatArray(8))

    // Captura automática sin botones: acumula puntos 3D Depth al mover el celular alrededor de la caja.
    private val puntos = mutableListOf<FloatArray>()
    private var framesUtiles = 0
    private var ultimoMuestreoMs = 0L
    private var ultimaMedida: DoubleArray? = null
    private var establesConsecutivas = 0
    @Volatile private var terminado = false

    private fun dp(valor: Int): Int = (valor * resources.displayMetrics.density).toInt()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        vista = GLSurfaceView(this).apply {
            setEGLContextClientVersion(2)
            preserveEGLContextOnPause = true
            setRenderer(this@MedicionActivity)
        }

        val contenedor = FrameLayout(this)
        contenedor.addView(vista)

        // Retícula central sutil para encuadrar la caja.
        val reticula = object : View(this) {
            private val pincel = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = 0xCC34D399.toInt()
                style = Paint.Style.STROKE
                strokeWidth = dp(3).toFloat()
                strokeCap = Paint.Cap.ROUND
            }
            override fun onDraw(canvas: Canvas) {
                val tam = min(width, height) * 0.54f
                val izq = (width - tam) / 2f
                val arr = (height - tam) / 2f
                val der = izq + tam
                val aba = arr + tam
                val brazo = dp(26).toFloat()
                // Esquinas del visor
                canvas.drawLine(izq, arr, izq + brazo, arr, pincel)
                canvas.drawLine(izq, arr, izq, arr + brazo, pincel)
                canvas.drawLine(der, arr, der - brazo, arr, pincel)
                canvas.drawLine(der, arr, der, arr + brazo, pincel)
                canvas.drawLine(izq, aba, izq + brazo, aba, pincel)
                canvas.drawLine(izq, aba, izq, aba - brazo, pincel)
                canvas.drawLine(der, aba, der - brazo, aba, pincel)
                canvas.drawLine(der, aba, der, aba - brazo, pincel)
            }
        }
        contenedor.addView(reticula, FrameLayout.LayoutParams(-1, -1))

        // Tarjeta superior flotante con marca, estado y barra de progreso.
        val cabecera = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = GradientDrawable().apply {
                setColor(0xE60F3329.toInt())
                cornerRadius = dp(16).toFloat()
                setStroke(dp(1), 0x33FFFFFF)
            }
            setPadding(dp(16), dp(14), dp(16), dp(14))
        }
        val titulo = TextView(this).apply {
            text = "Medición ARCore Depth"
            setTextColor(0xFFA9C7BA.toInt())
            textSize = 12.5f
        }
        texto = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 15f
            setPadding(0, dp(4), 0, dp(10))
        }
        barraProgreso = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            max = 100
            progress = 5
            progressTintList = ColorStateList.valueOf(0xFF10B981.toInt())
            progressBackgroundTintList = ColorStateList.valueOf(0x33FFFFFF)
        }
        textoMedida = TextView(this).apply {
            visibility = View.GONE
            setTextColor(0xFF34D399.toInt())
            textSize = 16f
            setPadding(0, dp(8), 0, 0)
        }
        cabecera.addView(titulo)
        cabecera.addView(texto)
        cabecera.addView(barraProgreso, LinearLayout.LayoutParams(-1, dp(6)))
        cabecera.addView(textoMedida)

        val paramsCabecera = FrameLayout.LayoutParams(-1, -2, Gravity.TOP).apply {
            setMargins(dp(16), dp(40), dp(16), 0)
        }
        contenedor.addView(cabecera, paramsCabecera)

        // Botón inferior flotante estilo píldora en zona ergonómica del pulgar.
        val cancelar = TextView(this).apply {
            text = "Cancelar medición"
            setTextColor(Color.WHITE)
            textSize = 15f
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                setColor(0xE60F3329.toInt())
                cornerRadius = dp(999).toFloat()
                setStroke(dp(1), 0x44FFFFFF)
            }
            setPadding(dp(24), dp(14), dp(24), dp(14))
            setOnClickListener {
                performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
                finish()
            }
        }
        val paramsCancelar = FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply {
            setMargins(dp(24), 0, dp(24), dp(32))
        }
        contenedor.addView(cancelar, paramsCancelar)

        setContentView(contenedor)
        indicar("Apunta a la caja y mueve el celular lentamente alrededor.", 5)
    }

    override fun onResume() {
        super.onResume()
        try {
            if (sesion == null) {
                if (ArCoreApk.getInstance().requestInstall(this, solicitarInstalacion) == ArCoreApk.InstallStatus.INSTALL_REQUESTED) {
                    solicitarInstalacion = false; return
                }
                val nueva = Session(this)
                if (!nueva.isDepthModeSupported(Config.DepthMode.AUTOMATIC)) {
                    nueva.close()
                    fallar("Este teléfono no admite ARCore Depth. Usa un equipo compatible.")
                    return
                }
                nueva.configure(Config(nueva).apply {
                    depthMode = Config.DepthMode.AUTOMATIC
                    planeFindingMode = Config.PlaneFindingMode.HORIZONTAL
                    updateMode = Config.UpdateMode.LATEST_CAMERA_IMAGE
                })
                sesion = nueva
            }
            sesion?.resume()
            vista.onResume()
        } catch (e: Exception) {
            fallar("No se pudo iniciar ARCore: ${e.javaClass.simpleName}")
        }
    }

    override fun onPause() { vista.onPause(); sesion?.pause(); super.onPause() }
    override fun onDestroy() { sesion?.close(); super.onDestroy() }

    override fun onSurfaceCreated(gl: GL10?, config: EGLConfig?) {
        val ids = IntArray(1); GLES20.glGenTextures(1, ids, 0); textura = ids[0]
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, textura)
        GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
        GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
        val vs = shader(GLES20.GL_VERTEX_SHADER, "attribute vec2 posicion; attribute vec2 tex; varying vec2 v; void main(){gl_Position=vec4(posicion,0.,1.);v=tex;}")
        val fs = shader(GLES20.GL_FRAGMENT_SHADER, "#extension GL_OES_EGL_image_external : require\nprecision mediump float; uniform samplerExternalOES camara; varying vec2 v; void main(){gl_FragColor=texture2D(camara,v);}")
        programa = GLES20.glCreateProgram(); GLES20.glAttachShader(programa, vs); GLES20.glAttachShader(programa, fs); GLES20.glLinkProgram(programa)
        val estado = IntArray(1); GLES20.glGetProgramiv(programa, GLES20.GL_LINK_STATUS, estado, 0)
        if (estado[0] == 0) fallar("No se pudo preparar la vista de cámara.")
        GLES20.glDeleteShader(vs); GLES20.glDeleteShader(fs)
    }

    override fun onSurfaceChanged(gl: GL10?, width: Int, height: Int) { ancho = width; alto = height; GLES20.glViewport(0, 0, width, height) }

    override fun onDrawFrame(gl: GL10?) {
        GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
        val s = sesion ?: return
        if (terminado) return
        try {
            s.setCameraTextureName(textura)
            s.setDisplayGeometry(windowManager.defaultDisplay.rotation, ancho, alto)
            val frame = s.update()
            vertices.position(0); uv.position(0)
            frame.transformCoordinates2d(Coordinates2d.OPENGL_NORMALIZED_DEVICE_COORDINATES, vertices, Coordinates2d.TEXTURE_NORMALIZED, uv)
            GLES20.glUseProgram(programa)
            GLES20.glActiveTexture(GLES20.GL_TEXTURE0); GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, textura)
            GLES20.glUniform1i(GLES20.glGetUniformLocation(programa, "camara"), 0)
            atributo("posicion", vertices); atributo("tex", uv)
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)

            if (frame.camera.trackingState != TrackingState.TRACKING) {
                indicar("Buscando seguimiento espacial… mueve el celular suavemente con buena luz.", 8)
                return
            }

            val ahora = SystemClock.elapsedRealtime()
            if (ahora - ultimoMuestreoMs < 160L) return
            ultimoMuestreoMs = ahora

            try { frame.acquireDepthImage16Bits().close() }
            catch (_: com.google.ar.core.exceptions.NotYetAvailableException) {
                indicar("Obteniendo profundidad… rodéala despacio sin alejarte demasiado.", 15)
                return
            }

            val planos = s.getAllTrackables(Plane::class.java)
                .filter { it.trackingState == TrackingState.TRACKING && it.type == Plane.Type.HORIZONTAL_UPWARD_FACING }
            val alturaPiso = planos.minOfOrNull { it.centerPose.ty() }

            val cam = frame.camera.pose.translation
            var agregados = 0
            for (ix in 0..4) {
                for (iy in 0..4) {
                    val sx = ancho * (0.28f + ix * 0.11f)
                    val sy = alto * (0.28f + iy * 0.11f)
                    val hit = frame.hitTest(sx, sy).firstOrNull { it.trackable is DepthPoint } ?: continue
                    val p = hit.hitPose.translation
                    val dx = p[0] - cam[0]; val dy = p[1] - cam[1]; val dz = p[2] - cam[2]
                    val dist = sqrt(dx * dx + dy * dy + dz * dz)
                    if (dist < 0.22f || dist > 2.5f) continue
                    if (alturaPiso != null && p[1] < alturaPiso + 0.02f) continue
                    puntos.add(floatArrayOf(p[0], p[1], p[2]))
                    agregados++
                }
            }
            if (agregados == 0) return
            framesUtiles++
            if (puntos.size > 220) {
                puntos.subList(0, puntos.size - 220).clear()
            }

            val progreso = min(75, 18 + (framesUtiles * 57) / 6)
            if (puntos.size < 45 || framesUtiles < 6) {
                indicar("Escaneando caja automáticamente… $progreso%", progreso)
                return
            }

            val xs = puntos.map { it[0].toDouble() }.sorted()
            val ys = puntos.map { it[1].toDouble() }.sorted()
            val zs = puntos.map { it[2].toDouble() }.sorted()
            val iBajo = (xs.size * 0.08).toInt()
            val iAlto = max(iBajo + 1, (xs.size * 0.92).toInt() - 1)
            val spanX = xs[iAlto] - xs[iBajo]
            val spanZ = zs[iAlto] - zs[iBajo]
            val spanY = if (alturaPiso != null) max(0.02, ys[iAlto] - alturaPiso) else (ys[iAlto] - ys[iBajo])
            val largo = max(spanX, spanZ)
            val anchoCaja = min(spanX, spanZ)
            val altoCaja = spanY
            val actual = doubleArrayOf(largo, anchoCaja, altoCaja)

            if (actual.any { !it.isFinite() || it < 0.04 || it > 5.0 }) {
                indicar("Acerca o centra mejor la caja dentro del visor…", progreso)
                return
            }

            val prev = ultimaMedida
            if (prev != null && (0..2).all { abs(actual[it] - prev[it]) <= 0.03 }) {
                establesConsecutivas++
            } else {
                establesConsecutivas = 0
            }
            ultimaMedida = actual

            val progresoFinal = min(100, 75 + establesConsecutivas * 8)
            val etiquetaMedida = "%.2f × %.2f × %.2f m".format(largo, anchoCaja, altoCaja)
            indicar("Estabilizando lectura (%d/3)…".format(establesConsecutivas), progresoFinal, etiquetaMedida)
            if (establesConsecutivas >= 3) {
                terminado = true
                runOnUiThread {
                    vista.performHapticFeedback(HapticFeedbackConstants.CONFIRM)
                    setResult(
                        RESULT_OK,
                        Intent()
                            .putExtra("largoM", largo)
                            .putExtra("anchoM", anchoCaja)
                            .putExtra("altoM", altoCaja),
                    )
                    finish()
                }
            }
        } catch (e: Exception) {
            indicar("Ajusta el ángulo lentamente… (${e.javaClass.simpleName})", 10)
        }
    }

    private fun atributo(nombre: String, valores: FloatBuffer) {
        val ubicacion = GLES20.glGetAttribLocation(programa, nombre)
        valores.position(0); GLES20.glEnableVertexAttribArray(ubicacion); GLES20.glVertexAttribPointer(ubicacion, 2, GLES20.GL_FLOAT, false, 0, valores)
    }
    private fun shader(tipo: Int, codigo: String): Int {
        val id = GLES20.glCreateShader(tipo); GLES20.glShaderSource(id, codigo); GLES20.glCompileShader(id); return id
    }
    private fun indicar(mensaje: String, progreso: Int? = null, medida: String? = null) {
        if (mensaje != ultimaIndicacion || medida != null) {
            ultimaIndicacion = mensaje
            runOnUiThread {
                texto.text = mensaje
                if (progreso != null) barraProgreso.progress = progreso
                if (medida != null) {
                    textoMedida.text = medida
                    textoMedida.visibility = View.VISIBLE
                }
            }
        }
    }
    private fun fallar(mensaje: String) { runOnUiThread { setResult(RESULT_CANCELED, Intent().putExtra("error", mensaje)); finish() } }
    private fun buffer(valores: FloatArray): FloatBuffer = ByteBuffer.allocateDirect(valores.size * 4).order(ByteOrder.nativeOrder()).asFloatBuffer().apply { put(valores); position(0) }
}
