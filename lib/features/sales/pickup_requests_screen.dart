import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/ui_kit.dart';
import '../../data/local/database.dart';
import '../../services/pickup_service.dart';

/// **Recolecciones**: las solicitudes de limpieza a domicilio que los clientes
/// mandan desde la página pública (`web-catalogo/recoleccion/`). Aquí se ven
/// los datos para ir por las piezas y se avanza el estatus, que el cliente
/// consulta con su liga de seguimiento.
///
/// Vive en Supabase (no en la base local): la solicitud la crea un cliente
/// desde su celular, así que solo existe en la nube.
class PickupRequestsScreen extends StatefulWidget {
  const PickupRequestsScreen({super.key});

  @override
  State<PickupRequestsScreen> createState() => _PickupRequestsScreenState();
}

class _PickupRequestsScreenState extends State<PickupRequestsScreen> {
  late final PickupService _service =
      PickupService(context.read<AppDatabase>());
  late Future<List<PickupRequest>> _future = _load();
  int _filter = 0; // 0 = pendientes, 1 = todas

  Future<List<PickupRequest>> _load() {
    if (!_service.available) {
      return Future.error('Sin conexión a Supabase configurada');
    }
    return _service.list();
  }

  void _reload() => setState(() => _future = _load());

  Future<void> _open(PickupRequest r) async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) =>
            PickupRequestDetailScreen(request: r, service: _service)));
    if (changed == true) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Recolecciones'),
        actions: [
          IconButton(
            tooltip: 'Actualizar',
            icon: const Icon(Icons.refresh),
            onPressed: _reload,
          ),
        ],
      ),
      body: Column(
        children: [
          FilterChipsRow(
            labels: const ['Pendientes', 'Todas'],
            selectedIndex: _filter,
            onSelected: (i) => setState(() => _filter = i),
          ),
          Expanded(
            child: FutureBuilder<List<PickupRequest>>(
              future: _future,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError) {
                  return EmptyState(
                    icon: Icons.cloud_off_outlined,
                    title: 'No se pudieron cargar las recolecciones',
                    hint: '${snap.error}',
                    action: OutlinedButton(
                        onPressed: _reload, child: const Text('Reintentar')),
                  );
                }
                final all = snap.data ?? [];
                final list = _filter == 0
                    ? all.where((r) => r.status.isOpen).toList()
                    : all;
                if (list.isEmpty) {
                  return EmptyState(
                    icon: Icons.local_shipping_outlined,
                    title: _filter == 0
                        ? 'Sin recolecciones pendientes'
                        : 'Sin recolecciones',
                    hint: 'Los clientes las piden desde la página '
                        '"Limpieza a domicilio" de la tienda en línea.',
                  );
                }
                return RefreshIndicator(
                  onRefresh: () async => _reload(),
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, i) => _RequestTile(
                        request: list[i], onTap: () => _open(list[i])),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Color del estatus: verde lo terminado, gris lo cancelado, naranja lo nuevo
/// (hay que atenderlo), acento lo que está en curso.
Color pickupStatusColor(PickupStatus s) => switch (s) {
      PickupStatus.entregada => AppColors.success,
      PickupStatus.cancelada => AppColors.inkMuted,
      PickupStatus.recibida => AppColors.danger,
      _ => AppColors.accent,
    };

String _totalLabel(PickupRequest r) =>
    money(r.totalCents) + (r.needsQuote ? ' + cotización' : '');

class _RequestTile extends StatelessWidget {
  const _RequestTile({required this.request, required this.onTap});
  final PickupRequest request;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = request;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return SurfaceCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('#${r.number}',
                  style: const TextStyle(fontWeight: FontWeight.w900)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(r.customerName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
              StatusPill(r.status.label, color: pickupStatusColor(r.status)),
            ],
          ),
          const SizedBox(height: 4),
          Text(
              '${DateFormat('dd/MM/yy').format(r.pickupDate)} · ${r.pickupSlot}',
              style: muted),
          const SizedBox(height: 2),
          Row(
            children: [
              Expanded(
                child: Text(
                    '${r.itemCount} ${r.itemCount == 1 ? 'artículo' : 'artículos'}'
                    ' · ${r.delivery ? 'entrega a domicilio' : 'pasa a la tienda'}',
                    style: muted),
              ),
              Text(_totalLabel(r),
                  style: const TextStyle(fontWeight: FontWeight.w800)),
            ],
          ),
        ],
      ),
    );
  }
}

/// Detalle de una solicitud: datos para ir por las piezas, lo que se va a
/// limpiar y el control de estatus.
class PickupRequestDetailScreen extends StatefulWidget {
  const PickupRequestDetailScreen(
      {super.key, required this.request, required this.service});
  final PickupRequest request;
  final PickupService service;

  @override
  State<PickupRequestDetailScreen> createState() =>
      _PickupRequestDetailScreenState();
}

class _PickupRequestDetailScreenState extends State<PickupRequestDetailScreen> {
  late PickupStatus _status = widget.request.status;
  bool _busy = false;
  bool _changed = false;

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  void _copy(String label, String text) {
    Clipboard.setData(ClipboardData(text: text));
    _toast('$label copiado');
  }

  Future<void> _set(PickupStatus s) async {
    if (s == PickupStatus.cancelada) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Cancelar recolección'),
          content: const Text(
              'El cliente verá la solicitud como cancelada en su liga de '
              'seguimiento. Se puede volver a cambiar después.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('No')),
            FilledButton(
                style:
                    FilledButton.styleFrom(backgroundColor: AppColors.danger),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Cancelar recolección')),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _busy = true);
    try {
      await widget.service.setStatus(widget.request.id, s);
      if (!mounted) return;
      setState(() {
        _status = s;
        _changed = true;
      });
      _toast('Estatus: ${s.label}');
    } catch (e) {
      if (mounted) _toast('No se pudo cambiar el estatus: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickStatus() async {
    final s = await showModalBottomSheet<PickupStatus>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final s in PickupStatus.values)
              if (widget.request.delivery || s != PickupStatus.enEntrega)
                ListTile(
                  leading: Icon(
                      s == _status
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      color: pickupStatusColor(s)),
                  title: Text(s.label),
                  onTap: () => Navigator.pop(ctx, s),
                ),
          ],
        ),
      ),
    );
    if (s != null && s != _status) await _set(s);
  }

  Widget _row(String label, String value, TextStyle? muted,
          {bool copy = false}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 96, child: Text(label, style: muted)),
            Expanded(
                child: SelectableText(value,
                    style: const TextStyle(fontWeight: FontWeight.w600))),
            if (copy)
              IconButton(
                tooltip: 'Copiar',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.copy, size: 18),
                onPressed: () => _copy(label, value),
              ),
          ],
        ),
      );

  Widget _feeRow(String label, int cents) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Expanded(child: Text(label)),
            Text(cents == 0 ? 'Gratis' : money(cents)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final r = widget.request;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final next = _status.next(delivery: r.delivery);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        appBar: AppBar(title: Text('Recolección #${r.number}')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
          children: [
            SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                          child: Text('Estatus',
                              style: theme.textTheme.titleSmall)),
                      StatusPill(_status.label,
                          color: pickupStatusColor(_status)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (next != null)
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _busy ? null : () => _set(next),
                        icon: const Icon(Icons.arrow_forward),
                        label: Text('Pasar a: ${next.label}'),
                      ),
                    ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _busy ? null : _pickStatus,
                          child: const Text('Elegir estatus'),
                        ),
                      ),
                      if (_status != PickupStatus.cancelada) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _busy
                                ? null
                                : () => _set(PickupStatus.cancelada),
                            child: const Text('Cancelar'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const SectionHeader('Cliente'),
            SurfaceCard(
              child: Column(
                children: [
                  _row('Nombre', r.customerName, muted),
                  _row('WhatsApp', r.whatsapp, muted, copy: true),
                  _row('Dirección', r.address, muted, copy: true),
                  if (r.mapsUrl != null)
                    _row('Ubicación', r.mapsUrl!, muted, copy: true),
                  _row(
                      'Recolección',
                      '${DateFormat('dd/MM/yyyy').format(r.pickupDate)}'
                          ' · ${r.pickupSlot}',
                      muted),
                  _row('Entrega',
                      r.delivery ? 'A domicilio' : 'Pasa a la tienda', muted),
                  _row(
                      'Pago',
                      r.paymentMethod == 'transferencia'
                          ? 'Transferencia'
                          : 'Efectivo',
                      muted),
                  if (r.notes != null) _row('Notas', r.notes!, muted),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const SectionHeader('Artículos'),
            SurfaceCard(
              child: Column(
                children: [
                  for (final it in r.items)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('${it.qty} × ${it.name}',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700)),
                                if (it.extras.isNotEmpty)
                                  Text(
                                      it.extras.map((e) => e.name).join(', '),
                                      style: muted),
                              ],
                            ),
                          ),
                          Text(it.lineCents == null
                              ? 'Por cotizar'
                              : money(it.lineCents!)),
                        ],
                      ),
                    ),
                  const Divider(height: 18),
                  _feeRow('Recolección', r.pickupFeeCents),
                  if (r.delivery) _feeRow('Entrega', r.deliveryFeeCents),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      const Expanded(
                          child: Text('Total',
                              style: TextStyle(
                                  fontWeight: FontWeight.w900, fontSize: 16))),
                      Text(_totalLabel(r),
                          style: const TextStyle(
                              fontWeight: FontWeight.w900, fontSize: 16)),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
                'Recibida el ${DateFormat('dd/MM/yyyy HH:mm').format(r.createdAt)}',
                style: muted),
          ],
        ),
      ),
    );
  }
}
