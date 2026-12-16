import 'dart:convert';

import 'package:drift/drift.dart';

import '../../core/permissions.dart';
import '../local/database.dart';
import 'sales_repository.dart';

/// Nombre del servicio que se imprime cuando la pieza no trae otro. Hoy el
/// negocio solo hace limpieza; el campo es libre por si algún día cobra otra
/// cosa (pintura, reparación) sin tocar código.
const kDefaultServiceName = 'Servicio de limpieza';

/// Una pieza recibida en una nota de servicio: **qué servicio** se le hace, su
/// **precio** (por unidad), tipo + marca/talla/color y cantidad. Una nota puede
/// tener varias (2 tenis Nike + 1 gorra roja), cada una con su precio, para que
/// el cliente sepa cuánto cuesta cada artículo. Se guardan como JSON en
/// `service_notes.items_json`.
class ServiceItem {
  const ServiceItem({
    required this.itemType,
    this.service,
    this.priceCents,
    this.brand,
    this.size,
    this.color,
    this.qty = 1,
  });

  final ServiceItemType itemType;

  /// Nombre del servicio ("Servicio de limpieza"). Nulo = [kDefaultServiceName].
  final String? service;

  /// Precio **por unidad**, en centavos. Nulo = por definir (no es cero).
  final int? priceCents;
  final String? brand;
  final String? size;
  final String? color;
  final int qty;

  /// Nombre a imprimir: el capturado o, si viene vacío, el de fábrica.
  String get serviceName => _clean(service) ?? kDefaultServiceName;

  int get _units => qty < 1 ? 1 : qty;

  /// Importe del renglón (precio × cantidad). Nulo si la pieza no tiene precio.
  int? get lineTotalCents => priceCents == null ? null : priceCents! * _units;

  static String? _clean(String? v) {
    final t = v?.trim();
    return (t == null || t.isEmpty) ? null : t;
  }

  Map<String, dynamic> toJson() => {
    'type': itemType.name,
    if (_clean(service) != null) 'service': _clean(service),
    if (priceCents != null) 'price': priceCents,
    if (_clean(brand) != null) 'brand': _clean(brand),
    if (_clean(size) != null) 'size': _clean(size),
    if (_clean(color) != null) 'color': _clean(color),
    'qty': qty < 1 ? 1 : qty,
  };

  factory ServiceItem.fromJson(Map<String, dynamic> j) => ServiceItem(
    itemType: ServiceItemType.values.firstWhere(
      (t) => t.name == j['type'],
      orElse: () => ServiceItemType.tenis,
    ),
    service: _clean(j['service'] as String?),
    priceCents: (j['price'] as num?)?.toInt(),
    brand: _clean(j['brand'] as String?),
    size: _clean(j['size'] as String?),
    color: _clean(j['color'] as String?),
    qty: (j['qty'] as num?)?.toInt() ?? 1,
  );
}

/// Las piezas de una nota. Si trae `items_json` lo usa; si no (nota vieja de una
/// sola pieza), reconstruye una pieza desde las columnas del encabezado. Así el
/// resto del código siempre trabaja con una lista, sin ramas por versión.
List<ServiceItem> serviceNoteItems(ServiceNote note) {
  final raw = note.itemsJson;
  if (raw != null && raw.trim().isNotEmpty) {
    try {
      final list = (jsonDecode(raw) as List)
          .whereType<Map<String, dynamic>>()
          .map(ServiceItem.fromJson)
          .toList();
      if (list.isNotEmpty) return list;
    } catch (_) {
      // JSON corrupto: cae al artículo del encabezado en vez de romper.
    }
  }
  // Nota vieja (una pieza, sin lista): el precio de la nota era el del servicio
  // completo, así que se le asigna a esa única pieza.
  return [
    ServiceItem(
      itemType: note.itemType,
      priceCents: note.qty > 1 ? null : note.priceCents,
      brand: note.brand,
      size: note.size,
      color: note.color,
      qty: note.qty,
    ),
  ];
}

/// Total de la nota a partir de las piezas. Si **todas** traen precio es la
/// suma de sus renglones; si alguna falta, es nulo (= por definir: sumar solo
/// las que tienen precio haría parecer que el total ya está completo). Si
/// **ninguna** trae precio se respeta [fallback], el precio único de las notas
/// capturadas antes de que existiera el precio por pieza.
int? serviceItemsTotal(List<ServiceItem> items, {int? fallback}) {
  if (items.every((i) => i.priceCents == null)) return fallback;
  if (items.any((i) => i.priceCents == null)) return null;
  return items.fold<int>(0, (s, i) => s + i.lineTotalCents!);
}

/// Lo que se cobra por la nota: total cotizado menos el descuento. Nulo si el
/// total está por definir.
int? serviceNoteNetTotal(ServiceNote note) {
  final t = note.priceCents;
  if (t == null) return null;
  return (t - note.discountCents).clamp(0, t);
}

/// Estado de pago de una nota, como se imprime en el papel del cliente.
enum ServicePayStatus {
  pendiente('PENDIENTE DE PAGO'),
  abono('ABONO'),
  pagado('PAGADO'),
  cancelada('CANCELADA');

  const ServicePayStatus(this.label);
  final String label;
}

/// Cuánto se ha pagado de una nota y cuánto resta.
class ServicePayment {
  const ServicePayment({
    required this.status,
    required this.paidCents,
    required this.totalCents,
  });

  final ServicePayStatus status;

  /// Suma de anticipo, abonos y pago final.
  final int paidCents;

  /// Total cotizado. Nulo = por definir.
  final int? totalCents;

  /// Lo que falta. Nulo si el total está por definir; nunca negativo.
  int? get remainingCents =>
      status == ServicePayStatus.pagado || status == ServicePayStatus.cancelada
      ? 0
      : totalCents == null
      ? null
      : (totalCents! - paidCents).clamp(0, totalCents!);
}

/// La regla del estado, sin base, para probarla sola:
/// - Pagado: ya se hizo el pago final ([settled]). Las notas de antes de los
///   abonos se cobraban completas de una vez, así que también caen aquí.
/// - Abono: hay dinero recibido pero no el pago final.
/// - Pendiente de pago: no se ha recibido nada.
/// - Cancelada gana sobre todo lo demás.
ServicePayment servicePayment({
  required bool settled,
  required int paidCents,
  required int? totalCents,
  bool cancelled = false,
}) => ServicePayment(
  status: cancelled
      ? ServicePayStatus.cancelada
      : settled
      ? ServicePayStatus.pagado
      : paidCents > 0
      ? ServicePayStatus.abono
      : ServicePayStatus.pendiente,
  paidCents: paidCents,
  totalCents: totalCents,
);

/// Notas de servicio (limpieza de tenis/gorra/bolsa): describen el trabajo
/// recibido, con el **precio cotizado** y las **notas adicionales** del
/// mostrador. No tocan inventario. El cobro es aparte, por una venta directa
/// (`SalesRepository.sellDirect`) que la liga con [markPaid].
class ServiceNoteRepository {
  ServiceNoteRepository(this._db);
  final AppDatabase _db;

  /// Notas sin cobrar (pieza en limpieza o por entregar): "Por atender".
  Future<int> pendingCount() async {
    final n = _db.serviceNotes.id.count();
    final row =
        await (_db.selectOnly(_db.serviceNotes)
              ..addColumns([n])
              ..where(
                _db.serviceNotes.saleId.isNull() &
                    _db.serviceNotes.cancelledAt.isNull(),
              ))
            .getSingle();
    return row.read(n) ?? 0;
  }

  Future<List<ServiceNote>> all() =>
      (_db.select(_db.serviceNotes)..orderBy([
            (t) =>
                OrderingTerm(expression: t.createdAt, mode: OrderingMode.desc),
          ]))
          .get();

  Future<ServiceNote?> byId(int id) => (_db.select(
    _db.serviceNotes,
  )..where((t) => t.id.equals(id))).getSingleOrNull();

  /// La 1ª pieza y el total de piezas se denormalizan en el encabezado para el
  /// resumen de la lista; la lista completa vive en `items_json`.
  ServiceNotesCompanion _header(
    List<ServiceItem> items, {
    required String customerName,
    String? customerPhone,
    int? priceCents,
    String? notes,
    DateTime? deliveryDate,
    int discountCents = 0,
  }) {
    final first = items.first;
    final totalQty = items.fold<int>(0, (s, i) => s + (i.qty < 1 ? 1 : i.qty));
    return ServiceNotesCompanion(
      customerName: Value(customerName.trim()),
      customerPhone: Value(_limpio(customerPhone)),
      brand: Value(_limpio(first.brand)),
      size: Value(_limpio(first.size)),
      color: Value(_limpio(first.color)),
      itemType: Value(first.itemType),
      qty: Value(totalQty),
      // Con precio por pieza, el total se calcula; [priceCents] solo cuenta
      // cuando ninguna pieza trae precio (captura de un solo total).
      priceCents: Value(serviceItemsTotal(items, fallback: priceCents)),
      notes: Value(_limpio(notes)),
      deliveryDate: Value(
        deliveryDate == null
            ? null
            : DateTime(deliveryDate.year, deliveryDate.month, deliveryDate.day),
      ),
      itemsJson: Value(jsonEncode(items.map((e) => e.toJson()).toList())),
      discountCents: Value(discountCents < 0 ? 0 : discountCents),
    );
  }

  Future<ServiceNote> create({
    required String customerName,
    String? customerPhone,
    int? priceCents,
    String? notes,
    DateTime? deliveryDate,
    int discountCents = 0,
    required List<ServiceItem> items,
  }) async {
    assert(items.isNotEmpty, 'Una nota necesita al menos una pieza');
    final folio = await _db.nextFolio('SV');
    final id = await _db
        .into(_db.serviceNotes)
        .insert(
          _header(
            items,
            customerName: customerName,
            customerPhone: customerPhone,
            priceCents: priceCents,
            notes: notes,
            deliveryDate: deliveryDate,
            discountCents: discountCents,
          ).copyWith(folio: Value(folio)),
        );
    return (_db.select(
      _db.serviceNotes,
    )..where((t) => t.id.equals(id))).getSingle();
  }

  /// Corrige una nota ya creada. Escribe **todo** el formulario tal como quedó
  /// (nulo = "déjalo vacío", no "no lo toques"): sin esto, el único camino era
  /// recapturar la nota y perder su folio, que es el papel que se llevó el
  /// cliente.
  Future<void> updateDetails(
    int noteId, {
    required String customerName,
    String? customerPhone,
    int? priceCents,
    String? notes,
    DateTime? deliveryDate,
    int discountCents = 0,
    required List<ServiceItem> items,
  }) async {
    await (_db.update(
      _db.serviceNotes,
    )..where((t) => t.id.equals(noteId))).write(
      _header(
        items,
        customerName: customerName,
        customerPhone: customerPhone,
        priceCents: priceCents,
        notes: notes,
        deliveryDate: deliveryDate,
        discountCents: discountCents,
      ),
    );
  }

  /// Texto vacío se guarda como nulo, no como "": así la nota impresa y el
  /// detalle esconden el bloque en vez de dejar un renglón en blanco.
  static String? _limpio(String? v) {
    final t = v?.trim();
    return (t == null || t.isEmpty) ? null : t;
  }

  /// Liga la nota con la venta que la cobró. Sin columna de estado aparte:
  /// pendiente es `saleId == null`, cobrada es `saleId != null`.
  Future<void> markPaid(int noteId, String saleId) =>
      (_db.update(_db.serviceNotes)..where((t) => t.id.equals(noteId))).write(
        ServiceNotesCompanion(saleId: Value(saleId)),
      );

  /// Registra dinero recibido por la nota (anticipo, abono o pago final). La
  /// venta ([saleId]) ya existe: es la que mete el dinero al corte. Si
  /// [settles], es el pago final y la nota queda pagada.
  Future<void> addPayment(
    int noteId, {
    required String saleId,
    required int amountCents,
    bool settles = false,
  }) => _db.transaction(() async {
    await _db
        .into(_db.serviceNotePayments)
        .insert(
          ServiceNotePaymentsCompanion.insert(
            noteId: noteId,
            saleId: saleId,
            amountCents: amountCents,
          ),
        );
    if (settles) await markPaid(noteId, saleId);
  });

  /// Pagos de la nota, del más viejo al más nuevo.
  Future<List<ServiceNotePayment>> payments(int noteId) =>
      (_db.select(_db.serviceNotePayments)
            ..where((t) => t.noteId.equals(noteId))
            ..orderBy([(t) => OrderingTerm(expression: t.id)]))
          .get();

  /// Estado de pago de una nota.
  Future<ServicePayment> paymentOf(ServiceNote note) async {
    final paid = (await payments(
      note.id,
    )).fold<int>(0, (s, p) => s + p.amountCents);
    return servicePayment(
      settled: note.saleId != null,
      cancelled: note.cancelledAt != null,
      paidCents: paid,
      totalCents: serviceNoteNetTotal(note),
    );
  }

  /// Cancela la nota. No se borra: queda marcada con fecha y motivo, y deja de
  /// estar pendiente. Si el cliente dejó dinero, se le devuelve con un
  /// reembolso **de hoy** por cada forma de pago (sale del corte del día en que
  /// se cancela, no del día en que pagó). Sin dinero, solo se marca.
  /// Devuelve lo reembolsado (0 si no había nada).
  Future<int> cancel(
    int noteId, {
    required Profile actor,
    required int locationId,
    String? reason,
  }) => _db.transaction(() async {
    if (!Permissions.canCancelSale(actor.role)) {
      throw PermissionException('Solo gerente o dueño pueden cancelar notas');
    }
    final note = await byId(noteId);
    if (note == null) throw StateError('La nota no existe');
    if (note.cancelledAt != null) return 0;

    // Lo recibido por método, solo de ventas vigentes (una venta de anticipo
    // ya cancelada en el historial no se vuelve a devolver).
    final rows =
        await (_db.select(_db.serviceNotePayments).join([
              innerJoin(
                _db.sales,
                _db.sales.id.equalsExp(_db.serviceNotePayments.saleId),
              ),
              innerJoin(
                _db.payments,
                _db.payments.saleId.equalsExp(_db.sales.id),
              ),
            ])..where(
              _db.serviceNotePayments.noteId.equals(noteId) &
                  _db.sales.status.equalsValue(SaleStatus.completed),
            ))
            .get();
    final porMetodo = <PaymentMethod, int>{};
    for (final r in rows) {
      final p = r.readTable(_db.payments);
      porMetodo[p.method] = (porMetodo[p.method] ?? 0) + p.amountCents;
    }
    final total = porMetodo.values.fold<int>(0, (s, v) => s + v);

    if (total > 0) {
      final ref = await SalesRepository(_db).refundDirect(
        actor: actor,
        locationId: locationId,
        refunds: [
          for (final e in porMetodo.entries)
            if (e.value > 0) PaymentInput(e.key, e.value),
        ],
        description:
            'Reembolso nota cancelada ${note.folio} — '
            '${note.customerName}',
      );
      // El reembolso cuenta en negativo: lo pagado de la nota queda en cero.
      await _db
          .into(_db.serviceNotePayments)
          .insert(
            ServiceNotePaymentsCompanion.insert(
              noteId: noteId,
              saleId: ref.saleId,
              amountCents: -total,
            ),
          );
    }

    await (_db.update(
      _db.serviceNotes,
    )..where((t) => t.id.equals(noteId))).write(
      ServiceNotesCompanion(
        cancelledAt: Value(DateTime.now()),
        cancelReason: Value(_limpio(reason)),
      ),
    );
    await _db
        .into(_db.auditLog)
        .insert(
          AuditLogCompanion.insert(
            userId: Value(actor.id),
            action: 'cancel_service_note',
            entityType: 'service_note',
            entityId: Value(note.folio),
            detail: Value('reembolso=$total; ${reason ?? ''}'),
          ),
        );
    return total;
  });

  /// Lo pagado por cada nota (las que no tienen pagos no aparecen). Una sola
  /// consulta para la lista.
  Future<Map<int, int>> paidByNote() async {
    final sum = _db.serviceNotePayments.amountCents.sum();
    final rows =
        await (_db.selectOnly(_db.serviceNotePayments)
              ..addColumns([_db.serviceNotePayments.noteId, sum])
              ..groupBy([_db.serviceNotePayments.noteId]))
            .get();
    return {
      for (final r in rows)
        r.read(_db.serviceNotePayments.noteId)!: r.read(sum) ?? 0,
    };
  }
}
