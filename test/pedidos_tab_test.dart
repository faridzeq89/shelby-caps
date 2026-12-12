import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pos_boutique/app.dart';
import 'package:pos_boutique/data/local/database.dart';
import 'package:pos_boutique/data/repositories/service_note_repository.dart';
import 'package:pos_boutique/services/auth_controller.dart';

import 'widget_test.dart' show seedUser;

/// Pestaña Pedidos: una lista de lo que está en curso, que abre los detalles
/// de siempre.
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await seedUser(db, name: 'Dueño', role: UserRole.admin, pin: '5678');
  });
  tearDown(() => db.close());

  Future<void> abrirPedidos(WidgetTester tester) async {
    tester.view.physicalSize = const Size(700, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final auth = AuthController(db);
    await auth.loginWithPin('5678');
    await tester.pumpWidget(BoutiquePosApp(auth: auth, db: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pedidos').last);
    await tester.pumpAndSettle();
  }

  testWidgets('sin nada en curso lo dice', (tester) async {
    await abrirPedidos(tester);
    expect(find.text('Todos (0)'), findsOneWidget);
    expect(find.text('Nada en curso'), findsOneWidget);
  });

  testWidgets('una nota sin cobrar sale en la lista y abre su detalle',
      (tester) async {
    final nota = await ServiceNoteRepository(db).create(
      customerName: 'Luis Pérez',
      items: const [ServiceItem(itemType: ServiceItemType.gorra)],
    );
    await abrirPedidos(tester);

    expect(find.text('Todos (1)'), findsOneWidget);
    expect(find.text('Notas (1)'), findsOneWidget);
    expect(find.text('Luis Pérez'), findsOneWidget);
    expect(find.text('En limpieza'), findsOneWidget);
    expect(find.text('Por definir'), findsOneWidget);

    await tester.tap(find.text('Luis Pérez'));
    await tester.pumpAndSettle();
    expect(find.textContaining(nota.folio), findsWidgets,
        reason: 'abre la nota, no solo la lista');
    expect(find.text('Cobrar'), findsWidgets);
  });

  testWidgets('filtrar por Apartados oculta la nota', (tester) async {
    await ServiceNoteRepository(db).create(
      customerName: 'Luis Pérez',
      items: const [ServiceItem(itemType: ServiceItemType.gorra)],
    );
    await abrirPedidos(tester);
    await tester.ensureVisible(find.text('Apartados (0)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apartados (0)'));
    await tester.pumpAndSettle();
    expect(find.text('Luis Pérez'), findsNothing);
    expect(find.text('Nada en curso'), findsOneWidget);
  });

  testWidgets('+ Nuevo ofrece cotización, apartado y nota', (tester) async {
    await abrirPedidos(tester);
    await tester.tap(find.text('Nuevo'));
    await tester.pumpAndSettle();
    for (final t in ['Cotización', 'Apartado', 'Nota de servicio']) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    await tester.tap(find.text('Cotización'));
    await tester.pumpAndSettle();
    expect(find.text('COTIZACIÓN'), findsOneWidget,
        reason: 'lleva a Vender en modo cotización');
  });

  testWidgets('"Ver listas" abre las cuatro listas completas', (tester) async {
    await abrirPedidos(tester);
    await tester.tap(find.byTooltip('Ver listas completas'));
    await tester.pumpAndSettle();
    for (final t in [
      'Recolecciones',
      'Notas de servicio',
      'Apartados',
      'Cotizaciones',
    ]) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
  });
}
