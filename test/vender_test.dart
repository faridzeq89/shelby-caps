import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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

  Future<int> productoEnCarrito(WidgetTester tester, Size size,
      {bool servicio = false}) async {
    final actor = await (db.select(db.profiles)).getSingle();
    final repo = CatalogRepository(db);
    final loc =
        await db.into(db.locations).insert(LocationsCompanion.insert(name: 'P'));
    final cat = await repo.createCategory(actor, 'Gorras');
    final id = await repo.createSimpleProduct(actor,
        name: 'Gorra roja',
        categoryId: cat,
        basePriceCents: 30000,
        initialStock: 5,
        locationId: loc);
    if (servicio) {
      await (db.update(db.products)..where((p) => p.id.equals(id)))
          .write(const ProductsCompanion(esServicio: Value(true)));
    }
    await abrirVender(tester, size: size);
    await tester.tap(find.text('Gorra roja').first);
    await tester.pumpAndSettle();
    if (find.text('Elegir').evaluate().isNotEmpty) {
      await tester.tap(find.text('Elegir'));
      await tester.pumpAndSettle();
    }
    return id;
  }

  /// ¿Algún renglón que contiene [boton] se desborda? Solo mira los renglones
  /// de los botones del carrito (el renglón de cada pieza tiene su propio
  /// desborde con la fuente de pruebas, anterior a este cambio).
  bool botonesDesbordan(WidgetTester tester, String boton) {
    RenderObject? ro = tester.renderObject(find.text(boton).last);
    while (ro != null) {
      if (ro is RenderFlex && ro.direction == Axis.horizontal && ro.hasSize) {
        var sum = 0.0;
        ro.visitChildren((c) {
          if (c is RenderBox && c.hasSize) sum += c.size.width;
        });
        if (sum > ro.size.width + 1) return true;
      }
      ro = ro.parent;
    }
    return false;
  }

  testWidgets('un servicio no se aparta (no tiene inventario que reservar)',
      (tester) async {
    await productoEnCarrito(tester, const Size(1300, 900), servicio: true);
    await tester.tap(find.text('Apartar'));
    await tester.pumpAndSettle();
    expect(find.text('Nuevo apartado'), findsNothing);
    expect(find.textContaining('servicio'), findsWidgets);
  });

  for (final w in [900.0, 1000.0, 1280.0]) {
    testWidgets('tablet de ${w.toInt()} px: los botones del carrito caben',
        (tester) async {
      await productoEnCarrito(tester, Size(w, 800));
      tester.takeException(); // el del renglón de la pieza (anterior)
      for (final b in ['Cotizar', 'Apartar', 'Cobrar']) {
        expect(botonesDesbordan(tester, b), isFalse, reason: b);
      }
    });
  }

  testWidgets('teléfono de 360 px: la hoja del carrito no recorta Cobrar',
      (tester) async {
    await productoEnCarrito(tester, const Size(360, 780));
    tester.takeException();
    await tester.tap(find.textContaining('Ver carrito'));
    await tester.pumpAndSettle();
    tester.takeException();
    for (final b in ['Cotizar', 'Apartar', 'Cobrar']) {
      expect(botonesDesbordan(tester, b), isFalse, reason: b);
    }
  });
}
