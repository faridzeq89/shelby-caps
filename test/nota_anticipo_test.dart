import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pos_boutique/data/local/database.dart';
import 'package:pos_boutique/data/repositories/sales_repository.dart';
import 'package:pos_boutique/data/repositories/service_note_repository.dart';
import 'package:pos_boutique/features/sales/service_note_ticket.dart';

/// Anticipos y abonos de las notas de servicio (dic 2026): el cliente pidió que
/// la nota diga PENDIENTE DE PAGO, ABONO o PAGADO, y que se pueda dejar anticipo.
void main() {
  group('estado de pago (regla)', () {
    test('sin dinero es pendiente y resta todo', () {
      final p = servicePayment(settled: false, paidCents: 0, totalCents: 50000);
      expect(p.status, ServicePayStatus.pendiente);
      expect(p.status.label, 'PENDIENTE DE PAGO');
      expect(p.remainingCents, 50000);
    });

    test('con anticipo es abono y resta la diferencia', () {
      final p = servicePayment(
        settled: false,
        paidCents: 20000,
        totalCents: 50000,
      );
      expect(p.status, ServicePayStatus.abono);
      expect(p.status.label, 'ABONO');
      expect(p.remainingCents, 30000);
    });

    test('con total por definir lo que resta también', () {
      final p = servicePayment(
        settled: false,
        paidCents: 20000,
        totalCents: null,
      );
      expect(p.status, ServicePayStatus.abono);
      expect(p.remainingCents, isNull);
    });

    test('con el pago final es pagado y no resta nada', () {
      final p = servicePayment(
        settled: true,
        paidCents: 50000,
        totalCents: 50000,
      );
      expect(p.status, ServicePayStatus.pagado);
      expect(p.status.label, 'PAGADO');
      expect(p.remainingCents, 0);
    });

    test('una nota de antes de los abonos, ya cobrada, sale pagada', () {
      final p = servicePayment(settled: true, paidCents: 0, totalCents: 50000);
      expect(p.status, ServicePayStatus.pagado);
      expect(p.remainingCents, 0);
    });
  });

  group('con la base', () {
    late AppDatabase db;
    late ServiceNoteRepository notes;
    late SalesRepository sales;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      notes = ServiceNoteRepository(db);
      sales = SalesRepository(db);
    });
    tearDown(() => db.close());

    Future<Profile> cashier() async {
      final id = await db.insertProfile(
        ProfilesCompanion.insert(
          name: 'Caja',
          role: UserRole.cashier,
          pinSalt: 's',
          pinHash: 'h',
        ),
      );
      return (db.select(
        db.profiles,
      )..where((t) => t.id.equals(id))).getSingle();
    }

    Future<int> location() =>
        db.into(db.locations).insert(LocationsCompanion.insert(name: 'P'));

    Future<String> cobro(Profile c, int loc, int cents) async =>
        (await sales.sellDirect(
          cashier: c,
          locationId: loc,
          amountCents: cents,
          payments: [PaymentInput(PaymentMethod.cash, cents)],
        )).saleId;

    test('anticipo, abono y pago final: cada uno entra a ventas', () async {
      final c = await cashier();
      final loc = await location();
      final n = await notes.create(
        customerName: 'Isidro',
        items: const [
          ServiceItem(
            itemType: ServiceItemType.gorra,
            priceCents: 15000,
            qty: 4,
          ),
        ],
      );
      expect(n.priceCents, 60000);
      expect((await notes.paymentOf(n)).status, ServicePayStatus.pendiente);

      await notes.addPayment(
        n.id,
        saleId: await cobro(c, loc, 20000),
        amountCents: 20000,
      );
      var fresh = (await notes.byId(n.id))!;
      var p = await notes.paymentOf(fresh);
      expect(p.status, ServicePayStatus.abono);
      expect(p.paidCents, 20000);
      expect(p.remainingCents, 40000);
      expect(fresh.saleId, isNull, reason: 'sigue pendiente de entregar');
      expect(await notes.pendingCount(), 1);

      await notes.addPayment(
        n.id,
        saleId: await cobro(c, loc, 10000),
        amountCents: 10000,
      );
      p = await notes.paymentOf((await notes.byId(n.id))!);
      expect(p.remainingCents, 30000);
      expect(await notes.paidByNote(), {n.id: 30000});

      final finalSale = await cobro(c, loc, 30000);
      await notes.addPayment(
        n.id,
        saleId: finalSale,
        amountCents: 30000,
        settles: true,
      );
      fresh = (await notes.byId(n.id))!;
      p = await notes.paymentOf(fresh);
      expect(p.status, ServicePayStatus.pagado);
      expect(p.paidCents, 60000);
      expect(fresh.saleId, finalSale);
      expect(await notes.pendingCount(), 0);

      // Las tres ventas suman lo cotizado: el dinero entró al corte por partes.
      final ventas = await db.select(db.sales).get();
      expect(ventas.fold<int>(0, (s, v) => s + v.totalCents), 60000);
      expect(await notes.payments(n.id), hasLength(3));
    });

    test('la nota impresa sale con estado y lo que resta', () async {
      final c = await cashier();
      final loc = await location();
      final n = await notes.create(
        customerName: 'Ana',
        discountCents: 5000,
        items: const [
          ServiceItem(itemType: ServiceItemType.tenis, priceCents: 50000),
        ],
      );
      expect(serviceNoteNetTotal(n), 45000);
      expect((await notes.paymentOf(n)).remainingCents, 45000);
      await notes.addPayment(
        n.id,
        saleId: await cobro(c, loc, 20000),
        amountCents: 20000,
      );
      final bytes = await ServiceNoteTicket.build(
        n,
        payment: await notes.paymentOf(n),
      );
      expect(bytes.length, greaterThan(1000));
      final salida = Platform.environment['NOTA_PDF'];
      if (salida != null && salida.isNotEmpty) {
        await File(salida).writeAsBytes(bytes);
      }
    });
  });
}
