package pe.cargoproof.cargoproof

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import com.google.ar.core.ArCoreApk
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pendiente: MethodChannel.Result? = null
    private var accionPendiente: String? = null
    private var tituloRostroPendiente: String? = null
    private var subtituloRostroPendiente: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pe.cargoproof/ar").setMethodCallHandler { llamada, respuesta ->
            when (llamada.method) {
                "soportaArcore" -> {
                    try {
                        val estado = ArCoreApk.getInstance().checkAvailability(this)
                        respuesta.success(estado.isSupported)
                    } catch (_: Throwable) {
                        respuesta.success(false)
                    }
                }
                "medir" -> {
                    if (pendiente != null) {
                        respuesta.error("OCUPADO", "Operación en curso.", null)
                        return@setMethodCallHandler
                    }
                    pendiente = respuesta
                    accionPendiente = "medir"
                    if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
                        requestPermissions(arrayOf(Manifest.permission.CAMERA), 701)
                    } else {
                        abrirMedicion()
                    }
                }
                "capturarRostro" -> {
                    if (pendiente != null) {
                        respuesta.error("OCUPADO", "Captura en curso.", null)
                        return@setMethodCallHandler
                    }
                    pendiente = respuesta
                    accionPendiente = "rostro"
                    tituloRostroPendiente = llamada.argument<String>("titulo")
                    subtituloRostroPendiente = llamada.argument<String>("subtitulo")
                    if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
                        requestPermissions(arrayOf(Manifest.permission.CAMERA), 701)
                    } else {
                        abrirCapturaRostro()
                    }
                }
                else -> respuesta.notImplemented()
            }
        }
    }

    private fun abrirMedicion() { startActivityForResult(Intent(this, MedicionActivity::class.java), 702) }

    private fun abrirCapturaRostro() {
        val intent = Intent(this, CapturaRostroActivity::class.java).apply {
            tituloRostroPendiente?.let { putExtra("titulo", it) }
            subtituloRostroPendiente?.let { putExtra("subtitulo", it) }
        }
        startActivityForResult(intent, 703)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 701) {
            if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
                if (accionPendiente == "rostro") abrirCapturaRostro() else abrirMedicion()
            } else {
                pendiente?.error("PERMISO", "Se necesita acceso a cámara.", null)
                pendiente = null
                accionPendiente = null
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 702) {
            val error = data?.getStringExtra("error")
            if (error != null) pendiente?.error("ARCORE", error, null)
            else if (resultCode == RESULT_OK && data != null) pendiente?.success(mapOf(
                "largoM" to data.getDoubleExtra("largoM", 0.0), "anchoM" to data.getDoubleExtra("anchoM", 0.0),
                "altoM" to data.getDoubleExtra("altoM", 0.0)))
            else pendiente?.success(null)
            pendiente = null
            accionPendiente = null
        } else if (requestCode == 703) {
            val error = data?.getStringExtra("error")
            if (error != null) pendiente?.error("ROSTRO", error, null)
            else if (resultCode == RESULT_OK && data != null) pendiente?.success(data.getStringExtra("ruta"))
            else pendiente?.success(null)
            pendiente = null
            accionPendiente = null
        }
    }
}
