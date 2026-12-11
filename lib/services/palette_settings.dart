import 'package:flutter/material.dart';

import '../data/local/database.dart';

/// Apariencia que elige el dueño. La paleta es fija (blanco y negro); solo
/// cambia si se ve clara, oscura o igual que el teléfono.
enum AppearanceMode { light, dark, system }

/// Guarda la apariencia en `app_settings` (`theme_mode`).
///
/// Antes se guardaban un color (`theme_seed`) y si el fondo era oscuro
/// (`theme_dark`). Esos dos **no se borran**: si el dueño regresa a la versión
/// anterior desde el respaldo, la encuentra como la dejó. Y `theme_dark` se
/// respeta al actualizar, para que quien ya había elegido claro no amanezca en
/// automático.
class PaletteSettings extends ChangeNotifier {
  PaletteSettings(this._db);
  final AppDatabase _db;

  static const modeKey = 'theme_mode';
  static const legacyDarkKey = 'theme_dark';

  AppearanceMode _mode = AppearanceMode.system;
  AppearanceMode get mode => _mode;

  ThemeMode get themeMode => switch (_mode) {
        AppearanceMode.light => ThemeMode.light,
        AppearanceMode.dark => ThemeMode.dark,
        AppearanceMode.system => ThemeMode.system,
      };

  Future<String?> _get(String key) async {
    final row = await (_db.select(_db.appSettings)
          ..where((t) => t.key.equals(key)))
        .getSingleOrNull();
    return row?.value.trim();
  }

  /// Lee lo guardado. Se llama una vez al arrancar.
  Future<void> load() async {
    final raw = await _get(modeKey);
    if (raw != null) {
      // Un valor que no se reconoce cae a automático en vez de tronar.
      _mode = AppearanceMode.values.asNameMap()[raw] ?? AppearanceMode.system;
    } else {
      final legacy = await _get(legacyDarkKey);
      _mode = switch (legacy) {
        'true' => AppearanceMode.dark,
        'false' => AppearanceMode.light,
        _ => AppearanceMode.system,
      };
    }
    notifyListeners();
  }

  Future<void> setMode(AppearanceMode m) async {
    _mode = m;
    notifyListeners();
    await _db.into(_db.appSettings).insertOnConflictUpdate(
        AppSettingsCompanion.insert(key: modeKey, value: m.name));
  }
}
