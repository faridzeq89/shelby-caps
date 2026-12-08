import 'package:flutter_test/flutter_test.dart';

import 'package:pos_boutique/services/pickup_service.dart';

/// Recolección a domicilio (dic 2026): el cliente pide desde la página
/// `web-catalogo/recoleccion/`, el POS ve la solicitud y avanza su estatus.
void main() {
  // Forma exacta de una fila de `list_pickup_requests` (SQL 0016), con un
  // artículo bajo cotización y extras.
  final row = <String, dynamic>{
    'id': 'cfc7f29d-0ed6-4a95-a711-535701a9586a',
    'number': 3,
    'customer_name': 'Cliente de prueba',
    'whatsapp': '8990000000',
    'address': 'Calle 123, Centro',
    'maps_url': 'https://www.google.com/maps?q=26.08,-98.29',
    'pickup_date': '2026-12-09',
    'pickup_slot': '12:00 - 3:00 p. m.',
    'items': [
      {
        'key': 'tenis_gamuza',
        'name': 'Tenis gamuza',
        'category': 'Tenis',
        'qty': 2,
        'unit_cents': 25000,
        'line_cents': 70000,
        'extras': [
          {
            'key': 'ext_blanqueo',
            'name': 'Blanqueamiento de suela',
            'unit_cents': 10000
          }
        ],
      },
      {
        'key': 'bolsa',
        'name': 'Bolsa',
        'category': 'Bolsas',
        'qty': 1,
        'unit_cents': null,
        'line_cents': null,
        'extras': [],
      },
    ],
    'item_count': 3,
    'delivery': true,
    'pickup_fee_cents': 10000,
    'delivery_fee_cents': 10000,
    'total_cents': 90000,
    'needs_quote': true,
    'payment_method': 'transferencia',
    'notes': null,
    'status': 'limpieza',
    'created_at': '2026-12-08T07:05:17.677696+00:00',
  };

  test('lee una fila de list_pickup_requests', () {
    final r = PickupRequest.fromJson(row);
    expect(r.number, 3);
    expect(r.pickupDate, DateTime(2026, 12, 9));
    expect(r.items, hasLength(2));
    expect(r.items.first.extras.single.name, 'Blanqueamiento de suela');
    expect(r.items.first.lineCents, 70000);
    expect(r.items.last.lineCents, isNull, reason: 'bolsa = por cotizar');
    expect(r.needsQuote, isTrue);
    expect(r.status, PickupStatus.limpieza);
    expect(r.notes, isNull);
  });

  test('un estatus desconocido no tumba la lista', () {
    expect(PickupStatus.parse('algo_nuevo'), PickupStatus.recibida);
    expect(PickupStatus.parse(null), PickupStatus.recibida);
  });

  test('los valores coinciden con el check de SQL 0016', () {
    expect(PickupStatus.values.map((s) => s.value), [
      'recibida',
      'en_camino',
      'limpieza',
      'lista',
      'en_entrega',
      'entregada',
      'cancelada',
    ]);
  });

  group('siguiente estatus', () {
    List<PickupStatus> recorrido({required bool delivery}) {
      var s = PickupStatus.recibida;
      final path = <PickupStatus>[s];
      for (var n = s.next(delivery: delivery);
          n != null;
          n = s.next(delivery: delivery)) {
        path.add(n);
        s = n;
      }
      return path;
    }

    test('con entrega a domicilio recorre los 6 pasos', () {
      expect(recorrido(delivery: true), [
        PickupStatus.recibida,
        PickupStatus.enCamino,
        PickupStatus.limpieza,
        PickupStatus.lista,
        PickupStatus.enEntrega,
        PickupStatus.entregada,
      ]);
    });

    test('sin entrega se salta "en proceso de entrega"', () {
      expect(recorrido(delivery: false), isNot(contains(PickupStatus.enEntrega)));
      expect(PickupStatus.lista.next(delivery: false), PickupStatus.entregada);
    });

    test('entregada y cancelada ya no avanzan ni cuentan como pendientes', () {
      expect(PickupStatus.entregada.next(delivery: true), isNull);
      expect(PickupStatus.cancelada.next(delivery: true), isNull);
      expect(PickupStatus.entregada.isOpen, isFalse);
      expect(PickupStatus.cancelada.isOpen, isFalse);
      expect(PickupStatus.lista.isOpen, isTrue);
    });
  });
}
