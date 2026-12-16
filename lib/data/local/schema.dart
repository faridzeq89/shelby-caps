import 'package:drift/drift.dart';

// ===========================================================================
// Enums. `textEnum` guarda el NOMBRE del valor (no el índice): no reordenar ni
// renombrar sin migración.
// ===========================================================================

enum UserRole { admin, manager, cashier }

enum BarcodeSource { supplier, internal }

/// Tipos de movimiento del ledger de inventario.
/// `receipt/sale/returned/adjustment/count` afectan `on_hand`.
/// `reserve/release` afectan `reserved` (apartados), no `on_hand`.
enum MovementType {
  receipt,
  sale,
  returned,
  adjustment,
  reserve,
  release,
  count,
}

enum SaleStatus { completed, layaway, cancelled, returned, partialReturn }

enum PaymentMethod { cash, card, transfer, creditNote, giftCard }

enum LayawayStatus { active, completed, expired, cancelled }

/// Estado de una cotización. `open` = vigente; `converted` = ya se pasó a venta;
/// `cancelled` = descartada.
enum QuoteStatus { open, converted, cancelled }

enum CreditNoteStatus { active, redeemed, expired, cancelled }

enum CashSessionStatus { open, closed }

enum StockCountStatus { open, applied, cancelled }

enum CashMovementKind { deposit, withdrawal }

/// Movimiento del ledger de puntos de lealtad. `earn` gana (+), `redeem` canjea
/// (−), `adjust` corrección manual (con signo).
enum LoyaltyType { earn, redeem, adjust }

/// Movimientos de una tarjeta de regalo. `issue` = emisión/recarga (+),
/// `redeem` = canje en una venta (−), `adjust` = corrección manual.
enum GiftCardTxType { issue, redeem, adjust }

/// Qué se recibe para un servicio de limpieza (nota de servicio).
enum ServiceItemType { tenis, gorra, bolsa }

// ===========================================================================
// Operación / seguridad
// ===========================================================================

/// Usuarios del punto de venta. Login por PIN (ver [pinHash]/[pinSalt]).
class Profiles extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 60)();
  TextColumn get role => textEnum<UserRole>()();
  TextColumn get pinSalt => text()();
  TextColumn get pinHash => text()();
  BoolColumn get mustChangePin =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// Sucursales. Se incluye desde el día uno (una sola fila) para no migrar el
/// ledger después.
class Locations extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 60)();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
}

/// Contador de folios por prefijo de dispositivo (`T1-000123`).
class FolioSequences extends Table {
  TextColumn get prefix => text()();
  IntColumn get lastValue => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {prefix};
}

/// Configuración simple clave/valor (p. ej. prefijo del dispositivo).
class AppSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

// ===========================================================================
// Catálogo
// ===========================================================================

class Categories extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 60)();
  // Auto-referencia (jerarquía). Sin FK dura para evitar líos de orden.
  IntColumn get parentId => integer().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// Proveedor: quién surte la mercancía. Registro tipo directorio (nombre,
/// teléfono, contacto). Se puede ligar a productos para saber a quién recomprar.
class Suppliers extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 80)();
  TextColumn get phone => text().nullable()();
  TextColumn get contact => text().nullable()();
  TextColumn get notes => text().nullable()();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// Estilo/modelo padre. El precio y el impuesto viven aquí; la variante puede
/// sobrescribir el precio.
class Products extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 120)();
  IntColumn get categoryId => integer().references(Categories, #id)();
  // Proveedor que surte el producto (opcional). Sin FK dura para no complicar
  // el orden de creación/restauración.
  IntColumn get supplierId => integer().nullable()();
  TextColumn get brand => text().nullable()();
  TextColumn get description => text().nullable()();
  IntColumn get basePriceCents => integer()();
  // Precio de **mayoreo** del producto (un único precio, no escalones). Nulo =>
  // el producto no tiene mayoreo. Se activa por el TOTAL de piezas del carrito
  // (no por producto) al alcanzar el umbral global `wholesale_threshold` en
  // AppSettings. Siempre menor al menudeo; la captura lo valida.
  IntColumn get wholesalePriceCents => integer().nullable()();
  // Descuento de OFERTA por producto (menudeo). Nulo = sin oferta. `discountKind`
  // es 'percent' (discountValue = 1..100, porcentaje) o 'fixed' (discountValue =
  // centavos a descontar). Aplica sobre el precio de menudeo de cada variante;
  // el mayoreo va aparte y, cuando aplica, gana. El precio de oferta nunca baja
  // de 0.
  TextColumn get discountKind => text().nullable()();
  IntColumn get discountValue => integer().nullable()();
  // Servicio (limpieza, personalización): el precio se define DESPUÉS, en la
  // cotización (depende del estado de la prenda), y NO maneja inventario. Se
  // vende agregándolo → guardar cotización → poner precio → pasar a venta.
  BoolColumn get esServicio => boolean().withDefault(const Constant(false))();
  // IVA por producto en puntos base: 1600 = 16.00%.
  IntColumn get taxRateBps => integer().withDefault(const Constant(1600))();
  // Imagen del producto: ruta de archivo local (foto capturada/optimizada) o
  // clave de asset ('assets/...') para el catálogo de demo. Nulo => sin foto.
  TextColumn get imagePath => text().nullable()();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// Fotos adicionales del producto (**galería**). Una gorra se vende por cómo se
/// ve, y una sola foto no alcanza: frente, perfil, atrás y el detalle del
/// bordado son fotos distintas del mismo modelo.
///
/// La foto **principal** sigue viviendo en `products.imagePath` — así el POS,
/// los tickets y el catálogo no cambiaron ni una línea, y "elegir principal"
/// es intercambiar esa ruta con una de aquí. Esta tabla guarda solo el resto.
class ProductImages extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get productId =>
      integer().references(Products, #id, onDelete: KeyAction.cascade)();

  /// Ruta del archivo local optimizado, igual que `products.imagePath`.
  TextColumn get path => text()();

  /// Orden dentro de la galería (0 = primera después de la principal).
  IntColumn get position => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// Anuncios de la tienda en línea: la **portada** y los **banners** que rotan.
/// No son productos ni tienen precio; son solo imágenes que el dueño sube para
/// anunciar promociones, y por eso viven aparte del catálogo.
///
/// Portada y banner comparten tabla porque comparten todo lo demás (imagen,
/// orden, publicación); [isCover] distingue cuál es cuál. Solo se usa la
/// portada activa más reciente.
class StoreBanners extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Igual que las fotos de producto: ruta de archivo o data URL en web.
  TextColumn get path => text()();

  /// Texto para lectores de pantalla y para recordar de qué es el anuncio.
  TextColumn get caption => text().nullable()();

  /// A dónde lleva al tocarlo (opcional).
  TextColumn get link => text().nullable()();

  IntColumn get position => integer().withDefault(const Constant(0))();
  BoolColumn get isCover => boolean().withDefault(const Constant(false))();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

// El mayoreo ya no es una tabla de escalones por producto. Desde el esquema v18
// es UN precio por producto (`products.wholesale_price_cents`) que se activa por
// el TOTAL del carrito contra un umbral global (`app_settings.wholesale_threshold`).
// La antigua tabla `price_tiers` se eliminó en la migración v17→v18.

/// El SKU real: lo que se vende y se cuenta.
class Variants extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get productId => integer().references(Products, #id)();
  TextColumn get sku => text().unique()();
  TextColumn get size => text().nullable()();
  TextColumn get color => text().nullable()();
  // Atributos raros (material/temporada) como JSON.
  TextColumn get attributes => text().nullable()();
  // Nulo => hereda el precio del producto.
  IntColumn get priceCentsOverride => integer().nullable()();
  IntColumn get costCents => integer().withDefault(const Constant(0))();
  // Punto de reorden por variante. Nulo => usa el default global
  // (AppSettings `low_stock_default`). Alimenta las alertas de stock bajo.
  IntColumn get minStock => integer().nullable()();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// Un SKU puede tener varios códigos (UPC de proveedor + interno propio).
class Barcodes extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get variantId => integer().references(Variants, #id)();
  TextColumn get code => text().unique()();
  TextColumn get source => textEnum<BarcodeSource>()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

// ===========================================================================
// Inventario — ledger append-only (la verdad del stock)
// ===========================================================================

class InventoryMovements extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get variantId => integer().references(Variants, #id)();
  IntColumn get locationId => integer().references(Locations, #id)();
  IntColumn get qty => integer()(); // con signo
  TextColumn get type => textEnum<MovementType>()();
  TextColumn get referenceType => text().nullable()();
  TextColumn get referenceId => text().nullable()();
  TextColumn get reason => text().nullable()();
  IntColumn get userId => integer().nullable().references(Profiles, #id)();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

// ===========================================================================
// Venta
// ===========================================================================

class Sales extends Table {
  // UUID generado en el cliente (idempotencia).
  TextColumn get id => text()();
  TextColumn get folio => text().unique()();
  IntColumn get locationId => integer().references(Locations, #id)();
  IntColumn get cashierId => integer().references(Profiles, #id)();
  IntColumn get salespersonId =>
      integer().nullable().references(Profiles, #id)();
  IntColumn get customerId => integer().nullable().references(Customers, #id)();
  TextColumn get status => textEnum<SaleStatus>()();
  IntColumn get subtotalCents => integer()();
  IntColumn get discountCents => integer().withDefault(const Constant(0))();
  IntColumn get taxCents => integer()();
  IntColumn get totalCents => integer()();
  TextColumn get rfc => text().nullable()();
  TextColumn get notes => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get syncedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class SaleLines extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get saleId => text().references(Sales, #id)();
  IntColumn get variantId => integer().references(Variants, #id)();
  IntColumn get qty => integer()(); // negativo en devolución
  IntColumn get unitPriceCents => integer()();
  IntColumn get discountCents => integer().withDefault(const Constant(0))();
  IntColumn get taxCents => integer()();
  IntColumn get lineTotalCents => integer()();
  // Para devoluciones: apunta a la línea original.
  IntColumn get originalSaleLineId => integer().nullable()();
}

class Payments extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get saleId => text().references(Sales, #id)();
  TextColumn get method => textEnum<PaymentMethod>()();
  IntColumn get amountCents => integer()();
  TextColumn get reference => text().nullable()();
  IntColumn get cashierId => integer().references(Profiles, #id)();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// Cotización: un carrito guardado que todavía no se cobra. Se comparte en PDF
/// y luego se "pasa a venta". NO afecta inventario ni caja hasta convertirse.
class Quotes extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get folio => text().unique()();
  IntColumn get customerId => integer().nullable().references(Customers, #id)();
  TextColumn get status => textEnum<QuoteStatus>()();
  IntColumn get subtotalCents => integer()();
  IntColumn get totalCents => integer()();
  TextColumn get notes => text().nullable()();
  // La venta generada al convertir (Sales.id es UUID de texto). Sin FK dura:
  // es una referencia informativa, evita líos de orden al respaldar/restaurar.
  TextColumn get convertedSaleId => text().nullable()();
  DateTimeColumn get expiresAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

class QuoteLines extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get quoteId => integer().references(Quotes, #id)();
  IntColumn get variantId => integer().references(Variants, #id)();
  IntColumn get qty => integer()();
  IntColumn get unitPriceCents => integer()();
  IntColumn get lineDiscountCents => integer().withDefault(const Constant(0))();
  IntColumn get lineTotalCents => integer()();
}

/// Un apartado es una venta con `status='layaway'` + estos términos.
class LayawayTerms extends Table {
  TextColumn get saleId => text().references(Sales, #id)();
  IntColumn get depositRequiredCents => integer()();
  DateTimeColumn get dueDate => dateTime()();
  DateTimeColumn get expiresAt => dateTime()();
  TextColumn get status => textEnum<LayawayStatus>()();

  @override
  Set<Column> get primaryKey => {saleId};
}

/// Notas de crédito / saldo a favor (devoluciones, apartados vencidos).
class CreditNotes extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get customerId => integer().nullable().references(Customers, #id)();
  TextColumn get originSaleId => text().nullable().references(Sales, #id)();
  IntColumn get amountCents => integer()();
  IntColumn get balanceCents => integer()();
  DateTimeColumn get expiresAt => dateTime().nullable()();
  TextColumn get status => textEnum<CreditNoteStatus>()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

// ===========================================================================
// Gastos del negocio
// ===========================================================================

/// Gasto del negocio (renta, servicios, pago a proveedor, etc.). Es un registro
/// simple e independiente del corte de caja: sirve para el reporte de gastos y
/// la ganancia neta (ventas − gastos). La `category` es texto libre con
/// sugerencias en la UI.
class Expenses extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get category => text().withLength(min: 1, max: 40)();
  IntColumn get amountCents => integer()();
  TextColumn get note => text().nullable()();
  IntColumn get userId => integer().nullable().references(Profiles, #id)();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

// ===========================================================================
// Clientes y caja
// ===========================================================================

class Customers extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 120)();
  TextColumn get phone => text().nullable()();
  TextColumn get email => text().nullable()();
  TextColumn get notes => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

class CashSessions extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get locationId => integer().references(Locations, #id)();
  IntColumn get openingFloatCents => integer()();
  IntColumn get closingCountCents => integer().nullable()();
  IntColumn get expectedCents => integer().nullable()();
  IntColumn get varianceCents => integer().nullable()();
  IntColumn get openedBy => integer().references(Profiles, #id)();
  IntColumn get closedBy => integer().nullable().references(Profiles, #id)();
  DateTimeColumn get openedAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get closedAt => dateTime().nullable()();
  TextColumn get status => textEnum<CashSessionStatus>()();
}

/// Bitácora de acciones sensibles (cambios de precio, cancelaciones, etc.).
class AuditLog extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get userId => integer().nullable().references(Profiles, #id)();
  TextColumn get action => text()();
  TextColumn get entityType => text()();
  TextColumn get entityId => text().nullable()();
  TextColumn get detail => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

// ===========================================================================
// Conteo físico
// ===========================================================================

class StockCounts extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get locationId => integer().references(Locations, #id)();
  TextColumn get status => textEnum<StockCountStatus>()();
  IntColumn get createdBy => integer().references(Profiles, #id)();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get appliedAt => dateTime().nullable()();
}

class StockCountLines extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get countId => integer().references(StockCounts, #id)();
  IntColumn get variantId => integer().references(Variants, #id)();
  IntColumn get countedQty => integer()();
  IntColumn get systemQty => integer()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// Entradas y salidas de efectivo del cajón durante un turno (retiros,
/// depósitos), aparte de las ventas.
class CashMovements extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get sessionId => integer().references(CashSessions, #id)();
  TextColumn get kind => textEnum<CashMovementKind>()();
  IntColumn get amountCents => integer()();
  TextColumn get reason => text().nullable()();
  IntColumn get userId => integer().nullable().references(Profiles, #id)();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// Ledger de puntos de lealtad (append-only). El saldo de un cliente es la suma
/// de sus `points`. Ligado a la venta que los generó/canjeó cuando aplica.
class LoyaltyTransactions extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get customerId => integer().references(Customers, #id)();
  TextColumn get saleId => text().nullable().references(Sales, #id)();
  IntColumn get points => integer()(); // + gana, − canjea
  TextColumn get type => textEnum<LoyaltyType>()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// Tarjeta de regalo (saldo prepagado). El `code` lo genera la app y es único;
/// el saldo es la suma de sus `gift_card_transactions`.
class GiftCards extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get code => text().unique()();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  IntColumn get customerId => integer().nullable().references(Customers, #id)();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// Ledger append-only de la tarjeta de regalo. + emisión/recarga, − canje.
class GiftCardTransactions extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get cardId => integer().references(GiftCards, #id)();
  TextColumn get saleId => text().nullable().references(Sales, #id)();
  IntColumn get amountCents => integer()(); // + carga, − canje
  TextColumn get type => textEnum<GiftCardTxType>()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// Nota de un servicio de limpieza (tenis/gorra/bolsa): describe el trabajo que
/// se recibió y lo que se cotizó por él. El cobro pasa aparte, por una venta
/// directa (sin líneas) cuando el cliente recoge y paga.
/// `saleId` queda nulo mientras está pendiente; se llena al cobrar, y ahí la
/// nota se considera pagada (no hay una columna de estado que se pueda
/// desincronizar del cobro real).
class ServiceNotes extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get folio => text().unique()();
  TextColumn get customerName => text()();

  /// WhatsApp del cliente: es como se le avisa que su pieza está lista, así que
  /// en el mostrador se pide junto con el nombre.
  TextColumn get customerPhone => text().nullable()();
  TextColumn get brand => text().nullable()();

  /// Talla de la pieza (27, M, única…). Texto libre: los tenis, las gorras y los
  /// bolsos no miden con la misma regla.
  TextColumn get size => text().nullable()();
  TextColumn get color => text().nullable()();
  TextColumn get itemType => textEnum<ServiceItemType>()();

  /// Cuántas piezas se recibieron en esta nota (tres pares de tenis del mismo
  /// cliente son una sola nota). El precio es el del servicio completo, no por
  /// pieza: es lo que se le cotiza y lo que se cobra.
  IntColumn get qty => integer().withDefault(const Constant(1))();

  /// Precio cotizado del servicio, en centavos. **Nulo = por definir**: a veces
  /// la pieza se recibe y el precio se acuerda después de verla bien. No es el
  /// cobro: el cobro es la venta directa que llena [saleId]. Este número es lo
  /// que se le prometió al cliente, y por eso va impreso en su nota.
  IntColumn get priceCents => integer().nullable()();

  /// Notas adicionales del mostrador: en qué estado llegó la pieza ("mancha en
  /// la punta", "suela despegada", "sin agujetas"). Es lo que evita el pleito
  /// al entregar, así que también va impreso en la nota del cliente.
  TextColumn get notes => text().nullable()();

  /// Lista de piezas recibidas en la nota, como JSON: `[{"type","brand","size",
  /// "color","qty"}, ...]`. Una nota puede recibir varias piezas distintas (2
  /// tenis Nike + 1 gorra roja). Nulo/vacío = nota vieja de una sola pieza: se
  /// reconstruye desde las columnas del encabezado (itemType/brand/size/color/qty).
  /// El encabezado guarda la 1ª pieza y `qty` = total, para el resumen de la lista.
  TextColumn get itemsJson => text().nullable()();

  /// Fecha prometida de entrega de las piezas (solo el día). Nulo = sin fecha.
  /// Va impresa en la nota, como en el ticket de referencia del cliente.
  DateTimeColumn get deliveryDate => dateTime().nullable()();

  /// Descuento sobre el total cotizado, en centavos (el cajero lo escribe en
  /// pesos o en %, se guarda en pesos). Lo que se cobra es total − descuento.
  IntColumn get discountCents => integer().withDefault(const Constant(0))();

  /// Cancelada: cuándo y por qué. Nula = vigente. Una nota cancelada no se
  /// borra (el folio es el papel del cliente); solo deja de estar pendiente.
  DateTimeColumn get cancelledAt => dateTime().nullable()();
  TextColumn get cancelReason => text().nullable()();
  TextColumn get saleId => text().nullable().references(Sales, #id)();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// Cada dinero recibido por una nota de servicio: el anticipo al dejar la
/// pieza, los abonos y el pago final. Cada uno es una venta directa (entra al
/// corte de caja el día que se recibe) y aquí queda ligada a su nota, para
/// saber cuánto se ha pagado y cuánto resta. La nota se da por pagada cuando
/// el pago final llena `service_notes.sale_id`.
class ServiceNotePayments extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get noteId => integer().references(ServiceNotes, #id)();
  TextColumn get saleId => text().references(Sales, #id)();
  IntColumn get amountCents => integer()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}
