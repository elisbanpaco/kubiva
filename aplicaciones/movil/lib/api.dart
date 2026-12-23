import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

class Api {
  final almacenamiento = const FlutterSecureStorage();
  String base = '';
  String? token, prueba;

  String _validarOrigen(String origen) {
    final uri = Uri.tryParse(origen.trim());
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !['http', 'https'].contains(uri.scheme) ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      throw Exception(
        'Indique el origen de la PC, por ejemplo http://192.168.1.10:5050',
      );
    }
    if (!kDebugMode && uri.scheme != 'https') {
      throw Exception('HTTP local solo está habilitado en debug.');
    }
    return uri.origin;
  }

  Future<void> entrar(String origen, String correo, String clave) async {
    base = _validarOrigen(origen);
    token = null;
    prueba = null;
    final respuesta = await solicitar(
      '/autenticacion/login?useCookies=false',
      metodo: 'POST',
      datos: {'email': correo, 'password': clave},
    );
    token = respuesta['accessToken'];
    await almacenamiento.write(key: 'sesion', value: token);
    await almacenamiento.write(key: 'origen', value: base);
    await almacenamiento.write(key: 'correo', value: correo);
  }

  Future<void> entrarConRostro(String origen, String fotoBase64) async {
    base = _validarOrigen(origen);
    token = null;
    prueba = null;
    final respuesta = await solicitar(
      '/rostro/login',
      metodo: 'POST',
      datos: {'fotoBase64': fotoBase64, 'consentimiento': true},
    );
    token = respuesta['accessToken'];
    await almacenamiento.write(key: 'sesion', value: token);
    await almacenamiento.write(key: 'origen', value: base);
  }

  Future<String> registrarConRostro(
    String origen, {
    required String nombre,
    required String correo,
    required String clave,
    required String fotoBase64,
  }) async {
    base = _validarOrigen(origen);
    token = null;
    prueba = null;
    final respuesta = await solicitar(
      '/rostro/registro',
      metodo: 'POST',
      datos: {
        'nombre': nombre,
        'email': correo,
        'password': clave,
        'fotoBase64': fotoBase64,
        'consentimiento': true,
      },
    );
    await almacenamiento.write(key: 'origen', value: base);
    await almacenamiento.write(key: 'correo', value: correo);
    if (respuesta is Map && respuesta['mensaje'] is String) {
      return respuesta['mensaje'] as String;
    }
    return 'Cuenta y rostro registrados. Ahora inicia sesión para ingresar.';
  }

  Future<dynamic> solicitar(
    String ruta, {
    String metodo = 'GET',
    Object? datos,
  }) async {
    final solicitud = http.Request(metodo, Uri.parse('$base/api$ruta'));
    solicitud.headers['Content-Type'] = 'application/json';
    if (token != null) solicitud.headers['Authorization'] = 'Bearer $token';
    if (prueba != null) solicitud.headers['X-Verificacion-Facial'] = prueba!;
    if (datos != null) solicitud.body = jsonEncode(datos);
    final respuesta = await http.Response.fromStream(
      await solicitud.send().timeout(const Duration(seconds: 40)),
    ).timeout(const Duration(seconds: 40));
    if (respuesta.statusCode >= 400) {
      String mensaje =
          'Error ${respuesta.statusCode}. Compruebe conexión y sesión.';
      try {
        final error = jsonDecode(respuesta.body);
        if (error is String) mensaje = error;
        if (error is Map) {
          mensaje = (error['detail'] ?? error['title'] ?? mensaje).toString();
        }
      } catch (_) {
        /* Mantener el error HTTP si no hay JSON. */
      }
      throw Exception(mensaje);
    }
    return respuesta.statusCode == 204 ? null : jsonDecode(respuesta.body);
  }

  Stream<Map<String, dynamic>> escucharEventos(http.Client cliente) async* {
    final solicitud = http.Request('GET', Uri.parse('$base/api/logistica/eventos'));
    solicitud.headers['Accept'] = 'text/event-stream';
    if (token != null) solicitud.headers['Authorization'] = 'Bearer $token';
    final respuesta = await cliente.send(solicitud);
    if (respuesta.statusCode >= 400) {
      throw Exception('Canal de eventos HTTP ${respuesta.statusCode}');
    }
    await for (final linea in respuesta.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())) {
      if (!linea.startsWith('data: ')) continue;
      final decodificado = jsonDecode(linea.substring(6));
      if (decodificado is Map<String, dynamic>) yield decodificado;
    }
  }

  Future<void> salir() async {
    token = null;
    prueba = null;
    await almacenamiento.delete(key: 'sesion');
  }
}
