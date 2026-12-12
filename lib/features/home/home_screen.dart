import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'package:provider/provider.dart';

import '../../core/ui_kit.dart';
import '../../data/local/database.dart';
import '../../services/cloud_backup_service.dart';
import '../auth/sync_conflict_dialog.dart';
import '../../services/motd_settings.dart';
import '../../services/sale_handoff.dart';
import '../catalog/catalog_home_screen.dart';
import '../motd/daily_motd.dart';
import '../reports/reports_screen.dart';
import '../sales/sale_screen.dart';
import '../sales/service_notes_screen.dart';
import 'inicio_screen.dart';
import 'mas_screen.dart';
import 'pedidos_hub_screen.dart';
import 'shell_tabs.dart';

/// Shell principal (modelo A): cinco pestañas fijas —Inicio · Vender ·
/// Pedidos · Productos · Más— abajo en teléfono y de lado desde
/// [kSideRailBreakpoint]. Un IndexedStack conserva el estado de cada pestaña
/// (p. ej. el carrito). Ya no hay menú lateral: lo que vivía ahí está en Más.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  int _index = 0;

  final _inicioKey = GlobalKey<InicioScreenState>();
  final _pedidosKey = GlobalKey<PedidosHubScreenState>();
  final _saleKey = GlobalKey<SaleScreenState>();
  // Época para reconstruir Productos al volver (datos frescos).
  int _prodEpoch = 0;

  SaleHandoff? _handoff;

  @override
  void initState() {
    super.initState();
    // La primera vez de cada día (en este aparato) se saluda con una frase
    // motivadora. Post-frame para no mostrar un diálogo a medio construir.
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShowMotd());
    WidgetsBinding.instance.addObserver(this);
    // Conflicto encontrado al arrancar (cambios aquí y en otro equipo).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final backup = context.read<CloudBackupService>();
      if (backup.pendingConflict) resolveSyncConflict(context, backup);
    });
  }

  DateTime? _lastResumeSync;

  /// Cuenta del negocio con varios equipos: al **volver** a la app se revisa si
  /// otro equipo subió algo (y se baja); al **salir**, en web, se sube lo
  /// pendiente (en la app instalada ya sube solo tras cada cambio). Subir en web
  /// recarga la página, así que no se hace con un carrito a medio armar.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final backup = context.read<CloudBackupService>();
    if (!backup.isSignedIn) return;
    final busy = _saleKey.currentState?.hasCart ?? false;
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      backup.uploadOnLeave(busy: busy);
    } else if (state == AppLifecycleState.resumed) {
      final now = DateTime.now();
      if (_lastResumeSync != null &&
          now.difference(_lastResumeSync!) < const Duration(seconds: 20)) {
        return;
      }
      _lastResumeSync = now;
      if (busy) return; // no se reemplaza la base con una venta a medias
      backup.syncWithCloud().then((r) {
        if (r == CloudSync.conflict && mounted) {
          resolveSyncConflict(context, backup);
        }
      });
    }
  }

  Future<void> _maybeShowMotd() async {
    // El saludo del día es de la versión web (el mostrador del cliente). En la
    // app instalada no aplica; además así no estorba a las pruebas de widget.
    if (!kIsWeb) return;
    final motd = MotdSettings(context.read<AppDatabase>());
    if (!await motd.shouldShowToday()) return;
    // Se marca ANTES de mostrar: si cierran la pestaña con el mensaje abierto,
    // igual cuenta como visto de hoy y no reaparece al reabrir.
    await motd.markShownToday();
    if (!mounted) return;
    await showDailyMotd(context);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Cuando alguien manda una cotización a venta (desde el menú, Inicio o la
    // propia Venta), el shell salta a la pestaña Vender para que se vea cargada.
    final handoff = context.read<SaleHandoff>();
    if (identical(handoff, _handoff)) return;
    _handoff?.removeListener(_onHandoff);
    _handoff = handoff..addListener(_onHandoff);
  }

  void _onHandoff() {
    if (!mounted || !(_handoff?.hasPending ?? false)) return;
    _goTab(ShellTab.vender.index);
  }

  @override
  void dispose() {
    _handoff?.removeListener(_onHandoff);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _onSelect(int i) {
    // Vender es la única pestaña que pregunta primero qué se va a hacer.
    if (i == ShellTab.vender.index) {
      _goVender();
    } else {
      _goTab(i);
    }
  }

  /// Barra de abajo (teléfono). Propia y no `NavigationBar` de Material para
  /// dibujar la píldora del seleccionado con los colores del kit y que las
  /// etiquetas se encojan en vez de cortarse.
  Widget _bottomBar() {
    final theme = Theme.of(context);
    return Material(
      color: theme.cardColor,
      child: SafeArea(
        top: false,
        child: Container(
          height: 64,
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: theme.dividerColor)),
          ),
          child: Row(
            children: [
              for (final t in shellTabs)
                Expanded(child: _tabButton(t)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tabButton(ShellTabInfo t) {
    final selected = t.tab.index == _index;
    final color = selected ? AppColors.onAccent : AppColors.inkMuted;
    return InkWell(
      onTap: () => _onSelect(t.tab.index),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
            decoration: BoxDecoration(
              color: selected ? AppColors.brand : Colors.transparent,
              borderRadius: BorderRadius.circular(AppRadii.pill),
            ),
            child: Icon(selected ? t.selectedIcon : t.icon,
                size: 22, color: color),
          ),
          const SizedBox(height: 3),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                t.label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w900 : FontWeight.w700,
                  color: selected ? AppColors.ink : AppColors.inkMuted,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Barra lateral (tablet horizontal y PC).
  Widget _sideRail() {
    return SafeArea(
      right: false,
      child: NavigationRail(
        selectedIndex: _index,
        onDestinationSelected: _onSelect,
        labelType: NavigationRailLabelType.all,
        destinations: [
          for (final t in shellTabs)
            NavigationRailDestination(
              icon: Icon(t.icon),
              selectedIcon: Icon(t.selectedIcon),
              label: Text(t.label),
            ),
        ],
      ),
    );
  }

  /// Ir a Vender preguntando primero **qué se va a hacer**: cobrar o cotizar.
  /// Es lo que el cliente ya conocía de Treinta.
  ///
  /// La pregunta sale **solo con el carrito vacío**. Con un carrito a medias
  /// se entra directo: "Vender" es una pestaña que conserva su estado, y
  /// preguntar cada vez que se vuelve a ella sería estorbar a media venta.
  /// Cerrar la hoja sin elegir no mueve de donde se está.
  Future<void> _goVender() async {
    final sale = _saleKey.currentState;
    if (sale != null && sale.hasCart) {
      _goTab(ShellTab.vender.index);
      return;
    }
    final choice = await showModalBottomSheet<_NuevaVentaChoice>(
      context: context,
      showDragHandle: true,
      builder: (_) => const _NuevaVentaSheet(),
    );
    if (choice == null || !mounted) return;
    if (choice == _NuevaVentaChoice.notas) {
      await Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const ServiceNotesScreen()));
      return;
    }
    _goTab(ShellTab.vender.index);
    _saleKey.currentState?.setQuoteMode(choice == _NuevaVentaChoice.cotizar);
  }

  void _goTab(int i) {
    setState(() {
      _index = i;
      if (i == ShellTab.inicio.index) _inicioKey.currentState?.reload();
      if (i == ShellTab.pedidos.index) _pedidosKey.currentState?.reload();
      if (i == ShellTab.vender.index) _saleKey.currentState?.reloadCatalog();
      if (i == ShellTab.productos.index) _prodEpoch++;
    });
  }

  void _openReports() => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => const ReportsScreen()));

  @override
  Widget build(BuildContext context) {
    // En el orden de [ShellTab]: el índice de cada pestaña es su posición aquí.
    final pages = <Widget>[
      InicioScreen(
        key: _inicioKey,
        onRegistrarVenta: _goVender,
        onGoBalance: _openReports,
        onGoTab: (t) => _onSelect(t.index),
      ),
      SaleScreen(key: _saleKey),
      PedidosHubScreen(
        key: _pedidosKey,
        onNuevaCotizacion: () {
          final sale = _saleKey.currentState;
          _goTab(ShellTab.vender.index);
          // Con una venta a medias no se toca el modo: convertirla en
          // cotización sin preguntar la perdería de vista (igual que
          // "Nueva venta" con carrito, que entra directo).
          if (sale != null && sale.hasCart) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text('Hay una venta a medias. Termínala o vacía '
                    'el carrito para cotizar.')));
            return;
          }
          sale?.setQuoteMode(true);
        },
      ),
      CatalogHomeScreen(key: ValueKey('prod-$_prodEpoch')),
      const MasScreen(),
    ];
    final stack = IndexedStack(index: _index, children: pages);

    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth >= kSideRailBreakpoint) {
        return Scaffold(
          body: Row(
            children: [
              _sideRail(),
              const VerticalDivider(width: 1),
              Expanded(child: stack),
            ],
          ),
        );
      }
      return Scaffold(body: stack, bottomNavigationBar: _bottomBar());
    });
  }
}

/// Qué elegir en la hoja "Nueva venta". `notas` no es un modo del carrito: es
/// un atajo a Notas de servicio (ver [_NuevaVentaSheet]).
enum _NuevaVentaChoice { vender, cotizar, notas }

/// Hoja "Nueva venta": cobrar, cotizar o ir a notas de servicio, elegido
/// **antes** de armar el carrito. El cliente venía de otra app que preguntaba
/// así y no encontraba dónde cotizar.
///
/// No lleva "Venta libre" (registrar un ingreso sin tocar productos): aquí el
/// inventario es un libro mayor y una venta sin líneas dejaría el stock
/// diciendo una cosa y la caja otra. Notas de servicio sí califica porque no
/// es una venta — es la nota que describe el trabajo; el cobro real pasa por
/// esa pantalla, no por el carrito.
///
/// Devuelve `null` si se cerró sin elegir — en ese caso quien la abrió no se
/// mueve de donde está.
class _NuevaVentaSheet extends StatelessWidget {
  const _NuevaVentaSheet();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Con scroll: en una pantalla corta (teléfono acostado) la hoja no cabe
    // y sin esto desborda en vez de dejarse recorrer.
    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Nueva venta', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 4),
            Text(
              'Elige qué vas a hacer. Puedes cambiar de opinión después, con '
              'el carrito ya armado.',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            _opcion(
              context,
              icon: Icons.shopping_basket_outlined,
              title: 'Venta de productos',
              hint: 'Arma el carrito con los productos y cóbralo.',
              onTap: () => Navigator.of(context).pop(_NuevaVentaChoice.vender),
            ),
            const SizedBox(height: 10),
            _opcion(
              context,
              icon: Icons.request_quote_outlined,
              title: 'Cotización',
              hint: 'Arma el carrito y guárdalo para compartirlo con el '
                  'cliente, sin cobrar ni mover inventario.',
              onTap: () =>
                  Navigator.of(context).pop(_NuevaVentaChoice.cotizar),
            ),
            const SizedBox(height: 10),
            _opcion(
              context,
              icon: Icons.design_services_outlined,
              title: 'Notas',
              hint: 'Nota de servicio (limpieza de tenis, gorra o bolsa): '
                  'sin cobrar, sin productos.',
              onTap: () => Navigator.of(context).pop(_NuevaVentaChoice.notas),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _opcion(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String hint,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    return SurfaceCard(
      onTap: onTap,
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.brand.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(AppRadii.control),
            ),
            child: Icon(icon, color: AppColors.accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title,
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(hint,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
          Icon(Icons.chevron_right, color: theme.hintColor),
        ],
      ),
    );
  }
}
