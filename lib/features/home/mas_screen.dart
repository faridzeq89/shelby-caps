import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/ui_kit.dart';
import '../../services/auth_controller.dart';
import '../../services/cloud_backup_service.dart';
import '../admin/access_screen.dart';
import '../admin/account_screen.dart';
import '../admin/banners_screen.dart';
import '../admin/business_card_screen.dart';
import '../admin/cloud_backup_screen.dart';
import '../admin/coupons_screen.dart';
import '../admin/demo_catalog_screen.dart';
import '../admin/factory_reset_screen.dart';
import '../admin/loyalty_config_screen.dart';
import '../admin/migrate_to_app_screen.dart';
import '../admin/palette_screen.dart';
import '../admin/printers_screen.dart';
import '../admin/publish_settings_screen.dart';
import '../admin/reconciliation_screen.dart';
import '../admin/shipping_fee_screen.dart';
import '../admin/store_ticker_screen.dart';
import '../admin/tax_settings_screen.dart';
import '../admin/users_screen.dart';
import '../customers/customers_screen.dart';
import '../expenses/expenses_screen.dart';
import '../reports/reports_screen.dart';
import '../sales/cash_session_screen.dart';
import '../sales/gift_cards_screen.dart';
import '../suppliers/suppliers_screen.dart';

class MasItem {
  const MasItem(this.id, this.label, this.icon, this.builder);

  /// Identificador estable (pruebas y, en el futuro, Accesos de Inicio).
  final String id;
  final String label;
  final IconData icon;
  final Widget Function() builder;
}

class MasSection {
  const MasSection(this.title, this.items);
  final String title;
  final List<MasItem> items;
}

/// Lo que va en la pestaña Más, ya filtrado por permisos. Es una función pura
/// (sin `BuildContext`) para poder probar qué ve cada rol.
///
/// Reemplaza al menú lateral. Los permisos son los mismos que tenía: el
/// cajero ve corte, reportes, tarjetas de regalo y clientes; todo lo demás es
/// del dueño. Los pedidos viven en la pestaña Pedidos y el catálogo en
/// Productos, por eso no están aquí.
List<MasSection> masSections({required bool isAdmin, required bool isWeb}) {
  MasItem it(String id, String label, IconData icon, Widget Function() b) =>
      MasItem(id, label, icon, b);

  final secciones = [
    MasSection('Dinero', [
      it('corte', 'Corte de caja', Icons.savings_outlined,
          () => const CashSessionScreen()),
      it('reportes', 'Reportes y balance', Icons.bar_chart_outlined,
          () => const ReportsScreen()),
      if (isAdmin)
        it('gastos', 'Gastos', Icons.payments_outlined,
            () => const ExpensesScreen()),
      it('regalo', 'Tarjetas de regalo', Icons.card_giftcard,
          () => const GiftCardsScreen()),
      if (isAdmin)
        it('iva', 'IVA', Icons.percent, () => const TaxSettingsScreen()),
    ]),
    MasSection('Clientes', [
      it('clientes', 'Clientes', Icons.people_alt_outlined,
          () => const CustomersScreen()),
      if (isAdmin) ...[
        it('puntos', 'Puntos de lealtad', Icons.stars_outlined,
            () => const LoyaltyConfigScreen()),
        it('cupones', 'Cupones de descuento',
            Icons.confirmation_number_outlined, () => const CouponsScreen()),
        it('proveedores', 'Proveedores', Icons.local_shipping_outlined,
            () => const SuppliersScreen()),
      ],
    ]),
    if (isAdmin) ...[
      MasSection('Tienda en línea', [
        it('anuncios', 'Anuncios de la tienda', Icons.campaign_outlined,
            () => const BannersScreen()),
        it('tira', 'Tira de anuncios', Icons.notifications_active_outlined,
            () => const StoreTickerScreen()),
        it('envio', 'Envío a domicilio', Icons.delivery_dining_outlined,
            () => const ShippingFeeScreen()),
        it('publicacion', 'Publicación de la tienda',
            Icons.cloud_upload_outlined, () => const PublishSettingsScreen()),
        it('tarjeta', 'Tarjeta digital', Icons.badge_outlined,
            () => const BusinessCardScreen()),
      ]),
      MasSection('Negocio', [
        it('usuarios', 'Usuarios', Icons.groups_outlined,
            () => const UsersScreen()),
        it('acceso', 'Acceso', Icons.lock_outline,
            () => const AccessScreen()),
        it('cuenta', 'Cuenta del negocio', Icons.account_circle_outlined,
            () => const AccountScreen()),
        it('impresoras', 'Impresoras y tickets', Icons.print_outlined,
            () => const PrintersScreen()),
        it('reconciliacion', 'Reconciliación', Icons.rule,
            () => const ReconciliationScreen()),
        it('prueba', 'Catálogo de prueba', Icons.science_outlined,
            () => const DemoCatalogScreen()),
      ]),
      MasSection('Este aparato', [
        it('apariencia', 'Apariencia', Icons.contrast,
            () => const PaletteScreen()),
        it('respaldo', 'Respaldo en la nube', Icons.cloud_outlined,
            () => const CloudBackupScreen()),
        if (isWeb) ...[
          it('migrar', 'Pasar a la app de iPhone', Icons.phone_iphone,
              () => const MigrateToAppScreen()),
          it('cero', 'Empezar de cero', Icons.delete_forever_outlined,
              () => const FactoryResetScreen()),
        ],
      ]),
    ],
  ];
  return [for (final s in secciones) if (s.items.isNotEmpty) s];
}

/// Pestaña Más: quién está adentro, todo lo que se configura en grupos, y
/// cerrar sesión.
class MasScreen extends StatelessWidget {
  const MasScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    final backup = context.watch<CloudBackupService>();
    final secciones = masSections(isAdmin: auth.isAdmin, isWeb: kIsWeb);

    void abrir(Widget pantalla) => Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => pantalla));

    return Scaffold(
      appBar: AppBar(title: const Text('Más')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SurfaceCard(
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: AppColors.raised,
                  foregroundColor: AppColors.ink,
                  child: const Icon(Icons.person_outline),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(auth.currentUser?.name ?? '',
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w800)),
                      Text(auth.isAdmin ? 'Propietario' : 'Cajero',
                          style: TextStyle(color: AppColors.inkMuted)),
                    ],
                  ),
                ),
                _EstadoRespaldo(backup),
              ],
            ),
          ),
          for (final s in secciones) ...[
            const SizedBox(height: 18),
            SectionHeader(s.title),
            ActionGroup(children: [
              for (final i in s.items)
                ActionRow(
                  icon: i.icon,
                  title: i.label,
                  onTap: () => abrir(i.builder()),
                ),
            ]),
          ],
          const SizedBox(height: 18),
          ActionGroup(children: [
            ActionRow(
              icon: Icons.logout,
              title: 'Cerrar sesión',
              destructive: true,
              onTap: () => _confirmLogout(context, auth),
            ),
          ]),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  Future<void> _confirmLogout(BuildContext context, AuthController auth) async {
    final backup = context.read<CloudBackupService>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cerrar sesión'),
        content: const Text('¿Salir de tu sesión?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('No')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Salir')),
        ],
      ),
    );
    if (ok != true) return;
    // Con la cuenta del negocio, salir es cerrar la cuenta en este equipo
    // (antes sube lo pendiente; los datos se quedan aquí).
    if (backup.isSignedIn) await backup.signOutAccount();
    auth.logout();
  }
}

/// Píldora con el estado del respaldo: lo que el dueño quiere saber de un
/// vistazo sin entrar a la pantalla de respaldo.
class _EstadoRespaldo extends StatelessWidget {
  const _EstadoRespaldo(this.backup);
  final CloudBackupService backup;

  @override
  Widget build(BuildContext context) {
    final (texto, color) = switch (backup.state) {
      SyncState.disabled => ('Sin nube', AppColors.inkMuted),
      SyncState.idle || SyncState.ok => ('Respaldado', AppColors.success),
      SyncState.syncing => ('Respaldando…', AppColors.info),
      SyncState.error => ('Sin respaldar', AppColors.danger),
    };
    return StatusPill(texto, color: color);
  }
}
