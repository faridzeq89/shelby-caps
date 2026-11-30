import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pos_boutique/data/local/database.dart';
import 'package:pos_boutique/data/repositories/service_note_repository.dart';
import 'package:pos_boutique/features/sales/service_note_ticket.dart';

/// Pedido del cliente del 29 nov 2026: cada pieza de la nota lleva **su
/// servicio y su precio** (cuando dejan varias, que sepa cuánto cuesta cada
/// una) y la nota trae **fecha de entrega**. El total es la suma.
void main() {
  late AppDatabase db;
  late ServiceNoteRepository notas;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    notas = ServiceNoteRepository(db);
  });
  tearDown(() => db.close());

  test('el total es la suma de precio × cantidad de cada pieza', () async {
    final n = await notas.create(
      customerName: 'Dulce',
      items: const [
        ServiceItem(itemType: ServiceItemType.tenis, priceCents: 17000, qty: 2),
        ServiceItem(itemType: ServiceItemType.bolsa, priceCents: 30000),
      ],
    );
    expect(n.priceCents, 17000 * 2 + 30000);
    final piezas = serviceNoteItems(n);
    expect(piezas.map((p) => p.priceCents), [17000, 30000]);
    expect(piezas.first.lineTotalCents, 34000);
  });

  test('si una pieza no tiene precio, el total queda por definir', () async {
    final n = await notas.create(
      customerName: 'Dulce',
      items: const [
        ServiceItem(itemType: ServiceItemType.tenis, priceCents: 17000),
        ServiceItem(itemType: ServiceItemType.gorra),
      ],
    );
    expect(n.priceCents, isNull);
  });

  test('sin precio en ninguna pieza se respeta el total único de antes',
      () async {
    final n = await notas.create(
      customerName: 'Dulce',
      priceCents: 25000,
      items: const [
        ServiceItem(itemType: ServiceItemType.tenis),
        ServiceItem(itemType: ServiceItemType.gorra),
      ],
    );
    expect(n.priceCents, 25000);
  });

  test('el servicio sale "Servicio de limpieza" si no se escribe otro', () {
    const vacio = ServiceItem(itemType: ServiceItemType.bolsa, service: '  ');
    const otro =
        ServiceItem(itemType: ServiceItemType.bolsa, service: 'Pintura');
    expect(vacio.serviceName, kDefaultServiceName);
    expect(otro.serviceName, 'Pintura');
  });

  test('servicio y precio viajan en items_json y vuelven iguales', () async {
    final n = await notas.create(
      customerName: 'Dulce',
      items: const [
        ServiceItem(
            itemType: ServiceItemType.bolsa,
            service: 'Servicio de limpieza',
            priceCents: 30000,
            brand: 'Dooney',
            color: 'Rojo'),
      ],
    );
    final json = jsonDecode(n.itemsJson!) as List;
    expect(json.first['service'], 'Servicio de limpieza');
    expect(json.first['price'], 30000);
    final p = serviceNoteItems(n).single;
    expect(p.serviceName, 'Servicio de limpieza');
    expect(p.priceCents, 30000);
    expect(serviceItemDescription(p), 'Bolsos · Dooney · Rojo');
  });

  test('nota vieja de una pieza: su precio único pasa a la pieza', () async {
    // Así quedaban antes: precio en la nota, sin lista de piezas.
    final id = await db.into(db.serviceNotes).insert(
          ServiceNotesCompanion.insert(
            folio: 'SV-000001',
            customerName: 'Juan',
            itemType: ServiceItemType.tenis,
            priceCents: const Value(25000),
          ),
        );
    final n = await notas.byId(id);
    expect(serviceNoteItems(n!).single.priceCents, 25000);
  });

  test('la fecha de entrega se guarda solo con el día y se puede quitar',
      () async {
    final n = await notas.create(
      customerName: 'Dulce',
      deliveryDate: DateTime(2026, 12, 2, 18, 45),
      items: const [ServiceItem(itemType: ServiceItemType.tenis)],
    );
    expect(n.deliveryDate, DateTime(2026, 12, 2));

    await notas.updateDetails(n.id,
        customerName: 'Dulce',
        deliveryDate: null,
        items: const [ServiceItem(itemType: ServiceItemType.tenis)]);
    expect((await notas.byId(n.id))!.deliveryDate, isNull);
  });

  test('fecha larga en español sin depender del locale', () {
    expect(
        fechaEntregaLarga(DateTime(2026, 12, 2)), 'Miércoles 02 de diciembre');
    expect(fechaEntregaLarga(DateTime(2026, 10, 5)), 'Lunes 05 de octubre');
  });

  test('la nota impresa se genera con varias piezas, precios y fecha',
      () async {
    final n = await notas.create(
      customerName: 'Dulce Sequeda',
      customerPhone: '899 000 0000',
      deliveryDate: DateTime(2026, 12, 2),
      notes: 'Mancha en la punta',
      items: const [
        ServiceItem(itemType: ServiceItemType.bolsa, priceCents: 30000),
        ServiceItem(itemType: ServiceItemType.tenis, qty: 2),
      ],
    );
    final bytes = await ServiceNoteTicket.build(n);
    expect(bytes.length, greaterThan(1000));
  });
}
