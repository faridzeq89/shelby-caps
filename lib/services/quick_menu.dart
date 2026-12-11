import 'package:flutter/foundation.dart';

import '../data/local/database.dart';

/// Qué accesos aparecen en Inicio y en qué orden.
///
/// Cada tienda usa la app distinto: una vive en Vender y Balance, otra necesita
/// Apartados a la mano. Por eso lo decide el dueño y no nosotros.
///
/// Se guarda como una lista de ids separados por coma en `app_settings`.
class QuickMenu extends ChangeNotifier {
  QuickMenu(this._db);
  final AppDatabase _db;

  static const settingKey = 'quick_menu';

  /// Lo que sale de fábrica: los atajos que Inicio traía antes.
  static const defaults = ['vender', 'cotizaciones', 'clientes', 'balance'];

  List<String> _ids = List.of(defaults);
  List<String> get ids => List.unmodifiable(_ids);

  Future<void> load() async {
    final row = await (_db.select(_db.appSettings)
          ..where((t) => t.key.equals(settingKey)))
        .getSingleOrNull();
    final raw = row?.value.trim();
    if (raw == null || raw.isEmpty) {
      _ids = List.of(defaults);
    } else {
      _ids = raw.split(',').where((s) => s.trim().isNotEmpty).toList();
    }
    notifyListeners();
  }

  Future<void> save(List<String> ids) async {
    // Sin accesos Inicio se vería vacío; se vuelve a lo de fábrica.
    _ids = ids.isEmpty ? List.of(defaults) : List.of(ids);
    await _db.into(_db.appSettings).insertOnConflictUpdate(
        AppSettingsCompanion.insert(
            key: settingKey, value: _ids.join(',')));
    notifyListeners();
  }

  Future<void> reset() => save(List.of(defaults));
}
