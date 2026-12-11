import 'package:flutter_test/flutter_test.dart';

import 'package:pos_boutique/features/home/pedidos.dart';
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

  test('Pedidos junta en una lista las cuatro clases de pedido en curso', () {
    // Antes eran cinco listas separadas; el historial ahora es un botón.
    expect(PedidoTipo.values.map((t) => t.plural),
        ['Recolecciones', 'Notas', 'Apartados', 'Cotizaciones']);
  });
}
