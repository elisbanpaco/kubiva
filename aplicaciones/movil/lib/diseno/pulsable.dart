import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'tokens.dart';

class CargoPulsable extends StatefulWidget {
  const CargoPulsable({
    super.key,
    required this.child,
    this.onPressed,
    this.habilitado = true,
    this.etiquetaSemantica,
    this.haptico = true,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final bool habilitado;
  final String? etiquetaSemantica;
  final bool haptico;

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
        onTap: activo
            ? () {
                if (widget.haptico) HapticFeedback.lightImpact();
                widget.onPressed?.call();
              }
            : null,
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

/// Selector segmentado deslizante de 2 opciones (usado en acceso facial vs clave).
class CargoSegmento extends StatelessWidget {
  const CargoSegmento({
    super.key,
    required this.seleccionadoIzquierda,
    required this.izquierdaEtiqueta,
    required this.izquierdaIcono,
    required this.derechaEtiqueta,
    required this.derechaIcono,
    required this.onCambiar,
    this.habilitado = true,
    this.izquierdaKey,
    this.derechaKey,
  });

  final bool seleccionadoIzquierda;
  final String izquierdaEtiqueta;
  final IconData izquierdaIcono;
  final String derechaEtiqueta;
  final IconData derechaIcono;
  final ValueChanged<bool> onCambiar;
  final bool habilitado;
  final Key? izquierdaKey;
  final Key? derechaKey;

  @override
  Widget build(BuildContext context) {
    final t = context.cargo;
    final reducir = MediaQuery.disableAnimationsOf(context);
    final duracion = reducir ? Duration.zero : t.duracionTransicion;

    return Container(
      height: 48,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: t.superficieSuave,
        borderRadius: BorderRadius.circular(t.radioControl + 2),
        border: Border.all(color: t.borde),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: duracion,
            curve: Curves.easeOutCubic,
            alignment: seleccionadoIzquierda
                ? Alignment.centerLeft
                : Alignment.centerRight,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              heightFactor: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: t.primario,
                  borderRadius: BorderRadius.circular(t.radioControl - 1),
                ),
              ),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: CargoPulsable(
                  key: izquierdaKey,
                  habilitado: habilitado,
                  haptico: false,
                  etiquetaSemantica: izquierdaEtiqueta,
                  onPressed: () {
                    if (!seleccionadoIzquierda) {
                      HapticFeedback.selectionClick();
                      onCambiar(true);
                    }
                  },
                  child: Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          izquierdaIcono,
                          size: 17,
                          color: seleccionadoIzquierda
                              ? t.primarioTexto
                              : t.tintaSuave,
                        ),
                        SizedBox(width: t.espacioXs),
                        Flexible(
                          child: Text(
                            izquierdaEtiqueta,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: seleccionadoIzquierda
                                  ? t.primarioTexto
                                  : t.tintaSuave,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: CargoPulsable(
                  key: derechaKey,
                  habilitado: habilitado,
                  haptico: false,
                  etiquetaSemantica: derechaEtiqueta,
                  onPressed: () {
                    if (seleccionadoIzquierda) {
                      HapticFeedback.selectionClick();
                      onCambiar(false);
                    }
                  },
                  child: Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          derechaIcono,
                          size: 17,
                          color: !seleccionadoIzquierda
                              ? t.primarioTexto
                              : t.tintaSuave,
                        ),
                        SizedBox(width: t.espacioXs),
                        Flexible(
                          child: Text(
                            derechaEtiqueta,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: !seleccionadoIzquierda
                                  ? t.primarioTexto
                                  : t.tintaSuave,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class CargoItemNav {
  const CargoItemNav({
    required this.etiqueta,
    required this.icono,
    required this.iconoActivo,
    this.badge,
  });

  final String etiqueta;
  final IconData icono;
  final IconData iconoActivo;
  final int? badge;
}

/// Barra de navegación flotante ergonómica en zona del pulgar (elevada sobre la barra de gestos).
class CargoNavFlotante extends StatelessWidget {
  const CargoNavFlotante({
    super.key,
    required this.indice,
    required this.items,
    required this.onSeleccionar,
  });

  final int indice;
  final List<CargoItemNav> items;
  final ValueChanged<int> onSeleccionar;

  @override
  Widget build(BuildContext context) {
    final t = context.cargo;
    final reducir = MediaQuery.disableAnimationsOf(context);
    final duracion = reducir ? Duration.zero : t.duracionTransicion;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(t.espacioMd, t.espacioXs, t.espacioMd, 12),
        child: Container(
          height: 64,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: t.marcaProfunda,
            borderRadius: BorderRadius.circular(t.radioTarjeta + 6),
            boxShadow: [
              BoxShadow(
                color: t.sombraFlotante,
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Row(
            children: List.generate(items.length, (i) {
              final item = items[i];
              final activo = i == indice;
              return Expanded(
                child: CargoPulsable(
                  key: ValueKey<String>('nav-${item.etiqueta.toLowerCase()}'),
                  haptico: false,
                  etiquetaSemantica: item.etiqueta,
                  onPressed: () {
                    if (!activo) {
                      HapticFeedback.selectionClick();
                      onSeleccionar(i);
                    }
                  },
                  child: AnimatedContainer(
                    duration: duracion,
                    curve: Curves.easeOutCubic,
                    decoration: BoxDecoration(
                      color: activo ? t.primario : Colors.transparent,
                      borderRadius: BorderRadius.circular(t.radioTarjeta),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Icon(
                              activo ? item.iconoActivo : item.icono,
                              size: 21,
                              color: activo
                                  ? t.primarioTexto
                                  : t.primarioTexto.withValues(alpha: 0.72),
                            ),
                            if ((item.badge ?? 0) > 0)
                              Positioned(
                                right: -7,
                                top: -5,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4.5,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: t.acentoVivo,
                                    borderRadius: BorderRadius.circular(
                                      t.radioPildora,
                                    ),
                                  ),
                                  child: Text(
                                    '${item.badge}',
                                    style: TextStyle(
                                      color: t.marcaProfunda,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        SizedBox(width: t.espacioXs),
                        Flexible(
                          child: Text(
                            item.etiqueta,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: activo
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: activo
                                  ? t.primarioTexto
                                  : t.primarioTexto.withValues(alpha: 0.72),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}

/// Punto pulsante tipo radar para indicar seguimiento de turno activo.
class CargoPulsoVivo extends StatefulWidget {
  const CargoPulsoVivo({super.key, this.activo = true});

  final bool activo;

  @override
  State<CargoPulsoVivo> createState() => _CargoPulsoVivoState();
}

class _CargoPulsoVivoState extends State<CargoPulsoVivo>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    if (widget.activo) _ctrl.repeat();
  }

  @override
  void didUpdateWidget(covariant CargoPulsoVivo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.activo && !_ctrl.isAnimating) {
      _ctrl.repeat();
    } else if (!widget.activo && _ctrl.isAnimating) {
      _ctrl.stop();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.cargo;
    final reducir = MediaQuery.disableAnimationsOf(context);
    final color = widget.activo ? t.acentoVivo : t.tintaSuave;

    return SizedBox(
      width: 18,
      height: 18,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (widget.activo && !reducir)
            AnimatedBuilder(
              animation: _ctrl,
              builder: (_, _) => Transform.scale(
                scale: 0.8 + _ctrl.value * 1.15,
                child: Opacity(
                  opacity: (1 - _ctrl.value).clamp(0, 1) * 0.55,
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
            ),
          Container(
            width: 8.5,
            height: 8.5,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
        ],
      ),
    );
  }
}

/// Barra de progreso de 3 etapas para cada pedido: Preparación -> Verificado -> Medido.
class CargoProgresoPedido extends StatelessWidget {
  const CargoProgresoPedido({super.key, required this.estado});

  final String estado;

  @override
  Widget build(BuildContext context) {
    final t = context.cargo;
    final paso = switch (estado) {
      'Medido' => 3,
      'Verificado' => 2,
      'EnPreparacion' => 1,
      _ => 0,
    };
    const etiquetas = ['Preparación', 'Verificado', 'Medido'];

    return Column(
      children: [
        Row(
          children: List.generate(3, (i) {
            final completo = i < paso;
            return Expanded(
              child: Padding(
                padding: EdgeInsets.only(right: i < 2 ? 5 : 0),
                child: Container(
                  height: 4.5,
                  decoration: BoxDecoration(
                    color: completo ? t.primario : t.superficieSuave,
                    borderRadius: BorderRadius.circular(t.radioPildora),
                  ),
                ),
              ),
            );
          }),
        ),
        SizedBox(height: t.espacioXs),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: List.generate(3, (i) {
            final activo = i < paso;
            return Text(
              etiquetas[i],
              style: TextStyle(
                fontSize: 11,
                fontWeight: activo ? FontWeight.w600 : FontWeight.w400,
                color: activo ? t.primario : t.tintaSuave,
              ),
            );
          }),
        ),
      ],
    );
  }
}

/// Hoja inferior deslizable (Bottom Sheet) con mango visual y borde superior redondeado.
Future<T?> mostrarHojaCargo<T>({
  required BuildContext context,
  required String titulo,
  required Widget Function(BuildContext context) contenido,
}) {
  final t = context.cargo;
  return showModalBottomSheet<T>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: t.superficie,
    barrierColor: t.veloModal,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(t.radioTarjeta + 6),
      ),
    ),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          t.espacioMd + 4,
          t.espacioSm,
          t.espacioMd + 4,
          t.espacioLg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: EdgeInsets.only(bottom: t.espacioMd),
                decoration: BoxDecoration(
                  color: t.borde,
                  borderRadius: BorderRadius.circular(t.radioPildora),
                ),
              ),
            ),
            Text(
              titulo,
              style: TextStyle(
                color: t.tinta,
                fontSize: 18,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
            ),
            SizedBox(height: t.espacioSm),
            contenido(ctx),
          ],
        ),
      ),
    ),
  );
}
