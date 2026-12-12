import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_dropdown.dart';
import '../../core/permissions.dart';
import '../../core/search_text.dart';
import '../../core/ui_kit.dart';
import '../../data/local/database.dart';
import '../../data/repositories/catalog_repository.dart';
import '../../services/auth_controller.dart';
import '../../services/catalog_sync_service.dart';
import '../../services/image_service.dart';
import '../../data/repositories/inventory_repository.dart';
import '../inventory/adjust_stock_screen.dart';
import '../inventory/receive_stock_screen.dart';
import '../inventory/stock_count_screen.dart';
import 'categories_screen.dart';
import 'import_screen.dart';
import 'product_editor_screen.dart';

class CatalogHomeScreen extends StatefulWidget {
  const CatalogHomeScreen({super.key});


  @override
  State<CatalogHomeScreen> createState() => _CatalogHomeScreenState();
}

class _CatalogData {
  _CatalogData(this.products, this.categoryNames, this.variantCounts, this.stock,
      this.chipCategories, this.searchIndex, this.lowStock);

  /// Productos con al menos una variante en o bajo su punto de reorden (la
  /// misma regla que la pantalla de Stock bajo).
  final Set<int> lowStock;
  final List<Product> products;

  /// Texto normalizado por producto para el buscador (nombre, marca, SKU...).
  final Map<int, String> searchIndex;

  /// TODAS las categorías, para poder etiquetar cualquier producto (incluso uno
  /// que quedó en una categoría archivada).
  final Map<int, String> categoryNames;

  /// Las que se ofrecen como filtro: sin archivadas y en el orden del dueño.
  final List<Category> chipCategories;
  final Map<int, int> variantCounts;
  final Map<int, int> stock; // disponibles por producto
}

class _CatalogHomeScreenState extends State<CatalogHomeScreen> {
  late final CatalogRepository _repo =
      CatalogRepository(context.read<AppDatabase>());
  late Future<_CatalogData> _future = _load();

  String _query = '';
  int? _categoryFilter; // null = todas
  bool _soloPocoStock = false;
  int? _locationId; // sucursal donde entra la existencia inicial

  Profile get _actor => context.read<AuthController>().currentUser!;

  bool get _canManage => Permissions.canManageInventory(_actor.role);

  Future<void> _openAndReload(Widget screen) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
    _reload();
  }

  /// Recibir · Ajustar · Contar, a la vista. Un cajero las ve pero no las usa
  /// (igual que en el panel de Inventario de antes).
  Widget _operaciones() {
    Widget boton(String t, IconData i, Widget pantalla) => Expanded(
          child: OutlinedButton.icon(
            onPressed: _canManage ? () => _openAndReload(pantalla) : null,
            icon: Icon(i, size: 18),
            label: Text(t),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Row(
        children: [
          boton('Recibir', Icons.move_to_inbox_outlined,
              const ReceiveStockScreen()),
          const SizedBox(width: 8),
          boton('Ajustar', Icons.tune, const AdjustStockScreen()),
          const SizedBox(width: 8),
          boton('Contar', Icons.fact_check_outlined, const StockCountScreen()),
        ],
      ),
    );
  }

  Future<_CatalogData> _load() async {
    final db = context.read<AppDatabase>();
    _locationId ??= (await db.select(db.locations).getSingleOrNull())?.id;
    final products = await _repo.products();
    final categories = {
      for (final c in await _repo.categories()) c.id: c.name,
    };
    // Los filtros solo ofrecen las vivas: una categoría archivada no tiene por
    // qué seguir apareciendo como botón.
    final chips = await _repo.categories(activeOnly: true);
    final counts = <int, int>{};
    for (final p in products) {
      counts[p.id] = (await _repo.variantsOf(p.id)).length;
    }
    final stock = await _repo.stockByProduct();
    final index = await _repo.productSearchIndex();
    final low = {
      for (final i in await InventoryRepository(db).lowStockVariants())
        i.product.id,
    };
    return _CatalogData(products, categories, counts, stock, chips, index, low);
  }

  void _reload() {
    context.read<CatalogSyncService>().publishSoon();
    setState(() {
      _future = _load();
    });
  }

  /// Muestra la liga de la tienda para mandársela a un cliente. El catálogo se
  /// publica solo, así que aquí no hay nada que "subir": solo copiar y pegar.
  Future<void> _share() async {
    final sync = context.read<CatalogSyncService>();
    final url = await sync.storeUrl();
    // Se fuerza una publicación inmediata para que quien reciba la liga vea lo
    // que hay ahora mismo, sin esperar el retraso normal.
    final publica = await sync.publishEnabled();
    if (publica) unawaited(sync.publishNow());
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Compartir la tienda'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(publica
                ? 'Manda esta liga a tus clientes. Se actualiza sola '
                    'cuando cambias precios, fotos o existencias.'
                : 'Ojo: este equipo NO publica la tienda, así que la liga '
                    'muestra lo que subió otro equipo. Se prende en '
                    'Ajustes → Publicación de la tienda.'),
            const SizedBox(height: 12),
            SelectableText(url,
                style: TextStyle(
                    fontWeight: FontWeight.w800, color: AppColors.accent)),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cerrar')),
          FilledButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: url));
              Navigator.of(context).pop();
              ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Liga copiada')));
            },
            icon: const Icon(Icons.copy),
            label: const Text('Copiar liga'),
          ),
        ],
      ),
    );
  }

  /// Edita el **umbral global de mayoreo**: cuántas piezas debe tener el carrito
  /// (todos los modelos suman) para que el precio de mayoreo se active. Es una
  /// sola cifra para toda la tienda.
  Future<void> _editWholesaleThreshold() async {
    final current = await _repo.wholesaleThreshold();
    if (!mounted) return;
    final ctrl = TextEditingController(text: current.toString());
    final saved = await showDialog<int>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Umbral de mayoreo'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
                'Piezas en el carrito (sumando todos los modelos) para que el '
                'precio de mayoreo se active.'),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                  labelText: 'Piezas', suffixText: 'pzas', isDense: true),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancelar')),
          FilledButton(
            onPressed: () {
              final n = int.tryParse(ctrl.text.trim()) ?? 0;
              if (n < 1) return;
              Navigator.of(context).pop(n);
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (saved == null || !mounted) return;
    try {
      await _repo.setWholesaleThreshold(_actor, saved);
      if (mounted) {
        context.read<CatalogSyncService>().publishSoon();
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Mayoreo se activa desde $saved piezas')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _newProduct() async {
    final productId = await showDialog<int>(
      context: context,
      builder: (_) => _NewProductDialog(
          repo: _repo, actor: _actor, locationId: _locationId),
    );
    if (productId == null || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ProductEditorScreen(productId: productId),
    ));
    _reload();
  }

  Future<void> _openProduct(int id) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ProductEditorScreen(productId: id),
    ));
    _reload();
  }

  Widget _categoryChips(List<Category> categories, int pocoStock) {
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: const Text('Todo'),
              selected: _categoryFilter == null && !_soloPocoStock,
              onSelected: (_) => setState(() {
                _categoryFilter = null;
                _soloPocoStock = false;
              }),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text('Poco stock ($pocoStock)'),
              selected: _soloPocoStock,
              onSelected: (on) => setState(() => _soloPocoStock = on),
            ),
          ),
          for (final c in categories)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(c.name),
                selected: _categoryFilter == c.id,
                onSelected: (_) => setState(() => _categoryFilter =
                    _categoryFilter == c.id ? null : c.id),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Productos'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Más opciones',
            icon: const Icon(Icons.more_vert),
            onSelected: (v) {
              switch (v) {
                case 'compartir':
                  _share();
                case 'mayoreo':
                  _editWholesaleThreshold();
                case 'importar':
                  _openAndReload(const ImportScreen());
                case 'categorias':
                  _openAndReload(const CategoriesScreen());
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                  value: 'categorias', child: Text('Categorías')),
              const PopupMenuItem(
                  value: 'importar', child: Text('Importar desde CSV/Excel')),
              if (Permissions.canEditPrices(_actor.role))
                const PopupMenuItem(
                    value: 'mayoreo', child: Text('Umbral de mayoreo')),
              const PopupMenuItem(
                  value: 'compartir',
                  child: Text('Compartir la tienda en línea')),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newProduct,
        icon: const Icon(Icons.add),
        label: const Text('Nuevo producto'),
      ),
      body: FutureBuilder<_CatalogData>(
        future: _future,
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final data = snap.data!;
          if (data.products.isEmpty) {
            return const EmptyState(
              icon: Icons.checkroom,
              title: 'Sin productos todavía',
              hint: 'Toca "Nuevo producto" o importa tu inventario desde el '
                  'menú ⋮.',
            );
          }
          final products = data.products.where((p) {
            if (_categoryFilter != null && p.categoryId != _categoryFilter) {
              return false;
            }
            if (_soloPocoStock && !data.lowStock.contains(p.id)) return false;
            return matchesSearch(_query,
                data.searchIndex[p.id] ?? normalizeSearch(p.name));
          }).toList();
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                child: TextField(
                  onChanged: (v) => setState(() => _query = v),
                  decoration: const InputDecoration(
                    hintText: 'Buscar: nombre, marca, SKU o código',
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
              ),
              _operaciones(),
              _categoryChips(data.chipCategories, data.lowStock.length),
              const SizedBox(height: 4),
              Expanded(
                child: products.isEmpty
                    ? const EmptyState(
                        icon: Icons.checkroom,
                        title: 'Sin resultados',
                        hint: 'Prueba con otro texto o cambia el filtro de '
                            'categoría.',
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 88),
                        itemCount: products.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, i) {
                          final p = products[i];
                          return _CatalogRow(
                            product: p,
                            category: data.categoryNames[p.categoryId] ?? '—',
                            variantCount: data.variantCounts[p.id] ?? 0,
                            stock: data.stock[p.id] ?? 0,
                            low: data.lowStock.contains(p.id),
                            onTap: () => _openProduct(p.id),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Fila de producto estilo Treinta: thumbnail, nombre, píldora de stock
/// (verde/roja), precio y chevron. Muestra existencia disponible de un vistazo.
class _CatalogRow extends StatelessWidget {
  const _CatalogRow({
    required this.product,
    required this.category,
    required this.variantCount,
    required this.stock,
    required this.low,
    required this.onTap,
  });
  final bool low;
  final Product product;
  final String category;
  final int variantCount;
  final int stock;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final provider = productImageProvider(product.imagePath);
    final stockColor = low ? AppColors.danger : AppColors.success;

    return SurfaceCard(
      onTap: onTap,
      padding: const EdgeInsets.all(9),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.small),
            child: SizedBox(
              width: 62,
              height: 62,
              child: provider != null
                  ? Image(
                      image: ResizeImage(provider,
                          width: 180, allowUpscaling: false),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => _placeholder(theme),
                    )
                  : _placeholder(theme),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(product.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                StatusPill('$stock disponibles', color: stockColor),
                const SizedBox(height: 4),
                Text(money(product.basePriceCents),
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w900)),
              ],
            ),
          ),
          Icon(Icons.chevron_right, color: theme.hintColor),
        ],
      ),
    );
  }

  Widget _placeholder(ThemeData theme) => Container(
        color: theme.colorScheme.surfaceContainerHighest,
        child: Icon(Icons.checkroom,
            size: 30, color: theme.colorScheme.onSurfaceVariant),
      );
}

/// Alta de producto: nombre, categoría (existente o nueva), marca y precio base.
class _NewProductDialog extends StatefulWidget {
  const _NewProductDialog(
      {required this.repo, required this.actor, this.locationId});
  final CatalogRepository repo;
  final Profile actor;

  /// Sucursal donde entra la existencia inicial. Sin ella no se registra stock.
  final int? locationId;

  @override
  State<_NewProductDialog> createState() => _NewProductDialogState();
}

class _NewProductDialogState extends State<_NewProductDialog> {
  final _name = TextEditingController();
  final _brand = TextEditingController();
  final _price = TextEditingController();
  final _cost = TextEditingController();
  final _stock = TextEditingController();
  final _newCategory = TextEditingController();
  List<Category> _categories = [];
  int? _categoryId;
  bool _creatingCategory = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.repo.categories(activeOnly: true).then((c) {
      if (!mounted) return;
      setState(() {
        _categories = c;
        _categoryId = c.isNotEmpty ? c.first.id : null;
        _creatingCategory = c.isEmpty;
      });
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _brand.dispose();
    _price.dispose();
    _cost.dispose();
    _stock.dispose();
    _newCategory.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final typed = _price.text.trim();
    final priceCents = ((double.tryParse(typed) ?? -1) * 100).round();
    if (name.isEmpty || priceCents < 0) {
      setState(() => _error = 'Nombre y precio válido son obligatorios');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      var categoryId = _categoryId;
      if (_creatingCategory) {
        final catName = _newCategory.text.trim();
        if (catName.isEmpty) {
          setState(() {
            _saving = false;
            _error = 'Escribe el nombre de la categoría';
          });
          return;
        }
        categoryId = await widget.repo.createCategory(widget.actor, catName);
      }
      final id = await widget.repo.createSimpleProduct(
        widget.actor,
        name: name,
        categoryId: categoryId!,
        basePriceCents: priceCents,
        brand: _brand.text.trim().isEmpty ? null : _brand.text.trim(),
        costCents: ((double.tryParse(_cost.text.trim()) ?? 0) * 100).round(),
        initialStock: int.tryParse(_stock.text.trim()) ?? 0,
        locationId: widget.locationId,
      );
      if (mounted) Navigator.of(context).pop(id);
    } catch (e) {
      setState(() {
        _saving = false;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Nuevo producto'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Nombre'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _brand,
              decoration: const InputDecoration(labelText: 'Marca (opcional)'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _price,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Precio de venta',
                prefixText: '\$',
              ),
            ),
            const SizedBox(height: 12),
            // Costo y existencias al dar de alta: en gorras casi todo es talla
            // única, así que obligar a pasar por Inventario solo estorbaba.
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _cost,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                        labelText: 'Costo', prefixText: '\$'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _stock,
                    keyboardType: TextInputType.number,
                    decoration:
                        const InputDecoration(labelText: 'Existencias'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (!_creatingCategory)
              Row(
                children: [
                  Expanded(
                    child: AppDropdown<int>(
                      label: 'Categoría',
                      value: _categoryId,
                      items: [
                        for (final c in _categories)
                          DropdownMenuItem(value: c.id, child: Text(c.name)),
                      ],
                      onChanged: (v) => setState(() => _categoryId = v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: 'Nueva categoría',
                    icon: const Icon(Icons.add),
                    onPressed: () => setState(() => _creatingCategory = true),
                  ),
                ],
              )
            else
              TextField(
                controller: _newCategory,
                decoration:
                    const InputDecoration(labelText: 'Nueva categoría'),
              ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('Crear'),
        ),
      ],
    );
  }
}
