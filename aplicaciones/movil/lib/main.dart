import 'package:flutter/material.dart';

import 'diseno/tokens.dart';
import 'operaciones.dart';

void main() => runApp(
  MaterialApp(
    title: 'CargoProof',
    debugShowCheckedModeBanner: false,
    theme: temaCargoProof(),
    home: const Operaciones(),
  ),
);
