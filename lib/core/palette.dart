import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Paleta de la app: **blanco y negro**, con verde, rojo y azul solo como
/// señal (cobrado / falta o alarma / nuevo o información).
///
/// Son dos paletas fijas, clara y oscura. Ya no se deriva de un color que
/// elige el dueño: lo pidió el cliente al elegir el modelo A (dic 2026), y así
/// ninguna combinación puede quedar ilegible. El dueño solo decide la
/// apariencia (claro, oscuro o igual que el teléfono), en `PaletteSettings`.
@immutable
class Palette {
  const Palette({
    required this.isDark,
    required this.brand,
    required this.accent,
    required this.onAccent,
    required this.bar,
    required this.onBar,
    required this.onBarMuted,
    required this.bg,
    required this.surface,
    required this.raised,
    required this.border,
    required this.ink,
    required this.inkMuted,
    required this.success,
    required this.danger,
    required this.info,
  });

  final bool isDark;

  final Color brand; // relleno de botones principales
  final Color accent; // texto e iconos de acento
  final Color onAccent; // texto encima del relleno
  final Color bar; // barras de app
  final Color onBar;
  final Color onBarMuted;
  final Color bg; // fondo
  final Color surface; // tarjetas
  final Color raised; // botón secundario: un escalón sobre la tarjeta
  final Color border;
  final Color ink; // texto principal
  final Color inkMuted; // texto secundario
  final Color success; // verde: cobrado, listo, stock sano
  final Color danger; // rojo: falta, vencido, borrar
  final Color info; // azul: nuevo, información

  static const light = Palette(
    isDark: false,
    brand: Color(0xFF0A0A0A),
    accent: Color(0xFF0A0A0A),
    onAccent: Color(0xFFFFFFFF),
    bar: Color(0xFFFFFFFF),
    onBar: Color(0xFF0A0A0A),
    onBarMuted: Color(0xFF52525B),
    bg: Color(0xFFF4F4F5),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFE4E4E7),
    border: Color(0xFFE4E4E7),
    ink: Color(0xFF0A0A0A),
    inkMuted: Color(0xFF52525B),
    success: Color(0xFF15803D),
    danger: Color(0xFFB91C1C),
    info: Color(0xFF2563EB),
  );

  static const dark = Palette(
    isDark: true,
    brand: Color(0xFFFAFAFA),
    accent: Color(0xFFFAFAFA),
    onAccent: Color(0xFF0A0A0A),
    bar: Color(0xFF0A0A0A),
    onBar: Color(0xFFFAFAFA),
    onBarMuted: Color(0xFFA1A1AA),
    bg: Color(0xFF0A0A0A),
    surface: Color(0xFF18181B),
    raised: Color(0xFF27272A),
    border: Color(0xFF27272A),
    ink: Color(0xFFFAFAFA),
    inkMuted: Color(0xFFA1A1AA),
    success: Color(0xFF4ADE80),
    danger: Color(0xFFF87171),
    info: Color(0xFF60A5FA),
  );

  // ---------------------------------------------------------------------------
  // Cálculo de contraste (WCAG). Lo usan las pruebas y quien necesite elegir
  // texto blanco o negro sobre un color que no viene de la paleta.
  // ---------------------------------------------------------------------------

  static double _channel(double v) {
    v = v / 255.0;
    return v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4) * 1.0;
  }

  static double luminance(Color c) =>
      0.2126 * _channel(c.r * 255) +
      0.7152 * _channel(c.g * 255) +
      0.0722 * _channel(c.b * 255);

  static double contrast(Color a, Color b) {
    final la = luminance(a), lb = luminance(b);
    final hi = math.max(la, lb), lo = math.min(la, lb);
    return (hi + 0.05) / (lo + 0.05);
  }

  /// Blanco o negro, el que se lea mejor encima de [fondo].
  static Color inkFor(Color fondo) =>
      contrast(Colors.white, fondo) >= contrast(Colors.black, fondo)
          ? Colors.white
          : Colors.black;
}
