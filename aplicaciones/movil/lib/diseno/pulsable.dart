import 'package:flutter/material.dart';

import 'tokens.dart';

class CargoPulsable extends StatefulWidget {
  const CargoPulsable({
    super.key,
    required this.child,
    this.onPressed,
    this.habilitado = true,
    this.etiquetaSemantica,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final bool habilitado;
  final String? etiquetaSemantica;

  @override
  State<CargoPulsable> createState() => _CargoPulsableState();
}

class _CargoPulsableState extends State<CargoPulsable> {
  bool _presionado = false;

  @override
  Widget build(BuildContext context) {
    final t = context.cargo;
    final activo = widget.habilitado && widget.onPressed != null;
    final reducir = MediaQuery.disableAnimationsOf(context);
    final duracion = reducir ? Duration.zero : t.duracionPulso;
    final hundido = _presionado && activo;

    Widget contenido = AnimatedOpacity(
      duration: duracion,
      opacity: activo ? 1 : t.opacidadDeshabilitado,
      child: AnimatedContainer(
        duration: duracion,
        curve: Curves.easeOutCubic,
        transformAlignment: Alignment.center,
        transform: Matrix4.identity()
          ..translateByDouble(0, hundido ? 1.2 : 0, 0, 1)
          ..scaleByDouble(hundido ? 0.978 : 1, hundido ? 0.978 : 1, 1, 1),
        child: widget.child,
      ),
    );

    if (widget.etiquetaSemantica != null) {
      contenido = Semantics(
        button: true,
        enabled: activo,
        label: widget.etiquetaSemantica,
        child: contenido,
      );
    }

    return FocusableActionDetector(
      enabled: activo,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: activo ? (_) => setState(() => _presionado = true) : null,
        onTapUp: activo ? (_) => setState(() => _presionado = false) : null,
        onTapCancel: activo ? () => setState(() => _presionado = false) : null,
        onTap: activo ? widget.onPressed : null,
        child: contenido,
      ),
    );
  }
}

enum VarianteBoton { primario, secundario, suave, peligro }

class CargoBoton extends StatelessWidget {
  const CargoBoton({
    super.key,
    required this.etiqueta,
    required this.onPressed,
    this.variante = VarianteBoton.primario,
    this.icono,
    this.expandir = false,
  });

  final String etiqueta;
  final VoidCallback? onPressed;
  final VarianteBoton variante;
  final IconData? icono;
  final bool expandir;

  @override
  Widget build(BuildContext context) {
    final t = context.cargo;
    final Color fondo;
    final Color texto;
    final Color borde;
    switch (variante) {
      case VarianteBoton.primario:
        fondo = t.primario;
        texto = t.primarioTexto;
        borde = t.primario;
      case VarianteBoton.secundario:
        fondo = t.superficie;
        texto = t.tinta;
        borde = t.borde;
      case VarianteBoton.suave:
        fondo = t.superficieSuave;
        texto = t.tinta;
        borde = Colors.transparent;
      case VarianteBoton.peligro:
        fondo = t.errorFondo;
        texto = t.errorTinta;
        borde = t.errorBorde;
    }

    return CargoPulsable(
      onPressed: onPressed,
      etiquetaSemantica: etiqueta,
      child: Container(
        width: expandir ? double.infinity : null,
        constraints: const BoxConstraints(minHeight: 48),
        padding: EdgeInsets.symmetric(
          horizontal: t.espacioMd,
          vertical: t.espacioSm + 2,
        ),
        decoration: BoxDecoration(
          color: fondo,
          borderRadius: BorderRadius.circular(t.radioControl),
          border: Border.all(color: borde),
        ),
        child: Row(
          mainAxisSize: expandir ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icono != null) ...[
              Icon(icono, size: 18, color: texto),
              SizedBox(width: t.espacioXs + 2),
            ],
            Flexible(
              child: Text(
                etiqueta,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: texto,
                  fontWeight: FontWeight.w600,
                  fontSize: 15,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class CargoTarjeta extends StatelessWidget {
  const CargoTarjeta({super.key, required this.child, this.relleno});

  final Widget child;
  final EdgeInsetsGeometry? relleno;

  @override
  Widget build(BuildContext context) {
    final t = context.cargo;
    return Container(
      padding: relleno ?? EdgeInsets.all(t.espacioMd),
      decoration: BoxDecoration(
        color: t.superficie,
        borderRadius: BorderRadius.circular(t.radioTarjeta),
        border: Border.all(color: t.borde),
      ),
      child: child,
    );
  }
}

enum TonoPildora { exito, aviso, error, info, neutro }

class CargoPildora extends StatelessWidget {
  const CargoPildora({
    super.key,
    required this.texto,
    this.tono = TonoPildora.exito,
  });

  final String texto;
  final TonoPildora tono;

  @override
  Widget build(BuildContext context) {
    final t = context.cargo;
    final (fondo, color) = switch (tono) {
      TonoPildora.exito => (t.exitoFondo, t.exitoTinta),
      TonoPildora.aviso => (t.avisoFondo, t.avisoTinta),
      TonoPildora.error => (t.errorFondo, t.errorTinta),
      TonoPildora.info => (t.infoFondo, t.infoTinta),
      TonoPildora.neutro => (t.superficieSuave, t.tintaSuave),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: fondo,
        borderRadius: BorderRadius.circular(t.radioPildora),
      ),
      child: Text(
        texto,
        style: TextStyle(
          color: color,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class CargoAviso extends StatelessWidget {
  const CargoAviso({
    super.key,
    required this.texto,
    required this.tono,
    this.icono,
  });

  final String texto;
  final TonoPildora tono;
  final IconData? icono;

  @override
  Widget build(BuildContext context) {
    final t = context.cargo;
    final (fondo, borde, tinta) = switch (tono) {
      TonoPildora.error => (t.errorFondo, t.errorBorde, t.errorTinta),
      TonoPildora.aviso => (t.avisoFondo, t.avisoBorde, t.avisoTinta),
      TonoPildora.exito => (t.exitoFondo, t.borde, t.exitoTinta),
      TonoPildora.info => (t.infoFondo, t.borde, t.infoTinta),
      TonoPildora.neutro => (t.superficieSuave, t.borde, t.tintaSuave),
    };
    return Container(
      padding: EdgeInsets.all(t.espacioSm + 2),
      decoration: BoxDecoration(
        color: fondo,
        borderRadius: BorderRadius.circular(t.radioControl),
        border: Border.all(color: borde),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icono != null) ...[
            Icon(icono, size: 18, color: tinta),
            SizedBox(width: t.espacioSm),
          ],
          Expanded(
            child: Text(
              texto,
              style: TextStyle(color: tinta, fontSize: 13.5, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
