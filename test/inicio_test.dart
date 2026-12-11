import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pos_boutique/app.dart';
import 'package:pos_boutique/data/local/database.dart';
import 'package:pos_boutique/data/repositories/service_note_repository.dart';
import 'package:pos_boutique/services/auth_controller.dart';

import 'widget_test.dart' show seedUser;

/// Inicio del modelo A: tarjeta del día, Por atender y Accesos.
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await seedUser(db, name: 'Ana López', role: UserRole.admin, pin: '5678');
  });
  tearDown(() => db.close());

  Future<void> abrir(WidgetTester tester) async {
    tester.view.physicalSize = const Size(700, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final auth = AuthController(db);
    await auth.loginWithPin('5678');
    await tester.pumpWidget(BoutiquePosApp(auth: auth, db: db));
    await tester.pumpAndSettle();
  }

  testWidgets('sin pendientes dice "Todo al día" y saluda por nombre',
      (tester) async {
    await abrir(tester);
    expect(find.textContaining(', Ana'), findsOneWidget);
    expect(find.text('Ventas de hoy'), findsOneWidget);
    expect(find.text('Nueva venta'), findsOneWidget);
    expect(find.text('Por atender'), findsOneWidget);
    expect(find.text('Todo al día'), findsOneWidget);
  });

  testWidgets('una nota sin cobrar aparece y lleva a Notas de servicio',
      (tester) async {
    await ServiceNoteRepository(db).create(
      customerName: 'Luis',
      items: const [ServiceItem(itemType: ServiceItemType.tenis)],
    );
    await abrir(tester);

    expect(find.text('Todo al día'), findsNothing);
    final aviso = find.text('1 nota de servicio sin cobrar');
    expect(aviso, findsOneWidget);
    await tester.tap(aviso);
    await tester.pumpAndSettle();
    expect(find.text('Notas de servicio'), findsWidgets);
  });

  testWidgets('Accesos de fábrica, con botón Editar', (tester) async {
    await abrir(tester);
    await tester.ensureVisible(find.text('Editar'));
    await tester.pumpAndSettle();
    for (final l in ['Cotizar', 'Clientes', 'Balance']) {
      expect(find.text(l), findsWidgets, reason: l);
    }
    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    expect(find.text('Accesos de Inicio'), findsOneWidget);
  });
}
