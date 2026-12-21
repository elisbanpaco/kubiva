package pe.cargoproof.cargoproof

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.opengl.GLSurfaceView
import android.os.Bundle
import android.view.Gravity
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import com.google.ar.core.*
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10
import kotlin.math.abs
import kotlin.math.sqrt

class MedicionActivity : Activity(), GLSurfaceView.Renderer {
    private lateinit var vista: GLSurfaceView
    private lateinit var texto: TextView
    private var sesion: Session? = null
    private var solicitarInstalacion = true
    private var ancho = 1
    private var alto = 1
    private var textura = 0
    private var programa = 0
    private var ultimaIndicacion = ""
    private val vertices = buffer(floatArrayOf(-1f, -1f, 1f, -1f, -1f, 1f, 1f, 1f))
    private val uv = buffer(FloatArray(8))
    private val anclas = mutableListOf<Anchor>()
    @Volatile private var marcar = false
    @Volatile private var aceptar = false
    @Volatile private var limpiar = false
    private val pasos = arrayOf("Apunta al vértice O de la caja y marca.", "Marca el vértice vecino del largo desde O.",
        "Marca el vértice vecino del ancho desde O.", "Marca el vértice vecino del alto desde O.")

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        vista = GLSurfaceView(this).apply { setEGLContextClientVersion(2); preserveEGLContextOnPause = true; setRenderer(this@MedicionActivity) }
        val contenedor = FrameLayout(this)
        contenedor.addView(vista)
        texto = TextView(this).apply { setTextColor(Color.WHITE); textSize = 18f; setBackgroundColor(0xBB000000.toInt()); setPadding(20, 35, 20, 20) }
        contenedor.addView(texto, FrameLayout.LayoutParams(-1, -2, Gravity.TOP))
        contenedor.addView(TextView(this).apply { text = "+"; textSize = 42f; setTextColor(Color.WHITE); gravity = Gravity.CENTER },
            FrameLayout.LayoutParams(70, 70, Gravity.CENTER))
        val botones = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(0xBB000000.toInt()) }
        botones.addView(Button(this).apply { text = "Marcar vértice en el centro"; setOnClickListener { marcar = true } })
        botones.addView(Button(this).apply { text = "Reiniciar puntos"; setOnClickListener { limpiar = true } })
        botones.addView(Button(this).apply { text = "Aceptar medición"; setOnClickListener { aceptar = true } })
        botones.addView(Button(this).apply { text = "Cancelar"; setOnClickListener { finish() } })
        contenedor.addView(botones, FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM))
        setContentView(contenedor)
        indicar("Mueve lentamente el teléfono alrededor de la caja para obtener profundidad.")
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
                    nueva.close(); fallar("Este teléfono no admite ARCore Depth. Usa un equipo compatible."); return
                }
                nueva.configure(Config(nueva).apply { depthMode = Config.DepthMode.AUTOMATIC; updateMode = Config.UpdateMode.LATEST_CAMERA_IMAGE })
                sesion = nueva
            }
            sesion?.resume(); vista.onResume()
        } catch (e: Exception) { fallar("No se pudo iniciar ARCore: ${e.javaClass.simpleName}") }
    }

    override fun onPause() { vista.onPause(); sesion?.pause(); super.onPause() }
    override fun onDestroy() { anclas.forEach { it.detach() }; sesion?.close(); super.onDestroy() }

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
            if (limpiar) { anclas.forEach { it.detach() }; anclas.clear(); limpiar = false }
            if (frame.camera.trackingState != TrackingState.TRACKING) {
                marcar = false; aceptar = false; indicar("Seguimiento perdido. Mueve el teléfono lentamente y evita superficies sin textura."); return
            }
            if (marcar) {
                marcar = false
                if (anclas.size < 4) {
                    try { frame.acquireDepthImage16Bits().close() }
                    catch (_: com.google.ar.core.exceptions.NotYetAvailableException) { indicar("Aún no hay profundidad. Muévete alrededor de la caja."); return }
                    val hit = frame.hitTest(ancho / 2f, alto / 2f).firstOrNull {
                        val t = it.trackable
                        t is DepthPoint || t is Plane && t.isPoseInPolygon(it.hitPose)
                    }
                    if (hit == null) { indicar("No hay superficie confiable en el centro. Cambia el ángulo."); return }
                    anclas.add(hit.createAnchor())
                }
            }
            if (anclas.any { it.trackingState != TrackingState.TRACKING }) {
                aceptar = false; indicar("Un punto perdió seguimiento. Espera o reinicia los puntos."); return
            }
            if (anclas.size < 4) { aceptar = false; indicar("${anclas.size}/4 · ${pasos[anclas.size]}"); return }
            val origen = anclas[0].pose.translation
            val ejes = anclas.drop(1).map { a -> a.pose.translation.mapIndexed { i, v -> (v - origen[i]).toDouble() } }
            val medidas = ejes.map { v -> sqrt(v.sumOf { it * it }) }
            val ortogonal = (0..2).all { i -> (i+1..2).all { j -> abs(ejes[i].zip(ejes[j]).sumOf { it.first * it.second } / (medidas[i] * medidas[j])) < .2 } }
            if (medidas.any { !it.isFinite() || it < .01 || it > 10 } || !ortogonal) {
                aceptar = false; indicar("Los puntos no forman tres aristas perpendiculares desde O. Reinicia."); return
            }
            indicar("%.3f × %.3f × %.3f m · Comprueba con cinta antes de usar.".format(*medidas.toTypedArray()))
            if (aceptar) {
                aceptar = false
                runOnUiThread { setResult(RESULT_OK, Intent().putExtra("largoM", medidas[0]).putExtra("anchoM", medidas[1]).putExtra("altoM", medidas[2])); finish() }
            }
        } catch (e: Exception) { marcar = false; aceptar = false; indicar("Medición no disponible: ${e.javaClass.simpleName}. Reinicia si persiste.") }
    }

    private fun atributo(nombre: String, valores: FloatBuffer) {
        val ubicacion = GLES20.glGetAttribLocation(programa, nombre)
        valores.position(0); GLES20.glEnableVertexAttribArray(ubicacion); GLES20.glVertexAttribPointer(ubicacion, 2, GLES20.GL_FLOAT, false, 0, valores)
    }
    private fun shader(tipo: Int, codigo: String): Int {
        val id = GLES20.glCreateShader(tipo); GLES20.glShaderSource(id, codigo); GLES20.glCompileShader(id); return id
    }
    private fun indicar(mensaje: String) { if (mensaje != ultimaIndicacion) { ultimaIndicacion = mensaje; runOnUiThread { texto.text = mensaje } } }
    private fun fallar(mensaje: String) { runOnUiThread { setResult(RESULT_CANCELED, Intent().putExtra("error", mensaje)); finish() } }
    private fun buffer(valores: FloatArray): FloatBuffer = ByteBuffer.allocateDirect(valores.size * 4).order(ByteOrder.nativeOrder()).asFloatBuffer().apply { put(valores); position(0) }
}
