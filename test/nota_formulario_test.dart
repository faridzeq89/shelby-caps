import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:pos_boutique/data/local/database.dart';
import 'package:pos_boutique/data/repositories/service_note_repository.dart';
import 'package:pos_boutique/features/sales/service_notes_screen.dart';
import 'package:pos_boutique/services/auth_controller.dart';

import 'widget_test.dart' show seedUser;

/// El formulario de la nota trae descuento ($ / %) y anticipo opcional, como
/// pidió el cliente al ver que no estaban (dic 2026).
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await seedUser(db, name: 'Dueño', role: UserRole.admin, pin: '5678');
    await db.into(db.locations).insert(LocationsCompanion.insert(name: 'P'));
  });
  tearDown(() => db.close());

  Future<void> abrir(WidgetTester tester) async {
    tester.view.physicalSize = const Size(700, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final auth = AuthController(db);
    await auth.loginWithPin('5678');
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppDatabase>.value(value: db),
          ChangeNotifierProvider<AuthController>.value(value: auth),
        ],
        child: const MaterialApp(home: ServiceNotesScreen(nueva: true)),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder campo(String label) => find.widgetWithText(TextField, label);

  testWidgets('descuento en % y anticipo se guardan al crear la nota', (
    tester,
  ) async {
    await abrir(tester);
    expect(find.text('Nueva nota de servicio'), findsOneWidget);
    expect(campo('Descuento (opcional)'), findsOneWidget);
    expect(campo('Anticipo (opcional)'), findsOneWidget);

    await tester.enterText(campo('Nombre'), 'Isidro');
    await tester.enterText(campo('Precio por pieza'), '500');
    await tester.tap(find.text('%'));
    await tester.pumpAndSettle();
    await tester.enterText(campo('Descuento (opcional)'), '10');
    await tester.pumpAndSettle();
    expect(find.text('= −\$50.00'), findsOneWidget);
    expect(
      find.text('\$450.00'),
      findsOneWidget,
      reason: 'total con descuento',
    );

    await tester.enterText(campo('Anticipo (opcional)'), '200');
    await tester.pumpAndSettle();
    expect(find.text('Resta \$250.00'), findsOneWidget);

    await tester.ensureVisible(find.text('Crear nota'));
    await tester.tap(find.text('Crear nota'));
    await tester.pump(const Duration(seconds: 1));

    final repo = ServiceNoteRepository(db);
    final nota = (await repo.all()).single;
    expect(nota.priceCents, 50000);
    expect(nota.discountCents, 5000);
    expect(serviceNoteNetTotal(nota), 45000);
    final pago = await repo.paymentOf(nota);
    expect(pago.status, ServicePayStatus.abono);
    expect(pago.paidCents, 20000);
    expect(pago.remainingCents, 25000);
    // El anticipo entró a ventas (corte de caja).
    final ventas = await db.select(db.sales).get();
    expect(ventas.single.totalCents, 20000);
  });

  testWidgets('sin anticipo la nota queda pendiente y no se cobra nada', (
    tester,
  ) async {
    await abrir(tester);
    await tester.enterText(campo('Nombre'), 'Ana');
    await tester.ensureVisible(find.text('Crear nota'));
    await tester.tap(find.text('Crear nota'));
    await tester.pump(const Duration(seconds: 1));

    final repo = ServiceNoteRepository(db);
    final nota = (await repo.all()).single;
    expect((await repo.paymentOf(nota)).status, ServicePayStatus.pendiente);
    expect(await db.select(db.sales).get(), isEmpty);
  });

  testWidgets('no deja un anticipo mayor al total', (tester) async {
    await abrir(tester);
    await tester.enterText(campo('Nombre'), 'Ana');
    await tester.enterText(campo('Precio por pieza'), '100');
    await tester.enterText(campo('Anticipo (opcional)'), '150');
    await tester.ensureVisible(find.text('Crear nota'));
    await tester.tap(find.text('Crear nota'));
    await tester.pumpAndSettle();
    expect(find.text('El anticipo no puede pasar del total'), findsOneWidget);
    expect(await ServiceNoteRepository(db).all(), isEmpty);
  });

  testWidgets('Cancelar nota desde el detalle la deja CANCELADA', (
    tester,
  ) async {
    final repo = ServiceNoteRepository(db);
    final n = await repo.create(
      customerName: 'Luis',
      items: const [ServiceItem(itemType: ServiceItemType.tenis)],
    );
    tester.view.physicalSize = const Size(700, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final auth = AuthController(db);
    await auth.loginWithPin('5678');
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppDatabase>.value(value: db),
          ChangeNotifierProvider<AuthController>.value(value: auth),
        ],
        child: MaterialApp(home: ServiceNotesScreen(abrir: n.id)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('cancelar-nota')));
    await tester.tap(find.byKey(const Key('cancelar-nota')));
    await tester.pumpAndSettle();
    expect(
      find.text('No dejó anticipo: solo se cancela la nota.'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Cancelar nota'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect((await repo.byId(n.id))!.cancelledAt, isNotNull);
    expect(find.text('Cancelada'), findsWidgets);
  });
}
