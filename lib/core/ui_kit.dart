/// Primitivos visuales de SHELBY CAPS (blanco y negro).
///
/// El tema (`buildAppTheme`) estiliza los componentes Material estándar; esto
/// cubre lo que Material no da: la tarjeta con borde greige, las píldoras de
/// estado, los mosaicos de acceso rápido y los encabezados de sección.
///
/// **Regla:** ninguna pantalla define colores ni radios propios. Si algo no se
/// puede armar con estos primitivos, se agrega aquí — no se copia en la pantalla.
library;

import 'package:flutter/material.dart';

import 'palette.dart';

/// Colores de la app. Única fuente de verdad: el tema la consume, y las
/// pantallas que necesiten un color semántico (éxito, atenuado) lo toman de aquí
/// en vez de escribir el hexadecimal.
abstract final class AppColors {
  /// Repinta con la paleta efectiva (clara u oscura). La llama el `builder`
  /// de `MaterialApp` cada vez que cambia el brillo, así las pantallas que
  /// leen `AppColors` directo siguen el mismo modo que el tema.
  ///
  /// Son variables globales a propósito: la app tiene **un** tema activo, y la
  /// alternativa (pasar la paleta por `context` en 85 lugares) sería más ruido
  /// que beneficio para lo mismo.
  static void apply(Palette p) {
    brand = p.brand;
    accent = p.accent;
    onAccent = p.onAccent;
    bar = p.bar;
    onBar = p.onBar;
    onBarMuted = p.onBarMuted;
    bg = p.bg;
    surface = p.surface;
    raised = p.raised;
    border = p.border;
    ink = p.ink;
    inkMuted = p.inkMuted;
    success = p.success;
    danger = p.danger;
    info = p.info;
  }

  // Valores iniciales = paleta oscura; `apply` los cambia al arrancar.

  /// Relleno de las acciones principales (negro en claro, blanco en oscuro).
  static Color brand = Palette.dark.brand;

  /// Texto e iconos de acento.
  static Color accent = Palette.dark.accent;

  /// Texto sobre el relleno principal.
  static Color onAccent = Palette.dark.onAccent;

  /// Barras de app.
  static Color bar = Palette.dark.bar;

  /// Texto sobre las barras.
  static Color onBar = Palette.dark.onBar;

  /// Atenuado sobre las barras (subtítulos del header).
  static Color onBarMuted = Palette.dark.onBarMuted;

  /// Fondo base.
  static Color bg = Palette.dark.bg;

  /// Tarjetas e inputs. En oscuro es un escalón MÁS CLARO que el fondo: las
  /// sombras no se ven, así que la separación se hace con luz y borde.
  static Color surface = Palette.dark.surface;

  /// Botón secundario y píldoras: un escalón sobre la tarjeta.
  static Color raised = Palette.dark.raised;

  /// Borde tenue entre superficies.
  static Color border = Palette.dark.border;

  /// Texto principal.
  static Color ink = Palette.dark.ink;

  /// Texto secundario. La jerarquía se hace con esto, no con tamaños raros.
  static Color inkMuted = Palette.dark.inkMuted;

  /// Verde: cobrado, listo, stock sano.
  static Color success = Palette.dark.success;

  /// Rojo: falta, vencido, acciones destructivas. Si hay un `ColorScheme` a
  /// la mano, `theme.colorScheme.error` es lo mismo.
  static Color danger = Palette.dark.danger;

  /// Azul: nuevo, información.
  static Color info = Palette.dark.info;
}

/// Radios del sistema. `surface` para tarjetas y filas, `control` para campos y
/// botones, `pill` para píldoras.
abstract final class AppRadii {
  static const double surface = 16;
  static const double control = 14;
  static const double small = 12;
  static const double pill = 999;
}

/// Formatea centavos como precio. `decimals: false` para cifras de panel
/// (`$1,240`), `true` para importes exactos de ticket (`$1,240.50`).
String money(int cents, {bool decimals = true}) {
  final v = cents / 100;
  final s = decimals ? v.toStringAsFixed(2) : v.toStringAsFixed(0);
  final parts = s.split('.');
  final buf = StringBuffer();
  final digits = parts[0].replaceFirst('-', '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buf.write(',');
    buf.write(digits[i]);
  }
  final sign = cents < 0 ? '-' : '';
  final dec = parts.length > 1 ? '.${parts[1]}' : '';
  return '$sign\$$buf$dec';
}

/// Superficie de papel con borde greige: la unidad de composición de la app.
/// Si recibe [onTap] se vuelve tocable con ondas contenidas al radio.
class SurfaceCard extends StatelessWidget {
  const SurfaceCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(14),
    this.radius = AppRadii.surface,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.cardColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(color: theme.dividerColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? Padding(padding: padding, child: child)
          : InkWell(
              onTap: onTap,
              child: Padding(padding: padding, child: child),
            ),
    );
  }
}

/// Tarjeta destacada (la de "Ventas de hoy" en Inicio): negra en claro y un
/// escalón más clara que el fondo en oscuro — una tarjeta blanca sobre negro
/// deslumbra. Dentro, el texto, los íconos y el `FilledButton` ya vienen con
/// el contraste correcto; quien la usa no elige colores.
class InverseCard extends StatelessWidget {
  const InverseCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
  });

  final Widget child;
  final EdgeInsets padding;

  /// Texto secundario dentro de la tarjeta.
  static Color mutedOn(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? AppColors.inkMuted
      : AppColors.bg.withValues(alpha: 0.72);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final fondo = dark ? AppColors.raised : AppColors.ink;
    final texto = dark ? AppColors.ink : AppColors.bg;
    final botonFondo = dark ? AppColors.accent : AppColors.surface;
    final botonTexto = dark ? AppColors.onAccent : AppColors.ink;
    return Material(
      color: fondo,
      borderRadius: BorderRadius.circular(AppRadii.surface),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: theme.copyWith(
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
              backgroundColor: botonFondo,
              foregroundColor: botonTexto,
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.control),
              ),
              textStyle: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          textButtonTheme: TextButtonThemeData(
            style: TextButton.styleFrom(foregroundColor: texto),
          ),
          dividerColor: texto.withValues(alpha: 0.18),
        ),
        child: IconTheme(
          data: IconThemeData(color: texto),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: texto),
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

/// Encabezado de sección: título a la izquierda, acción opcional a la derecha.
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.action});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
          ?action,
        ],
      ),
    );
  }
}

/// Píldora de estado (stock, saldo, forma de pago). El color define el tono:
/// el texto va en ese color y el fondo es el mismo al 12 %.
class StatusPill extends StatelessWidget {
  const StatusPill(this.label, {super.key, this.color, this.icon});

  final String label;
  final Color? color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppColors.accent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: c),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              color: c,
              fontSize: 11,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

/// Aviso franco de ancho completo: icono, título y explicación en el tono del
/// mensaje (por omisión `danger`), sobre ese mismo color al 10 % y con su
/// borde. Es para lo que el dueño **tiene que saber** aunque no lo haya
/// buscado — no para adornar una pantalla.
///
/// No se puede cerrar a propósito: un aviso que se descarta se descarta la
/// primera vez y ya no vuelve a leerse. Si la condición se arregla, quien lo
/// muestra deja de construirlo.
class WarningBanner extends StatelessWidget {
  const WarningBanner({
    super.key,
    required this.title,
    required this.message,
    this.icon = Icons.warning_amber_rounded,
    this.color,
    this.action,
  });

  final String title;
  final String message;
  final IconData icon;
  final Color? color;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppColors.danger;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadii.surface),
        border: Border.all(color: c.withValues(alpha: 0.45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: c, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: c,
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  message,
                  style: TextStyle(color: AppColors.ink, fontSize: 13),
                ),
                if (action != null) ...[const SizedBox(height: 8), action!],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Etiqueta chica + cifra grande. Es el bloque de dato de toda la app: el
/// resumen del día, los totales del carrito y los KPIs de reportes.
class StatBlock extends StatelessWidget {
  const StatBlock({
    super.key,
    required this.label,
    required this.value,
    this.color,
    this.size = 20,
    this.alignEnd = false,
  });

  final String label;
  final String value;
  final Color? color;
  final double size;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: alignEnd
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: theme.colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: size,
            fontWeight: FontWeight.w900,
            color: color,
          ),
        ),
      ],
    );
  }
}

/// [StatBlock] dentro de su propia superficie, para rejillas de indicadores.
class StatCard extends StatelessWidget {
  const StatCard({
    super.key,
    required this.label,
    required this.value,
    this.color,
    this.size = 20,
  });

  final String label;
  final String value;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      child: StatBlock(label: label, value: value, color: color, size: size),
    );
  }
}

/// Mosaico cuadrado de acceso rápido: icono en latón y etiqueta corta.
class QuickTile extends StatelessWidget {
  const QuickTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      onTap: onTap,
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: AppColors.accent, size: 24),
          const SizedBox(height: 6),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

/// Rejilla de [QuickTile] que no hace scroll propio (va dentro de una lista).
class QuickTileRow extends StatelessWidget {
  const QuickTileRow({super.key, required this.tiles, this.columns = 4});

  final List<QuickTile> tiles;
  final int columns;

  @override
  Widget build(BuildContext context) {
    return GridView.count(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: columns,
      crossAxisSpacing: 10,
      mainAxisSpacing: 10,
      childAspectRatio: 0.85,
      children: tiles,
    );
  }
}

/// Campo de búsqueda estándar (lupa + placeholder).
class SearchField extends StatelessWidget {
  const SearchField({
    super.key,
    required this.hint,
    required this.onChanged,
    this.controller,
    this.autofocus = false,
  });

  final String hint;
  final ValueChanged<String> onChanged;
  final TextEditingController? controller;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      autofocus: autofocus,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: hint,
        prefixIcon: const Icon(Icons.search),
      ),
    );
  }
}

/// Fila horizontal de filtros. [labels] va indexado igual que [selected].
class FilterChipsRow extends StatelessWidget {
  const FilterChipsRow({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        itemCount: labels.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) => Align(
          child: ChoiceChip(
            label: Text(labels[i]),
            selected: selectedIndex == i,
            onSelected: (_) => onSelected(i),
          ),
        ),
      ),
    );
  }
}

/// Estado vacío: icono atenuado, qué pasa y qué hacer. Reemplaza los
/// `Center(child: Text('Sin resultados'))` sueltos.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.hint,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? hint;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: theme.dividerColor),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            if (hint != null) ...[
              const SizedBox(height: 4),
              Text(
                hint!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}

/// El wordmark de SHELBY CAPS como imagen, eligiendo la variante que contrasta
/// con el fondo donde va: la **clara** (SHELBY blanco) sobre fondos oscuros y la
/// **oscura** (SHELBY negro) sobre fondos claros. Así se lee igual con el tema en
/// claro o en oscuro. El "CAPS" rojo va en ambas.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, required this.onDark, this.height = 28});

  /// `true` si el fondo detrás del logo es oscuro (usa la variante clara).
  final bool onDark;
  final double height;

  /// ¿El fondo [c] es oscuro? Ayuda para decidir la variante desde un color de
  /// la paleta (barra o fondo).
  static bool isDark(Color c) => c.computeLuminance() < 0.5;

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      onDark ? 'assets/logo-claro.png' : 'assets/logo-oscuro.png',
      height: height,
      fit: BoxFit.contain,
      // Etiqueta para lectores de pantalla (la imagen reemplaza al texto).
      semanticLabel: 'SHELBY CAPS',
    );
  }
}

/// Título de dos líneas para el `AppBar`: marca arriba, contexto abajo.
/// Es el header que estrenó Inicio; lo usan todas las pantallas del shell.
///
/// Si se pasa [logo], se muestra esa imagen en vez del texto [title] (que se
/// conserva como respaldo/semántica).
class AppBarTitle extends StatelessWidget {
  const AppBarTitle({super.key, required this.title, this.subtitle, this.logo});

  final String title;
  final String? subtitle;
  final Widget? logo;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        logo ??
            Text(
              title,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.5,
              ),
            ),
        if (subtitle != null)
          Text(
            subtitle!,
            style: TextStyle(
              fontSize: 11,
              color: AppColors.onBarMuted,
              fontWeight: FontWeight.w700,
              letterSpacing: 1,
            ),
          ),
      ],
    );
  }
}

/// Renglón tocable de una lista de opciones: icono, título, subtítulo
/// opcional y flecha. Es la pieza de "Más" y de los accesos de Pedidos.
class ActionRow extends StatelessWidget {
  const ActionRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.destructive = false,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  /// Lo que va antes de la flecha (un contador, un estado).
  final Widget? trailing;

  /// En rojo (cerrar sesión, borrar).
  final bool destructive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = destructive ? AppColors.danger : AppColors.ink;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Icon(icon, size: 22, color: color),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: color,
                      ),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: AppColors.inkMuted,
                        ),
                      ),
                  ],
                ),
              ),
              if (trailing != null) ...[trailing!, const SizedBox(width: 6)],
              if (!destructive)
                Icon(Icons.chevron_right, size: 20, color: AppColors.inkMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tarjeta con varios [ActionRow] separados por una línea tenue.
class ActionGroup extends StatelessWidget {
  const ActionGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 50, color: AppColors.border),
            children[i],
          ],
        ],
      ),
    );
  }
}
