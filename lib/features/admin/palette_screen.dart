import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/ui_kit.dart';
import '../../services/palette_settings.dart';

/// Apariencia: claro, oscuro o igual que el teléfono.
///
/// Antes aquí se elegía el color de la marca. Con el rediseño (modelo A, dic
/// 2026) la app es blanco y negro fijo, así que solo queda elegir el modo.
class PaletteScreen extends StatelessWidget {
  const PaletteScreen({super.key});

  static const _opciones = [
    (
      mode: AppearanceMode.system,
      icon: Icons.brightness_auto_outlined,
      label: 'Igual que el teléfono',
      hint: 'Cambia solo cuando el teléfono pasa a modo oscuro.',
    ),
    (
      mode: AppearanceMode.light,
      icon: Icons.light_mode_outlined,
      label: 'Claro',
      hint: 'Fondo blanco. Se lee mejor con mucha luz.',
    ),
    (
      mode: AppearanceMode.dark,
      icon: Icons.dark_mode_outlined,
      label: 'Oscuro',
      hint: 'Fondo negro. Cansa menos de noche.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<PaletteSettings>();
    return Scaffold(
      appBar: AppBar(title: const Text('Apariencia')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SectionHeader('Cómo se ve la app'),
          SurfaceCard(
            padding: EdgeInsets.zero,
            child: RadioGroup<AppearanceMode>(
              groupValue: settings.mode,
              onChanged: (m) {
                if (m != null) settings.setMode(m);
              },
              child: Column(
                children: [
                  for (final o in _opciones)
                    RadioListTile<AppearanceMode>(
                      value: o.mode,
                      secondary: Icon(o.icon),
                      title: Text(o.label),
                      subtitle: Text(o.hint),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
