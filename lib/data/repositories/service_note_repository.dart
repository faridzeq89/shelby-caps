import 'dart:convert';

import 'package:drift/drift.dart';

import '../local/database.dart';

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
            orElse: () => ServiceItemType.tenis),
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
    final row = await (_db.selectOnly(_db.serviceNotes)
          ..addColumns([n])
          ..where(_db.serviceNotes.saleId.isNull()))
        .getSingle();
    return row.read(n) ?? 0;
  }

  Future<List<ServiceNote>> all() => (_db.select(_db.serviceNotes)
        ..orderBy([
          (t) =>
              OrderingTerm(expression: t.createdAt, mode: OrderingMode.desc)
        ]))
      .get();

  Future<ServiceNote?> byId(int id) =>
      (_db.select(_db.serviceNotes)..where((t) => t.id.equals(id)))
          .getSingleOrNull();

  /// La 1ª pieza y el total de piezas se denormalizan en el encabezado para el
  /// resumen de la lista; la lista completa vive en `items_json`.
  ServiceNotesCompanion _header(
    List<ServiceItem> items, {
    required String customerName,
    String? customerPhone,
    int? priceCents,
    String? notes,
    DateTime? deliveryDate,
  }) {
    final first = items.first;
    final totalQty =
        items.fold<int>(0, (s, i) => s + (i.qty < 1 ? 1 : i.qty));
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
      deliveryDate: Value(deliveryDate == null
          ? null
          : DateTime(deliveryDate.year, deliveryDate.month, deliveryDate.day)),
      itemsJson: Value(jsonEncode(items.map((e) => e.toJson()).toList())),
    );
  }

  Future<ServiceNote> create({
    required String customerName,
    String? customerPhone,
    int? priceCents,
    String? notes,
    DateTime? deliveryDate,
    required List<ServiceItem> items,
  }) async {
    assert(items.isNotEmpty, 'Una nota necesita al menos una pieza');
    final folio = await _db.nextFolio('SV');
    final id = await _db.into(_db.serviceNotes).insert(
          _header(items,
                  customerName: customerName,
                  customerPhone: customerPhone,
                  priceCents: priceCents,
                  notes: notes,
                  deliveryDate: deliveryDate)
              .copyWith(folio: Value(folio)),
        );
    return (_db.select(_db.serviceNotes)..where((t) => t.id.equals(id)))
        .getSingle();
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
    required List<ServiceItem> items,
  }) async {
    await (_db.update(_db.serviceNotes)..where((t) => t.id.equals(noteId)))
        .write(_header(items,
            customerName: customerName,
            customerPhone: customerPhone,
            priceCents: priceCents,
            notes: notes,
            deliveryDate: deliveryDate));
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
      (_db.update(_db.serviceNotes)..where((t) => t.id.equals(noteId)))
          .write(ServiceNotesCompanion(saleId: Value(saleId)));
}
