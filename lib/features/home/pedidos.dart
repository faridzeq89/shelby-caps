import 'package:flutter/material.dart';

/// Pedidos (modelo A): una sola lista de todo lo que está en curso —
/// recolecciones, notas de servicio, apartados y cotizaciones. Aquí vive la
/// regla (filtros, contador, orden); la pantalla carga y pinta, y al tocar una
/// tarjeta abre la misma pantalla de detalle de siempre.

enum PedidoTipo {
  recoleccion('Recolecciones', 'Recolección', Icons.local_shipping_outlined),
  nota('Notas', 'Nota de servicio', Icons.cleaning_services_outlined),
  apartado('Apartados', 'Apartado', Icons.bookmark_border),
  cotizacion('Cotizaciones', 'Cotización', Icons.request_quote_outlined);

  const PedidoTipo(this.plural, this.singular, this.icono);
  final String plural;
  final String singular;
  final IconData icono;
}

/// Color de la señal del estado: rojo, azul, verde o neutro.
enum PedidoTono { urgente, nuevo, listo, normal }

class Pedido {
  const Pedido({
    required this.tipo,
    required this.folio,
    required this.cliente,
    required this.estado,
    required this.tono,
    required this.fecha,
    required this.accion,
    required this.ref,
    this.importeCents,
    this.importeEtiqueta,
  });

  final PedidoTipo tipo;
  final String folio;
  final String cliente;
  final String estado;
  final PedidoTono tono;

  /// Para ordenar: lo más reciente arriba.
  final DateTime fecha;

  /// La acción siguiente, en palabras ("Cobrar al entregar").
  final String accion;

  /// Con qué se abre su detalle (id de venta, de nota, de cotización…).
  final Object ref;

  /// Nulo = por definir.
  final int? importeCents;

  /// Qué es el importe ("Resta", "Total").
  final String? importeEtiqueta;
}

/// Cuántos hay de cada tipo; la clave `null` es el total.
Map<PedidoTipo?, int> conteoPedidos(Iterable<Pedido> pedidos) {
  final c = <PedidoTipo?, int>{null: 0};
  for (final p in pedidos) {
    c[null] = c[null]! + 1;
    c[p.tipo] = (c[p.tipo] ?? 0) + 1;
  }
  return c;
}

/// Solo los de [tipo]; `null` = todos.
List<Pedido> filtrarPedidos(Iterable<Pedido> pedidos, PedidoTipo? tipo) =>
    pedidos.where((p) => tipo == null || p.tipo == tipo).toList();

int _peso(PedidoTono t) => switch (t) {
  PedidoTono.urgente => 0,
  PedidoTono.nuevo => 1,
  _ => 2,
};

/// Lo urgente primero, luego lo nuevo, luego lo más reciente.
List<Pedido> ordenarPedidos(Iterable<Pedido> pedidos) =>
    pedidos.toList()..sort((a, b) {
      final t = _peso(a.tono).compareTo(_peso(b.tono));
      return t != 0 ? t : b.fecha.compareTo(a.fecha);
    });
