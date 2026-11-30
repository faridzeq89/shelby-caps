import 'package:drift/drift.dart';

import '../../core/permissions.dart';
import '../../core/search_text.dart';
import '../local/database.dart';

/// Precio efectivo de una variante: su override o el precio base del producto.
int effectivePrice(Product product, Variant variant) =>
    variant.priceCentsOverride ?? product.basePriceCents;

/// Umbral global de mayoreo por defecto: al llegar a 10 piezas en el carrito
/// (sin importar el modelo) el mayoreo se activa. El dueño lo puede cambiar.
const int wholesaleThresholdFallback = 10;

/// ¿El mayoreo está activo? Se activa por el **total de piezas del carrito**
/// (todos los productos suman), no por producto: cuando [cartTotalQty] alcanza
/// el umbral global [threshold]. Un umbral <= 0 apaga el mayoreo.
bool wholesaleActive(int cartTotalQty, int threshold) =>
    threshold > 0 && cartTotalQty >= threshold;

/// Operaciones de catálogo (lado administrador). Los cambios sensibles exigen
/// rol y quedan en `audit_log`.
class CatalogRepository {
  CatalogRepository(this._db);
  final AppDatabase _db;

  void _requireCatalog(Profile actor) {
    if (!Permissions.canManageCatalog(actor.role)) {
      throw PermissionException(
          'El rol ${actor.role.name} no puede administrar el catálogo');
    }
  }

  // -------------------------------------------------------------------------
  // Lecturas
  // -------------------------------------------------------------------------
  /// [activeOnly] excluye categorías archivadas (para selectores de alta/filtro;
  /// las pantallas que solo MUESTRAN el nombre de un producto ya existente deben
  /// dejarlo en `false` para poder resolver el nombre de una categoría archivada).
  Future<List<Category>> categories({bool activeOnly = false}) {
    // El id desempata: si dos quedaran con el mismo lugar, el orden dejaría de
    // ser estable y las categorías se moverían solas entre pantallas.
    final q = _db.select(_db.categories)
      ..orderBy([
        (t) => OrderingTerm(expression: t.sortOrder),
        (t) => OrderingTerm(expression: t.id),
      ]);
    if (activeOnly) q.where((t) => t.active.equals(true));
    return q.get();
  }

  Future<List<Product>> products() =>
      (_db.select(_db.products)..orderBy([(t) => OrderingTerm(expression: t.name)]))
          .get();

  Future<Product?> productById(int id) =>
      (_db.select(_db.products)..where((t) => t.id.equals(id))).getSingleOrNull();

  /// Productos activos para la vitrina, opcionalmente filtrados por categoría
  /// ([categoryId] nulo = todas). Ordenados por nombre.
  Future<List<Product>> productsByCategory(int? categoryId, {int limit = 500}) {
    final q = _db.select(_db.products)
      ..where((t) => t.active.equals(true))
      ..orderBy([(t) => OrderingTerm(expression: t.name)])
      ..limit(limit);
    if (categoryId != null) {
      q.where((t) => t.categoryId.equals(categoryId));
    }
    return q.get();
  }

  Future<List<Variant>> variantsOf(int productId) =>
      (_db.select(_db.variants)..where((t) => t.productId.equals(productId)))
          .get();

  static const _wholesaleThresholdKey = 'wholesale_threshold';

  /// Umbral global de mayoreo (piezas en el carrito para activarlo). Si no está
  /// configurado, cae a [wholesaleThresholdFallback] (10).
  Future<int> wholesaleThreshold() async {
    final row = await (_db.select(_db.appSettings)
          ..where((t) => t.key.equals(_wholesaleThresholdKey)))
        .getSingleOrNull();
    return int.tryParse(row?.value ?? '') ?? wholesaleThresholdFallback;
  }

  /// Existencia disponible (on_hand − reserved) sumada por producto, en una sola
  /// consulta sobre la vista `variant_stock`. Para la lista de inventario.
  Future<Map<int, int>> stockByProduct() async {
    final rows = await _db.customSelect(
      'SELECT v.product_id AS pid, '
      'COALESCE(SUM(vs.on_hand - vs.reserved), 0) AS avail '
      'FROM variants v '
      'LEFT JOIN variant_stock vs ON vs.variant_id = v.id '
      'WHERE v.active = 1 '
      'GROUP BY v.product_id',
      readsFrom: {_db.variants, _db.inventoryMovements},
    ).get();
    return {for (final r in rows) r.read<int>('pid'): r.read<int>('avail')};
  }

  Future<Variant?> variantById(int id) =>
      (_db.select(_db.variants)..where((t) => t.id.equals(id)))
          .getSingleOrNull();

  Future<List<Barcode>> barcodesOf(int variantId) =>
      (_db.select(_db.barcodes)..where((t) => t.variantId.equals(variantId)))
          .get();

  /// Escaneo: devuelve la variante ligada a [code], o null si no existe.
  Future<Variant?> resolveByCode(String code) async {
    final bc = await (_db.select(_db.barcodes)
          ..where((t) => t.code.equals(code.trim())))
        .getSingleOrNull();
    if (bc == null) return null;
    return (_db.select(_db.variants)..where((t) => t.id.equals(bc.variantId)))
        .getSingleOrNull();
  }

  /// El producto padre de una variante.
  Future<Product?> productOfVariant(Variant variant) => productById(variant.productId);

  /// Búsqueda por nombre de producto o SKU (para agregar al carrito sin lector).
  Future<List<(Product, Variant)>> searchVariants(String query,
      {int limit = 40}) async {
    final q = '%${query.trim()}%';
    final rows = await (_db.select(_db.variants).join([
      innerJoin(_db.products,
          _db.products.id.equalsExp(_db.variants.productId)),
    ])
          ..where(_db.variants.sku.like(q) | _db.products.name.like(q))
          ..where(_db.variants.active.equals(true))
          ..limit(limit))
        .get();
    return rows
        .map((r) => (r.readTable(_db.products), r.readTable(_db.variants)))
        .toList();
  }

  /// Búsqueda por PRODUCTO (para el flujo tipo e-commerce: elegir la prenda y
  /// luego la variante). Coincide por nombre o por SKU de alguna variante.
  Future<List<Product>> searchProducts(String query, {int limit = 40}) async {
    final q = '%${query.trim()}%';
    final byName = await (_db.select(_db.products)
          ..where((t) => t.name.like(q) & t.active.equals(true))
          ..orderBy([(t) => OrderingTerm(expression: t.name)])
          ..limit(limit))
        .get();
    final ids = byName.map((p) => p.id).toSet();
    final result = [...byName];

    final bySku = await (_db.select(_db.variants).join([
      innerJoin(_db.products,
          _db.products.id.equalsExp(_db.variants.productId)),
    ])
          ..where(_db.variants.sku.like(q) & _db.products.active.equals(true))
          ..limit(limit))
        .get();
    for (final r in bySku) {
      final p = r.readTable(_db.products);
      if (ids.add(p.id)) result.add(p);
    }
    return result;
  }

  /// Como [searchProducts] pero además coincide por **nombre de categoría**
  /// (para inventario: "buscar por nombre de producto o categoría").
  Future<List<Product>> searchProductsOrCategory(String query,
      {int limit = 60}) async {
    final result = await searchProducts(query, limit: limit);
    final ids = result.map((p) => p.id).toSet();
    final q = '%${query.trim()}%';
    final cats = await (_db.select(_db.categories)
          ..where((t) => t.name.like(q)))
        .get();
    for (final c in cats) {
      final prods = await productsByCategory(c.id, limit: limit);
      for (final p in prods) {
        if (ids.add(p.id)) result.add(p);
      }
    }
    return result;
  }

  /// Texto de búsqueda de cada producto, ya normalizado (ver
  /// `core/search_text.dart`): nombre, marca, descripción, categoría y, de sus
  /// variantes, SKU, talla, color y códigos de barras. Lo usan la vitrina de
  /// Vender y el Catálogo para filtrar en memoria mientras se teclea.
  Future<Map<int, String>> productSearchIndex() async {
    final parts = <int, List<String>>{};
    void add(int id, String? s) {
      if (s != null && s.isNotEmpty) (parts[id] ??= []).add(s);
    }

    final cats = {
      for (final c in await _db.select(_db.categories).get()) c.id: c.name,
    };
    for (final p in await _db.select(_db.products).get()) {
      add(p.id, p.name);
      add(p.id, p.brand);
      add(p.id, p.description);
      add(p.id, cats[p.categoryId]);
    }
    final variantProduct = <int, int>{};
    for (final v in await _db.select(_db.variants).get()) {
      variantProduct[v.id] = v.productId;
      add(v.productId, v.sku);
      add(v.productId, v.size);
      add(v.productId, v.color);
    }
    for (final b in await _db.select(_db.barcodes).get()) {
      final pid = variantProduct[b.variantId];
      if (pid != null) add(pid, b.code);
    }
    return {
      for (final e in parts.entries) e.key: normalizeSearch(e.value.join(' ')),
    };
  }

  /// Variantes activas de un producto con su existencia disponible (del ledger).
  Future<List<(Variant, int)>> variantsWithStock(int productId) async {
    final variants = await (_db.select(_db.variants)
          ..where((t) => t.productId.equals(productId) & t.active.equals(true)))
        .get();
    final out = <(Variant, int)>[];
    for (final v in variants) {
      out.add((v, (await _db.stockFor(v.id)).available));
    }
    return out;
  }

  // -------------------------------------------------------------------------
  // Altas
  // -------------------------------------------------------------------------
  /// Da de alta una categoría **al final** del orden del dueño. Se usa
  /// `MAX(sort_order) + 1` y no el conteo de filas: al borrar una categoría el
  /// conteo repite un número y dos categorías empatan en el orden.
  Future<int> createCategory(Profile actor, String name) async {
    _requireCatalog(actor);
    final limpio = name.trim();
    if (limpio.isEmpty) {
      throw StateError('La categoría necesita nombre');
    }
    final row = await _db.customSelect(
      'SELECT COALESCE(MAX(sort_order), -1) AS n FROM categories',
      readsFrom: {_db.categories},
    ).getSingle();
    return _db.into(_db.categories).insert(
          CategoriesCompanion.insert(
              name: limpio, sortOrder: Value(row.read<int>('n') + 1)),
        );
  }

  /// Cuántos productos cuelgan de cada categoría (archivados incluidos: siguen
  /// colgando). Lo usa la pantalla de categorías para no dejar al dueño
  /// adivinando qué se lleva por delante.
  Future<Map<int, int>> categoryProductCounts() async {
    final rows = await _db.customSelect(
      'SELECT category_id AS cid, COUNT(*) AS n FROM products GROUP BY category_id',
      readsFrom: {_db.products},
    ).get();
    return {for (final r in rows) r.read<int>('cid'): r.read<int>('n')};
  }

  /// Renombra una categoría. El nombre es lo que ve el cliente en la tienda y se
  /// publica tal cual: un dedazo aquí se ve en la web. Antes no había forma de
  /// corregirlo.
  Future<void> renameCategory(Profile actor, int categoryId, String name) async {
    _requireCatalog(actor);
    final limpio = name.trim();
    if (limpio.isEmpty) {
      throw StateError('La categoría necesita nombre');
    }
    await (_db.update(_db.categories)..where((t) => t.id.equals(categoryId)))
        .write(CategoriesCompanion(name: Value(limpio)));
    await _audit(actor, 'rename', 'category', categoryId.toString(), limpio);
  }

  /// Guarda el orden que el dueño acomodó a mano: [idsInOrder] tal como quedaron
  /// en la pantalla, y `sort_order` se reescribe 0, 1, 2… en ese orden.
  ///
  /// Es el orden en que salen las categorías en el mostrador **y en la tienda
  /// web**: lo que más vende va primero, no lo que empieza con "A".
  Future<void> reorderCategories(Profile actor, List<int> idsInOrder) async {
    _requireCatalog(actor);
    await _db.transaction(() async {
      for (var i = 0; i < idsInOrder.length; i++) {
        await (_db.update(_db.categories)
              ..where((t) => t.id.equals(idsInOrder[i])))
            .write(CategoriesCompanion(sortOrder: Value(i)));
      }
      await _audit(actor, 'reorder', 'category', '',
          '${idsInOrder.length} categorías reordenadas');
    });
  }

  /// ¿Hay productos (activos o archivados) ligados a esta categoría?
  Future<bool> categoryHasProducts(int categoryId) async {
    final row = await _db.customSelect(
      'SELECT COUNT(*) AS n FROM products WHERE category_id = ?',
      variables: [Variable.withInt(categoryId)],
      readsFrom: {_db.products},
    ).getSingle();
    return row.read<int>('n') > 0;
  }

  /// Archiva (o reactiva con [active]=true) una categoría: deja de ofrecerse en
  /// selectores/filtros nuevos, pero los productos que ya la tienen conservan
  /// su nombre. Reversible.
  Future<void> setCategoryActive(
      Profile actor, int categoryId, bool active) async {
    _requireCatalog(actor);
    await (_db.update(_db.categories)..where((t) => t.id.equals(categoryId)))
        .write(CategoriesCompanion(active: Value(active)));
    await _audit(actor, active ? 'reactivate' : 'archive', 'category',
        categoryId.toString(), active ? 'reactivada' : 'archivada');
  }

  /// Elimina una categoría. Si NO tiene productos ligados, se borra de verdad;
  /// si tiene, no se puede borrar sin dejar productos huérfanos (`category_id`
  /// es obligatorio), así que se ARCHIVA en su lugar (ver [setCategoryActive]).
  Future<void> deleteCategory(Profile actor, int categoryId) async {
    _requireCatalog(actor);
    if (await categoryHasProducts(categoryId)) {
      await setCategoryActive(actor, categoryId, false);
      return;
    }
    await (_db.delete(_db.categories)..where((t) => t.id.equals(categoryId)))
        .go();
    await _audit(
        actor, 'delete', 'category', categoryId.toString(), 'borrada');
  }

  Future<int> createProduct(
    Profile actor, {
    required String name,
    required int categoryId,
    required int basePriceCents,
    String? brand,
    String? description,
    int taxRateBps = 1600,
  }) async {
    _requireCatalog(actor);
    return _db.into(_db.products).insert(
          ProductsCompanion.insert(
            name: name,
            categoryId: categoryId,
            basePriceCents: basePriceCents,
            brand: Value(brand),
            description: Value(description),
            taxRateBps: Value(taxRateBps),
          ),
        );
  }

  /// Da de alta un producto **listo para vender**: el producto, su variante
  /// única con código interno, el costo y las existencias iniciales.
  ///
  /// Antes había que crear el producto y luego ir a Inventario a capturar costo
  /// y existencias, porque el alta estaba pensada para la matriz talla × color
  /// de una boutique. En gorras casi todo es talla única, así que ese paso
  /// extra solo estorbaba.
  ///
  /// Si el producto luego necesita tallas o colores, [generateVariantMatrix]
  /// sigue funcionando igual.
  Future<int> createSimpleProduct(
    Profile actor, {
    required String name,
    required int categoryId,
    required int basePriceCents,
    String? brand,
    String? description,
    int costCents = 0,
    int initialStock = 0,
    int? locationId,
  }) async {
    _requireCatalog(actor);
    return _db.transaction(() async {
      final productId = await createProduct(
        actor,
        name: name,
        categoryId: categoryId,
        basePriceCents: basePriceCents,
        brand: brand,
        description: description,
      );
      final variantId = await _db.into(_db.variants).insert(
            VariantsCompanion.insert(
              productId: productId,
              sku: _sku(productId, '', ''),
              costCents: Value(costCents),
            ),
          );
      final seq = await _maxInternalBarcodeNumber() + 1;
      await _db.into(_db.barcodes).insert(
            BarcodesCompanion.insert(
              variantId: variantId,
              code: 'MB${seq.toString().padLeft(10, '0')}',
              source: BarcodeSource.internal,
            ),
          );
      if (initialStock > 0 && locationId != null) {
        await _db.into(_db.inventoryMovements).insert(
              InventoryMovementsCompanion.insert(
                variantId: variantId,
                locationId: locationId,
                qty: initialStock,
                type: MovementType.receipt,
                userId: Value(actor.id),
                reason: const Value('Existencia inicial'),
              ),
            );
      }
      return productId;
    });
  }

  /// Genera en lote las variantes de la matriz talla × color que aún no
  /// existan, cada una con su código interno `MB` y, opcionalmente, stock
  /// inicial. Devuelve los ids creados. Esta es la función que carga el
  /// inventario en minutos en vez de horas.
  Future<List<int>> generateVariantMatrix(
    Profile actor, {
    required int productId,
    required List<String> sizes,
    required List<String> colors,
    int costCents = 0,
    int initialStock = 0,
    int? locationId,
  }) async {
    _requireCatalog(actor);
    final product = await productById(productId);
    if (product == null) return const [];

    final normSizes = _dedup(sizes);
    final normColors = _dedup(colors);

    return _db.transaction(() async {
      final existing = await variantsOf(productId);
      final existingKeys = existing
          .map((v) => _variantKey(v.size ?? '', v.color ?? ''))
          .toSet();
      var seq = await _maxInternalBarcodeNumber();
      final created = <int>[];

      for (final size in normSizes) {
        for (final color in normColors) {
          if (existingKeys.contains(_variantKey(size, color))) continue;
          final variantId = await _db.into(_db.variants).insert(
                VariantsCompanion.insert(
                  productId: productId,
                  sku: _sku(productId, size, color),
                  size: Value(size),
                  color: Value(color),
                  costCents: Value(costCents),
                ),
              );
          seq++;
          await _db.into(_db.barcodes).insert(
                BarcodesCompanion.insert(
                  variantId: variantId,
                  code: 'MB${seq.toString().padLeft(10, '0')}',
                  source: BarcodeSource.internal,
                ),
              );
          if (initialStock > 0 && locationId != null) {
            await _db.into(_db.inventoryMovements).insert(
                  InventoryMovementsCompanion.insert(
                    variantId: variantId,
                    locationId: locationId,
                    qty: initialStock,
                    type: MovementType.receipt,
                    userId: Value(actor.id),
                    reason: const Value('Alta de variante'),
                  ),
                );
          }
          created.add(variantId);
        }
      }
      return created;
    });
  }

  /// Vincula un código de proveedor (UPC escaneado o tecleado) a una variante.
  Future<int> addSupplierBarcode(
    Profile actor,
    int variantId,
    String code,
  ) async {
    _requireCatalog(actor);
    return _db.into(_db.barcodes).insert(
          BarcodesCompanion.insert(
            variantId: variantId,
            code: code.trim(),
            source: BarcodeSource.supplier,
          ),
        );
  }

  // -------------------------------------------------------------------------
  // Precios y costos (con auditoría)
  // -------------------------------------------------------------------------
  Future<void> updateVariantPrice({
    required Profile actor,
    required int variantId,
    required int newPriceCents,
  }) async {
    if (!Permissions.canEditPrices(actor.role)) {
      throw PermissionException(
          'El rol ${actor.role.name} no puede editar precios');
    }
    await _db.transaction(() async {
      await (_db.update(_db.variants)..where((t) => t.id.equals(variantId)))
          .write(VariantsCompanion(priceCentsOverride: Value(newPriceCents)));
      await _audit(actor, 'update_price', 'variant', variantId.toString(),
          'priceCents=$newPriceCents');
    });
  }

  Future<void> updateVariantCost({
    required Profile actor,
    required int variantId,
    required int newCostCents,
  }) async {
    _requireCatalog(actor);
    await _db.transaction(() async {
      await (_db.update(_db.variants)..where((t) => t.id.equals(variantId)))
          .write(VariantsCompanion(costCents: Value(newCostCents)));
      await _audit(actor, 'update_cost', 'variant', variantId.toString(),
          'costCents=$newCostCents');
    });
  }

  /// Fija (o quita) el **precio de mayoreo** de un producto. [priceCents] nulo
  /// quita el mayoreo. Exige permiso de precios y queda en auditoría. El precio
  /// debe ser **menor al menudeo** del producto: un mayoreo igual o mayor es
  /// siempre error de captura, así que se rechaza con [ArgumentError] en vez de
  /// guardarse silenciosamente al revés.
  Future<void> setWholesalePrice({
    required Profile actor,
    required int productId,
    required int? priceCents,
  }) async {
    if (!Permissions.canEditPrices(actor.role)) {
      throw PermissionException(
          'El rol ${actor.role.name} no puede editar precios');
    }
    if (priceCents != null) {
      if (priceCents < 0) {
        throw ArgumentError('El precio de mayoreo no puede ser negativo');
      }
      final product = await (_db.select(_db.products)
            ..where((t) => t.id.equals(productId)))
          .getSingleOrNull();
      if (product != null && priceCents >= product.basePriceCents) {
        final menudeo = (product.basePriceCents / 100).toStringAsFixed(2);
        throw ArgumentError('El mayoreo debe ser menor al menudeo (\$$menudeo)');
      }
    }
    await _db.transaction(() async {
      await (_db.update(_db.products)..where((t) => t.id.equals(productId)))
          .write(ProductsCompanion(wholesalePriceCents: Value(priceCents)));
      await _audit(actor, 'set_wholesale_price', 'product', productId.toString(),
          priceCents == null ? 'quitado' : 'price=$priceCents');
    });
  }

  /// Fija (o quita) el **descuento de oferta** de un producto: `kind` =
  /// 'percent' (value 1..100) o 'fixed' (value en centavos). `kind`/`value`
  /// nulos o value<=0 quitan el descuento. Exige permiso de precios y audita.
  Future<void> setProductDiscount({
    required Profile actor,
    required int productId,
    required String? kind,
    required int? value,
  }) async {
    if (!Permissions.canEditPrices(actor.role)) {
      throw PermissionException(
          'El rol ${actor.role.name} no puede editar precios');
    }
    String? k = kind;
    int? v = value;
    if (k == null || v == null || v <= 0) {
      k = null;
      v = null;
    }
    if (k != null) {
      if (k != 'percent' && k != 'fixed') {
        throw ArgumentError('Tipo de descuento inválido');
      }
      if (k == 'percent' && (v! < 1 || v > 100)) {
        throw ArgumentError('El porcentaje debe ser entre 1 y 100');
      }
      if (k == 'fixed') {
        final product = await (_db.select(_db.products)
              ..where((t) => t.id.equals(productId)))
            .getSingleOrNull();
        if (product != null && v! >= product.basePriceCents) {
          throw ArgumentError('El descuento no puede ser mayor o igual al precio');
        }
      }
    }
    await _db.transaction(() async {
      await (_db.update(_db.products)..where((t) => t.id.equals(productId)))
          .write(ProductsCompanion(
              discountKind: Value(k), discountValue: Value(v)));
      await _audit(actor, 'set_product_discount', 'product',
          productId.toString(), k == null ? 'quitado' : '$k=$v');
    });
  }

  /// Cambia el **umbral global** de mayoreo (piezas en el carrito para activar
  /// el mayoreo de todo el carrito). Exige permiso de precios y audita.
  Future<void> setWholesaleThreshold(Profile actor, int qty) async {
    if (!Permissions.canEditPrices(actor.role)) {
      throw PermissionException(
          'El rol ${actor.role.name} no puede editar precios');
    }
    if (qty < 1) throw ArgumentError('El umbral debe ser al menos 1');
    await _db.into(_db.appSettings).insertOnConflictUpdate(
        AppSettingsCompanion.insert(
            key: _wholesaleThresholdKey, value: qty.toString()));
    await _audit(actor, 'set_wholesale_threshold', 'app_settings',
        _wholesaleThresholdKey, 'qty=$qty');
  }

  /// Cambia el nombre del producto. Es el que ve el cliente en el ticket y en
  /// la tienda web, así que se guarda ya recortado y nunca vacío: un producto
  /// sin nombre es invendible en el mostrador.
  Future<void> updateProductName({
    required Profile actor,
    required int productId,
    required String newName,
  }) async {
    _requireCatalog(actor);
    final name = newName.trim();
    if (name.isEmpty) {
      throw ArgumentError('El nombre del producto no puede quedar vacío');
    }
    await _db.transaction(() async {
      await (_db.update(_db.products)..where((t) => t.id.equals(productId)))
          .write(ProductsCompanion(name: Value(name)));
      await _audit(actor, 'update_name', 'product', productId.toString(),
          'name=$name');
    });
  }

  /// Marca y descripción: lo que el cliente lee en la **tienda web** (la
  /// descripción sale en la ficha del producto y las dos alimentan su
  /// buscador). Se publicaban desde siempre, pero no había dónde escribirlas.
  ///
  /// Vacío se guarda como nulo, no como cadena vacía: la tienda esconde el
  /// bloque cuando no hay descripción, y "" lo dejaría abierto y en blanco.
  Future<void> updateProductPresentation({
    required Profile actor,
    required int productId,
    String? brand,
    String? description,
  }) async {
    _requireCatalog(actor);
    String? limpio(String? v) {
      final t = v?.trim();
      return (t == null || t.isEmpty) ? null : t;
    }

    final marca = limpio(brand);
    final desc = limpio(description);
    await _db.transaction(() async {
      await (_db.update(_db.products)..where((t) => t.id.equals(productId)))
          .write(ProductsCompanion(
              brand: Value(marca), description: Value(desc)));
      await _audit(actor, 'update_presentation', 'product',
          productId.toString(), 'brand=${marca ?? '-'}; desc=${desc == null ? '-' : '${desc.length} car.'}');
    });
  }

  Future<void> updateProductBasePrice({
    required Profile actor,
    required int productId,
    required int newPriceCents,
  }) async {
    if (!Permissions.canEditPrices(actor.role)) {
      throw PermissionException(
          'El rol ${actor.role.name} no puede editar precios');
    }
    await _db.transaction(() async {
      await (_db.update(_db.products)..where((t) => t.id.equals(productId)))
          .write(ProductsCompanion(basePriceCents: Value(newPriceCents)));
      await _audit(actor, 'update_price', 'product', productId.toString(),
          'basePriceCents=$newPriceCents');
    });
  }

  /// Liga (o desliga con [supplierId] nulo) un proveedor al producto.
  Future<void> updateProductSupplier({
    required Profile actor,
    required int productId,
    required int? supplierId,
  }) async {
    _requireCatalog(actor);
    await _db.transaction(() async {
      await (_db.update(_db.products)..where((t) => t.id.equals(productId)))
          .write(ProductsCompanion(supplierId: Value(supplierId)));
      await _audit(actor, 'update_supplier', 'product', productId.toString(),
          supplierId == null ? 'sin proveedor' : 'proveedor=$supplierId');
    });
  }

  /// Guarda (o quita, con [path] nulo) la ruta de imagen del producto. La
  /// optimización y el archivo los maneja la capa de UI (ImageService).
  Future<void> updateProductImage({
    required Profile actor,
    required int productId,
    required String? path,
  }) async {
    _requireCatalog(actor);
    await _db.transaction(() async {
      await (_db.update(_db.products)..where((t) => t.id.equals(productId)))
          .write(ProductsCompanion(imagePath: Value(path)));
      await _audit(actor, 'update_image', 'product', productId.toString(),
          path == null ? 'sin imagen' : 'imagen actualizada');
    });
  }

  // ---------------------------------------------------------------------------
  // Galería de fotos (la principal vive en products.imagePath; aquí el resto)
  // ---------------------------------------------------------------------------

  /// Fotos secundarias del producto, en orden.
  Future<List<ProductImage>> galleryOf(int productId) {
    return (_db.select(_db.productImages)
          ..where((t) => t.productId.equals(productId))
          ..orderBy([(t) => OrderingTerm(expression: t.position)]))
        .get();
  }

  /// Todas las fotos del producto: la principal primero, luego la galería.
  /// Es lo que se publica a la tienda web y lo que ve el editor.
  Future<List<String>> allImagesOf(int productId) async {
    final product = await (_db.select(_db.products)
          ..where((t) => t.id.equals(productId)))
        .getSingleOrNull();
    final gallery = await galleryOf(productId);
    return [
      if (product?.imagePath != null) product!.imagePath!,
      for (final g in gallery) g.path,
    ];
  }

  /// Agrega una foto. Si el producto aún no tiene principal, la nueva lo es —
  /// así la primera foto que toma el dueño queda de portada sin pasos extra.
  Future<void> addProductImage({
    required Profile actor,
    required int productId,
    required String path,
  }) async {
    _requireCatalog(actor);
    await _db.transaction(() async {
      final product = await (_db.select(_db.products)
            ..where((t) => t.id.equals(productId)))
          .getSingle();
      if (product.imagePath == null) {
        await (_db.update(_db.products)..where((t) => t.id.equals(productId)))
            .write(ProductsCompanion(imagePath: Value(path)));
      } else {
        final gallery = await galleryOf(productId);
        final next = gallery.isEmpty ? 0 : gallery.last.position + 1;
        await _db.into(_db.productImages).insert(ProductImagesCompanion.insert(
              productId: productId,
              path: path,
              position: Value(next),
            ));
      }
      await _audit(actor, 'add_image', 'product', productId.toString(),
          'foto agregada');
    });
  }

  /// Quita una foto de la galería. Devuelve la ruta para que quien llama borre
  /// el archivo (el repositorio no toca el sistema de archivos).
  Future<String?> removeGalleryImage({
    required Profile actor,
    required int imageId,
  }) async {
    _requireCatalog(actor);
    final row = await (_db.select(_db.productImages)
          ..where((t) => t.id.equals(imageId)))
        .getSingleOrNull();
    if (row == null) return null;
    await (_db.delete(_db.productImages)..where((t) => t.id.equals(imageId)))
        .go();
    await _audit(actor, 'remove_image', 'product', row.productId.toString(),
        'foto eliminada');
    return row.path;
  }

  /// Convierte una foto de la galería en la principal: intercambia su ruta con
  /// la de `products.imagePath` para no perder ninguna de las dos.
  Future<void> setMainImage({
    required Profile actor,
    required int productId,
    required int imageId,
  }) async {
    _requireCatalog(actor);
    await _db.transaction(() async {
      final product = await (_db.select(_db.products)
            ..where((t) => t.id.equals(productId)))
          .getSingle();
      final row = await (_db.select(_db.productImages)
            ..where((t) => t.id.equals(imageId)))
          .getSingle();
      await (_db.update(_db.products)..where((t) => t.id.equals(productId)))
          .write(ProductsCompanion(imagePath: Value(row.path)));
      if (product.imagePath == null) {
        // No había principal: la foto simplemente sube, no hay qué devolver.
        await (_db.delete(_db.productImages)..where((t) => t.id.equals(imageId)))
            .go();
      } else {
        await (_db.update(_db.productImages)..where((t) => t.id.equals(imageId)))
            .write(ProductImagesCompanion(path: Value(product.imagePath!)));
      }
      await _audit(actor, 'set_main_image', 'product', productId.toString(),
          'foto principal cambiada');
    });
  }

  // -------------------------------------------------------------------------
  // Archivar / borrar producto
  // -------------------------------------------------------------------------

  /// Archiva (o reactiva con [active]=true) un producto y TODAS sus variantes.
  /// Soft-delete: sale de la vitrina y de la búsqueda, pero conserva el historial
  /// (ventas, ledger). Reversible. Es la vía correcta para "quitar" un producto
  /// que ya se vendió o tiene movimientos de inventario.
  Future<void> setProductActive(
      Profile actor, int productId, bool active) async {
    _requireCatalog(actor);
    await _db.transaction(() async {
      await (_db.update(_db.products)..where((t) => t.id.equals(productId)))
          .write(ProductsCompanion(active: Value(active)));
      await (_db.update(_db.variants)
            ..where((t) => t.productId.equals(productId)))
          .write(VariantsCompanion(active: Value(active)));
      await _audit(actor, active ? 'reactivate' : 'archive', 'product',
          productId.toString(), active ? 'reactivado' : 'archivado');
    });
  }

  /// ¿El producto tiene VENTAS (líneas de venta en alguna de sus variantes)?
  Future<bool> productHasSales(int productId) async {
    final row = await _db.customSelect(
      'SELECT COUNT(*) AS n FROM sale_lines sl '
      'JOIN variants v ON v.id = sl.variant_id WHERE v.product_id = ?',
      variables: [Variable.withInt(productId)],
      readsFrom: {_db.saleLines, _db.variants},
    ).getSingle();
    return row.read<int>('n') > 0;
  }

  /// ¿El producto tiene MOVIMIENTOS de inventario? El ledger es append-only e
  /// INMUTABLE (triggers): si hay movimientos, el producto NO se puede borrar de
  /// verdad — solo archivar.
  Future<bool> productHasMovements(int productId) async {
    final row = await _db.customSelect(
      'SELECT COUNT(*) AS n FROM inventory_movements m '
      'JOIN variants v ON v.id = m.variant_id WHERE v.product_id = ?',
      variables: [Variable.withInt(productId)],
      readsFrom: {_db.inventoryMovements, _db.variants},
    ).getSingle();
    return row.read<int>('n') > 0;
  }

  /// ¿El producto aparece en alguna COTIZACIÓN (convertida a venta o no)? Las
  /// líneas de cotización también referencian la variante con llave foránea, así
  /// que borrar la variante sin checar esto revienta con foreign_keys=ON.
  Future<bool> productHasQuotes(int productId) async {
    final row = await _db.customSelect(
      'SELECT COUNT(*) AS n FROM quote_lines ql '
      'JOIN variants v ON v.id = ql.variant_id WHERE v.product_id = ?',
      variables: [Variable.withInt(productId)],
      readsFrom: {_db.quoteLines, _db.variants},
    ).getSingle();
    return row.read<int>('n') > 0;
  }

  /// True si el producto se puede BORRAR de verdad: **nunca se vendió** y no está
  /// en ninguna cotización.
  ///
  /// Antes también exigía cero movimientos de inventario, y eso volvía imposible
  /// lo que el dueño más necesita: borrar una gorra capturada por error. Al darla
  /// de alta con su existencia inicial ya queda una entrada en el ledger, así que
  /// el producto nacía imborrable y solo se podía archivar (reportado el 20 ago
  /// 2026).
  ///
  /// La línea nueva está donde importa: **si se vendió, no se borra**. Ahí hay
  /// dinero, tickets, cortes de caja y devoluciones que dependen de esa fila; para
  /// eso está [setProductActive]. La cotización sigue bloqueando porque es un
  /// documento que ya se le entregó a un cliente.
  Future<bool> canDeleteProduct(int productId) async {
    return !(await productHasSales(productId)) &&
        !(await productHasQuotes(productId));
  }

  /// Borrado REAL, para el alta por error. Solo si el producto **nunca se vendió**
  /// y no aparece en ninguna cotización; si no, lanza [StateError] y hay que
  /// archivarlo.
  ///
  /// Se lleva todo lo que cuelga del producto en una sola transacción: códigos,
  /// líneas de conteo, fotos, **sus movimientos de inventario**, sus variantes y
  /// el producto (el precio de mayoreo es una columna del producto, se va con él).
  /// Los movimientos exigen abrir el
  /// candado del ledger ([AppDatabase.withLedgerDeleteAllowed]) — se abre aquí,
  /// después de verificar que no hay ventas, y se vuelve a cerrar al salir.
  Future<void> deleteProduct(Profile actor, int productId) async {
    _requireCatalog(actor);
    if (await productHasSales(productId)) {
      throw StateError(
          'Este producto ya se vendió: borrarlo dejaría tickets y cortes de caja '
          'apuntando a algo que no existe. Archívalo en su lugar.');
    }
    if (await productHasQuotes(productId)) {
      throw StateError(
          'Este producto está en una cotización que ya se le dio a un cliente. '
          'Archívalo, o cancela esa cotización primero.');
    }
    await _db.transaction(() async {
      final vs = await variantsOf(productId);
      await _db.withLedgerDeleteAllowed(() async {
        for (final v in vs) {
          await (_db.delete(_db.inventoryMovements)
                ..where((t) => t.variantId.equals(v.id)))
              .go();
        }
      });
      for (final v in vs) {
        await (_db.delete(_db.barcodes)..where((t) => t.variantId.equals(v.id)))
            .go();
        await (_db.delete(_db.stockCountLines)
              ..where((t) => t.variantId.equals(v.id)))
            .go();
        await (_db.delete(_db.variants)..where((t) => t.id.equals(v.id))).go();
      }
      // Las fotos: se borran las filas. El archivo en disco lo limpia
      // `ImageService` aparte; una foto huérfana no rompe nada, una fila sí
      // (queda apuntando a un producto que ya no existe).
      await (_db.delete(_db.productImages)
            ..where((t) => t.productId.equals(productId)))
          .go();
      await (_db.delete(_db.products)..where((t) => t.id.equals(productId))).go();
      await _audit(actor, 'delete', 'product', productId.toString(), 'borrado');
    });
  }

  // -------------------------------------------------------------------------
  // Internos
  // -------------------------------------------------------------------------
  Future<void> _audit(Profile actor, String action, String entityType,
      String entityId, String detail) {
    return _db.into(_db.auditLog).insert(
          AuditLogCompanion.insert(
            userId: Value(actor.id),
            action: action,
            entityType: entityType,
            entityId: Value(entityId),
            detail: Value(detail),
          ),
        );
  }

  /// Mayor número usado en los códigos internos `MB##########`, para continuar
  /// sin colisiones con lo ya sembrado.
  Future<int> _maxInternalBarcodeNumber() async {
    final row = await _db
        .customSelect(
          "SELECT COALESCE(MAX(CAST(SUBSTR(code, 3) AS INTEGER)), 0) AS n "
          "FROM barcodes WHERE source = 'internal'",
          readsFrom: {_db.barcodes},
        )
        .getSingle();
    return row.read<int>('n');
  }

  /// Deduplica tallas/colores de un lote (sin distinguir mayúsculas, espacios
  /// ni acentos), evitando SKUs repetidos en la misma generación.
  List<String> _dedup(List<String> items) {
    final seen = <String>{};
    final out = <String>[];
    for (final raw in items) {
      final t = raw.trim();
      if (t.isEmpty) continue;
      if (seen.add(_san(t))) out.add(t);
    }
    return out;
  }

  String _variantKey(String size, String color) =>
      '${_san(size)}|${_san(color)}';

  String _san(String v) =>
      v.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  /// SKU único por (producto, talla, color): `P{id}-{TALLA}-{COLOR}`. No es
  /// lossy, así que dos colores distintos nunca colisionan.
  String _sku(int productId, String size, String color) =>
      'P$productId-${_san(size)}-${_san(color)}';
}
