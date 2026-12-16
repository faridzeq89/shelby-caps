import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/ui_kit.dart' show money;
import '../../data/local/database.dart';
import '../../data/repositories/service_note_repository.dart';
import 'ticket_service.dart';

String serviceItemTypeLabel(ServiceItemType t) => switch (t) {
  ServiceItemType.tenis => 'Tenis',
  ServiceItemType.gorra => 'Gorra',
  ServiceItemType.bolsa => 'Bolsos',
};

/// Resumen corto de las piezas para la lista y la descripción del cobro:
/// "2 Tenis, 1 Gorra".
String serviceItemsSummary(List<ServiceItem> items) => items
    .map(
      (i) =>
          '${i.qty > 1 ? '${i.qty} ' : ''}${serviceItemTypeLabel(i.itemType)}',
    )
    .join(', ');

const _dias = [
  'Lunes',
  'Martes',
  'Miércoles',
  'Jueves',
  'Viernes',
  'Sábado',
  'Domingo',
];
const _meses = [
  'enero',
  'febrero',
  'marzo',
  'abril',
  'mayo',
  'junio',
  'julio',
  'agosto',
  'septiembre',
  'octubre',
  'noviembre',
  'diciembre',
];

/// "Martes 02 de diciembre". A mano y no con `DateFormat('EEEE', 'es')`: la app
/// no llama a `initializeDateFormatting`, y pedir un locale sin cargarlo truena.
String fechaEntregaLarga(DateTime d) =>
    '${_dias[d.weekday - 1]} ${d.day.toString().padLeft(2, '0')} '
    'de ${_meses[d.month - 1]}';

/// Descripción de la pieza bajo el nombre del servicio:
/// "Tenis · Nike · Talla 27 · Blanco".
String serviceItemDescription(ServiceItem i) => [
  serviceItemTypeLabel(i.itemType),
  if (i.brand != null && i.brand!.isNotEmpty) i.brand!,
  if (i.size != null && i.size!.isNotEmpty) 'Talla ${i.size!}',
  if (i.color != null && i.color!.isNotEmpty) i.color!,
].join(' · ');

/// Nota de servicio en papel (rollo 80mm). Formato pedido por el cliente el
/// 29 nov 2026, tomado de un ticket de referencia de otro negocio de limpieza:
///
///   Logo + nombre, dirección y WhatsApp del negocio, centrados
///   TOTAL en grande
///   Folio, fecha, atendió, cliente
///   Fecha de entrega
///   Un renglón por pieza: servicio + precio, cantidad × precio, descripción
///   Total, notas adicionales, leyenda
///
/// El servicio ("Servicio de limpieza") es el título de cada renglón; antes la
/// cajera lo escribía en notas adicionales. El total es lo **cotizado**, no un
/// cobro: el cobro se hace después, desde Notas de servicio.
class ServiceNoteTicket {
  const ServiceNoteTicket._();

  /// [payment]: lo pagado hasta ahora (anticipo y abonos). Si no se pasa, la
  /// nota sale como pagada o pendiente según si ya se cobró.
  static Future<Uint8List> build(
    ServiceNote note, {
    TicketConfig config = const TicketConfig(),
    ServicePayment? payment,
  }) async {
    final pago =
        payment ??
        servicePayment(
          settled: note.saleId != null,
          cancelled: note.cancelledAt != null,
          paidCents: 0,
          totalCents: serviceNoteNetTotal(note),
        );
    final doc = pw.Document();
    final df = DateFormat('dd/MM/yyyy HH:mm');
    final logo = await TicketBrand.logoOrTitle(config);
    final items = serviceNoteItems(note);
    // Total = lo que se cobra (con descuento). Subtotal = suma de las piezas.
    final subtotal = note.priceCents;
    final total = serviceNoteNetTotal(note);
    final descuento = subtotal == null ? 0 : subtotal - (total ?? subtotal);
    const gris = PdfColor.fromInt(0xFF555555);
    const porDefinir = 'Por definir';

    pw.Widget punteada() => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 5),
      child: pw.Divider(
        height: 1,
        thickness: 0.6,
        color: PdfColors.grey600,
        borderStyle: pw.BorderStyle.dashed,
      ),
    );

    pw.Widget linea(String texto, {pw.TextStyle? style}) => pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 1.5),
      child: pw.Text(texto, style: style ?? const pw.TextStyle(fontSize: 9)),
    );

    pw.Widget centrado(String texto, {pw.TextStyle? style}) => pw.Center(
      child: pw.Text(
        texto,
        textAlign: pw.TextAlign.center,
        style: style ?? const pw.TextStyle(fontSize: 8.5, color: gris),
      ),
    );

    pw.Widget importe(String label, String valor, {bool bold = false}) {
      final st = pw.TextStyle(
        fontSize: 10,
        fontWeight: bold ? pw.FontWeight.bold : null,
      );
      return pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(label, style: st),
          pw.Text(valor, style: st),
        ],
      );
    }

    // Precio a la derecha de cada renglón. Una nota vieja de una sola pieza sin
    // precio por pieza muestra ahí el total que se capturó.
    String precioRenglon(ServiceItem it) {
      if (it.lineTotalCents != null) return money(it.lineTotalCents!);
      if (items.length == 1 && subtotal != null) return money(subtotal);
      return porDefinir;
    }

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.roll80,
        margin: const pw.EdgeInsets.all(8),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            // ── Encabezado del negocio (de Ajustes → Impresoras y tickets) ──
            // El logo ya trae el nombre (o, si no carga, el título en texto), así
            // que debajo solo van dirección y WhatsApp.
            logo,
            pw.SizedBox(height: 4),
            if (config.businessAddress.isNotEmpty)
              centrado(config.businessAddress),
            if (config.businessPhone.isNotEmpty)
              centrado('WhatsApp: ${config.businessPhone}'),
            punteada(),

            // ── Total en grande ──
            pw.Center(
              child: pw.Text(
                total == null ? porDefinir : money(total),
                style: pw.TextStyle(
                  fontSize: total == null ? 16 : 22,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
            centrado(
              'Total',
              style: const pw.TextStyle(fontSize: 9, color: gris),
            ),
            punteada(),

            // ── Datos de la nota y del cliente ──
            linea('Nota de servicio: ${note.folio}'),
            linea('Fecha: ${df.format(note.createdAt)}'),
            if (config.attendedBy.isNotEmpty)
              linea('Atendió: ${config.attendedBy}'),
            pw.SizedBox(height: 4),
            linea('Cliente: ${note.customerName}'),
            if (note.customerPhone != null && note.customerPhone!.isNotEmpty)
              linea('WhatsApp: ${note.customerPhone!}'),

            if (note.deliveryDate != null) ...[
              punteada(),
              pw.Text(
                'Fecha de entrega: ${fechaEntregaLarga(note.deliveryDate!)}',
                style: pw.TextStyle(
                  fontSize: 9.5,
                  fontStyle: pw.FontStyle.italic,
                ),
              ),
            ],
            punteada(),

            // ── Un renglón por pieza: servicio + precio ──
            for (var i = 0; i < items.length; i++) ...[
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Expanded(
                    child: pw.Text(
                      items[i].serviceName,
                      style: pw.TextStyle(
                        fontSize: 10,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                  pw.Text(
                    precioRenglon(items[i]),
                    style: pw.TextStyle(
                      fontSize: 10,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ],
              ),
              if (items[i].priceCents != null)
                linea(
                  '${items[i].qty < 1 ? 1 : items[i].qty} × '
                  '${money(items[i].priceCents!)}',
                  style: const pw.TextStyle(fontSize: 9, color: gris),
                )
              else if (items[i].qty > 1)
                linea(
                  '${items[i].qty} piezas',
                  style: const pw.TextStyle(fontSize: 9, color: gris),
                ),
              linea(
                serviceItemDescription(items[i]),
                style: pw.TextStyle(
                  fontSize: 9,
                  fontStyle: pw.FontStyle.italic,
                ),
              ),
              if (i < items.length - 1) pw.SizedBox(height: 5),
            ],
            punteada(),

            // ── Subtotal y descuento ──
            if (descuento > 0) ...[
              importe('Subtotal', money(subtotal!)),
              // Guion normal: la fuente del PDF no trae el signo menos (−).
              importe('Descuento', '-${money(descuento)}'),
              pw.SizedBox(height: 2),
            ],
            // ── Total ──
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'Total',
                  style: pw.TextStyle(
                    fontSize: 11,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.Text(
                  total == null ? porDefinir : money(total),
                  style: pw.TextStyle(
                    fontSize: 11,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ],
            ),

            // ── Estado de pago ──
            punteada(),
            pw.Center(
              child: pw.Text(
                pago.status.label,
                style: pw.TextStyle(
                  fontSize: 12,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
            if (pago.paidCents > 0) ...[
              pw.SizedBox(height: 3),
              importe(
                pago.status == ServicePayStatus.pagado ? 'Pagado' : 'Abonado',
                money(pago.paidCents),
              ),
            ],
            if (pago.status == ServicePayStatus.abono)
              importe(
                'Resta',
                pago.remainingCents == null
                    ? porDefinir
                    : money(pago.remainingCents!),
                bold: true,
              ),

            if (note.notes != null && note.notes!.isNotEmpty) ...[
              punteada(),
              pw.Text(
                'Notas adicionales',
                style: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 1.5),
              pw.Text(note.notes!, style: const pw.TextStyle(fontSize: 9)),
            ],

            punteada(),
            pw.Center(
              child: pw.Text(
                'Conserva esta nota para recoger tu pieza',
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
            if (config.qrData.isNotEmpty) ...[
              pw.SizedBox(height: 8),
              pw.Center(
                child: pw.BarcodeWidget(
                  barcode: pw.Barcode.qrCode(),
                  data: config.qrData,
                  width: 90,
                  height: 90,
                  drawText: false,
                ),
              ),
            ],
          ],
        ),
      ),
    );
    return doc.save();
  }
}
