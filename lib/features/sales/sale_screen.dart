import 'dart:async';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/money.dart';
import '../../core/permissions.dart';
import '../../core/search_text.dart';
import '../../core/ui_kit.dart';
import '../../data/local/database.dart';
import '../../data/repositories/catalog_repository.dart';
import '../../data/repositories/customer_repository.dart';
import '../../data/repositories/gift_card_repository.dart';
import '../../data/repositories/inventory_repository.dart';
import '../../data/repositories/loyalty_repository.dart';
import '../../data/repositories/quote_repository.dart';
import '../../data/repositories/sales_repository.dart';
import '../../services/auth_controller.dart';
import '../../services/catalog_sync_service.dart';
import '../../services/cloud_backup_service.dart';
import '../../services/sale_handoff.dart';
import '../../services/tax_settings.dart';
import '../../services/image_service.dart';
import '../customers/customers_screen.dart';
import '../inventory/inventory_home_screen.dart';
import '../inventory/low_stock_screen.dart';
import '../scan/scanner_screen.dart';
import 'discount_input.dart';
import 'gift_cards_screen.dart';
import 'layaways_screen.dart';
import 'returns_screen.dart';
import 'quotes_screen.dart';
import 'pdf_actions.dart';
import 'ticket_service.dart';
import 'variant_picker.dart';

class _CartLine {
  _CartLine(this.product, this.variant, this.retailUnitPriceCents, this.qty)
    : unitPriceCents = retailUnitPriceCents;
  final Product product;
  final Variant variant;

  /// Precio normal (menudeo) de la variante: no cambia con la cantidad.
  final int retailUnitPriceCents;

  /// Precio unitario **efectivo**: menudeo o mayoreo. Lo recalcula [_reprice].
  int unitPriceCents;

  /// True cuando el precio unitario cayó a un escalón de mayoreo.
  bool wholesaleApplied = false;

  /// True cuando el cajero fijó un precio a mano (descuento del día que no es
  /// mayoreo). Protege el precio de que [_reprice] lo pise al cambiar el carrito.
  bool priceOverridden = false;

  int qty;
  int lineDiscountCents = 0;

  int get lineTotal => unitPriceCents * qty;

  /// Importe de la línea tras su descuento propio.
  int get net => (lineTotal - lineDiscountCents).clamp(0, lineTotal);
  String get title =>
      '${product.name}  ${variant.size ?? ''} ${variant.color ?? ''}'.trim();
}

class SaleScreen extends StatefulWidget {
  const SaleScreen({super.key});

  @override
  State<SaleScreen> createState() => SaleScreenState();
}

class SaleScreenState extends State<SaleScreen> {
  late final AppDatabase _db = context.read<AppDatabase>();
  late final CatalogRepository _catalog = CatalogRepository(_db);
  late final SalesRepository _sales = SalesRepository(_db);
  late final InventoryRepository _inventory = InventoryRepository(_db);
  late final CustomerRepository _customers = CustomerRepository(_db);
  late final LoyaltyRepository _loyalty = LoyaltyRepository(_db);
  late final GiftCardRepository _giftCards = GiftCardRepository(_db);
  late final QuoteRepository _quotes = QuoteRepository(_db);
  final _scanCtrl = TextEditingController();
  final _scanFocus = FocusNode();
  final _lines = <_CartLine>[];
  // Umbral global de mayoreo: piezas en el carrito (todos los modelos suman)
  // para que el mayoreo se active. Se carga al entrar a la pantalla.
  int _wholesaleThreshold = wholesaleThresholdFallback;
  int? _locationId;
  int _lowStock = 0;
  Customer? _customer; // cliente opcional asignado a la venta
  int? _originQuoteId; // cotización de origen si el carrito se cargó de una

  /// Modo cotización: el dueño dijo desde el arranque que esto no se cobra.
  /// **Solo cambia cuál es el botón grande** — los dos siguen a la vista, para
  /// que pueda cambiar de opinión con el carrito ya armado, que es la ventaja
  /// de decidir al final y no se sacrifica por preguntar al principio.
  bool _quoteMode = false;

  // Vitrina
  List<Category> _categories = [];
  List<Product> _allProducts = [];
  List<Product> _products = []; // lo que se ve: categoría + búsqueda
  Map<int, String> _searchIndex = {};
  String _query = ''; // lo tecleado en "Busca o escanea"
  int? _categoryFilter; // null = todas

  // Ancho a partir del cual mostramos los dos paneles (tablet horizontal).
  static const _wideBreakpoint = 720.0;

  // El escaneo por cámara solo aplica en móvil; en PC se usa lector USB.
  static bool get _cameraCapable =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  Profile get _cashier => context.read<AuthController>().currentUser!;

  int get _total => _lines.fold(0, (s, l) => s + l.net);
  int get _tax => _lines.fold(
    0,
    (s, l) => s + taxIncludedBreakdown(l.net, l.product.taxRateBps).taxCents,
  );

  static const _lineAuthThreshold =
      0.15; // descuento por línea que exige gerente
  int get _itemCount => _lines.fold(0, (s, l) => s + l.qty);

  /// ¿Hay algo en el carrito? Lo consulta el shell antes de preguntar el tipo
  /// de venta: con un carrito a medias, preguntar sería estorbar a media venta.
  bool get hasCart => _lines.isNotEmpty;

  /// La elección de la hoja "Nueva venta" (ver `home_screen.dart`).
  void setQuoteMode(bool value) {
    if (_quoteMode == value) return;
    setState(() => _quoteMode = value);
  }

  @override
  void initState() {
    super.initState();
    _db.select(_db.locations).getSingleOrNull().then((loc) {
      if (mounted) setState(() => _locationId = loc?.id);
    });
    _catalog.wholesaleThreshold().then((t) {
      if (mounted) setState(() => _wholesaleThreshold = t);
    });
    _refreshLowStock();
    _loadCatalog();
  }

  /// ¿El mayoreo está activo ahora mismo? Depende del total de piezas del
  /// carrito contra el umbral global. Lo usan la vitrina y el carrito para
  /// mostrar el "Precio mayoreo" apagado o encendido.
  bool get _wholesaleOn => wholesaleActive(_itemCount, _wholesaleThreshold);

  Future<void> _loadCatalog() async {
    final cats = await _catalog.categories(activeOnly: true);
    final prods = await _catalog.productsByCategory(null, limit: 5000);
    final index = await _catalog.productSearchIndex();
    if (mounted) {
      setState(() {
        _categories = cats;
        _allProducts = prods;
        _searchIndex = index;
        _applyFilter();
      });
    }
  }

  /// Vitrina = productos de la categoría elegida que coinciden con lo tecleado
  /// (nombre, marca, categoría, SKU, talla, color o código; sin acentos). Se
  /// filtra en memoria: con cientos de productos es instantáneo.
  void _applyFilter() {
    _products = [
      for (final p in _allProducts)
        if ((_categoryFilter == null || p.categoryId == _categoryFilter) &&
            matchesSearch(
              _query,
              _searchIndex[p.id] ?? normalizeSearch(p.name),
            ))
          p,
    ];
  }

  void _setQuery(String value) => setState(() {
    _query = value;
    _applyFilter();
  });

  void _clearQuery() {
    _scanCtrl.clear();
    if (_query.isNotEmpty) _setQuery('');
  }

  /// Recarga la vitrina sin perder el carrito. La llama el shell al volver a la
  /// pestaña Vender (p. ej. tras cargar el catálogo de prueba desde Admin), y
  /// de paso recoge una cotización pendiente de "pasar a venta".
  void reloadCatalog() {
    _loadCatalog();
    _refreshLowStock();
    unawaited(_consumeHandoff());
  }

  void _selectCategory(int? id) => setState(() {
    _categoryFilter = id;
    _applyFilter();
  });

  Future<void> _refreshLowStock() async {
    final n = await _inventory.lowStockCount();
    if (mounted) setState(() => _lowStock = n);
  }

  Future<void> _openInventory(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    _refreshLowStock();
    _loadCatalog();
    _scanFocus.requestFocus();
  }

  @override
  void dispose() {
    _scanCtrl.dispose();
    _scanFocus.dispose();
    super.dispose();
  }

  void _toast(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  void _addVariant(
    Product product,
    Variant variant, {
    int? priceOverrideCents,
  }) {
    setState(() {
      final existing = _lines
          .where((l) => l.variant.id == variant.id)
          .firstOrNull;
      if (existing != null) {
        existing.qty++;
      } else {
        // El menudeo ya lleva el descuento de oferta del producto (si tiene);
        // un precio dado a mano (servicio) manda y no se descuenta.
        final retail =
            priceOverrideCents ??
            discountedPrice(
              effectivePrice(product, variant),
              product.discountKind,
              product.discountValue,
            );
        _lines.add(_CartLine(product, variant, retail, 1));
      }
      _reprice();
    });
  }

  /// Recalcula el precio unitario de cada línea según el mayoreo. El mayoreo se
  /// activa por el **total de piezas del carrito** (todos los modelos suman): al
  /// alcanzar el umbral global, cada producto que tenga precio de mayoreo cae a
  /// ese precio; los que no lo tengan siguen en menudeo.
  void _reprice() {
    final active = wholesaleActive(_itemCount, _wholesaleThreshold);
    for (final l in _lines) {
      // Un precio fijado a mano manda sobre el mayoreo: no se recalcula.
      if (l.priceOverridden) continue;
      final wholesale = l.product.wholesalePriceCents;
      final applies = active && wholesale != null;
      l.unitPriceCents = applies ? wholesale : l.retailUnitPriceCents;
      l.wholesaleApplied = applies;
    }
  }

  /// Enter en "Busca o escanea" (o un código leído por la cámara / lector).
  /// Si es un código de barras, agrega directo como siempre. Si no, es una
  /// búsqueda: la vitrina ya quedó filtrada mientras se tecleaba; con un solo
  /// resultado se abre ese producto, y con varios se deja la lista filtrada.
  Future<void> _onScan(String code) async {
    _scanFocus.requestFocus();
    final text = code.trim();
    if (text.isEmpty) return;
    final variant = await _catalog.resolveByCode(text);
    if (!mounted) return;
    if (variant != null) {
      _clearQuery();
      final product = await _catalog.productOfVariant(variant);
      if (product != null) _addVariant(product, variant);
      return;
    }
    // Un código de la cámara no pasa por onChanged: filtrar con él.
    if (_query != text) {
      _scanCtrl.text = text;
      _setQuery(text);
    }
    if (_products.length == 1) {
      final only = _products.first;
      _clearQuery();
      await _onTapProduct(only);
    } else if (_products.isEmpty) {
      _toast('Sin resultados para "$text"');
    }
  }

  Future<void> _scanWithCamera() async {
    final code = await scanBarcodeWithCamera(context);
    if (code != null) await _onScan(code);
  }

  Future<void> _pickCustomer() async {
    final c = await pickCustomer(context, _customers);
    if (c != null && mounted) setState(() => _customer = c);
  }

  Future<void> _openSearch() async {
    final picked = await pickProductAndVariant(context, _catalog);
    if (picked != null) _addVariant(picked.$1, picked.$2);
    _scanFocus.requestFocus();
  }

  /// Al tocar un producto de la vitrina: elegir talla/color y agregar.
  Future<void> _onTapProduct(Product product) async {
    final variant = await pickVariant(context, _catalog, product);
    if (variant == null || !mounted) return;
    // Servicio sin tarifa fija (limpieza de gorra): el precio depende de cómo
    // llegue la prenda, así que se pregunta al agregarlo en vez de meter un
    // renglón en $0 que el cajero cobraría sin darse cuenta.
    if (product.esServicio && effectivePrice(product, variant) == 0) {
      final cents = await _askPesos('Precio de ${product.name}');
      if (cents == null || cents <= 0 || !mounted) return;
      _addVariant(product, variant, priceOverrideCents: cents);
      return;
    }
    _addVariant(product, variant);
  }

  /// Pide un importe en pesos y lo devuelve en centavos.
  Future<int?> _askPesos(String title) async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(prefixText: '\$'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Agregar'),
          ),
        ],
      ),
    );
    if (ok != true) return null;
    final v = double.tryParse(ctrl.text.trim());
    return v == null ? null : (v * 100).round();
  }

  void _changeQty(_CartLine line, int delta) {
    setState(() {
      line.qty += delta;
      if (line.qty <= 0) _lines.remove(line);
      _reprice();
    });
  }

  // -------------------------------------------------------------------------
  // Cotizaciones
  // -------------------------------------------------------------------------

  /// Guarda el carrito actual como cotización (no cobra, no toca inventario).
  Future<void> _saveQuote() async {
    if (_lines.isEmpty) return;
    final opts = await showModalBottomSheet<_QuoteOptions>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _QuoteOptionsSheet(customer: _customer),
    );
    if (opts == null) return;
    try {
      final draft = [
        for (final l in _lines)
          QuoteDraftLine(
            variantId: l.variant.id,
            qty: l.qty,
            unitPriceCents: l.unitPriceCents,
            lineDiscountCents: l.lineDiscountCents,
          ),
      ];
      final q = await _quotes.create(
        actor: _cashier,
        lines: draft,
        customerId: _customer?.id,
        notes: opts.notes,
        validDays: opts.validDays,
      );
      if (!mounted) return;
      _toast('Cotización ${q.folio} guardada');
      setState(() {
        _lines.clear();
        _customer = null;
        _originQuoteId = null;
        _quoteMode = false;
      });
      _scanFocus.requestFocus();
    } catch (e) {
      _toast('No se pudo guardar la cotización: $e');
    }
  }

  /// Abre la lista de cotizaciones; si se elige una para "pasar a venta", la
  /// carga al carrito.
  Future<void> _openQuotes() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const QuotesScreen()));
    // La cotización elegida llega por el handoff, no por el resultado del
    // `push`: así "Pasar a venta" también funciona desde el menú o Inicio.
    await _consumeHandoff();
    _scanFocus.requestFocus();
  }

  /// Carga la cotización que alguien haya dejado esperando, si hay.
  Future<void> _consumeHandoff() async {
    final pending = context.read<SaleHandoff>().take();
    if (pending != null) await _loadQuote(pending);
  }

  /// Carga los renglones de una cotización al carrito (respetando su precio) y
  /// recuerda su origen para marcarla convertida al cobrar.
  Future<void> _loadQuote(Quote q) async {
    final lines = await _quotes.linesOf(q.id);
    final loaded = <_CartLine>[];
    for (final l in lines) {
      final v = await _catalog.variantById(l.variantId);
      if (v == null) continue;
      final p = await _catalog.productOfVariant(v);
      if (p == null) continue;
      final cl = _CartLine(p, v, l.unitPriceCents, l.qty);
      cl.lineDiscountCents = l.lineDiscountCents;
      loaded.add(cl);
    }
    Customer? cust;
    if (q.customerId != null) cust = await _customers.byId(q.customerId!);
    if (!mounted) return;
    setState(() {
      _lines
        ..clear()
        ..addAll(loaded);
      _customer = cust;
      _originQuoteId = q.id;
      // Se pasó a venta: el botón grande vuelve a ser Cobrar.
      _quoteMode = false;
      _reprice();
    });
    _toast('Cotización ${q.folio} cargada al carrito');
  }

  Future<void> _checkout() async {
    if (_lines.isEmpty || _locationId == null) return;
    // Se lee ANTES de abrir la hoja de cobro: después hay un `await` de por
    // medio y el contexto ya no es seguro.
    final taxEnabled = context.read<TaxSettings>().enabled;
    final payment = await showModalBottomSheet<_PaymentResult>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _PaymentSheet(
        grossCents: _total,
        customers: _customers,
        loyalty: _loyalty,
        giftCards: _giftCards,
        initialCustomer: _customer,
      ),
    );
    if (payment == null) return;
    // El cliente pudo elegirse/cambiarse dentro del cobro.
    if (mounted) setState(() => _customer = payment.customer);

    CheckoutResult result;
    try {
      result = await _sales.checkout(
        cashier: _cashier,
        locationId: _locationId!,
        lines: [
          for (final l in _lines)
            CheckoutLine(
              product: l.product,
              variant: l.variant,
              qty: l.qty,
              unitPriceCents: l.unitPriceCents,
              lineDiscountCents: l.lineDiscountCents,
            ),
        ],
        payments: payment.payments,
        discountCents: payment.discountCents,
        discountReason: payment.discountReason,
        customerId: _customer?.id,
        redeemPoints: payment.redeemPoints,
        taxEnabled: taxEnabled,
      );
    } catch (e) {
      _toast('Error al cobrar: $e');
      return;
    }

    // Si el carrito venía de una cotización, márcala convertida.
    if (_originQuoteId != null) {
      await _quotes.markConverted(_originQuoteId!, result.saleId);
    }

    // Respaldo en la nube tras la venta (sin bloquear).
    if (mounted) {
      context.read<CloudBackupService>().backupSoon();
      context.read<CatalogSyncService>().publishSoon();
    }

    // La venta YA quedó registrada. La impresión es aparte: si falla, no se
    // pierde la venta.
    final ticket = TicketData(
      folio: result.folio,
      dateTime: DateTime.now(),
      cashierName: _cashier.name,
      lines: [
        for (final l in _lines)
          TicketLine(
            description: l.title,
            qty: l.qty,
            unitPriceCents: l.unitPriceCents,
            lineTotalCents: l.net,
          ),
      ],
      subtotalCents: result.grossCents,
      discountCents: result.discountCents,
      taxCents: result.taxCents,
      totalCents: result.totalCents,
      payments: [
        for (final p in payment.payments)
          (_methodLabel(p.method), p.amountCents),
      ],
      changeCents: result.changeCents,
      gift: payment.gift,
    );

    final ticketCfg = await TicketConfig.load(_db);

    var printed = true;
    if (mounted) {
      // Se ofrece compartir además de imprimir: mandarle el ticket al cliente
      // por WhatsApp es lo más común, y antes había que guardarlo como PDF y
      // buscarlo a mano.
      await showDocumentActions(
        context,
        title: 'Ticket ${result.folio}',
        filename: 'ticket_${result.folio}',
        build: (_) => TicketService.buildPdf(ticket, config: ticketCfg),
      );
    } else {
      printed = false;
    }

    if (!mounted) return;
    await _showDone(result, printed);
    setState(() {
      _lines.clear();
      _customer = null;
      _originQuoteId = null;
      _quoteMode = false;
    });
    _refreshLowStock();
    _loadCatalog();
    _scanFocus.requestFocus();
  }

  Future<void> _showDone(CheckoutResult r, bool printed) {
    return showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Venta registrada'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            StatusPill('Folio ${r.folio}'),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: StatBlock(
                    label: 'Total',
                    value: money(r.totalCents),
                    size: 18,
                  ),
                ),
                Expanded(
                  child: StatBlock(
                    label: 'Cambio',
                    value: money(r.changeCents),
                    size: 26,
                    color: AppColors.success,
                    alignEnd: true,
                  ),
                ),
              ],
            ),
            if (r.redeemedPoints > 0 || r.earnedPoints > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  [
                    if (r.redeemedPoints > 0) 'Canjeó ${r.redeemedPoints} pts',
                    if (r.earnedPoints > 0) 'Ganó ${r.earnedPoints} pts',
                  ].join('  ·  '),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            if (!printed)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  '(No se pudo imprimir, pero la venta quedó guardada)',
                ),
              ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Listo'),
          ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // Layout responsivo
  // -------------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        // El título dice en qué se va a convertir el carrito. Es el único
        // indicador del modo, y tiene que verse en tablet y en teléfono.
        title: AppBarTitle(
          title: _quoteMode ? 'COTIZACIÓN' : 'VENTA',
          subtitle: _customer?.name.toUpperCase() ?? 'MOSTRADOR',
        ),
        actions: [
          IconButton(
            onPressed: _pickCustomer,
            icon: Icon(_customer == null ? Icons.person_add_alt : Icons.person),
            tooltip: _customer == null
                ? 'Asignar cliente'
                : 'Cliente: ${_customer!.name}',
          ),
          IconButton(
            onPressed: _openSearch,
            icon: const Icon(Icons.search),
            tooltip: 'Buscar producto',
          ),
          // Lo que no es vender en sí vive en un solo menú, igual en tablet y
          // en teléfono (modelo A). Devoluciones vuelve a tener entrada aquí.
          PopupMenuButton<String>(
            tooltip: 'Más opciones de venta',
            icon: _lowStock > 0
                ? Badge(
                    label: Text('$_lowStock'),
                    child: const Icon(Icons.more_vert),
                  )
                : const Icon(Icons.more_vert),
            onSelected: (v) {
              switch (v) {
                case 'dev':
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const ReturnsScreen()),
                  );
                case 'gift':
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const GiftCardsScreen()),
                  );
                case 'lay':
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const LayawaysScreen()),
                  );
                case 'quote':
                  _openQuotes();
                case 'low':
                  _openInventory(const LowStockScreen());
                case 'inv':
                  _openInventory(const InventoryHomeScreen());
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'dev',
                child: ListTile(
                  leading: Icon(Icons.assignment_return_outlined),
                  title: Text('Devoluciones'),
                ),
              ),
              const PopupMenuItem(
                value: 'gift',
                child: ListTile(
                  leading: Icon(Icons.card_giftcard),
                  title: Text('Tarjetas de regalo'),
                ),
              ),
              const PopupMenuItem(
                value: 'lay',
                child: ListTile(
                  leading: Icon(Icons.bookmark_border),
                  title: Text('Apartados'),
                ),
              ),
              const PopupMenuItem(
                value: 'quote',
                child: ListTile(
                  leading: Icon(Icons.request_quote_outlined),
                  title: Text('Cotizaciones'),
                ),
              ),
              PopupMenuItem(
                value: 'low',
                child: ListTile(
                  leading: const Icon(Icons.notifications_none),
                  title: Text(
                    _lowStock > 0 ? 'Stock bajo ($_lowStock)' : 'Stock bajo',
                  ),
                ),
              ),
              const PopupMenuItem(
                value: 'inv',
                child: ListTile(
                  leading: Icon(Icons.inventory_2_outlined),
                  title: Text('Inventario'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= _wideBreakpoint;
          return wide ? _wideLayout() : _narrowLayout();
        },
      ),
    );
  }

  /// Tablet: dos paneles (carrito 40% + vitrina 60%).
  Widget _wideLayout() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 2,
          child: Material(
            elevation: 2,
            child: Column(
              children: [
                _cartHeader(),
                Expanded(child: _cartList()),
                _summaryBar(showCheckout: true),
              ],
            ),
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(flex: 3, child: _catalogPanel(autofocusScan: true)),
      ],
    );
  }

  /// Celular / vertical: vitrina full + barra de carrito inferior.
  Widget _narrowLayout() {
    return Column(
      children: [
        Expanded(child: _catalogPanel(autofocusScan: false)),
        _mobileCartBar(),
      ],
    );
  }

  // -------------------------------------------------------------------------
  // Vitrina (catálogo)
  // -------------------------------------------------------------------------
  /// Venta o Cotización, arriba y a la vista (antes solo se elegía en la
  /// hoja "Nueva venta"). Cambiarlo no toca el carrito.
  Widget _modeSwitch() => Padding(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
    child: SizedBox(
      width: double.infinity,
      child: SegmentedButton<bool>(
        segments: const [
          ButtonSegment(
            value: false,
            icon: Icon(Icons.point_of_sale),
            label: Text('Venta'),
          ),
          ButtonSegment(
            value: true,
            icon: Icon(Icons.request_quote_outlined),
            label: Text('Cotización'),
          ),
        ],
        selected: {_quoteMode},
        showSelectedIcon: false,
        onSelectionChanged: (v) => setQuoteMode(v.first),
      ),
    ),
  );

  Widget _catalogPanel({required bool autofocusScan}) {
    return Column(
      children: [
        _modeSwitch(),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                // Sin `border:` propio: el tema ya define el redondeo de 14 y el
                // foco en latón. Sobrescribirlo aquí lo devolvía a las esquinas
                // cuadradas de Material, que era parte de lo que se veía "viejo".
                child: TextField(
                  controller: _scanCtrl,
                  focusNode: _scanFocus,
                  autofocus: autofocusScan,
                  decoration: InputDecoration(
                    hintText: 'Busca o escanea',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Borrar búsqueda',
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _clearQuery();
                              _scanFocus.requestFocus();
                            },
                          ),
                  ),
                  textInputAction: TextInputAction.search,
                  onChanged: _setQuery,
                  onSubmitted: _onScan,
                ),
              ),
              // En PC el escaneo es por lector USB (teclea al campo): la cámara
              // solo aplica en móvil.
              if (_cameraCapable) ...[
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  onPressed: _scanWithCamera,
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: const Text('Cámara'),
                ),
              ],
            ],
          ),
        ),
        if (_customer != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: InputChip(
                avatar: const Icon(Icons.person, size: 18),
                label: Text(_customer!.name),
                onDeleted: () => setState(() => _customer = null),
              ),
            ),
          ),
        _categoryTabs(),
        Expanded(child: _productGrid()),
      ],
    );
  }

  Widget _categoryTabs() {
    // Índice 0 = "Todo"; el resto mapea a `_categories` en el mismo orden.
    final selected = _categoryFilter == null
        ? 0
        : _categories.indexWhere((c) => c.id == _categoryFilter) + 1;
    return FilterChipsRow(
      labels: ['Todo', for (final c in _categories) c.name],
      selectedIndex: selected,
      onSelected: (i) => _selectCategory(i == 0 ? null : _categories[i - 1].id),
    );
  }

  Widget _productGrid() {
    if (_products.isEmpty && _query.trim().isNotEmpty) {
      return EmptyState(
        icon: Icons.search_off,
        title: 'Sin resultados para "${_query.trim()}"',
        hint: _categoryFilter == null
            ? 'Prueba con otra palabra: nombre, marca, color o código.'
            : 'Prueba con otra palabra, o elige "Todo" en las categorías.',
      );
    }
    if (_products.isEmpty) {
      return const EmptyState(
        icon: Icons.checkroom,
        title: 'Sin productos aquí',
        hint: 'Cambia de categoría o da de alta productos en el catálogo.',
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 160,
        mainAxisExtent: 208,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
      ),
      itemCount: _products.length,
      itemBuilder: (_, i) => _ProductTile(
        product: _products[i],
        wholesaleOn: _wholesaleOn,
        onTap: () => _onTapProduct(_products[i]),
      ),
    );
  }

  // -------------------------------------------------------------------------
  // Carrito
  // -------------------------------------------------------------------------
  Widget _cartHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Carrito',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          StatusPill(_itemCount == 1 ? '1 artículo' : '$_itemCount artículos'),
        ],
      ),
    );
  }

  Widget _cartList() {
    if (_lines.isEmpty) {
      return const EmptyState(
        icon: Icons.shopping_cart_outlined,
        title: 'Carrito vacío',
        hint: 'Escanea un código o toca un producto de la vitrina.',
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
      itemCount: _lines.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, i) => _cartTile(_lines[i]),
    );
  }

  /// Línea del carrito: nombre y precio a la izquierda, contador a la derecha.
  /// El importe de la línea es el dato que el cajero verifica contra el cliente,
  /// así que va en cifra fuerte y no perdido en un subtítulo.
  ///
  /// [onChanged] lo usa la hoja del celular para repintarse a sí misma, ya que
  /// vive en su propio `StatefulBuilder`. Así la línea se dibuja en un solo
  /// lugar y no en dos copias que se despeinan por separado.
  Widget _cartTile(_CartLine line, {VoidCallback? onChanged}) {
    final theme = Theme.of(context);
    final discounted = line.lineDiscountCents > 0;
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        line.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (line.wholesaleApplied) ...[
                      const SizedBox(width: 6),
                      StatusPill(
                        'Mayoreo',
                        icon: Icons.bolt,
                        color: AppColors.accent,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    InkWell(
                      onTap: () async {
                        await _editLinePrice(line);
                        onChanged?.call();
                      },
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${money(line.unitPriceCents)} c/u',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: line.priceOverridden
                                    ? AppColors.accent
                                    : theme.colorScheme.onSurfaceVariant,
                                fontWeight: line.priceOverridden
                                    ? FontWeight.w800
                                    : FontWeight.w400,
                              ),
                            ),
                            const SizedBox(width: 3),
                            Icon(Icons.edit, size: 13, color: theme.hintColor),
                          ],
                        ),
                      ),
                    ),
                    if (discounted) ...[
                      const SizedBox(width: 6),
                      Text(
                        '−${money(line.lineDiscountCents)}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ],
                    const Spacer(),
                    Text(
                      money(discounted ? line.net : line.lineTotal),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
                // Precio de mayoreo visible desde el inicio (opaco): solo como
                // anticipo mientras aún no aplica; cuando aplica, el sello de
                // arriba y el precio unitario ya en mayoreo lo dicen.
                if (line.product.wholesalePriceCents != null &&
                    !line.wholesaleApplied) ...[
                  const SizedBox(height: 3),
                  _WholesaleLabel(
                    priceCents: line.product.wholesalePriceCents!,
                    active: false,
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            tooltip: 'Descuento en línea',
            onPressed: () async {
              await _editLineDiscount(line);
              onChanged?.call();
            },
            icon: Icon(
              Icons.local_offer_outlined,
              size: 20,
              color: discounted ? theme.colorScheme.primary : theme.hintColor,
            ),
          ),
          _qtyStepper(line, onChanged),
        ],
      ),
    );
  }

  /// Contador compacto (−  n  +) en una sola cápsula, para que el pulgar no
  /// tenga que apuntar entre iconos sueltos.
  Widget _qtyStepper(_CartLine line, [VoidCallback? onChanged]) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.scaffoldBackgroundColor,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        border: Border.all(color: theme.dividerColor),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            onPressed: () {
              _changeQty(line, -1);
              onChanged?.call();
            },
            icon: const Icon(Icons.remove, size: 18),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
          ),
          Text(
            '${line.qty}',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
          ),
          IconButton(
            onPressed: () {
              _changeQty(line, 1);
              onChanged?.call();
            },
            icon: const Icon(Icons.add, size: 18),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
          ),
        ],
      ),
    );
  }

  /// Barra inferior del celular: contador, total y abrir carrito / cobrar.
  Widget _mobileCartBar() {
    final theme = Theme.of(context);
    return Material(
      color: theme.cardColor,
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: 0.10),
      child: SafeArea(
        top: false,
        child: Container(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: theme.dividerColor)),
          ),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: _lines.isEmpty ? null : _openCartSheet,
                  borderRadius: BorderRadius.circular(AppRadii.control),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          money(_total),
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                                _itemCount == 0
                                    ? 'Ver carrito'
                                    : 'Ver carrito ($_itemCount)',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.inkMuted,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.expand_less,
                              size: 18,
                              color: AppColors.inkMuted,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // En teléfono solo cabe un botón grande: el del modo elegido.
              // El otro sigue disponible dentro de la hoja del carrito.
              _quoteMode
                  ? _cotizarButton(primary: true)
                  : _cobrarButton(primary: true),
            ],
          ),
        ),
      ),
    );
  }

  /// Hoja inferior con el carrito editable (celular).
  void _openCartSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => StatefulBuilder(
        builder: (sheetCtx, setSheet) {
          // Reconstruye la hoja cuando cambian cantidades desde ella.
          void refresh() {
            setSheet(() {});
            setState(() {});
          }

          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.6,
            maxChildSize: 0.9,
            builder: (_, controller) => Column(
              children: [
                _cartHeader(),
                Expanded(
                  child: _lines.isEmpty
                      ? const EmptyState(
                          icon: Icons.shopping_cart_outlined,
                          title: 'Carrito vacío',
                          hint: 'Escanea un código o toca un producto.',
                        )
                      : ListView.separated(
                          controller: controller,
                          padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
                          itemCount: _lines.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, i) =>
                              _cartTile(_lines[i], onChanged: refresh),
                        ),
                ),
                Container(
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(color: Theme.of(context).dividerColor),
                    ),
                  ),
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      StatBlock(label: 'Total', value: money(_total), size: 22),
                      const SizedBox(height: 10),
                      _checkoutButtons(
                        antes: () => Navigator.of(sheetCtx).pop(),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// Verifica autorización de gerente (o que el actor ya lo sea) por PIN.
  Future<bool> _authorizeManager() async {
    if (Permissions.canAuthorizeDiscount(_cashier.role)) return true;
    final auth = context.read<AuthController>();
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Autorización de gerente'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          obscureText: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'PIN de gerente'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Autorizar'),
          ),
        ],
      ),
    );
    if (ok != true) return false;
    return (await auth.verifyPrivilegedPin(ctrl.text)) != null;
  }

  Future<void> _editLineDiscount(_CartLine line) async {
    final ctrl = TextEditingController(
      text: line.lineDiscountCents == 0
          ? ''
          : (line.lineDiscountCents / 100).toStringAsFixed(2),
    );
    final pesos = await showDialog<double>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Descuento — ${line.title}'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            prefixText: '\$',
            labelText: 'Descuento (0 para quitar)',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(
              context,
            ).pop(double.tryParse(ctrl.text.trim()) ?? 0),
            child: const Text('Aplicar'),
          ),
        ],
      ),
    );
    if (pesos == null) return;
    final cents = ((pesos * 100).round()).clamp(0, line.lineTotal);
    if (cents > (line.lineTotal * _lineAuthThreshold).round()) {
      if (!await _authorizeManager()) {
        _toast('Descuento no autorizado');
        return;
      }
    }
    setState(() => line.lineDiscountCents = cents);
  }

  /// Fija el precio por pieza a mano (descuento del día que no es mayoreo). Si
  /// baja del precio normal más que el umbral, pide PIN de gerente. "Restaurar"
  /// devuelve el precio de lista/mayoreo.
  Future<void> _editLinePrice(_CartLine line) async {
    final ctrl = TextEditingController(
      text: (line.unitPriceCents / 100).toStringAsFixed(2),
    );
    final result = await showDialog<double>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Precio — ${line.title}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Precio normal: ${money(line.retailUnitPriceCents)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: ctrl,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                prefixText: '\$',
                labelText: 'Precio por pieza',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          if (line.priceOverridden)
            TextButton(
              onPressed: () => Navigator.of(context).pop(-1.0),
              child: const Text('Restaurar'),
            ),
          FilledButton(
            onPressed: () => Navigator.of(
              context,
            ).pop(double.tryParse(ctrl.text.trim()) ?? 0),
            child: const Text('Aplicar'),
          ),
        ],
      ),
    );
    if (result == null) return;
    if (result < 0) {
      setState(() {
        line.priceOverridden = false;
        _reprice();
      });
      return;
    }
    final cents = (result * 100).round();
    if (cents <= 0) {
      _toast('El precio debe ser mayor a 0');
      return;
    }
    final retail = line.retailUnitPriceCents;
    if (cents < retail &&
        (retail - cents) > (retail * _lineAuthThreshold).round()) {
      if (!await _authorizeManager()) {
        _toast('Precio no autorizado');
        return;
      }
    }
    setState(() {
      line.unitPriceCents = cents;
      line.priceOverridden = true;
    });
  }

  /// Guardar el carrito como cotización. [primary] lo pinta como el botón
  /// grande; de secundario se llama "Cotización" porque ahí nombra el
  /// documento, no la acción.
  /// Manda el carrito a un apartado nuevo: se captura el cliente y el
  /// anticipo allá, con la misma regla de 30 % de siempre. El carrito se
  /// vacía solo si el apartado se guardó.
  Future<void> _apartar() async {
    if (_lines.isEmpty) return;
    // Un servicio no tiene existencia que reservar, y el apartado no maneja
    // descuentos: mandarlos haría mover inventario o cobrar de más.
    String? motivo;
    if (_lines.any((l) => l.product.esServicio)) {
      motivo =
          'Un servicio no se aparta: cóbralo aparte o quítalo del carrito.';
    } else if (_lines.any((l) => l.lineDiscountCents > 0)) {
      motivo =
          'El apartado no lleva descuentos por pieza: quítalos para apartar.';
    }
    if (motivo != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(motivo)));
      return;
    }
    if (_locationId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Falta la sucursal: no se puede apartar todavía.'),
        ),
      );
      return;
    }
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => NewLayawayScreen(
          locationId: _locationId!,
          initialItems: [
            for (final l in _lines)
              LayawayDraftItem(l.product, l.variant, l.unitPriceCents, l.qty),
          ],
        ),
      ),
    );
    if (saved != true || !mounted) return;
    setState(() {
      _lines.clear();
      _customer = null;
      _quoteMode = false;
      _originQuoteId = null;
    });
    _refreshLowStock();
    _loadCatalog();
  }

  /// Los tres botones del carrito: los secundarios en un renglón y el del
  /// modo, grande, debajo. En un solo renglón no caben en el panel de tablet
  /// (40 %) ni en un teléfono de 360 px. [antes] corre primero (cerrar la hoja).
  Widget _checkoutButtons({VoidCallback? antes}) {
    VoidCallback? envolver(VoidCallback f) => _lines.isEmpty
        ? null
        : () {
            antes?.call();
            f();
          };
    Widget sec(String t, IconData i, VoidCallback f) => Expanded(
      child: OutlinedButton.icon(
        onPressed: envolver(f),
        icon: Icon(i, size: 18),
        label: FittedBox(fit: BoxFit.scaleDown, child: Text(t)),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            _quoteMode
                ? sec('Cobrar', Icons.point_of_sale, _checkout)
                : sec('Cotizar', Icons.request_quote_outlined, _saveQuote),
            const SizedBox(width: 8),
            sec('Apartar', Icons.bookmark_add_outlined, _apartar),
          ],
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: envolver(_quoteMode ? _saveQuote : _checkout),
          icon: Icon(
            _quoteMode ? Icons.request_quote_outlined : Icons.point_of_sale,
          ),
          label: Text(_quoteMode ? 'Cotizar' : 'Cobrar'),
        ),
      ],
    );
  }

  Widget _cotizarButton({required bool primary}) {
    final onPressed = _lines.isEmpty ? null : _saveQuote;
    const icon = Icon(Icons.request_quote_outlined);
    const label = Text('Cotizar');
    return primary
        ? FilledButton.icon(onPressed: onPressed, icon: icon, label: label)
        : OutlinedButton.icon(onPressed: onPressed, icon: icon, label: label);
  }

  /// Cobrar el carrito. Existe también en modo cotización: el dueño puede
  /// cambiar de opinión sin volver a armar nada.
  Widget _cobrarButton({required bool primary}) {
    final onPressed = _lines.isEmpty ? null : _checkout;
    const icon = Icon(Icons.point_of_sale);
    const label = Text('Cobrar');
    return primary
        ? FilledButton.icon(onPressed: onPressed, icon: icon, label: label)
        : OutlinedButton.icon(onPressed: onPressed, icon: icon, label: label);
  }

  Widget _summaryBar({required bool showCheckout}) {
    final theme = Theme.of(context);
    return Material(
      color: theme.cardColor,
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: 0.10),
      child: Container(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: theme.dividerColor)),
        ),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // Sin IVA (el caso normal aquí) el renglón desaparece: no tiene
                // sentido mostrar un impuesto que el negocio no cobra.
                if (context.watch<TaxSettings>().enabled)
                  Expanded(
                    child: StatBlock(
                      label: 'IVA incluido',
                      value: money(_tax),
                      size: 14,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  )
                else
                  const Spacer(),
                StatBlock(
                  label: 'Total',
                  value: money(_total),
                  size: 26,
                  alignEnd: true,
                ),
              ],
            ),
            if (showCheckout) ...[
              const SizedBox(height: 12),
              // Lo elegido en "Nueva venta" decide cuál es el botón grande; el
              // otro se queda al lado y nunca desaparece, para poder cambiar
              // de opinión con el carrito ya armado.
              _checkoutButtons(),
            ],
          ],
        ),
      ),
    );
  }
}

/// Etiqueta de "Precio mayoreo" visible **desde el inicio**: apagada (gris y
/// semitransparente) mientras el carrito no llega al umbral, y encendida (verde,
/// con rayo) cuando el mayoreo ya aplica. Así el cliente ve el precio de mayoreo
/// antes de juntar las piezas y entiende que aún no está activo.
class _WholesaleLabel extends StatelessWidget {
  const _WholesaleLabel({
    required this.priceCents,
    required this.active,
    this.compact = false,
  });
  final int priceCents;
  final bool active;
  // En la vitrina (mosaico angosto) va "Mayoreo $X"; en el carrito, el texto
  // completo "Precio mayoreo $X".
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = active
        ? AppColors.success
        : theme.colorScheme.onSurfaceVariant;
    final label = compact ? 'Mayoreo' : 'Precio mayoreo';
    return Opacity(
      opacity: active ? 1 : 0.45,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.bolt, size: 13, color: color),
          const SizedBox(width: 2),
          Flexible(
            child: Text(
              '$label ${money(priceCents)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: color,
                decoration: active ? null : TextDecoration.none,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Mosaico de producto de la vitrina: foto (o marcador), nombre y precio.
class _ProductTile extends StatelessWidget {
  const _ProductTile({
    required this.product,
    required this.wholesaleOn,
    required this.onTap,
  });
  final Product product;
  // ¿El mayoreo del carrito está activo? Prende el "Precio mayoreo" del mosaico.
  final bool wholesaleOn;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final provider = productImageProvider(product.imagePath);
    return SurfaceCard(
      onTap: onTap,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: provider != null
                ? Image(
                    // Miniatura en memoria (ResizeImage): no descomprime la
                    // foto completa para pintar un mosaico chico.
                    image: ResizeImage(
                      provider,
                      width: 320,
                      allowUpscaling: false,
                    ),
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => _placeholder(theme),
                  )
                : _placeholder(theme),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(9, 7, 9, 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  product.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  money(product.basePriceCents),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                    color: AppColors.accent,
                  ),
                ),
                if (product.wholesalePriceCents != null) ...[
                  const SizedBox(height: 2),
                  _WholesaleLabel(
                    priceCents: product.wholesalePriceCents!,
                    active: wholesaleOn,
                    compact: true,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _placeholder(ThemeData theme) => Container(
    color: theme.colorScheme.surfaceContainerHighest,
    child: Icon(
      Icons.checkroom,
      size: 40,
      color: theme.colorScheme.onSurfaceVariant,
    ),
  );
}

// ===========================================================================
// Cobro: pago dividido, descuento y ticket de regalo
// ===========================================================================

String _methodLabel(PaymentMethod m) => switch (m) {
  PaymentMethod.cash => 'Efectivo',
  PaymentMethod.card => 'Tarjeta',
  PaymentMethod.transfer => 'Transferencia',
  PaymentMethod.creditNote => 'Nota de crédito',
  PaymentMethod.giftCard => 'Tarjeta de regalo',
};

class _PaymentResult {
  const _PaymentResult({
    required this.payments,
    required this.discountCents,
    required this.discountReason,
    required this.gift,
    required this.redeemPoints,
    required this.customer,
  });
  final List<PaymentInput> payments;
  final int discountCents;
  final String? discountReason;
  final bool gift;
  final int redeemPoints; // puntos de lealtad a canjear
  final Customer? customer; // cliente elegido en el cobro
}

class _PaymentSheet extends StatefulWidget {
  const _PaymentSheet({
    required this.grossCents,
    required this.customers,
    required this.loyalty,
    required this.giftCards,
    this.initialCustomer,
  });
  final int grossCents;
  final CustomerRepository customers;
  final LoyaltyRepository loyalty;
  final GiftCardRepository giftCards;
  final Customer? initialCustomer;

  @override
  State<_PaymentSheet> createState() => _PaymentSheetState();
}

class _PaymentSheetState extends State<_PaymentSheet> {
  // Umbral que exige PIN de gerente.
  static const _authThreshold = 0.15;

  late final _cash = TextEditingController(
    text: (widget.grossCents / 100).toStringAsFixed(2),
  );
  final _card = TextEditingController(text: '0');
  final _transfer = TextEditingController(text: '0');
  final _discount = TextEditingController(text: '0');
  final _reason = TextEditingController();
  bool _gift = false;
  bool _authorized = false;

  // Lealtad / cliente (se puede elegir aquí mismo).
  Customer? _customer;
  int _availablePoints = 0;
  int _redeemCentsPerPoint = LoyaltyRepository.defaultRedeemCentsPerPoint;
  int _redeemPoints = 0;

  // Pago con tarjeta de regalo.
  int? _giftCardId;
  String? _giftCardCode;
  int _giftCardCents = 0;

  @override
  void initState() {
    super.initState();
    _customer = widget.initialCustomer;
    if (_customer != null) _loadPoints();
  }

  Future<void> _loadPoints() async {
    final pts = await widget.loyalty.balance(_customer!.id);
    final cfg = await widget.loyalty.config();
    if (!mounted) return;
    setState(() {
      _availablePoints = pts;
      _redeemCentsPerPoint = cfg.redeemCentsPerPoint;
    });
  }

  Future<void> _changeCustomer() async {
    final c = await pickCustomer(context, widget.customers);
    if (c == null || !mounted) return;
    setState(() {
      _customer = c;
      _redeemPoints = 0;
      _availablePoints = 0;
    });
    await _loadPoints();
    _syncCash();
  }

  /// Puntos máximos canjeables: no más de los que tiene ni de lo que cubre el bruto.
  int get _maxRedeemPoints {
    final coverable =
        ((widget.grossCents - _rawDiscountCents) / _redeemCentsPerPoint)
            .floor();
    final cap = coverable < 0 ? 0 : coverable;
    return _availablePoints < cap ? _availablePoints : cap;
  }

  int get _redeemValue => _redeemPoints * _redeemCentsPerPoint;

  void _setRedeem(int points) {
    setState(() => _redeemPoints = points.clamp(0, _maxRedeemPoints));
    _syncCash();
  }

  /// Ajusta el efectivo sugerido al neto tras descuento y canje.
  void _syncCash() {
    _cash.text = (_net / 100).toStringAsFixed(2);
    setState(() {});
  }

  int _cents(TextEditingController c) =>
      ((double.tryParse(c.text.trim()) ?? 0) * 100).round();

  /// El descuento se escribe en pesos o en % del total; se guarda en pesos.
  bool _discountPercent = false;

  int get _rawDiscountCents => discountCentsFromInput(
    _discount.text,
    percent: _discountPercent,
    grossCents: widget.grossCents,
  );
  int get _discountCents => _rawDiscountCents;
  int get _net => (widget.grossCents - _discountCents - _redeemValue).clamp(
    0,
    widget.grossCents,
  );
  int get _nonCash => _cents(_card) + _cents(_transfer) + _giftCardCents;

  /// Pide un código de tarjeta de regalo y aplica su saldo a lo que falta pagar.
  Future<void> _addGiftCard() async {
    final ctrl = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Tarjeta de regalo'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Código de la tarjeta'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(ctrl.text.trim()),
            child: const Text('Aplicar'),
          ),
        ],
      ),
    );
    if (code == null || code.isEmpty) return;
    final found = await widget.giftCards.findByCode(code);
    if (!mounted) return;
    if (found == null || found.balanceCents <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tarjeta no encontrada o sin saldo')),
      );
      return;
    }
    // Aplica lo que falta cubrir sin efectivo, hasta el saldo de la tarjeta.
    final stillDue = _net - _cents(_card) - _cents(_transfer);
    final apply = found.balanceCents < stillDue ? found.balanceCents : stillDue;
    setState(() {
      _giftCardId = found.card.id;
      _giftCardCode = found.card.code;
      _giftCardCents = apply < 0 ? 0 : apply;
    });
    _syncCash();
  }

  void _removeGiftCard() {
    setState(() {
      _giftCardId = null;
      _giftCardCode = null;
      _giftCardCents = 0;
    });
    _syncCash();
  }

  int get _entered => _cents(_cash) + _nonCash;
  int get _change => _entered - _net;
  bool get _needsAuth =>
      _discountCents > (widget.grossCents * _authThreshold).round();
  bool get _canConfirm => _nonCash <= _net && _entered >= _net;

  @override
  void dispose() {
    _cash.dispose();
    _card.dispose();
    _transfer.dispose();
    _discount.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<bool> _authorize() async {
    final auth = context.read<AuthController>();
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Autorización de gerente'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          obscureText: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'PIN de gerente'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Autorizar'),
          ),
        ],
      ),
    );
    if (ok != true) return false;
    return (await auth.verifyPrivilegedPin(ctrl.text)) != null;
  }

  Future<void> _confirm() async {
    if (!_canConfirm) return;
    if (_discountCents > 0 && _needsAuth && !_authorized) {
      final role = context.read<AuthController>().currentUser!.role;
      if (Permissions.canAuthorizeDiscount(role)) {
        _authorized = true; // admin/gerente ya está autorizado
      } else {
        final ok = await _authorize();
        if (!ok) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('PIN de gerente inválido o cancelado'),
              ),
            );
          }
          return;
        }
        _authorized = true;
      }
    }
    final payments = <PaymentInput>[
      if (_cents(_cash) > 0) PaymentInput(PaymentMethod.cash, _cents(_cash)),
      if (_cents(_card) > 0) PaymentInput(PaymentMethod.card, _cents(_card)),
      if (_cents(_transfer) > 0)
        PaymentInput(PaymentMethod.transfer, _cents(_transfer)),
      if (_giftCardCents > 0 && _giftCardId != null)
        PaymentInput(
          PaymentMethod.giftCard,
          _giftCardCents,
          giftCardId: _giftCardId,
        ),
    ];
    if (!mounted) return;
    Navigator.of(context).pop(
      _PaymentResult(
        payments: payments,
        discountCents: _discountCents,
        discountReason: _reason.text.trim().isEmpty
            ? null
            : _reason.text.trim(),
        gift: _gift,
        redeemPoints: _redeemPoints,
        customer: _customer,
      ),
    );
  }

  Widget _amountField(String label, TextEditingController c) => TextField(
    controller: c,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: InputDecoration(labelText: label, prefixText: '\$'),
    onChanged: (_) => setState(() {}),
  );

  /// Descuento con selector $ / %. Debajo dice a cuánto equivale lo escrito.
  Widget _discountField(ThemeData theme) {
    final error = discountInputError(
      _discount.text,
      percent: _discountPercent,
      grossCents: widget.grossCents,
    );
    final d = _rawDiscountCents;
    String? hint;
    if (error == null && d > 0) {
      hint = _discountPercent
          ? '= −${money(d)}'
          : '${(d * 100 / widget.grossCents).toStringAsFixed(1)}% del total';
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: SegmentedButton<bool>(
            key: const Key('discount-mode'),
            showSelectedIcon: false,
            style: const ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            segments: const [
              ButtonSegment(value: false, label: Text('\$')),
              ButtonSegment(value: true, label: Text('%')),
            ],
            selected: {_discountPercent},
            onSelectionChanged: (s) {
              _discountPercent = s.first;
              _discount.text = '';
              _authorized = false;
              _syncCash();
            },
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: TextField(
            key: const Key('discount-field'),
            controller: _discount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Descuento',
              prefixText: _discountPercent ? null : '\$',
              suffixText: _discountPercent ? '%' : null,
              errorText: error,
              helperText: hint,
            ),
            onChanged: (_) {
              _authorized = false;
              _syncCash();
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        left: 16,
        right: 16,
        top: 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Cliente (opcional): se puede elegir o cambiar aquí en el cobro.
            InkWell(
              onTap: _changeCustomer,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Icon(
                      _customer == null ? Icons.person_add_alt : Icons.person,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _customer?.name ?? 'Agregar cliente (opcional)',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    Text(
                      _customer == null ? 'Elegir' : 'Cambiar',
                      style: TextStyle(color: theme.colorScheme.primary),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 8),
            const SizedBox(height: 8),
            StatBlock(label: 'A cobrar', value: money(_net), size: 30),
            if (_discountCents > 0 || _redeemValue > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Bruto ${money(widget.grossCents)}'
                  '${_discountCents > 0 ? '  ·  descuento ${money(_discountCents)}' : ''}'
                  '${_redeemValue > 0 ? '  ·  puntos −${money(_redeemValue)}' : ''}'
                  '${_needsAuth ? '  (requiere gerente)' : ''}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(flex: 3, child: _discountField(theme)),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _reason,
                    decoration: const InputDecoration(
                      labelText: 'Motivo (opcional)',
                    ),
                  ),
                ),
              ],
            ),
            if (_availablePoints > 0) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _redeemPoints > 0
                          ? 'Canjeando $_redeemPoints pts de $_availablePoints'
                          : 'Puntos disponibles: $_availablePoints',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  if (_redeemPoints > 0)
                    TextButton(
                      onPressed: () => _setRedeem(0),
                      child: const Text('Quitar'),
                    ),
                  FilledButton.tonal(
                    onPressed: _maxRedeemPoints == 0
                        ? null
                        : () => _setRedeem(_maxRedeemPoints),
                    child: const Text('Canjear máx'),
                  ),
                ],
              ),
            ],
            const Divider(height: 24),
            _amountField('Efectivo', _cash),
            const SizedBox(height: 8),
            _amountField('Tarjeta', _card),
            const SizedBox(height: 8),
            _amountField('Transferencia', _transfer),
            const SizedBox(height: 8),
            _giftCardCents > 0
                ? Row(
                    children: [
                      const Icon(Icons.card_giftcard, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Tarjeta ${_giftCardCode ?? ''}: −${money(_giftCardCents)}',
                        ),
                      ),
                      TextButton(
                        onPressed: _removeGiftCard,
                        child: const Text('Quitar'),
                      ),
                    ],
                  )
                : OutlinedButton.icon(
                    onPressed: _addGiftCard,
                    icon: const Icon(Icons.card_giftcard, size: 18),
                    label: const Text('Pagar con tarjeta de regalo'),
                  ),
            const SizedBox(height: 12),
            // El cambio (o lo que falta) es el número que el cajero canta en
            // voz alta: va en su propia superficie, teñida según el caso.
            SurfaceCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    _change >= 0
                        ? Icons.check_circle_outline
                        : Icons.error_outline,
                    color: _change < 0
                        ? theme.colorScheme.error
                        : AppColors.success,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: StatBlock(
                      label: _change >= 0 ? 'Cambio' : 'Falta',
                      value: money(_change >= 0 ? _change : -_change),
                      size: 22,
                      color: _change < 0
                          ? theme.colorScheme.error
                          : AppColors.success,
                    ),
                  ),
                ],
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Ticket de regalo (sin precios)'),
              value: _gift,
              onChanged: (v) => setState(() => _gift = v),
            ),
            FilledButton.icon(
              onPressed: _canConfirm ? _confirm : null,
              icon: const Icon(Icons.check),
              label: const Text('Cobrar e imprimir'),
            ),
          ],
        ),
      ),
    );
  }
}

// ===========================================================================
// Guardar cotización: vigencia y nota
// ===========================================================================

class _QuoteOptions {
  const _QuoteOptions(this.validDays, this.notes);
  final int? validDays; // null = sin vencimiento
  final String? notes;
}

class _QuoteOptionsSheet extends StatefulWidget {
  const _QuoteOptionsSheet({this.customer});
  final Customer? customer;

  @override
  State<_QuoteOptionsSheet> createState() => _QuoteOptionsSheetState();
}

class _QuoteOptionsSheetState extends State<_QuoteOptionsSheet> {
  // null = sin vencimiento; de lo contrario, días de vigencia.
  int? _validDays = 15;
  final _notes = TextEditingController();

  static const _options = <(int?, String)>[
    (7, '7 días'),
    (15, '15 días'),
    (30, '30 días'),
    (null, 'Sin vencimiento'),
  ];

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        left: 16,
        right: 16,
        top: 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Guardar cotización', style: theme.textTheme.titleLarge),
          if (widget.customer != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Cliente: ${widget.customer!.name}',
                style: theme.textTheme.bodySmall,
              ),
            ),
          const SizedBox(height: 12),
          Text('Vigencia', style: theme.textTheme.labelLarge),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              for (final (days, label) in _options)
                ChoiceChip(
                  label: Text(label),
                  selected: _validDays == days,
                  onSelected: (_) => setState(() => _validDays = days),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _notes,
            decoration: const InputDecoration(labelText: 'Nota (opcional)'),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => Navigator.of(context).pop(
              _QuoteOptions(
                _validDays,
                _notes.text.trim().isEmpty ? null : _notes.text.trim(),
              ),
            ),
            icon: const Icon(Icons.save_outlined),
            label: const Text('Guardar cotización'),
          ),
        ],
      ),
    );
  }
}
