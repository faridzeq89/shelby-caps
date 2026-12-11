import 'package:flutter_test/flutter_test.dart';

import 'package:pos_boutique/features/admin/access_screen.dart';
import 'package:pos_boutique/features/admin/account_screen.dart';
import 'package:pos_boutique/features/admin/banners_screen.dart';
import 'package:pos_boutique/features/admin/business_card_screen.dart';
import 'package:pos_boutique/features/admin/cloud_backup_screen.dart';
import 'package:pos_boutique/features/admin/coupons_screen.dart';
import 'package:pos_boutique/features/admin/demo_catalog_screen.dart';
import 'package:pos_boutique/features/admin/factory_reset_screen.dart';
import 'package:pos_boutique/features/admin/loyalty_config_screen.dart';
import 'package:pos_boutique/features/admin/palette_screen.dart';
import 'package:pos_boutique/features/admin/printers_screen.dart';
import 'package:pos_boutique/features/admin/publish_settings_screen.dart';
import 'package:pos_boutique/features/admin/reconciliation_screen.dart';
import 'package:pos_boutique/features/admin/shipping_fee_screen.dart';
import 'package:pos_boutique/features/admin/store_ticker_screen.dart';
import 'package:pos_boutique/features/admin/tax_settings_screen.dart';
import 'package:pos_boutique/features/admin/users_screen.dart';
import 'package:pos_boutique/features/customers/customers_screen.dart';
import 'package:pos_boutique/features/expenses/expenses_screen.dart';
import 'package:pos_boutique/features/home/mas_screen.dart';
import 'package:pos_boutique/features/reports/reports_screen.dart';
import 'package:pos_boutique/features/sales/cash_session_screen.dart';
import 'package:pos_boutique/features/sales/gift_cards_screen.dart';

Iterable<MasItem> _items(List<MasSection> s) => s.expand((x) => x.items);
Set<String> _ids(List<MasSection> s) => _items(s).map((i) => i.id).toSet();

void main() {
  test('el cajero no ve nada de administración', () {
    final ids = _ids(masSections(isAdmin: false, isWeb: true));
    for (final prohibido in [
      'usuarios', 'respaldo', 'gastos', 'iva', 'cuenta', 'acceso', //
      'cero', 'migrar', 'anuncios', 'apariencia',
    ]) {
      expect(ids, isNot(contains(prohibido)), reason: prohibido);
    }
    expect(ids, containsAll(['corte', 'reportes', 'regalo', 'clientes']));
  });

  test('el admin ve los cinco grupos', () {
    expect(masSections(isAdmin: true, isWeb: false).map((s) => s.title),
        ['Dinero', 'Clientes', 'Tienda en línea', 'Negocio', 'Este aparato']);
  });

  test('Empezar de cero y Pasar a la app solo en web', () {
    final nativo = _ids(masSections(isAdmin: true, isWeb: false));
    expect(nativo, isNot(contains('cero')));
    expect(nativo, isNot(contains('migrar')));
    final web = _ids(masSections(isAdmin: true, isWeb: true));
    expect(web, containsAll(['cero', 'migrar']));
  });

  test('ninguna sección vacía', () {
    for (final admin in [true, false]) {
      for (final web in [true, false]) {
        for (final s in masSections(isAdmin: admin, isWeb: web)) {
          expect(s.items, isNotEmpty, reason: '${s.title} admin=$admin');
        }
      }
    }
  });

  test('cada id aparece una sola vez', () {
    final todos =
        _items(masSections(isAdmin: true, isWeb: true)).map((i) => i.id);
    expect(todos.length, todos.toSet().length);
  });

  test('nada del menú lateral se queda sin lugar', () {
    final tipos = _items(masSections(isAdmin: true, isWeb: true))
        .map((i) => i.builder().runtimeType)
        .toSet();
    expect(
        tipos,
        containsAll([
          CashSessionScreen, GiftCardsScreen, CustomersScreen, //
          LoyaltyConfigScreen, ReportsScreen, ExpensesScreen, PrintersScreen,
          UsersScreen, AccessScreen, AccountScreen, CloudBackupScreen,
          ReconciliationScreen, PaletteScreen, TaxSettingsScreen,
          BannersScreen, StoreTickerScreen, ShippingFeeScreen, CouponsScreen,
          PublishSettingsScreen, BusinessCardScreen, DemoCatalogScreen,
          FactoryResetScreen,
        ]));
  });
}
