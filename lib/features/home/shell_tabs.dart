import 'package:flutter/material.dart';

/// Las cinco pestañas fijas del modelo A. El `index` de cada una es su
/// posición en el `IndexedStack` de `HomeScreen`: `vender` tiene que seguir en
/// 1 porque `SaleHandoff` y "Nueva venta" saltan ahí.
enum ShellTab { inicio, vender, pedidos, productos, mas }

class ShellTabInfo {
  const ShellTabInfo(this.tab, this.label, this.icon, this.selectedIcon);
  final ShellTab tab;
  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// Barra de abajo en teléfono; barra lateral desde [kSideRailBreakpoint].
/// Fija a propósito: ya no la arma el dueño (Menú rápido pasa a ser los
/// "Accesos" de Inicio).
const List<ShellTabInfo> shellTabs = [
  ShellTabInfo(ShellTab.inicio, 'Inicio', Icons.home_outlined, Icons.home),
  ShellTabInfo(ShellTab.vender, 'Vender', Icons.point_of_sale_outlined,
      Icons.point_of_sale),
  ShellTabInfo(ShellTab.pedidos, 'Pedidos', Icons.receipt_long_outlined,
      Icons.receipt_long),
  ShellTabInfo(ShellTab.productos, 'Productos', Icons.inventory_2_outlined,
      Icons.inventory_2),
  ShellTabInfo(ShellTab.mas, 'Más', Icons.menu, Icons.menu),
];

/// Desde este ancho (tablet horizontal y PC) la barra va de lado.
const double kSideRailBreakpoint = 840;
