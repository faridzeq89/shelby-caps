import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pos_boutique/features/home/pedidos_hub_screen.dart';
import 'package:pos_boutique/features/home/shell_tabs.dart';

void main() {
  test('son cinco y en el orden del modelo A', () {
    expect(shellTabs.map((t) => t.label),
        ['Inicio', 'Vender', 'Pedidos', 'Productos', 'Más']);
    expect(shellTabs.map((t) => t.tab), ShellTab.values);
  });

  test('Vender sigue en el índice 1', () {
    // SaleHandoff y "Nueva venta" saltan a esta posición del IndexedStack.
    expect(ShellTab.vender.index, 1);
  });

  testWidgets('Pedidos muestra las cinco listas de hoy', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: PedidosHubScreen()));
    for (final t in [
      'Recolecciones',
      'Notas de servicio',
      'Apartados',
      'Cotizaciones',
      'Historial de ventas',
    ]) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
  });
}
