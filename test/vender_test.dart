import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pos_boutique/app.dart';
import 'package:pos_boutique/data/local/database.dart';
import 'package:pos_boutique/data/repositories/catalog_repository.dart';
import 'package:pos_boutique/services/auth_controller.dart';

import 'widget_test.dart' show seedUser;

/// Vender (modelo A): mismo cobro de siempre, otro acomodo.
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await seedUser(db, name: 'Dueño', role: UserRole.admin, pin: '5678');
  });
  tearDown(() => db.close());

  Future<void> abrirVender(WidgetTester tester,
      {Size size = const Size(700, 1400)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final auth = AuthController(db);
    await auth.loginWithPin('5678');
    await tester.pumpWidget(BoutiquePosApp(auth: auth, db: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vender').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Venta de productos'));
    await tester.pumpAndSettle();
  }

  testWidgets('arriba se elige Venta o Cotización', (tester) async {
    await abrirVender(tester);
    expect(find.text('VENTA'), findsOneWidget);
    await tester.tap(find.descendant(
        of: find.byType(SegmentedButton<bool>),
        matching: find.text('Cotización')));
    await tester.pumpAndSettle();
    expect(find.text('COTIZACIÓN'), findsOneWidget);
    await tester.tap(find.descendant(
        of: find.byType(SegmentedButton<bool>), matching: find.text('Venta')));
    await tester.pumpAndSettle();
    expect(find.text('VENTA'), findsOneWidget);
  });

  testWidgets('el menú ⋮ trae Devoluciones y Tarjetas de regalo',
      (tester) async {
    await abrirVender(tester);
    await tester.tap(find.byTooltip('Más opciones de venta'));
    await tester.pumpAndSettle();
    expect(find.text('Devoluciones'), findsOneWidget);
    expect(find.text('Tarjetas de regalo'), findsOneWidget);
    await tester.tap(find.text('Devoluciones'));
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsOneWidget,
        reason: 'se abrió la pantalla de devoluciones encima');
  });

  testWidgets('teléfono: "Ver carrito" abajo junto al total', (tester) async {
    await abrirVender(tester);
    expect(find.textContaining('Ver carrito'), findsOneWidget);
  });

  testWidgets('tablet: Cotizar, Apartar y Cobrar a la vista', (tester) async {
    await abrirVender(tester, size: const Size(1300, 900));
    for (final t in ['Cotizar', 'Apartar', 'Cobrar']) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
  });

  testWidgets('Apartar manda el carrito a un apartado nuevo', (tester) async {
    final actor = await (db.select(db.profiles)).getSingle();
    final repo = CatalogRepository(db);
    final loc =
        await db.into(db.locations).insert(LocationsCompanion.insert(name: 'P'));
    final cat = await repo.createCategory(actor, 'Gorras');
    await repo.createSimpleProduct(actor,
        name: 'Gorra roja',
        categoryId: cat,
        basePriceCents: 45000,
        initialStock: 5,
        locationId: loc);
    await abrirVender(tester, size: const Size(1300, 900));
    await tester.tap(find.text('Gorra roja').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Elegir'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apartar'));
    await tester.pumpAndSettle();
    expect(find.text('Nuevo apartado'), findsOneWidget);
    expect(find.textContaining('Gorra roja'), findsWidgets);
  });
}
