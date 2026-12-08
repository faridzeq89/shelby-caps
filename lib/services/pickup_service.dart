import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/local/database.dart';
import 'catalog_sync_service.dart';

/// Estatus de una solicitud de recolección, en el orden en que avanza.
/// Mismos valores que el `check` de `pickup_requests` (SQL 0016) y que
/// `web-catalogo/recoleccion/app.js` (lo que ve el cliente).
enum PickupStatus {
  recibida('recibida', 'Solicitud recibida'),
  enCamino('en_camino', 'Repartidor en camino'),
  limpieza('limpieza', 'En proceso de limpieza'),
  lista('lista', 'Limpieza lista'),
  enEntrega('en_entrega', 'En proceso de entrega'),
  entregada('entregada', 'Entregada'),
  cancelada('cancelada', 'Cancelada');

  const PickupStatus(this.value, this.label);
  final String value;
  final String label;

  static PickupStatus parse(String? v) => PickupStatus.values
      .firstWhere((s) => s.value == v, orElse: () => PickupStatus.recibida);

  bool get isOpen => this != entregada && this != cancelada;

  /// El paso siguiente del flujo. Sin entrega a domicilio, de "lista" se pasa
  /// directo a "entregada" (el cliente pasa a la tienda).
  PickupStatus? next({required bool delivery}) => switch (this) {
        recibida => enCamino,
        enCamino => limpieza,
        limpieza => lista,
        lista => delivery ? enEntrega : entregada,
        enEntrega => entregada,
        entregada || cancelada => null,
      };
}

class PickupExtra {
  const PickupExtra({required this.name, this.unitCents});
  final String name;
  final int? unitCents;
}

class PickupItem {
  const PickupItem({
    required this.name,
    required this.qty,
    this.category,
    this.unitCents,
    this.lineCents,
    this.extras = const [],
  });

  final String name;
  final String? category;
  final int qty;

  /// Precio del servicio por pieza, sin extras. Nulo = bajo cotización.
  final int? unitCents;

  /// (servicio + extras) × qty. Nulo = bajo cotización.
  final int? lineCents;
  final List<PickupExtra> extras;
}

/// Una solicitud de recolección hecha desde la página pública.
class PickupRequest {
  PickupRequest({
    required this.id,
    required this.number,
    required this.customerName,
    required this.whatsapp,
    required this.address,
    required this.pickupDate,
    required this.pickupSlot,
    required this.items,
    required this.itemCount,
    required this.delivery,
    required this.pickupFeeCents,
    required this.deliveryFeeCents,
    required this.totalCents,
    required this.needsQuote,
    required this.paymentMethod,
    required this.status,
    required this.createdAt,
    this.mapsUrl,
    this.notes,
  });

  final String id;
  final int number;
  final String customerName;
  final String whatsapp;
  final String address;
  final String? mapsUrl;

  /// Solo el día (`pickup_date` es `date` en Postgres).
  final DateTime pickupDate;
  final String pickupSlot;
  final List<PickupItem> items;
  final int itemCount;
  final bool delivery;
  final int pickupFeeCents;
  final int deliveryFeeCents;

  /// Lo que tiene precio. Si [needsQuote], falta lo que va bajo cotización.
  final int totalCents;
  final bool needsQuote;
  final String paymentMethod;
  final String? notes;
  final PickupStatus status;
  final DateTime createdAt;

  static int? _int(Object? v) => (v as num?)?.toInt();

  factory PickupRequest.fromJson(Map<String, dynamic> j) {
    final rawItems = (j['items'] as List?) ?? const [];
    final items = rawItems.map((e) {
      final m = Map<String, dynamic>.from(e as Map);
      final ex = ((m['extras'] as List?) ?? const []).map((x) {
        final xm = Map<String, dynamic>.from(x as Map);
        return PickupExtra(
            name: xm['name'] as String? ?? '',
            unitCents: _int(xm['unit_cents']));
      }).toList();
      return PickupItem(
        name: m['name'] as String? ?? '',
        category: m['category'] as String?,
        qty: _int(m['qty']) ?? 1,
        unitCents: _int(m['unit_cents']),
        lineCents: _int(m['line_cents']),
        extras: ex,
      );
    }).toList();
    return PickupRequest(
      id: j['id'] as String,
      number: _int(j['number']) ?? 0,
      customerName: j['customer_name'] as String? ?? '',
      whatsapp: j['whatsapp'] as String? ?? '',
      address: j['address'] as String? ?? '',
      mapsUrl: j['maps_url'] as String?,
      pickupDate:
          DateTime.tryParse(j['pickup_date'] as String? ?? '') ?? DateTime.now(),
      pickupSlot: j['pickup_slot'] as String? ?? '',
      items: items,
      itemCount: _int(j['item_count']) ?? 0,
      delivery: j['delivery'] as bool? ?? true,
      pickupFeeCents: _int(j['pickup_fee_cents']) ?? 0,
      deliveryFeeCents: _int(j['delivery_fee_cents']) ?? 0,
      totalCents: _int(j['total_cents']) ?? 0,
      needsQuote: j['needs_quote'] as bool? ?? false,
      paymentMethod: j['payment_method'] as String? ?? '',
      notes: j['notes'] as String?,
      status: PickupStatus.parse(j['status'] as String?),
      createdAt:
          DateTime.tryParse(j['created_at'] as String? ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }
}

/// Lee y actualiza las solicitudes de recolección en Supabase, con el mismo
/// secreto de publicación y conexión que el catálogo y los cupones — sin
/// credencial nueva.
class PickupService {
  PickupService(this._db);
  final AppDatabase _db;
  late final CatalogSyncService _sync = CatalogSyncService(_db);
  SupabaseClient get _client => Supabase.instance.client;

  bool get available => _sync.available;

  Future<List<PickupRequest>> list({int limit = 200}) async {
    final secret = await _sync.ensureSecret();
    final res = await _client.rpc('list_pickup_requests',
        params: {'p_secret': secret, 'p_limit': limit});
    final rows = (res as List?) ?? [];
    return rows
        .map((e) =>
            PickupRequest.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<void> setStatus(String id, PickupStatus status) async {
    final secret = await _sync.ensureSecret();
    await _client.rpc('set_pickup_status',
        params: {'p_secret': secret, 'p_id': id, 'p_status': status.value});
  }
}
