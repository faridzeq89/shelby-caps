import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/app_dropdown.dart';
import '../../core/ui_kit.dart';
import '../../data/local/database.dart';
import '../../data/repositories/sales_repository.dart';
import '../../data/repositories/service_note_repository.dart';
import '../../services/auth_controller.dart';
import 'discount_input.dart';
import 'pdf_actions.dart';
import 'service_note_ticket.dart';
import 'ticket_service.dart';

String _paymentLabel(PaymentMethod m) => switch (m) {
  PaymentMethod.cash => 'Efectivo',
  PaymentMethod.card => 'Tarjeta',
  PaymentMethod.transfer => 'Transferencia',
  PaymentMethod.creditNote => 'Nota de crédito',
  PaymentMethod.giftCard => 'Tarjeta de regalo',
};

/// Lee un precio escrito a mano y lo devuelve en centavos. Vacío => `null`, que
/// aquí significa **por definir** (la pieza se recibe y el precio se acuerda
/// después). Basura => `null` también, pero quien llama distingue los dos casos
/// mirando si el texto estaba vacío: un precio mal escrito no se traga en
/// silencio, porque es lo que el cliente va a pagar.
int? precioEnCentavos(String texto) {
  final limpio = texto.trim().replaceAll(',', '');
  if (limpio.isEmpty) return null;
  final pesos = double.tryParse(limpio);
  if (pesos == null || pesos < 0) return null;
  return (pesos * 100).round();
}

/// Notas de servicio (limpieza de tenis/gorra/bolsos): crear, ver pendientes y
/// cobrar.
///
/// La nota es el **papel que se lleva el cliente**: datos del negocio (de
/// fábrica), datos del cliente, información del artículo, costo del servicio y
/// notas adicionales. El costo impreso es lo cotizado — ahí no se cobra. El
/// cobro se hace desde aquí cuando el cliente recoge: es una venta directa (sin
/// productos) que confirma el precio, liga la nota y la marca pagada.
class ServiceNotesScreen extends StatefulWidget {
  const ServiceNotesScreen({super.key, this.abrir, this.nueva = false});

  /// Entra directo al formulario de nota nueva (desde "+ Nuevo" de Pedidos).
  final bool nueva;

  /// Id de una nota cuyo detalle se abre al entrar (desde Pedidos).
  final int? abrir;

  @override
  State<ServiceNotesScreen> createState() => _ServiceNotesScreenState();
}

class _ServiceNotesScreenState extends State<ServiceNotesScreen> {
  late final AppDatabase _db = context.read<AppDatabase>();
  late final ServiceNoteRepository _repo = ServiceNoteRepository(_db);
  late final SalesRepository _sales = SalesRepository(_db);
  late Future<List<ServiceNote>> _future = _load();

  /// Lo abonado por cada nota (anticipo + abonos), para el estado de la lista.
  Map<int, int> _paid = {};

  Profile get _actor => context.read<AuthController>().currentUser!;

  Future<List<ServiceNote>> _load() async {
    _paid = await _repo.paidByNote();
    return _repo.all();
  }

  void _reload() {
    final f = _load();
    setState(() {
      _future = f;
    });
  }

  ServicePayment _pagoDe(ServiceNote n) => servicePayment(
    settled: n.saleId != null,
    cancelled: n.cancelledAt != null,
    paidCents: _paid[n.id] ?? 0,
    totalCents: serviceNoteNetTotal(n),
  );

  /// Píldora del estado: verde pagado, azul con abono, neutra pendiente.
  Widget _estadoPill(ServicePayment p) => StatusPill(
    switch (p.status) {
      ServicePayStatus.pagado => 'Pagado',
      ServicePayStatus.abono => 'Abono',
      ServicePayStatus.pendiente => 'Pendiente',
      ServicePayStatus.cancelada => 'Cancelada',
    },
    color: switch (p.status) {
      ServicePayStatus.pagado => AppColors.success,
      ServicePayStatus.abono => AppColors.info,
      ServicePayStatus.pendiente => null,
      ServicePayStatus.cancelada => AppColors.danger,
    },
  );

  @override
  void initState() {
    super.initState();
    if (widget.nueva) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _new();
      });
    }
    final id = widget.abrir;
    if (id != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final n = (await _future).where((n) => n.id == id).firstOrNull;
        if (n != null && mounted) await _openDetail(n);
      });
    }
  }

  void _toast(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  Future<int?> _locationId() async {
    final loc = await _db.select(_db.locations).getSingleOrNull();
    return loc?.id;
  }

  Future<void> _printNote(ServiceNote note) async {
    final cfg = await TicketConfig.load(_db);
    // Siempre lo más reciente: el estado de pago cambia con cada abono.
    final fresh = await _repo.byId(note.id) ?? note;
    final pago = await _repo.paymentOf(fresh);
    if (!mounted) return;
    await showDocumentActions(
      context,
      title: 'Nota ${fresh.folio}',
      filename: 'nota_${fresh.folio}',
      shareHint: 'Dársela o mandársela al cliente para reclamar su pieza',
      build: (_) => ServiceNoteTicket.build(fresh, config: cfg, payment: pago),
    );
  }

  Future<void> _new() async {
    final r = await showModalBottomSheet<_NoteFormResult>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ServiceNoteForm(repo: _repo),
    );
    if (r == null) return;
    // El anticipo se captura en el mismo formulario (opcional). Entra al corte
    // como venta directa, ligado a la nota.
    if (r.anticipoCents > 0) {
      await _cobrarAnticipo(r.note, r.anticipoCents, r.anticipoMethod);
    }
    _reload();
    if (mounted) await _printNote(r.note);
  }

  /// Registra el anticipo capturado al crear la nota. Si cubre todo lo que se
  /// cobra, la nota queda pagada.
  Future<void> _cobrarAnticipo(
    ServiceNote note,
    int cents,
    PaymentMethod method,
  ) async {
    final locId = await _locationId();
    if (locId == null) {
      _toast('Falta configurar la sucursal: el anticipo no se registró');
      return;
    }
    final neto = serviceNoteNetTotal(note);
    try {
      final result = await _sales.sellDirect(
        cashier: _actor,
        locationId: locId,
        amountCents: cents,
        payments: [PaymentInput(method, cents)],
        description:
            'Anticipo servicio ${note.folio}: '
            '${serviceItemsSummary(serviceNoteItems(note))} — '
            '${note.customerName}',
      );
      await _repo.addPayment(
        note.id,
        saleId: result.saleId,
        amountCents: cents,
        settles: neto != null && cents >= neto,
      );
    } catch (e) {
      _toast('La nota se guardó, pero el anticipo no: $e');
    }
  }

  /// Recibe dinero por la nota. [finalPago]: es el cobro al recoger (propone lo
  /// que resta y deja la nota pagada). Si no, es anticipo o abono; si alcanza
  /// para cubrir el total, también la deja pagada. Cada pago es una venta
  /// directa, así que entra al corte del día en que se recibe.
  ///
  /// Devuelve si se registró un pago.
  Future<bool> _recibirPago(
    ServiceNote note, {
    required bool finalPago,
    bool alCrear = false,
  }) async {
    final locId = await _locationId();
    if (!mounted) return false;
    if (locId == null) {
      _toast('Falta configurar la sucursal');
      return false;
    }
    final pagoPrevio = await _repo.paymentOf(note);
    if (!mounted) return false;
    final resta = pagoPrevio.remainingCents;
    final resumen =
        '${serviceItemsSummary(serviceNoteItems(note))} — '
        '${note.customerName}';
    final tipo = finalPago
        ? null
        : (pagoPrevio.paidCents == 0 ? 'Anticipo' : 'Abono');
    final input = await showModalBottomSheet<_DirectSaleInput>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _DirectSaleForm(
        title: finalPago
            ? 'Cobrar servicio'
            : (alCrear ? '¿Deja anticipo?' : 'Abonar a la nota'),
        submitLabel: finalPago ? 'Cobrar' : 'Registrar ${tipo!.toLowerCase()}',
        cancelLabel: alCrear ? 'Sin anticipo' : null,
        defaultDescription: finalPago
            ? 'Servicio ${note.folio}: $resumen'
            : '$tipo servicio ${note.folio}: $resumen',
        // Al cobrar, llega escrito lo que falta (o lo cotizado si no se ha
        // abonado nada): volver a teclearlo es donde se cobra de más o de
        // menos. En un anticipo el monto lo dice el cliente.
        defaultAmountCents: finalPago ? resta : null,
        paidCents: pagoPrevio.paidCents,
        remainingCents: resta,
      ),
    );
    if (input == null) return false;
    // Un abono que cubre lo que falta salda la nota.
    final salda = finalPago || (resta != null && input.amountCents >= resta);
    try {
      final result = await _sales.sellDirect(
        cashier: _actor,
        locationId: locId,
        amountCents: input.amountCents,
        payments: [PaymentInput(input.method, input.amountCents)],
        description: input.description,
      );
      await _repo.addPayment(
        note.id,
        saleId: result.saleId,
        amountCents: input.amountCents,
        settles: salda,
      );
      if (!mounted) return true;
      _reload();
      // Anticipo o abono sin saldar: lo que el cliente se lleva es su nota con
      // el estado al día (ABONO, abonado y resta).
      if (!salda) {
        _toast('$tipo de ${money(input.amountCents)} registrado');
        if (!alCrear) await _printNote(note);
        return true;
      }
      final cfg = await TicketConfig.load(_db);
      if (!mounted) return true;
      // Si lo cobrado es exactamente lo cotizado por pieza (sin abonos antes),
      // el ticket lleva un renglón por pieza. Si no, un solo renglón con la
      // descripción: repartir un pago parcial entre piezas sería inventar.
      final piezas = serviceNoteItems(note);
      final porPieza =
          pagoPrevio.paidCents == 0 &&
          note.discountCents == 0 &&
          piezas.every((i) => i.priceCents != null) &&
          serviceItemsTotal(piezas) == input.amountCents;
      await showDocumentActions(
        context,
        title: 'Venta ${result.folio}',
        filename: 'venta_${result.folio}',
        build: (_) => TicketService.buildPdf(
          TicketData(
            folio: result.folio,
            dateTime: DateTime.now(),
            cashierName: _actor.name,
            lines: porPieza
                ? [
                    for (final it in piezas)
                      TicketLine(
                        description:
                            '${it.serviceName} — '
                            '${serviceItemDescription(it)}',
                        qty: it.qty < 1 ? 1 : it.qty,
                        unitPriceCents: it.priceCents!,
                        lineTotalCents: it.lineTotalCents!,
                      ),
                  ]
                : [
                    TicketLine(
                      description: input.description,
                      qty: 1,
                      unitPriceCents: input.amountCents,
                      lineTotalCents: input.amountCents,
                    ),
                  ],
            subtotalCents: input.amountCents,
            discountCents: 0,
            taxCents: 0,
            totalCents: input.amountCents,
            payments: [(_paymentLabel(input.method), input.amountCents)],
            changeCents: result.changeCents,
            gift: false,
          ),
          config: cfg,
        ),
      );
      return true;
    } catch (e) {
      _toast('Error al cobrar: $e');
      return false;
    }
  }

  /// Corregir la nota: mismo formulario del alta, con los datos ya puestos.
  Future<void> _editar(ServiceNote note) async {
    final actualizada = (await showModalBottomSheet<_NoteFormResult>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ServiceNoteForm(repo: _repo, note: note),
    ))?.note;
    if (actualizada == null) return;
    _reload();
    if (!mounted) return;
    // Se reimprime en el momento: la nota que tiene el cliente en la mano ya
    // quedó vieja, y es la que va a presentar al recoger su pieza.
    await _printNote(actualizada);
  }

  Future<void> _openDetail(ServiceNote note) async {
    final theme = Theme.of(context);
    final df = DateFormat('dd/MM/yyyy HH:mm');
    final pagada = note.saleId != null;
    final cancelada = note.cancelledAt != null;
    final pago = await _repo.paymentOf(note);
    final pagos = await _repo.payments(note.id);
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Nota ${note.folio}',
                        style: theme.textTheme.titleLarge,
                      ),
                    ),
                    _estadoPill(pago),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  df.format(note.createdAt),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const Divider(height: 20),
                _detailRow('Cliente', note.customerName),
                if (note.customerPhone != null &&
                    note.customerPhone!.isNotEmpty)
                  _detailRow('WhatsApp', note.customerPhone!),
                if (note.deliveryDate != null)
                  _detailRow('Entrega', fechaEntregaLarga(note.deliveryDate!)),
                const SizedBox(height: 6),
                // Un renglón por pieza, como en la nota impresa: servicio y precio
                // arriba, la descripción de la pieza abajo.
                for (final it in serviceNoteItems(note))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                it.serviceName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            Text(
                              it.lineTotalCents == null
                                  ? 'Por definir'
                                  : money(it.lineTotalCents!),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        Text(
                          '${it.qty > 1 ? '${it.qty} × ' : ''}'
                          '${serviceItemDescription(it)}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (note.discountCents > 0 && note.priceCents != null) ...[
                  _detailRow('Subtotal', money(note.priceCents!)),
                  _detailRow('Descuento', '−${money(note.discountCents)}'),
                ],
                _detailRow(
                  'Total',
                  serviceNoteNetTotal(note) == null
                      ? 'Por definir'
                      : money(serviceNoteNetTotal(note)!),
                ),
                // Cada anticipo/abono con su fecha, y lo que falta.
                for (var i = 0; i < pagos.length; i++)
                  _detailRow(
                    pagos[i].amountCents < 0
                        ? 'Devuelto'
                        : pagada && i == pagos.length - 1
                        ? 'Pago'
                        : (i == 0 ? 'Anticipo' : 'Abono'),
                    '${pagos[i].amountCents < 0 ? '-' : ''}'
                    '${money(pagos[i].amountCents.abs())}  ·  '
                    '${df.format(pagos[i].createdAt)}',
                  ),
                if (cancelada) ...[
                  _detailRow('Cancelada', df.format(note.cancelledAt!)),
                  if (note.cancelReason != null)
                    _detailRow('Motivo', note.cancelReason!),
                ],
                if (pago.status == ServicePayStatus.abono)
                  _detailRow(
                    'Resta',
                    pago.remainingCents == null
                        ? 'Por definir'
                        : money(pago.remainingCents!),
                  ),
                if (note.notes != null && note.notes!.isNotEmpty)
                  _detailRow('Notas', note.notes!),
                const SizedBox(height: 16),
                if (!pagada && !cancelada) ...[
                  FilledButton.icon(
                    onPressed: () {
                      Navigator.of(sheetCtx).pop();
                      _recibirPago(note, finalPago: true);
                    },
                    icon: const Icon(Icons.point_of_sale),
                    label: Text(
                      pago.paidCents > 0 && pago.remainingCents != null
                          ? 'Cobrar lo que resta (${money(pago.remainingCents!)})'
                          : 'Cobrar',
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(sheetCtx).pop();
                      _recibirPago(note, finalPago: false);
                    },
                    icon: const Icon(Icons.savings_outlined),
                    label: Text(
                      pago.paidCents == 0 ? 'Dejar anticipo' : 'Abonar',
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                // Se puede corregir incluso ya cobrada: el precio o la nota del
                // estado de la pieza se capturan con el cliente enfrente y se
                // equivocan; volver a capturar la nota perdería su folio.
                if (!cancelada) ...[
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(sheetCtx).pop();
                      _editar(note);
                    },
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Corregir la nota'),
                  ),
                  const SizedBox(height: 8),
                ],
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(sheetCtx).pop();
                    _printNote(note);
                  },
                  icon: const Icon(Icons.ios_share),
                  label: const Text('Reimprimir / compartir nota'),
                ),
                // Una nota ya cobrada completa no se cancela aquí: eso es una
                // devolución de la venta, desde el historial.
                if (!cancelada && !pagada) ...[
                  const SizedBox(height: 8),
                  TextButton.icon(
                    key: const Key('cancelar-nota'),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.danger,
                    ),
                    onPressed: () {
                      Navigator.of(sheetCtx).pop();
                      _cancelar(note, pago);
                    },
                    icon: const Icon(Icons.cancel_outlined),
                    label: const Text('Cancelar nota'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Cancela la nota. Con anticipo, avisa cuánto se devuelve: sale del corte
  /// de HOY (no del día en que lo dejaron). Sin anticipo solo se marca.
  Future<void> _cancelar(ServiceNote note, ServicePayment pago) async {
    final motivo = TextEditingController();
    final devuelve = pago.paidCents;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('¿Cancelar la nota ${note.folio}?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                devuelve > 0
                    ? 'El cliente dejó ${money(devuelve)}. Se le devuelve y se '
                          'resta del corte de hoy.'
                    : 'No dejó anticipo: solo se cancela la nota.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: motivo,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Motivo (opcional)',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('No'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(devuelve > 0 ? 'Cancelar y devolver' : 'Cancelar nota'),
          ),
        ],
      ),
    );
    final reason = motivo.text;
    motivo.dispose();
    if (ok != true) return;
    final locId = await _locationId();
    if (locId == null) {
      _toast('Falta configurar la sucursal');
      return;
    }
    try {
      final devuelto = await _repo.cancel(
        note.id,
        actor: _actor,
        locationId: locId,
        reason: reason,
      );
      _toast(
        devuelto > 0
            ? 'Nota cancelada. Devuelve ${money(devuelto)} al cliente.'
            : 'Nota cancelada.',
      );
    } catch (e) {
      _toast('No se pudo cancelar: $e');
    }
    _reload();
  }

  Widget _detailRow(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      children: [
        SizedBox(
          width: 70,
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        Expanded(child: Text(value)),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final df = DateFormat('dd/MM/yy');
    return Scaffold(
      appBar: AppBar(title: const Text('Notas de servicio')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _new,
        icon: const Icon(Icons.add),
        label: const Text('Nueva nota'),
      ),
      body: FutureBuilder<List<ServiceNote>>(
        future: _future,
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final notes = snap.data!;
          if (notes.isEmpty) {
            return const EmptyState(
              icon: Icons.design_services_outlined,
              title: 'Sin notas de servicio',
              hint:
                  'Toca "Nueva nota" al recibir tenis, gorra o bolsa para '
                  'limpieza.',
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
            itemCount: notes.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, i) {
              final n = notes[i];
              final pago = _pagoDe(n);
              final items = serviceNoteItems(n);
              final one = items.length == 1 ? items.first : null;
              final sub = [
                serviceItemsSummary(items),
                if (one != null && one.brand != null && one.brand!.isNotEmpty)
                  one.brand!,
                if (one != null && one.color != null && one.color!.isNotEmpty)
                  one.color!,
                // "Sin precio" a la vista: es lo que hay que acordar antes de
                // que el cliente vuelva por su pieza.
                n.priceCents == null
                    ? 'sin precio'
                    : money(serviceNoteNetTotal(n)!),
                if (pago.status == ServicePayStatus.abono &&
                    pago.remainingCents != null)
                  'resta ${money(pago.remainingCents!)}',
              ].join(' · ');
              return SurfaceCard(
                onTap: () => _openDetail(n),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              StatusPill(n.folio),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  n.customerName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            df.format(n.createdAt),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                          ),
                        ],
                      ),
                    ),
                    _estadoPill(pago),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// Captura de la nota, con la forma que pidió el cliente el 20 ago 2026: datos
/// del cliente, información del artículo, costo del servicio y notas.
///
/// Un solo formulario sirve para **crear y para corregir** ([note] nulo = alta):
/// son los mismos campos, y tener dos pantallas gemelas garantiza que un día una
/// se queda sin el campo que se agregó en la otra. Devuelve la nota guardada.
/// Lo que devuelve el formulario: la nota guardada y, al crearla, el anticipo
/// que dejó el cliente (0 = sin anticipo).
class _NoteFormResult {
  const _NoteFormResult(
    this.note, {
    this.anticipoCents = 0,
    this.anticipoMethod = PaymentMethod.cash,
  });
  final ServiceNote note;
  final int anticipoCents;
  final PaymentMethod anticipoMethod;
}

class _ServiceNoteForm extends StatefulWidget {
  const _ServiceNoteForm({required this.repo, this.note});
  final ServiceNoteRepository repo;
  final ServiceNote? note;

  @override
  State<_ServiceNoteForm> createState() => _ServiceNoteFormState();
}

/// El borrador editable de una pieza dentro del formulario: sus propios
/// controllers de texto para no compartir estado entre renglones. Se convierte
/// a [ServiceItem] al guardar.
class _ItemDraft {
  _ItemDraft({
    this.type = ServiceItemType.tenis,
    String service = kDefaultServiceName,
    String price = '',
    String brand = '',
    String size = '',
    String color = '',
    int qty = 1,
  }) : service = TextEditingController(text: service),
       price = TextEditingController(text: price),
       brand = TextEditingController(text: brand),
       size = TextEditingController(text: size),
       color = TextEditingController(text: color),
       qty = TextEditingController(text: '$qty');

  ServiceItemType type;

  /// Qué servicio se le hace a la pieza. Sale escrito "Servicio de limpieza"
  /// (lo único que hace hoy el negocio) y se imprime como título del renglón.
  final TextEditingController service;

  /// Precio por unidad. Vacío = por definir.
  final TextEditingController price;
  final TextEditingController brand;
  final TextEditingController size;
  final TextEditingController color;
  final TextEditingController qty;

  factory _ItemDraft.fromItem(ServiceItem it, {int? fallbackPriceCents}) {
    final p = it.priceCents ?? fallbackPriceCents;
    return _ItemDraft(
      type: it.itemType,
      service: it.serviceName,
      price: p == null ? '' : (p / 100).toStringAsFixed(2),
      brand: it.brand ?? '',
      size: it.size ?? '',
      color: it.color ?? '',
      qty: it.qty < 1 ? 1 : it.qty,
    );
  }

  void dispose() {
    service.dispose();
    price.dispose();
    brand.dispose();
    size.dispose();
    color.dispose();
    qty.dispose();
  }
}

class _ServiceNoteFormState extends State<_ServiceNoteForm> {
  late final _name = TextEditingController(text: _n?.customerName ?? '');
  late final _phone = TextEditingController(text: _n?.customerPhone ?? '');
  late final _notes = TextEditingController(text: _n?.notes ?? '');
  // Una pieza al crear; al corregir, las que trae la nota (una lista siempre,
  // vía serviceNoteItems, así una nota vieja de una pieza también entra bien).
  late final List<_ItemDraft> _items = _n == null
      ? [_ItemDraft()]
      : serviceNoteItems(_n!).map((it) => _ItemDraft.fromItem(it)).toList();

  /// Total capturado a la antigua (un solo precio por nota, varias piezas). Se
  /// conserva mientras no se le ponga precio a ninguna pieza, para que corregir
  /// una nota vieja no le borre el precio que ya se le dio al cliente.
  late final int? _legacyTotal =
      _n != null && serviceNoteItems(_n!).every((i) => i.priceCents == null)
      ? _n!.priceCents
      : null;

  late DateTime? _delivery = _n?.deliveryDate;

  // Descuento en $ o % (se guarda en pesos). Al corregir, entra en pesos.
  late final _discount = TextEditingController(
    text: (_n?.discountCents ?? 0) > 0
        ? (_n!.discountCents / 100).toStringAsFixed(2)
        : '',
  );
  bool _discountPercent = false;

  // Anticipo opcional, solo al crear (después se abona desde el detalle).
  final _anticipo = TextEditingController();
  PaymentMethod _anticipoMethod = PaymentMethod.cash;

  bool _saving = false;
  String? _error;

  ServiceNote? get _n => widget.note;
  bool get _editando => widget.note != null;

  static const _types = [
    ServiceItemType.tenis,
    ServiceItemType.gorra,
    ServiceItemType.bolsa,
  ];

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _notes.dispose();
    _discount.dispose();
    _anticipo.dispose();
    for (final it in _items) {
      it.dispose();
    }
    super.dispose();
  }

  void _addItem() => setState(() => _items.add(_ItemDraft()));

  void _removeItem(int i) {
    setState(() {
      _items.removeAt(i).dispose();
    });
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Ponle el nombre del cliente');
      return;
    }
    final items = <ServiceItem>[];
    for (var i = 0; i < _items.length; i++) {
      final d = _items[i];
      final cantidad = int.tryParse(d.qty.text.trim()) ?? 0;
      if (cantidad < 1) {
        setState(
          () => _error = 'La cantidad de la pieza ${i + 1} va de 1 en adelante',
        );
        return;
      }
      // Vacío = por definir, y así se imprime. Un precio mal escrito sí se
      // reclama: es lo que el cliente va a pagar.
      final precio = precioEnCentavos(d.price.text);
      if (precio == null && d.price.text.trim().isNotEmpty) {
        setState(
          () => _error =
              'El precio de la pieza ${i + 1} no se '
              'entiende. Déjalo vacío si aún no lo acuerdas.',
        );
        return;
      }
      items.add(
        ServiceItem(
          itemType: d.type,
          service: d.service.text,
          priceCents: precio,
          brand: d.brand.text,
          size: d.size.text,
          color: d.color.text,
          qty: cantidad,
        ),
      );
    }
    if (items.isEmpty) {
      setState(() => _error = 'Agrega al menos una pieza');
      return;
    }
    final sub = _subtotal;
    if (_discountPercent && sub == null && _discount.text.trim().isNotEmpty) {
      setState(
        () => _error = 'Pon precio a las piezas para usar descuento en %',
      );
      return;
    }
    if (sub != null &&
        discountInputError(
              _discount.text,
              percent: _discountPercent,
              grossCents: sub,
            ) !=
            null) {
      setState(() => _error = 'Revisa el descuento');
      return;
    }
    final anticipo = _editando ? 0 : _anticipoCents;
    if (!_editando &&
        _anticipo.text.trim().isNotEmpty &&
        precioEnCentavos(_anticipo.text) == null) {
      setState(() => _error = 'El anticipo no se entiende');
      return;
    }
    final net = _net;
    if (net != null && anticipo > net) {
      setState(() => _error = 'El anticipo no puede pasar del total');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (_editando) {
        await widget.repo.updateDetails(
          _n!.id,
          customerName: name,
          customerPhone: _phone.text,
          priceCents: _legacyTotal,
          notes: _notes.text,
          deliveryDate: _delivery,
          discountCents: _discountCents,
          items: items,
        );
        final v = await widget.repo.byId(_n!.id);
        if (mounted && v != null) {
          Navigator.of(context).pop(_NoteFormResult(v));
        }
      } else {
        final nota = await widget.repo.create(
          customerName: name,
          customerPhone: _phone.text,
          priceCents: _legacyTotal,
          notes: _notes.text,
          deliveryDate: _delivery,
          discountCents: _discountCents,
          items: items,
        );
        if (mounted) {
          Navigator.of(context).pop(
            _NoteFormResult(
              nota,
              anticipoCents: anticipo,
              anticipoMethod: _anticipoMethod,
            ),
          );
        }
      }
    } catch (e) {
      setState(() {
        _saving = false;
        _error = '$e';
      });
    }
  }

  Widget _titulo(String texto) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 2),
    child: Text(
      texto,
      style: TextStyle(
        fontWeight: FontWeight.w800,
        fontSize: 12.5,
        letterSpacing: 0.4,
        color: AppColors.accent,
      ),
    ),
  );

  /// Total en vivo: suma de precio × cantidad de cada pieza. Si alguna pieza no
  /// tiene precio queda "por definir" (misma regla que la nota impresa).
  int? get _subtotal => serviceItemsTotal([
    for (final d in _items)
      ServiceItem(
        itemType: d.type,
        priceCents: precioEnCentavos(d.price.text),
        qty: int.tryParse(d.qty.text.trim()) ?? 1,
      ),
  ], fallback: _legacyTotal);

  /// Descuento en centavos. En % necesita el total; en $ se toma tal cual.
  int get _discountCents {
    final sub = _subtotal;
    if (_discountPercent && sub == null) return 0;
    return discountCentsFromInput(
      _discount.text,
      percent: _discountPercent,
      grossCents: sub ?? 1 << 40,
    );
  }

  int? get _net => _subtotal == null
      ? null
      : (_subtotal! - _discountCents).clamp(0, _subtotal!);

  int get _anticipoCents => precioEnCentavos(_anticipo.text) ?? 0;

  Widget _totalRow() {
    final sub = _subtotal;
    final d = _discountCents;
    final total = sub == null ? null : _net;
    return SurfaceCard(
      child: Row(
        children: [
          Expanded(
            child: Text(
              d > 0 && sub != null
                  ? 'Total  (${money(sub)} − ${money(d)})'
                  : 'Total',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          Text(
            total == null ? 'Por definir' : money(total),
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
          ),
        ],
      ),
    );
  }

  /// Descuento con selector $ / % (mismo de Cobrar en Vender).
  Widget _discountField() {
    final sub = _subtotal;
    String? error;
    if (_discountPercent && sub == null && _discount.text.trim().isNotEmpty) {
      error = 'Pon precio a las piezas para usar %';
    } else if (sub != null) {
      error = discountInputError(
        _discount.text,
        percent: _discountPercent,
        grossCents: sub,
      );
    }
    final d = _discountCents;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: SegmentedButton<bool>(
            showSelectedIcon: false,
            style: const ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            segments: const [
              ButtonSegment(value: false, label: Text('\$')),
              ButtonSegment(value: true, label: Text('%')),
            ],
            selected: {_discountPercent},
            onSelectionChanged: (v) => setState(() {
              _discountPercent = v.first;
              _discount.text = '';
            }),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            controller: _discount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'Descuento (opcional)',
              prefixText: _discountPercent ? null : '\$',
              suffixText: _discountPercent ? '%' : null,
              errorText: error,
              helperText: error == null && d > 0 && _discountPercent
                  ? '= −${money(d)}'
                  : null,
            ),
          ),
        ),
      ],
    );
  }

  /// Anticipo opcional: monto y cómo pagó. Entra al corte al crear la nota.
  Widget _anticipoField() {
    final net = _net;
    final a = _anticipoCents;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _anticipo,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'Anticipo (opcional)',
            prefixText: '\$',
            helperText: a > 0 && net != null
                ? 'Resta ${money((net - a).clamp(0, net))}'
                : 'Vacío = sin anticipo',
          ),
        ),
        if (a > 0) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final m in const [
                PaymentMethod.cash,
                PaymentMethod.card,
                PaymentMethod.transfer,
              ])
                ChoiceChip(
                  label: Text(_paymentLabel(m)),
                  selected: _anticipoMethod == m,
                  onSelected: (_) => setState(() => _anticipoMethod = m),
                ),
            ],
          ),
        ],
      ],
    );
  }

  /// Fecha prometida de entrega: se elige con el calendario y se puede quitar.
  Widget _deliveryField() {
    final d = _delivery;
    return SurfaceCard(
      onTap: _pickDelivery,
      child: Row(
        children: [
          const Icon(Icons.event_outlined),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              d == null ? 'Sin fecha — toca para elegir' : fechaEntregaLarga(d),
            ),
          ),
          if (d != null)
            IconButton(
              tooltip: 'Quitar fecha',
              onPressed: () => setState(() => _delivery = null),
              icon: const Icon(Icons.close),
            ),
        ],
      ),
    );
  }

  Future<void> _pickDelivery() async {
    final hoy = DateTime.now();
    final inicio = DateTime(hoy.year, hoy.month, hoy.day);
    final elegida = await showDatePicker(
      context: context,
      initialDate: _delivery ?? inicio.add(const Duration(days: 3)),
      firstDate: _delivery != null && _delivery!.isBefore(inicio)
          ? _delivery!
          : inicio,
      lastDate: inicio.add(const Duration(days: 365)),
      helpText: 'Fecha de entrega',
    );
    if (elegida != null) setState(() => _delivery = elegida);
  }

  /// Un renglón de pieza: tipo (chips) + servicio/precio + marca/talla/
  /// cantidad/color, con botón de quitar cuando hay más de una.
  Widget _itemCard(int i) {
    final d = _items[i];
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Pieza ${i + 1}',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                if (_items.length > 1)
                  IconButton(
                    tooltip: 'Quitar pieza',
                    onPressed: () => _removeItem(i),
                    icon: const Icon(Icons.delete_outline),
                  ),
              ],
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final t in _types)
                  ChoiceChip(
                    label: Text(serviceItemTypeLabel(t)),
                    selected: d.type == t,
                    onSelected: (_) => setState(() => d.type = t),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: d.service,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Servicio',
                helperText: 'Así sale en la nota, como título de la pieza',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: d.price,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              // Cambia el total en vivo mientras se escribe.
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Precio por pieza',
                prefixText: '\$',
                helperText: 'Vacío = por definir. Aquí no se cobra.',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: d.brand,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Marca'),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: d.size,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(labelText: 'Talla'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: d.qty,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(labelText: 'Cantidad'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: d.color,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Color'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        left: 16,
        right: 16,
        top: 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _editando ? 'Nota ${_n!.folio}' : 'Nueva nota de servicio',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            // Los datos del negocio (WhatsApp y ubicación) no se piden aquí: van
            // impresos solos, desde Ajustes → Impresoras y tickets.
            _titulo('DATOS DEL CLIENTE'),
            TextField(
              controller: _name,
              autofocus: !_editando,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Nombre'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'WhatsApp',
                helperText: 'Para avisarle cuando esté lista su pieza',
              ),
            ),
            _titulo('PIEZAS RECIBIDAS'),
            // Cada pieza es un artículo distinto (4 pares de tenis, o tenis +
            // gorra + bolsa): todas salen en la nota impresa.
            for (var i = 0; i < _items.length; i++) _itemCard(i),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _addItem,
              icon: const Icon(Icons.add),
              label: const Text('Agregar pieza'),
            ),
            _titulo('TOTAL DEL SERVICIO'),
            _discountField(),
            const SizedBox(height: 8),
            _totalRow(),
            if (!_editando) ...[_titulo('ANTICIPO'), _anticipoField()],
            _titulo('FECHA DE ENTREGA'),
            _deliveryField(),
            _titulo('NOTAS ADICIONALES'),
            TextField(
              controller: _notes,
              minLines: 2,
              maxLines: 4,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Notas',
                helperText: 'Cómo llegó la pieza: manchas, suela despegada…',
                alignLabelWithHint: true,
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: const Icon(Icons.save_outlined),
              label: Text(_editando ? 'Guardar y reimprimir' : 'Crear nota'),
            ),
          ],
        ),
      ),
    );
  }
}

class _DirectSaleInput {
  const _DirectSaleInput(this.description, this.amountCents, this.method);
  final String description;
  final int amountCents;
  final PaymentMethod method;
}

/// Cobro de una venta directa (sin productos): descripción, monto y método.
class _DirectSaleForm extends StatefulWidget {
  const _DirectSaleForm({
    required this.defaultDescription,
    this.defaultAmountCents,
    this.title = 'Cobrar servicio',
    this.submitLabel = 'Cobrar',
    this.cancelLabel,
    this.paidCents = 0,
    this.remainingCents,
  });
  final String defaultDescription;

  /// Monto propuesto (lo que resta). Nulo => el campo abre vacío.
  final int? defaultAmountCents;
  final String title;
  final String submitLabel;

  /// Botón para salir sin cobrar ("Sin anticipo"). Nulo = no se muestra.
  final String? cancelLabel;

  /// Lo ya abonado y lo que falta, para mostrarlo arriba del monto.
  final int paidCents;
  final int? remainingCents;

  @override
  State<_DirectSaleForm> createState() => _DirectSaleFormState();
}

class _DirectSaleFormState extends State<_DirectSaleForm> {
  late final _desc = TextEditingController(text: widget.defaultDescription);
  late final _amount = TextEditingController(
    text: widget.defaultAmountCents == null
        ? ''
        : (widget.defaultAmountCents! / 100).toStringAsFixed(2),
  );
  PaymentMethod _method = PaymentMethod.cash;

  static const _methods = [
    PaymentMethod.cash,
    PaymentMethod.card,
    PaymentMethod.transfer,
  ];

  @override
  void dispose() {
    _desc.dispose();
    _amount.dispose();
    super.dispose();
  }

  void _submit() {
    final cents = ((double.tryParse(_amount.text.trim()) ?? 0) * 100).round();
    if (cents <= 0 || _desc.text.trim().isEmpty) return;
    Navigator.of(
      context,
    ).pop(_DirectSaleInput(_desc.text.trim(), cents, _method));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        left: 16,
        right: 16,
        top: 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
            if (widget.paidCents > 0 || widget.remainingCents != null) ...[
              const SizedBox(height: 4),
              Text(
                [
                  if (widget.paidCents > 0)
                    'Abonado ${money(widget.paidCents)}',
                  if (widget.remainingCents != null)
                    'Resta ${money(widget.remainingCents!)}',
                ].join('  ·  '),
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _desc,
              decoration: const InputDecoration(labelText: 'Descripción'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Monto',
                prefixText: '\$',
              ),
            ),
            const SizedBox(height: 12),
            AppDropdown<PaymentMethod>(
              label: 'Método de pago',
              value: _method,
              items: [
                for (final m in _methods)
                  DropdownMenuItem(value: m, child: Text(_paymentLabel(m))),
              ],
              onChanged: (v) => setState(() => _method = v ?? _method),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _submit,
              icon: const Icon(Icons.point_of_sale),
              label: Text(widget.submitLabel),
            ),
            if (widget.cancelLabel != null) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(widget.cancelLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
