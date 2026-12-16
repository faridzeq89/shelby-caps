# Shelby Caps — CLAUDE.md

Memoria del proyecto entre sesiones. **Actualizar al cerrar cada fase.**

## Aislamiento (no negociable)
Este proyecto es un **fork independiente del POS Boutique**, separado el 11 ago 2026.

- Repo propio: `faridzeq89/shelby-caps`. **Nunca** hacer push a `faridzeq89/POS-Boutique`
  ni traer commits de allá; ese repo atiende a otro cliente y ya está en producción.
- `applicationId` propio: **`com.shelbycaps.pos`** (el del POS Boutique es
  `com.boutique.pos_boutique`). Así ambas apps conviven en la misma tablet sin
  reemplazarse ni compartir base de datos. No volver a igualarlos.
- Proyecto de Supabase propio: **`shelbys`**. No apuntar al de la boutique.
- El paquete Dart sigue llamándose `pos_boutique` a propósito: renombrarlo obligaría a
  reescribir todos los imports sin ganar nada. La identidad la dan applicationId y marca.
- Origen: rama `feat/pos-nuevo-cliente` de POS-Boutique, 13 commits (hasta `35e00e0`).

## Qué es
Punto de venta para **Shelby Caps** (gorras), en tablet Android y también en PC
(Windows). Venta directa por mostrador con escaneo de código de barras, variantes,
inventario por SKU, apartados, devoluciones/cambios, corte de caja, **mayoreo por
cantidad**, gastos, cotizaciones, proveedores, **servicios** (precio a definir en la
cotización) y **catálogo público web** con anuncios administrables, publicado a Supabase.
Hereda del POS Boutique toda la base de retail.

## Stack (decidido)
- **Flutter** (app Android nativa) + **Drift/SQLite local** como fuente de verdad.
- **Local-first**: la tablet opera sin internet; la nube es respaldo, no dependencia.
- **Supabase** como respaldo/sincronización en la nube (dos proyectos: `dev` y `prod`).
- Impresión de ticket **ESC/POS** reutilizando lo probado en el POS Maraco (restaurante).
- Autenticación **por PIN + roles** (admin / manager / cashier). Email/password solo admin
  para el login de respaldo en la nube. El PIN al arrancar se puede saltar con el
  **acceso directo** (Ajustes → Acceso); el login sigue existiendo, ver abajo.
- Proyecto Flutter: package `pos_boutique`, applicationId **`com.boutique.pos_boutique`**,
  solo plataforma Android. Estado con `provider`, base local con `drift`.

> Nota de arquitectura vs. el documento original: el doc apuntaba a React PWA + Supabase
> (verdad en la nube, offline como fase difícil al final). Aquí es al revés: Flutter es
> offline por diseño, la Fase 8 es "sincronización a la nube", y la seguridad la impone
> la app (roles/PIN), no la RLS de Postgres (esa solo protege el espejo de respaldo).

## Sistema visual (no negociable)
**Blanco y negro**, con verde, rojo y azul solo como señal (cobrado/listo · falta/
vencido/borrar · nuevo/información). Lo eligió el cliente con el modelo A (dic 2026);
ya **no** se elige color. El dueño solo decide la **Apariencia** (Más → Este aparato →
Apariencia): Claro, Oscuro o Igual que el teléfono (de fábrica). Vive en cuatro
archivos y en ningún otro lado:

- `core/palette.dart` — dos paletas fijas, `Palette.light` y `Palette.dark` (campo
  `isDark`, no `dark`: choca con el static). Tokens medidos con WCAG; el rojo claro es
  `#B91C1C` y no `#DC2626` porque éste no llega a 4.5:1 sobre el fondo `#F4F4F5`.
- `core/theme.dart` — `buildAppTheme(Palette p)`. `MaterialApp` recibe `theme` y
  `darkTheme`; el `builder` copia la paleta **efectiva** a `AppColors`. `ColorScheme`
  armado a mano (sin `fromSeed`, que mete tintes de color). **No pongas `border:` propio
  en un `InputDecoration`**: pisa el redondeo del tema.
- `core/ui_kit.dart` — lo que Material no da: `AppColors` (con `info` y `raised`),
  `AppRadii`, `money()`, `SurfaceCard`, `SectionHeader`, `StatusPill`,
  `StatBlock`/`StatCard`, `QuickTile`, `SearchField`, `FilterChipsRow`, `EmptyState`,
  `AppBarTitle`, `ActionRow`/`ActionGroup` (renglones de opciones de Más y Pedidos),
  `InverseCard` (tarjeta destacada: negra en claro, `raised` en oscuro).
- `services/palette_settings.dart` — guarda **solo** `theme_mode` (`light|dark|system`).
  Si falta, respeta el `theme_dark` viejo. `theme_seed`/`theme_dark` **no se borran**:
  el respaldo `respaldo-2026-12-11-antes-rediseno-a` los sigue leyendo.

Reglas: ninguna pantalla define colores, radios ni formatea dinero a mano. Si algo
no se puede armar con los primitivos, **se agrega al kit**, no se copia en la
pantalla. Las listas vacías usan `EmptyState`, nunca `Center(child: Text(...))`.

**`AppColors` es mutable** (cambia con la apariencia), así que sus valores **no son
`const`**: `const Icon(..., color: AppColors.accent)` no compila. Se escribe sin `const`.
`test/paleta_test.dart` mide el contraste de las dos paletas (texto, señales, botones,
iconos) y la carga/guardado de la apariencia.

## Convenciones (no negociables)
- **Dinero en centavos enteros** (`*_cents INTEGER`). Nunca `double`/`float`.
- **Cantidades de inventario en enteros con signo** en un **ledger append-only**
  (`inventory_movements`), NUNCA una columna `stock` editable. El stock es una consulta.
- `inventory_movements` **no se actualiza ni se borra** — ni admin. Es un libro mayor.
- **UUID de venta generado en el cliente** (idempotencia: un reintento no duplica).
- **Folios con prefijo de dispositivo** (`T1-000123`) para no colisionar entre tablets.
- Nombres de tablas/columnas en **inglés, snake_case**. Enums explícitos.
- IVA **incluido** en el precio; se desglosa hacia atrás. `tax_rate` **por producto**.
- Redondeo de IVA **a nivel ticket** (desglosar una vez), no por línea.
- Zona horaria **America/Mexico_City**; el "día de operación" lo define el corte de caja.
- Toda migración de esquema en archivos versionados. Si no está en el repo, no existe.
- **Commit + tag al cerrar cada fase** (`fase-3-catalogo`).
- **Una fase por sesión.** No empezar la siguiente en la misma sesión que se cerró una.

## Estado de fases
- [x] **Fase 0 — Decisiones** (este documento + `docs/decisiones.md`). Cerrada 2026-07-25,
      sin decisiones abiertas (los 5 puntos de negocio ya confirmados).
- [x] **Fase 1 — Fundación**. Cerrada 2026-07-25. Flutter (Android) + Drift + login por PIN
      con roles + gating de admin + layout tablet. 3 pruebas verdes, `flutter analyze` limpio.
      Admin inicial: PIN **1234**, obliga a cambiarlo al primer login. Pendiente de Fase 1 que
      se movió: el respaldo/login Supabase se hará junto con la Fase 8 (sincronización nube).
- [x] **Fase 2 — Esquema, seguridad de app y semillas**. Cerrada 2026-07-25. Esquema
      completo en Drift (schemaVersion 2): catálogo, ledger `inventory_movements` append-only,
      ventas/pagos/apartados/notas de crédito, clientes, caja, auditoría, conteos, folios.
      Vista `variant_stock` (on_hand/reserved/available) + triggers de inmutabilidad del ledger.
      Seguridad por rol en repos (`Permissions`, `CatalogRepository`, `InventoryRepository`).
      Semilla de ~12 productos con matriz talla×color, códigos `MB`, costos y stock inicial.
      9 pruebas verdes. Sin APK (fase sin UI nueva). RLS de Supabase pendiente para Fase 8.
- [~] **Fase 3 — Catálogo admin**. Núcleo cerrado 2026-07-25 (con APK). CRUD de categorías/
      productos, **generador de matriz de variantes** (talla×color con códigos `MB` y stock
      inicial), alta de código de proveedor, **resolución por escaneo** (código→variante),
      edición de precios/costos con auditoría, **etiquetas PDF (Code128) + generación ZPL**.
      14 pruebas verdes; migración v1→v2 verificada. **Importación CSV/Excel RESUELTA**
      (backlog 2026-07-26, ver abajo). Pendiente: envío real a etiquetadora ZPL (depende de hardware).
- [x] **Fase 4 — Venta camino feliz**. Cerrada 2026-07-25 (con APK). `SalesRepository.checkout`:
      venta + líneas + pago + movimientos `sale` (stock −qty) en UNA transacción; folio con
      prefijo de dispositivo; IVA desglosado por línea. UI `lib/features/sales/`: pantalla de
      venta (campo escaneo/búsqueda HID, carrito con +/−, totales), cobro en efectivo con cambio
      y atajos, ticket de regalo (sin precios), ticket PDF (rollo 80mm). Venta se guarda ANTES
      de imprimir (si falla la impresión, la venta persiste). Botón "Vender" en home para todos.
      19 pruebas verdes. ESC/POS térmico real pendiente de hardware (como el ZPL).
- [~] **Fase 5 — Pagos múltiples, descuentos y corte de caja**. Núcleo cerrado 2026-07-25
      (con APK). Esquema v3: tabla `cash_movements`. `checkout` acepta **pagos divididos**
      (efectivo/tarjeta/transferencia) y **descuento por venta** (reparto proporcional, IVA por
      línea, auditado); autorización por **PIN de gerente** sobre 15%. `cancelSale` (gerente/
      admin): no borra, marca `cancelled`, devuelve stock (`returned`) y audita. `CashSessionRepository`
      + pantalla **Corte de caja**: abrir con fondo, retiros/depósitos, resumen en vivo, ventas del
      turno con cancelación, cierre con arqueo (esperado vs contado + diferencia). Migración v2→v3
      probada. 24 pruebas verdes. **Descuento por línea individual RESUELTO** (backlog 2026-07-26).
- [x] **Fase 6 — Devoluciones y cambios**. Cerrada 2026-07-25 (con APK). `ReturnsRepository`:
      buscar venta por folio, `returnableLines` (valida lo ya devuelto), `processReturn`
      (reembolso efectivo con autorización de gerente, o nota de crédito; movimientos `returned`;
      pieza dañada = returned + adjustment que la saca de stock vendible), `processExchange`
      (devolución + venta nueva en UNA transacción; el crédito de lo devuelto se aplica y se
      cobra/acredita la diferencia). Selector de variante extraído a `variant_picker.dart`
      (compartido venta/cambio). Pantalla Devoluciones desde la barra de Venta. 29 pruebas verdes.
- [x] **Fase 7 — Apartados**. Cerrada 2026-07-25 (con APK). `LayawayRepository`: cliente mínimo,
      `createLayaway` (venta status layaway, anticipo 30% mínimo, reserva con movimientos `reserve`
      — la pieza sigue en on_hand pero no disponible), `addPayment` (abonos), `settle` (release+sale,
      status completed, ticket con todos los pagos), `expireOverdue` (libera reservas, lo pagado →
      nota de crédito, terms expired). Pantalla Apartados (lista con por vencer/vencido, nuevo
      apartado, detalle con abonos/liquidar/reimprimir) desde la barra de Venta. Vencimiento: manual
      con "Procesar vencidos" (no hay cron local). Comprobante PDF. 32 pruebas verdes.
- [~] **Fase 8 — Respaldo en la nube (Supabase)**. Código cerrado 2026-07-25 (con APK).
      Respaldo del archivo completo de la base (VACUUM INTO) a Supabase Storage bucket `backups`,
      ruta fija `boutique.sqlite` (single-tenant → restaurar en tablet nueva). `CloudBackupService`
      (estado idle/syncing/ok/error, tras cada venta + periódico 15 min + manual, restaurar).
      Pantalla Admin → Respaldo en la nube. Config en `.env` (gitignored) DEV/PROD, `flutter_dotenv`
      + `supabase_flutter`. **FALTA que el dueño corra `supabase/migrations/0001_backups.sql` en
      cada proyecto** (bucket + políticas anon) — ver `docs/supabase-setup.md`. Verificación
      end-to-end en dispositivo (no testeable desde CI). **Reporte de reconciliación RESUELTO**
      (backlog 2026-07-26).
- [x] **Fase 9 — Inventario operativo**. Cerrada 2026-07-25 (con APK). Esquema v4:
      `variants.min_stock` (punto de reorden por variante) + migración v3→v4 idempotente
      (`_addMinStockIfMissing`). `InventoryRepository` ampliado: `receiveBatch` (movimientos
      `receipt`, opción de actualizar costo), `adjust` (movimiento `adjustment` con motivo
      obligatorio — merma/dañado/robo/corrección — gerente/admin o PIN de gerente), conteo
      físico sobre `stock_counts`/`stock_count_lines` (crear/capturar/ver diferencias/aplicar
      en lote como movimientos `count`/cancelar), y stock bajo (`lowStockVariants`/`lowStockCount`
      usando disponible = on_hand − reservado; default global en `app_settings.low_stock_default`).
      UI en `lib/features/inventory/`: hub + recepción + ajuste + conteo + stock bajo; enganchada
      desde la barra de Venta (campana con badge + icono de inventario) y tarjeta en Admin. Todo
      respeta el ledger append-only y audita. 40 pruebas verdes (9 nuevas: 8 de inventario +
      migración v4). **Traspasos entre ubicaciones diferidos** hasta que exista 2ª sucursal.
- [x] **Fase 10 — Reportes**. Cerrada 2026-07-25 (con APK). `ReportsRepository` (solo lectura,
      SQL de agregación sobre ventas/ledger): `periodSummary` (con comparativo vs periodo anterior),
      `variantSales` (top y desglose talla/color), `marginByProduct` (último costo), `deadStock`
      (existencia sin venta en N días), `cashierVariances` (arqueos), `returnRates`, `salesBySalesperson`
      (cae al cajero si no hay vendedor). UI `lib/features/reports/`: `reports_screen` (selector de
      periodo Hoy/7/30/60, tarjeta de resumen, detalle por reporte en DataTable) + `report_export`
      (CSV con BOM UTF-8, compartido vía `Printing.sharePdf`). Enlazado desde Admin. 43 pruebas verdes
      (3 nuevas). Sin cambio de esquema (no requiere build_runner).
- [~] **Fase 11 — Producción**. Documentación y config sin secretos preparadas 2026-07-25.
      Pendiente del dueño: DSN de Sentry (requiere sus credenciales; ver `docs/produccion.md`).
      La firma release quedó operativa en la Fase 12 (keystore en `android/boutique-release.jks`;
      se corrigió la ruta de `storeFile` en `build.gradle.kts` para resolver contra `android/`).
- [x] **Fase 12 — Rediseño visual + cámara + catálogo de prueba**. Cerrada 2026-07-26 (con APK
      release firmado, 81.8 MB). Esquema **v5**: `products.image_path` (ruta local de la foto
      optimizada o clave de asset `assets/...`) + migración v4→v5 idempotente (`_addImagePathIfMissing`,
      `onUpgrade` refactorizado a pasos aditivos). **ImageService** (`lib/services/image_service.dart`):
      optimiza fotos a JPEG ≤1000px calidad 82 (~30-50 KB), guarda en `product_images/`, borra;
      helper `productImageProvider` (AssetImage vs FileImage). **Cámara escáner** (`mobile_scanner`,
      `lib/features/scan/scanner_screen.dart`, on-device/offline) en venta y en el selector de
      inventario (recepción/ajuste/conteo). **Captura de foto** en el editor de producto (tomar con
      cámara o galería vía `image_picker`, miniatura + quitar; permiso CAMERA en el manifest, no
      obligatorio). **Rediseño responsivo de venta** (`sale_screen.dart` con `LayoutBuilder`): tablet
      ancha = dos paneles (carrito 40% + vitrina 60%); cel/angosto = vitrina full + barra de carrito
      inferior con bottom sheet. Vitrina = `GridView.builder` de mosaicos con foto (miniatura en
      memoria vía `ResizeImage`), pestañas de categoría, botón de cámara. **Catálogo de prueba**
      (`lib/data/demo_seed.dart` + Admin→"Cargar catálogo de prueba"): 100 productos con variantes
      talla×color, stock e imágenes (24 fotos libres reutilizadas en `assets/demo/`, ~788 KB;
      genéricas para demo, el dueño pone las reales con la captura). **Optimización**: rejilla
      perezosa, miniaturas en memoria, índices `idx_products_category`/`idx_products_name`, búsqueda
      con debounce 250 ms. 67 pruebas verdes (7 nuevas: migración v5, ImageService ×4, demo seed ×2),
      analyze limpio. Dispositivo objetivo: Xiaomi Poco X7. **Pendiente hardware** (sin cambio):
      ESC/POS térmico, ZPL físico. Las fotos del demo son de relleno; el dueño las reemplaza.

- [x] **Fase 13 — Restauración segura del respaldo**. Cerrada 2026-07-26 (con APK). Previene la
      pérdida de datos al cambiar de tablet. `CloudBackupService`: bandera `backup_claimed` en
      `app_settings`; **guardia** — `backupNow` NO sube si la tablet no está reclamada (una tablet
      nueva/vacía ya no puede sobrescribir el respaldo bueno de la nube). `autoClaimIfHasData` (en
      `main`, antes de `startPeriodic`) reclama solo si la base ya tiene ventas → installs existentes
      siguen respaldando sin fricción; una tablet nueva queda sin reclamar hasta que el usuario
      decida. `markClaimed` explícito. **Historial versionado**: además de `boutique.sqlite` (latest),
      copias con fecha en `history/` espaciadas (cada 6 h, poda a 10) — best-effort, nunca rompe el
      respaldo principal. UI Admin→Respaldo: aviso de "tablet nueva", botón "Empezar a respaldar esta
      tablet"; "Respaldar ahora" solo cuando está reclamada; restaurar ya trae la bandera. 72 pruebas
      verdes (5 nuevas de claim/guardia). **Pendiente/diferido:** el "login de negocio" (Supabase Auth)
      quedó fuera — en single-tenant la guardia cubre el riesgo sin login; se retoma si se hace
      multi-tienda (requiere que el dueño active email auth en Supabase). Sigue pendiente del dueño el
      SQL de Supabase de la Fase 8 para que el respaldo en la nube opere en el dispositivo.

- [x] **Fase 14 — Clientes (CRM ligero)**. Cerrada 2026-07-26 (con APK). **Sin cambio de esquema**:
      usa `customers` y `sales.customerId` que ya existían (checkout ya aceptaba `customerId`).
      `CustomerRepository`: crear/editar/buscar (nombre o teléfono), `history` (ventas del cliente),
      `stats` (compras, gasto de por vida, última visita; cuenta estados completed/returned/
      partialReturn). UI `lib/features/customers/`: `CustomersScreen` (lista con búsqueda + alta),
      `CustomerDetailScreen` (datos + tarjetas de totales + historial), editor (alta/edición) y
      `pickCustomer` (selector para la venta: buscar/elegir/crear al vuelo). En `sale_screen`: botón
      de cliente en la barra + chip visible + se pasa `customerId` al cobro y se limpia tras la venta.
      Enlazado en Admin→Clientes. 77 pruebas verdes (5 nuevas de clientes). Base para lealtad/gift
      cards (Fases 15-16).

- [x] **Fase 15 — Lealtad (puntos)**. Cerrada 2026-07-26 (con APK). Una sesión previa la dejó a
      medias (se quedó sin uso): `sale_screen` usaba `availablePoints`/`redeemPoints` que el
      `_PaymentSheet` no definía → **el proyecto NO compilaba**; se completó. `LoyaltyRepository`
      sobre ledger append-only `loyalty_transactions` (earn/redeem/adjust): `balance`, `history`,
      `config` (reglas en `app_settings`: `loyalty_earn_per_peso` default 1, `loyalty_redeem_cents_per_point`
      default 10), `setConfig`, `adjust`. `checkout` **gana** puntos (net×earnPerPeso/100) y **canjea**
      (`redeemPoints` como descuento extra = pts×redeemCentsPerPoint; valida saldo y exige cliente);
      `CheckoutResult` trae `earnedPoints`/`redeemedPoints`. UI: `_PaymentSheet` permite **elegir/cambiar
      cliente en el cobro** (arreglo pedido) y **canjear puntos** (botón máx/quitar); Admin→**Programa de
      puntos** (`loyalty_config_screen`) edita reglas; ficha de cliente muestra saldo/valor/historial y
      **ajuste manual** (regalo/corrección, gerente/admin). **Fix aparte:** la vitrina de venta recarga al
      volver a la pestaña Vender (`GlobalKey<SaleScreenState>` + `reloadCatalog`), sin perder el carrito →
      ya no hay que reiniciar tras "Cargar catálogo de prueba". 83 pruebas verdes (6 nuevas de lealtad).
      Base para gift cards (Fase 16). Sin cambio de esquema (las tablas de lealtad ya existían).

- [x] **Fase 16 — Tarjetas de regalo (gift cards)**. Cerrada 2026-07-26 (con APK). Esquema **v7**
      (migración aditiva v6→v7): tablas `gift_cards` (código único generado por la app, `GR`+12 díg.)
      y ledger append-only `gift_card_transactions` (issue/redeem/adjust, monto con signo). Enum
      `GiftCardTxType` + `PaymentMethod.giftCard`. `GiftCardRepository`: `issue` (no abre transacción
      propia, participa en la del que llama), `balance`, `findByCode`, `history`, `redeem` (valida
      saldo), `adjust`. `SalesRepository.sellGiftCard`: emite la tarjeta **y** crea una venta sin
      líneas con el pago → el dinero entra al **corte de caja** (folio + ticket). `checkout` acepta
      `PaymentInput(giftCard, monto, giftCardId)` y **debita** la tarjeta en la misma transacción
      (rollback si falta saldo). UI `lib/features/sales/gift_cards_screen.dart` (vender + consultar
      saldo/historial), enlazada en la barra de Venta; en el `_PaymentSheet` botón **"Pagar con
      tarjeta de regalo"** (teclea código → aplica saldo). Corte de caja clasifica giftCard como
      "otros" (no efectivo del cajón). 90 pruebas verdes (7 nuevas: gift card ×6 + migración v7).
      **Nota contable:** por simplicidad la emisión cuenta como venta del periodo; el canje es pago
      no-efectivo (aceptable para boutique v1). Siguiente base: lealtad+gift cards ya cubren fidelización.

## Backlog resuelto (2026-07-26, post-fases, en `main`)
Cuatro pendientes acumulados, cada uno con tests y commit propio. 60 pruebas verdes.
- **Gestión de usuarios** (`UserRepository` + Admin→Usuarios): crear cajeros/gerentes con PIN
  (4-6 díg., `mustChangePin`, sin PIN duplicado), activar/desactivar (no al último admin ni a
  sí mismo), reset de PIN. Solo admin, auditado. Desbloquea probar roles reales.
- **Descuento por línea** (Fase 5): `CheckoutLine.lineDiscountCents` se aplica antes del reparto
  del descuento por venta; botón en el carrito con autorización de gerente sobre 15%.
- **Importación CSV/Excel** (Fase 3, hueco #12): `ImportRepository` pega CSV/TSV (Excel),
  crea categorías/productos/variantes con costo, stock inicial `receipt`, código proveedor o
  interno MB; idempotente por SKU. Pantalla Catálogo→Importar con revisión previa.
- **Reconciliación** (Fase 8): `ReconciliationRepository` + Admin→Reconciliación: stock negativo,
  sobre-reservado, pagos que no cuadran (folios duplicados no aplica: `folio` es UNIQUE).

## Mejoras post-Fase 16 (2026-07-26, en `main`, sin cambio de esquema)
Todo con tests/analyze verdes (94 pruebas) y APK.
- **Reportes ampliados** (`ReportsRepository` + `reports_screen`): **Menos vendidos**
  (`variantSales(ascending: true)`), y **Recomendaciones** accionables
  (`recommendations()`: reglas sobre ventas de 30 días + existencia → Reabastecer si vende ≥3 y
  queda poco; Poner en oferta si tiene stock y sin venta 45+ días/nunca; Considerar descuento si
  sobre-stock ≥10 con venta lenta). 4 tests nuevos.
- **Rediseño de UI "premium"** (a pedido del dueño): `lib/core/theme.dart` reescrito — base blanca,
  tarjetas con borde gris + drop shadow, inputs blancos, **botones morados** de alto contraste,
  diálogos/menús/bottomSheets/popups redondeados con sombra. Estiliza TODA la app.
- **Componente reutilizable** `lib/core/dashboard_tile.dart` (`DashboardTile` + `DashboardGrid`,
  a prueba de overflow con `Flexible`): Admin, Inventario y Reportes ahora son **paneles en rejilla**.
- **Filtros**: Catálogo (buscador + chips de categoría, y **rejilla con fotos** vía
  `productImageProvider`); Usuarios (buscador + chips por rol, avatar/chips de color por rol/estado).
  Clientes y Usuarios con filas en tarjetas. La pantalla de **Vender NO se tocó** (ya gustaba).

## Rediseño de acceso + marca (2026-07-26, en `main`)
- **Nombre real del negocio: "Montana Boutique"** — consistente en toda la app: título de la
  app (`app.dart`), label de Android, pantalla de login, **tickets** (`ticket_service.dart`) y
  **comprobante de apartado** (`layaway_receipt.dart`). Ya no queda ningún "POS Boutique".
- **Ícono de la app**: `assets/icono-app.png` + adaptativo (`icono-foreground.png`, fondo
  `#7a1f5c`) vía `flutter_launcher_icons` (regenerar con `dart run flutter_launcher_icons`).
- **Pantalla de acceso rediseñada** (`pin_login_screen.dart`): logo con esquinas redondeadas +
  sombra, nombre de marca.
- **Teclado PIN** (`pin_pad.dart`): responde al TOCAR (onTapDown, no pierde toques rápidos) con
  **vibración** (HapticFeedback), puntos animados, tecla de avance resaltada, `PinPad` acepta
  `logo` opcional. Tests de Fase 1 actualizados al nuevo diseño. 94 pruebas verdes.

## Ajustes de UI/rendimiento (2026-07-26, en `main`)
- **Juzgar rendimiento SIEMPRE en APK `release`, no `debug`.** El debug corre 3-10× más lento;
  el "lag del teclado" y los tirones eran del build debug. En release todo va fluido (confirmado
  por el dueño). El release está firmado (Fase 12): `flutter build apk --release`.
- **Bug corregido:** Cancelar en "Nuevo cliente" hacía `pop(false)` sobre `showDialog<int>` →
  reventaba por tipo y no cerraba (el dueño creaba clientes al no poder salir). Ahora `pop()`.
  Regla: no pases un tipo distinto al de `showDialog<T>` en `Navigator.pop`.
- **Perf de reportes/inventario:** índice `idx_sale_lines_variant` (esquema **v8**); `recommendations`
  y `deadStock` reescritos con CTE `sales_agg` (agrega ventas por variante 1 vez, en vez de
  subconsultas correlacionadas por cada variante) + topes (80/200). `activeLayaways` sin N+1.
- **Responsivo:** barra de Venta colapsa acciones en menú "⋮" en teléfono (<600px); diálogos con
  `SingleChildScrollView` (no overflow con teclado); `AppDropdown` reutilizable (borde redondeado).
- Estas mejoras NO tienen tag de fase (son post-Fase 16); viven en `main`. 94 pruebas verdes.

## Catálogo: archivar/borrar + Admin→Impresoras + semilla vacía (2026-07-29, en `main`)
Sin cambio de esquema. `flutter analyze` limpio, **92 pruebas verdes** (bajó de 94: se
eliminaron los 2 tests del catálogo demo).
- **Archivar/borrar productos** (`CatalogRepository`): `setProductActive` (archiva/reactiva
  producto + sus variantes, auditado); `productHasSales`/`productHasMovements`/`canDeleteProduct`;
  `deleteProduct` = **borrado real SOLO si no tiene ventas ni movimientos**. Si hay historial
  lanza y se archiva (el ledger es append-only inmutable, no se puede borrar de verdad).
- **Editor de producto**: menú Archivar/Reactivar/Eliminar + distintivo **ARCHIVADO**; cuando
  no se puede borrar (tiene historial) ofrece archivar.
- **Admin→Impresoras** (`printers_screen.dart`, nueva): ancho de papel, listar/elegir impresora,
  **imprimir prueba**, switch de cajón de dinero. (Es la pantalla para probar el hardware ESC/POS
  pendiente.) Se quita el botón "Cargar catálogo de prueba" de Admin.
- **Semilla**: deja de sembrar los ~12 productos por defecto (solo crea sucursal + prefijo de
  dispositivo). Se **elimina `demo_seed.dart`** (los 100 productos demo) y su test → el catálogo
  **arranca vacío**; el dueño carga inventario real (o importa CSV/Excel).

## Personalización del ticket + Admin→Impresoras & Tickets (2026-07-29, en `main`)
Sin cambio de esquema (usa `app_settings`). `flutter analyze` limpio, **92 pruebas verdes**, APK.
- **`TicketConfig`** (en `ticket_service.dart`): título, subtítulo, leyenda final y **QR**, con
  `TicketConfig.load(db)` que lee de `app_settings` (claves `ticket_title`/`ticket_subheading`/
  `ticket_footer`/`ticket_qr`) y cae a los valores por defecto si faltan (retrocompatible). Se quitó
  `businessName` de `TicketData` (la marca ahora vive en `TicketConfig`).
- **`TicketService.buildPdf(data, {config})`**: el encabezado usa `config.title`; imprime el
  subtítulo y la leyenda final si no están vacíos; y dibuja el **QR** con `pw.BarcodeWidget`
  (`pw.Barcode.qrCode()`, sin dependencia nueva) cuando `qrData` tiene contenido.
- **Call sites** cargan la config y la pasan: venta (`sale_screen`, vía `_db`), liquidación de
  apartado y **comprobante de apartado** (`layaways_screen` → `layaway_receipt.dart` ahora recibe
  `TicketConfig`: usa título + subtítulo + QR; conserva "COMPROBANTE DE APARTADO" y "Conserve este
  comprobante" propios del documento). Ambos comprobantes de apartado (crear + reimprimir) pasan la
  config. Ya no queda "Montana Boutique" fijo en tickets ni comprobantes.
- **Admin renombrada a "Impresoras & Tickets"** (`printers_screen.dart` + tarjeta en `admin_screen`):
  nueva sección **Personalización del ticket** (4 campos, se guardan solos onChanged) + botón
  **Vista previa** que arma un ticket de ejemplo con la config actual. La prueba de impresión usa
  el título configurado.

## Opciones de hardware como dropdowns en Impresoras & Tickets (2026-07-29, en `main`)
Sin cambio de esquema (`app_settings`). `flutter analyze` limpio, **92 pruebas verdes**, APK.
Preparado para la futura integración ESC/POS por Bluetooth: la pantalla ya deja **elegir** con
dropdowns (`AppDropdown`), con default en lo recomendado pero cambiable:
- **Ancho de papel** (`printer_paper_mm`): 58 / **80 (default)**.
- **Impresora predeterminada** (`printer_name`): dropdown "Ninguna (elegir al imprimir)" + las
  detectadas por `Printing.listPrinters()` + la guardada aunque no esté conectada (helper
  `_printerItems()`; el nombre vacío se normaliza a null al cargar para no romper el dropdown).
  Botón de recargar al lado. *(La lista de dispositivos Bluetooth emparejados real llega con la
  integración ESC/POS directa; hoy lista impresoras del sistema.)*
- **Pin de apertura del cajón** (`printer_drawer_pin`): **Estándar pin 2 (default)** / Alternativo
  pin 5. Nota en UI: la Qian usa pin 2; si el cajón no abre, probar pin 5. Aplica con ESC/POS directo.
- **Nota de arquitectura**: la impresión NO está atada a un modelo. Hoy imprime PDF al sistema (sirve
  con cualquier impresora que Android reconozca); la integración ESC/POS directa servirá para
  cualquier térmica **ESC/POS + Bluetooth** (la Qian QOP-T80BL-RI es solo el modelo de prueba).

## Fix inventario: selector con lista/filtros + Ajuste no expulsa (2026-07-29, en `main`)
Sin cambio de esquema. `flutter analyze` limpio, **92 pruebas verdes**, APK.
- **`inventory_variant_picker.dart` rehecho**: ya no es solo búsqueda por nombre. Muestra por
  defecto la **lista de productos** (sin teclear), con **chips de filtro por categoría** (Todas +
  categorías), más búsqueda por nombre/SKU y escaneo (cámara/HID). Al tocar un producto se elige su
  variante (si tiene una sola, directo; si varias, selector talla×color con existencia). Usa
  `categories()`, `productsByCategory()`, `searchProducts()`, `variantsWithStock()`. Beneficia
  también a Recepción y Conteo (comparten el picker).
- **`adjust_stock_screen.dart`**: al aplicar el ajuste **ya NO hace `Navigator.pop`** (eso era lo que
  "sacaba" de Ajuste). Ahora se queda, re-consulta `stockFor` y limpia (`_delta=0`, nota) para seguir
  ajustando. El hub de inventario refresca el stock bajo al volver (su `_open` ya refresca en cada
  pop), así que no se pierde la actualización del badge.

## Config de Supabase dentro de la app (sin recompilar) (2026-07-29, en `main`)
Sin cambio de esquema (usa `app_settings`). `flutter analyze` limpio, **92 pruebas verdes**, APK.
Resuelve: un APK ya instalado puede conectarse a Supabase sin generar otro APK ni reinstalar.
- **`main.dart`**: `main()` ahora crea la `AppDatabase` **antes** de Supabase; `_initSupabase(db)` lee
  primero las llaves de `app_settings` (`supabase_url`, `supabase_anon`) y, si no hay, cae al `.env`
  empaquetado (retrocompatible). Si no hay ninguna → 100% local. Helper `_setting(db, key)`.
- **`cloud_backup_screen.dart`**: botón **"Configurar conexión (Supabase)"** siempre visible +
  pantalla `SupabaseConfigScreen` (captura URL + llave anon, valida, guarda en `app_settings`, ofrece
  "quitar conexión" para volver a local). Mensaje de estado deshabilitado actualizado.
- **Flujo**: Admin → Respaldo → Configurar conexión → pegar URL + anon → guardar → **cerrar y reabrir
  la app** (Supabase se inicializa al arrancar). Un reinicio, sin build ni reinstall. Sirve también
  para cambiar de proyecto/tienda o migrar de tablet. La llave anon es semi-pública (va en el APK de
  todos modos); vive en la base local (viaja en el respaldo).

## Tallas personalizadas + fixes de Recepción (2026-07-29, en `main`)
Sin cambio de esquema. `flutter analyze` limpio, **92 pruebas verdes**, APK.
- **Tallas propias en la matriz de variantes** (`product_editor_screen.dart`, `_MatrixDialog`): antes
  las tallas eran fijas (8 presets CH/M/G/XG/28-34, sin forma de agregar). Ahora hay campo **"Otras
  tallas (separadas por coma)"**; las finales = chips marcados + las escritas (`_allSizes()`, sin
  duplicar). Los colores ya eran libres.
- **Recepción — botón "Recibir" tapado**: el FAB flotante "Agregar variante" cubría el botón
  "Recibir" en la esquina inferior derecha (parecía que "no había botón para aplicar"). Se **quitó el
  FAB** y "Agregar variante" es ahora un botón visible bajo la referencia; "Recibir" queda libre.
- **Buscar por categoría en inventario**: `CatalogRepository.searchProductsOrCategory()` (nombre/SKU
  de producto **+ nombre de categoría**); el selector de inventario (`inventory_variant_picker`, usado
  por Recepción/Ajuste/Conteo) lo usa. Label actualizado a "producto, SKU o categoría".

## Tienda web y fotos (2026-08-11)
`web-catalogo/` calca el catálogo que el cliente ya usaba en Treinta (fondo blanco, foto
cuadrada, 2 columnas en celular, chips, orden, cuadrícula/lista). Es estático: sin build.

**Varias fotos por producto** (lo que el cliente pidió: una gorra necesita frente, perfil,
atrás y detalle):
- La **portada** sigue en `products.image_path`; la galería va en `product_images`
  (esquema v13). Por eso POS, tickets y catálogo no cambiaron: "hacer portada"
  **intercambia** las rutas, no borra.
- Al publicar, `CatalogSyncService` **sube las fotos al bucket público `catalog`** de
  Supabase (las rutas locales de la tablet no las puede leer la web) y manda las URLs.
- SQL: `supabase/migrations/0003_catalog_images.sql` (bucket, `catalog_images`,
  `catalog_products.description` y `publish_catalog` con un 5º argumento; la firma vieja
  de 4 se conserva para que un APK anterior no truene).

## Versión web (provisional, 2026-08-11)
Compila con `flutter build web --release --no-web-resources-cdn`. Es la salida
**provisional para iPhone** mientras se tramita la licencia de Apple: corre en Chrome o
Safari sin instalar nada.

Cómo se resolvió cada cosa que `dart:io` no da en el navegador:
- **Base de datos**: `open_db.dart` elige por import condicional — archivo SQLite en
  tablet/PC, **SQLite en WASM sobre IndexedDB** en el navegador. Requiere `sqlite3.wasm`
  y `drift_worker.js` en `web/` (versiones atadas a drift 2.34.3 / sqlite3 3.5.1).
- **Fotos**: `image_store.dart` — archivo en tablet, **data URL** en la misma columna en
  web. Ni el esquema ni las pantallas cambiaron: todo sigue siendo un `String`.
- **Respaldo en la nube**: **apagado en web** (`supportsFileBackup`), porque no hay
  archivo `.sqlite` que subir. La pantalla lo dice en vez de fallar a medias.

**`--no-web-resources-cdn` no es opcional**: sin esa bandera CanvasKit se descarga de
`gstatic.com` en cada arranque y el POS no abre sin internet.

**Advertencia operativa:** en web los datos viven **en ese navegador y en ese equipo**, y
sin respaldo en la nube. Borrar los datos del sitio los borra. No es sustituto de la
tablet: es una vista provisional.

## Anuncios de la tienda (2026-08-11, en `main`)
Esquema **v14**: `store_banners`. Menú → Ajustes → Anuncios: subir imagen (cámara o
galería), ordenar, prender/apagar y quitar; se publica solo con el mecanismo del catálogo.
- **Portada y banner comparten tabla** porque comparten todo lo demás (imagen, orden,
  publicación); `is_cover` distingue. Fijar portada **borra** la anterior y devuelve su
  ruta para que el llamador borre el archivo y no queden huérfanos.
- **Apagar ≠ borrar**: un banner apagado se queda en la lista para la próxima temporada.
- La tabla es `StoreBanners` y no `Banners` porque `Banner` **choca con el widget de
  Flutter**.
- SQL **`0004_catalog_banners.sql`**: `catalog_banners` con RLS de solo lectura para anon
  y `publish_catalog` con un 6º argumento; **se conservan las firmas de 5 y 4** para que
  un APK anterior siga publicando (sin anuncios) en vez de tronar.
- La tienda cae a los ejemplos de `config.js` si no hay banners o si el proyecto aún no
  tiene el SQL 0004: nunca se ve a medias. Los anuncios se piden **antes** que el catálogo.
- **Los `Timer` se congelan en web** al cambiar de pestaña, así que el debounce de 20 s
  nunca subía el banner: se publica con `publishNow()` y se muestra el resultado o el
  error concreto. Es la trampa que ya costó dos commits (`af31779`, `d49be5b`).

## Andamiaje de Mercado Pago (2026-08-11, en `main`)
Todo lo que **no** depende de las llaves, listo para enchufar. Sigue sin arrancar: falta
que el dueño dé de alta las credenciales y despliegue las funciones.
- SQL **`0005_orders.sql`**: `web_orders` + `list_orders(secret)` (lectura para el POS;
  `anon` no accede a los pedidos).
- Edge Functions: `create-preference` (crea la preferencia de Checkout Pro y el pedido
  `pending`, **recalcula el total en el servidor**) y `mp-webhook` (confirma consultando a
  MP y marca `paid`/`failed`).
- Tienda: botón "Pagar con Mercado Pago" detrás de `MP_ENABLED` en `config.js`
  (**hoy `false`** → botón oculto y los pedidos siguen por WhatsApp).

## Producto tipo servicio (2026-08-12, en `main`)
Esquema **v15**: `products.es_servicio` (migración v14→v15 idempotente). Para lo que no
tiene precio fijo (limpieza de gorra/tenis/bolsa): se cotiza, ahí se le pone precio según
el estado, y al pasar a venta cuenta en reportes y caja **sin mover inventario**.
- `checkout`: las líneas de servicio **no generan movimiento de inventario**.
- El precio es **opcional, no cero forzado**: hay servicios con tarifa fija. Solo se
  ocultan costo y existencias, que es lo único que de verdad no aplica.
- El selector de variante **se salta la validación de existencia** para servicios (exigía
  stock > 0, lo que los volvía invendibles) y muestra "Servicio — sin inventario". Si no
  trae precio, lo **pregunta al agregarlo** en vez de meter un renglón en $0.
- **`SaleHandoff`** reemplaza al `Navigator.pop(cotización)` de "Pasar a venta": eso solo
  funcionaba si Cotizaciones se abría desde Venta; desde el menú lateral o Inicio la
  cotización se perdía en silencio. Ahora quien la pase la deja ahí, el shell salta a
  Vender y Venta la recoge — el origen deja de importar. El handoff **se consume una sola
  vez** (si no, el carrito se recargaría dos veces).

## Interruptor de IVA, apagado de fábrica (2026-08-12, en `main`)
El cliente **no factura**: el precio de la etiqueta es lo que se cobra. Menú → Ajustes →
IVA. Apagado desaparece del carrito, del ticket y de los reportes, y las ventas nuevas se
guardan con impuesto **cero**.
- **El impuesto se decide al cobrar, no al pintar**: `checkout` recibe `taxEnabled` y
  desglosa con tasa 0. Ocultarlo solo en pantalla habría dejado ventas guardando un IVA
  que nadie cobró y reportes mintiendo.
- **El historial no se reescribe**: las ventas ya cobradas conservan su desglose. Un
  reporte que cruce el antes y el después mezcla ambos criterios — está avisado en la
  pantalla del ajuste y fijado con una prueba.
- La tasa sigue viviendo **en el producto**; el interruptor solo decide si se usa.
- El renglón de IVA se imprime solo si el importe es mayor a cero: una venta vieja lo
  sigue mostrando y una nueva no imprime "IVA incluido $0".
- Es interruptor y no borrado **a propósito**: el día que facture, prenderlo devuelve el
  desglose sin tocar código.

## Compartir tickets (2026-08-12, en `main`)
Antes solo se abría el diálogo de impresión del sistema; compartir estaba escondido tras
"guardar como PDF" y buscar el archivo a mano, así que **en la práctica no se le podía
mandar el ticket al cliente por WhatsApp**. Ahora al generar cualquier documento sale una
hoja con **Compartir** e **Imprimir**. Cubre los cinco puntos donde se genera PDF: venta,
cotización, alta de apartado, liquidación y reimpresión. Sin dependencia nueva
(`printing` ya traía `sharePdf`).

## La barra de abajo la arma el dueño (2026-08-12, en `main`)
Menú → Ajustes → Menú rápido: elegir botones, quitarlos y arrastrarlos. Además de las
cuatro de siempre se pueden poner Cotizar, Apartados, Devoluciones, Tarjetas, Clientes,
Gastos y Proveedores.
- **Hay dos tipos de botón.** Las *pestañas* (Inicio, Vender, Inventario, Balance) viven
  siempre en el `IndexedStack` y conservan su estado: si el dueño quita "Vender" de la
  barra, la pantalla sigue ahí **con su carrito intacto** y solo pierde el atajo. Sacarlas
  de verdad habría tirado un carrito a medio armar. Los *atajos* abren pantalla encima y
  **nunca** se marcan como seleccionados: no son un lugar donde uno "está". Hay una prueba
  que fija que las cuatro pestañas sigan siendo pestañas.
- Barra vacía no existe (vuelve a lo de fábrica); un id desconocido de una config vieja se
  ignora en silencio en vez de tumbar la pantalla; Gastos y Proveedores no aparecen para
  un cajero aunque estén guardados.
- **Se reemplaza el `NavigationBar` de Material** por una barra propia: el de Material
  exige un número fijo de destinos, siempre pinta etiquetas y obliga a un `selectedIndex`
  válido; aquí hacen falta cantidad libre, etiquetas condicionales y atajos sin selección.
- Con 5 botones el nombre se dibuja más chico (10.5 en vez de 11.5) y usa
  `FittedBox(scaleDown)`: "Devoluciones" se encoge y **se lee entero** en vez de quedar en
  "Devolucion…". **Medir con `TextPainter` en pruebas no sirve**: Flutter usa una fuente
  de relleno donde toda letra ocupa lo mismo y exagera los anchos casi al doble.

## Colores elegibles por el dueño (2026-08-12/13, en `main`)
La paleta vino sobre gris casi negro y el selector de color están descritos arriba, en
**Sistema visual**. Lo que no hay que volver a aprender: **son dos vinos**, uno de relleno
y otro aclarado para texto (el de relleno como texto sobre fondo oscuro da 2.5:1 y no se
lee); y **en oscuro las sombras no se perciben**, así que las tarjetas se separan del
fondo por luz y borde, subiendo un escalón en vez de bajarlo. La tienda web toma el vino
como acento pero **conserva el fondo claro**: un catálogo de venta se lee mejor con las
fotos sobre blanco.

## Durabilidad en web: `web/_headers` no es opcional (2026-08-17, en `main`)
El cliente reportó el 13 ago que en el POS web se le perdían cambios. **La causa no era
el código:** el sitio desplegado no mandaba las cabeceras de aislamiento, así que drift
caía a **IndexedDB**, que el propio sqlite3 documenta como *escribe sin garantías de
durabilidad* — cambias un precio, cierras la pestaña y el volcado puede no alcanzar a
ocurrir. `web/serve.json` (servidor local) **sí** traía las cabeceras desde siempre; por
eso en pruebas locales nunca se reprodujo y en producción sí.

- **`web/_headers`** (nuevo): COOP `same-origin` + COEP `require-corp` para Cloudflare
  Pages. Flutter lo copia tal cual a `build/web/`. Sin él no hay `SharedArrayBuffer`, y
  sin eso Chrome y Safari **no pueden** usar OPFS (la vía `opfsLocks` de drift usa
  `Atomics.wait`; la otra, `opfsShared`, solo existe en Firefox).
- **`open_db_web.dart`**: pide OPFS con `moveExistingIndexedDbToOpfs: true` (drift, por
  omisión, se queda en IndexedDB si ya había base ahí — justo el caso del cliente),
  pide `navigator.storage.persist()` y expone `storageKind` / `storageIsDurable` /
  `storageMissingFeatures`. `open_db_native.dart` declara las mismas para que la UI
  compartida compile en las tres superficies.
- **La app lo dice cuando no puede garantizarlo**: `core/storage_notice.dart`
  (`StorageDurabilityNotice`) sobre el primitivo nuevo `WarningBanner` del kit. Va arriba
  de Inicio y, con diagnóstico técnico, en Admin → Respaldo. Si el guardado es durable
  devuelve un widget de tamaño cero: en tablet nunca se ve.
- **Verificado en el navegador**, no solo en el código: sin cabeceras la base queda en
  IndexedDB y OPFS vacío; al agregarlas, `crossOriginIsolated` pasa a `true`, aparece
  `drift_db/boutique_pos` en OPFS (434 KB) y **IndexedDB queda vacío** — o sea, drift
  mudó la base existente, no creó una nueva. Comprobar tras cada despliegue con
  `crossOriginIsolated` en la consola.
- **Costo de las cabeceras**: la página ya no carga recursos de otros orígenes sin
  CORS/CORP. Hoy no carga ninguno (CanvasKit local, fotos en data URL, Supabase por
  fetch con CORS). Si algún día se agrega una imagen o script externo, revisar aquí.
- 207 pruebas verdes (3 nuevas en `test/storage_notice_test.dart`), analyze limpio.

## Acceso directo: entrar sin PIN (2026-08-17, en `main`)
Sin cambio de esquema (usa `app_settings`). El mostrador de Shelby Caps lo atiende **una
sola persona**, y teclear el PIN al arrancar no le protege nada: entra como admin de todos
modos, y las autorizaciones de gerente **ya se le saltan por rol**
(`_authorizeManager` sale con `true` si el que está adentro ya puede autorizar). En la
versión web pesa más, porque cada recarga de la pestaña lo vuelve a pedir.

- **No se quitó el login**, se salta al arrancar. `_RootGate` (en `app.dart`) quedó igual;
  lo que cambia es que `main()` puede llegar con la sesión ya iniciada.
- **`services/session_settings.dart`** (mismo patrón que `TaxSettings`): guarda el **id
  del perfil** en `auto_login_profile`, no un `true`, para que el día que haya un segundo
  usuario quede dicho **cuál** entra solo en vez de adivinarlo. Vacío = apagado, que es
  como sale de fábrica.
- **`profileToAutoLogin()` resuelve contra los perfiles activos**: si el usuario guardado
  se desactivó o se borró devuelve `null` y la app cae a la pantalla de PIN. Esa es la
  salida segura — nadie se queda afuera y nadie entra de más. Vive en `SessionSettings` y
  no suelto en `main()` justamente para poder probarlo.
- **`AuthController.loginAs`** entra sin verificar PIN. Es el único punto que lo permite y
  solo lo llama `main()`; ninguna pantalla de captura lo expone.
- **Ajustes → Acceso** (`features/admin/access_screen.dart`, solo admin): el interruptor,
  qué cambia, y un `WarningBanner` que dice lo que se pierde — quien tome el aparato entra
  como dueño y la única barrera que queda es el bloqueo del propio teléfono o tablet.
- **"Cerrar sesión" sigue siendo el escape** para prestarle el aparato a alguien más: lleva
  a la pantalla de PIN dentro de esa sesión. El acceso directo solo corre al arrancar.
- 212 pruebas verdes (5 nuevas en `test/acceso_directo_test.dart`), analyze limpio.

**Si algún día entra un cajero, apagar este interruptor.** Con él prendido el cajero
operaría con permisos de dueño (ve costos, edita precios, cancela ventas), que es
exactamente lo que el modelo de roles existe para evitar.
## "Nueva venta": elegir cobrar o cotizar al empezar (2026-08-17, en `main`)
Sin cambio de esquema. Pedido del cliente, que venía de otra app que pregunta el tipo
**antes** de armar nada y por eso no encontraba las cotizaciones.

**La función ya existía**: los botones "Cotización" y "Cobrar" viven al pie del carrito.
Lo que fallaba era dónde: en el diseño **ancho** (tablet) se ven los dos lado a lado, pero
en el **angosto** (teléfono, que es lo que usa el cliente) la barra de abajo solo traía
"Cobrar" y "Cotizar" quedaba dentro de la hoja del carrito. Ver "Cobrar" y nada más y
concluir que no se puede cotizar es una lectura correcta de lo que se veía.

- **`_NuevaVentaSheet`** (en `home_screen.dart`): hoja con dos opciones, Venta de
  productos y Cotización. Devuelve `true`/`false`/`null`.
- **Sale solo con el carrito vacío** (`_goVender`). "Vender" es una pestaña que conserva
  su estado: si preguntara cada vez que se vuelve a ella, estorbaría a media venta. Con
  carrito armado entra directo. Cerrar la hoja sin elegir no mueve de pantalla.
- **No lleva "Venta libre"** (registrar un ingreso sin tocar productos), que sí trae la
  app de la que viene el cliente: aquí el inventario es un libro mayor y una venta sin
  líneas dejaría el stock diciendo una cosa y la caja otra.
- **El modo solo decide cuál es el botón grande.** Los dos siguen a la vista, así que se
  puede cambiar de opinión con el carrito ya armado — ésa era la ventaja de decidir al
  final y no se sacrifica por preguntar al principio. En teléfono, donde solo cabe un
  botón, el grande es el del modo.
- **El título de la barra dice `COTIZACIÓN` o `VENTA`**: es el único indicador del modo y
  se ve en las dos superficies. El modo se apaga solo al guardar la cotización o al
  cobrar (los dos puntos donde se limpia el carrito).
- **Bug encontrado por las pruebas**: la hoja desbordaba 17 px en pantalla corta. Lleva
  `SingleChildScrollView`.
- 216 pruebas verdes (4 nuevas en `test/nueva_venta_test.dart`), analyze limpio.

Las pruebas fijan la ventana en 700×1400 (teléfono) a propósito: con la de 800×600 que
trae `flutter_test` por omisión, la vitrina queda en 75 px y el "carrito vacío" desborda.
Eso es artefacto de la prueba, no del POS.


## Envíos y compra en la tienda web (2026-08-18, en `main`)
`web-catalogo/`, sin código nuevo del POS ni cambio de esquema: es contenido estático,
editable desde `config.js` como los banners y el horario.

- **`CFG.SHIPPING`** (`config.js`): un aviso destacado opcional (`NOTICE`) y una lista de
  preguntas frecuentes (`FAQ`, `{q, a}`). Se edita ahí, no en el HTML ni en el JS.
  **Vaciar `FAQ` oculta los dos enlaces** en vez de dejar un botón que abre una hoja en
  blanco — el guardado es a propósito defensivo porque este archivo lo puede tocar
  alguien sin tocar el resto del sitio.
- **Dos puntos de entrada, no uno**: el pie de página (para quien quiere saberlo *antes*
  de comprar) y dentro de "Datos de contacto", justo junto a elegir domicilio o recoger
  — es literalmente la pantalla que habla de envío, y es donde el cliente pidió que se
  viera.
- El enlace de "Datos de contacto" **se abre encima** de esa hoja sin cerrarla. Al cerrar
  "Envíos y compra" el bloqueo de scroll de la página **no se libera si "Datos de
  contacto" sigue abierta detrás** — si no, un enlace informativo dejaría la pantalla
  desplazable a media captura de datos.
- El aviso destacado usa fondo blanco y borde de color, no un fondo tintado con
  `color-mix()`: el acento cambia por tienda (`--accent` en `styles.css`) y no todo
  navegador en uso soporta esa función.
- Probado en el navegador contra el catálogo real (Supabase), no solo leído: sin errores
  de consola, el aviso y las 5 preguntas se renderizan, Escape y el fondo cierran la
  hoja, y el caso del bloqueo de scroll compartido se verificó simulando las dos hojas
  abiertas a la vez.

## Tarjeta digital (2026-08-18, en `main`)
El dueño vio la "tarjeta digital" de Crave Marketing ($250/año) y le gustó cómo se ve. Sin
esquema Drift nuevo: la tarjeta se guarda como **un solo JSON** en `app_settings`, mismo
patrón que `TaxSettings`/`SessionSettings`/`QuickMenu`.

- **`lib/services/business_card_settings.dart`**: modelo `BusinessCardData` (redes, liga al
  catálogo, FAQ de envíos, proceso de compra, transferencia bancaria, depósito OXXO,
  promociones, texto+foto de lealtad). `publish()` sube la foto de lealtad al bucket
  `catalog` (si es local; si ya es URL no la vuelve a subir — `isLocalImage`, probado
  aparte) y llama `publish_business_card` con el **mismo secreto** que ya usa
  `publish_catalog` — no se crea una segunda credencial.
- **`lib/features/admin/business_card_screen.dart`** (Admin → Tarjeta digital): formulario
  largo, listas editables (FAQ/pasos/promociones) con el mismo patrón de diálogo
  agregar/quitar que `banners_screen.dart`. **Los banners de la tarjeta NO se suben aquí**:
  reusa los que ya se administran en Admin → Anuncios de la tienda (mismo carrusel, misma
  tabla `catalog_banners`) — un botón "Administrar" lleva directo allá.
- **SQL `0006_business_card.sql`**: tabla singleton `business_card` (`id=1`, columna
  `data jsonb`), RLS de solo lectura para `anon`, función `publish_business_card(secret,
  data)` que valida contra `catalog_config.publish_secret`. **Ya aplicada** en el proyecto
  `shelbys` (verificado con `get_advisors`: las mismas advertencias esperadas que ya
  acepta `publish_catalog`, ninguna nueva).
- **`web-catalogo/tarjeta/`** (nuevo, mismo despliegue de Cloudflare Pages →
  `shelby-caps.pages.dev/tarjeta/`): `index.html` + `app.js` propios, pero
  **`tarjeta/styles.css` NO duplica `:root`** — hereda `../styles.css` con un segundo
  `<link>`, así el acento y la tipografía nunca se desalinean entre el catálogo y la
  tarjeta. El carrusel de banners es una copia literal del de `web-catalogo/app.js`
  (misma tabla, mismo comportamiento). Los datos bancarios llevan botón de copiar
  (`navigator.clipboard`); si falla, avisa con el mismo `toast()` en vez de fingir que
  copió.
- **La FAQ de envíos deja de vivir solo en `config.js`**: `renderShipping()` en
  `web-catalogo/app.js` ahora intenta primero `business_card.shippingFaq` (editable desde
  el POS) y cae a `CFG.SHIPPING` si no hay nada — mismo patrón de resguardo que ya usan
  los banners. El catálogo se probó sin tocar y sigue mostrando las 5 preguntas de
  `config.js` mientras nadie publique la tarjeta.
- **Verificado con datos reales de Supabase, no solo local**: publiqué contenido de
  prueba (obviamente falso, nunca los datos bancarios reales del cliente) por el mismo
  RPC que usará la app, confirmé que las 10 secciones renderizan y los enlaces de redes
  arman la URL correcta (wa.me, tiktok, facebook, instagram, Maps), y **revertí a vacío**
  antes de terminar — publicar los datos reales por un atajo habría dejado el POS del
  dueño (vacío) desincronizado de lo publicado, y el primer "Guardar y publicar" real
  los habría borrado.
- 222 pruebas verdes (6 nuevas en `test/business_card_settings_test.dart`), analyze
  limpio.

**Pendiente del dueño**: capturar el contenido real (redes, banco, promociones, foto de
la tarjeta de lealtad) en Admin → Tarjeta digital y publicar — hoy la tarjeta pública
está vacía a propósito. Sin cambio de esquema de Drift, sin tocar el APK en esta sesión.

## Rediseño visual de la tarjeta digital (2026-08-18, en `main`)
Pedido del dueño tras ver la tarjeta publicada por primera vez: se veía "plana" comparada
con la referencia. Todo en `web-catalogo/tarjeta/`, sin tocar el POS ni Supabase.

- **Portada propia** (`tarjeta/img/portada.svg`): generada, no una foto real de la tienda
  — mismo trazo de gorra (domo+visera) que ya usaba `img/banner-1.svg`, reacomodado en
  vino/negro. **No es editable desde el POS** (decoración de la página, no contenido).
- **Tarjeta de lealtad** (`tarjeta/img/lealtad.svg`): recreación de la que mandó el dueño
  por chat (logo a la izquierda, "GRACIAS POR TU COMPRA" + 5 círculos + FREE CAP a la
  derecha). **No es el archivo real** — Claude Code no tiene forma de leer los bytes de una
  imagen pegada en el chat, solo la ve. Sirve de relleno (`renderLoyalty` cae a ella si
  `loyaltyImagePath` viene vacío, mismo resguardo que los banners con `config.js`) hasta
  que el dueño suba la foto real desde Admin → Tarjeta digital.
- **FAQ como acordeón**: `<details name="faq">` nativo, cero JS de por medio. `name="faq"`
  agrupa las preguntas para que abrir una cierre las demás (Safari 17+/Chrome/Firefox
  modernos; en un navegador viejo simplemente pueden quedar varias abiertas, no se rompe).
  La primera trae `open`. Estas reglas viven en `tarjeta/styles.css`, no en
  `../styles.css` — la FAQ del catálogo (que comparte las mismas clases `.faq-item`) sigue
  como `<div>` sin acordeón, sin que un cambio afecte al otro.
- **Proceso de compra como diagrama**: los círculos numerados quedan unidos por una línea
  vertical (`.step-row::before`, en vino al 30% de opacidad). **No es un rastreador de
  pedido real** — la tarjeta es un enlace público sin sesión de cliente, nadie sabe "en qué
  paso vas". Es la misma razón por la que la lealtad es texto y no un contador (sesión
  anterior). Solo comunica que son pasos de un mismo flujo.
- **Pago como estado de cuenta**: cada cuenta es una tarjeta con encabezado oscuro (banco +
  "Transferencia"/"Depósito OXXO"), sombra, esquinas redondeadas; CLABE/cuenta/tarjeta se
  muestran **agrupadas de 4 en 4** (`grouped()`) para leerse fácil, pero lo que se copia
  (`data-copy`) sigue siendo el número real sin espacios — verificado que no cambia.
- **Promociones en rojo**: bloque propio (`.promo-section`, no `.card-section`) con el
  acento de marca de fondo y texto blanco; los renglones quedan semi-transparentes encima
  para que se lean sobre el rojo.
- Probado en el navegador (no solo leído): sin errores de consola, las dos imágenes cargan
  (no rotas), el acordeón abre/cierra de verdad con un clic real y mantiene una sola
  pregunta abierta, y en 375px de ancho (celular) no hay desbordamiento horizontal.

## Tarjeta: portada y banners propios (2026-08-18, en `main`)
Antes la tarjeta reusaba los banners de la tienda (`catalog_banners`): subir un
anuncio en *Anuncios de la tienda* lo mostraba en la portada del catálogo **y**
en la tarjeta. El dueño pidió que la tarjeta tenga **sus propias imágenes**.
Sin cambio de esquema Drift ni SQL: las imágenes viajan en el mismo JSON de
`business_card` (mismo patrón que la foto de lealtad), así que `0006` no cambia.

- **`business_card_settings.dart`**: `BusinessCardData` gana `coverImagePath`
  (portada) y `banners` (`List<CardBanner>`, cada uno `{image, caption}`).
  `publish()` sube al bucket `catalog` bajo `business-card/`: `cover.jpg` y
  `banner-{i}.jpg` (rutas por índice → al re-publicar se sobrescriben en su
  lugar en vez de acumular). El guard `isLocalImage` evita re-subir lo que ya es
  URL — mismo criterio que la lealtad. Se generalizó a un helper `upload()`.
- **`business_card_screen.dart`**: se quitó el enlace a *Anuncios de la tienda*;
  ahora hay secciones **Portada** (subir/cambiar/quitar) y **Banners del
  carrusel** (agregar con caption opcional, reordenar ↑↓, quitar). El selector
  de imagen se extrajo a `_pickImage()` compartido por portada, banners y
  lealtad. Ya **no** importa `banners_screen.dart` (esa pantalla sigue viva para
  los anuncios de la tienda, solo dejó de enlazarse desde la tarjeta).
- **`web-catalogo/tarjeta/`**: `app.js` ya **no** consulta `catalog_banners`;
  la portada (`applyCover`) y el carrusel (`applyCardBanners`) salen de
  `business_card.data`. `index.html`: la portada lleva `id="coverImg"` para que
  el JS le cambie el `src`. **Sin fallback** a la tienda (decisión del dueño:
  tarjeta 100% independiente): sin banners propios, el carrusel no aparece; sin
  portada propia, cae a la ilustración de fábrica `img/portada.svg`.
- **Verificado en el navegador** con un arnés local que simula el `fetch` (sin
  tocar Supabase): la portada se cambió a la imagen publicada, el carrusel se
  llenó con los 2 banners propios y no hubo errores de consola.
- 222 pruebas verdes (se ampliaron los tests de `business_card_settings`),
  `analyze` limpio. **Pendiente del dueño**: subir su portada y banners en
  Admin → Tarjeta digital y publicar (siguen vacíos a propósito).

**Imagen completa, no recortada (mismo día):** el dueño pidió que la portada y
los banners de la tarjeta **no** se recorten a apaisado — una imagen vertical
debe verse entera, del alto que alcance en el ancho. El recorte era CSS, no de
la subida (`ImageService` ya reescala proporcional y conserva la imagen). Como
`.cover img`/`.btrack img` viven en `../styles.css` **compartido con el
catálogo** (que sí quiere banners apaisados uniformes), el override va **solo**
en `tarjeta/styles.css`: `aspect-ratio: auto; height: auto` (mismo criterio que
`.loyalty-photo`, que nunca se recortó). El editor del POS hace juego: la vista
previa de portada/banner usa `BoxFit.fitWidth` (no `AspectRatio` + `cover`).
Verificado en el navegador con una imagen vertical de prueba: el `aspect-ratio`
computado quedó en `auto` (no el apaisado heredado). Sin tope de alto a
propósito (el dueño lo pidió completo).

## POS web: fallback de Supabase compilado (2026-08-18, en `main`)
El cliente vio **"Se guardó, pero no se pudo publicar: Sin conexión a Supabase
configurada"** al publicar la tarjeta desde SU teléfono. Dos capas del problema:

1. En **web cada navegador tiene su propia base local**, así que la conexión que
   el dueño configuró en su teléfono (Admin → Respaldo → Configurar conexión, en
   `app_settings`) **no viaja** al del cliente.
2. El fallback al `.env` **nunca funcionó en ninguna plataforma**: Flutter **no
   registra en el AssetManifest los archivos que empiezan con "."** (dotfiles),
   así que `rootBundle.loadString('.env')` lanza y `flutter_dotenv` no carga
   nada. Verificado: el `.env` está en `build/web/assets/.env` pero **no** en
   `AssetManifest.bin`, y en el arranque no hay ninguna petición a `/assets/.env`.
   (Por eso el dueño siempre tuvo que configurar la conexión a mano.)

- **Arreglo (el bueno):** `lib/main.dart` trae `_fallbackSupabaseUrl` /
  `_fallbackSupabaseAnon` **hardcodeados** (la URL `phyjseekbyitlntmjwwe` y la
  llave `anon` **pública** — la misma que ya va, commiteada, en
  `web-catalogo/config.js`). `_initSupabase` los usa como último recurso tras
  `app_settings` y el `.env`. Ahora **cualquier dispositivo conecta solo**, sin
  teclear el JWT, y sin depender de un asset. Es consistente con el repo, que ya
  hardcodea el (más sensible) secreto de publicación en `catalog_sync_service`.
- **La `anon` es segura de empaquetar**: rol `anon`, solo lee; RLS bloquea
  escrituras; la publicación usa el secreto aparte. **Nunca** hardcodear
  `service_role` ni el secreto de publicación.
- **El `.env` quedó vacío** con una nota de por qué no sirve; `app_settings`
  sigue teniendo prioridad (un aparato puede apuntar a otro proyecto sin
  recompilar).
- **Para que al cliente le tome el cambio**: cerrar del todo la pestaña y reabrir
  (la conexión se inicializa en `main()`; una recarga puede servir el
  `main.dart.js` cacheado por el service worker de Flutter).

## Reset de producción + mensaje del día (2026-08-18, en `main`)
Preparación para entregar al cliente.

**Reset de datos.** Los 28 productos publicados eran de prueba. Se limpió la
**tienda pública** llamando `publish_catalog` con listas vacías (RPC + el secreto
de `catalog_sync_service`, HTTP 204) → `catalog_products`/`catalog_images`/
`catalog_banners` quedaron en 0. **Ojo (fuente de verdad):** lo publicado es un
reflejo del catálogo **local del dispositivo**; en web cada navegador tiene su
base. Para dejar el aparato del cliente en cero de verdad hay que **borrar los
datos del sitio EN ese dispositivo** (no se puede desde aquí); tras eso la app
re-siembra vacía (sucursal + prefijo, admin PIN 1234) y reconecta sola a Supabase
por el fallback compilado. La **tarjeta digital** (`business_card`) también se
limpió: `publish_business_card` con `{}` (HTTP 204) → `data` = `{}`, la página la
muestra vacía. `web_orders` no se tocó (MP apagado, sin pedidos). Los archivos en
el bucket `catalog` (fotos de productos y de la tarjeta) quedan huérfanos pero
inofensivos (no referenciados).

**Mensaje del día.** La primera vez de cada día (por dispositivo) la app saluda
al dueño con una frase motivadora **muy mexicana**, a **pantalla completa, fondo
negro y texto blanco**. `services/motd_settings.dart` guarda solo la fecha del
último aviso en `app_settings` (`motd_last_shown`, sin migración); frase
determinista por fecha (rota entre días). `features/motd/daily_motd.dart` es la
vista (fuera del tema de la app a propósito). Enganchado en `home_screen`
initState (post-frame), **se marca antes de mostrar** para que sea una sola vez
al día aunque cierren la pestaña. **Solo web** (`kIsWeb`): es el mostrador del
cliente, y así no estorba a las pruebas de widget que montan `HomeScreen`.
3 pruebas en `test/motd_settings_test.dart`, analyze limpio.

**Botón "Empezar de cero" (reset en un toque).** Menú → Ajustes → *Empezar de
cero* (`features/admin/factory_reset_screen.dart`, admin): borra TODA la base
local del dispositivo y recarga → la app se re-siembra limpia (PIN 1234). Para
entregar el equipo sin pelear con los ajustes de Safari. Pide teclear `BORRAR`.
**Solo web**: `wipeLocalDatabaseAndReload()` en `open_db_web.dart` usa la API de
drift `WasmDatabase.probe`/`deleteDatabase` (cubre OPFS e IndexedDB) — NO borra
filas porque los triggers del ledger `inventory_movements` lo impiden; ni toca el
almacenamiento a mano. El stub nativo lanza `UnsupportedError` (la UI lo esconde
con `kIsWeb`). Verificado en el navegador que la base OPFS es `drift_db/
boutique_pos`, justo el `databaseName` que el borrado apunta. NO toca lo
publicado en Supabase (eso se limpia aparte, arriba).

## Puente web → app nativa (pasar datos a iOS) (2026-08-18, en `main`)
En web los datos viven en Safari (OPFS); la app nativa usa su propio archivo
aislado y **no ve** lo de Safari. Sin puente, instalar la app nativa arranca
vacío (el respaldo por archivo está apagado en web). El puente lo resuelve:

- **Menú → Ajustes → "Pasar a la app de iPhone"** (`migrate_to_app_screen.dart`,
  **solo web** via `kIsWeb` en el drawer). Sube una copia **completa** de la base
  al mismo `backups/boutique.sqlite` que la app nativa lee con
  **"Restaurar desde la nube"** (ver `CloudBackupService`). Flujo en el iPhone:
  subir aquí → instalar la app → Respaldo → Restaurar → reabrir.
- **`exportDatabaseBytes()`** (`open_db_web.dart`): drift `WasmDatabase.probe`/
  `exportDatabase` devuelve los bytes del SQLite (formato portable → la nativa lo
  abre igual, mismo schema v15). Exige **cerrar la base antes** (OPFS no deja leer
  con la base abierta), por eso el llamador cierra y **`reloadApp()`** recarga al
  terminar (reabre la misma base intacta). **No borra nada**: es copia. Stub
  nativo lanza `UnsupportedError`.
- **Verificado**: la web sí puede subir al bucket `backups` con la llave anon
  (HTTP 200; borrar con anon está denegado por RLS, normal). La base OPFS es
  `drift_db/boutique_pos`, el `databaseName` que exporta.
- **Ojo**: migrar ANTES de "Empezar de cero" (borrar la web se lleva lo que
  habría para migrar).

## Correcciones de catálogo + tarjeta digital + ticket (2026-08-20, en `main`)
Sin cambio de esquema. `flutter analyze` limpio.

- **Eliminar categorías** (`catalog_repository.dart`): no existía. `deleteCategory`/
  `setCategoryActive` — borra de verdad si la categoría no tiene productos; si ya tiene,
  la **archiva** (deja de ofrecerse en selectores/filtros nuevos, los productos que ya la
  tienen conservan el nombre). Pantalla nueva **Catálogo → Categorías** (ícono en la
  barra), con "Reactivar" para las archivadas. `categories()` ahora acepta
  `activeOnly` (selectores de alta/filtro lo usan; las pantallas que solo MUESTRAN el
  nombre de un producto ya existente lo dejan en `false`, para resolver el nombre de una
  categoría archivada).
- **Borrar producto con cotizaciones tronaba** (`canDeleteProduct`): faltaba checar
  `quote_lines` — un producto usado en una cotización tiene su variante referenciada ahí
  también, y con `foreign_keys=ON` borrarla reventaba con un error de SQLite en vez de
  ofrecer archivar. Ahora `productHasQuotes` se suma al checador; si hay ventas,
  movimientos **o cotizaciones**, se archiva (se oculta, no se toca la base).
- **Tarjeta digital dejaba de cargar tras el primer "Guardar y publicar"**: al publicar,
  la portada/foto de lealtad pasan de ruta local a URL pública de Supabase, pero
  `imageProviderFor` (`image_store_web.dart`/`image_store_native.dart`) no sabía leer
  `http(s)://` — solo archivo local o `data:` URL. Devolvía `null`, y como
  `business_card_screen.dart` lo usa con `!`, la pantalla truena al reconstruirse. Ya
  reconoce URLs `http(s)` y las pinta con `NetworkImage` en ambas plataformas.
- **Ticket con el total repetido 3-4 veces** (`ticket_service.dart`): se quitó el
  renglón "Subtotal" (redundante con TOTAL cuando no hay descuento) y el método de pago
  ya no imprime el monto (el monto ya está en TOTAL) — solo el nombre ("Tarjeta",
  "Efectivo"...). Descuento y cambio se conservan (son valores distintos al total).

## Servicios: nota + venta directa, se quita el flujo viejo (2026-08-20, en `main`)
El dueño probó el servicio-como-producto-cotizado (fase anterior) y no le convenció:
confuso para el cajero, y varios bugs de arrastre (precio/stock que desaparecían, el
selector de venta exigía existencia > 0, "Pasar a venta" no hacía nada). Se reemplaza
por dos piezas independientes y más simples.

**Se quita** (a petición del dueño, no solo deprecado): el switch "Es un servicio" al
dar de alta un producto (`catalog_home_screen.dart`), el parámetro `esServicio` de
`createProduct`/`createSimpleProduct` y `updateProductIsService` (nunca se llamaba desde
la UI) en `catalog_repository.dart`, y en `quotes_screen.dart` el detalle editable
(tocar renglón para poner precio, distintivo "Servicio", bloqueo de "Pasar a venta"
hasta que todos los renglones tuvieran precio) — el detalle de cotización vuelve a ser
el original (solo lectura + Pasar a venta + Compartir + Cancelar). **Lo que NO se
quitó** (queda inerte, sin forma de activarse, por no arriesgar una migración de baja
ni romper compatibilidad con datos viejos): la columna `products.es_servicio` (schema
v15), los `if (!producto.esServicio)` defensivos en `product_editor_screen.dart`/
`product_form_screen.dart`/`variant_picker.dart`/`sale_screen.dart`/
`sales_repository.dart` (checkout), y `QuoteRepository.updateLinePrice` (capacidad
genérica de corregir el precio de un renglón, no exclusiva de servicios).

- **Esquema v16** (migración v15→v16 idempotente): tabla `service_notes` — folio propio
  (`SV-000001`, vía `AppDatabase.nextFolio`), `customerName`, `brand`/`color`
  (opcionales), `itemType` (`ServiceItemType`: tenis/gorra/bolsa), `saleId` nullable
  (referencia informativa a `Sales`: nula = pendiente, llena = cobrada — sin columna de
  estado aparte que se pueda desincronizar del cobro real). **Sin precio**: la nota
  solo describe, nunca se publica al catálogo ni a la tienda web (no es un producto).
- **`ServiceNoteRepository`**: `create`/`all`/`byId`/`markPaid`.
- **`SalesRepository.sellDirect`** ("venta directa"): venta **sin líneas de producto**
  (mismo patrón que `sellGiftCard` — no toca inventario ni catálogo), con `notes` =
  la descripción del servicio, para que quede registrado qué se cobró. Acepta un pago
  (efectivo/tarjeta/transferencia); el dinero entra al corte de caja igual que cualquier
  venta.
- **UI** (`features/sales/service_notes_screen.dart`, enlazada en el menú → Vender →
  **Notas de servicio**): lista de notas (pendiente/cobrada) + **Nueva nota** (cliente,
  tipo con chips, marca/color opcionales) que al guardar ofrece imprimir/compartir la
  nota (`service_note_ticket.dart`, PDF rollo 80mm, "Conserva esta nota para recoger tu
  pieza"). Detalle de una nota pendiente tiene **Cobrar**: pide descripción (prefabricada
  con folio/tipo/cliente, editable), monto y método; llama `sellDirect` + `markPaid` y
  ofrece imprimir el ticket de la venta (reusa `TicketService.buildPdf` con una sola
  línea sintética — mismo formato ya corregido arriba, sin total repetido).
- `test/service_note_test.dart` (folio, venta sin inventario, nota→venta). Se limpiaron
  `test/servicio_venta_test.dart` (quedó solo el grupo de `SaleHandoff`, no relacionado)
  — `test/servicio_test.dart` sigue viva porque prueba comportamiento de repositorio que
  SÍ se conservó (columna + `updateLinePrice`), sin tocar UI removida.

## Borrado real, orden de categorías y la nota completa (2026-08-20, tarde)
Tres cosas más que reportó el dueño el mismo día.

**1. Eliminar un producto de verdad.** Borrar exigía cero movimientos de inventario, y un
producto **nace** con una entrada (su existencia inicial): nacía imborrable y solo se podía
archivar. La regla nueva: **se borra lo que nunca se vendió** (la cotización sigue
bloqueando: es un papel que ya se entregó). El borrado se lleva también sus movimientos, y
para eso `AppDatabase.withLedgerDeleteAllowed()` **abre el candado del ledger solo ahí** y
lo vuelve a poner al salir (dentro de la transacción: si falla, el rollback lo repone).

Sí, es la única grieta en "`inventory_movements` no se borra". Se abre a conciencia: lo que
el ledger protege es el **dinero** —lo vendido, devuelto y cobrado—, y una entrada de algo
que nunca se vendió no cuadra ninguna caja ni sale en ningún corte. Quien llama verifica
cero ventas ANTES de abrirla. `test/borrar_producto_test.dart` (13 pruebas) cuida esa
línea, incluidas tres que comprueban que el candado queda puesto después de un borrado,
después de uno fallido, y que el UPDATE nunca se permite. **Probado al revés**: quitando el
`finally` que repone el trigger, la prueba falla.

**2. Categorías: orden a mano, renombrar, y que las archivadas dejen de aparecer.**
- `Catálogo → Categorías` ahora también **crea**, **renombra** y **ordena arrastrando**
  (`reorderCategories` reescribe `sort_order` 0,1,2…). Ese es el orden en el mostrador **y
  en la tienda**. `createCategory` usa `MAX(sort_order)+1` (con el conteo de filas, borrar
  una y crear otra empataba el orden) y el `id` desempata en la consulta.
- Los **chips del catálogo** del POS pasan a `categories(activeOnly: true)`: una archivada
  ya no aparece como filtro. El mapa de nombres sigue trayendo todas, porque un producto
  puede seguir colgando de una archivada y necesita su etiqueta.
- **La tienda web ya recibe las categorías**: `catalog_categories` (SQL **0007**) con
  `position` y `active`, y `publish_catalog` gana un séptimo argumento. Antes la tienda las
  deducía de los productos y las ordenaba alfabéticamente — de ahí que "NEW ERA" saliera
  después de "LIMPIEZA" y que una archivada siguiera de botón.
  - Se publican **todas, con su bandera**, no solo las activas: la tienda necesita
    distinguir "archivada" de "categoría de un POS más viejo" (esas van al final,
    alfabéticas, en vez de esconder mercancía).
  - **Compatibilidad en las dos direcciones:** si `0007` no se ha corrido, PostgREST
    responde PGRST202 y el POS **republica con la firma de 6** en vez de dejar la tienda sin
    actualizar (`categoriesUnsupported` queda en `true`); y la firma de 6 pasa `NULL`, que
    la función lee como "no traigo categorías, no me las toques" (distinto de `[]`), para
    que un equipo con el APK viejo no le borre el orden al del mostrador.
  - En la tienda (`web-catalogo/app.js`) el botón sale si la categoría está **activa y
    tiene productos**. Sin tabla (404) cae al comportamiento anterior.
- **El retraso de publicación en web baja a 3 s** (20 s en nativo). En Safari los `Timer`
  se congelan al cambiar de pestaña: con 20 s, archivar algo y salirse dejaba la tienda con
  el catálogo viejo. Además `_publishQuiet` ahora apunta `_dirty` si llega un cambio
  mientras publica, y republica al terminar (antes ese cambio se tiraba).

**3. La nota de servicio, con la forma que dictó el cliente.** Nació sin los campos que el
mostrador llena con el cliente enfrente. **Esquema v17** agrega a `service_notes`:
`price_cents`, `notes`, `customer_phone`, `size` y `qty`. El papel quedó en este orden, que
es el que pidió:

```
Datos del negocio         WhatsApp + Ubicación  (de fábrica, NO se capturan)
Datos del cliente         Nombre, WhatsApp
Información del artículo  Artículo (Tenis/Gorra/Bolsos), Marca, Talla, Color, Cantidad
Costo del servicio
Notas adicionales
```

- **Los datos del negocio no se capturan por nota**: viven en `TicketConfig`
  (`business_phone`, `business_address`) con los del cliente **de fábrica**, para que pueda
  imprimir su primera nota sin configurar nada, y editables en Ajustes → Impresoras y
  tickets si algún día se mueve.
- **El costo es lo cotizado, no un cobro.** Nulo = **por definir**, que no es cero (cero
  sería gratis) y se imprime así de claro. El cobro sigue siendo aparte: al **Cobrar**, el
  monto llega ya escrito con lo cotizado y ahí se confirma — volver a teclearlo es donde se
  cobra de más o de menos.
- **Un solo formulario para crear y corregir** (`_ServiceNoteForm` con `note` nulo = alta).
  Dos pantallas gemelas se desincronizan: un día una se queda sin el campo nuevo. Corregir
  funciona incluso ya cobrada (el folio es el papel del cliente; recapturar lo perdería) y
  al guardar **reimprime sola**, porque la nota que él trae en la mano quedó vieja.
- `updateDetails` escribe **todos** los campos con lo que se le manda: nulo es "déjalo
  vacío", no "no lo toques". La pantalla manda siempre el formulario completo.
- Texto vacío se guarda como nulo (con `""` la nota imprimía bloques en blanco). Un costo
  ilegible **no se traga como cero** — avisa. La cantidad nunca queda en cero.
- `test/vista_nota_test.dart` **genera el PDF de la nota** para revisarlo con los ojos
  (`NOTA_PDF=<ruta> flutter test test/vista_nota_test.dart`; sin esa variable se salta). El
  formato del papel no se puede verificar compilando.

36 pruebas nuevas (`borrar_producto_test`, `categorias_test`, `nota_precio_notas_test`).

**Nota de método:** este trabajo se hizo con la copia local atrasada dos commits (`3f8e671`
y `60cb3cf`, de otra sesión del mismo día) y hubo que reconciliarlo: la pantalla de
Categorías y `productHasQuotes` ya existían. Antes de programar, `git fetch`.

## La tarde que la tienda no publicaba (2026-08-20, cierre)

Tras desplegar lo de arriba, el dueño acomodó las categorías y **nada llegaba a la tienda**.
Tres causas encadenadas, en el orden en que se destaparon:

**1. La pantalla se quedaba callada.** Publicaba con `unawaited(publishNow())`, y
`publishNow` no lanza —guarda el error adentro—, así que un equipo que fallaba se veía
idéntico a uno que publicaba bien. Arreglado: tarjeta de estado en Categorías ("Tienda
actualizada a las HH:MM" / el error / "este equipo no publica") con botón **Publicar
ahora**, y la publicación se **espera**. Sin esto, lo demás no se hubiera encontrado.

**2. Publicar re-subía TODAS las fotos, siempre.** `_uploadImages` hacía `upsert` a ciegas:
medido en el proyecto, **161 objetos y 8 MB**. Cada cambio de precio desde el teléfono
mandaba 8 MB antes de llegar al RPC, y ahí moría con `ClientException: Load failed`.
Arreglado con una **huella sha1 por foto** en `app_settings` (`catalog_images_uploaded`):
si no cambió, no se sube. Publicar pasa de 8 MB a ~60 KB. Las huellas se guardan **antes**
del RPC, así que un RPC que falla no obliga a re-subir en el siguiente intento.

**3. El bug de verdad era mío: `DELETE` sin `WHERE`.** El bloque de categorías de `0007`
usaba `delete from catalog_categories;` a secas, y Supabase **aborta** eso (SQLSTATE
21000). La función entera se caía en el último paso: no se publicaba nada, ni precios ni
existencias ni fotos. Arreglado en `0008` con `TRUNCATE`.

**Las dos lecciones, que son el valor de esta sección:**

- **Verificar el trabajo, no el candado.** Yo "verifiqué" `publish_catalog` llamándola con
  un secreto inválido: retorna ANTES de tocar nada. Probé la validación y firmé la función
  entera. La prueba correcta es con el secreto REAL y el catálogo publicado como carga
  (idempotente y transaccional: entra lo mismo que sale, y si falla no cambia nada). Ojo:
  la carga se materializa en variables dentro de un `do $$`, porque con subconsultas en los
  argumentos quedan cursores abiertos y el `TRUNCATE` truena con 55006.
- **Y el comentario ya lo advertía.** `0002` dice, con esas palabras, "TRUNCATE (no DELETE)
  para no chocar con la protección DELETE requires a WHERE clause". Leerlo no basta.

Herramientas que quedaron de esto:
- **`web/diag.html`** — página de diagnóstico en el MISMO origen del POS (hereda sus
  cabeceras COOP/COEP): aislamiento, lectura, escritura chica, escritura de ~200 KB y
  subida al bucket. No toca datos (usa secreto inválido a propósito). Corrida en el
  teléfono del cliente descartó red, llave, CORS y tamaño en un solo tiro. Úsala la próxima
  vez que "no publica" y no se pueda abrir la consola de ese equipo.
- **`lastStep`** en `CatalogSyncService`: el error dice en qué paso murió ("fotos: 3
  subidas, 71 ya estaban", "mandando 75 productos"). Con eso, el bug del DELETE se ubicó
  en un minuto.
- `dbgImagesUploaded` / `dbgImagesSkipped`: si las subidas dejan de ser 0 con el catálogo
  cargado, algo está invalidando las huellas.

**Trampa de verificación en el artefacto:** dart2js escapa los acentos (`así`), así que
`grep` en `build/web/main.dart.js` debe buscar trozos **sin** acentos o no encuentra nada
aunque la cadena esté.

Verificado al cierre: el dueño publicó desde su teléfono (19:31 UTC) y la tienda quedó con
sus 5 categorías **en su orden** y 75 productos. Una categoría activa **sin producto
publicado no saca botón** (LIMPIEZA): un botón que abre una vitrina vacía es peor que nada.

## Mayoreo por total de carrito (2026-08-29, en `main`)
El mayoreo se rediseñó de raíz a pedido del dueño. **Antes:** escalones por producto
(`price_tiers`, `minQty→precio`) que se activaban por la cantidad **surtida de ese
producto**. **Ahora:** un **precio único por producto** (`products.wholesale_price_cents`)
que se activa por el **TOTAL de piezas del carrito** (todos los modelos suman) al alcanzar
un **umbral global** (`app_settings.wholesale_threshold`, default **10**), editable por
quien puede precios en **Catálogo → botón del rayo (Umbral de mayoreo)**.

- Esquema **v18**: se agrega `products.wholesale_price_cents` (nulo = sin mayoreo) y se
  **elimina la tabla `price_tiers`**. La migración v17→v18 convierte los escalones al
  **menor** precio y descarta cualquiera que no sea **menor al menudeo** (era un error de
  captura viejo). El paso histórico `from<9` recrea `price_tiers` con SQL crudo (ya no hay
  clase Dart) para que una base muy vieja suba y luego el paso v18 la borre.
- **Validación (lo que pidió el dueño):** un mayoreo **debe ser menor al menudeo**. El
  diálogo del editor lo bloquea con mensaje, y `CatalogRepository.setWholesalePrice` lo
  rechaza con `ArgumentError` (red de seguridad).
- **UI de venta:** el "Precio mayoreo" se ve **desde el inicio** en la vitrina y en el
  carrito, **opaco/gris** mientras el carrito no llega al umbral y **verde con rayo** cuando
  aplica (widget `_WholesaleLabel`). El recálculo (`_reprice`) usa el total del carrito.
- **Tienda web:** el mayoreo viaja como `wholesale_price_cents` dentro de cada producto y el
  umbral en el snapshot; la tienda lo activa por total de carrito igual que el POS.
  `SQL 0009_wholesale.sql` agrega la columna, la tabla `catalog_settings` (umbral, leíble por
  anon) y `publish_catalog` de 8 argumentos (cadena 6→7→8). `publish()` cae con gracia si
  `0009` aún no está aplicado (`wholesaleUnsupported`), publicando sin mayoreo web. `catalog_price_tiers`
  se **conserva** en la nube por compatibilidad con un APK viejo, pero la tienda ya no la lee.
- **PENDIENTE del dueño:** correr `supabase/migrations/0009_wholesale.sql` en el proyecto
  `shelbys` y **redeployar `web-catalogo/`** a Cloudflare Pages para que la tienda muestre el
  mayoreo nuevo. Sin eso, el POS ya funciona; la tienda solo ignora el mayoreo.
- 298 pruebas verdes, `flutter analyze` limpio. **Sin APK** (a pedido del dueño).

## Rediseño modelo A — partes 1 y 2 (2026-12-11, rama `feat/rediseno-a`)
El cliente eligió el **modelo A** (diseño: `docs/superpowers/specs/2026-12-11-rediseno-modelo-a-design.md`,
plan: `docs/superpowers/plans/2026-12-11-rediseno-a-partes-1-2.md`). Sin cambio de
esquema Drift ni Supabase.

**Respaldo para volver atrás:** tag `respaldo-2026-12-11-antes-rediseno-a` y rama
`respaldo/antes-rediseno-a` (commit `72ef3af`), en GitHub. La base de datos es la misma,
así que una tablet puede regresar a ese build sin perder nada.

- **Parte 1 — Tema blanco y negro + Apariencia** (ver *Sistema visual*).
- **Parte 2 — Navegación**: cinco pestañas fijas **Inicio · Vender · Pedidos ·
  Productos · Más** (`features/home/shell_tabs.dart`, `ShellTab.vender.index == 1` porque
  `SaleHandoff` salta ahí). Abajo en teléfono; **barra lateral (`NavigationRail`) desde
  840 px**. El `IndexedStack` conserva el carrito al cambiar de pestaña.
  - **Se eliminó el menú lateral** (`app_drawer.dart`) y el parámetro `onMenu` de las
    pantallas. Todo lo que tenía está en **Más** (`mas_screen.dart`): cinco grupos
    (Dinero, Clientes, Tienda en línea, Negocio, Este aparato) generados por
    `masSections(isAdmin:, isWeb:)`, función pura con los mismos permisos que el menú
    (prueba `test/mas_test.dart`). "Empezar de cero" y "Pasar a la app" solo en web.
  - **Pedidos** (`pedidos_hub_screen.dart`) es **provisional**: abre Recolecciones,
    Notas, Apartados, Cotizaciones e Historial. La Parte 4 la vuelve una lista única.
  - **Productos** es el `CatalogHomeScreen` (antes la pestaña "Inventario").
    **Reportes** ya no es pestaña: se abre desde Más y desde "Ver balance" de Inicio.
  - **Menú rápido** (`QuickMenu`) sigue en el código pero ya no arma la barra; la
    Parte 3 lo reusa como "Accesos" de Inicio.
- 314 pruebas verdes, `flutter analyze` limpio.
- **Pendiente:** revisar a ojo en el navegador (claro/oscuro, teléfono/tablet). El build
  web compila y sirve con `crossOriginIsolated = true`, pero el panel del navegador
  estaba oculto y en ese estado Flutter no termina de arrancar (le pasa igual al build
  anterior), así que no se vio pintado.
- Siguen: Parte 3 Inicio (Por atender + Accesos), 4 Pedidos, 5 Productos, 6 Vender/Cobro,
  7 Tienda web. Una o dos por sesión.

## Rediseño modelo A — parte 3: Inicio (2026-12-11, rama `feat/rediseno-a-p3`)
Sin cambio de esquema. `features/home/inicio_screen.dart`:
- Saludo por nombre + **tarjeta destacada** (`InverseCard`) con Ventas de hoy,
  balance, gastos, "Ver balance" y **Nueva venta**.
- **Por atender** (`features/home/por_atender.dart`, regla pura y probada): apartados
  vencidos (rojo, "Urgente"), recolecciones nuevas (azul, "Nuevo"), apartados por
  vencer (≤ 2 días), notas de servicio **sin cobrar** y productos con poco stock.
  Cada aviso abre su pantalla. Vacío = "Todo al día".
  - "Notas listas" del diseño se volvió "sin cobrar": no hay estado "lista" sin
    tocar el esquema.
  - Las recolecciones (Supabase) se piden **aparte** con timeout: sin internet el
    resto de Inicio no espera y el aviso simplemente no sale.
- **Accesos** = el viejo Menú rápido (`QuickMenu`), editable con "Editar"
  (`quick_menu_screen.dart`, ahora "Accesos de Inicio"). De fábrica: Vender,
  Cotizar, Clientes, Balance. `accesosVisibles()` ignora ids viejos (como
  `inicio`) y los de dueño para un cajero. `QuickDestination.tab` (un `ShellTab`)
  reemplaza a `tabIndex`; Balance ya abre Reportes encima; se agregaron
  Recolecciones y Notas. **No renombrar ids**: son lo guardado en la base.

## Rediseño modelo A — parte 4: Pedidos (2026-12-11, rama `feat/rediseno-a-p4`)
Sin cambio de esquema. La pestaña Pedidos deja de ser provisional:
`features/home/pedidos_hub_screen.dart` es **una sola lista** de lo que está en
curso — recolecciones abiertas, notas sin cobrar, apartados activos y cotizaciones
abiertas — con chips de filtro y contador (`features/home/pedidos.dart`: regla pura
de conteo, filtro y orden; urgente → nuevo → más reciente).
- Cada tarjeta: tipo · folio, cliente, acción siguiente, estado con color de señal
  (rojo vencido/atrasado, azul recolección nueva, verde lista) e importe ("Resta",
  "Total" o "Por definir").
- **Abre los detalles de siempre, sin reescribirlos**: `LayawayDetailScreen` se
  volvió pública; `QuotesScreen(abrir: id)` y `ServiceNotesScreen(abrir: id)`
  entran a su lista y abren ese detalle; recolecciones usan
  `PickupRequestDetailScreen`.
- **+ Nuevo**: Cotización (salta a Vender en modo cotización), Apartado
  (`LayawaysScreen(nuevo: true)`), Nota (`ServiceNotesScreen(nueva: true)`).
  Historial de ventas = ícono de la barra.
- Las recolecciones se piden aparte (timeout 8 s): sin internet la lista sale sin
  ellas. La pestaña recarga al volver a ella y al regresar de un detalle.

## Rediseño modelo A — parte 5: Productos (2026-12-11, rama `feat/rediseno-a-p5`)
Sin cambio de esquema. `features/catalog/catalog_home_screen.dart` junta catálogo
e inventario:
- Arriba **Recibir · Ajustar · Contar** (botones; un cajero los ve deshabilitados,
  como en el panel de Inventario de antes).
- Chip **Poco stock (n)** junto a las categorías: usa la **misma regla** que la
  pantalla de Stock bajo (`lowStockVariants`, punto de reorden por variante), no el
  viejo "≤ 3" fijo; la píldora roja de cada producto también.
- Categorías, Importar, Umbral de mayoreo y Compartir la tienda pasan al menú ⋮.
- **Etiquetas** se siguen imprimiendo desde la ficha de cada producto: no hay
  pantalla de etiquetas en lote y hacerla no entraba en esta parte.
- `InventoryHomeScreen` sigue viva (la abre la barra de Vender), pero ya no es
  un botón de Productos.

## Rediseño modelo A — parte 6: Vender y Cobro (2026-12-11, rama `feat/rediseno-a-p6`)
Sin cambio de esquema y **sin tocar `checkout`**: es acomodo.
- Arriba de la vitrina, un `SegmentedButton` **Venta | Cotización** (`_modeSwitch`).
  Cambia el mismo `_quoteMode` que elige la hoja "Nueva venta"; no toca el carrito.
- La barra de Vender quedó en **Cliente · Buscar · ⋮**. El ⋮ es igual en tablet y
  teléfono: Devoluciones (antes sin entrada desde Vender), Tarjetas de regalo,
  Apartados, Cotizaciones, Stock bajo (n) e Inventario. El número de stock bajo
  va como insignia del ⋮.
- Teléfono: abajo **total + "Ver carrito (n)"** (toca y abre la hoja) y el botón
  del modo. La hoja del carrito trae Cotizar · Apartar · Cobrar.
- Tablet: al pie del carrito Cotizar/Cobrar (el del modo, grande) + **Apartar**.
- **Apartar** manda el carrito a `NewLayawayScreen` (ya pública, con
  `initialItems: List<LayawayDraftItem>`): cliente y anticipo se capturan allá, con
  la regla de siempre. El carrito se vacía solo si el apartado se guardó. Va con
  el **precio unitario efectivo** (mayoreo incluido); un descuento por línea **no**
  viaja (el apartado no tiene descuentos).
- `test/vender_test.dart` (5).

## Rediseño modelo A — parte 7: Tienda web (2026-12-11, rama `feat/rediseno-a-p7`)
Solo `web-catalogo/` (estático, sin build). Sin cambio de Supabase.
- **Blanco y negro, claro u oscuro según el teléfono** (`prefers-color-scheme`),
  pero **solo en la tienda**: `<body class="store">` y las reglas cuelgan de
  `body.store`. La tarjeta y la recolección heredan `styles.css` y se ven igual que
  antes (los tokens nuevos —`--surface`, `--fill`, `--inverse`, `--success`,
  `--danger`…— traen los valores de siempre en `:root`), incluido el rojo de
  Promociones de la tarjeta. Ya no queda color fijo en `styles.css` salvo el verde
  de WhatsApp y la palomita blanca sobre verde.
- El logo es negro: en oscuro va con `filter: invert(1) hue-rotate(180deg)`.
- **Tarjeta destacada "Limpieza a domicilio"** (`.feature`) antes de las
  categorías, a `recoleccion/`. No hay pestaña aparte de limpieza.
- **Categorías pegadas** bajo la barra superior al bajar.
- **Barra fija "Ver mi pedido (n) · $total"** (`#orderBar`), aparece con el
  carrito y abre la misma hoja que el carrito de arriba (`renderCartCount`).
- La compra en 3 pasos y el mayoreo por tarjeta ya existían; no se tocaron.
- Visto en el navegador (375 px, claro y oscuro) contra el catálogo real, solo
  lectura, sin errores de consola. **No desplegado.**

## Orden mínimo para operar
Fases 1 → 2 → 3 → 4 → 5 dan una tienda vendiendo con corte de caja. La 6 y 7 se piden la
primera semana. La 8 (respaldo robusto) es la red de seguridad.

## Documentos
- `docs/decisiones.md` — las decisiones de Fase 0 con su justificación y los TBD.
- `docs/plan-fases.md` — el plan de construcción por fases, adaptado a Flutter.
- `docs/supabase-setup.md` — cómo dejar listo el respaldo en la nube (Fase 8).
- `docs/produccion.md` — Fase 11: firma release, monitoreo, respaldo, contingencia, checklist.
- `docs/aviso-privacidad.md` — aviso LFPDPPP simplificado para el mostrador.
- `docs/guia-rapida.md` — guía de una página para la caja.
- `docs/manual.html` — **manual completo con capturas** (puesta en marcha + uso de todo).
  Generado con capturas reales; publicado como Artifact para ver/compartir/imprimir.

## Estado operativo (2026-08-29)
Esquema local **v18**. Migraciones de Supabase **0001–0009** (la `0009` **pendiente de
aplicar** en `shelbys`, ver la sección de mayoreo arriba). Suite **298 pruebas**,
`flutter analyze` limpio.

`0007` y `0008` **ya están aplicadas** en el proyecto `shelbys` (20 ago 2026, por la
Management API). Verificado corriendo `publish_catalog` con el secreto REAL y el catálogo
publicado como carga: 75 productos, 75 variantes, 74 fotos, 6 anuncios, 5 categorías, sin
error — no con un secreto inválido, que no prueba nada (ver la sección de la tarde que la
tienda no publicaba).

**Tres superficies en vivo:** APK Android (mostrador), **POS web** `shelby-pos.pages.dev`
(provisional para el iPhone del cliente mientras sale la licencia de Apple — él paga los
$99) y la **tienda** `shelby-caps.pages.dev`.

Respaldo en la nube (Fase 8) **confirmado funcionando por el dueño** (SQL aplicado en dev y
prod; sube y restaura). App fluida en release. El catálogo **arranca vacío** (semilla sin
productos demo).

Pendientes del dueño:
- **Terminar de capturar y publicar la tarjeta digital** (Admin → Tarjeta digital): el
  dueño ya empezó a llenarla y publicó, pero el bug de portada/foto (ver arriba,
  2026-08-20) le impedía volver a entrar a editarla — ya está corregido, falta que
  confirme que ahora sí carga y siga capturando el resto (redes, pagos, promociones).
- **Cargar inventario y fotos reales** (o importar CSV/Excel).
- **Credenciales de Mercado Pago** + desplegar las Edge Functions y prender `MP_ENABLED`;
  el andamiaje ya está. Cobro con **Mercado Pago Point** sigue sin arrancar.
- DSN de Sentry (opcional).

Pendientes de hardware: **probar impresora ESC/POS** (usar Admin → Impresoras & Tickets) y
etiquetadora ZPL.

Diferidos: traspasos multisucursal, login de negocio (Supabase Auth).

**Verificar tras cada despliegue del POS web:** `crossOriginIsolated` debe ser `true` en la
consola del navegador. Si es `false`, el POS web vuelve a perder datos — ver la sección de
durabilidad.

Pendiente menor sin decidir: `web/index.html` todavía dice `pos_boutique` en `<title>` y en
`apple-mobile-web-app-title`. Es lo que se ve en la pestaña antes de que cargue Flutter y el
nombre que queda si el cliente agrega el POS a su pantalla de inicio.

## Nota de servicio estilo "recibo" + precio por pieza + fecha de entrega (2026-11-29, en `main`)
El cliente mandó de referencia el ticket de otro negocio de limpieza de tenis y pidió
ese formato. Esquema **v21** (migración v20→v21 idempotente,
`_addServiceDeliveryDateIfMissing`): `service_notes.delivery_date` (solo el día).

- **Cada pieza lleva su servicio y su precio** (`ServiceItem.service` / `priceCents`,
  por unidad, dentro de `items_json` como `service` / `price`). Antes había un solo
  precio por nota y la cajera escribía "Servicio de limpieza" en notas adicionales.
  El servicio sale prellenado con `kDefaultServiceName` ("Servicio de limpieza"): hoy
  es el único que ofrece el negocio, pero es texto libre por si algún día cobra otro.
- **El total es la suma** (`serviceItemsTotal`): precio × cantidad de cada pieza. Si
  **alguna** pieza no tiene precio el total es nulo (= por definir; sumar solo las que
  tienen haría parecer completo un total que no lo es). Si **ninguna** tiene precio se
  respeta el `priceCents` que manda el llamador: así una nota vieja de un solo total
  no pierde su precio al corregirla (`_legacyTotal` en el formulario).
- Nota vieja de **una** pieza (qty 1) sin `items_json`: su precio único se le asigna a
  esa pieza en `serviceNoteItems`.
- **La nota impresa** (`ServiceNoteTicket`): logo, dirección y WhatsApp centrados →
  **total en grande** → folio/fecha/atendió/cliente → *Fecha de entrega* → un renglón
  por pieza (servicio + importe, `n × precio`, descripción en cursiva) → Total → notas
  adicionales → leyenda. Separadores punteados. El título de texto bajo el logo se
  quitó: el logo ya dice SHELBY CAPS.
- **Fecha en español a mano** (`fechaEntregaLarga`: "Miércoles 02 de diciembre"): la
  app no llama a `initializeDateFormatting`, y un `DateFormat('EEEE','es')` truena.
- **Cobro**: si el monto cobrado es exactamente la suma por pieza, el ticket de venta
  lleva un renglón por pieza; si cambió al cobrar, un solo renglón (repartir la
  diferencia entre piezas sería inventar precios).
- Formulario: por pieza, campo *Servicio* y *Precio por pieza*; total en vivo; selector
  de fecha de entrega con botón de quitar. Detalle de la nota muestra lo mismo.
- 9 pruebas nuevas en `test/nota_precio_por_pieza_test.dart`; `vista_nota_test` ahora
  genera una muestra con dos piezas, precios y fecha. 310 pruebas verdes, analyze limpio.

## Buscador de Vender y Catálogo (2026-11-30, en `main`)
El cliente reportó "el buscador de productos no funciona". En Vender, "Escanea o busca
(+ Enter)" **solo resolvía códigos de barras exactos**: escribir un nombre daba "Código sin
resultado". Sin cambio de esquema.
- `core/search_text.dart`: `normalizeSearch` (minúsculas, sin acentos) y `matchesSearch`
  (todas las palabras, en cualquier orden y campo). Úsalo en cualquier buscador nuevo.
- `CatalogRepository.productSearchIndex()`: texto por producto con nombre, marca,
  descripción, categoría, SKU, talla, color y códigos de barras.
- **Vender**: el campo ("Busca o escanea") filtra la vitrina mientras se teclea, respetando
  la categoría elegida. Enter: si es código → agrega directo como antes; si hay un solo
  resultado → abre ese producto; si no hay → aviso. La vitrina ya no consulta la base por
  categoría: carga todo una vez y filtra en memoria.
- **Catálogo**: mismo filtro (antes solo nombre).
- `test/buscador_test.dart` (4 pruebas). 327 verdes, analyze limpio.

## Login con correo y contraseña + sincronización por versión (2026-11-30, en `main`)
Pedido del dueño: entrar "como en CloudFix" (correo y contraseña) para poder usar
otro equipo de vez en cuando. **No es para cobrar en dos equipos a la vez.**

- **La puerta es la cuenta** (`features/auth/account_login_screen.dart`): con nube y
  sin sesión, `_RootGate` muestra correo + contraseña (y "Primera vez: crear la cuenta
  del negocio"). La sesión la guarda Supabase en el equipo. Con sesión, `main()` entra
  directo como el dueño (`AuthController.loginAsOwner`, primer admin activo) y **no**
  obliga a cambiar el PIN de fábrica (`viaAccount`). Los PIN siguen para autorizar.
  "Sin internet: entrar con PIN" es la salida local-first.
- **Sincronización por versión** (`CloudBackupService.syncWithCloud`): junto a
  `u/<uid>/boutique.sqlite` vive `u/<uid>/meta.json` `{rev, device, at}`. Cada equipo
  guarda **fuera de su base** (`deviceKvGet/Set`: `sync_state.json` en nativo,
  `localStorage` en web) con qué `rev` se sincronizó y si tiene cambios sin subir
  (`sync_dirty`, puesto por `tableUpdates()` de drift, ignorando `app_settings`). La
  regla vive en `decideSync` (pura, probada en `test/cuenta_sync_test.dart`): nunca baja
  encima de cambios sin subir ni de un equipo con datos que nunca se sincronizó — ahí
  pregunta (`sync_conflict_dialog.dart`).
- **Nada se pierde:** antes de que una copia pise a otra, la reemplazada va con fecha a
  `u/<uid>/history/` (`nube-antes-de-subir-…`, `equipo-antes-de-bajar-…`).
- **Cuentas de antes** (respaldo sin `meta.json`, p. ej. la del cliente del 13 sep
  2026): `legacyRev`. Si el equipo tiene datos, gana el equipo (en web el respaldo solo
  subía con el botón) y la copia vieja pasa al historial.
- **Cuándo se sincroniza:** al arrancar (antes de `runApp`), al iniciar sesión y al
  volver a la app (`HomeScreen.didChangeAppLifecycleState`). Subir: en nativo 8 s
  después del último cambio; en **web** al salir de la app (subir cierra la base y
  recarga), y **no** si hay carrito a medio armar.
- **Nativo se reinicia en caliente** tras bajar: `main()` → `_bootstrap()`, que
  `CloudBackupService.onRestart` vuelve a llamar con la base nueva.
- "Empezar de cero" (web) olvida `sync_rev`/`sync_dirty`: con la cuenta iniciada, al
  reabrir vuelve a bajar los datos de la cuenta (no sube una base vacía encima).
- **SQL `0015_backups_private_accounts.sql`** (**APLICADA** 30 nov 2026 en `shelbys` por la
  Management API): las políticas de 0001 dejaban a `anon` (llave pública) leer y
  sobrescribir TODO el bucket `backups`, incluida la base de la cuenta. 0015 limita `anon`
  a la raíz del bucket. **Trampa encontrada al aplicarla:** en este proyecto las políticas
  viejas se llamaban `shelby anon backups …` (no `boutique …`); las RLS se suman con OR,
  así que hubo que borrarlas también. Verificado con la llave anon: listar/descargar
  `u/<uid>/` → "not found", escribir → 403; la raíz sigue accesible. Ojo al probar: el CDN
  de Storage puede servir una descarga cacheada justo después del cambio — usar `?nc=`.
- Verificado en navegador (build web local con COOP/COEP): pantalla de acceso, error de
  credenciales contra Supabase real, modo crear cuenta y salida por PIN. **No** se probó
  el ciclo subir/bajar con una cuenta real. 323 pruebas verdes, analyze limpio.

## Recolección a domicilio (2026-12-08, en `main`)
Pedido del cliente por WhatsApp: el cliente final llena un formulario, al negocio le llega
el aviso, pasa por las piezas, las limpia y las regresa. Sin cambio de esquema local (vive
en Supabase: la solicitud la crea alguien desde su celular, no el mostrador).

- **Página pública** `web-catalogo/recoleccion/` (`shelby-caps.pages.dev/recoleccion/`),
  enlazada en el pie de la tienda y de la tarjeta. Elige piezas (tenis/gorras/bolsas) con
  stepper, extras por pieza, nombre, WhatsApp, dirección, ubicación (liga o "Mi ubicación"
  por GPS), fecha, horario, entrega a domicilio o en tienda, efectivo/transferencia, notas.
  Total en vivo. Al enviar: folio `#N`, botón **"Enviar por WhatsApp"** con el resumen
  prellenado al número de la tienda, y liga de seguimiento `?id=<uuid>` con el estatus.
  Horarios y aviso de tiempo de entrega en `config.js` → `PICKUP`.
- **SQL `0016_pickup_requests.sql`** (**APLICADA** 8 dic 2026 en `shelbys`):
  `pickup_services` (lista de precios, legible por anon; `price_cents` nulo = bajo
  cotización; `applies_to` limita un extra a una categoría — la suela solo a Tenis),
  `pickup_settings` (recolección gratis desde 5 piezas), `pickup_requests` (RLS sin
  políticas). `create_pickup_request` **recalcula el total en el servidor**; el navegador
  solo muestra una vista previa. `get_pickup_status(uuid)` da al cliente solo lo mínimo
  (sin dirección ni teléfono). `list_pickup_requests`/`set_pickup_status` validan el
  secreto de publicación (mismo patrón que cupones).
- **Precios para cambiarlos**: hoy se editan en la tabla `pickup_services` (no hay pantalla
  en el POS todavía). El seed usa `on conflict do nothing`: re-correr 0016 no los pisa.
- **POS**: Menú → Vender → **Recolecciones** (`pickup_requests_screen.dart` +
  `services/pickup_service.dart`): pendientes/todas, detalle con copiar WhatsApp/dirección/
  ubicación, "Pasar a: <siguiente>", elegir estatus o cancelar. Flujo: recibida → en camino
  → limpieza → lista → en entrega → entregada (sin entrega a domicilio se salta "en
  entrega"). `PickupStatus` en Dart, el `check` del SQL y `STATUSES` de `recoleccion/app.js`
  deben coincidir (lo fija `test/recoleccion_test.dart`).
- Verificado de punta a punta con datos de prueba (página local → Supabase real → POS web
  local → estatus en la liga) y **borrados** después (`truncate ... restart identity`: la
  primera solicitud real será la #1).


## Sincronización: notas y ventas perdidas por caché (2026-12-15, en `main`)
El cliente reportó notas de servicio "que no se registraron". Sí se guardaron: la
sincronización las borró después. `boutique.sqlite` se subía con `max-age=3600` a un
nombre fijo, y al **bajar** el navegador contestaba con una copia de hasta una hora
antes y la instalaba encima. Se perdieron la nota SV-000034 (Isidro, gorras $1,000,
13 dic) y las ventas LUCKY/DB HATS $1,200 (13 dic) y LA CLEEF/DB HATS $1,300 (14 dic);
el resto se volvió a capturar. Copias íntegras en `u/<uid>/history/equipo-antes-de-bajar-*`.
- Arreglo (`a084934`): cada versión se sube además a `u/<uid>/db/<rev>.sqlite` y se baja
  de ahí; toda descarga lleva `cacheNonce`; el nombre fijo sube con `cacheControl: '0'`.
  Se conservan 3 copias por versión (`versionsToPrune`).
- Para revisar una cuenta: listar `storage.objects` del bucket `backups` y abrir las
  copias del historial con sqlite (`service_notes`, `sales`).

## Notas de servicio: anticipo, abonos y estado de pago (2026-12-15, en `main`)
Pedido del cliente: que la nota diga **PENDIENTE DE PAGO / ABONO / PAGADO** y que se
pueda dejar anticipo. Esquema **v22**: tabla `service_note_payments` (`note_id`,
`sale_id`, `amount_cents`), migración v21→v22 con `_createTableIfMissing`.
- Cada anticipo/abono/pago final es una **venta directa** (`sellDirect`): entra al
  corte el día que se recibe. La fila en `service_note_payments` la liga a su nota.
- La nota queda **pagada** cuando el pago final llena `service_notes.sale_id`, como
  antes (así `pendingCount`, Pedidos y Por atender no cambiaron). Un abono que cubre
  lo que resta también la salda.
- Regla pura `servicePayment()` (probada en `test/nota_anticipo_test.dart`). Las notas
  cobradas antes de esto no tienen pagos registrados y salen **PAGADO** sin importe.
- Flujo: al crear la nota pregunta "¿Deja anticipo?" ("Sin anticipo" sigue al papel);
  el detalle tiene **Dejar anticipo/Abonar** y **Cobrar lo que resta**. Tras un abono
  se reimprime la nota con el estado; tras saldar, el ticket de venta como siempre.
- Pedidos muestra "Resta" en las notas con anticipo.
- **Dentro del formulario (mismo día, tras ver el video del cliente):** el anticipo y
  un **descuento $ / %** van en el formulario de la nota, bajo "Total del servicio"
  (antes el anticipo era una hoja aparte tras "Crear nota" y no se encontraba).
  Esquema **v23**: `service_notes.discount_cents` (default 0). Lo que se cobra es
  `serviceNoteNetTotal(note)` = total − descuento; el estado de pago, "Resta",
  Pedidos y la nota impresa (Subtotal / Descuento / Total) usan ese neto. El
  anticipo solo se captura al crear; después se abona desde el detalle.
  `test/nota_formulario_test.dart` llena el formulario de verdad.
- **Trampa de PDF:** la fuente del ticket no trae el signo menos "−" (sale un
  cuadro). En PDFs usar guion normal "-".

## Cancelar notas de servicio (2026-12-15, en `main`)
Esquema **v24**: `service_notes.cancelled_at` / `cancel_reason`. Detalle de la nota →
**Cancelar nota** (solo si no está cobrada completa; gerente/dueño, misma regla que
cancelar venta). La nota no se borra: queda **CANCELADA** con fecha y motivo, sale de
Pedidos, de "Por atender" y de `pendingCount`.
- **Sin anticipo** solo se marca. **Con anticipo** se devuelve con
  `SalesRepository.refundDirect`: una venta de **hoy** sin líneas, total y pagos en
  negativo, por el mismo método por el que entró. Así sale del corte y de las ventas
  **del día en que se cancela**; la venta del anticipo se queda intacta en su día (pedido
  explícito del dueño). El reembolso se liga a la nota como pago negativo (lo pagado
  queda en 0).
- `cancelSale` rechaza folios con total negativo: cancelar un reembolso volvería a meter
  el dinero a la caja.
- `test/nota_cancelar_test.dart`.
