import 'package:flutter/material.dart';

/// "Por atender" de Inicio: lo pendiente del día, cada aviso lleva directo a
/// la pantalla donde se resuelve. Aquí solo vive la regla (qué se avisa, en
/// qué orden y con qué texto); la pantalla cuenta y pinta.

/// A dónde lleva un aviso.
enum AvisoDestino { recolecciones, apartados, notas, stockBajo }

/// Qué tan urgente es: decide el color de la señal (rojo, azul o neutro).
enum AvisoTono { urgente, nuevo, normal }

class Aviso {
  const Aviso({
    required this.destino,
    required this.icono,
    required this.titulo,
    required this.detalle,
    required this.tono,
  });
  final AvisoDestino destino;
  final IconData icono;
  final String titulo;
  final String detalle;
  final AvisoTono tono;
}

class PorAtenderConteos {
  const PorAtenderConteos({
    this.recoleccionesNuevas = 0,
    this.apartadosVencidos = 0,
    this.apartadosPorVencer = 0,
    this.stockBajo = 0,
    this.notasPendientes = 0,
  });
  final int recoleccionesNuevas;
  final int apartadosVencidos;
  final int apartadosPorVencer;
  final int stockBajo;
  final int notasPendientes;
}

/// "Por vencer" = vence dentro de los próximos 2 días (decisión del diseño).
const diasPorVencer = 2;

/// Cuenta apartados vencidos (ya pasó su fecha) y por vencer (dentro de
/// [diasPorVencer] días a partir de [ahora]).
({int vencidos, int porVencer}) contarApartados(
    Iterable<DateTime> vencimientos, DateTime ahora) {
  final limite = DateTime(ahora.year, ahora.month, ahora.day)
      .add(const Duration(days: diasPorVencer + 1));
  var vencidos = 0;
  var porVencer = 0;
  for (final v in vencimientos) {
    if (v.isBefore(ahora)) {
      vencidos++;
    } else if (v.isBefore(limite)) {
      porVencer++;
    }
  }
  return (vencidos: vencidos, porVencer: porVencer);
}

String _n(int n, String uno, String varios) => n == 1 ? '1 $uno' : '$n $varios';

/// Los avisos con algo que atender, lo más urgente primero. Vacío = todo al día.
List<Aviso> avisosPorAtender(PorAtenderConteos c) => [
      if (c.apartadosVencidos > 0)
        Aviso(
          destino: AvisoDestino.apartados,
          icono: Icons.event_busy_outlined,
          titulo: _n(c.apartadosVencidos, 'apartado vencido',
              'apartados vencidos'),
          detalle: 'Liberar o cobrar lo pendiente',
          tono: AvisoTono.urgente,
        ),
      if (c.recoleccionesNuevas > 0)
        Aviso(
          destino: AvisoDestino.recolecciones,
          icono: Icons.local_shipping_outlined,
          titulo: _n(c.recoleccionesNuevas, 'recolección nueva',
              'recolecciones nuevas'),
          detalle: 'Solicitudes de la tienda en línea',
          tono: AvisoTono.nuevo,
        ),
      if (c.apartadosPorVencer > 0)
        Aviso(
          destino: AvisoDestino.apartados,
          icono: Icons.bookmark_border,
          titulo: _n(c.apartadosPorVencer, 'apartado por vencer',
              'apartados por vencer'),
          detalle: 'Vencen en $diasPorVencer días o menos',
          tono: AvisoTono.normal,
        ),
      if (c.notasPendientes > 0)
        Aviso(
          destino: AvisoDestino.notas,
          icono: Icons.cleaning_services_outlined,
          titulo: _n(c.notasPendientes, 'nota de servicio sin cobrar',
              'notas de servicio sin cobrar'),
          detalle: 'Piezas en limpieza o por entregar',
          tono: AvisoTono.normal,
        ),
      if (c.stockBajo > 0)
        Aviso(
          destino: AvisoDestino.stockBajo,
          icono: Icons.inventory_2_outlined,
          titulo: _n(c.stockBajo, 'producto con poco stock',
              'productos con poco stock'),
          detalle: 'Toca para ver cuáles reabastecer',
          tono: AvisoTono.normal,
        ),
    ];
