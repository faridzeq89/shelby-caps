import 'package:flutter/material.dart';

import '../customers/customers_screen.dart';
import '../expenses/expenses_screen.dart';
import '../reports/reports_screen.dart';
import '../sales/gift_cards_screen.dart';
import '../sales/layaways_screen.dart';
import '../sales/pickup_requests_screen.dart';
import '../sales/quotes_screen.dart';
import '../sales/sales_history_screen.dart';
import '../sales/service_notes_screen.dart';
import 'shell_tabs.dart';

/// Un acceso posible de Inicio (lo que antes armaba la barra de abajo).
///
/// Hay dos clases y la diferencia importa:
///
/// - **Pestañas** ([tab] no nulo): Vender y Productos saltan a su pestaña,
///   que conserva su estado (el carrito no se pierde).
/// - **Atajos** ([builder] no nulo): abren una pantalla encima.
class QuickDestination {
  const QuickDestination({
    required this.id,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    this.tab,
    this.builder,
    this.adminOnly = false,
  }) : assert(
         tab != null || builder != null,
         'Un destino es pestaña o abre una pantalla',
       );

  /// Clave estable con la que se guarda la configuración. **No renombrar**: es
  /// lo que queda escrito en la base del dueño.
  final String id;
  final String label;
  final IconData icon;
  final IconData selectedIcon;

  /// Pestaña del shell a la que salta.
  final ShellTab? tab;

  /// Pantalla que se abre encima, para los atajos.
  final Widget Function()? builder;

  final bool adminOnly;

  bool get isTab => tab != null;
}

/// Todo lo que se puede poner en Accesos. El orden de esta lista es
/// el que se ofrece al configurar.
const quickDestinations = <QuickDestination>[
  QuickDestination(
    id: 'vender',
    label: 'Vender',
    icon: Icons.point_of_sale_outlined,
    selectedIcon: Icons.point_of_sale,
    tab: ShellTab.vender,
  ),
  QuickDestination(
    id: 'inventario',
    label: 'Productos',
    icon: Icons.inventory_2_outlined,
    selectedIcon: Icons.inventory_2,
    tab: ShellTab.productos,
  ),
  QuickDestination(
    id: 'pedidos',
    label: 'Pedidos',
    icon: Icons.assignment_outlined,
    selectedIcon: Icons.assignment,
    tab: ShellTab.pedidos,
  ),
  QuickDestination(
    id: 'historial',
    label: 'Ventas',
    icon: Icons.history,
    selectedIcon: Icons.history,
    builder: SalesHistoryScreen.new,
  ),
  QuickDestination(
    id: 'balance',
    label: 'Balance',
    icon: Icons.bar_chart_outlined,
    selectedIcon: Icons.bar_chart,
    builder: ReportsScreen.new,
  ),
  QuickDestination(
    id: 'cotizaciones',
    label: 'Cotizar',
    icon: Icons.request_quote_outlined,
    selectedIcon: Icons.request_quote,
    builder: QuotesScreen.new,
  ),
  QuickDestination(
    id: 'apartados',
    label: 'Apartados',
    icon: Icons.bookmark_border,
    selectedIcon: Icons.bookmark,
    builder: LayawaysScreen.new,
  ),
  QuickDestination(
    id: 'giftcards',
    label: 'Tarjetas',
    icon: Icons.card_giftcard,
    selectedIcon: Icons.card_giftcard,
    builder: GiftCardsScreen.new,
  ),
  QuickDestination(
    id: 'recolecciones',
    label: 'Recolecciones',
    icon: Icons.local_shipping_outlined,
    selectedIcon: Icons.local_shipping,
    builder: PickupRequestsScreen.new,
  ),
  QuickDestination(
    id: 'notas',
    label: 'Notas',
    icon: Icons.cleaning_services_outlined,
    selectedIcon: Icons.cleaning_services,
    builder: ServiceNotesScreen.new,
  ),
  QuickDestination(
    id: 'clientes',
    label: 'Clientes',
    icon: Icons.people_alt_outlined,
    selectedIcon: Icons.people_alt,
    builder: CustomersScreen.new,
  ),
  QuickDestination(
    id: 'gastos',
    label: 'Gastos',
    icon: Icons.receipt_long_outlined,
    selectedIcon: Icons.receipt_long,
    builder: ExpensesScreen.new,
    adminOnly: true,
  ),
];

QuickDestination? destinationById(String id) {
  for (final d in quickDestinations) {
    if (d.id == id) return d;
  }
  return null;
}

/// Los accesos que se muestran en Inicio: resuelve los ids guardados, ignora
/// los que ya no existen (como "inicio" de la barra vieja) y los de dueño
/// cuando entra un cajero.
List<QuickDestination> accesosVisibles(
  Iterable<String> ids, {
  required bool isAdmin,
}) => ids
    .map(destinationById)
    .whereType<QuickDestination>()
    .where((d) => isAdmin || !d.adminOnly)
    .toList();
