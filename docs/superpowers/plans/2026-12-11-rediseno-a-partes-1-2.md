# Rediseño modelo A — Partes 1 y 2 (tema B/N + barra de 5 pestañas) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** La app queda en blanco y negro con modo claro/oscuro/automático y se navega con 5 pestañas fijas (Inicio · Vender · Pedidos · Productos · Más), sin menú lateral.

**Architecture:** La paleta deja de derivarse de una semilla y pasa a dos paletas fijas (`Palette.light` / `Palette.dark`); `PaletteSettings` guarda solo el modo y `MaterialApp` recibe `theme` + `darkTheme` + `themeMode`. El shell (`HomeScreen`) conserva el `IndexedStack` con 5 páginas; la barra es una lista fija (`shellTabs`) dibujada abajo en teléfono y como barra lateral desde 840 px. "Más" es una pantalla de grupos generada por una función pura (`masSections`) que replica los permisos del menú lateral, que se elimina.

**Tech Stack:** Flutter, provider, drift (`app_settings`), flutter_test.

**Spec:** `docs/superpowers/specs/2026-12-11-rediseno-modelo-a-design.md` (secciones 1, 2 y 7).

## Global Constraints

- Sin cambio de esquema Drift ni Supabase. Ajustes nuevos solo en `app_settings`.
- Colores, radios y dinero solo desde `palette.dart` / `theme.dart` / `ui_kit.dart`. `AppColors` sigue mutable (sin `const`).
- Tokens claro: bg `#F4F4F5`, surface `#FFFFFF`, border `#E4E4E7`, ink `#0A0A0A`, inkMuted `#52525B`, brand/accent `#0A0A0A`, onAccent `#FFFFFF`, bar `#FFFFFF`, onBar `#0A0A0A`, onBarMuted `#52525B`, success `#15803D`, danger `#DC2626`, info `#2563EB`.
- Tokens oscuro: bg `#0A0A0A`, surface `#18181B`, border `#27272A`, ink `#FAFAFA`, inkMuted `#A1A1AA`, brand/accent `#FAFAFA`, onAccent `#0A0A0A`, bar `#0A0A0A`, onBar `#FAFAFA`, onBarMuted `#A1A1AA`, success `#4ADE80`, danger `#F87171`, info `#60A5FA`.
- Corte teléfono / barra lateral: ancho ≥ 840 px.
- Apariencia de fábrica: "Igual que el teléfono" (`ThemeMode.system`).
- `flutter analyze` limpio y `flutter test` completo verde al cerrar cada tarea.
- No desplegar ni hacer push sin preguntar. No probar con la cuenta real del cliente.

## Review Focus

- Dueño que ya tenía `theme_dark=false` guardado: al actualizar abre en **claro**, no en automático. (Test en Task 1.)
- Un `theme_mode` basura en la base (`"azul"`): cae a automático sin tronar. (Test en Task 1.)
- Cambiar de pestaña con carrito a medias: el carrito sigue al volver a Vender. (Test en Task 4.)
- Cajero: en Más no ve Usuarios, Respaldo, Gastos ni nada que hoy solo ve el admin. (Test en Task 3.)
- "Pasar a venta" de una cotización (`SaleHandoff`) sigue saltando a Vender (índice 1). (Test en Task 4.)

## Orden de ejecución
Task 1 → Task 2 → Task 3 → Task 4 → Task 5. (Más existe antes de quitar el menú lateral.)

---

### Task 1: Paleta blanco y negro + modo de apariencia

**Files:**
- Modify: `lib/core/palette.dart` (quitar `fromSeed`, `seed`, `_signalAwayFrom`, alternativas de semáforo y `paletteSuggestions`; agregar `light`/`dark` e `info`)
- Modify: `lib/core/ui_kit.dart` (`AppColors.info`; valores iniciales = paleta oscura; `apply` copia `info`)
- Modify: `lib/core/theme.dart` (`buildAppTheme(Palette p)`)
- Modify: `lib/services/palette_settings.dart`
- Modify: `lib/app.dart:81-87`
- Modify: `lib/features/admin/palette_screen.dart` (ahora "Apariencia")
- Test: `test/paleta_test.dart` (reescrito)

**Interfaces:**
- Produces:
  - `static const Palette light`, `static const Palette dark` en `Palette`; campo nuevo `final Color info`; se quita `seed`.
  - `ThemeData buildAppTheme(Palette p)`.
  - `enum AppearanceMode { light, dark, system }` (en `palette_settings.dart`).
  - `PaletteSettings`: `AppearanceMode get mode`, `ThemeMode get themeMode`, `Future<void> setMode(AppearanceMode m)`, `Future<void> load()`, `static const modeKey = 'theme_mode'`.
  - `AppColors.info` (azul = nuevo).

- [ ] **Step 1: Reescribir `test/paleta_test.dart`**

Un `group` por cada `p` en `[Palette.light, Palette.dark]`:
- `contraste(p.ink, p.bg) > 7` y `contraste(p.ink, p.surface) > 7`
- `contraste(p.inkMuted, p.bg) > 4.5` y `contraste(p.inkMuted, p.surface) > 4.5`
- `contraste(p.onAccent, p.brand) > 7` y `contraste(p.onBar, p.bar) > 7`
- `success`, `danger`, `info`: `> 4.5` contra `p.bg` y contra `p.surface`
- `contraste(p.border, p.bg) > 1.1`
- `buildAppTheme(p).colorScheme.brightness == (p.dark ? Brightness.dark : Brightness.light)` y `scaffoldBackgroundColor == p.bg`

Grupo `PaletteSettings` (con `AppDatabase(NativeDatabase.memory())`):
- `'de fábrica sigue al teléfono'`: sin nada guardado → `mode == AppearanceMode.system`, `themeMode == ThemeMode.system`.
- `'respeta el theme_dark viejo'`: `theme_dark='false'` → `light`; `'true'` → `dark`.
- `'theme_mode gana sobre theme_dark'`: `theme_mode='dark'` + `theme_dark='false'` → `dark`.
- `'un valor basura cae a automático'`: `theme_mode='azul'` → `system`.
- `'setMode persiste'`: `setMode(light)`, nueva instancia, `load()` → `light`.

- [ ] **Step 2: Correr y ver que falla**

Run: `flutter test test/paleta_test.dart`
Expected: FAIL (no existen `Palette.light`, `AppearanceMode`).

- [ ] **Step 3: Implementar**

- `palette.dart`: dos `static const Palette` con los tokens de Global Constraints; conservar `luminance`, `contrast`, `readableOn`, `inkFor`.
- `theme.dart`: brillo según `p.dark`; `ColorScheme` construido a mano (`primary: p.brand`, `onPrimary: p.onAccent`, `error: p.danger`, `surface: p.surface`, `onSurface: p.ink`) — sin `ColorScheme.fromSeed`, que mete tintes de color.
- `palette_settings.dart`: `load()` lee `theme_mode` (`light|dark|system`); si falta, usa `theme_dark` (`'true'`→dark, `'false'`→light); si falta todo, `system`. `setMode` guarda solo `theme_mode`. No borra `theme_seed` ni `theme_dark` (para que el respaldo pueda volver a la versión vieja).
- `app.dart`: `MaterialApp(theme: buildAppTheme(Palette.light), darkTheme: buildAppTheme(Palette.dark), themeMode: settings.themeMode, builder: ...)`; el `builder` hace `AppColors.apply(Theme.of(context).brightness == Brightness.dark ? Palette.dark : Palette.light)` antes de devolver el hijo, para que las pantallas que leen `AppColors` directo sigan la paleta efectiva.
- `palette_screen.dart`: título "Apariencia"; tres opciones: Claro / Oscuro / Igual que el teléfono → `setMode`.
- Reemplazar cualquier uso de `paletteSuggestions`, `Palette.fromSeed`, `.seed`, `settings.dark`, `settings.palette` (`grep -rn` en `lib` y `test`).

- [ ] **Step 4: Verificar**

Run: `flutter test test/paleta_test.dart && flutter analyze`
Expected: PASS y `No issues found!`

- [ ] **Step 5: Suite completa**

Run: `flutter test`
Expected: todo verde (una prueba que comparaba contra el vino se ajusta a `Palette.dark/light`).

- [ ] **Step 6: Commit**

```bash
git add lib/core/palette.dart lib/core/ui_kit.dart lib/core/theme.dart lib/services/palette_settings.dart lib/app.dart lib/features/admin/palette_screen.dart test/paleta_test.dart
git commit -m "feat(tema): blanco y negro con apariencia clara, oscura o automática"
```

---

### Task 2: Pestañas fijas del shell + Pedidos provisional

**Files:**
- Create: `lib/features/home/shell_tabs.dart`
- Create: `lib/features/home/pedidos_hub_screen.dart`
- Test: `test/shell_tabs_test.dart`

**Interfaces:**
- Produces:
  - `enum ShellTab { inicio, vender, pedidos, productos, mas }` (`index` = posición en el `IndexedStack`; `vender.index == 1`).
  - `class ShellTabInfo { final ShellTab tab; final String label; final IconData icon; final IconData selectedIcon; }` y `const List<ShellTabInfo> shellTabs` en ese orden, labels `Inicio`, `Vender`, `Pedidos`, `Productos`, `Más`.
  - `const double kSideRailBreakpoint = 840;`
  - `class PedidosHubScreen extends StatelessWidget` (provisional hasta la Parte 4): título "Pedidos", `SurfaceCard`s que abren Recolecciones (`PickupRequestsScreen`), Notas de servicio (`ServiceNotesScreen`), Apartados (`LayawaysScreen`), Cotizaciones (`QuotesScreen`), Historial de ventas (`SalesHistoryScreen`).

- [ ] **Step 1: Test** `test/shell_tabs_test.dart`
  - `'son cinco y en el orden del modelo A'`: labels == `['Inicio','Vender','Pedidos','Productos','Más']`.
  - `'Vender sigue en el índice 1'`: `ShellTab.vender.index == 1`.
  - `testWidgets('Pedidos muestra las cinco listas de hoy')`: montar `PedidosHubScreen` → cada uno de los cinco títulos `findsOneWidget`.
- [ ] **Step 2: Correr** `flutter test test/shell_tabs_test.dart` → FAIL.
- [ ] **Step 3: Implementar** con primitivos del kit (`SurfaceCard`, `SectionHeader`).
- [ ] **Step 4: Correr** → PASS; `flutter analyze` limpio.
- [ ] **Step 5: Commit**

```bash
git add lib/features/home/shell_tabs.dart lib/features/home/pedidos_hub_screen.dart test/shell_tabs_test.dart
git commit -m "feat(shell): pestañas del modelo A y Pedidos provisional"
```

---

### Task 3: Pantalla Más con grupos y permisos

**Files:**
- Create: `lib/features/home/mas_screen.dart`
- Test: `test/mas_test.dart`

**Interfaces:**
- Produces:
  - `class MasItem { final String id; final String label; final IconData icon; final Widget Function() builder; }`
  - `class MasSection { final String title; final List<MasItem> items; }`
  - `List<MasSection> masSections({required bool isAdmin, required bool isWeb})` (pura, sin `BuildContext`; omite secciones vacías).
  - `class MasScreen extends StatelessWidget`: encabezado con nombre + rol ("Propietario"/"Cajero") + estado del respaldo de `CloudBackupService`; secciones con `SectionHeader` + `SurfaceCard`; botón "Cerrar sesión" con la misma confirmación y lógica que `_confirmLogout` de `app_drawer.dart` (incluido `signOutAccount` si hay cuenta).

Contenido (id → pantalla):
- **Todos:** Dinero: `corte` CashSessionScreen, `reportes` ReportsScreen, `regalo` GiftCardsScreen · Clientes: `clientes` CustomersScreen.
- **Solo admin, además:** Dinero: `gastos` ExpensesScreen, `iva` TaxSettingsScreen · Clientes: `puntos` LoyaltyConfigScreen, `cupones` CouponsScreen, `proveedores` SuppliersScreen · Tienda en línea: `anuncios` BannersScreen, `tira` StoreTickerScreen, `envio` ShippingFeeScreen, `publicacion` PublishSettingsScreen, `tarjeta` BusinessCardScreen · Negocio: `usuarios` UsersScreen, `acceso` AccessScreen, `cuenta` AccountScreen, `impresoras` PrintersScreen, `reconciliacion` ReconciliationScreen, `prueba` DemoCatalogScreen · Este aparato: `apariencia` PaletteScreen, `respaldo` CloudBackupScreen, y si `isWeb`: `migrar` MigrateToAppScreen, `cero` FactoryResetScreen.
- "Menú rápido" no aparece (lo reemplaza Accesos, Parte 3).

- [ ] **Step 1: Test** `test/mas_test.dart`
  - `'el cajero no ve nada de administración'`: ids de `masSections(isAdmin: false, isWeb: true)` no contienen ninguno de `usuarios, respaldo, gastos, iva, cuenta, acceso, cero, migrar, anuncios, apariencia`; sí `corte, reportes, regalo, clientes`.
  - `'el admin ve los cinco grupos'`: títulos == `['Dinero','Clientes','Tienda en línea','Negocio','Este aparato']`.
  - `'Empezar de cero y Pasar a la app solo en web'`: `isWeb: false` sin `cero`/`migrar`; `true` con ambos.
  - `'ninguna sección vacía'` en las 4 combinaciones.
  - `'cada id aparece una sola vez'` (admin + web).
  - `'nada del menú lateral se queda sin lugar'`: el `runtimeType` de `item.builder()` para admin+web cubre `CashSessionScreen, GiftCardsScreen, CustomersScreen, LoyaltyConfigScreen, ReportsScreen, ExpensesScreen, PrintersScreen, UsersScreen, AccessScreen, AccountScreen, CloudBackupScreen, ReconciliationScreen, PaletteScreen, TaxSettingsScreen, BannersScreen, StoreTickerScreen, ShippingFeeScreen, CouponsScreen, PublishSettingsScreen, BusinessCardScreen, DemoCatalogScreen, FactoryResetScreen`. (Las de pedidos viven en `PedidosHubScreen`; Catálogo/Inventario es la pestaña Productos.)
- [ ] **Step 2: Correr** → FAIL.
- [ ] **Step 3: Implementar** con primitivos del kit; filas con `Navigator.push`.
- [ ] **Step 4: Correr** `flutter test test/mas_test.dart` → PASS; `flutter analyze` limpio.
- [ ] **Step 5: Commit**

```bash
git add lib/features/home/mas_screen.dart test/mas_test.dart
git commit -m "feat(mas): configuración en cinco grupos con los permisos de siempre"
```

---

### Task 4: HomeScreen con barra de 5 / barra lateral, sin menú lateral

**Files:**
- Modify: `lib/features/home/home_screen.dart`
- Modify: `lib/features/home/inicio_screen.dart` (quitar `onMenu`; `onGoBalance` hace `push` de `ReportsScreen`)
- Modify: `lib/features/sales/sale_screen.dart`, `lib/features/catalog/catalog_home_screen.dart`, `lib/features/reports/reports_screen.dart`, `lib/features/inventory/inventory_home_screen.dart` (quitar `onMenu` y su `leading`)
- Modify: `lib/core/theme.dart` (`navigationBarTheme` / `navigationRailTheme`)
- Delete: `lib/features/home/app_drawer.dart`
- Test: `test/widget_test.dart` (primer test), `test/shell_nav_test.dart` (nuevo)

**Interfaces:**
- Consumes: `shellTabs`, `ShellTab`, `kSideRailBreakpoint`, `PedidosHubScreen` (Task 2); `MasScreen` (Task 3).
- Produces: `IndexedStack` = `[InicioScreen, SaleScreen, PedidosHubScreen, CatalogHomeScreen, MasScreen]`.

- [ ] **Step 1: Tests**
  - `test/widget_test.dart`, primer test: tras PIN de cajero, `Pedidos`, `Productos`, `Más` → `findsWidgets`; `find.byIcon(Icons.menu)` → `findsNothing`; tocar "Más" → `Usuarios` `findsNothing`, `Cerrar sesión` `findsOneWidget`.
  - `test/shell_nav_test.dart`:
    - `'en teléfono la barra va abajo'`: `tester.view.physicalSize = Size(700, 1400)`, `devicePixelRatio = 1` → `NavigationRail` `findsNothing`; las 5 etiquetas visibles.
    - `'desde 840 px va de lado'`: `Size(1280, 800)` → `NavigationRail` `findsOneWidget`.
    - `'el carrito sobrevive al cambiar de pestaña'`: agregar un producto sembrado (patrón de `test/nueva_venta_test.dart`), tocar "Productos", tocar "Vender" → el renglón sigue.
    - `'pasar una cotización a venta salta a Vender'`: disparar `SaleHandoff` (patrón de `test/servicio_venta_test.dart`) → Vender queda seleccionada.
- [ ] **Step 2: Correr** `flutter test test/widget_test.dart test/shell_nav_test.dart` → FAIL.
- [ ] **Step 3: Implementar**
  - `LayoutBuilder`: `maxWidth >= kSideRailBreakpoint` → `Row[NavigationRail(labelType: all), VerticalDivider(width: 1), Expanded(IndexedStack)]`; si no → `bottomNavigationBar` con la barra propia actual adaptada a `shellTabs` (5 fijas, etiquetas siempre, 10.5 pt). Sin `drawer`.
  - Sin contador en Pedidos todavía (llega en la Parte 3, con datos reales).
  - `_goTab`: Inicio `reload()`, Vender `reloadCatalog()`, Productos re-crea con época (como hoy Inventario). Vender con carrito vacío sigue abriendo "Nueva venta".
  - Estilo de barra/rail desde el tema: seleccionado = píldora `brand` con ícono `onAccent`; no seleccionado = `inkMuted`.
  - `QuickMenu` (servicio, pantalla y su test) **se queda**; ya no arma la barra. La Parte 3 lo reusa como "Accesos".
- [ ] **Step 4: Correr** los dos archivos → PASS; `flutter analyze` limpio.
- [ ] **Step 5: Suite completa** `flutter test` → verde (pruebas que abrían ☰ entran por la pestaña Más).
- [ ] **Step 6: Commit**

```bash
git add -A lib/features/home lib/features/sales/sale_screen.dart lib/features/catalog/catalog_home_screen.dart lib/features/reports/reports_screen.dart lib/features/inventory/inventory_home_screen.dart lib/core/theme.dart test/widget_test.dart test/shell_nav_test.dart
git commit -m "feat(shell): barra de 5 pestañas y barra lateral en tablet; adiós menú lateral"
```

---

### Task 5: Verificación en navegador + CLAUDE.md

**Files:**
- Modify: `CLAUDE.md` ("Sistema visual" reescrita a blanco y negro + Apariencia; sección nueva "Rediseño modelo A — partes 1 y 2": respaldo, decisiones, total de pruebas)

- [ ] **Step 1:** `flutter build web --release --no-web-resources-cdn`; `preview_start` con `pos-web`; entrar con "Sin internet: entrar con PIN" (base local nueva, **no** la cuenta del cliente).
- [ ] **Step 2:** En 375×812 y 1280×800, claro y oscuro (Más → Apariencia): recorrer las 5 pestañas, abrir 3 pantallas de Más, armar un carrito, cambiar de pestaña y volver. Sin errores de consola; captura de cada combinación.
- [ ] **Step 3:** `flutter analyze` limpio y `flutter test` verde; anotar total.
- [ ] **Step 4:** Commit:

```bash
git add CLAUDE.md docs/superpowers
git commit -m "docs: rediseño modelo A partes 1 y 2"
```

- [ ] **Step 5:** Preguntar antes de `git push` y de cualquier despliegue.
