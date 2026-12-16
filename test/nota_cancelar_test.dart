import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pos_boutique/core/permissions.dart';
import 'package:pos_boutique/data/local/database.dart';
import 'package:pos_boutique/data/repositories/cash_session_repository.dart';
import 'package:pos_boutique/data/repositories/sales_repository.dart';
import 'package:pos_boutique/data/repositories/service_note_repository.dart';

/// Cancelar una nota de servicio (dic 2026). Sin anticipo solo se marca; con
/// anticipo se devuelve y el dinero sale del corte de HOY, no del día en que
/// el cliente lo dejó.
void main() {
  late AppDatabase db;
  late ServiceNoteRepository notes;
  late SalesRepository sales;
  late int loc;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    notes = ServiceNoteRepository(db);
    sales = SalesRepository(db);
    loc = await db
        .into(db.locations)
        .insert(LocationsCompanion.insert(name: 'P'));
  });
  tearDown(() => db.close());

  Future<Profile> perfil(UserRole role) async {
    final id = await db.insertProfile(
      ProfilesCompanion.insert(
        name: role.name,
        role: role,
        pinSalt: 's',
        pinHash: 'h',
      ),
    );
    return (db.select(db.profiles)..where((t) => t.id.equals(id))).getSingle();
  }

  Future<ServiceNote> nota() => notes.create(
    customerName: 'Isidro',
    items: const [
      ServiceItem(itemType: ServiceItemType.gorra, priceCents: 50000),
    ],
  );

  test('sin anticipo solo se cancela: no mueve dinero', () async {
    final dueno = await perfil(UserRole.admin);
    final n = await nota();
    expect(await notes.pendingCount(), 1);

    final devuelto = await notes.cancel(
      n.id,
      actor: dueno,
      locationId: loc,
      reason: 'No vino',
    );

    expect(devuelto, 0);
    expect(await db.select(db.sales).get(), isEmpty);
    final v = (await notes.byId(n.id))!;
    expect(v.cancelledAt, isNotNull);
    expect(v.cancelReason, 'No vino');
    expect(await notes.pendingCount(), 0, reason: 'ya no está pendiente');
    expect((await notes.paymentOf(v)).status, ServicePayStatus.cancelada);
  });

  test('con anticipo: se devuelve con fecha de hoy y la venta original queda '
      'en su día', () async {
    final dueno = await perfil(UserRole.admin);
    final n = await nota();
    final anticipo = await sales.sellDirect(
      cashier: dueno,
      locationId: loc,
      amountCents: 20000,
      payments: [PaymentInput(PaymentMethod.transfer, 20000)],
    );
    await notes.addPayment(n.id, saleId: anticipo.saleId, amountCents: 20000);
    // El anticipo se dejó hace tres días.
    final hace3 = DateTime.now().subtract(const Duration(days: 3));
    await (db.update(db.sales)..where((t) => t.id.equals(anticipo.saleId)))
        .write(SalesCompanion(createdAt: Value(hace3)));

    final devuelto = await notes.cancel(n.id, actor: dueno, locationId: loc);
    expect(devuelto, 20000);

    final ventas = await db.select(db.sales).get();
    final original = ventas.singleWhere((s) => s.id == anticipo.saleId);
    expect(
      original.status,
      SaleStatus.completed,
      reason: 'el anticipo sigue contando en su día',
    );
    final reembolso = ventas.singleWhere((s) => s.id != anticipo.saleId);
    expect(reembolso.totalCents, -20000);
    expect(reembolso.status, SaleStatus.completed);
    final hoy = DateTime.now();
    expect(reembolso.createdAt.day, hoy.day, reason: 'se resta hoy');
    final pagos = await (db.select(
      db.payments,
    )..where((t) => t.saleId.equals(reembolso.id))).get();
    expect(
      pagos.single.method,
      PaymentMethod.transfer,
      reason: 'se devuelve por donde entró',
    );
    expect(pagos.single.amountCents, -20000);

    expect((await notes.paidByNote())[n.id], 0);
    expect(
      (await notes.paymentOf((await notes.byId(n.id))!)).status,
      ServicePayStatus.cancelada,
    );

    // El reembolso no se puede "cancelar" (volvería a meter el dinero).
    expect(
      () => sales.cancelSale(actor: dueno, saleId: reembolso.id),
      throwsStateError,
    );
  });

  test('el efectivo devuelto sale del corte abierto hoy', () async {
    final dueno = await perfil(UserRole.admin);
    final cajas = CashSessionRepository(db);
    final n = await nota();
    final anticipo = await sales.sellDirect(
      cashier: dueno,
      locationId: loc,
      amountCents: 30000,
      payments: [PaymentInput(PaymentMethod.cash, 30000)],
    );
    await notes.addPayment(n.id, saleId: anticipo.saleId, amountCents: 30000);
    await (db.update(
      db.sales,
    )..where((t) => t.id.equals(anticipo.saleId))).write(
      SalesCompanion(
        createdAt: Value(DateTime.now().subtract(const Duration(days: 2))),
      ),
    );

    await cajas.open(actor: dueno, locationId: loc, openingFloatCents: 50000);
    await notes.cancel(n.id, actor: dueno, locationId: loc);

    final s = await cajas.summary((await cajas.currentOpen(loc))!);
    expect(s.cashSalesCents, -30000);
    expect(s.openingFloatCents + s.cashSalesCents, 20000);
  });

  test('un cajero no puede cancelar notas', () async {
    final caja = await perfil(UserRole.cashier);
    final n = await nota();
    expect(
      () => notes.cancel(n.id, actor: caja, locationId: loc),
      throwsA(isA<PermissionException>()),
    );
    expect((await notes.byId(n.id))!.cancelledAt, isNull);
  });
}
