import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pos_boutique/app.dart';
import 'package:pos_boutique/core/pin_hash.dart';
import 'package:pos_boutique/data/local/database.dart';
import 'package:pos_boutique/features/auth/account_login_screen.dart';
import 'package:pos_boutique/features/auth/pin_login_screen.dart';
import 'package:pos_boutique/services/auth_controller.dart';
import 'package:pos_boutique/services/cloud_backup_service.dart';

/// Cuenta del negocio con varios equipos (29 nov 2026). Lo que NO puede pasar:
/// que un equipo baje datos encima de cambios que no ha subido, ni encima de
/// los datos de un equipo que nunca se sincronizó (el iPhone del cliente con
/// su respaldo viejo de septiembre en la nube).
void main() {
  // Dic 2026: bajar la base por un nombre fijo dejaba que el navegador
  // contestara con una copia de hasta una hora antes, y se perdían notas y
  // ventas. Cada versión tiene ahora su propio archivo.
  group('copias por versión', () {
    test('cada versión vive en su propio archivo de la cuenta', () {
      expect(versionedDbObject('u1', 'r1'), 'u/u1/db/r1.sqlite');
      expect(
        versionedDbObject('u1', 'r1'),
        isNot(versionedDbObject('u1', 'r2')),
      );
    });

    test('al podar se quedan la actual y las más recientes', () {
      final files = [
        ('a.sqlite', '2026-12-15T10:00:00Z'),
        ('b.sqlite', '2026-12-15T11:00:00Z'),
        ('c.sqlite', '2026-12-15T12:00:00Z'),
        ('d.sqlite', '2026-12-15T13:00:00Z'),
        ('e.sqlite', '2026-12-15T14:00:00Z'),
      ];
      expect(
        versionsToPrune(files, current: 'e'),
        unorderedEquals(['a.sqlite', 'b.sqlite']),
      );
    });

    test('la actual nunca se borra aunque sea la más vieja', () {
      final files = [
        ('a.sqlite', '2026-12-15T10:00:00Z'),
        ('b.sqlite', '2026-12-15T11:00:00Z'),
        ('c.sqlite', '2026-12-15T12:00:00Z'),
        ('d.sqlite', '2026-12-15T13:00:00Z'),
      ];
      final out = versionsToPrune(files, current: 'a');
      expect(out, isNot(contains('a.sqlite')));
      expect(out, ['b.sqlite']);
    });

    test('con pocas copias no se borra nada', () {
      expect(versionsToPrune([('a.sqlite', null)], current: 'a'), isEmpty);
    });
  });

  group('decideSync', () {
    SyncAction d(
      String? remote,
      String? mine, {
      bool pending = false,
      bool hasLocal = false,
    }) => decideSync(
      remote: remote,
      mine: mine,
      pending: pending,
      hasLocal: hasLocal,
    );

    test('cuenta vacía: el equipo con datos la puebla', () {
      expect(d(null, null, hasLocal: true), SyncAction.upload);
      expect(d(null, null), SyncAction.nothing);
    });

    test('nube igual a la mía: sube solo si hay cambios', () {
      expect(d('r1', 'r1'), SyncAction.nothing);
      expect(d('r1', 'r1', pending: true, hasLocal: true), SyncAction.upload);
    });

    test('otro equipo subió y aquí no hay cambios: baja', () {
      expect(d('r2', 'r1', hasLocal: true), SyncAction.download);
    });

    test('equipo nuevo y vacío: baja los datos de la cuenta', () {
      expect(d('r2', null), SyncAction.download);
    });

    test('otro equipo subió y aquí hay cambios sin subir: pregunta', () {
      expect(d('r2', 'r1', pending: true, hasLocal: true), SyncAction.conflict);
    });

    test('equipo con datos que nunca se sincronizó: pregunta, no pisa', () {
      expect(d('r2', null, hasLocal: true), SyncAction.conflict);
    });

    test('respaldo viejo (sin versión) y equipo con datos: gana el equipo, '
        'y lo de la nube se guarda', () {
      expect(
        d(CloudBackupService.legacyRev, null, hasLocal: true),
        SyncAction.uploadKeepingCloud,
      );
    });

    test('respaldo viejo y equipo vacío: baja el respaldo', () {
      expect(d(CloudBackupService.legacyRev, null), SyncAction.download);
    });
  });

  group('entrar con la cuenta', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    test('entra como el dueño y no pide cambiar el PIN de fábrica', () async {
      final auth = AuthController(db);
      await auth.ensureSeedAdmin(); // admin con PIN 1234 y cambio obligatorio
      expect(await auth.loginAsOwner(), isTrue);
      expect(auth.isAdmin, isTrue);
      expect(auth.viaAccount, isTrue);
      expect(auth.mustChangePin, isFalse);

      auth.logout();
      expect(auth.viaAccount, isFalse);
      // Con PIN sí se sigue pidiendo el cambio.
      expect(await auth.loginWithPin('1234'), isTrue);
      expect(auth.mustChangePin, isTrue);
    });

    test('sin administrador activo no entra', () async {
      final salt = PinHash.generateSalt();
      await db.insertProfile(
        ProfilesCompanion.insert(
          name: 'Cajero',
          role: UserRole.cashier,
          pinSalt: salt,
          pinHash: PinHash.hash('5555', salt),
        ),
      );
      expect(await AuthController(db).loginAsOwner(), isFalse);
    });
  });

  group('puerta de la app', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    Future<void> abrir(WidgetTester tester, CloudBackupService backup) async {
      final auth = AuthController(db);
      await tester.runAsync(auth.ensureSeedAdmin);
      await tester.pumpWidget(
        BoutiquePosApp(auth: auth, db: db, backup: backup),
      );
      await tester.pump();
    }

    testWidgets('con nube y sin sesión pide correo y contraseña', (
      tester,
    ) async {
      final backup = CloudBackupService(db, enabled: false)
        ..cloudAvailable = true;
      await abrir(tester, backup);
      expect(find.byType(AccountLoginScreen), findsOneWidget);
      expect(find.text('Entrar'), findsOneWidget);
    });

    testWidgets('sin internet se puede entrar con PIN', (tester) async {
      final backup = CloudBackupService(db, enabled: false)
        ..cloudAvailable = true;
      await abrir(tester, backup);
      await tester.ensureVisible(find.text('Sin internet: entrar con PIN'));
      await tester.tap(find.text('Sin internet: entrar con PIN'));
      await tester.pump();
      expect(find.byType(PinLoginScreen), findsOneWidget);
    });

    testWidgets('sin nube sigue el PIN de siempre', (tester) async {
      await abrir(tester, CloudBackupService(db, enabled: false));
      expect(find.byType(PinLoginScreen), findsOneWidget);
      expect(find.byType(AccountLoginScreen), findsNothing);
    });
  });
}
