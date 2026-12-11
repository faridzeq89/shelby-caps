import 'package:flutter_test/flutter_test.dart';

import 'package:pos_boutique/features/home/pedidos.dart';

/// Pedidos: una lista de todo lo que está en curso, con filtros y contador.
void main() {
  Pedido p(PedidoTipo t, String folio, DateTime f,
          {PedidoTono tono = PedidoTono.normal}) =>
      Pedido(
        tipo: t,
        folio: folio,
        cliente: 'Cliente',
        estado: 'Estado',
        tono: tono,
        fecha: f,
        accion: 'Acción',
        ref: folio,
      );

  final lista = [
    p(PedidoTipo.nota, 'SV-1', DateTime(2026, 12, 1)),
    p(PedidoTipo.apartado, 'T1-9', DateTime(2026, 12, 20),
        tono: PedidoTono.urgente),
    p(PedidoTipo.cotizacion, 'C-3', DateTime(2026, 12, 5)),
    p(PedidoTipo.nota, 'SV-2', DateTime(2026, 12, 9)),
    p(PedidoTipo.recoleccion, '#4', DateTime(2026, 12, 3),
        tono: PedidoTono.nuevo),
  ];

  test('el contador sale por tipo y en total', () {
    final c = conteoPedidos(lista);
    expect(c[null], 5);
    expect(c[PedidoTipo.nota], 2);
    expect(c[PedidoTipo.apartado], 1);
    expect(c[PedidoTipo.recoleccion], 1);
    expect(c[PedidoTipo.cotizacion], 1);
  });

  test('filtrar por tipo; null = todos', () {
    expect(filtrarPedidos(lista, PedidoTipo.nota).map((x) => x.folio),
        containsAll(['SV-1', 'SV-2']));
    expect(filtrarPedidos(lista, PedidoTipo.nota), hasLength(2));
    expect(filtrarPedidos(lista, null), hasLength(5));
  });

  test('urgente primero, luego lo nuevo, luego lo más reciente', () {
    expect(ordenarPedidos(lista).map((x) => x.folio),
        ['T1-9', '#4', 'SV-2', 'C-3', 'SV-1']);
  });
}
