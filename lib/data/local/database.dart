import 'package:drift/drift.dart';

import 'open_db.dart';
import 'schema.dart';

export 'schema.dart';

part 'database.g.dart';

/// Resultado de stock por variante, derivado del ledger (nunca un campo).
class VariantStockData {
  const VariantStockData({
    required this.variantId,
    required this.onHand,
    required this.reserved,
  });

  final int variantId;
  final int onHand;
  final int reserved;

  /// Lo que realmente se puede vender: en tienda menos lo apartado.
  int get available => onHand - reserved;
}

@DriftDatabase(
  tables: [
    Profiles,
    Locations,
    FolioSequences,
    AppSettings,
    Categories,
    Suppliers,
    Products,
    ProductImages,
    StoreBanners,
    Variants,
    Barcodes,
    InventoryMovements,
    Sales,
    SaleLines,
    Payments,
    Quotes,
    QuoteLines,
    LayawayTerms,
    CreditNotes,
    Customers,
    CashSessions,
    AuditLog,
    StockCounts,
    StockCountLines,
    CashMovements,
    LoyaltyTransactions,
    GiftCards,
    GiftCardTransactions,
    Expenses,
    ServiceNotes,
    ServiceNotePayments,
  ],
)
class AppDatabase extends _$AppDatabase {
  /// Sin argumentos abre la base local en el dispositivo. Los tests pueden
  /// inyectar un ejecutor en memoria: `AppDatabase(NativeDatabase.memory())`.
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _open());

  @override
  int get schemaVersion => 24;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _createExtras();
    },
    // Pasos aditivos e idempotentes: una base en cualquier versión previa
    // aplica en orden todos los pasos que le faltan.
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        // La v1 solo tenía `profiles` (con el PIN del admin ya cambiado);
        // se conserva y se crea TODO lo demás con el esquema actual (ya
        // incluye min_stock e image_path), así que aquí termina.
        for (final entity in allSchemaEntities) {
          if (entity is TableInfo && entity.actualTableName == 'profiles') {
            continue;
          }
          await m.create(entity);
        }
        await _createExtras();
        return;
      }
      if (from < 3) {
        // v2 → v3: tabla de movimientos de efectivo.
        await m.createTable(cashMovements);
      }
      if (from < 4) {
        // v3 → v4: punto de reorden por variante (alertas de stock bajo).
        await _addMinStockIfMissing(m);
      }
      if (from < 5) {
        // v4 → v5: imagen del producto (rediseño visual).
        await _addImagePathIfMissing(m);
      }
      if (from < 6) {
        // v5 → v6: ledger de puntos de lealtad.
        await m.createTable(loyaltyTransactions);
      }
      if (from < 7) {
        // v6 → v7: tarjetas de regalo (saldo prepagado) + su ledger.
        await m.createTable(giftCards);
        await m.createTable(giftCardTransactions);
      }
      if (from < 9) {
        // v8 → v9: precios por cantidad (mayoreo). La tabla `price_tiers` se
        // eliminó en v18; para bases que suben desde antes de v9 se recrea con
        // SQL crudo (ya no hay clase Dart) y el paso v18 más abajo la convierte
        // al precio único y la borra. Idempotente (IF NOT EXISTS).
        await customStatement('''
              CREATE TABLE IF NOT EXISTS price_tiers (
                id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
                product_id INTEGER NOT NULL,
                min_qty INTEGER NOT NULL,
                price_cents INTEGER NOT NULL,
                created_at INTEGER NOT NULL DEFAULT (strftime('%s','now'))
              )''');
      }
      if (from < 10) {
        // v9 → v10: gastos del negocio.
        await _createTableIfMissing('expenses', expenses);
      }
      if (from < 11) {
        // v10 → v11: cotizaciones (carrito guardado, no cobrado).
        await _createTableIfMissing('quotes', quotes);
        await _createTableIfMissing('quote_lines', quoteLines);
      }
      if (from < 12) {
        // v11 → v12: proveedores + liga opcional en productos.
        await _createTableIfMissing('suppliers', suppliers);
        await _addSupplierIdIfMissing(m);
      }
      if (from < 13) {
        // v12 → v13: galería de fotos por producto. La principal sigue en
        // products.image_path, así que nada existente se toca.
        await _createTableIfMissing('product_images', productImages);
      }
      if (from < 14) {
        // v13 → v14: anuncios de la tienda (portada y banners).
        await _createTableIfMissing('store_banners', storeBanners);
      }
      if (from < 15) {
        // v14 → v15: productos tipo "servicio" (precio a definir en la
        // cotización, sin inventario). Reemplazado en v16 por la nota de
        // servicio; la columna se queda (dato histórico), sin usarse.
        await _addEsServicioIfMissing(m);
      }
      if (from < 16) {
        // v15 → v16: nota de servicio (limpieza de tenis/gorra/bolsa).
        await _createTableIfMissing('service_notes', serviceNotes);
      }
      if (from < 17) {
        // v16 → v17: la nota de servicio con la forma que pidió el cliente
        // el 20 ago 2026 — costo del servicio, notas adicionales, WhatsApp
        // del cliente, talla y cantidad.
        await _addServiceNoteFieldsIfMissing(m);
      }
      if (from < 18) {
        // v17 → v18: el mayoreo deja de ser escalones por producto y pasa a
        // UN precio por producto activado por el TOTAL del carrito. Agrega la
        // columna, convierte los escalones existentes al MENOR precio (el
        // mejor para el cliente) y elimina la tabla `price_tiers`.
        await _addWholesalePriceIfMissing(m);
        await _convertTiersToWholesale();
        await customStatement('DROP TABLE IF EXISTS price_tiers');
      }
      if (from < 19) {
        // v18 → v19: descuento de oferta por producto (fijo o %).
        await _addProductDiscountIfMissing(m);
      }
      if (from < 20) {
        // v19 → v20: varias piezas por nota de servicio (lista JSON).
        await _addServiceItemsJsonIfMissing(m);
      }
      if (from < 21) {
        // v20 → v21: fecha de entrega en la nota de servicio.
        await _addServiceDeliveryDateIfMissing(m);
      }
      if (from < 22) {
        // v21 → v22: anticipos y abonos de las notas de servicio.
        await _createTableIfMissing(
          'service_note_payments',
          serviceNotePayments,
        );
      }
      if (from < 23) {
        // v22 → v23: descuento en la nota de servicio.
        await _addServiceDiscountIfMissing(m);
      }
      if (from < 24) {
        // v23 → v24: cancelar notas de servicio.
        await _addServiceCancelIfMissing(m);
      }
      await _createExtras();
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      // Espera en vez de fallar si el respaldo (VACUUM) toma el lock un
      // instante: evita "database is locked" al guardar.
      await customStatement('PRAGMA busy_timeout = 5000');
    },
  );

  /// Agrega `variants.min_stock` solo si aún no existe. Idempotente: una base
  /// v2 fabricada en pruebas puede ya traer la columna, y ALTER TABLE no
  /// soporta IF NOT EXISTS.
  Future<void> _addMinStockIfMissing(Migrator m) async {
    final info = await customSelect("PRAGMA table_info('variants')").get();
    final hasColumn = info.any((r) => r.read<String>('name') == 'min_stock');
    if (!hasColumn) {
      await m.addColumn(variants, variants.minStock);
    }
  }

  /// Agrega `products.image_path` solo si aún no existe. Idempotente por el
  /// mismo motivo que [_addMinStockIfMissing].
  Future<void> _addImagePathIfMissing(Migrator m) async {
    final info = await customSelect("PRAGMA table_info('products')").get();
    final hasColumn = info.any((r) => r.read<String>('name') == 'image_path');
    if (!hasColumn) {
      await m.addColumn(products, products.imagePath);
    }
  }

  /// Agrega `products.discount_kind` / `discount_value` solo si faltan.
  /// Idempotente (una base nueva ya nace con ellas).
  Future<void> _addProductDiscountIfMissing(Migrator m) async {
    final info = await customSelect("PRAGMA table_info('products')").get();
    final cols = {for (final r in info) r.read<String>('name')};
    if (!cols.contains('discount_kind')) {
      await m.addColumn(products, products.discountKind);
    }
    if (!cols.contains('discount_value')) {
      await m.addColumn(products, products.discountValue);
    }
  }

  /// Agrega `products.es_servicio` solo si aún no existe. Idempotente.
  Future<void> _addEsServicioIfMissing(Migrator m) async {
    final info = await customSelect("PRAGMA table_info('products')").get();
    final hasColumn = info.any((r) => r.read<String>('name') == 'es_servicio');
    if (!hasColumn) {
      await m.addColumn(products, products.esServicio);
    }
  }

  /// Agrega a `service_notes` las columnas de la nota nueva (precio, notas,
  /// WhatsApp del cliente, talla y cantidad) solo si faltan. Idempotente: la
  /// tabla pudo nacer ya con ellas (base nueva) o sin ellas (base de la v16).
  Future<void> _addServiceNoteFieldsIfMissing(Migrator m) async {
    final info = await customSelect("PRAGMA table_info('service_notes')").get();
    final cols = {for (final r in info) r.read<String>('name')};
    if (cols.isEmpty) return; // la tabla no existe todavía; la crea el paso v16
    if (!cols.contains('price_cents')) {
      await m.addColumn(serviceNotes, serviceNotes.priceCents);
    }
    if (!cols.contains('notes')) {
      await m.addColumn(serviceNotes, serviceNotes.notes);
    }
    if (!cols.contains('customer_phone')) {
      await m.addColumn(serviceNotes, serviceNotes.customerPhone);
    }
    if (!cols.contains('size')) {
      await m.addColumn(serviceNotes, serviceNotes.size);
    }
    if (!cols.contains('qty')) {
      await m.addColumn(serviceNotes, serviceNotes.qty);
    }
  }

  /// Agrega `service_notes.items_json` (varias piezas por nota) solo si aún no
  /// existe. Idempotente: una base nueva ya nace con ella; en una vieja las
  /// notas sin la columna caen a su artículo único (columnas del encabezado).
  Future<void> _addServiceItemsJsonIfMissing(Migrator m) async {
    final info = await customSelect("PRAGMA table_info('service_notes')").get();
    final cols = {for (final r in info) r.read<String>('name')};
    if (cols.isEmpty) return; // la tabla no existe todavía; la crea el paso v16
    if (!cols.contains('items_json')) {
      await m.addColumn(serviceNotes, serviceNotes.itemsJson);
    }
  }

  /// Agrega `service_notes.delivery_date` solo si aún no existe. Idempotente.
  /// Agrega `service_notes.discount_cents` solo si aún no existe. Idempotente.
  /// Agrega `cancelled_at` y `cancel_reason` a `service_notes`. Idempotente.
  Future<void> _addServiceCancelIfMissing(Migrator m) async {
    final info = await customSelect("PRAGMA table_info('service_notes')").get();
    final cols = {for (final r in info) r.read<String>('name')};
    if (cols.isEmpty) return;
    if (!cols.contains('cancelled_at')) {
      await m.addColumn(serviceNotes, serviceNotes.cancelledAt);
    }
    if (!cols.contains('cancel_reason')) {
      await m.addColumn(serviceNotes, serviceNotes.cancelReason);
    }
  }

  Future<void> _addServiceDiscountIfMissing(Migrator m) async {
    final info = await customSelect("PRAGMA table_info('service_notes')").get();
    final cols = {for (final r in info) r.read<String>('name')};
    if (cols.isEmpty) return; // la tabla no existe todavía; la crea el paso v16
    if (!cols.contains('discount_cents')) {
      await m.addColumn(serviceNotes, serviceNotes.discountCents);
    }
  }

  Future<void> _addServiceDeliveryDateIfMissing(Migrator m) async {
    final info = await customSelect("PRAGMA table_info('service_notes')").get();
    final cols = {for (final r in info) r.read<String>('name')};
    if (cols.isEmpty) return; // la tabla no existe todavía; la crea el paso v16
    if (!cols.contains('delivery_date')) {
      await m.addColumn(serviceNotes, serviceNotes.deliveryDate);
    }
  }

  /// Agrega `products.wholesale_price_cents` solo si aún no existe. Idempotente:
  /// una base fabricada en pruebas puede ya traer la columna (nace en v18).
  Future<void> _addWholesalePriceIfMissing(Migrator m) async {
    final info = await customSelect("PRAGMA table_info('products')").get();
    final hasColumn = info.any(
      (r) => r.read<String>('name') == 'wholesale_price_cents',
    );
    if (!hasColumn) {
      await m.addColumn(products, products.wholesalePriceCents);
    }
  }

  /// Convierte los escalones de mayoreo (`price_tiers`) al precio único por
  /// producto. Toma el MENOR precio de escalón (el mejor para el cliente) y lo
  /// escribe en `products.wholesale_price_cents`. Descarta lo que quede igual o
  /// mayor al menudeo (un "mayoreo" así es error de captura). Idempotente y
  /// tolerante: si `price_tiers` no existe, no hace nada.
  Future<void> _convertTiersToWholesale() async {
    final exists = await customSelect(
      "SELECT name FROM sqlite_master WHERE type='table' AND name='price_tiers'",
    ).getSingleOrNull();
    if (exists == null) return;
    await customStatement('''
      UPDATE products SET wholesale_price_cents = (
        SELECT MIN(pt.price_cents) FROM price_tiers pt
        WHERE pt.product_id = products.id
      )
      WHERE EXISTS (
        SELECT 1 FROM price_tiers pt WHERE pt.product_id = products.id
      )
    ''');
    // Un mayoreo que no es menor al menudeo no debe sobrevivir la migración.
    await customStatement('''
      UPDATE products SET wholesale_price_cents = NULL
      WHERE wholesale_price_cents IS NOT NULL
        AND wholesale_price_cents >= base_price_cents
    ''');
  }

  /// Agrega `products.supplier_id` solo si aún no existe. Idempotente.
  Future<void> _addSupplierIdIfMissing(Migrator m) async {
    final info = await customSelect("PRAGMA table_info('products')").get();
    final hasColumn = info.any((r) => r.read<String>('name') == 'supplier_id');
    if (!hasColumn) {
      await m.addColumn(products, products.supplierId);
    }
  }

  /// Crea [table] solo si aún no existe en la base (por nombre). Idempotente:
  /// `m.createTable` no soporta IF NOT EXISTS y una base fabricada en pruebas
  /// puede ya traer la tabla.
  Future<void> _createTableIfMissing(String name, TableInfo table) async {
    final row = await customSelect(
      "SELECT name FROM sqlite_master WHERE type='table' AND name = ?",
      variables: [Variable.withString(name)],
    ).getSingleOrNull();
    if (row == null) await createMigrator().createTable(table);
  }

  /// Índices, la vista `variant_stock` y los triggers de inmutabilidad del
  /// ledger. Idempotente (IF NOT EXISTS) para servir en creación y upgrade.
  Future<void> _createExtras() async {
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_expenses_created '
      'ON expenses (created_at)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_quote_lines_quote '
      'ON quote_lines (quote_id)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_movements_variant_loc '
      'ON inventory_movements (variant_id, location_id)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_sale_lines_sale ON sale_lines (sale_id)',
    );
    // Reportes (recomendaciones, inventario muerto, ventas por variante) filtran
    // sale_lines por variant_id: sin este índice hacen escaneo completo y se traban.
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_sale_lines_variant ON sale_lines (variant_id)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_payments_sale ON payments (sale_id)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_variants_product ON variants (product_id)',
    );
    // Vitrina/búsqueda con catálogo grande: filtrar por categoría y ordenar por
    // nombre sin escanear toda la tabla.
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_products_category ON products (category_id)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_products_name ON products (name)',
    );

    await customStatement('''
      CREATE VIEW IF NOT EXISTS variant_stock AS
      SELECT
        v.id AS variant_id,
        COALESCE(SUM(CASE WHEN m.type IN ('receipt','sale','returned','adjustment','count')
                          THEN m.qty ELSE 0 END), 0) AS on_hand,
        COALESCE(SUM(CASE WHEN m.type IN ('reserve','release')
                          THEN m.qty ELSE 0 END), 0) AS reserved
      FROM variants v
      LEFT JOIN inventory_movements m ON m.variant_id = v.id
      GROUP BY v.id
    ''');

    // El ledger es la verdad y es append-only: nadie edita ni borra, ni admin.
    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS trg_movements_no_update
      BEFORE UPDATE ON inventory_movements
      BEGIN SELECT RAISE(ABORT, 'inventory_movements es append-only'); END
    ''');
    await _createNoDeleteTrigger();
  }

  Future<void> _createNoDeleteTrigger() => customStatement('''
      CREATE TRIGGER IF NOT EXISTS trg_movements_no_delete
      BEFORE DELETE ON inventory_movements
      BEGIN SELECT RAISE(ABORT, 'inventory_movements es append-only'); END
    ''');

  /// Corre [body] con el candado de borrado del ledger **abierto**, y lo vuelve
  /// a poner al terminar (pase lo que pase).
  ///
  /// Existe por un solo caso, y ninguno más: **eliminar un producto que nunca
  /// se vendió**. El dueño da de alta una gorra por error, con su existencia
  /// inicial, y quiere que desaparezca. Esa existencia inicial ya dejó un
  /// movimiento en el ledger, así que sin esta puerta el producto sería
  /// imborrable para siempre y solo se podría archivar — que es justo lo que el
  /// cliente reportó el 20 ago 2026.
  ///
  /// Lo que el ledger protege de verdad es el **dinero**: lo que se vendió, se
  /// devolvió y se cobró. Eso sigue intocable — quien llama tiene que haber
  /// verificado que el producto no tiene NI UNA línea de venta (ver
  /// [CatalogRepository.deleteProduct]). Una entrada o un ajuste de algo que
  /// nunca se vendió no cuadra ninguna caja ni aparece en ningún corte.
  ///
  /// Se llama **dentro de una transacción**: si el borrado falla a medias, el
  /// rollback deshace también el DROP y el candado vuelve solo.
  Future<void> withLedgerDeleteAllowed(Future<void> Function() body) async {
    await customStatement('DROP TRIGGER IF EXISTS trg_movements_no_delete');
    try {
      await body();
    } finally {
      await _createNoDeleteTrigger();
    }
  }

  // -------------------------------------------------------------------------
  // Perfiles
  // -------------------------------------------------------------------------
  Future<List<Profile>> allProfiles() => select(profiles).get();

  Future<List<Profile>> activeProfiles() =>
      (select(profiles)..where((t) => t.active.equals(true))).get();

  Future<int> insertProfile(ProfilesCompanion entry) =>
      into(profiles).insert(entry);

  Future<bool> updateProfile(Profile entry) => update(profiles).replace(entry);

  // -------------------------------------------------------------------------
  // Stock (derivado del ledger vía la vista variant_stock)
  // -------------------------------------------------------------------------
  Future<VariantStockData> stockFor(int variantId) async {
    final row = await customSelect(
      'SELECT variant_id, on_hand, reserved FROM variant_stock WHERE variant_id = ?',
      variables: [Variable.withInt(variantId)],
      readsFrom: {variants, inventoryMovements},
    ).getSingleOrNull();
    if (row == null) {
      return VariantStockData(variantId: variantId, onHand: 0, reserved: 0);
    }
    return VariantStockData(
      variantId: row.read<int>('variant_id'),
      onHand: row.read<int>('on_hand'),
      reserved: row.read<int>('reserved'),
    );
  }

  // -------------------------------------------------------------------------
  // Folios consecutivos con prefijo de dispositivo (T1-000123)
  // -------------------------------------------------------------------------
  Future<String> devicePrefix() async {
    final row = await (select(
      appSettings,
    )..where((t) => t.key.equals('device_prefix'))).getSingleOrNull();
    return row?.value ?? 'T1';
  }

  Future<String> nextFolio(String prefix) {
    return transaction(() async {
      final current = await (select(
        folioSequences,
      )..where((t) => t.prefix.equals(prefix))).getSingleOrNull();
      final next = (current?.lastValue ?? 0) + 1;
      await into(folioSequences).insertOnConflictUpdate(
        FolioSequencesCompanion.insert(prefix: prefix, lastValue: Value(next)),
      );
      return '$prefix-${next.toString().padLeft(6, '0')}';
    });
  }

  /// Archivo en tablet/PC, SQLite sobre WASM en el navegador. Ver `open_db.dart`.
  static QueryExecutor _open() => openDatabase();
}
