import 'package:flutter/material.dart';

import 'operaciones.dart';

void main() => runApp(
  MaterialApp(
    title: 'CargoProof',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff14644e)),
      useMaterial3: true,
    ),
    home: const Operaciones(),
  ),
);
