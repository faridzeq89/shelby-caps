import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/storage_notice.dart';
import '../../core/ui_kit.dart';
import '../../data/local/database.dart';
import '../../data/repositories/expense_repository.dart';
import '../../data/repositories/reports_repository.dart';
import '../../data/repositories/inventory_repository.dart';
import '../../data/repositories/layaway_repository.dart';
import '../../data/repositories/service_note_repository.dart';
import '../../services/auth_controller.dart';
import '../../services/pickup_service.dart';
import '../../services/quick_menu.dart';
import '../admin/quick_menu_screen.dart';
import '../inventory/low_stock_screen.dart';
import '../sales/layaways_screen.dart';
import '../sales/pickup_requests_screen.dart';
import '../sales/service_notes_screen.dart';
import 'por_atender.dart';
import 'quick_destinations.dart';
import 'shell_tabs.dart';

/// Inicio (modelo A): saludo, tarjeta negra con las ventas de hoy y "Nueva
/// venta", **Por atender** (lo pendiente, cada aviso lleva a su pantalla) y
/// **Accesos** (los atajos que elige el dueño; antes eran la barra de abajo).
class InicioScreen extends StatefulWidget {
  const InicioScreen({
    super.key,
    required this.onRegistrarVenta,
    required this.onGoBalance,
    this.onGoTab,
  });

  final VoidCallback onRegistrarVenta;
  final VoidCallback onGoBalance;

  /// Salta a una pestaña (los accesos a Productos). Sin él, se ignora.
  final ValueChanged<ShellTab>? onGoTab;

  @override
  State<InicioScreen> createState() => InicioScreenState();
}

class _Data {
  const _Data({
    required this.ventasHoy,
    required this.gastosHoy,
    required this.gananciaMes,
    required this.estrella,
  });
  final int ventasHoy;
  final int gastosHoy;
  final int gananciaMes;
  final String? estrella;
  int get balanceHoy => ventasHoy - gastosHoy;
}

class InicioScreenState extends State<InicioScreen> {
  late final AppDatabase _db = context.read<AppDatabase>();
  late final ReportsRepository _reports = ReportsRepository(_db);
  late final ExpenseRepository _expenses = ExpenseRepository(_db);
  late Future<_Data> _future = _load();
  late Future<PorAtenderConteos> _pendientes = _loadPendientes();

  /// Las recolecciones viven en la nube: se piden aparte para que, sin
  /// internet, lo demás de Inicio no se quede esperando.
  int _recolecciones = 0;

  @override
  void initState() {
    super.initState();
    _loadRecolecciones();
  }

  void reload() => setState(() {
    _future = _load();
    _pendientes = _loadPendientes();
    _loadRecolecciones();
  });

  Future<PorAtenderConteos> _loadPendientes() async {
    final location = await _db.select(_db.locations).getSingleOrNull();
    final apartados = location == null
        ? const <LayawaySummary>[]
        : await LayawayRepository(_db).activeLayaways(location.id);
    final c = contarApartados(
      apartados.map((a) => a.terms.expiresAt),
      DateTime.now(),
    );
    return PorAtenderConteos(
      apartadosVencidos: c.vencidos,
      apartadosPorVencer: c.porVencer,
      stockBajo: await InventoryRepository(_db).lowStockCount(),
      notasPendientes: await ServiceNoteRepository(_db).pendingCount(),
    );
  }

  Future<void> _loadRecolecciones() async {
    final svc = PickupService(_db);
    if (!svc.available) return;
    try {
      final lista = await svc
          .list(limit: 100)
          .timeout(const Duration(seconds: 8));
      final n = lista.where((r) => r.status == PickupStatus.recibida).length;
      if (mounted && n != _recolecciones) setState(() => _recolecciones = n);
    } catch (_) {
      // Sin internet o sin el SQL de recolecciones: el aviso simplemente no
      // aparece. Inicio no debe fallar por la nube.
    }
  }

  Future<_Data> _load() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));
    final monthStart = DateTime(now.year, now.month, 1);

    final hoy = await _reports.periodSummary(today, tomorrow);
    final gastosHoy = await _expenses.totalBetween(today, tomorrow);
    final mes = await _reports.periodSummary(monthStart, tomorrow);
    final gastosMes = await _expenses.totalBetween(monthStart, tomorrow);
    final top = await _reports.variantSales(monthStart, tomorrow, limit: 1);

    return _Data(
      ventasHoy: hoy.netCents,
      gastosHoy: gastosHoy,
      gananciaMes: mes.netCents - gastosMes,
      estrella: top.isEmpty ? null : top.first.productName,
    );
  }

  String _m(int c) => money(c, decimals: false);

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    return Scaffold(
      appBar: AppBar(
        title: AppBarTitle(
          title: 'SHELBY CAPS',
          subtitle: auth.isAdmin ? 'Propietario' : 'Cajero',
          logo: BrandLogo(
            onDark: !BrandLogo.isDark(AppColors.onBar),
            height: 26,
          ),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: () async => reload(),
        child: FutureBuilder<_Data>(
          future: _future,
          builder: (context, snap) {
            final d = snap.data;
            return ListView(
              padding: const EdgeInsets.all(14),
              children: [
                // Primero que nada: si el navegador no guarda seguro, que se
                // vea antes que las cifras del día.
                const StorageDurabilityNotice(),
                _saludo(context, auth),
                const SizedBox(height: 12),
                _heroCard(context, d),
                const SizedBox(height: 22),
                const SectionHeader('Por atender'),
                _porAtender(context),
                const SizedBox(height: 22),
                SectionHeader(
                  'Accesos',
                  // Los accesos son uno para todo el equipo: los acomoda el
                  // dueño (antes Menú rápido estaba solo en su menú).
                  action: !auth.isAdmin
                      ? null
                      : TextButton.icon(
                          onPressed: () => _push(const QuickMenuScreen()),
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          label: const Text('Editar'),
                        ),
                ),
                _accesos(context, auth),
                const SizedBox(height: 22),
                _miniStats(context, d),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _saludo(BuildContext context, AuthController auth) {
    final nombre = auth.currentUser?.name.trim().split(' ').first;
    final hora = DateTime.now().hour;
    final saludo = hora < 12
        ? 'Buenos días'
        : hora < 19
        ? 'Buenas tardes'
        : 'Buenas noches';
    return Text(
      nombre == null || nombre.isEmpty ? saludo : '$saludo, $nombre',
      style: Theme.of(
        context,
      ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
    );
  }

  Widget _heroCard(BuildContext context, _Data? d) {
    final muted = InverseCard.mutedOn(context);
    return InverseCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Ventas de hoy', style: TextStyle(color: muted)),
          Text(
            d == null ? '—' : _m(d.ventasHoy),
            style: const TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.w900,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _cifra(
                  'Balance',
                  d == null ? '—' : _m(d.balanceHoy),
                  muted,
                ),
              ),
              Expanded(
                child: _cifra(
                  'Gastos hoy',
                  d == null ? '—' : _m(d.gastosHoy),
                  muted,
                ),
              ),
              TextButton(
                onPressed: widget.onGoBalance,
                child: const Text('Ver balance'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: widget.onRegistrarVenta,
            icon: const Icon(Icons.point_of_sale),
            label: const Text('Nueva venta'),
          ),
        ],
      ),
    );
  }

  Widget _cifra(String label, String valor, Color muted) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: TextStyle(fontSize: 12.5, color: muted)),
      Text(
        valor,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
    ],
  );

  Widget _porAtender(BuildContext context) {
    return FutureBuilder<PorAtenderConteos>(
      future: _pendientes,
      builder: (context, snap) {
        if (snap.hasError) {
          return const SurfaceCard(
            child: Text('No se pudieron revisar los pendientes.'),
          );
        }
        final local = snap.data;
        if (local == null) {
          return const SurfaceCard(child: Text('Revisando pendientes…'));
        }
        final avisos = avisosPorAtender(
          PorAtenderConteos(
            recoleccionesNuevas: _recolecciones,
            apartadosVencidos: local.apartadosVencidos,
            apartadosPorVencer: local.apartadosPorVencer,
            stockBajo: local.stockBajo,
            notasPendientes: local.notasPendientes,
          ),
        );
        if (avisos.isEmpty) {
          return SurfaceCard(
            child: Row(
              children: [
                Icon(Icons.check_circle_outline, color: AppColors.success),
                const SizedBox(width: 12),
                const Expanded(child: Text('Todo al día')),
              ],
            ),
          );
        }
        return ActionGroup(
          children: [
            for (final a in avisos)
              ActionRow(
                icon: a.icono,
                title: a.titulo,
                subtitle: a.detalle,
                trailing: switch (a.tono) {
                  AvisoTono.urgente => StatusPill(
                    'Urgente',
                    color: AppColors.danger,
                  ),
                  AvisoTono.nuevo => StatusPill('Nuevo', color: AppColors.info),
                  AvisoTono.normal => null,
                },
                onTap: () => _push(_pantallaDe(a.destino)),
              ),
          ],
        );
      },
    );
  }

  Widget _pantallaDe(AvisoDestino d) => switch (d) {
    AvisoDestino.recolecciones => const PickupRequestsScreen(),
    AvisoDestino.apartados => const LayawaysScreen(),
    AvisoDestino.notas => const ServiceNotesScreen(),
    AvisoDestino.stockBajo => const LowStockScreen(),
  };

  Widget _accesos(BuildContext context, AuthController auth) {
    final ids = context.watch<QuickMenu>().ids;
    final accesos = accesosVisibles(ids, isAdmin: auth.isAdmin);
    return QuickTileRow(
      tiles: [
        for (final a in accesos)
          QuickTile(icon: a.icon, label: a.label, onTap: () => _abrirAcceso(a)),
      ],
    );
  }

  void _abrirAcceso(QuickDestination a) {
    if (a.tab == ShellTab.vender) {
      widget.onRegistrarVenta();
    } else if (a.tab != null) {
      widget.onGoTab?.call(a.tab!);
    } else {
      _push(a.builder!());
    }
  }

  Widget _miniStats(BuildContext context, _Data? d) {
    return Row(
      children: [
        Expanded(
          child: StatCard(
            label: 'Estrella del mes',
            value: d?.estrella ?? '—',
            size: 15,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: StatCard(
            label: 'Ganancia del mes',
            value: d == null ? '—' : _m(d.gananciaMes),
          ),
        ),
      ],
    );
  }

  Future<void> _push(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    reload();
  }
}
