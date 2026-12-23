import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'api.dart';
import 'diseno/pulsable.dart';
import 'diseno/tokens.dart';

const _estadosLegibles = <String, String>{
  'Creado': 'Creado',
  'EnPreparacion': 'En preparación',
  'Verificado': 'Verificado',
  'Medido': 'Medido',
};

TonoPildora _tonoEstado(String? estado) => switch (estado) {
  'Creado' || 'EnPreparacion' => TonoPildora.aviso,
  'Verificado' => TonoPildora.info,
  _ => TonoPildora.exito,
};

class Operaciones extends StatefulWidget {
  const Operaciones({super.key});
  @override
  State<Operaciones> createState() => _OperacionesState();
}

class _OperacionesState extends State<Operaciones> {
  final api = Api();
  final origen = TextEditingController(text: 'http://10.0.2.2:5050');
  final correo = TextEditingController(), clave = TextEditingController();
  static const nativo = MethodChannel('pe.cargoproof/ar');

  Map<String, dynamic>? usuario;
  List<dynamic> pedidos = [], operaciones = [];
  int pestana = 0;
  DateTime? inicioTurno;
  int puntosEnviados = 0;
  bool ocupado = false,
      verificado = false,
      ocultarClave = true,
      modoFacial = true,
      operacionPausada = false,
      trackingTurnoActivo = false,
      verificandoRostro = false,
      soportaArcore = false;
  String? error, mensaje, metodoAcceso;

  StreamSubscription<Position>? gpsTurno;
  Position? ultimaPosicion;
  Position? ultimaPosicionRegistrada;
  DateTime? ultimoRegistroUtc;
  Timer? muestreoPermanencia;
  Timer? reintento;
  StreamSubscription<Map<String, dynamic>>? suscripcionEventos;
  http.Client? clienteEventos;
  File? archivoColaTurno;
  List<Map<String, dynamic>> colaTurno = [];
  bool enviandoTurno = false, avisandoMedicion = false;
  final Set<String> _verificadosVistos = {};

  @override
  void initState() {
    super.initState();
    api.almacenamiento.read(key: 'origen').then((v) {
      if (v != null && mounted) origen.text = v;
    });
    api.almacenamiento.read(key: 'correo').then((v) {
      if (v != null && mounted && correo.text.isEmpty) correo.text = v;
    });
    nativo
        .invokeMethod<bool>('soportaArcore')
        .then((ok) {
          if (mounted) setState(() => soportaArcore = ok ?? false);
        })
        .catchError((_) {});
    reintento = Timer.periodic(const Duration(seconds: 10), (_) {
      if (verificado) {
        unawaited(_enviarColaTurno());
        if (mounted && pestana == 1) setState(() {});
      }
    });
  }

  @override
  void dispose() {
    gpsTurno?.cancel();
    muestreoPermanencia?.cancel();
    suscripcionEventos?.cancel();
    clienteEventos?.close();
    reintento?.cancel();
    origen.dispose();
    correo.dispose();
    clave.dispose();
    super.dispose();
  }

  Future<void> ejecutar(Future<void> Function() accion) async {
    if (ocupado) return;
    setState(() {
      ocupado = true;
      error = null;
      mensaje = null;
    });
    try {
      await accion();
    } catch (e) {
      HapticFeedback.vibrate();
      if (mounted) {
        setState(() => error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) {
        setState(() {
          ocupado = false;
          verificandoRostro = false;
        });
      }
    }
  }

  Future<void> _completarIngreso(String metodo) async {
    final yo = Map<String, dynamic>.from(
      await api.solicitar('/autenticacion/yo'),
    );
    final dir = await getApplicationSupportDirectory();
    final nombre = const Uuid().v5(
      Namespace.url.value,
      '${api.base}#${yo['id']}',
    );
    archivoColaTurno = File('${dir.path}/tracking-turno-$nombre.json');
    colaTurno = await archivoColaTurno!.exists()
        ? (jsonDecode(await archivoColaTurno!.readAsString()) as List)
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
        : [];
    HapticFeedback.mediumImpact();
    if (mounted) {
      setState(() {
        usuario = yo;
        verificado = true;
        metodoAcceso = metodo;
        inicioTurno = DateTime.now();
        puntosEnviados = 0;
        pestana = 0;
        pedidos = [];
        operaciones = [];
      });
    }
    clave.clear();
    await cargar();
    _iniciarEscuchaEventos();
    unawaited(_iniciarTrackingTurno());
  }

  void _detenerEscuchaEventos() {
    suscripcionEventos?.cancel();
    suscripcionEventos = null;
    clienteEventos?.close();
    clienteEventos = null;
  }

  void _iniciarEscuchaEventos() {
    _detenerEscuchaEventos();
    if (!verificado || usuario == null) return;
    final cliente = http.Client();
    clienteEventos = cliente;
    suscripcionEventos = api
        .escucharEventos(cliente)
        .listen(
          (ev) {
            if (!mounted || !verificado) return;
            final tipo = ev['tipo']?.toString();
            if (tipo == 'pausa_actualizada' && ev['pausado'] is bool) {
              setState(() => operacionPausada = ev['pausado'] as bool);
            } else if (tipo == 'pedido_verificado') {
              unawaited(cargar(detectarNuevosVerificados: true));
            }
          },
          onError: (_) {
            if (!mounted || !verificado) return;
            Future.delayed(const Duration(seconds: 4), () {
              if (mounted && verificado) _iniciarEscuchaEventos();
            });
          },
          onDone: () {
            if (!mounted || !verificado) return;
            Future.delayed(const Duration(seconds: 4), () {
              if (mounted && verificado) _iniciarEscuchaEventos();
            });
          },
        );
  }

  Future<void> _guardarColaTurno() async {
    if (archivoColaTurno == null) return;
    try {
      final temporal = File('${archivoColaTurno!.path}.tmp');
      await temporal.writeAsString(jsonEncode(colaTurno), flush: true);
      await temporal.rename(archivoColaTurno!.path);
    } catch (_) {}
  }

  void _registrarPuntoTurno(Position p) {
    if (operacionPausada || !verificado) return;
    ultimaPosicion = p;
    ultimaPosicionRegistrada = p;
    ultimoRegistroUtc = DateTime.now().toUtc();
    colaTurno.add({
      'id': const Uuid().v4(),
      'latitud': p.latitude,
      'longitud': p.longitude,
      'precisionM': p.accuracy,
      'instanteUtc': ultimoRegistroUtc!.toIso8601String(),
    });
    if (colaTurno.length > 1000) {
      colaTurno.removeRange(0, colaTurno.length - 1000);
    }
    unawaited(_guardarColaTurno());
    unawaited(_enviarColaTurno());
  }

  Future<void> _iniciarTrackingTurno() async {
    if (gpsTurno != null) return;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return;
      var permiso = await Geolocator.checkPermission();
      if (permiso == LocationPermission.denied) {
        permiso = await Geolocator.requestPermission();
      }
      if (permiso == LocationPermission.denied ||
          permiso == LocationPermission.deniedForever) {
        return;
      }
      if (mounted) setState(() => trackingTurnoActivo = true);

      try {
        final inicial = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
          ),
        );
        _registrarPuntoTurno(inicial);
      } catch (_) {}

      gpsTurno = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 0,
        ),
      ).listen((p) {
        ultimaPosicion = p;
        final previa = ultimaPosicionRegistrada;
        final ahora = DateTime.now().toUtc();
        final movio = previa == null ||
            Geolocator.distanceBetween(
                  previa.latitude,
                  previa.longitude,
                  p.latitude,
                  p.longitude,
                ) >=
                1.5;
        final pasaronSeg = ultimoRegistroUtc == null ||
            ahora.difference(ultimoRegistroUtc!).inSeconds >= 3;
        if (movio && pasaronSeg) {
          _registrarPuntoTurno(p);
        }
      });

      // Muestreo periódico cada 5 s en reposo para pintar zonas de permanencia en tiempo real.
      muestreoPermanencia?.cancel();
      muestreoPermanencia = Timer.periodic(const Duration(seconds: 5), (_) {
        if (!verificado || operacionPausada) return;
        final actual = ultimaPosicion;
        final ahora = DateTime.now().toUtc();
        if (actual != null &&
            (ultimoRegistroUtc == null ||
                ahora.difference(ultimoRegistroUtc!).inSeconds >= 4)) {
          _registrarPuntoTurno(actual);
        }
      });
    } catch (_) {}
  }

  Future<void> _enviarColaTurno() async {
    if (enviandoTurno || colaTurno.isEmpty || !verificado || operacionPausada) {
      return;
    }
    enviandoTurno = true;
    try {
      final lote = colaTurno.take(100).toList();
      await api.solicitar('/logistica/tracking', metodo: 'POST', datos: lote);
      final ids = lote.map((p) => p['id']).toSet();
      colaTurno.removeWhere((p) => ids.contains(p['id']));
      puntosEnviados += lote.length;
      await _guardarColaTurno();
      if (mounted && pestana == 1) setState(() {});
    } catch (_) {
    } finally {
      enviandoTurno = false;
    }
  }

  Future<void> entrar() async {
    final email = correo.text.trim();
    if (email.isEmpty || clave.text.isEmpty) {
      throw Exception('Ingresa tu correo y contraseña.');
    }
    await api.entrar(origen.text, email, clave.text);
    await _completarIngreso('Correo y clave');
  }

  /// Captura facial con detección y validación de calidad 100% local en el dispositivo.
  /// Solo devuelve el archivo JPEG cuando el rostro pasa los controles de encuadre, luz y nitidez.
  Future<File?> _capturarRostroLocal({
    required String titulo,
    required String subtitulo,
  }) async {
    try {
      final ruta = await nativo.invokeMethod<String>('capturarRostro', {
        'titulo': titulo,
        'subtitulo': subtitulo,
      });
      if (ruta == null || ruta.isEmpty) return null;
      return File(ruta);
    } on MissingPluginException {
      final foto = await ImagePicker().pickImage(
        source: ImageSource.camera,
        preferredCameraDevice: CameraDevice.front,
        maxWidth: 960,
        maxHeight: 960,
        imageQuality: 86,
      );
      return foto == null ? null : File(foto.path);
    }
  }

  Future<void> entrarConRostro() async {
    final foto = await _capturarRostroLocal(
      titulo: 'Ingreso con rostro',
      subtitulo: 'Centra tu rostro en el óvalo para verificar',
    );
    if (foto == null) return;
    if (mounted) setState(() => verificandoRostro = true);
    try {
      await api.entrarConRostro(
        origen.text,
        base64Encode(await foto.readAsBytes()),
      );
      await _completarIngreso('Rostro verificado');
    } finally {
      if (await foto.exists()) await foto.delete();
    }
  }

  Future<void> abrirRegistroTrabajador() async {
    final datos = await mostrarHojaCargo<Map<String, String>>(
      context: context,
      titulo: 'Crear cuenta de trabajador',
      contenido: (ctx) => const _HojaRegistroTrabajador(),
    );
    if (datos == null || !mounted) return;

    await ejecutar(() async {
      final foto = await _capturarRostroLocal(
        titulo: 'Registro facial',
        subtitulo: 'Centra tu rostro para guardar tu referencia',
      );
      if (foto == null) return;
      if (mounted) setState(() => verificandoRostro = true);
      try {
        final aviso = await api.registrarConRostro(
          origen.text,
          nombre: datos['nombre']!,
          correo: datos['correo']!,
          clave: datos['clave']!,
          fotoBase64: base64Encode(await foto.readAsBytes()),
        );
        HapticFeedback.mediumImpact();
        if (mounted) {
          correo.text = datos['correo']!;
          setState(() {
            error = null;
            mensaje = aviso;
          });
        }
      } finally {
        if (await foto.exists()) await foto.delete();
      }
    });
  }

  Future<void> enrolarRostroAdmin() async {
    if (!await confirmar(
      'Actualizar referencia facial',
      'Se capturará tu rostro frontal con validación local para renovar tu referencia cifrada (válida 90 días). La foto no se guarda.',
    )) {
      return;
    }
    final foto = await _capturarRostroLocal(
      titulo: 'Actualizar referencia',
      subtitulo: 'Centra tu rostro en el óvalo',
    );
    if (foto == null) return;
    if (mounted) setState(() => verificandoRostro = true);
    try {
      await api.solicitar(
        '/rostro/enrolar/${usuario!['id']}',
        metodo: 'POST',
        datos: {
          'fotoBase64': base64Encode(await foto.readAsBytes()),
          'consentimiento': true,
        },
      );
      HapticFeedback.mediumImpact();
      if (mounted) {
        setState(
          () => mensaje =
              'Referencia facial actualizada. Ya puedes iniciar sesión con rostro.',
        );
      }
    } finally {
      if (await foto.exists()) await foto.delete();
    }
  }

  Future<void> abrirConfiguracionServidor() async {
    final t = context.cargo;
    await mostrarHojaCargo<void>(
      context: context,
      titulo: 'Servidor de la empresa',
      contenido: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Conecta PC y celular en la misma red local (o usa cable USB con 127.0.0.1:5050).',
            style: TextStyle(color: t.tintaSuave, fontSize: 13.5, height: 1.4),
          ),
          SizedBox(height: t.espacioMd),
          TextField(
            key: const ValueKey<String>('campo-origen'),
            controller: origen,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Dirección del servidor API',
              hintText: 'http://192.168.1.10:5050',
            ),
          ),
          SizedBox(height: t.espacioMd),
          CargoBoton(
            etiqueta: 'Guardar servidor',
            expandir: true,
            onPressed: () async {
              final valor = origen.text.trim();
              if (valor.isNotEmpty) {
                await api.almacenamiento.write(key: 'origen', value: valor);
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
          ),
        ],
      ),
    );
  }

  Future<bool> confirmar(
    String titulo,
    String texto, {
    String accion = 'Confirmar',
    VarianteBoton variante = VarianteBoton.primario,
  }) async =>
      await mostrarHojaCargo<bool>(
        context: context,
        titulo: titulo,
        contenido: (ctx) {
          final t = ctx.cargo;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                texto,
                style: TextStyle(
                  color: t.tintaSuave,
                  fontSize: 14,
                  height: 1.45,
                ),
              ),
              SizedBox(height: t.espacioLg),
              Row(
                children: [
                  Expanded(
                    child: CargoBoton(
                      etiqueta: 'Cancelar',
                      variante: VarianteBoton.secundario,
                      onPressed: () => Navigator.pop(ctx, false),
                    ),
                  ),
                  SizedBox(width: t.espacioSm),
                  Expanded(
                    child: CargoBoton(
                      etiqueta: accion,
                      variante: variante,
                      onPressed: () => Navigator.pop(ctx, true),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ) ??
      false;

  Future<void> cargar({bool detectarNuevosVerificados = false}) async {
    final p = await api.solicitar('/pedidos') as List;
    final o = await api.solicitar('/logistica') as List;
    bool pausado = operacionPausada;
    try {
      final est = await api.solicitar('/logistica/pausa');
      if (est is Map && est['pausado'] is bool) pausado = est['pausado'];
    } catch (_) {}
    Map<dynamic, dynamic>? recienVerificado;
    if (usuario != null) {
      for (final item in p) {
        if (item is Map &&
            item['operadorId'] == usuario!['id'] &&
            item['estado'] == 'Verificado') {
          final id = item['id'].toString();
          if (detectarNuevosVerificados && !_verificadosVistos.contains(id)) {
            recienVerificado ??= item;
          }
          _verificadosVistos.add(id);
        }
      }
    }
    if (mounted) {
      setState(() {
        pedidos = p;
        operaciones = o;
        operacionPausada = pausado;
      });
    }
    if (recienVerificado != null &&
        mounted &&
        !avisandoMedicion &&
        !operacionPausada) {
      avisandoMedicion = true;
      HapticFeedback.mediumImpact();
      try {
        final abrir = await confirmar(
          'Pedido ${recienVerificado['referencia']} verificado',
          'La inspección en la PC terminó con éxito. ¿Deseas registrar las medidas de la caja ahora?',
          accion: 'Medir caja',
        );
        if (abrir && mounted) {
          await abrirOpcionesMedicion(recienVerificado);
        }
      } finally {
        avisandoMedicion = false;
      }
    }
  }

  Future<void> _detenerTrackingTurno() async {
    muestreoPermanencia?.cancel();
    muestreoPermanencia = null;
    await gpsTurno?.cancel();
    gpsTurno = null;
    ultimaPosicion = null;
    await _enviarColaTurno();
    if (mounted) setState(() => trackingTurnoActivo = false);
  }

  Future<void> abrirOpcionesMedicion(Map pedido) async {
    final t = context.cargo;
    final eleccion = await mostrarHojaCargo<String>(
      context: context,
      titulo: 'Medir caja · ${pedido['referencia']}',
      contenido: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            soportaArcore
                ? 'Elige el método más cómodo para registrar las dimensiones:'
                : 'Este celular no soporta ARCore Depth. Usa el método con fotos o elige una caja estándar / medidas en cm:',
            style: TextStyle(color: t.tintaSuave, fontSize: 13.5, height: 1.45),
          ),
          SizedBox(height: t.espacioMd),
          if (soportaArcore) ...[
            CargoBoton(
              etiqueta: 'Medir en 3D con ARCore Depth',
              icono: Icons.view_in_ar_outlined,
              expandir: true,
              onPressed: () => Navigator.pop(ctx, 'arcore'),
            ),
            SizedBox(height: t.espacioSm),
          ],
          CargoBoton(
            etiqueta: 'Medir con 2 fotos + marcador ArUco',
            icono: Icons.photo_camera_outlined,
            variante: soportaArcore
                ? VarianteBoton.secundario
                : VarianteBoton.primario,
            expandir: true,
            onPressed: () => Navigator.pop(ctx, 'foto'),
          ),
          SizedBox(height: t.espacioSm),
          CargoBoton(
            etiqueta: 'Caja estándar o medidas en cm',
            icono: Icons.straighten,
            variante: VarianteBoton.suave,
            expandir: true,
            onPressed: () => Navigator.pop(ctx, 'manual'),
          ),
        ],
      ),
    );
    if (!mounted || eleccion == null) return;
    if (eleccion == 'arcore') {
      await ejecutar(() => medir(pedido));
    } else if (eleccion == 'foto') {
      await ejecutar(() => medirConFotoAruco(pedido));
    } else if (eleccion == 'manual') {
      await abrirMedicionManual(pedido);
    }
  }

  Future<void> medir(Map pedido) async {
    final medida = await nativo.invokeMapMethod<String, dynamic>('medir');
    if (medida == null || !mounted) return;
    await api.solicitar(
      '/logistica/${pedido['id']}/medicion',
      metodo: 'POST',
      datos: {...medida, 'metodo': 'arcore_depth'},
    );
    HapticFeedback.mediumImpact();
    await cargar();
    if (mounted) {
      setState(
        () => mensaje =
            'Medidas guardadas (ARCore): ${(medida['largoM'] as num).toStringAsFixed(2)} × ${(medida['anchoM'] as num).toStringAsFixed(2)} × ${(medida['altoM'] as num).toStringAsFixed(2)} m.',
      );
    }
  }

  Future<void> medirConFotoAruco(Map pedido) async {
    if (!await confirmar(
      'Foto 1 de 2 · Vista superior',
      'Coloca el marcador impreso ArUco (10 × 10 cm) plano junto a la caja y toma una foto desde arriba (Largo y Ancho).',
      accion: 'Tomar foto superior',
    )) {
      return;
    }
    final fotoSup = await ImagePicker().pickImage(
      source: ImageSource.camera,
      preferredCameraDevice: CameraDevice.rear,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 85,
    );
    if (fotoSup == null || !mounted) return;

    try {
      if (!await confirmar(
        'Foto 2 de 2 · Vista lateral',
        'Ahora apoya el marcador junto a la caja y toma una foto de frente o costado para medir la altura.',
        accion: 'Tomar foto lateral',
      )) {
        return;
      }
      final fotoLat = await ImagePicker().pickImage(
        source: ImageSource.camera,
        preferredCameraDevice: CameraDevice.rear,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (fotoLat == null || !mounted) return;
      try {
        final resp = await api.solicitar(
          '/logistica/${pedido['id']}/medicion-foto',
          metodo: 'POST',
          datos: {
            'fotoSuperiorBase64': base64Encode(await fotoSup.readAsBytes()),
            'fotoLateralBase64': base64Encode(await fotoLat.readAsBytes()),
            'marcadorCm': 10.0,
          },
        );
        HapticFeedback.mediumImpact();
        await cargar();
        if (mounted && resp is Map) {
          setState(
            () => mensaje =
                'Medidas calculadas por foto: ${(resp['largoM'] as num).toStringAsFixed(2)} × ${(resp['anchoM'] as num).toStringAsFixed(2)} × ${(resp['altoM'] as num).toStringAsFixed(2)} m.',
          );
        }
      } finally {
        final tmpLat = File(fotoLat.path);
        if (await tmpLat.exists()) await tmpLat.delete();
      }
    } finally {
      final tmpSup = File(fotoSup.path);
      if (await tmpSup.exists()) await tmpSup.delete();
    }
  }

  Future<void> abrirMedicionManual(Map pedido) async {
    final datos = await mostrarHojaCargo<Map<String, double>>(
      context: context,
      titulo: 'Medidas en cm · ${pedido['referencia']}',
      contenido: (ctx) => const _HojaMedicionManual(),
    );
    if (datos == null || !mounted) return;
    await ejecutar(() async {
      await api.solicitar(
        '/logistica/${pedido['id']}/medicion',
        metodo: 'POST',
        datos: {...datos, 'metodo': 'cinta_manual'},
      );
      HapticFeedback.mediumImpact();
      await cargar();
      if (mounted) {
        setState(
          () => mensaje =
              'Medidas guardadas: ${datos['largoM']!.toStringAsFixed(2)} × ${datos['anchoM']!.toStringAsFixed(2)} × ${datos['altoM']!.toStringAsFixed(2)} m.',
        );
      }
    });
  }

  Future<void> cerrarSesion() async {
    if (!await confirmar(
      'Cerrar sesión',
      'Se detendrá el tracking de tu turno y volverás a la pantalla de acceso.',
      accion: 'Salir',
      variante: VarianteBoton.peligro,
    )) {
      return;
    }
    _detenerEscuchaEventos();
    await _detenerTrackingTurno();
    await api.salir();
    if (mounted) {
      setState(() {
        usuario = null;
        verificado = false;
        inicioTurno = null;
        colaTurno = [];
        _verificadosVistos.clear();
      });
    }
  }

  Future<void> revocarRostro() async {
    if (!await confirmar(
      'Revocar referencia facial',
      'Se eliminará tu referencia facial registrada y tendrás que volver a enrolarte para entrar con rostro.',
      accion: 'Revocar',
      variante: VarianteBoton.peligro,
    )) {
      return;
    }
    await api.solicitar('/rostro/${usuario!['id']}', metodo: 'DELETE');
    if (mounted) {
      setState(() => mensaje = 'Referencia facial revocada.');
    }
  }

  String _formatoTiempoTurno() {
    if (inicioTurno == null) return '0 min';
    final d = DateTime.now().difference(inicioTurno!);
    if (d.inMinutes < 1) return 'Recién iniciado';
    if (d.inHours < 1) return '${d.inMinutes} min';
    final rem = d.inMinutes % 60;
    return '${d.inHours} h $rem min';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.cargo;
    final reducir = MediaQuery.disableAnimationsOf(context);
    final roles = (usuario?['roles'] as List?) ?? [];
    final misPedidos = usuario == null
        ? const <dynamic>[]
        : pedidos.where((p) => p['operadorId'] == usuario!['id']).toList();
    final listosParaMedir = misPedidos
        .where((p) => p['estado'] == 'Verificado')
        .length;

    return Scaffold(
      backgroundColor: t.fondo,
      body: Stack(
        children: [
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                _BarraSuperior(
                  autenticado: usuario != null,
                  ocupado: ocupado,
                  trackingActivo: trackingTurnoActivo && !operacionPausada,
                  onConfigurar: abrirConfiguracionServidor,
                  onSalir: () => ejecutar(cerrarSesion),
                ),
                if (ocupado && !verificandoRostro)
                  LinearProgressIndicator(
                    minHeight: 3,
                    color: t.primario,
                    backgroundColor: t.exitoFondo,
                  ),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: reducir ? Duration.zero : t.duracionTransicion,
                    switchInCurve: Curves.easeOutCubic,
                    child: usuario == null
                        ? ListView(
                            key: const ValueKey<String>('vista-acceso'),
                            padding: EdgeInsets.fromLTRB(
                              t.espacioMd,
                              t.espacioMd,
                              t.espacioMd,
                              t.espacioLg * 2,
                            ),
                            children: [
                              if (error != null) ...[
                                CargoAviso(
                                  texto: error!,
                                  tono: TonoPildora.error,
                                  icono: Icons.error_outline,
                                ),
                                SizedBox(height: t.espacioSm),
                              ],
                              if (mensaje != null) ...[
                                CargoAviso(
                                  texto: mensaje!,
                                  tono: TonoPildora.exito,
                                  icono: Icons.check_circle_outline,
                                ),
                                SizedBox(height: t.espacioSm),
                              ],
                              _construirAcceso(t),
                            ],
                          )
                        : RefreshIndicator(
                            key: ValueKey<String>('vista-panel-$pestana'),
                            color: t.primario,
                            onRefresh: () async {
                              if (verificado) await ejecutar(cargar);
                            },
                            child: ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: EdgeInsets.fromLTRB(
                                t.espacioMd,
                                t.espacioMd,
                                t.espacioMd,
                                108,
                              ),
                              children: [
                                if (error != null) ...[
                                  CargoAviso(
                                    texto: error!,
                                    tono: TonoPildora.error,
                                    icono: Icons.error_outline,
                                  ),
                                  SizedBox(height: t.espacioSm),
                                ],
                                if (mensaje != null) ...[
                                  CargoAviso(
                                    texto: mensaje!,
                                    tono: TonoPildora.exito,
                                    icono: Icons.check_circle_outline,
                                  ),
                                  SizedBox(height: t.espacioSm),
                                ],
                                if (operacionPausada) ...[
                                  const CargoAviso(
                                    texto:
                                        'Operación en pausa (receso): tu tracking de turno se reanudará automáticamente al volver.',
                                    tono: TonoPildora.aviso,
                                    icono: Icons.pause_circle_outline,
                                  ),
                                  SizedBox(height: t.espacioSm),
                                ],
                                if (pestana == 0)
                                  _construirPestanaPedidos(t, misPedidos)
                                else if (pestana == 1)
                                  _construirPestanaTurno(t, misPedidos)
                                else
                                  _construirPestanaPerfil(t, roles),
                              ],
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
          if (usuario != null)
            Align(
              alignment: Alignment.bottomCenter,
              child: CargoNavFlotante(
                indice: pestana,
                onSeleccionar: (i) => setState(() => pestana = i),
                items: [
                  CargoItemNav(
                    etiqueta: 'Pedidos',
                    icono: Icons.inventory_2_outlined,
                    iconoActivo: Icons.inventory_2,
                    badge: listosParaMedir,
                  ),
                  const CargoItemNav(
                    etiqueta: 'Turno',
                    icono: Icons.radar_outlined,
                    iconoActivo: Icons.radar,
                  ),
                  const CargoItemNav(
                    etiqueta: 'Perfil',
                    icono: Icons.person_outline,
                    iconoActivo: Icons.person,
                  ),
                ],
              ),
            ),
          if (verificandoRostro) const _OverlayEscaneoFacial(),
        ],
      ),
    );
  }

  Widget _construirAcceso(CargoTokens t) {
    final reducir = MediaQuery.disableAnimationsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(t.radioTarjeta),
          child: Image.asset(
            'assets/marca/hero.webp',
            height: 142,
            width: double.infinity,
            fit: BoxFit.cover,
          ),
        ),
        SizedBox(height: t.espacioMd),
        Text(
          'Acceso de trabajador',
          style: TextStyle(
            color: t.tinta,
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
          ),
        ),
        SizedBox(height: t.espacioXs),
        Text(
          'Identifícate para iniciar tu turno, activar el mapa de actividad y medir cajas.',
          style: TextStyle(color: t.tintaSuave, fontSize: 14, height: 1.45),
        ),
        SizedBox(height: t.espacioMd),
        CargoTarjeta(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CargoSegmento(
                seleccionadoIzquierda: modoFacial,
                izquierdaKey: const ValueKey<String>('modo-rostro'),
                izquierdaEtiqueta: 'Con rostro',
                izquierdaIcono: Icons.face_retouching_natural,
                derechaKey: const ValueKey<String>('modo-clave'),
                derechaEtiqueta: 'Correo y clave',
                derechaIcono: Icons.lock_outline,
                habilitado: !ocupado,
                onCambiar: (esRostro) => setState(() {
                  modoFacial = esRostro;
                  error = null;
                }),
              ),
              AnimatedSize(
                duration: reducir ? Duration.zero : t.duracionTransicion,
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: modoFacial
                    ? Padding(
                        padding: EdgeInsets.only(top: t.espacioMd),
                        child: Container(
                          padding: EdgeInsets.all(t.espacioSm + 2),
                          decoration: BoxDecoration(
                            color: t.superficieSuave,
                            borderRadius: BorderRadius.circular(t.radioControl),
                            border: Border.all(color: t.borde),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Identificación facial automática',
                                style: TextStyle(
                                  color: t.tinta,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              SizedBox(height: t.espacioXs),
                              const _PasoGuiaFacial(
                                icono: Icons.auto_awesome_outlined,
                                texto: 'Sin escribir correo: te reconocemos por tu rostro',
                              ),
                              SizedBox(height: t.espacioXs),
                              const _PasoGuiaFacial(
                                icono: Icons.wb_sunny_outlined,
                                texto: 'Buena iluminación frontal y rostro centrado',
                              ),
                              SizedBox(height: t.espacioXs),
                              const _PasoGuiaFacial(
                                icono: Icons.person_outline,
                                texto: 'Solo tú en cámara · la foto no se guarda',
                              ),
                            ],
                          ),
                        ),
                      )
                    : Padding(
                        padding: EdgeInsets.only(top: t.espacioMd),
                        child: Column(
                          children: [
                            TextField(
                              key: const ValueKey<String>('campo-correo'),
                              controller: correo,
                              keyboardType: TextInputType.emailAddress,
                              decoration: const InputDecoration(
                                labelText: 'Correo electrónico',
                                hintText: 'usuario@cargoproof.local',
                              ),
                            ),
                            SizedBox(height: t.espacioSm + 2),
                            TextField(
                              key: const ValueKey<String>('campo-clave'),
                              controller: clave,
                              obscureText: ocultarClave,
                              decoration: InputDecoration(
                                labelText: 'Contraseña',
                                suffixIcon: CargoPulsable(
                                  etiquetaSemantica: ocultarClave
                                      ? 'Mostrar contraseña'
                                      : 'Ocultar contraseña',
                                  onPressed: () => setState(
                                    () => ocultarClave = !ocultarClave,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Icon(
                                      ocultarClave
                                          ? Icons.visibility_outlined
                                          : Icons.visibility_off_outlined,
                                      size: 20,
                                      color: t.tintaSuave,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
              SizedBox(height: t.espacioMd),
              CargoBoton(
                key: const ValueKey<String>('boton-iniciar-sesion'),
                etiqueta: modoFacial
                    ? 'Verificar rostro e ingresar'
                    : 'Iniciar sesión',
                icono: modoFacial ? Icons.camera_front_outlined : Icons.login,
                expandir: true,
                onPressed: ocupado
                    ? null
                    : () => ejecutar(modoFacial ? entrarConRostro : entrar),
              ),
            ],
          ),
        ),
        SizedBox(height: t.espacioSm + 2),
        CargoBoton(
          key: const ValueKey<String>('boton-crear-cuenta'),
          etiqueta: 'Crear cuenta con rostro',
          icono: Icons.person_add_alt_1_outlined,
          variante: VarianteBoton.secundario,
          expandir: true,
          onPressed: ocupado ? null : abrirRegistroTrabajador,
        ),
      ],
    );
  }

  Widget _construirPestanaPedidos(CargoTokens t, List<dynamic> misPedidos) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Mis pedidos (${misPedidos.length})',
                      style: TextStyle(
                        color: t.tinta,
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                    Text(
                      'Desliza hacia abajo para actualizar.',
                      style: TextStyle(color: t.tintaSuave, fontSize: 13),
                    ),
                  ],
                ),
              ),
              CargoBoton(
                key: const ValueKey<String>('boton-actualizar'),
                etiqueta: 'Actualizar',
                variante: VarianteBoton.secundario,
                icono: Icons.refresh,
                onPressed: ocupado ? null : () => ejecutar(cargar),
              ),
            ],
          ),
          SizedBox(height: t.espacioMd),
          if (misPedidos.isEmpty)
            CargoTarjeta(
              child: Column(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(t.radioControl),
                    child: Image.asset(
                      'assets/marca/vacio.webp',
                      width: 88,
                      height: 88,
                      fit: BoxFit.cover,
                    ),
                  ),
                  SizedBox(height: t.espacioSm),
                  Text(
                    'Aún no tienes pedidos asignados',
                    style: TextStyle(
                      color: t.tinta,
                      fontWeight: FontWeight.w700,
                      fontSize: 15.5,
                    ),
                  ),
                  SizedBox(height: t.espacioXs),
                  Text(
                    'Cuando se verifique un pedido asignado a tu cuenta en la estación de cámara, aparecerá aquí listo para medir la caja.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: t.tintaSuave,
                      fontSize: 13.5,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            )
          else
            ...misPedidos.map((p) => _construirTarjetaPedido(t, p as Map)),
        ],
      );

  Widget _construirPestanaTurno(CargoTokens t, List<dynamic> misPedidos) {
    final medidos = misPedidos.where((p) => p['estado'] == 'Medido').length;
    final verificados = misPedidos
        .where((p) => ['Verificado', 'Medido'].contains(p['estado']))
        .length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CargoTarjeta(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CargoPulsoVivo(
                    activo: trackingTurnoActivo && !operacionPausada,
                  ),
                  SizedBox(width: t.espacioSm),
                  Expanded(
                    child: Text(
                      operacionPausada
                          ? 'Turno en pausa (receso)'
                          : trackingTurnoActivo
                              ? 'Tracking de turno en vivo'
                              : 'Ubicación inactiva',
                      style: TextStyle(
                        color: t.tinta,
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  CargoPildora(
                    texto: operacionPausada
                        ? 'Pausado'
                        : trackingTurnoActivo
                            ? 'Activo'
                            : 'Sin GPS',
                    tono: operacionPausada
                        ? TonoPildora.aviso
                        : trackingTurnoActivo
                            ? TonoPildora.exito
                            : TonoPildora.neutro,
                  ),
                ],
              ),
              SizedBox(height: t.espacioSm),
              Text(
                'Tu desplazamiento y permanencia se envían cada 8 segundos al mapa de calor del panel de administración.',
                style: TextStyle(
                  color: t.tintaSuave,
                  fontSize: 13.5,
                  height: 1.45,
                ),
              ),
              SizedBox(height: t.espacioMd),
              Row(
                children: [
                  Expanded(
                    child: _MetricaTurno(
                      etiqueta: 'Tiempo en turno',
                      valor: _formatoTiempoTurno(),
                    ),
                  ),
                  SizedBox(width: t.espacioSm),
                  Expanded(
                    child: _MetricaTurno(
                      etiqueta: 'Cajas medidas',
                      valor: '$medidos / $verificados',
                    ),
                  ),
                ],
              ),
              SizedBox(height: t.espacioSm),
              Row(
                children: [
                  Expanded(
                    child: _MetricaTurno(
                      etiqueta: 'Puntos enviados',
                      valor: '$puntosEnviados',
                    ),
                  ),
                  SizedBox(width: t.espacioSm),
                  Expanded(
                    child: _MetricaTurno(
                      etiqueta: 'En cola local',
                      valor: '${colaTurno.length}',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _construirPestanaPerfil(CargoTokens t, List roles) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      CargoTarjeta(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: t.exitoFondo,
                    borderRadius: BorderRadius.circular(t.radioControl + 2),
                  ),
                  alignment: Alignment.center,
                  child: Icon(Icons.person, color: t.primario, size: 26),
                ),
                SizedBox(width: t.espacioSm + 2),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${usuario!['nombre']}',
                        style: TextStyle(
                          color: t.tinta,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        roles.join(' · '),
                        style: TextStyle(color: t.tintaSuave, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                CargoPildora(
                  texto: metodoAcceso ?? 'Sesión activa',
                  tono: TonoPildora.exito,
                ),
              ],
            ),
            SizedBox(height: t.espacioMd),
            CargoBoton(
              key: const ValueKey<String>('boton-enrolar-rostro'),
              etiqueta: 'Actualizar mi referencia facial',
              variante: VarianteBoton.suave,
              icono: Icons.face_outlined,
              expandir: true,
              onPressed: ocupado ? null : () => ejecutar(enrolarRostroAdmin),
            ),
            SizedBox(height: t.espacioSm),
            CargoBoton(
              etiqueta: 'Configurar servidor API',
              variante: VarianteBoton.secundario,
              icono: Icons.dns_outlined,
              expandir: true,
              onPressed: ocupado ? null : abrirConfiguracionServidor,
            ),
            SizedBox(height: t.espacioSm),
            CargoBoton(
              etiqueta: 'Revocar mi referencia facial',
              variante: VarianteBoton.peligro,
              icono: Icons.delete_outline,
              expandir: true,
              onPressed: ocupado ? null : () => ejecutar(revocarRostro),
            ),
            SizedBox(height: t.espacioSm),
            CargoBoton(
              etiqueta: 'Cerrar sesión',
              variante: VarianteBoton.secundario,
              icono: Icons.logout,
              expandir: true,
              onPressed: ocupado ? null : () => ejecutar(cerrarSesion),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _construirTarjetaPedido(CargoTokens t, Map p) {
    final op = operaciones.where((o) => o['id'] == p['id']).firstOrNull;
    final puedeMedir =
        p['operadorId'] == usuario!['id'] &&
        ['Verificado', 'Medido'].contains(p['estado']);
    final estadoStr = p['estado']?.toString() ?? '';

    return Padding(
      padding: EdgeInsets.only(bottom: t.espacioSm + 2),
      child: CargoTarjeta(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${p['referencia']}',
                    style: TextStyle(
                      color: t.tinta,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                CargoPildora(
                  texto: _estadosLegibles[estadoStr] ?? estadoStr,
                  tono: _tonoEstado(estadoStr),
                ),
              ],
            ),
            SizedBox(height: t.espacioXs),
            Text(
              '${p['destinatario']}',
              style: TextStyle(color: t.tintaSuave, fontSize: 14),
            ),
            SizedBox(height: t.espacioSm + 2),
            CargoProgresoPedido(estado: estadoStr),
            if (op?['largoM'] != null) ...[
              SizedBox(height: t.espacioSm),
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: t.espacioSm,
                  vertical: t.espacioXs + 2,
                ),
                decoration: BoxDecoration(
                  color: t.superficieSuave,
                  borderRadius: BorderRadius.circular(t.radioControl),
                ),
                child: Row(
                  children: [
                    Icon(Icons.straighten, size: 16, color: t.primario),
                    SizedBox(width: t.espacioXs + 2),
                    Expanded(
                      child: Text(
                        '${(op['largoM'] as num).toStringAsFixed(2)} × ${(op['anchoM'] as num).toStringAsFixed(2)} × ${(op['altoM'] as num).toStringAsFixed(2)} m · ${op['metodoMedicion'] == 'arcore_depth' ? 'ARCore Depth' : op['metodoMedicion'] == 'foto_aruco' ? 'Foto ArUco' : 'Manual'}',
                        style: TextStyle(
                          color: t.tinta,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (puedeMedir) ...[
              SizedBox(height: t.espacioSm + 2),
              CargoBoton(
                etiqueta: op?['largoM'] != null
                    ? 'Volver a medir caja'
                    : soportaArcore
                        ? 'Medir caja (ARCore / Alternativas)'
                        : 'Medir caja (Foto ArUco / Manual)',
                icono: Icons.straighten,
                expandir: true,
                onPressed: ocupado ? null : () => abrirOpcionesMedicion(p),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _HojaRegistroTrabajador extends StatefulWidget {
  const _HojaRegistroTrabajador();

  @override
  State<_HojaRegistroTrabajador> createState() =>
      _HojaRegistroTrabajadorState();
}

class _HojaRegistroTrabajadorState extends State<_HojaRegistroTrabajador> {
  final nombreCtrl = TextEditingController();
  final correoCtrl = TextEditingController();
  final claveCtrl = TextEditingController();
  bool ocultar = true;
  bool acepta = true;
  String? errorLocal;

  @override
  void dispose() {
    nombreCtrl.dispose();
    correoCtrl.dispose();
    claveCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.cargo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Registra tus datos y captura tu rostro con validación local. Al finalizar volverás al login para iniciar sesión.',
          style: TextStyle(color: t.tintaSuave, fontSize: 13.5, height: 1.4),
        ),
        if (errorLocal != null) ...[
          SizedBox(height: t.espacioSm),
          CargoAviso(
            texto: errorLocal!,
            tono: TonoPildora.error,
            icono: Icons.error_outline,
          ),
        ],
        SizedBox(height: t.espacioMd),
        TextField(
          controller: nombreCtrl,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Nombre completo',
            hintText: 'Ej. Carlos Mendoza',
          ),
        ),
        SizedBox(height: t.espacioSm + 2),
        TextField(
          controller: correoCtrl,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(
            labelText: 'Correo electrónico',
            hintText: 'carlos@cargoproof.local',
          ),
        ),
        SizedBox(height: t.espacioSm + 2),
        TextField(
          controller: claveCtrl,
          obscureText: ocultar,
          decoration: InputDecoration(
            labelText: 'Contraseña (mín. 12 caracteres)',
            helperText: 'Incluye mayúscula, minúscula, número y símbolo',
            suffixIcon: CargoPulsable(
              etiquetaSemantica:
                  ocultar ? 'Mostrar contraseña' : 'Ocultar contraseña',
              onPressed: () => setState(() => ocultar = !ocultar),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Icon(
                  ocultar
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 20,
                  color: t.tintaSuave,
                ),
              ),
            ),
          ),
        ),
        SizedBox(height: t.espacioSm),
        Row(
          children: [
            Switch.adaptive(
              value: acepta,
              activeTrackColor: t.primario,
              onChanged: (v) => setState(() => acepta = v),
            ),
            SizedBox(width: t.espacioXs),
            Expanded(
              child: Text(
                'Autorizo extraer mi referencia facial cifrada (la foto no se guarda).',
                style: TextStyle(color: t.tintaSuave, fontSize: 12.5),
              ),
            ),
          ],
        ),
        SizedBox(height: t.espacioMd),
        CargoBoton(
          etiqueta: 'Tomar foto de rostro y registrarme',
          icono: Icons.camera_front_outlined,
          expandir: true,
          onPressed: () {
            final nombre = nombreCtrl.text.trim();
            final mail = correoCtrl.text.trim();
            final pass = claveCtrl.text;
            if (nombre.length < 2) {
              setState(() => errorLocal = 'Ingresa tu nombre completo.');
              return;
            }
            if (!mail.contains('@') || !mail.contains('.')) {
              setState(() => errorLocal = 'Ingresa un correo válido.');
              return;
            }
            if (pass.length < 12) {
              setState(
                () => errorLocal =
                    'La contraseña debe tener al menos 12 caracteres (mayúscula, minúscula, número y símbolo).',
              );
              return;
            }
            if (!acepta) {
              setState(
                () => errorLocal =
                    'Debes autorizar el uso biométrico para continuar.',
              );
              return;
            }
            FocusScope.of(context).unfocus();
            Navigator.pop(context, {
              'nombre': nombre,
              'correo': mail,
              'clave': pass,
            });
          },
        ),
      ],
    );
  }
}

class _HojaMedicionManual extends StatefulWidget {
  const _HojaMedicionManual();

  @override
  State<_HojaMedicionManual> createState() => _HojaMedicionManualState();
}

class _HojaMedicionManualState extends State<_HojaMedicionManual> {
  final largoCtrl = TextEditingController();
  final anchoCtrl = TextEditingController();
  final altoCtrl = TextEditingController();
  String? errorLocal;

  @override
  void dispose() {
    largoCtrl.dispose();
    anchoCtrl.dispose();
    altoCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.cargo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Elige una caja estándar o escribe las dimensiones con cinta métrica:',
          style: TextStyle(color: t.tintaSuave, fontSize: 13.5, height: 1.4),
        ),
        if (errorLocal != null) ...[
          SizedBox(height: t.espacioSm),
          CargoAviso(
            texto: errorLocal!,
            tono: TonoPildora.error,
            icono: Icons.error_outline,
          ),
        ],
        SizedBox(height: t.espacioSm),
        Wrap(
          spacing: t.espacioXs,
          runSpacing: t.espacioXs,
          children: [
            ('Chica 25×20×15', 25.0, 20.0, 15.0),
            ('Mediana 40×30×25', 40.0, 30.0, 25.0),
            ('Grande 60×40×35', 60.0, 40.0, 35.0),
          ].map((preset) {
            return CargoBoton(
              etiqueta: preset.$1,
              variante: VarianteBoton.suave,
              onPressed: () {
                largoCtrl.text = preset.$2.toStringAsFixed(0);
                anchoCtrl.text = preset.$3.toStringAsFixed(0);
                altoCtrl.text = preset.$4.toStringAsFixed(0);
              },
            );
          }).toList(),
        ),
        SizedBox(height: t.espacioMd),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: largoCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Largo (cm)'),
              ),
            ),
            SizedBox(width: t.espacioXs),
            Expanded(
              child: TextField(
                controller: anchoCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Ancho (cm)'),
              ),
            ),
            SizedBox(width: t.espacioXs),
            Expanded(
              child: TextField(
                controller: altoCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Alto (cm)'),
              ),
            ),
          ],
        ),
        SizedBox(height: t.espacioMd),
        CargoBoton(
          etiqueta: 'Guardar medidas',
          expandir: true,
          onPressed: () {
            final l = double.tryParse(largoCtrl.text.replaceAll(',', '.'));
            final a = double.tryParse(anchoCtrl.text.replaceAll(',', '.'));
            final h = double.tryParse(altoCtrl.text.replaceAll(',', '.'));
            if (l == null ||
                a == null ||
                h == null ||
                l < 1 ||
                a < 1 ||
                h < 1 ||
                l > 1000 ||
                a > 1000 ||
                h > 1000) {
              HapticFeedback.vibrate();
              setState(
                () => errorLocal = 'Ingresa medidas válidas en centímetros.',
              );
              return;
            }
            FocusScope.of(context).unfocus();
            Navigator.pop(context, {
              'largoM': l / 100.0,
              'anchoM': a / 100.0,
              'altoM': h / 100.0,
            });
          },
        ),
      ],
    );
  }
}

class _MetricaTurno extends StatelessWidget {
  const _MetricaTurno({required this.etiqueta, required this.valor});

  final String etiqueta;
  final String valor;

  @override
  Widget build(BuildContext context) {
    final t = context.cargo;
    return Container(
      padding: EdgeInsets.all(t.espacioSm + 2),
      decoration: BoxDecoration(
        color: t.superficieSuave,
        borderRadius: BorderRadius.circular(t.radioControl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            etiqueta,
            style: TextStyle(
              color: t.tintaSuave,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
          SizedBox(height: t.espacioXs),
          Text(
            valor,
            style: TextStyle(
              color: t.tinta,
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _OverlayEscaneoFacial extends StatefulWidget {
  const _OverlayEscaneoFacial();

  @override
  State<_OverlayEscaneoFacial> createState() => _OverlayEscaneoFacialState();
}

class _OverlayEscaneoFacialState extends State<_OverlayEscaneoFacial>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.cargo;
    return Positioned.fill(
      child: ColoredBox(
        color: t.veloModal,
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(t.espacioLg),
            child: CargoTarjeta(
              relleno: EdgeInsets.all(t.espacioLg),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 112,
                    height: 136,
                    child: AnimatedBuilder(
                      animation: _ctrl,
                      builder: (_, _) => Stack(
                        alignment: Alignment.center,
                        children: [
                          Container(
                            width: 108,
                            height: 132,
                            decoration: BoxDecoration(
                              color: t.exitoFondo,
                              borderRadius: BorderRadius.circular(56),
                              border: Border.all(
                                color: t.primario,
                                width: 2.5,
                              ),
                            ),
                            child: Icon(
                              Icons.face_retouching_natural,
                              size: 52,
                              color: t.primario,
                            ),
                          ),
                          Positioned(
                            top: 16 + _ctrl.value * 96,
                            left: 14,
                            right: 14,
                            child: Container(
                              height: 3,
                              decoration: BoxDecoration(
                                color: t.acentoVivo,
                                borderRadius: BorderRadius.circular(
                                  t.radioPildora,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(height: t.espacioMd),
                  Text(
                    'Verificando tu rostro…',
                    style: TextStyle(
                      color: t.tinta,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: t.espacioXs),
                  Text(
                    'Validando encuadre, iluminación e identidad biométrica.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: t.tintaSuave,
                      fontSize: 13.5,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PasoGuiaFacial extends StatelessWidget {
  const _PasoGuiaFacial({required this.icono, required this.texto});

  final IconData icono;
  final String texto;

  @override
  Widget build(BuildContext context) {
    final t = context.cargo;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icono, size: 16, color: t.primario),
        SizedBox(width: t.espacioXs + 2),
        Expanded(
          child: Text(
            texto,
            style: TextStyle(color: t.tintaSuave, fontSize: 12.8, height: 1.35),
          ),
        ),
      ],
    );
  }
}

class _BarraSuperior extends StatelessWidget {
  const _BarraSuperior({
    required this.autenticado,
    required this.ocupado,
    required this.trackingActivo,
    required this.onConfigurar,
    required this.onSalir,
  });

  final bool autenticado;
  final bool ocupado;
  final bool trackingActivo;
  final VoidCallback onConfigurar;
  final VoidCallback onSalir;

  @override
  Widget build(BuildContext context) {
    final t = context.cargo;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: t.espacioMd,
        vertical: t.espacioSm + 2,
      ),
      decoration: BoxDecoration(color: t.marcaProfunda),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(7),
            child: Image.asset(
              'assets/marca/logo.png',
              width: 28,
              height: 28,
              fit: BoxFit.cover,
            ),
          ),
          SizedBox(width: t.espacioSm),
          Expanded(
            child: Text(
              'Kubiva',
              style: TextStyle(
                color: t.primarioTexto,
                fontSize: 18,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
            ),
          ),
          if (autenticado && trackingActivo) ...[
            const CargoPulsoVivo(activo: true),
            SizedBox(width: t.espacioXs),
          ],
          if (!autenticado)
            CargoPulsable(
              key: const ValueKey<String>('boton-config-servidor'),
              etiquetaSemantica: 'Configurar servidor',
              habilitado: !ocupado,
              onPressed: onConfigurar,
              child: Container(
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                alignment: Alignment.center,
                child: Icon(
                  Icons.tune_outlined,
                  color: t.primarioTexto,
                  size: 20,
                ),
              ),
            )
          else
            CargoPulsable(
              key: const ValueKey<String>('boton-cerrar-sesion'),
              etiquetaSemantica: 'Cerrar sesión',
              habilitado: !ocupado,
              onPressed: onSalir,
              child: Container(
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                alignment: Alignment.center,
                child: Icon(Icons.logout, color: t.primarioTexto, size: 20),
              ),
            ),
        ],
      ),
    );
  }
}
