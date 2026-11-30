import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Base local en archivo: la fuente de verdad de la tablet.
/// El archivo es el mismo que sube y baja el respaldo en la nube.
QueryExecutor openDatabase() {
  return LazyDatabase(() async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'boutique_pos.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}

/// En esta plataforma el respaldo a Supabase sí está disponible.
const bool supportsFileBackup = true;

/// Cómo guarda esta plataforma. Aquí es un archivo del sistema: la contraparte
/// de las banderas de `open_db_web.dart`, para que la UI compartida compile en
/// las tres superficies sin preguntar en qué plataforma corre.
const String storageKind = 'archivo';

/// En tablet/PC el guardado **siempre** es durable: SQLite escribe al archivo.
/// La duda solo existe en el navegador.
const bool storageIsDurable = true;

/// Nunca falta nada aquí; existe para igualar la firma de la versión web.
const List<String> storageMissingFeatures = [];

/// Foto consistente de la base vía `VACUUM INTO` (no copia un archivo a medio
/// escribir). Devuelve los bytes que se suben a la nube.
Future<Uint8List> snapshotDatabase(
    Future<void> Function(String sql) exec) async {
  final dir = await getApplicationDocumentsDirectory();
  final tmp = File(p.join(dir.path, 'backup_tmp.sqlite'));
  if (await tmp.exists()) await tmp.delete();
  // SQLite acepta '/' incluso en Windows.
  final path = tmp.path.replaceAll(r'\', '/');
  await exec("VACUUM INTO '$path'");
  final bytes = await tmp.readAsBytes();
  await tmp.delete();
  return bytes;
}

/// Reemplaza el archivo de la base con lo bajado de la nube. El llamador cierra
/// la base antes y avisa que hay que reiniciar la app.
Future<void> replaceDatabaseFile(Uint8List bytes) async {
  final dir = await getApplicationDocumentsDirectory();
  final file = File(p.join(dir.path, 'boutique_pos.sqlite'));
  await file.writeAsBytes(bytes, flush: true);
  // Archivos laterales de la base anterior: ya no corresponden a la nueva.
  for (final side in ['-wal', '-shm', '-journal']) {
    final f = File('${file.path}$side');
    if (await f.exists()) await f.delete();
  }
}

/// Importa una base reemplazando la local. En nativo es reescribir el archivo
/// (el llamador cierra la base antes y reinicia después). Misma firma que web.
Future<void> importDatabaseBytes(Uint8List bytes) => replaceDatabaseFile(bytes);

/// Contraparte del "empezar de cero" web. En la app instalada no recarga una
/// página; el borrado en un toque se ofrece solo en la versión web (la UI lo
/// esconde en nativo). Existe para que la firma compile en las tres superficies.
Future<void> wipeLocalDatabaseAndReload() async {
  throw UnsupportedError(
      'El borrado en un toque solo está disponible en la versión web.');
}

/// Contraparte web-only: exportar la base para pasarla a la app nativa solo
/// aplica desde la web (la app nativa YA es el destino). Existe para compilar.
Future<Uint8List> exportDatabaseBytes() async {
  throw UnsupportedError(
      'Exportar para migrar solo aplica en la versión web.');
}

/// En la app instalada no se recarga una página; no-op para igualar la firma.
void reloadApp() {}

// --- Estado propio de ESTE equipo (fuera de la base) ------------------------
// La versión de la nube con la que se sincronizó este equipo y si tiene cambios
// sin subir. Vive FUERA de la base (archivo `sync_state.json` junto a ella) a
// propósito: bajar los datos de otro equipo reemplaza la base completa, y esta
// marca no debe viajar con ella.

Map<String, String> _kv = {};
bool _kvLoaded = false;

Future<File> _kvFile() async {
  final dir = await getApplicationDocumentsDirectory();
  return File(p.join(dir.path, 'sync_state.json'));
}

/// Carga el estado del equipo una vez al arrancar (lectura síncrona después).
Future<void> deviceKvLoad() async {
  if (_kvLoaded) return;
  try {
    final f = await _kvFile();
    if (await f.exists()) {
      final raw = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      _kv = raw.map((k, v) => MapEntry(k, '$v'));
    }
  } catch (_) {
    _kv = {};
  }
  _kvLoaded = true;
}

String? deviceKvGet(String key) {
  final v = _kv[key];
  return (v == null || v.isEmpty) ? null : v;
}

Future<void> deviceKvSet(String key, String? value) async {
  if (value == null) {
    _kv.remove(key);
  } else {
    _kv[key] = value;
  }
  try {
    final f = await _kvFile();
    await f.writeAsString(jsonEncode(_kv), flush: true);
  } catch (_) {}
}
