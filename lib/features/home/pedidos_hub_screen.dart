import 'package:flutter/material.dart';

import '../../core/ui_kit.dart';
import '../sales/layaways_screen.dart';
import '../sales/pickup_requests_screen.dart';
import '../sales/quotes_screen.dart';
import '../sales/sales_history_screen.dart';
import '../sales/service_notes_screen.dart';

/// Pestaña Pedidos. **Provisional** (Parte 2 del rediseño): por ahora abre las
/// mismas listas de siempre. En la Parte 4 se vuelve una sola lista con todo
/// lo que hay que entregar o cobrar.
class PedidosHubScreen extends StatelessWidget {
  const PedidosHubScreen({super.key});

  @override
  Widget build(BuildContext context) {
    void abrir(Widget pantalla) => Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => pantalla));

    return Scaffold(
      appBar: AppBar(title: const Text('Pedidos')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SectionHeader('Por entregar'),
          ActionGroup(children: [
            ActionRow(
              icon: Icons.local_shipping_outlined,
              title: 'Recolecciones',
              subtitle: 'Limpieza a domicilio pedida desde la página',
              onTap: () => abrir(const PickupRequestsScreen()),
            ),
            ActionRow(
              icon: Icons.design_services_outlined,
              title: 'Notas de servicio',
              subtitle: 'Piezas en limpieza',
              onTap: () => abrir(const ServiceNotesScreen()),
            ),
            ActionRow(
              icon: Icons.bookmark_border,
              title: 'Apartados',
              subtitle: 'Con anticipo, por liquidar',
              onTap: () => abrir(const LayawaysScreen()),
            ),
            ActionRow(
              icon: Icons.request_quote_outlined,
              title: 'Cotizaciones',
              onTap: () => abrir(const QuotesScreen()),
            ),
          ]),
          const SizedBox(height: 18),
          const SectionHeader('Ya cobrado'),
          ActionGroup(children: [
            ActionRow(
              icon: Icons.receipt_long_outlined,
              title: 'Historial de ventas',
              subtitle: 'Venta por venta, con su ticket',
              onTap: () => abrir(const SalesHistoryScreen()),
            ),
          ]),
        ],
      ),
    );
  }
}
