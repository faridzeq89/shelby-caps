import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/palette.dart';
import 'core/theme.dart';
import 'core/ui_kit.dart';
import 'data/local/database.dart';
import 'features/auth/account_login_screen.dart';
import 'features/auth/change_pin_screen.dart';
import 'features/auth/pin_login_screen.dart';
import 'features/home/home_screen.dart';
import 'services/auth_controller.dart';
import 'services/business_card_settings.dart';
import 'services/catalog_sync_service.dart';
import 'services/cloud_backup_service.dart';
import 'services/palette_settings.dart';
import 'services/quick_menu.dart';
import 'services/sale_handoff.dart';
import 'services/session_settings.dart';
import 'services/tax_settings.dart';

/// Raíz de la app. Recibe la base y un [AuthController] ya sembrado para poder
/// inyectar una base en memoria desde los tests.
class BoutiquePosApp extends StatelessWidget {
  const BoutiquePosApp(
      {super.key,
      required this.auth,
      required this.db,
      this.backup,
      this.tax,
      this.quickMenu,
      this.paleta,
      this.session});

  final AuthController auth;
  final AppDatabase db;
  final CloudBackupService? backup;

  /// Ajuste de IVA ya cargado. Los tests pueden omitirlo: por defecto queda
  /// apagado, que es como opera este negocio.
  final TaxSettings? tax;

  /// Botones de la barra de abajo ya cargados; sin él salen los de fábrica.
  final QuickMenu? quickMenu;

  /// Colores elegidos por el dueño; sin ellos sale la paleta de fábrica.
  final PaletteSettings? paleta;

  /// Acceso directo (entrar sin PIN). Sin él queda apagado, que es lo de
  /// fábrica: siempre se pide el PIN.
  final SessionSettings? session;

  @override
  Widget build(BuildContext context) {
    final backupSvc = backup ?? CloudBackupService(db, enabled: false);
    final taxSvc = tax ?? TaxSettings(db);
    final quickSvc = quickMenu ?? QuickMenu(db);
    final paletaSvc = paleta ?? PaletteSettings(db);
    final sessionSvc = session ?? SessionSettings(db);
    return MultiProvider(
      providers: [
        Provider<AppDatabase>.value(value: db),
        ChangeNotifierProvider.value(value: auth),
        ChangeNotifierProvider<CloudBackupService>.value(value: backupSvc),
        // Una sola instancia: el retraso antes de publicar vive en ella, y con
        // instancias sueltas cada pantalla tendría su propio temporizador.
        Provider<CatalogSyncService>(
          create: (_) => CatalogSyncService(db),
          dispose: (_, s) => s.dispose(),
        ),
        ChangeNotifierProvider<SaleHandoff>(create: (_) => SaleHandoff()),
        ChangeNotifierProvider<TaxSettings>.value(value: taxSvc),
        ChangeNotifierProvider<QuickMenu>.value(value: quickSvc),
        ChangeNotifierProvider<PaletteSettings>.value(value: paletaSvc),
        ChangeNotifierProvider<SessionSettings>.value(value: sessionSvc),
        // Sin preload: no gatea nada al arrancar, la pantalla la carga sola.
        ChangeNotifierProvider<BusinessCardSettings>(
          create: (_) => BusinessCardSettings(db),
        ),
      ],
      // Dos paletas fijas; la apariencia que eligió el dueño decide cuál. El
      // `builder` copia la paleta efectiva a `AppColors` para que las pantallas
      // que lo leen directo sigan el mismo modo que el tema (incluido
      // "igual que el teléfono", que solo se conoce aquí adentro).
      child: Consumer<PaletteSettings>(
        builder: (context, settings, _) => MaterialApp(
          title: 'SHELBY CAPS',
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(Palette.light),
          darkTheme: buildAppTheme(Palette.dark),
          themeMode: settings.themeMode,
          builder: (context, child) =>
              _PaletteScope(child: child ?? const SizedBox.shrink()),
          home: const _RootGate(),
        ),
      ),
    );
  }
}

/// Copia la paleta efectiva (clara u oscura) a [AppColors] y, cuando el
/// brillo **cambia** con la app abierta, repinta el árbol completo.
///
/// Hace falta lo segundo porque muchas piezas leen `AppColors` directo, sin
/// depender del tema: una pestaña `const` (Más, Pedidos) no se reconstruye
/// sola y se quedaba con el color viejo — texto negro sobre tarjeta casi
/// negra. `markNeedsBuild` en cada elemento reconstruye sin perder estado
/// (el carrito sigue ahí). Solo corre al cambiar de modo, no en cada frame.
class _PaletteScope extends StatefulWidget {
  const _PaletteScope({required this.child});
  final Widget child;

  @override
  State<_PaletteScope> createState() => _PaletteScopeState();
}

class _PaletteScopeState extends State<_PaletteScope> {
  Brightness? _applied;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    AppColors.apply(
        brightness == Brightness.dark ? Palette.dark : Palette.light);
    if (_applied != null && _applied != brightness) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        void rebuild(Element e) {
          e.markNeedsBuild();
          e.visitChildren(rebuild);
        }

        WidgetsBinding.instance.rootElement?.visitChildren(rebuild);
      });
    }
    _applied = brightness;
    return widget.child;
  }
}

/// Decide qué pantalla mostrar según el estado de sesión.
class _RootGate extends StatelessWidget {
  const _RootGate();

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    final backup = context.watch<CloudBackupService>();
    // Con nube, la puerta es la cuenta del negocio (correo y contraseña). Sin
    // internet al primer inicio se puede entrar con PIN para no dejar de vender.
    if (!auth.isLoggedIn &&
        backup.cloudAvailable &&
        !backup.isSignedIn &&
        !backup.pinFallback) {
      return const AccountLoginScreen();
    }
    if (!auth.isLoggedIn) return const PinLoginScreen();
    if (auth.mustChangePin) return const ChangePinScreen();
    return const HomeScreen();
  }
}
