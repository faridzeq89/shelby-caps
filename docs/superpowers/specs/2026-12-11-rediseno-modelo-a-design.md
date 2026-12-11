# Rediseño de interfaz — Modelo A (5 pestañas por tarea)

Fecha: 2026-12-11 · Estado: **borrador para aprobar**
Referencias visuales: lienzo "Shelby Caps — Rediseño de interfaz" y la página
"Shelby Caps · Elige el POS" (el cliente eligió el modelo A ahí).

## Respaldo (hecho antes de tocar nada)
- Tag `respaldo-2026-12-11-antes-rediseno-a` y rama `respaldo/antes-rediseno-a`
  en `faridzeq89/shelby-caps`, ambos en `72ef3af` (el `main` de hoy).
- Volver atrás = compilar/desplegar desde ese tag. El rediseño **no toca el
  esquema de la base** (ver Restricciones), así que una base usada con la versión
  nueva abre igual con la vieja.
- El POS web en Cloudflare Pages guarda cada despliegue: también se puede volver
  al anterior desde su panel sin recompilar.

## Intención
El POS creció a 33 entradas de menú, funciones repetidas en tres lugares y cero
avisos de pendientes. El cliente eligió ordenar todo por **tarea del día** con
una barra fija de 5 pestañas, todo en **blanco y negro** con color solo para
avisar, y con **modo oscuro**.

**Éxito:** lo diario (vender, ver pedidos, ver existencias) a un toque desde
cualquier lado; lo pendiente se ve en Inicio sin ir a buscarlo; ninguna función
vive en dos lugares.

**Anti-metas:** perder datos o romper el respaldo/sincronización; que el cajero
pierda un carrito a medias por cambiar de pestaña; que la tablet se vea como un
teléfono estirado.

## Enfoques considerados
| | Modelo | Gana | Cuesta |
|---|---|---|---|
| **A (elegido)** | 5 pestañas: Inicio · Vender · Pedidos · Productos · Más | todo a 1 toque, avisos visibles, sin duplicados | el dueño ya no arma la barra |
| B | Inicio en mosaicos, sin barra | fácil de explicar | cada cambio pasa por Inicio (10 toques vs 6) |
| C | Abre en Vender, solo reagrupar el menú | cambio mínimo | no resuelve avisos ni catálogo/inventario separados |

Elegido por el cliente en la página de comparación.

## Lo decidido

### 1. Sistema visual: blanco y negro + oscuro
- Paleta fija en blanco y negro; color **solo como señal**: verde = bien,
  rojo = atención, azul = nuevo. Tokens = los del lienzo (claro: fondo
  `#F4F4F5`, superficie blanca, tinta `#0A0A0A`; oscuro: fondo `#0A0A0A`,
  superficie `#18181B`, tinta `#FAFAFA`).
- Sigue viviendo en `palette.dart` / `theme.dart` / `ui_kit.dart` /
  `palette_settings.dart`; ninguna pantalla define colores.
- **Ajustes → Colores** pasa a **Apariencia: Claro / Oscuro / Igual que el
  teléfono**. Se deja de usar `theme_seed`; se agrega `theme_mode` en
  `app_settings` (sin migración). Si existe el `theme_dark` viejo, se respeta
  como valor inicial.
- `paleta_test.dart` deja de probar 12 semillas y prueba las dos paletas fijas
  (texto, texto secundario, botón y las tres señales, en ambos modos).
- Cambia la regla "el color lo elige el dueño" de CLAUDE.md.

### 2. Barra de 5 pestañas (teléfono) / barra lateral (tablet y PC)
- Inicio · Vender · Pedidos · Productos · Más. Fija, siempre visible, con
  contador rojo en Pedidos (azul si lo nuevo es una recolección).
- Ancho ≥ 840 px: la misma navegación como barra lateral (como en el lienzo).
- Las 5 son pestañas del `IndexedStack`: **el carrito se conserva** al cambiar.
- **Menú rápido desaparece**; su lugar lo toma "Accesos" en Inicio (abajo). El
  menú lateral (☰) desaparece: todo lo que tenía vive en una pestaña o en Más.

### 3. Inicio
- Saludo + tarjeta negra "Ventas de hoy" con botón **Nueva venta**.
- **Por atender**: avisos que llevan directo a su pantalla — recolecciones
  nuevas, apartados que vencen pronto o vencidos, gorras con poco stock, notas
  de servicio listas. Vacía = "Todo al día" (no se esconde).
- **Accesos**: fila de atajos elegidos por el dueño (lo que era Menú rápido),
  editable con un botón "Editar". Reusa la lista de destinos de hoy.

### 4. Vender + Cobro
- Igual que hoy en lógica (no se toca `checkout`). Cambia el arreglo: control
  Venta/Cotización arriba, botón Cliente, buscador + escáner, chips, vitrina,
  barra inferior "Ver carrito · Cobrar".
- Cobro: hoja con líneas, aviso de mayoreo en verde, total grande, formas de
  pago, **Cobrar** + **Apartar** + **Guardar cotización** a la vista.
- Devoluciones y Tarjetas de regalo: en el menú ⋮ de Vender.

### 5. Pedidos (nueva)
Una lista de **todo lo que está en curso**, con filtros y contador:
recolecciones, notas de servicio, apartados, cotizaciones (+ pedidos web cuando
se active Mercado Pago). Cada tarjeta: tipo, folio, cliente, estado (color de
señal), importe y su acción siguiente. **+ Nuevo** (cotización, apartado, nota).
**Historial** = ventas cerradas. Pedidos es una lista que **abre las mismas
pantallas de detalle de hoy**: no se reescriben.

### 6. Productos (catálogo + inventario juntos)
Lista de gorras **con su existencia**, buscador, filtros (categoría, **Poco
stock**), y arriba Recibir · Ajustar · Contar · Etiquetas. Tocar una gorra abre
su ficha (la de hoy). Categorías e Importar quedan en el menú ⋮ de Productos.

### 7. Más (reemplaza menú lateral, Admin y Menú rápido)
Encabezado con usuario y estado del respaldo + Cerrar sesión. Grupos:
- **Dinero**: Corte de caja, Gastos, Reportes, IVA, Tarjetas de regalo.
- **Clientes**: Clientes, Puntos, Cupones, Proveedores.
- **Tienda en línea**: Anuncios, Tira, Envío, Publicación, Tarjeta digital.
- **Negocio**: Usuarios, Acceso, Cuenta, Impresoras y tickets, Reconciliación.
- **Este aparato**: Apariencia, Respaldo, Empezar de cero / Pasar a la app
  (solo web).
Respeta roles como hoy (un cajero no ve lo que hoy no ve).

### 8. Tienda web
Lo propuesto en el lienzo: encabezado compacto con buscador, un carrusel,
categorías pegadas arriba, tarjeta destacada "Limpieza a domicilio", mayoreo en
cada tarjeta, barra fija "Ver mi pedido", compra en 3 pasos. En blanco y negro,
claro u oscuro según el teléfono del visitante.

## Restricciones
- **Sin cambio de esquema** de Drift ni de Supabase. Ajustes nuevos en
  `app_settings`. (Así el respaldo sirve para volver.)
- Reglas del kit: colores, radios y dinero solo desde el kit; lo que falte se
  agrega al kit.
- `flutter analyze` limpio y todas las pruebas verdes en cada parte; las pruebas
  que dependan de la barra vieja o del menú lateral se reescriben, no se borran.
- Verificar en el POS web local (`pos-web`, entrar con PIN) en teléfono y
  tablet, claro y oscuro. Rendimiento se juzga en release.
- No desplegar sin preguntar. No probar con la cuenta real del cliente.

## Orden de implementación (una parte = un commit verificable)
1. **Tema** blanco y negro + Apariencia claro/oscuro/automático.
2. **Shell**: 5 pestañas / barra lateral; Más con los grupos.
3. **Inicio** con Por atender y Accesos.
4. **Pedidos** unificado.
5. **Productos** unificado.
6. **Vender y Cobro** reacomodados.
7. **Tienda web**.

Las partes 1–2 dejan la app usable de punta a punta; de ahí cada parte se puede
entregar por separado. Por la regla de "una fase por sesión", 1–2 partes por
sesión.

## Decido yo (para revisar)
- "Apartado por vencer" = vence en ≤ 2 días.
- Corte teléfono / barra lateral: 840 px.
- Apariencia de fábrica: **Igual que el teléfono**.
- Tienda web: sin pestaña propia de limpieza; tarjeta destacada + enlace en el
  menú.

## Queda al constructor
Íconos exactos, textos de estados vacíos, animaciones, y cómo se reacomodan las
pantallas de detalle internas mientras respeten el kit.
