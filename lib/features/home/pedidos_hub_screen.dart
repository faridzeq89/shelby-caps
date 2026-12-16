import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/ui_kit.dart';
import '../../data/local/database.dart';
import '../../data/repositories/layaway_repository.dart';
import '../../data/repositories/quote_repository.dart';
import '../../data/repositories/service_note_repository.dart';
import '../../services/pickup_service.dart';
import '../sales/layaways_screen.dart';
import '../sales/pickup_requests_screen.dart';
import '../sales/quotes_screen.dart';
import '../sales/sales_history_screen.dart';
import '../sales/service_notes_screen.dart';
import 'pedidos.dart';
import 'por_atender.dart' show contarApartados, diasPorVencer;

/// Pestaña Pedidos (modelo A): **una lista** de todo lo que está en curso —
/// recolecciones, notas de servicio, apartados y cotizaciones — con filtros y
/// contador. Cada tarjeta abre **la misma pantalla de detalle de siempre**.
/// "+ Nuevo" crea cotización, apartado o nota; Historial = ventas cerradas.
class PedidosHubScreen extends StatefulWidget {
  const PedidosHubScreen({super.key, this.onNuevaCotizacion});

  /// Lleva a Vender en modo cotización (las cotizaciones se arman ahí).
  final VoidCallback? onNuevaCotizacion;

  @override
  State<PedidosHubScreen> createState() => PedidosHubScreenState();
}

class PedidosHubScreenState extends State<PedidosHubScreen> {
  late final AppDatabase _db = context.read<AppDatabase>();
  late Future<List<Pedido>> _locales = _cargarLocales();

  /// Las recolecciones viven en la nube: se piden aparte para que, sin
  /// internet, lo local se vea de inmediato.
  List<Pedido> _recolecciones = const [];
  Map<String, PickupRequest> _solicitudes = const {};

  PedidoTipo? _filtro;

  @override
  void initState() {
    super.initState();
    _cargarRecolecciones();
  }

  /// Vuelve a leer todo (al regresar de un detalle o a la pestaña).
  void reload() => setState(() {
    _locales = _cargarLocales();
    _cargarRecolecciones();
  });

  Future<List<Pedido>> _cargarLocales() async {
    final ahora = DateTime.now();
    final out = <Pedido>[];

    final location = await _db.select(_db.locations).getSingleOrNull();
    if (location != null) {
      for (final a in await LayawayRepository(
        _db,
      ).activeLayaways(location.id)) {
        final c = contarApartados([a.terms.expiresAt], ahora);
        out.add(
          Pedido(
            tipo: PedidoTipo.apartado,
            folio: a.sale.folio,
            cliente: a.customerName ?? 'Sin cliente',
            estado: c.vencidos > 0
                ? 'Vencido'
                : c.porVencer > 0
                ? 'Por vencer'
                : 'Al corriente',
            tono: c.vencidos > 0 ? PedidoTono.urgente : PedidoTono.normal,
            fecha: a.sale.createdAt,
            accion: 'Abonar o liquidar',
            ref: a.sale.id,
            importeCents: a.balanceCents,
            importeEtiqueta: 'Resta',
          ),
        );
      }
    }

    final hoy = DateTime(ahora.year, ahora.month, ahora.day);
    final df = DateFormat('dd/MM');
    final notasRepo = ServiceNoteRepository(_db);
    final abonado = await notasRepo.paidByNote();
    for (final n in await notasRepo.all()) {
      if (n.saleId != null) continue; // ya cobrada: va al historial
      if (n.cancelledAt != null) continue; // cancelada: ya no está en curso
      final pagado = abonado[n.id] ?? 0;
      // Con anticipo, lo que importa al entregar es lo que falta.
      final neto = serviceNoteNetTotal(n);
      final resta = pagado > 0 && neto != null
          ? (neto - pagado).clamp(0, neto)
          : null;
      final entrega = n.deliveryDate;
      final atrasada = entrega != null && entrega.isBefore(hoy);
      out.add(
        Pedido(
          tipo: PedidoTipo.nota,
          folio: n.folio,
          cliente: n.customerName,
          estado: entrega == null
              ? 'En limpieza'
              : atrasada
              ? 'Entrega atrasada'
              : 'Entrega ${df.format(entrega)}',
          tono: atrasada ? PedidoTono.urgente : PedidoTono.normal,
          fecha: n.createdAt,
          accion: 'Cobrar al entregar',
          ref: n.id,
          importeCents: resta ?? neto,
          importeEtiqueta: resta != null ? 'Resta' : 'Total',
        ),
      );
    }

    final clientes = {
      for (final c in await _db.select(_db.customers).get()) c.id: c.name,
    };
    for (final q in await QuoteRepository(_db).open()) {
      final vencida = q.expiresAt != null && q.expiresAt!.isBefore(ahora);
      out.add(
        Pedido(
          tipo: PedidoTipo.cotizacion,
          folio: q.folio,
          cliente: clientes[q.customerId] ?? 'Sin cliente',
          estado: vencida ? 'Vencida' : 'Vigente',
          tono: PedidoTono.normal,
          fecha: q.createdAt,
          accion: 'Pasar a venta',
          ref: q.id,
          importeCents: q.totalCents,
          importeEtiqueta: 'Total',
        ),
      );
    }
    return out;
  }

  Future<void> _cargarRecolecciones() async {
    final svc = PickupService(_db);
    if (!svc.available) return;
    try {
      final lista = await svc
          .list(limit: 200)
          .timeout(const Duration(seconds: 8));
      final abiertas = lista.where((r) => r.status.isOpen).toList();
      if (!mounted) return;
      setState(() {
        _solicitudes = {for (final r in abiertas) r.id: r};
        _recolecciones = [
          for (final r in abiertas)
            Pedido(
              tipo: PedidoTipo.recoleccion,
              folio: '#${r.number}',
              cliente: r.customerName,
              estado: r.status.label,
              tono: switch (r.status) {
                PickupStatus.recibida => PedidoTono.nuevo,
                PickupStatus.lista => PedidoTono.listo,
                _ => PedidoTono.normal,
              },
              fecha: r.pickupDate,
              accion: switch (r.status.next(delivery: r.delivery)) {
                final s? => 'Pasar a: ${s.label}',
                null => '',
              },
              ref: r.id,
              importeCents: r.needsQuote ? null : r.totalCents,
              importeEtiqueta: 'Total',
            ),
        ];
      });
    } catch (_) {
      // Sin internet o sin el SQL de recolecciones: la lista sale sin ellas.
    }
  }

  Future<void> _push(Widget pantalla) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => pantalla));
    if (mounted) reload();
  }

  void _abrir(Pedido p) {
    switch (p.tipo) {
      case PedidoTipo.apartado:
        _push(LayawayDetailScreen(saleId: p.ref as String));
      case PedidoTipo.nota:
        _push(ServiceNotesScreen(abrir: p.ref as int));
      case PedidoTipo.cotizacion:
        _push(QuotesScreen(abrir: p.ref as int));
      case PedidoTipo.recoleccion:
        final r = _solicitudes[p.ref];
        if (r == null) return;
        _push(
          PickupRequestDetailScreen(request: r, service: PickupService(_db)),
        );
    }
  }

  Future<void> _nuevo() async {
    final tipo = await showModalBottomSheet<PedidoTipo>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: ActionGroup(
            children: [
              for (final t in [
                PedidoTipo.cotizacion,
                PedidoTipo.apartado,
                PedidoTipo.nota,
              ])
                ActionRow(
                  icon: t.icono,
                  title: t.singular,
                  onTap: () => Navigator.of(ctx).pop(t),
                ),
            ],
          ),
        ),
      ),
    );
    if (tipo == null || !mounted) return;
    switch (tipo) {
      case PedidoTipo.cotizacion:
        widget.onNuevaCotizacion?.call();
      case PedidoTipo.apartado:
        _push(const LayawaysScreen(nuevo: true));
      case PedidoTipo.nota:
        _push(const ServiceNotesScreen(nueva: true));
      case PedidoTipo.recoleccion:
        break; // las crea el cliente desde la página
    }
  }

  static const _filtros = <PedidoTipo?>[
    null,
    PedidoTipo.recoleccion,
    PedidoTipo.nota,
    PedidoTipo.apartado,
    PedidoTipo.cotizacion,
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Pedidos'),
        actions: [
          PopupMenuButton<Widget>(
            tooltip: 'Ver listas completas',
            icon: const Icon(Icons.list_alt_outlined),
            // Las listas de siempre, con lo ya entregado o cobrado (la lista
            // de arriba solo trae lo que sigue en curso).
            onSelected: _push,
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: PickupRequestsScreen(),
                child: Text('Recolecciones'),
              ),
              PopupMenuItem(
                value: ServiceNotesScreen(),
                child: Text('Notas de servicio'),
              ),
              PopupMenuItem(value: LayawaysScreen(), child: Text('Apartados')),
              PopupMenuItem(value: QuotesScreen(), child: Text('Cotizaciones')),
            ],
          ),
          IconButton(
            tooltip: 'Historial de ventas',
            icon: const Icon(Icons.receipt_long_outlined),
            onPressed: () => _push(const SalesHistoryScreen()),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton.icon(
              onPressed: _nuevo,
              icon: const Icon(Icons.add),
              label: const Text('Nuevo'),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () {
          reload();
          return _locales;
        },
        child: FutureBuilder<List<Pedido>>(
          future: _locales,
          builder: (context, snap) {
            if (snap.hasError) {
              return const EmptyState(
                icon: Icons.error_outline,
                title: 'No se pudieron cargar los pedidos',
              );
            }
            final todos = [...?snap.data, ..._recolecciones];
            final conteo = conteoPedidos(todos);
            final visibles = ordenarPedidos(filtrarPedidos(todos, _filtro));
            return ListView(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
              children: [
                FilterChipsRow(
                  labels: [
                    for (final f in _filtros)
                      '${f?.plural ?? 'Todos'} (${conteo[f] ?? 0})',
                  ],
                  selectedIndex: _filtros.indexOf(_filtro),
                  onSelected: (i) => setState(() => _filtro = _filtros[i]),
                ),
                const SizedBox(height: 12),
                if (snap.data == null)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (visibles.isEmpty)
                  EmptyState(
                    icon: Icons.inbox_outlined,
                    title: 'Nada en curso',
                    hint: _filtro == null
                        ? 'Lo que esté por entregar o por cobrar sale aquí.'
                        : 'No hay ${_filtro!.plural.toLowerCase()} en curso.',
                  )
                else
                  for (final p in visibles)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _PedidoCard(pedido: p, onTap: () => _abrir(p)),
                    ),
                if (_filtro == null || _filtro == PedidoTipo.apartado)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'Un apartado está "por vencer" si vence en '
                      '$diasPorVencer días o menos.',
                      style: TextStyle(fontSize: 12, color: AppColors.inkMuted),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _PedidoCard extends StatelessWidget {
  const _PedidoCard({required this.pedido, required this.onTap});
  final Pedido pedido;
  final VoidCallback onTap;

  Color get _senal => switch (pedido.tono) {
    PedidoTono.urgente => AppColors.danger,
    PedidoTono.nuevo => AppColors.info,
    PedidoTono.listo => AppColors.success,
    PedidoTono.normal => AppColors.inkMuted,
  };

  @override
  Widget build(BuildContext context) {
    final p = pedido;
    return SurfaceCard(
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(p.tipo.icono, color: AppColors.ink),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${p.tipo.singular} · ${p.folio}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: AppColors.inkMuted),
                ),
                Text(
                  p.cliente,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (p.accion.isNotEmpty)
                  Text(
                    p.accion,
                    style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              StatusPill(p.estado, color: _senal),
              const SizedBox(height: 6),
              Text(
                p.importeCents == null ? 'Por definir' : money(p.importeCents!),
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              if (p.importeEtiqueta != null && p.importeCents != null)
                Text(
                  p.importeEtiqueta!,
                  style: TextStyle(fontSize: 11, color: AppColors.inkMuted),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
