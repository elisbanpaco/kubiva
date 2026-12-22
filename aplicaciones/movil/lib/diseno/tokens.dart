import 'dart:ui';

import 'package:flutter/material.dart';

@immutable
class CargoTokens extends ThemeExtension<CargoTokens> {
  const CargoTokens({
    required this.fondo,
    required this.superficie,
    required this.superficieSuave,
    required this.marcaProfunda,
    required this.primario,
    required this.primarioTexto,
    required this.tinta,
    required this.tintaSuave,
    required this.borde,
    required this.exitoFondo,
    required this.exitoTinta,
    required this.avisoFondo,
    required this.avisoBorde,
    required this.avisoTinta,
    required this.errorFondo,
    required this.errorBorde,
    required this.errorTinta,
    required this.infoFondo,
    required this.infoTinta,
    required this.espacioXs,
    required this.espacioSm,
    required this.espacioMd,
    required this.espacioLg,
    required this.radioTarjeta,
    required this.radioControl,
    required this.radioPildora,
    required this.opacidadDeshabilitado,
    required this.duracionPulso,
    required this.duracionTransicion,
    required this.sombraFlotante,
    required this.veloModal,
    required this.acentoVivo,
  });

  final Color fondo;
  final Color superficie;
  final Color superficieSuave;
  final Color marcaProfunda;
  final Color primario;
  final Color primarioTexto;
  final Color tinta;
  final Color tintaSuave;
  final Color borde;
  final Color exitoFondo;
  final Color exitoTinta;
  final Color avisoFondo;
  final Color avisoBorde;
  final Color avisoTinta;
  final Color errorFondo;
  final Color errorBorde;
  final Color errorTinta;
  final Color infoFondo;
  final Color infoTinta;
  final double espacioXs;
  final double espacioSm;
  final double espacioMd;
  final double espacioLg;
  final double radioTarjeta;
  final double radioControl;
  final double radioPildora;
  final double opacidadDeshabilitado;
  final Duration duracionPulso;
  final Duration duracionTransicion;
  final Color sombraFlotante;
  final Color veloModal;
  final Color acentoVivo;

  static const CargoTokens claro = CargoTokens(
    fondo: Color(0xFFF3F6F4),
    superficie: Color(0xFFFFFFFF),
    superficieSuave: Color(0xFFEDF2EF),
    marcaProfunda: Color(0xFF0F3329),
    primario: Color(0xFF14644E),
    primarioTexto: Color(0xFFFFFFFF),
    tinta: Color(0xFF132A23),
    tintaSuave: Color(0xFF4E665E),
    borde: Color(0xFFD6E1DC),
    exitoFondo: Color(0xFFE6F4EE),
    exitoTinta: Color(0xFF14644E),
    avisoFondo: Color(0xFFFEF5E4),
    avisoBorde: Color(0xFFF0D9A8),
    avisoTinta: Color(0xFF7C4A08),
    errorFondo: Color(0xFFFCECEC),
    errorBorde: Color(0xFFF2C6C6),
    errorTinta: Color(0xFF9E2424),
    infoFondo: Color(0xFFE8F3FA),
    infoTinta: Color(0xFF15547A),
    espacioXs: 6,
    espacioSm: 10,
    espacioMd: 16,
    espacioLg: 24,
    radioTarjeta: 16,
    radioControl: 10,
    radioPildora: 999,
    opacidadDeshabilitado: 0.48,
    duracionPulso: Duration(milliseconds: 90),
    duracionTransicion: Duration(milliseconds: 240),
    sombraFlotante: Color(0x1F0F3329),
    veloModal: Color(0x990F3329),
    acentoVivo: Color(0xFF10B981),
  );

  static CargoTokens of(BuildContext context) =>
      Theme.of(context).extension<CargoTokens>() ?? claro;

  @override
  CargoTokens copyWith({
    Color? fondo,
    Color? superficie,
    Color? superficieSuave,
    Color? marcaProfunda,
    Color? primario,
    Color? primarioTexto,
    Color? tinta,
    Color? tintaSuave,
    Color? borde,
    Color? exitoFondo,
    Color? exitoTinta,
    Color? avisoFondo,
    Color? avisoBorde,
    Color? avisoTinta,
    Color? errorFondo,
    Color? errorBorde,
    Color? errorTinta,
    Color? infoFondo,
    Color? infoTinta,
    double? espacioXs,
    double? espacioSm,
    double? espacioMd,
    double? espacioLg,
    double? radioTarjeta,
    double? radioControl,
    double? radioPildora,
    double? opacidadDeshabilitado,
    Duration? duracionPulso,
    Duration? duracionTransicion,
    Color? sombraFlotante,
    Color? veloModal,
    Color? acentoVivo,
  }) => CargoTokens(
    fondo: fondo ?? this.fondo,
    superficie: superficie ?? this.superficie,
    superficieSuave: superficieSuave ?? this.superficieSuave,
    marcaProfunda: marcaProfunda ?? this.marcaProfunda,
    primario: primario ?? this.primario,
    primarioTexto: primarioTexto ?? this.primarioTexto,
    tinta: tinta ?? this.tinta,
    tintaSuave: tintaSuave ?? this.tintaSuave,
    borde: borde ?? this.borde,
    exitoFondo: exitoFondo ?? this.exitoFondo,
    exitoTinta: exitoTinta ?? this.exitoTinta,
    avisoFondo: avisoFondo ?? this.avisoFondo,
    avisoBorde: avisoBorde ?? this.avisoBorde,
    avisoTinta: avisoTinta ?? this.avisoTinta,
    errorFondo: errorFondo ?? this.errorFondo,
    errorBorde: errorBorde ?? this.errorBorde,
    errorTinta: errorTinta ?? this.errorTinta,
    infoFondo: infoFondo ?? this.infoFondo,
    infoTinta: infoTinta ?? this.infoTinta,
    espacioXs: espacioXs ?? this.espacioXs,
    espacioSm: espacioSm ?? this.espacioSm,
    espacioMd: espacioMd ?? this.espacioMd,
    espacioLg: espacioLg ?? this.espacioLg,
    radioTarjeta: radioTarjeta ?? this.radioTarjeta,
    radioControl: radioControl ?? this.radioControl,
    radioPildora: radioPildora ?? this.radioPildora,
    opacidadDeshabilitado: opacidadDeshabilitado ?? this.opacidadDeshabilitado,
    duracionPulso: duracionPulso ?? this.duracionPulso,
    duracionTransicion: duracionTransicion ?? this.duracionTransicion,
    sombraFlotante: sombraFlotante ?? this.sombraFlotante,
    veloModal: veloModal ?? this.veloModal,
    acentoVivo: acentoVivo ?? this.acentoVivo,
  );

  @override
  CargoTokens lerp(ThemeExtension<CargoTokens>? other, double t) {
    if (other is! CargoTokens) return this;
    return CargoTokens(
      fondo: Color.lerp(fondo, other.fondo, t)!,
      superficie: Color.lerp(superficie, other.superficie, t)!,
      superficieSuave: Color.lerp(superficieSuave, other.superficieSuave, t)!,
      marcaProfunda: Color.lerp(marcaProfunda, other.marcaProfunda, t)!,
      primario: Color.lerp(primario, other.primario, t)!,
      primarioTexto: Color.lerp(primarioTexto, other.primarioTexto, t)!,
      tinta: Color.lerp(tinta, other.tinta, t)!,
      tintaSuave: Color.lerp(tintaSuave, other.tintaSuave, t)!,
      borde: Color.lerp(borde, other.borde, t)!,
      exitoFondo: Color.lerp(exitoFondo, other.exitoFondo, t)!,
      exitoTinta: Color.lerp(exitoTinta, other.exitoTinta, t)!,
      avisoFondo: Color.lerp(avisoFondo, other.avisoFondo, t)!,
      avisoBorde: Color.lerp(avisoBorde, other.avisoBorde, t)!,
      avisoTinta: Color.lerp(avisoTinta, other.avisoTinta, t)!,
      errorFondo: Color.lerp(errorFondo, other.errorFondo, t)!,
      errorBorde: Color.lerp(errorBorde, other.errorBorde, t)!,
      errorTinta: Color.lerp(errorTinta, other.errorTinta, t)!,
      infoFondo: Color.lerp(infoFondo, other.infoFondo, t)!,
      infoTinta: Color.lerp(infoTinta, other.infoTinta, t)!,
      espacioXs: lerpDouble(espacioXs, other.espacioXs, t)!,
      espacioSm: lerpDouble(espacioSm, other.espacioSm, t)!,
      espacioMd: lerpDouble(espacioMd, other.espacioMd, t)!,
      espacioLg: lerpDouble(espacioLg, other.espacioLg, t)!,
      radioTarjeta: lerpDouble(radioTarjeta, other.radioTarjeta, t)!,
      radioControl: lerpDouble(radioControl, other.radioControl, t)!,
      radioPildora: lerpDouble(radioPildora, other.radioPildora, t)!,
      opacidadDeshabilitado:
          lerpDouble(opacidadDeshabilitado, other.opacidadDeshabilitado, t)!,
      duracionPulso: t < 0.5 ? duracionPulso : other.duracionPulso,
      duracionTransicion:
          t < 0.5 ? duracionTransicion : other.duracionTransicion,
      sombraFlotante: Color.lerp(sombraFlotante, other.sombraFlotante, t)!,
      veloModal: Color.lerp(veloModal, other.veloModal, t)!,
      acentoVivo: Color.lerp(acentoVivo, other.acentoVivo, t)!,
    );
  }
}

extension CargoTokensX on BuildContext {
  CargoTokens get cargo => CargoTokens.of(this);
}

ThemeData temaCargoProof() {
  const t = CargoTokens.claro;
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    scaffoldBackgroundColor: t.fondo,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    splashColor: Colors.transparent,
    hoverColor: Colors.transparent,
    colorScheme: ColorScheme.light(
      primary: t.primario,
      onPrimary: t.primarioTexto,
      surface: t.superficie,
      onSurface: t.tinta,
      error: t.errorTinta,
      outline: t.borde,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: t.superficie,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      labelStyle: TextStyle(color: t.tintaSuave, fontWeight: FontWeight.w500),
      hintStyle: TextStyle(color: t.tintaSuave),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(t.radioControl),
        borderSide: BorderSide(color: t.borde),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(t.radioControl),
        borderSide: BorderSide(color: t.borde),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(t.radioControl),
        borderSide: BorderSide(color: t.primario, width: 1.8),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: t.superficie,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(t.radioTarjeta),
        side: BorderSide(color: t.borde),
      ),
    ),
    extensions: const <ThemeExtension<dynamic>>[CargoTokens.claro],
  );
}
