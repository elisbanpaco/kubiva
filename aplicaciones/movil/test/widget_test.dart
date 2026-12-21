import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cargoproof/operaciones.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

void main() {
  testWidgets('muestra acceso sin aprobar identidad', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(const MaterialApp(home: Operaciones()));
    expect(find.text('Iniciar sesión'), findsOneWidget);
    expect(find.text('Medir con ARCore Depth'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
