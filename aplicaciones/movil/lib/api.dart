import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

class Api {
  final almacenamiento = const FlutterSecureStorage();
  String base = '';
  String? token, prueba;

  Future<void> entrar(String origen, String correo, String clave) async {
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
    base = uri.origin;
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

  Future<void> salir() async {
    token = null;
    prueba = null;
    await almacenamiento.delete(key: 'sesion');
  }
}
