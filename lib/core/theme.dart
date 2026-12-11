import 'package:flutter/material.dart';

import 'palette.dart';

/// Sistema visual de SHELBY CAPS (Material 3): **blanco y negro**, con verde,
/// rojo y azul solo como señal. Hay dos paletas fijas ([Palette.light] y
/// [Palette.dark]); `MaterialApp` recibe las dos y el modo de apariencia decide.
///
/// En oscuro las sombras no se ven, así que las tarjetas se separan del fondo
/// por **luz y borde**: la superficie es un escalón más clara que el fondo.
ThemeData buildAppTheme(Palette p) {
  final brand = p.brand;
  final accent = p.accent;
  final bar = p.bar;
  final onBar = p.onBar;
  final onAccent = p.onAccent;
  final bg = p.bg;
  final surface = p.surface;
  final border = p.border;
  final ink = p.ink;
  final inkMuted = p.inkMuted;
  final esOscuro = p.isDark;

  // En oscuro la sombra apenas se percibe; en claro una sombra negra al 50 %
  // ensucia todo, así que se suaviza.
  final shadow = Colors.black.withValues(alpha: esOscuro ? 0.5 : 0.08);

  // Esquema armado a mano, no con `ColorScheme.fromSeed`: ese inventa tonos
  // de color para contenedores y tintes, y aquí todo es blanco y negro.
  final scheme = ColorScheme(
    brightness: esOscuro ? Brightness.dark : Brightness.light,
    primary: brand,
    onPrimary: onAccent,
    primaryContainer: p.raised,
    onPrimaryContainer: ink,
    secondary: accent,
    onSecondary: onAccent,
    secondaryContainer: p.raised,
    onSecondaryContainer: ink,
    tertiary: p.info,
    onTertiary: onAccent,
    error: p.danger,
    onError: onAccent,
    surface: surface,
    onSurface: ink,
    onSurfaceVariant: inkMuted,
    surfaceContainerHighest: p.raised,
    outline: border,
    outlineVariant: border,
  );

  OutlineInputBorder ob(Color c, [double w = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: c, width: w),
      );

  final menuShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(14),
    side: BorderSide(color: border),
  );

  return ThemeData(
    useMaterial3: true,
    fontFamily: 'Nunito', // tipografía redondeada de la marca
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    // Muchas pantallas usan `theme.hintColor` para lo secundario (iconos
    // apagados, ayudas). Se fija al gris claro de la paleta para que la
    // jerarquía sea la misma en toda la app.
    hintColor: inkMuted,

    // Iconos del cuerpo (los que no traen color propio): el tinte de la paleta,
    // no el blanco/negro que Flutter deduce del brillo. Así un menú ⋮ se lee
    // igual en claro y en oscuro.
    iconTheme: IconThemeData(color: ink),

    appBarTheme: AppBarTheme(
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 2,
      backgroundColor: bar,
      surfaceTintColor: Colors.transparent,
      foregroundColor: onBar,
      iconTheme: IconThemeData(color: onBar),
      titleTextStyle: TextStyle(
        color: onBar,
        fontSize: 20,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.3,
      ),
    ),

    cardTheme: CardThemeData(
      elevation: 2,
      color: surface,
      shadowColor: shadow,
      surfaceTintColor: Colors.transparent,
      margin: const EdgeInsets.symmetric(vertical: 6),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: border),
      ),
    ),

    listTileTheme: ListTileThemeData(
      iconColor: accent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),

    navigationBarTheme: NavigationBarThemeData(
      height: 68,
      elevation: 3,
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      shadowColor: shadow,
      indicatorColor: brand.withValues(alpha: 0.18),
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
    ),

    // Barra lateral (tablet/PC): mismo lenguaje que la barra de abajo —
    // píldora rellena en el seleccionado, gris atenuado en los demás.
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: surface,
      indicatorColor: brand,
      selectedIconTheme: IconThemeData(color: onAccent),
      unselectedIconTheme: IconThemeData(color: inkMuted),
      selectedLabelTextStyle:
          TextStyle(color: ink, fontWeight: FontWeight.w900, fontSize: 12),
      unselectedLabelTextStyle:
          TextStyle(color: inkMuted, fontWeight: FontWeight.w700, fontSize: 12),
    ),

    // CTA principal: negro con texto blanco (en oscuro, al revés).
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: brand,
        foregroundColor: onAccent,
        minimumSize: const Size(0, 54),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),

    // Acción secundaria: sobre el fondo oscuro un botón "más oscuro" se pierde,
    // así que sube un escalón de luz en vez de bajarlo.
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: p.raised,
        foregroundColor: ink,
        elevation: 1,
        minimumSize: const Size(0, 54),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),

    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        minimumSize: const Size(0, 50),
        side: BorderSide(color: border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),

    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: accent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),

    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: brand,
      foregroundColor: onAccent,
      elevation: 3,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),

    chipTheme: ChipThemeData(
      backgroundColor: surface,
      selectedColor: brand.withValues(alpha: 0.16),
      side: BorderSide(color: border),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),

    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      isDense: true,
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: ob(border),
      enabledBorder: ob(border),
      focusedBorder: ob(brand, 2),
      floatingLabelStyle: TextStyle(color: accent),
    ),

    popupMenuTheme: PopupMenuThemeData(
      color: surface,
      surfaceTintColor: Colors.transparent,
      elevation: 4,
      shadowColor: shadow,
      shape: menuShape,
    ),

    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(surface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(4),
        shadowColor: WidgetStatePropertyAll(shadow),
        shape: WidgetStatePropertyAll(menuShape),
      ),
    ),

    dividerTheme: DividerThemeData(
      color: border,
      space: 1,
      thickness: 1,
    ),

    // El aviso flotante se deja claro sobre oscuro a propósito: es temporal y
    // tiene que saltar a la vista sin confundirse con una tarjeta.
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      // Invertido (tinta de fondo, fondo de texto): salta a la vista en los
      // dos modos sin confundirse con una tarjeta.
      backgroundColor: ink,
      contentTextStyle: TextStyle(color: bg, fontWeight: FontWeight.w600),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),

    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shadowColor: Colors.black.withValues(alpha: 0.18),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      titleTextStyle: TextStyle(
          color: ink, fontSize: 20, fontWeight: FontWeight.w700),
    ),

    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
  );
}
