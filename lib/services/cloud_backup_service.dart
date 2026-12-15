import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show TableUpdate;
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide TableUpdate;
import 'package:uuid/uuid.dart';

import '../data/local/database.dart';
import '../data/local/open_db.dart';

enum SyncState { disabled, idle, syncing, ok, error }

/// Qué pasó al iniciar sesión en la cuenta del negocio en este equipo.
enum SignInSync { restored, needsChoice, backedUp, nothing }

/// Qué hacer para poner este equipo al día con la cuenta.
enum SyncAction { nothing, upload, uploadKeepingCloud, download, conflict }

/// La regla, sin red ni base, para poder probarla sola:
///
/// - [remote]: versión en la nube (null = la cuenta no tiene nada;
///   [CloudBackupService.legacyRev] = respaldo de antes de las versiones).
/// - [mine]: versión con la que se sincronizó este equipo (null = nunca).
/// - [pending]: este equipo tiene cambios sin subir.
/// - [hasLocal]: este equipo tiene datos (ventas o productos).
///
/// Lo que nunca hace: bajar encima de cambios sin subir, ni de un equipo con
/// datos que nunca se sincronizó. En esos casos pregunta ([SyncAction.conflict]).
SyncAction decideSync({
  required String? remote,
  required String? mine,
  required bool pending,
  required bool hasLocal,
}) {
  if (remote == null) {
    return (pending || hasLocal) ? SyncAction.upload : SyncAction.nothing;
  }
  if (remote == mine) return pending ? SyncAction.upload : SyncAction.nothing;
  // Cuenta de antes de las versiones y un equipo con datos: el equipo es el
  // que se ha estado usando (en web el respaldo solo subía con el botón).
  if (remote == CloudBackupService.legacyRev && hasLocal) {
    return SyncAction.uploadKeepingCloud;
  }
  if (pending) return SyncAction.conflict;
  if (mine == null && hasLocal) return SyncAction.conflict;
  return SyncAction.download;
}

/// Copia de la base de la versión [rev] de la cuenta [uid]. Cada versión tiene
/// su propio nombre: así el navegador no puede servir una copia vieja de su
/// caché en lugar de la nueva. Con un nombre fijo eso pasó (dic 2026): el
/// archivo se subía con `max-age=3600`, un equipo bajaba una copia de hasta una
/// hora antes y se perdieron notas y ventas.
String versionedDbObject(String uid, String rev) => 'u/$uid/db/$rev.sqlite';

/// Copias por versión que ya se pueden borrar: se conservan la de [current] y
/// las más recientes hasta juntar [keep] (otro equipo podría estar bajando una
/// de ésas). [files] son pares (nombre, fecha de creación ISO) de `u/<uid>/db/`.
List<String> versionsToPrune(
  List<(String, String?)> files, {
  required String current,
  int keep = 3,
}) {
  final sorted = [...files]..sort((a, b) => (b.$2 ?? '').compareTo(a.$2 ?? ''));
  final out = <String>[];
  var kept = 1; // la actual
  for (final f in sorted) {
    if (f.$1 == '$current.sqlite') continue;
    if (kept < keep) {
      kept++;
    } else {
      out.add(f.$1);
    }
  }
  return out;
}

/// Resultado de poner este equipo al día con la cuenta.
enum CloudSync {
  upToDate,
  uploaded,
  downloaded,
  conflict,
  offline,
  notSignedIn,
}

/// Respaldo del archivo completo de la base a Supabase Storage. Local-first: la
/// tablet es la verdad; esto es la red de seguridad. Ruta fija (single-tenant),
/// así una tablet nueva puede restaurar el último respaldo.
///
/// **Restauración segura (Fase 13):** solo una tablet "reclamada" sube a la nube.
/// Una tablet nueva/recién instalada NO está reclamada, así que su base (vacía o
/// de semilla) NO sobrescribe el respaldo bueno; el usuario primero restaura de
/// la nube o pulsa "empezar a respaldar". Además se conserva un historial con
/// fecha por si un respaldo malo pisa al bueno.
class CloudBackupService extends ChangeNotifier {
  CloudBackupService(this._db, {required this.enabled}) {
    state = enabled ? SyncState.idle : SyncState.disabled;
  }

  final AppDatabase _db;
  final bool enabled;

  static const _bucket = 'backups';
  // Ruta del respaldo. Con cuenta iniciada va a la carpeta privada del usuario
  // (`u/<uid>/…`), que solo esa cuenta puede leer/escribir; sin cuenta cae al
  // respaldo global de siempre (retrocompatible con equipos ya en uso).
  String? get _uid => _currentUser?.id;
  String get _object =>
      _uid != null ? 'u/$_uid/boutique.sqlite' : 'boutique.sqlite';
  String get _historyPrefix => _uid != null ? 'u/$_uid/history' : 'history';

  /// ¿Hay una cuenta del negocio con sesión iniciada?
  bool get isSignedIn => _currentUser != null;
  String? get accountEmail => _currentUser?.email;

  User? get _currentUser {
    if (!cloudAvailable) return null;
    try {
      return _client.auth.currentUser;
    } catch (_) {
      return null; // Supabase sin inicializar (pruebas)
    }
  }

  static const _claimedKey = 'backup_claimed';
  static const _historyStampKey = 'backup_last_history_at';
  static const _keepHistory = 10;
  static const _historyEvery = Duration(hours: 6);

  SyncState state = SyncState.disabled;
  DateTime? lastBackupAt;
  String? lastError;
  Timer? _timer;
  bool? _claimed; // caché de la bandera de "tablet reclamada"

  SupabaseClient get _client => Supabase.instance.client;

  /// Arranca el respaldo periódico (cada 15 min) además del que ocurre tras
  /// cada venta.
  void startPeriodic() {
    if (!enabled) return;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(minutes: 15), (_) => backupNow());
  }

  @override
  void dispose() {
    shutdown();
    super.dispose();
  }

  // -------------------------------------------------------------------------
  // Reclamo de la tablet (guardia contra sobrescritura)
  // -------------------------------------------------------------------------

  /// ¿Esta tablet ya reclamó el respaldo? Solo una tablet reclamada sube a la
  /// nube. Cacheado en memoria; la fuente es `app_settings`.
  Future<bool> isClaimed() async {
    if (_claimed != null) return _claimed!;
    final row = await (_db.select(
      _db.appSettings,
    )..where((t) => t.key.equals(_claimedKey))).getSingleOrNull();
    _claimed = row?.value == 'true';
    return _claimed!;
  }

  /// Valor cacheado para la UI (ya cargado al arrancar por [autoClaimIfHasData]).
  bool get isClaimedCached => _claimed ?? false;

  /// Marca esta tablet como dueña del respaldo: a partir de aquí sí sube.
  Future<void> markClaimed() async {
    await _db
        .into(_db.appSettings)
        .insertOnConflictUpdate(
          AppSettingsCompanion.insert(key: _claimedKey, value: 'true'),
        );
    _claimed = true;
    notifyListeners();
  }

  /// Un install existente (la base ya tiene ventas) reclama automáticamente, para
  /// no interrumpir el respaldo tras una actualización. Una tablet NUEVA (sin
  /// ventas) NO se reclama sola: el usuario decide (restaurar o "empezar a
  /// respaldar"), y mientras tanto la nube queda protegida.
  Future<void> autoClaimIfHasData() async {
    if (await isClaimed()) return;
    final row = await _db
        .customSelect('SELECT COUNT(*) AS n FROM sales')
        .getSingle();
    if (row.read<int>('n') > 0) await markClaimed();
  }

  // -------------------------------------------------------------------------
  // Cuenta del negocio (acceso multi-dispositivo)
  // -------------------------------------------------------------------------
  //
  // El POS es local-first: cada equipo trabaja con SU base. Con la cuenta, la
  // base completa vive también en `u/<uid>/boutique.sqlite`, y junto a ella un
  // `meta.json` con la **versión** (`rev`) de esa copia. Cada equipo recuerda,
  // fuera de su base (ver `deviceKvGet`), con qué versión se sincronizó y si
  // tiene cambios sin subir. Con eso, al abrir o al volver a la app:
  //
  //   nube igual a la mía, sin cambios  → nada
  //   nube igual a la mía, con cambios  → subo
  //   nube distinta (otro equipo subió) → bajo, si no tengo cambios sin subir
  //   nube distinta y yo con cambios    → conflicto: el dueño elige
  //
  // Nunca se pierde nada: antes de que una copia pise a otra, la que se va a
  // reemplazar se guarda con fecha en `u/<uid>/history/` ([_saveToHistory]).
  //
  // No es para cobrar en dos equipos a la vez (gana uno): es para que el que se
  // abra después siempre parta de lo último.

  static const _kvRev = 'sync_rev';
  static const _kvDirty = 'sync_dirty';
  static const _kvDevice = 'device_key';
  static const _kvPendingSignOut = 'pending_signout';
  static const _kvUploadFailedAt = 'upload_failed_at';

  /// En web, subir cierra la base y recarga. Si esa subida falla, la siguiente
  /// apertura lo reintentaría, volvería a fallar y a recargar: un bucle que deja
  /// la app inservible. Tras un fallo, la subida automática espera este tiempo
  /// (la app abre normal; el botón manual sigue disponible).
  static const _uploadCooldown = Duration(minutes: 15);

  bool get _inUploadCooldown {
    if (!kIsWeb) return false;
    final at = DateTime.tryParse(deviceKvGet(_kvUploadFailedAt) ?? '');
    return at != null && DateTime.now().difference(at) < _uploadCooldown;
  }

  /// Versión de las cuentas creadas antes de que existiera `meta.json`.
  static const legacyRev = 'legacy';

  String get _metaObject => 'u/$_uid/meta.json';

  /// Versión de la nube con la que se sincronizó este equipo (nula = nunca).
  String? get localRev => deviceKvGet(_kvRev);

  /// ¿Este equipo tiene cambios que todavía no suben a la cuenta?
  bool get hasPendingChanges => deviceKvGet(_kvDirty) == 'true';

  /// Si la app corre con Supabase disponible (aunque en web no haya respaldo
  /// por archivo, la cuenta sí funciona). Sin nube no se pide iniciar sesión.
  bool cloudAvailable = false;

  /// En web subir cierra la base y recarga la página.
  bool get reloadsOnUpload => kIsWeb;

  /// Se eligió entrar con PIN sin la cuenta (sin internet al primer inicio).
  bool pinFallback = false;

  /// Al arrancar se encontró un conflicto (la nube y este equipo cambiaron):
  /// la app lo pregunta en cuanto abre.
  bool pendingConflict = false;

  void usePinFallback() {
    pinFallback = true;
    notifyListeners();
  }

  /// Reinicia la app con la base recién bajada (solo nativo; en web se recarga
  /// la página). Lo fija `main()`.
  static Future<void> Function()? onRestart;

  StreamSubscription<Set<TableUpdate>>? _changes;
  StreamSubscription<AuthState>? _authSub;
  Timer? _uploadDebounce;
  int _changeSeq = 0;
  bool _uploading = false;

  /// Id propio de este equipo, fuera de la base (el `device_id` de la base
  /// viaja con ella al bajarla en otro equipo y dejaría de distinguirlos).
  Future<String> _deviceKey() async {
    final k = deviceKvGet(_kvDevice);
    if (k != null) return k;
    final id = const Uuid().v4();
    await deviceKvSet(_kvDevice, id);
    return id;
  }

  /// Empieza a vigilar cambios en la base y en la sesión. Se llama cuando la
  /// app terminó de arrancar (las escrituras de la semilla no cuentan).
  void startWatching() {
    _changes?.cancel();
    _changes = _db.tableUpdates().listen((updates) {
      // `app_settings` guarda cosas del propio equipo (marcas de respaldo, el
      // mensaje del día…): por sí solo no amerita subir la base entera.
      if (updates.every((u) => u.table == 'app_settings')) return;
      if (!isSignedIn) return;
      _changeSeq++;
      if (!hasPendingChanges) {
        unawaited(deviceKvSet(_kvDirty, 'true'));
        notifyListeners();
      }
      // En la app instalada se sube sola unos segundos después del último
      // cambio. En web subir exige cerrar la base y recargar, así que se sube
      // al salir de la app o con el botón (ver [uploadOnLeave]).
      if (!kIsWeb) {
        _uploadDebounce?.cancel();
        _uploadDebounce = Timer(
          const Duration(seconds: 8),
          () => unawaited(uploadIfPending()),
        );
      }
    });
    _authSub?.cancel();
    if (cloudAvailable) {
      _authSub = _client.auth.onAuthStateChange.listen(
        (_) => notifyListeners(),
      );
    }
  }

  /// Detiene timers y suscripciones (antes de reiniciar con otra base).
  void shutdown() {
    _timer?.cancel();
    _uploadDebounce?.cancel();
    _changes?.cancel();
    _authSub?.cancel();
  }

  /// ¿La cuenta ya tiene un respaldo en su carpeta privada de la nube?
  Future<bool> hasCloudBackup() async {
    final uid = _uid;
    if (uid == null) return false;
    try {
      final items = await _client.storage.from(_bucket).list(path: 'u/$uid');
      return items.any((f) => f.name == 'boutique.sqlite');
    } catch (_) {
      return false;
    }
  }

  /// ¿Este equipo ya tiene datos de trabajo reales (ventas o productos)?
  Future<bool> localHasData() async {
    final row = await _db
        .customSelect(
          'SELECT (SELECT COUNT(*) FROM sales) + '
          '(SELECT COUNT(*) FROM products) AS n',
        )
        .getSingle();
    return row.read<int>('n') > 0;
  }

  static bool _isNotFound(Object e) {
    if (e is StorageException) {
      final s = '${e.statusCode} ${e.error} ${e.message}'.toLowerCase();
      return s.contains('404') ||
          s.contains('not_found') ||
          s.contains('not found');
    }
    return false;
  }

  /// La versión publicada en la nube, o null si la cuenta aún no tiene nada.
  /// Lanza si no hay conexión (el llamador lo trata como "sin internet").
  Future<String?> _remoteRev() async {
    try {
      final bytes = await _client.storage
          .from(_bucket)
          .download(
            _metaObject,
            // Siempre la versión de este momento, nunca una guardada.
            cacheNonce: '${DateTime.now().microsecondsSinceEpoch}',
          );
      final meta = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      return meta['rev'] as String?;
    } catch (e) {
      if (!_isNotFound(e)) rethrow;
    }
    // Sin meta: las cuentas de antes de esta versión tienen la base sola.
    return await hasCloudBackup() ? legacyRev : null;
  }

  String _stamp() =>
      DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');

  /// Guarda en el historial una copia con fecha. [motivo] queda en el nombre
  /// del archivo para encontrarla a ojo. Lanza si falla: quien llama decide si
  /// seguir (no se reemplaza nada sin haber guardado antes).
  Future<void> _saveToHistory(Uint8List bytes, String motivo) async {
    await _client.storage
        .from(_bucket)
        .uploadBinary(
          'u/$_uid/history/$motivo-${_stamp()}.sqlite',
          bytes,
          fileOptions: const FileOptions(
            contentType: 'application/octet-stream',
          ),
        );
  }

  /// Copia la base que hoy está en la nube al historial, antes de pisarla.
  Future<void> _saveCloudCopyToHistory(String motivo) async {
    try {
      await _client.storage
          .from(_bucket)
          .copy(_object, 'u/$_uid/history/$motivo-${_stamp()}.sqlite');
    } catch (e) {
      if (!_isNotFound(e)) rethrow; // no había nada que guardar
    }
  }

  /// Sube la base de ESTE equipo como la nueva versión de la cuenta. En nativo
  /// toma una foto en vivo (VACUUM, sin cerrar); en **web** cierra la base, la
  /// exporta y RECARGA la app (el navegador no deja exportarla abierta).
  ///
  /// [guardarNube]: antes de subir, copia al historial lo que había en la nube
  /// (cuando lo que se va a pisar puede tener algo que este equipo no tiene).
  Future<void> _accountUpload({bool guardarNube = false}) async {
    if (_uploading) return;
    _uploading = true;
    state = SyncState.syncing;
    notifyListeners();
    final seq = _changeSeq;
    var closed = false;
    try {
      if (guardarNube) await _saveCloudCopyToHistory('nube-antes-de-subir');
      await markClaimed();
      final device = await _deviceKey();
      final Uint8List bytes;
      if (kIsWeb) {
        await _db.close();
        closed = true;
        bytes = await exportDatabaseBytes();
      } else {
        bytes = await _snapshot();
      }
      final rev = const Uuid().v4();
      // La copia con el nombre de su versión es la que bajan los demás
      // equipos (nunca puede venir vieja de la caché del navegador).
      await _client.storage
          .from(_bucket)
          .uploadBinary(
            versionedDbObject(_uid!, rev),
            bytes,
            fileOptions: const FileOptions(
              contentType: 'application/octet-stream',
              cacheControl: '0',
            ),
          );
      // El nombre fijo se sigue llenando para las versiones anteriores de la
      // app y para "Restaurar", ya sin caché.
      await _client.storage
          .from(_bucket)
          .uploadBinary(
            _object,
            bytes,
            fileOptions: const FileOptions(
              upsert: true,
              contentType: 'application/octet-stream',
              cacheControl: '0',
            ),
          );
      // La versión se publica DESPUÉS de la base: quien lea la versión nueva
      // ya encuentra la base nueva.
      await _client.storage
          .from(_bucket)
          .uploadBinary(
            _metaObject,
            Uint8List.fromList(
              utf8.encode(
                jsonEncode({
                  'rev': rev,
                  'device': device,
                  'at': DateTime.now().toUtc().toIso8601String(),
                }),
              ),
            ),
            fileOptions: const FileOptions(
              upsert: true,
              contentType: 'application/json',
              cacheControl: '0',
            ),
          );
      await deviceKvSet(_kvRev, rev);
      await deviceKvSet(_kvUploadFailedAt, null);
      // Si hubo cambios mientras se subía, siguen pendientes.
      if (_changeSeq == seq) await deviceKvSet(_kvDirty, 'false');
      lastBackupAt = DateTime.now();
      lastError = null;
      state = SyncState.ok;
      await _pruneVersions(rev);
      if (!kIsWeb) await _maybeSnapshotHistory(bytes);
    } catch (e) {
      lastError = '$e';
      state = SyncState.error;
      if (!closed) rethrow;
      await deviceKvSet(_kvUploadFailedAt, DateTime.now().toIso8601String());
    } finally {
      _uploading = false;
      if (closed) {
        reloadApp(); // la base quedó cerrada: reabrir con recarga
      } else {
        notifyListeners();
      }
    }
  }

  /// Baja la versión [rev] de la cuenta y la instala en este equipo. Si este
  /// equipo tenía datos, primero los guarda en el historial: nada se pierde
  /// aunque se haya elegido mal. En web recarga; en nativo reinicia la app con
  /// la base nueva ([onRestart]).
  Future<void> _accountDownload(String rev) async {
    final bytes = await _downloadVersion(rev);
    final teniaDatos = await localHasData();
    if (teniaDatos && !kIsWeb) {
      await _saveToHistory(await _snapshot(), 'equipo-antes-de-bajar');
    }
    shutdown();
    await _db.close();
    if (teniaDatos && kIsWeb) {
      // En web solo se puede exportar con la base cerrada.
      await _saveToHistory(
        await exportDatabaseBytes(),
        'equipo-antes-de-bajar',
      );
    }
    await importDatabaseBytes(bytes);
    await deviceKvSet(_kvRev, rev);
    await deviceKvSet(_kvDirty, 'false');
    if (kIsWeb) {
      reloadApp();
    } else {
      await onRestart?.call();
    }
  }

  /// Baja la base de la versión [rev]. Si esa versión la subió una app de antes
  /// (sin copia por versión), cae al nombre fijo. En los dos casos la URL lleva
  /// la versión ([cacheNonce]), así que el navegador no puede contestar con una
  /// copia que tenga guardada de antes.
  Future<Uint8List> _downloadVersion(String rev) async {
    try {
      return await _client.storage
          .from(_bucket)
          .download(versionedDbObject(_uid!, rev), cacheNonce: rev);
    } catch (e) {
      if (!_isNotFound(e)) rethrow;
    }
    return _client.storage.from(_bucket).download(_object, cacheNonce: rev);
  }

  /// Borra copias por versión viejas. Best-effort: nunca rompe la subida.
  Future<void> _pruneVersions(String current) async {
    try {
      final items = await _client.storage
          .from(_bucket)
          .list(path: 'u/$_uid/db');
      final remove = versionsToPrune([
        for (final f in items) (f.name, f.createdAt),
      ], current: current).map((n) => 'u/$_uid/db/$n').toList();
      if (remove.isNotEmpty) {
        await _client.storage.from(_bucket).remove(remove);
      }
    } catch (_) {}
  }

  /// Pone este equipo al día con la cuenta (ver la tabla arriba). Al arrancar,
  /// al iniciar sesión y al volver a la app.
  Future<CloudSync> syncWithCloud() async {
    if (!isSignedIn) return CloudSync.notSignedIn;
    final String? remote;
    try {
      remote = await _remoteRev();
    } catch (_) {
      return CloudSync.offline;
    }
    try {
      final action = decideSync(
        remote: remote,
        mine: localRev,
        pending: hasPendingChanges,
        hasLocal: await localHasData(),
      );
      if (_inUploadCooldown &&
          (action == SyncAction.upload ||
              action == SyncAction.uploadKeepingCloud)) {
        return CloudSync.offline; // falló hace poco: abrir normal, no recargar
      }
      switch (action) {
        case SyncAction.nothing:
          return CloudSync.upToDate;
        case SyncAction.upload:
          await _accountUpload();
          return CloudSync.uploaded;
        case SyncAction.uploadKeepingCloud:
          // Lo de la nube no se tira: pasa al historial antes de subir.
          await _accountUpload(guardarNube: true);
          return CloudSync.uploaded;
        case SyncAction.conflict:
          return CloudSync.conflict;
        case SyncAction.download:
          await _accountDownload(remote!);
          return CloudSync.downloaded;
      }
    } catch (_) {
      return CloudSync.offline;
    }
  }

  /// Conflicto: quedarse con lo de este equipo (lo de la nube va al historial).
  Future<void> keepThisDevice() => _accountUpload(guardarNube: true);

  /// Conflicto: usar lo de la cuenta (lo de este equipo va al historial).
  Future<void> useCloudData() async {
    final rev = await _remoteRev();
    if (rev == null) return;
    await _accountDownload(rev);
  }

  /// Sube si hay cambios pendientes. No lanza.
  Future<void> uploadIfPending() async {
    if (!isSignedIn || !hasPendingChanges || _uploading) return;
    if (_inUploadCooldown) return;
    try {
      // Si la nube cambió desde la última vez (otro equipo subió), no se pisa
      // a ciegas: se deja para [syncWithCloud], que pregunta.
      final remote = await _remoteRev();
      if (remote != null && remote != localRev) return;
      await _accountUpload();
    } catch (_) {
      /* queda pendiente; se reintenta */
    }
  }

  /// En web: al salir de la app (pestaña oculta) sube lo pendiente. Exige
  /// recargar, por eso se respeta [busy] (p. ej. un carrito a medio armar).
  Future<void> uploadOnLeave({bool busy = false}) async {
    if (!kIsWeb || busy) return;
    await uploadIfPending();
  }

  /// Sube los datos de ESTE equipo a la cuenta (botón manual).
  Future<void> uploadThisDevice() => _accountUpload(guardarNube: true);

  /// Baja los datos de la cuenta (botón manual).
  Future<void> accountDownload() => useCloudData();

  /// Cambia la contraseña de la cuenta con sesión iniciada.
  Future<void> changePassword(String nueva) =>
      _client.auth.updateUser(UserAttributes(password: nueva));

  /// Cierra la sesión de la cuenta. Antes sube lo pendiente; en web eso recarga,
  /// así que la salida se completa al volver a abrir ([finishPendingSignOut]).
  Future<void> signOutAccount() async {
    if (hasPendingChanges) {
      await deviceKvSet(_kvPendingSignOut, 'true');
      await _accountUpload(); // en web recarga aquí
    }
    await deviceKvSet(_kvPendingSignOut, null);
    await _client.auth.signOut();
    notifyListeners();
  }

  /// Termina una salida que quedó a medias por la recarga de web.
  Future<void> finishPendingSignOut() async {
    if (deviceKvGet(_kvPendingSignOut) != 'true') return;
    await deviceKvSet(_kvPendingSignOut, null);
    if (!hasPendingChanges && isSignedIn) await _client.auth.signOut();
  }

  // -------------------------------------------------------------------------
  // Respaldo
  // -------------------------------------------------------------------------

  /// Sube una foto consistente de la base. No lanza: reporta el estado. Con la
  /// cuenta iniciada sube por versión (solo si hay cambios); sin cuenta, al
  /// respaldo global de siempre, y solo si la tablet está reclamada.
  Future<void> backupNow() async {
    if (isSignedIn) return uploadIfPending();
    if (!enabled || state == SyncState.syncing) return;
    if (!await isClaimed()) return; // tablet nueva: no pisar la nube
    state = SyncState.syncing;
    notifyListeners();
    try {
      final bytes = await _snapshot();
      await _client.storage
          .from(_bucket)
          .uploadBinary(
            _object,
            bytes,
            fileOptions: const FileOptions(
              upsert: true,
              contentType: 'application/octet-stream',
            ),
          );
      lastBackupAt = DateTime.now();
      lastError = null;
      state = SyncState.ok;
      await _maybeSnapshotHistory(bytes); // extra, nunca rompe el principal
    } catch (e) {
      lastError = '$e';
      state = SyncState.error;
    }
    notifyListeners();
  }

  /// Dispara un respaldo sin esperar (tras una venta/abono/devolución).
  void backupSoon() {
    // Con la cuenta, la vigilancia de cambios ya sube sola ([startWatching]).
    if (isSignedIn) return;
    if (enabled) unawaited(backupNow());
  }

  /// Descarga el último respaldo y reemplaza el archivo local. La app debe
  /// reiniciarse para tomar la base restaurada. La base restaurada trae su
  /// propia bandera de reclamada (venía de una tablet reclamada), así que tras
  /// reiniciar esta tablet sí respalda.
  Future<void> restoreFromCloud() async {
    if (!enabled) throw StateError('Respaldo en la nube no configurado');
    final Uint8List bytes;
    try {
      bytes = await _client.storage.from(_bucket).download(_object);
    } on StorageException catch (e) {
      // Caso normal en una tablet recién conectada: la conexión sirve, pero
      // todavía nadie ha subido nada. El error crudo de Storage ("NoSuchKey")
      // hacía pensar que algo estaba roto.
      if (e.statusCode == '404' || e.error == 'not_found') {
        throw StateError(
          'Todavía no hay ningún respaldo en la nube. Primero toca '
          '"Empezar a respaldar esta tablet".',
        );
      }
      rethrow;
    }
    await _db.close();
    await replaceDatabaseFile(bytes);
    // El llamador avisa que hay que reiniciar la app.
  }

  /// Guarda una copia con fecha en `history/`, espaciada (cada [_historyEvery]),
  /// y poda a las últimas [_keepHistory]. Es un extra: cualquier fallo se ignora
  /// para no afectar el respaldo principal.
  Future<void> _maybeSnapshotHistory(Uint8List bytes) async {
    try {
      final now = DateTime.now();
      final last = await _readHistoryStamp();
      if (last != null && now.difference(last) < _historyEvery) return;

      final stamp = now.toUtc().toIso8601String().replaceAll(':', '-');
      await _client.storage
          .from(_bucket)
          .uploadBinary(
            '$_historyPrefix/boutique-$stamp.sqlite',
            bytes,
            fileOptions: const FileOptions(
              contentType: 'application/octet-stream',
            ),
          );
      await _writeHistoryStamp(now);
      await _pruneHistory();
    } catch (_) {
      // Historial best-effort: nunca rompe el respaldo principal.
    }
  }

  Future<void> _pruneHistory() async {
    final items = await _client.storage
        .from(_bucket)
        .list(path: _historyPrefix);
    if (items.length <= _keepHistory) return;
    final names = items.map((f) => f.name).toList()..sort();
    final remove = names
        .take(names.length - _keepHistory)
        .map((n) => '$_historyPrefix/$n')
        .toList();
    if (remove.isNotEmpty) {
      await _client.storage.from(_bucket).remove(remove);
    }
  }

  Future<DateTime?> _readHistoryStamp() async {
    final row = await (_db.select(
      _db.appSettings,
    )..where((t) => t.key.equals(_historyStampKey))).getSingleOrNull();
    return row == null ? null : DateTime.tryParse(row.value);
  }

  Future<void> _writeHistoryStamp(DateTime when) async {
    await _db
        .into(_db.appSettings)
        .insertOnConflictUpdate(
          AppSettingsCompanion.insert(
            key: _historyStampKey,
            value: when.toIso8601String(),
          ),
        );
  }

  /// Foto consistente de la base vía `VACUUM INTO` (no copia archivos a medio
  /// escribir).
  Future<Uint8List> _snapshot() =>
      snapshotDatabase((sql) => _db.customStatement(sql));

  /// Id del dispositivo (para diagnóstico). El respaldo usa ruta fija.
  Future<String> deviceId() async {
    final row = await (_db.select(
      _db.appSettings,
    )..where((t) => t.key.equals('device_id'))).getSingleOrNull();
    if (row != null) return row.value;
    final id = const Uuid().v4();
    await _db
        .into(_db.appSettings)
        .insertOnConflictUpdate(
          AppSettingsCompanion.insert(key: 'device_id', value: id),
        );
    return id;
  }
}
