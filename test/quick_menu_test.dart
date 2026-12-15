import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pos_boutique/data/local/database.dart';
import 'package:pos_boutique/features/home/quick_destinations.dart';
import 'package:pos_boutique/features/home/shell_tabs.dart';
import 'package:pos_boutique/features/sales/sales_history_screen.dart';
import 'package:pos_boutique/services/quick_menu.dart';

/// La barra de abajo la decide el dueño. Lo que no puede pasar: que se quede
/// sin botones, que pierda la configuración al reabrir, o que un id viejo de
/// una versión anterior tumbe la pantalla.
void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('de fábrica salen los accesos de siempre', () async {
    final menu = QuickMenu(db);
    await menu.load();

    expect(menu.ids, ['vender', 'cotizaciones', 'clientes', 'balance']);
  });

  test('la configuración sobrevive a reabrir la app', () async {
    await QuickMenu(db).save(['vender', 'apartados', 'clientes']);

    final otra = QuickMenu(db); // como si la app arrancara de nuevo
    await otra.load();
    expect(otra.ids, ['vender', 'apartados', 'clientes']);
  });

  test('una barra vacía vuelve a lo de fábrica', () async {
    final menu = QuickMenu(db);
    await menu.save([]);

    expect(
      menu.ids,
      QuickMenu.defaults,
      reason: 'sin botones el dueño se quedaría sin forma de navegar',
    );
  });

  test('todos los ids guardables existen de verdad', () {
    for (final d in quickDestinations) {
      expect(destinationById(d.id), isNotNull);
    }
    for (final id in QuickMenu.defaults) {
      expect(
        destinationById(id),
        isNotNull,
        reason: 'lo de fábrica tiene que existir',
      );
    }
  });

  test('un id desconocido se ignora sin romper', () async {
    final menu = QuickMenu(db);
    await menu.save(['vender', 'esto-ya-no-existe', 'balance']);

    final resueltos = menu.ids
        .map(destinationById)
        .whereType<QuickDestination>()
        .toList();
    expect(resueltos.map((d) => d.id), ['vender', 'balance']);
  });

  test('Vender y Productos llevan a su pestaña; lo demás abre pantalla', () {
    expect(
      destinationById('vender')!.isTab,
      isTrue,
      reason: 'el carrito vive en la pestaña',
    );
    expect(destinationById('inventario')!.label, 'Productos');
    expect(destinationById('inventario')!.isTab, isTrue);
    expect(
      destinationById('balance')!.isTab,
      isFalse,
      reason: 'Reportes ya no es pestaña: se abre encima',
    );
    expect(destinationById('cotizaciones')!.isTab, isFalse);
  });

  test('Pedidos lleva a su pestaña y Ventas abre el historial', () {
    expect(destinationById('pedidos')!.tab, ShellTab.pedidos);
    final ventas = destinationById('historial')!;
    expect(ventas.isTab, isFalse);
    expect(ventas.builder!(), isA<SalesHistoryScreen>());
    expect(ventas.adminOnly, isFalse, reason: 'un cajero también reimprime');
  });

  test('una config vieja con "inicio" no lo muestra en Accesos', () async {
    final menu = QuickMenu(db);
    await menu.save(['inicio', 'vender', 'inventario', 'balance']);
    expect(accesosVisibles(menu.ids, isAdmin: true).map((d) => d.id), [
      'vender',
      'inventario',
      'balance',
    ]);
  });

  test('un cajero no ve accesos solo de dueño', () {
    final ids = ['vender', 'gastos', 'clientes'];
    expect(accesosVisibles(ids, isAdmin: false).map((d) => d.id), [
      'vender',
      'clientes',
    ]);
    expect(accesosVisibles(ids, isAdmin: true).map((d) => d.id), [
      'vender',
      'gastos',
      'clientes',
    ]);
  });
}
