import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pos_boutique/app.dart';
import 'package:pos_boutique/core/palette.dart';
import 'package:pos_boutique/core/theme.dart';
import 'package:pos_boutique/core/ui_kit.dart';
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

  testWidgets('un cajero no ve "Editar" en Accesos', (tester) async {
    await seedUser(db, name: 'Caja', role: UserRole.cashier, pin: '1111');
    tester.view.physicalSize = const Size(700, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final auth = AuthController(db);
    await auth.loginWithPin('1111');
    await tester.pumpWidget(BoutiquePosApp(auth: auth, db: db));
    await tester.pumpAndSettle();
    expect(find.text('Accesos'), findsOneWidget);
    expect(find.text('Editar'), findsNothing,
        reason: 'los accesos son del dueño; antes solo él los editaba');
  });

  // Un botón de texto dentro de la tarjeta destacada tiene que leerse sobre
  // ella: en claro la tarjeta es negra y el tema pinta los TextButton negros.
  for (final p in [Palette.light, Palette.dark]) {
    testWidgets(
        'botón de texto legible en la tarjeta (${p.isDark ? 'oscuro' : 'claro'})',
        (tester) async {
      AppColors.apply(p);
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(p),
        home: Scaffold(
          body: InverseCard(
            child: TextButton(
                onPressed: () {}, child: const Text('Ver balance')),
          ),
        ),
      ));
      final texto = tester
          .renderObject<RenderParagraph>(find.text('Ver balance'))
          .text
          .style!
          .color!;
      final fondo = p.isDark ? p.raised : p.ink;
      expect(Palette.contrast(texto, fondo), greaterThanOrEqualTo(4.5));
    });
  }
}
