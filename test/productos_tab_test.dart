import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pos_boutique/app.dart';
import 'package:pos_boutique/data/local/database.dart';
import 'package:pos_boutique/data/repositories/catalog_repository.dart';
import 'package:pos_boutique/services/auth_controller.dart';

import 'widget_test.dart' show seedUser;

/// Productos (modelo A): catálogo e inventario juntos — existencia a la vista,
/// filtro "Poco stock", operaciones arriba y lo raro en el menú ⋮.
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await seedUser(db, name: 'Dueño', role: UserRole.admin, pin: '5678');
    final actor = await (db.select(db.profiles)).getSingle();
    final repo = CatalogRepository(db);
    final loc =
        await db.into(db.locations).insert(LocationsCompanion.insert(name: 'P'));
    final cat = await repo.createCategory(actor, 'Gorras');
    await repo.createSimpleProduct(actor,
        name: 'Gorra llena',
        categoryId: cat,
        basePriceCents: 30000,
        initialStock: 40,
        locationId: loc);
    await repo.createSimpleProduct(actor,
        name: 'Gorra casi agotada',
        categoryId: cat,
        basePriceCents: 30000,
        initialStock: 1,
        locationId: loc);
  });
  tearDown(() => db.close());

  Future<void> abrirProductos(WidgetTester tester, {String pin = '5678'}) async {
    tester.view.physicalSize = const Size(700, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final auth = AuthController(db);
    await auth.loginWithPin(pin);
    await tester.pumpWidget(BoutiquePosApp(auth: auth, db: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Productos').last);
    await tester.pumpAndSettle();
  }

  testWidgets('arriba: Recibir, Ajustar y Contar', (tester) async {
    await abrirProductos(tester);
    for (final t in ['Recibir', 'Ajustar', 'Contar']) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
  });

  testWidgets('"Poco stock" deja solo lo que hay que reabastecer',
      (tester) async {
    await abrirProductos(tester);
    expect(find.text('Gorra llena'), findsOneWidget);
    await tester.tap(find.text('Poco stock (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Gorra llena'), findsNothing);
    expect(find.text('Gorra casi agotada'), findsOneWidget);
  });

  testWidgets('Categorías e Importar viven en el menú ⋮', (tester) async {
    await abrirProductos(tester);
    expect(find.byTooltip('Categorías'), findsNothing);
    await tester.tap(find.byTooltip('Más opciones'));
    await tester.pumpAndSettle();
    expect(find.text('Categorías'), findsOneWidget);
    expect(find.text('Importar desde CSV/Excel'), findsOneWidget);
  });

  testWidgets('un cajero ve las operaciones pero no las puede usar',
      (tester) async {
    await seedUser(db, name: 'Caja', role: UserRole.cashier, pin: '1111');
    await abrirProductos(tester, pin: '1111');
    final recibir = tester.widget<OutlinedButton>(find.ancestor(
        of: find.text('Recibir'), matching: find.byType(OutlinedButton)));
    expect(recibir.onPressed, isNull);
  });
}
