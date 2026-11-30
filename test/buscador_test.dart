import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pos_boutique/core/search_text.dart';
import 'package:pos_boutique/data/local/database.dart';
import 'package:pos_boutique/data/repositories/catalog_repository.dart';

/// El cliente reportó "el buscador no funciona" (30 nov 2026): en Vender el
/// campo "Escanea o busca" solo aceptaba códigos de barras exactos.
void main() {
  group('normalizeSearch / matchesSearch', () {
    test('ignora mayúsculas y acentos', () {
      expect(normalizeSearch('  Bolsó  NIÑO '), 'bolso nino');
      expect(matchesSearch('bolso', normalizeSearch('Bolsó grande')), isTrue);
      expect(matchesSearch('NIÑO', normalizeSearch('gorra nino')), isTrue);
    });

    test('todas las palabras, en cualquier orden y campo', () {
      final h = normalizeSearch('New Era 59Fifty Rojo Gorras NE-001');
      expect(matchesSearch('rojo new era', h), isTrue);
      expect(matchesSearch('ne-001', h), isTrue);
      expect(matchesSearch('azul new era', h), isFalse);
    });

    test('consulta vacía coincide con todo', () {
      expect(matchesSearch('   ', 'lo que sea'), isTrue);
    });
  });

  group('productSearchIndex', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    test('incluye marca, categoría, SKU, color y código de barras', () async {
      final catId = await db
          .into(db.categories)
          .insert(CategoriesCompanion.insert(name: 'Gorras'));
      final pid = await db.into(db.products).insert(ProductsCompanion.insert(
            name: 'Gorra 59Fifty',
            categoryId: catId,
            basePriceCents: 89900,
            brand: const Value('New Era'),
          ));
      final vid = await db.into(db.variants).insert(VariantsCompanion.insert(
            productId: pid,
            sku: 'NE-001',
            color: const Value('Rojo'),
          ));
      await db.into(db.barcodes).insert(BarcodesCompanion.insert(
            variantId: vid,
            code: '7501234567890',
            source: BarcodeSource.supplier,
          ));

      final index = await CatalogRepository(db).productSearchIndex();
      final h = index[pid]!;
      for (final q in ['new era', 'gorras', 'ne-001', 'rojo', '7501234567890']) {
        expect(matchesSearch(q, h), isTrue, reason: q);
      }
    });
  });
}
