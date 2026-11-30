import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';

import '../core/pin_hash.dart';
import '../data/local/database.dart';

/// Estado de sesión del mostrador: quién está adentro y con qué rol.
class AuthController extends ChangeNotifier {
  AuthController(this._db);

  final AppDatabase _db;

  Profile? _currentUser;
  Profile? get currentUser => _currentUser;
  bool get isLoggedIn => _currentUser != null;
  /// El cambio de PIN obligatorio solo aplica a quien entró con PIN: con la
  /// cuenta del negocio la llave es la contraseña.
  bool get mustChangePin =>
      !_viaAccount && (_currentUser?.mustChangePin ?? false);

  /// ¿Se entró con la cuenta del negocio (correo y contraseña)?
  bool get viaAccount => _viaAccount;
  bool _viaAccount = false;
  bool get isAdmin => _currentUser?.role == UserRole.admin;

  /// Crea el administrador inicial en el primer arranque: PIN **1234** que se
  /// obliga a cambiar en el primer login.
  Future<void> ensureSeedAdmin() async {
    final existing = await _db.allProfiles();
    if (existing.isNotEmpty) return;
    final salt = PinHash.generateSalt();
    await _db.insertProfile(
      ProfilesCompanion.insert(
        name: 'Administrador',
        role: UserRole.admin,
        pinSalt: salt,
        pinHash: PinHash.hash('1234', salt),
        mustChangePin: const Value(true),
      ),
    );
  }

  /// Intenta iniciar sesión con [pin]. Devuelve `true` si algún perfil activo
  /// coincide.
  Future<bool> loginWithPin(String pin) async {
    for (final profile in await _db.activeProfiles()) {
      if (PinHash.verify(pin, profile.pinSalt, profile.pinHash)) {
        _currentUser = profile;
        notifyListeners();
        return true;
      }
    }
    return false;
  }

  /// Verifica un PIN de gerente/admin para autorizar una acción (descuento
  /// grande, cancelación) sin cerrar la sesión del cajero. Devuelve el perfil
  /// autorizante o null.
  Future<Profile?> verifyPrivilegedPin(String pin) async {
    for (final profile in await _db.activeProfiles()) {
      final privileged =
          profile.role == UserRole.admin || profile.role == UserRole.manager;
      if (privileged && PinHash.verify(pin, profile.pinSalt, profile.pinHash)) {
        return profile;
      }
    }
    return null;
  }

  /// Cambia el PIN del usuario en sesión y limpia la bandera [mustChangePin].
  Future<void> changePin(String newPin) async {
    final user = _currentUser;
    if (user == null) return;
    final salt = PinHash.generateSalt();
    final updated = user.copyWith(
      pinSalt: salt,
      pinHash: PinHash.hash(newPin, salt),
      mustChangePin: false,
    );
    await _db.updateProfile(updated);
    _currentUser = updated;
    notifyListeners();
  }

  /// Entra **sin PIN**. Solo para el acceso directo que el dueño configura en
  /// Ajustes → Acceso (ver `SessionSettings`): el resto de la app siempre pasa
  /// por [loginWithPin]. No se expone en ninguna pantalla de captura.
  void loginAs(Profile profile) {
    _currentUser = profile;
    notifyListeners();
  }

  /// Entra como el dueño (primer administrador activo) tras iniciar sesión con
  /// la cuenta del negocio. Es el mismo criterio de CloudFix: quien tiene la
  /// contraseña de la cuenta es el dueño; los PIN siguen para autorizar.
  Future<bool> loginAsOwner() async {
    final perfiles = await _db.activeProfiles();
    Profile? owner;
    for (final p in perfiles) {
      if (p.role == UserRole.admin) {
        owner = p;
        break;
      }
    }
    if (owner == null) return false;
    _currentUser = owner;
    _viaAccount = true;
    notifyListeners();
    return true;
  }

  void logout() {
    _currentUser = null;
    _viaAccount = false;
    notifyListeners();
  }
}
