import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'api.dart';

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
  bool ocupado = false, verificado = false;
  String? error, mensaje, seguimiento;
  StreamSubscription<Position>? gps;
  File? archivoCola;
  List<Map<String, dynamic>> cola = [];
  Future<void> trabajoGps = Future.value();
  Timer? reintento;
  bool sincronizando = false;

  @override
  void initState() {
    super.initState();
    api.almacenamiento.read(key: 'origen').then((v) {
      if (v != null && mounted) origen.text = v;
    });
    reintento = Timer.periodic(const Duration(seconds: 15), (_) {
      if (verificado) {
        sincronizar().catchError((Object e) {
          if (mounted) setState(() => error = 'GPS pendiente: $e');
        });
      }
    });
  }

  @override
  void dispose() {
    gps?.cancel();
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

  Future<void> entrar() async {
    await api.entrar(origen.text, correo.text.trim(), clave.text);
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
        verificado = false;
        pedidos = [];
        operaciones = [];
      });
    }
    clave.clear();
  }

  Future<void> rostro({bool enrolar = false}) async {
    if (!await confirmar(
      enrolar ? 'Enrolamiento presencial' : 'Verificar identidad',
      'La foto se procesa en tu PC y se elimina del celular. La referencia cifrada dura hasta 90 días o revocación. Sin prueba de vida: uso supervisado. ¿Aceptas?',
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
      final datos = {
        'fotoBase64': base64Encode(await foto.readAsBytes()),
        'consentimiento': true,
      };
      if (enrolar) {
        await api.solicitar(
          '/rostro/enrolar/${usuario!['id']}',
          metodo: 'POST',
          datos: datos,
        );
        if (mounted) {
          setState(
            () => mensaje = 'Referencia registrada. Ahora verifica tu rostro.',
          );
        }
      } else {
        final resultado = await api.solicitar(
          '/rostro/verificar',
          metodo: 'POST',
          datos: datos,
        );
        api.prueba = resultado['prueba'];
        if (mounted) setState(() => verificado = true);
        await cargar();
        await sincronizar();
      }
    } finally {
      final temporal = File(foto.path);
      if (await temporal.exists()) await temporal.delete();
    }
  }

  Future<bool> confirmar(String titulo, String texto) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(titulo),
          content: Text(texto),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Confirmar'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> cargar() async {
    final p = await api.solicitar('/pedidos') as List;
    final o = await api.solicitar('/logistica') as List;
    if (mounted) {
      setState(() {
        pedidos = p;
        operaciones = o;
      });
    }
  }

  Future<void> medir(Map pedido) async {
    if (seguimiento != null) throw Exception('Detén GPS antes de medir.');
    final medida = await nativo.invokeMapMethod<String, dynamic>('medir');
    if (medida == null || !mounted) return;
    if (!await confirmar(
      'Medición ARCore Depth',
      '${(medida['largoM'] as num).toStringAsFixed(3)} × ${(medida['anchoM'] as num).toStringAsFixed(3)} × ${(medida['altoM'] as num).toStringAsFixed(3)} m. Contrasta con cinta antes de planificar una carga real.',
    )) {
      return;
    }
    await api.solicitar(
      '/logistica/${pedido['id']}/medicion',
      metodo: 'POST',
      datos: {...medida, 'metodo': 'arcore_depth'},
    );
    await cargar();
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
            cola.add({
              'id': const Uuid().v4(),
              'pedidoId': id,
              'latitud': p.latitude,
              'longitud': p.longitude,
              'precisionM': p.accuracy,
              'instanteUtc': p.timestamp.toUtc().toIso8601String(),
            });
            await guardarCola();
            // La red se intenta en el temporizador, para no frenar la escritura de nuevas posiciones.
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
          title: const Text('Incidencia'),
          content: TextField(
            controller: texto,
            maxLength: 1000,
            decoration: const InputDecoration(labelText: 'Motivo obligatorio'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Guardar'),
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

  @override
  Widget build(BuildContext context) {
    final roles = (usuario?['roles'] as List?) ?? [];
    return Scaffold(
      appBar: AppBar(
        title: const Text('CargoProof'),
        actions: [
          if (usuario != null)
            IconButton(
              tooltip: 'Cerrar sesión',
              icon: const Icon(Icons.logout),
              onPressed: ocupado
                  ? null
                  : () => ejecutar(() async {
                      await detenerGps();
                      if (sincronizando) {
                        throw Exception(
                          'Espera a que termine la sincronización antes de salir.',
                        );
                      }
                      await api.salir();
                      if (mounted) {
                        setState(() {
                          usuario = null;
                          verificado = false;
                          cola = [];
                        });
                      }
                    }),
            ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (ocupado) const LinearProgressIndicator(),
            if (error != null)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (mensaje != null) Text(mensaje!),
            if (usuario == null) ...[
              const Text(
                'Conecta PC y celular a la misma red. En el teléfono físico escribe la IP de la PC.',
              ),
              TextField(
                controller: origen,
                decoration: const InputDecoration(labelText: 'Origen de API'),
              ),
              TextField(
                controller: correo,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Correo'),
              ),
              TextField(
                controller: clave,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Contraseña'),
              ),
              FilledButton(
                onPressed: ocupado ? null : () => ejecutar(entrar),
                child: const Text('Iniciar sesión'),
              ),
            ] else ...[
              Text('${usuario!['nombre']} · ${roles.join(', ')}'),
              if (!verificado) ...[
                const Text(
                  'El administrador debe enrolarte presencialmente antes del primer uso. Verifica tu rostro para abrir pedidos.',
                ),
                FilledButton(
                  onPressed: ocupado ? null : () => ejecutar(rostro),
                  child: const Text('Verificar rostro con cámara'),
                ),
                if (roles.contains('administrador'))
                  OutlinedButton(
                    onPressed: ocupado
                        ? null
                        : () => ejecutar(() => rostro(enrolar: true)),
                    child: const Text('Enrolar mi rostro como administrador'),
                  ),
              ] else ...[
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: ocupado ? null : () => ejecutar(cargar),
                      child: const Text('Actualizar'),
                    ),
                    OutlinedButton(
                      onPressed: ocupado ? null : () => ejecutar(rostro),
                      child: const Text('Renovar rostro'),
                    ),
                  ],
                ),
                Text(
                  'GPS pendientes: ${cola.length}. Mantén la app abierta durante el recorrido. Se guardan antes de enviarse.',
                ),
                if (cola.isNotEmpty)
                  OutlinedButton(
                    onPressed: ocupado ? null : () => ejecutar(sincronizar),
                    child: const Text('Sincronizar pendientes'),
                  ),
                if (seguimiento != null)
                  FilledButton.tonal(
                    onPressed: ocupado ? null : () => ejecutar(detenerGps),
                    child: const Text('Detener GPS'),
                  ),
                ...pedidos
                    .where(
                      (p) =>
                          p['operadorId'] == usuario!['id'] ||
                          operaciones.any(
                            (o) =>
                                o['id'] == p['id'] &&
                                o['repartidorId'] == usuario!['id'],
                          ),
                    )
                    .map((p) {
                      final op = operaciones
                          .where((o) => o['id'] == p['id'])
                          .firstOrNull;
                      final entrega =
                          op?['repartidorId'] == usuario!['id'] &&
                          p['estado'] == 'EnDistribucion';
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${p['referencia']} · ${p['estado']}',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              Text('${p['destinatario']}'),
                              if (op?['largoM'] != null)
                                Text(
                                  '${op['largoM']} × ${op['anchoM']} × ${op['altoM']} m · ${op['metodoMedicion']}',
                                ),
                              if (p['operadorId'] == usuario!['id'] &&
                                  [
                                    'Verificado',
                                    'Medido',
                                  ].contains(p['estado']))
                                FilledButton(
                                  onPressed: ocupado
                                      ? null
                                      : () => ejecutar(() => medir(p)),
                                  child: const Text('Medir con ARCore Depth'),
                                ),
                              if (entrega) ...[
                                OutlinedButton(
                                  onPressed: ocupado || seguimiento != null
                                      ? null
                                      : () =>
                                            ejecutar(() => iniciarGps(p['id'])),
                                  child: const Text('Iniciar GPS'),
                                ),
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    FilledButton(
                                      onPressed: ocupado
                                          ? null
                                          : () => ejecutar(
                                              () => finalizar(p, false),
                                            ),
                                      child: const Text('Entregado'),
                                    ),
                                    OutlinedButton(
                                      onPressed: ocupado
                                          ? null
                                          : () => ejecutar(
                                              () => finalizar(p, true),
                                            ),
                                      child: const Text('Incidencia'),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    }),
              ],
              TextButton(
                onPressed: ocupado
                    ? null
                    : () => ejecutar(() async {
                        await detenerGps();
                        await api.solicitar(
                          '/rostro/${usuario!['id']}',
                          metodo: 'DELETE',
                        );
                        api.prueba = null;
                        if (mounted) setState(() => verificado = false);
                      }),
                child: const Text('Revocar mi referencia facial'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
