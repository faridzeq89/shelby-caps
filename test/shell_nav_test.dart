import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:pos_boutique/app.dart';
import 'package:pos_boutique/data/local/database.dart';
import 'package:pos_boutique/features/home/home_screen.dart';
import 'package:pos_boutique/features/sales/sale_screen.dart';
import 'package:pos_boutique/services/auth_controller.dart';
import 'package:pos_boutique/services/sale_handoff.dart';

import 'widget_test.dart' show seedUser;

/// La barra del modelo A: cinco pestañas fijas, abajo en teléfono y de lado
/// desde 840 px. Lo que no puede pasar al cambiar la navegación: perder un
/// carrito a medias o que "Pasar a venta" deje de llevar a Vender.
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await seedUser(db, name: 'Dueño', role: UserRole.admin, pin: '5678');
  });
  tearDown(() => db.close());

  Future<void> abrir(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final auth = AuthController(db);
    await auth.loginWithPin('5678');
    await tester.pumpWidget(BoutiquePosApp(auth: auth, db: db));
    await tester.pumpAndSettle();
  }

  testWidgets('en teléfono la barra va abajo', (tester) async {
    await abrir(tester, const Size(700, 1400));
    expect(find.byType(NavigationRail), findsNothing);
    for (final t in ['Inicio', 'Vender', 'Pedidos', 'Productos', 'Más']) {
      expect(find.text(t), findsWidgets, reason: t);
    }
    expect(find.byIcon(Icons.menu), findsOneWidget,
        reason: 'solo el ícono de la pestaña Más, ya no la hamburguesa');
  });

  testWidgets('desde 840 px va de lado', (tester) async {
    await abrir(tester, const Size(1280, 800));
    expect(find.byType(NavigationRail), findsOneWidget);
  });

  testWidgets('el carrito sobrevive al cambiar de pestaña', (tester) async {
    await abrir(tester, const Size(700, 1400));
    await tester.tap(find.text('Vender').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Venta de productos'));
    await tester.pumpAndSettle();
    // El carrito vive en el estado de SaleScreen: si el estado es el mismo
    // objeto después de ir y volver, el carrito sigue ahí.
    final antes = tester.state<SaleScreenState>(
        find.byType(SaleScreen, skipOffstage: false));

    await tester.tap(find.text('Productos').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vender').last);
    await tester.pumpAndSettle();

    final despues = tester.state<SaleScreenState>(
        find.byType(SaleScreen, skipOffstage: false));
    expect(identical(antes, despues), isTrue);
  });

  testWidgets('pasar una cotización a venta salta a Vender', (tester) async {
    await abrir(tester, const Size(700, 1400));
    expect(find.text('VENTA'), findsNothing, reason: 'arranca en Inicio');

    tester
        .element(find.byType(HomeScreen))
        .read<SaleHandoff>()
        .send(Quote(
          id: 999,
          folio: 'C-0999',
          status: QuoteStatus.open,
          subtotalCents: 100,
          totalCents: 100,
          createdAt: DateTime(2026, 12, 11),
        ));
    await tester.pumpAndSettle();

    expect(find.text('VENTA'), findsOneWidget);
  });
}
