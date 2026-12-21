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
  'PreparadoParaDespacho': 'Listo para despacho',
  'EnDistribucion': 'En distribución',
  'Entregado': 'Entregado',
  'Incidencia': 'Incidencia',
};

TonoPildora _tonoEstado(String? estado) => switch (estado) {
  'Incidencia' => TonoPildora.error,
  'Creado' || 'EnPreparacion' => TonoPildora.aviso,
  'PreparadoParaDespacho' || 'EnDistribucion' => TonoPildora.info,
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
  bool ocupado = false,
      verificado = false,
      ocultarClave = true,
      modoFacial = true,
      operacionPausada = false,
      trackingTurnoActivo = false;
  String? error, mensaje, seguimiento, metodoAcceso;
  StreamSubscription<Position>? gps;
  StreamSubscription<Position>? gpsTurno;
  StreamSubscription<Map<String, dynamic>>? suscripcionEventos;
  http.Client? clienteEventos;
  File? archivoCola;
  List<Map<String, dynamic>> cola = [];
  List<Map<String, dynamic>> colaTurno = [];
  Future<void> trabajoGps = Future.value();
  Timer? reintento;
  bool sincronizando = false, avisandoMedicion = false;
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
    reintento = Timer.periodic(const Duration(seconds: 10), (_) {
      if (verificado) {
        sincronizar().catchError((Object e) {
          if (mounted) setState(() => error = 'GPS pendiente: $e');
        });
        _enviarColaTurno();
      }
    });
  }

  @override
  void dispose() {
    gps?.cancel();
    gpsTurno?.cancel();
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
      if (mounted) {
        setState(() => error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => ocupado = false);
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
    archivoCola = File('${dir.path}/gps-$nombre.json');
    cola = await archivoCola!.exists()
        ? (jsonDecode(await archivoCola!.readAsString()) as List)
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
        : [];
    if (mounted) {
      setState(() {
        usuario = yo;
        verificado = true;
        metodoAcceso = metodo;
        pedidos = [];
        operaciones = [];
      });
    }
    clave.clear();
    await cargar();
    await sincronizar();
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
    suscripcionEventos = api.escucharEventos(cliente).listen(
      (ev) async {
        final tipo = ev['tipo']?.toString();
        if (tipo == 'conectado' || tipo == 'pausa_actualizada') {
          if (ev['pausado'] is bool && mounted) {
            setState(() => operacionPausada = ev['pausado'] as bool);
          }
        } else if (tipo == 'pedido_verificado') {
          if (ev['operadorId'] == usuario?['id']) {
            await cargar(detectarNuevosVerificados: true);
          }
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
      gpsTurno =
          Geolocator.getPositionStream(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              distanceFilter: 2,
            ),
          ).listen((p) {
            if (operacionPausada || !verificado) return;
            colaTurno.add({
              'id': const Uuid().v4(),
              'latitud': p.latitude,
              'longitud': p.longitude,
              'precisionM': p.accuracy,
              'instanteUtc': p.timestamp.toUtc().toIso8601String(),
            });
            if (colaTurno.length >= 3) unawaited(_enviarColaTurno());
          });
    } catch (_) {
      // No bloquear el acceso si el dispositivo no tiene GPS disponible.
    }
  }

  Future<void> _enviarColaTurno() async {
    if (colaTurno.isEmpty || !verificado || operacionPausada) return;
    final lote = colaTurno.take(100).toList();
    try {
      await api.solicitar('/logistica/tracking', metodo: 'POST', datos: lote);
      colaTurno.removeRange(0, lote.length);
    } catch (_) {}
  }

  Future<void> entrar() async {
    final email = correo.text.trim();
    if (email.isEmpty || clave.text.isEmpty) {
      throw Exception('Ingresa tu correo y contraseña.');
    }
    await api.entrar(origen.text, email, clave.text);
    await _completarIngreso('Correo y clave');
  }

  Future<void> entrarConRostro() async {
    final email = correo.text.trim();
    if (email.isEmpty) {
      throw Exception('Ingresa tu correo para identificarte con rostro.');
    }
    if (!await confirmar(
      'Ingresar con reconocimiento facial',
      'Se tomará una fotografía con la cámara frontal para verificar tu identidad en el servidor local. La foto no se guarda. ¿Continuar?',
    )) {
      return;
    }
    final foto = await ImagePicker().pickImage(
      source: ImageSource.camera,
      preferredCameraDevice: CameraDevice.front,
      maxWidth: 1000,
      maxHeight: 1000,
      imageQuality: 85,
    );
    if (foto == null) return;
    try {
      await api.entrarConRostro(
        origen.text,
        email,
        base64Encode(await foto.readAsBytes()),
      );
      await _completarIngreso('Rostro verificado');
    } finally {
      final temporal = File(foto.path);
      if (await temporal.exists()) await temporal.delete();
    }
  }

  Future<void> enrolarRostroAdmin() async {
    if (!await confirmar(
      'Enrolamiento facial presencial',
      'La foto se procesa en tu PC y se elimina del celular. La referencia cifrada dura hasta 90 días o revocación. ¿Aceptas?',
    )) {
      return;
    }
    final foto = await ImagePicker().pickImage(
      source: ImageSource.camera,
      preferredCameraDevice: CameraDevice.front,
      maxWidth: 1000,
      maxHeight: 1000,
      imageQuality: 85,
    );
    if (foto == null) return;
    try {
      await api.solicitar(
        '/rostro/enrolar/${usuario!['id']}',
        metodo: 'POST',
        datos: {
          'fotoBase64': base64Encode(await foto.readAsBytes()),
          'consentimiento': true,
        },
      );
      if (mounted) {
        setState(
          () => mensaje =
              'Referencia facial actualizada. Ya puedes iniciar sesión con rostro.',
        );
      }
    } finally {
      final temporal = File(foto.path);
      if (await temporal.exists()) await temporal.delete();
    }
  }

  Future<bool> confirmar(String titulo, String texto) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) {
          final t = context.cargo;
          return AlertDialog(
            title: Text(
              titulo,
              style: TextStyle(color: t.tinta, fontWeight: FontWeight.w700),
            ),
            content: Text(texto, style: TextStyle(color: t.tintaSuave)),
            actions: [
              CargoBoton(
                etiqueta: 'Cancelar',
                variante: VarianteBoton.secundario,
                onPressed: () => Navigator.pop(context, false),
              ),
              CargoBoton(
                etiqueta: 'Confirmar',
                onPressed: () => Navigator.pop(context, true),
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
        seguimiento == null &&
        !operacionPausada) {
      avisandoMedicion = true;
      try {
        final abrir = await confirmar(
          'Pedido ${recienVerificado['referencia']} verificado',
          'La inspección en la PC terminó con éxito. ¿Deseas abrir la cámara ARCore ahora para medir la caja?',
        );
        if (abrir && mounted) {
          await ejecutar(() => medir(recienVerificado!));
        }
      } finally {
        avisandoMedicion = false;
      }
    }
  }

  Future<void> _detenerTrackingTurno() async {
    await gpsTurno?.cancel();
    gpsTurno = null;
    colaTurno.clear();
    if (mounted) setState(() => trackingTurnoActivo = false);
  }

  Future<void> medir(Map pedido) async {
    if (seguimiento != null) throw Exception('Detén GPS antes de medir.');
    final medida = await nativo.invokeMapMethod<String, dynamic>('medir');
    if (medida == null || !mounted) return;
    await api.solicitar(
      '/logistica/${pedido['id']}/medicion',
      metodo: 'POST',
      datos: {...medida, 'metodo': 'arcore_depth'},
    );
    await cargar();
    if (mounted) {
      setState(
        () => mensaje =
            'Medida guardada automáticamente: ${(medida['largoM'] as num).toStringAsFixed(2)} × ${(medida['anchoM'] as num).toStringAsFixed(2)} × ${(medida['altoM'] as num).toStringAsFixed(2)} m.',
      );
    }
  }

  void encolarTrabajo(Future<void> Function() accion) {
    trabajoGps = trabajoGps.then((_) => accion()).catchError((Object e) {
      if (mounted) setState(() => error = 'GPS pendiente de sincronizar: $e');
    });
  }

  Future<void> guardarCola() async {
    final temporal = File('${archivoCola!.path}.tmp');
    await temporal.writeAsString(jsonEncode(cola), flush: true);
    await temporal.rename(archivoCola!.path);
    if (mounted) setState(() {});
  }

  Future<void> sincronizar() async {
    if (!verificado || sincronizando) return;
    sincronizando = true;
    try {
      await trabajoGps;
      while (cola.isNotEmpty) {
        final id = cola.first['pedidoId'];
        final lote = cola.where((p) => p['pedidoId'] == id).take(100).toList();
        await api.solicitar(
          '/logistica/$id/posiciones',
          metodo: 'POST',
          datos: lote
              .map(
                (p) => {
                  for (final e in p.entries)
                    if (e.key != 'pedidoId') e.key: e.value,
                },
              )
              .toList(),
        );
        final ids = lote.map((p) => p['id']).toSet();
        trabajoGps = trabajoGps.then((_) async {
          cola.removeWhere((p) => ids.contains(p['id']));
          await guardarCola();
        });
        await trabajoGps;
      }
    } finally {
      sincronizando = false;
    }
  }

  Future<void> iniciarGps(String id) async {
    if (seguimiento != null) {
      throw Exception('Detén el envío actual antes de cambiar.');
    }
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw Exception('Activa la ubicación.');
    }
    var permiso = await Geolocator.checkPermission();
    if (permiso == LocationPermission.denied) {
      permiso = await Geolocator.requestPermission();
    }
    if (permiso == LocationPermission.denied ||
        permiso == LocationPermission.deniedForever) {
      throw Exception('Se requiere permiso de ubicación.');
    }
    if (mounted) setState(() => seguimiento = id);
    gps =
        Geolocator.getPositionStream(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: 5,
          ),
        ).listen(
          (p) => encolarTrabajo(() async {
            if (operacionPausada) return;
            cola.add({
              'id': const Uuid().v4(),
              'pedidoId': id,
              'latitud': p.latitude,
              'longitud': p.longitude,
              'precisionM': p.accuracy,
              'instanteUtc': p.timestamp.toUtc().toIso8601String(),
            });
            await guardarCola();
          }),
          onError: (Object e) {
            if (mounted) setState(() => error = 'Ubicación: $e');
          },
        );
  }

  Future<void> detenerGps() async {
    await gps?.cancel();
    gps = null;
    if (mounted) setState(() => seguimiento = null);
    await trabajoGps;
  }

  Future<void> finalizar(Map pedido, bool incidencia) async {
    String motivo = '';
    if (incidencia) {
      final texto = TextEditingController();
      if (!mounted) return;
      final aceptar = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Reportar incidencia'),
          content: TextField(
            controller: texto,
            maxLength: 1000,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Motivo obligatorio',
              hintText: 'Describe qué ocurrió con el envío',
            ),
          ),
          actions: [
            CargoBoton(
              etiqueta: 'Cancelar',
              variante: VarianteBoton.secundario,
              onPressed: () => Navigator.pop(context, false),
            ),
            CargoBoton(
              etiqueta: 'Guardar',
              onPressed: () => Navigator.pop(context, true),
            ),
          ],
        ),
      );
      motivo = texto.text.trim();
      texto.dispose();
      if (aceptar != true) return;
      if (motivo.isEmpty) throw Exception('Describe la incidencia.');
    } else if (!await confirmar(
      'Confirmar entrega',
      '¿El destinatario recibió el paquete? Quedará registrado a tu nombre.',
    )) {
      return;
    }
    await detenerGps();
    await trabajoGps;
    if (sincronizando) {
      throw Exception('Espera a que termine la sincronización en curso.');
    }
    await sincronizar();
    if (cola.isNotEmpty) {
      throw Exception('Sincroniza las posiciones antes de finalizar.');
    }
    await api.solicitar(
      '/logistica/${pedido['id']}/finalizar',
      metodo: 'POST',
      datos: {
        'resultado': incidencia ? 'incidencia' : 'entregado',
        'motivo': motivo,
      },
    );
    await cargar();
  }

  Future<void> cerrarSesion() async {
    if (!await confirmar(
      'Cerrar sesión',
      'Se detendrá el seguimiento GPS activo y volverás a la pantalla de acceso.',
    )) {
      return;
    }
    _detenerEscuchaEventos();
    await _detenerTrackingTurno();
    await detenerGps();
    if (sincronizando) {
      throw Exception('Espera a que termine la sincronización antes de salir.');
    }
    await api.salir();
    if (mounted) {
      setState(() {
        usuario = null;
        verificado = false;
        cola = [];
        _verificadosVistos.clear();
      });
    }
  }

  Future<void> revocarRostro() async {
    if (!await confirmar(
      'Revocar referencia facial',
      'Se eliminará tu referencia facial registrada y tendrás que volver a enrolarte para entrar con rostro.',
    )) {
      return;
    }
    await api.solicitar('/rostro/${usuario!['id']}', metodo: 'DELETE');
    if (mounted) {
      setState(() => mensaje = 'Referencia facial revocada.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.cargo;
    final roles = (usuario?['roles'] as List?) ?? [];
    final misPedidos = usuario == null
        ? const <dynamic>[]
        : pedidos
              .where(
                (p) =>
                    p['operadorId'] == usuario!['id'] ||
                    operaciones.any(
                      (o) =>
                          o['id'] == p['id'] &&
                          o['repartidorId'] == usuario!['id'],
                    ),
              )
              .toList();

    return Scaffold(
      backgroundColor: t.fondo,
      body: SafeArea(
        child: Column(
          children: [
            _BarraSuperior(
              autenticado: usuario != null,
              ocupado: ocupado,
              onSalir: () => ejecutar(cerrarSesion),
            ),
            if (ocupado)
              LinearProgressIndicator(
                minHeight: 3,
                color: t.primario,
                backgroundColor: t.exitoFondo,
              ),
            Expanded(
              child: RefreshIndicator(
                color: t.primario,
                onRefresh: () async {
                  if (verificado) await ejecutar(cargar);
                },
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.all(t.espacioMd),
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
                    if (usuario == null)
                      _construirAcceso(t)
                    else
                      _construirPanelOperativo(t, roles, misPedidos),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _construirAcceso(CargoTokens t) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SizedBox(height: t.espacioSm),
      ClipRRect(
        borderRadius: BorderRadius.circular(t.radioTarjeta),
        child: Image.asset(
          'assets/marca/hero.webp',
          height: 150,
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
        'Conecta PC y celular en la misma red (o usa cable USB con 127.0.0.1:5050).',
        style: TextStyle(color: t.tintaSuave, fontSize: 14, height: 1.45),
      ),
      SizedBox(height: t.espacioMd),
      CargoTarjeta(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: CargoBoton(
                    key: const ValueKey<String>('modo-rostro'),
                    etiqueta: 'Con rostro',
                    icono: Icons.face_retouching_natural,
                    variante: modoFacial
                        ? VarianteBoton.primario
                        : VarianteBoton.suave,
                    onPressed: ocupado
                        ? null
                        : () => setState(() {
                              modoFacial = true;
                              error = null;
                            }),
                  ),
                ),
                SizedBox(width: t.espacioSm),
                Expanded(
                  child: CargoBoton(
                    key: const ValueKey<String>('modo-clave'),
                    etiqueta: 'Correo y clave',
                    icono: Icons.lock_outline,
                    variante: !modoFacial
                        ? VarianteBoton.primario
                        : VarianteBoton.suave,
                    onPressed: ocupado
                        ? null
                        : () => setState(() {
                              modoFacial = false;
                              error = null;
                            }),
                  ),
                ),
              ],
            ),
            SizedBox(height: t.espacioMd),
            TextField(
              key: const ValueKey<String>('campo-origen'),
              controller: origen,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Servidor API',
                hintText: 'http://192.168.1.10:5050',
              ),
            ),
            if (operacionPausada) ...[
              SizedBox(height: t.espacioSm + 2),
              const CargoAviso(
                texto:
                    'Operación en pausa (receso): el registro de tracking GPS está pausado automáticamente.',
                tono: TonoPildora.aviso,
                icono: Icons.pause_circle_outline,
              ),
            ],
            SizedBox(height: t.espacioSm + 2),
            TextField(
              key: const ValueKey<String>('campo-correo'),
              controller: correo,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Correo electrónico',
                hintText: 'usuario@cargoproof.local',
              ),
            ),
            if (!modoFacial) ...[
              if (operacionPausada) ...[
              SizedBox(height: t.espacioSm + 2),
              const CargoAviso(
                texto:
                    'Operación en pausa (receso): el registro de tracking GPS está pausado automáticamente.',
                tono: TonoPildora.aviso,
                icono: Icons.pause_circle_outline,
              ),
            ],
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
                    onPressed: () =>
                        setState(() => ocultarClave = !ocultarClave),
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
            SizedBox(height: t.espacioMd),
            CargoBoton(
              key: const ValueKey<String>('boton-iniciar-sesion'),
              etiqueta: modoFacial ? 'Iniciar sesión con rostro' : 'Iniciar sesión',
              icono: modoFacial ? Icons.camera_front_outlined : Icons.login,
              expandir: true,
              onPressed: ocupado
                  ? null
                  : () => ejecutar(modoFacial ? entrarConRostro : entrar),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _construirPanelOperativo(
    CargoTokens t,
    List roles,
    List<dynamic> misPedidos,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      CargoTarjeta(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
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
            Wrap(
              spacing: t.espacioSm,
              runSpacing: t.espacioSm,
              children: [
                CargoBoton(
                  key: const ValueKey<String>('boton-actualizar'),
                  etiqueta: 'Actualizar',
                  variante: VarianteBoton.secundario,
                  icono: Icons.refresh,
                  onPressed: ocupado ? null : () => ejecutar(cargar),
                ),
                if (roles.contains('administrador'))
                  CargoBoton(
                    key: const ValueKey<String>('boton-enrolar-rostro'),
                    etiqueta: 'Actualizar mi rostro',
                    variante: VarianteBoton.suave,
                    icono: Icons.face_outlined,
                    onPressed: ocupado ? null : () => ejecutar(enrolarRostroAdmin),
                  ),
              ],
            ),
            if (operacionPausada) ...[
              SizedBox(height: t.espacioSm + 2),
              const CargoAviso(
                texto:
                    'Operación en pausa (receso): el registro de tracking GPS está pausado automáticamente.',
                tono: TonoPildora.aviso,
                icono: Icons.pause_circle_outline,
              ),
            ],
            SizedBox(height: t.espacioSm + 2),
            CargoAviso(
              texto: operacionPausada
                  ? 'Tracking pausado por receso.'
                  : trackingTurnoActivo
                      ? 'Tracking de turno activo en vivo desde el inicio de sesión · Trigger en tiempo real conectado.'
                      : 'Trigger en tiempo real conectado · ${cola.length} puntos de entrega pendientes.',
              tono: operacionPausada
                  ? TonoPildora.aviso
                  : trackingTurnoActivo
                      ? TonoPildora.info
                      : TonoPildora.neutro,
              icono: trackingTurnoActivo
                  ? Icons.gps_fixed
                  : Icons.sensors,
            ),
            if (cola.isNotEmpty || seguimiento != null) ...[
              SizedBox(height: t.espacioSm),
              Wrap(
                spacing: t.espacioSm,
                runSpacing: t.espacioSm,
                children: [
                  if (cola.isNotEmpty)
                    CargoBoton(
                      etiqueta: 'Sincronizar (${cola.length})',
                      variante: VarianteBoton.secundario,
                      icono: Icons.cloud_upload_outlined,
                      onPressed: ocupado ? null : () => ejecutar(sincronizar),
                    ),
                  if (seguimiento != null)
                    CargoBoton(
                      etiqueta: 'Detener GPS',
                      variante: VarianteBoton.peligro,
                      icono: Icons.stop_circle_outlined,
                      onPressed: ocupado ? null : () => ejecutar(detenerGps),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
      SizedBox(height: t.espacioMd),
      Text(
        'Mis pedidos (${misPedidos.length})',
        style: TextStyle(
          color: t.tinta,
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
      ),
      SizedBox(height: t.espacioSm),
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
                  fontWeight: FontWeight.w600,
                  fontSize: 15,
                ),
              ),
              SizedBox(height: t.espacioXs),
              Text(
                'Crea y verifica un pedido desde el Panel Web asignándolo a tu usuario, luego pulsa Actualizar.',
                textAlign: TextAlign.center,
                style: TextStyle(color: t.tintaSuave, fontSize: 13.5, height: 1.45),
              ),
            ],
          ),
        )
      else
        ...misPedidos.map((p) => _construirTarjetaPedido(t, p as Map)),
      SizedBox(height: t.espacioMd),
      Center(
        child: CargoBoton(
          etiqueta: 'Revocar mi referencia facial',
          variante: VarianteBoton.peligro,
          icono: Icons.delete_outline,
          onPressed: ocupado ? null : () => ejecutar(revocarRostro),
        ),
      ),
    ],
  );

  Widget _construirTarjetaPedido(CargoTokens t, Map p) {
    final op = operaciones.where((o) => o['id'] == p['id']).firstOrNull;
    final entrega =
        op?['repartidorId'] == usuario!['id'] &&
        p['estado'] == 'EnDistribucion';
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
            if (op?['largoM'] != null) ...[
              SizedBox(height: t.espacioXs),
              Text(
                'Medidas: ${op['largoM']} × ${op['anchoM']} × ${op['altoM']} m (${op['metodoMedicion'] == 'arcore_depth' ? 'ARCore Depth' : 'Manual'})',
                style: TextStyle(
                  color: t.tinta,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
            if (puedeMedir) ...[
              if (operacionPausada) ...[
              SizedBox(height: t.espacioSm + 2),
              const CargoAviso(
                texto:
                    'Operación en pausa (receso): el registro de tracking GPS está pausado automáticamente.',
                tono: TonoPildora.aviso,
                icono: Icons.pause_circle_outline,
              ),
            ],
            SizedBox(height: t.espacioSm + 2),
              CargoBoton(
                etiqueta: 'Medir con ARCore Depth',
                icono: Icons.straighten,
                expandir: true,
                onPressed: ocupado ? null : () => ejecutar(() => medir(p)),
              ),
            ],
            if (entrega) ...[
              if (operacionPausada) ...[
              SizedBox(height: t.espacioSm + 2),
              const CargoAviso(
                texto:
                    'Operación en pausa (receso): el registro de tracking GPS está pausado automáticamente.',
                tono: TonoPildora.aviso,
                icono: Icons.pause_circle_outline,
              ),
            ],
            SizedBox(height: t.espacioSm + 2),
              CargoBoton(
                etiqueta: seguimiento == p['id']
                    ? 'GPS en curso'
                    : 'Iniciar GPS',
                variante: VarianteBoton.secundario,
                icono: Icons.my_location,
                expandir: true,
                onPressed: ocupado || seguimiento != null
                    ? null
                    : () => ejecutar(() => iniciarGps(p['id'])),
              ),
              SizedBox(height: t.espacioSm),
              Row(
                children: [
                  Expanded(
                    child: CargoBoton(
                      etiqueta: 'Entregado',
                      icono: Icons.check_circle_outline,
                      onPressed: ocupado
                          ? null
                          : () => ejecutar(() => finalizar(p, false)),
                    ),
                  ),
                  SizedBox(width: t.espacioSm),
                  Expanded(
                    child: CargoBoton(
                      etiqueta: 'Incidencia',
                      variante: VarianteBoton.peligro,
                      icono: Icons.report_problem_outlined,
                      onPressed: ocupado
                          ? null
                          : () => ejecutar(() => finalizar(p, true)),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BarraSuperior extends StatelessWidget {
  const _BarraSuperior({
    required this.autenticado,
    required this.ocupado,
    required this.onSalir,
  });

  final bool autenticado;
  final bool ocupado;
  final VoidCallback onSalir;

  @override
  Widget build(BuildContext context) {
    final t = context.cargo;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: t.espacioMd,
        vertical: t.espacioSm + 2,
      ),
      decoration: BoxDecoration(
        color: t.marcaProfunda,
      ),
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
              'CargoProof AI',
              style: TextStyle(
                color: t.primarioTexto,
                fontSize: 18,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
            ),
          ),
          if (autenticado)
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
