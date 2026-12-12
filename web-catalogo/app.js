/* Tienda web de SHELBY CAPS (solo lectura del catálogo publicado por el POS).
 *
 * El carrito replica la lógica de mayoreo del POS: es UN precio de mayoreo por
 * producto (`wholesale_price_cents`) que se activa por el **total de piezas del
 * carrito** (todos los modelos suman) al llegar al umbral global.
 *
 * El cobro (Mercado Pago) se enchufa en la fase #8: "Continuar al pago" es
 * todavía un marcador. */
(function () {
  "use strict";
  const CFG = window.CATALOGO_CONFIG;
  const HEADERS = {
    apikey: CFG.SUPABASE_ANON,
    Authorization: "Bearer " + CFG.SUPABASE_ANON,
  };

  // ---- Estado ----
  let PRODUCTS = [];
  let VARIANTS = new Map(); // productId -> [variant]
  let WHOLESALE_THRESHOLD = 10; // piezas en el carrito para activar el mayoreo
  let IMAGES = new Map(); // productId -> [url] (posición 0 = principal)
  let CATEGORIES = []; // [{name, position, active}] tal como las publicó el POS
  let categoryFilter = null; // null = todas
  let query = "";
  let sortBy = "none";
  let listView = false;
  let current = null; // producto abierto en la ficha
  let currentVariant = null;
  const cart = new Map(); // variantId -> { qty, variant, product }

  const $ = (id) => document.getElementById(id);

  /** Precio con separador de miles, como el catálogo original ($1,300). */
  function money(cents) {
    const v = Math.round(cents) / 100;
    const s = v.toFixed(v % 1 === 0 ? 0 : 2);
    const [int, dec] = s.split(".");
    return "$" + int.replace(/\B(?=(\d{3})+(?!\d))/g, ",") + (dec ? "." + dec : "");
  }

  function esc(s) {
    return String(s == null ? "" : s).replace(/[&<>"']/g, (m) =>
      ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[m]));
  }

  async function rest(path) {
    const res = await fetch(CFG.SUPABASE_URL + "/rest/v1/" + path, { headers: HEADERS });
    if (!res.ok) throw new Error("HTTP " + res.status);
    return res.json();
  }

  // ---- Reglas de precio (espejo del POS) ----
  /** El mayoreo se activa por el TOTAL de piezas del carrito contra el umbral. */
  function wholesaleActive() {
    return WHOLESALE_THRESHOLD > 0 && cartCount() >= WHOLESALE_THRESHOLD;
  }

  function variantsOf(id) { return VARIANTS.get(id) || []; }
  function imagesOf(id) { return IMAGES.get(id) || []; }
  function stockOf(id) { return variantsOf(id).reduce((s, v) => s + (v.stock || 0), 0); }

  /** Precio de lista del producto: el menor de sus variantes. */
  function priceOf(id) {
    const vs = variantsOf(id);
    return vs.length ? Math.min(...vs.map((v) => v.price_cents)) : null;
  }

  // Descuento de OFERTA por producto (misma regla que el POS y el servidor).
  function jsDiscount(cents, kind, value) {
    if (!kind || !value || value <= 0) return cents;
    const off = kind === "percent" ? Math.round(cents * value / 100) : value;
    return Math.max(0, cents - off);
  }
  const offerOf = (product, cents) =>
    jsDiscount(cents, product.discount_kind, product.discount_value);
  const hasOffer = (product) =>
    !!product.discount_kind && (product.discount_value || 0) > 0;

  /** HTML del precio: si hay oferta, muestra el anterior tachado + el de oferta. */
  function priceHtml(product, origCents) {
    const offer = offerOf(product, origCents);
    if (hasOffer(product) && offer < origCents) {
      return '<p class="price"><span class="was">' + money(origCents) +
        '</span> <span class="now">' + money(offer) + "</span></p>";
    }
    return '<p class="price">' + money(origCents) + "</p>";
  }

  function pricedCart() {
    const active = wholesaleActive();
    const lines = [];
    for (const entry of cart.values()) {
      const w = entry.product.wholesale_price_cents;
      const useW = active && w != null;
      const orig = entry.variant.price_cents;
      // Mayoreo gana; si no, aplica el descuento de oferta del producto.
      const unit = useW ? w : offerOf(entry.product, orig);
      lines.push({
        ...entry, unit, orig, wholesale: useW,
        offer: !useW && unit < orig,
        lineTotal: unit * entry.qty,
      });
    }
    return lines;
  }

  const cartCount = () => [...cart.values()].reduce((n, e) => n + e.qty, 0);
  const cartTotal = () => pricedCart().reduce((s, l) => s + l.lineTotal, 0);

  // Costo de envío a domicilio: lo publica el POS (business_card.shippingCents);
  // solo aplica si el cliente eligió "Envío a Domicilio". `orderTotal` es lo que
  // de verdad se cobra (productos + envío).
  let SHIPPING_CENTS = 0;
  let FREE_SHIP_CENTS = 0; // envío gratis desde este total de productos (0 = no)
  const shippingFee = () => {
    if (!isDelivery() || SHIPPING_CENTS <= 0) return 0;
    if (FREE_SHIP_CENTS > 0 && cartTotal() >= FREE_SHIP_CENTS) return 0;
    return SHIPPING_CENTS;
  };

  // Cupón de descuento aplicado (validado contra el servidor). Descuenta sobre
  // el subtotal de productos; el cobro lo revalida y lo aplica de verdad.
  let COUPON = null; // { code, kind, value }
  const couponDiscount = () => {
    if (!COUPON) return 0;
    const sub = cartTotal();
    const d = COUPON.kind === "percent"
      ? Math.round(sub * COUPON.value / 100)
      : Math.min(COUPON.value, sub);
    return Math.max(0, Math.min(d, sub));
  };

  // Lo que de verdad se cobra: productos − cupón + envío.
  const orderTotal = () => cartTotal() - couponDiscount() + shippingFee();

  function addToCart(product, variant, delta) {
    const cur = cart.get(variant.id);
    const qty = Math.min((cur ? cur.qty : 0) + delta, variant.stock || 0);
    if (qty <= 0) cart.delete(variant.id);
    else cart.set(variant.id, { qty, variant, product });
    renderCartCount();
  }

  function toast(msg) {
    const t = document.createElement("div");
    t.className = "toast";
    t.textContent = msg;
    document.body.appendChild(t);
    setTimeout(() => t.remove(), 1800);
  }

  // ---- Horario de la tienda ----
  /** Marca abierto/cerrado según `OPENING_HOURS` de config.js. */
  function renderShopBar() {
    $("shopName").textContent = CFG.SHOP_NAME || "Catálogo";
    $("footName").textContent = CFG.SHOP_NAME || "";
    document.title = (CFG.SHOP_NAME || "Catálogo") + " | Catálogo Online";
    if (CFG.ADDRESS) $("address").textContent = CFG.ADDRESS;
    else $("address").hidden = true;

    const hours = CFG.OPENING_HOURS;
    if (!hours) { $("shopbar").hidden = true; return; }
    const now = new Date();
    const today = hours[now.getDay()]; // 0 = domingo
    const mins = now.getHours() * 60 + now.getMinutes();
    const toMin = (hhmm) => {
      const [h, m] = hhmm.split(":").map(Number);
      return h * 60 + m;
    };
    const open = !!today && mins >= toMin(today[0]) && mins < toMin(today[1]);
    const fmt = (hhmm) => {
      const [h, m] = hhmm.split(":").map(Number);
      const ap = h >= 12 ? "p. m." : "a. m.";
      const h12 = h % 12 === 0 ? 12 : h % 12;
      return h12 + ":" + String(m).padStart(2, "0") + " " + ap;
    };
    const dias = ["dom", "lun", "mar", "mié", "jue", "vie", "sáb"];
    let text;
    if (open) {
      text = "Abierto hoy, " + fmt(today[0]) + " - " + fmt(today[1]);
    } else {
      // Busca el próximo día con horario para decir cuándo abre.
      let d = now.getDay(), next = null;
      for (let i = 0; i < 8; i++) {
        const cand = hours[(d + i) % 7];
        if (cand && !(i === 0 && mins >= toMin(cand[1]))) { next = [(d + i) % 7, cand]; break; }
      }
      text = next
        ? "Abre " + dias[next[0]] + ", " + fmt(next[1][0]) + " - " + fmt(next[1][1])
        : "Sin horario";
    }
    $("hoursText").textContent = text;
    const badge = $("openBadge");
    badge.textContent = open ? "Abierto" : "Cerrado";
    badge.classList.toggle("open", open);
  }

  // ---- Envíos y compra ----
  /// Preguntas frecuentes. **Fuente:** primero la tarjeta digital publicada
  /// desde el POS (Admin → Tarjeta digital, tabla `business_card` — editable
  /// sin tocar código); si no hay nada publicado ahí, cae a `config.js`. Es
  /// el mismo patrón de resguardo que ya usan los banners: nunca se ve a
  /// medias, y el dueño deja de necesitar ayuda para cambiar un tiempo de
  /// entrega.
  ///
  /// Los dos enlaces que abren esta hoja (pie de página y pantalla de "Datos
  /// de contacto") arrancan ocultos en el HTML y solo se muestran si hay algo
  /// que contar, para que vaciar la FAQ no deje un botón que abre una hoja en
  /// blanco.
  function renderShipping(cardData) {
    const fromCard = cardData && Array.isArray(cardData.shippingFaq) &&
      cardData.shippingFaq.length
      ? { NOTICE: cardData.shippingNotice, FAQ: cardData.shippingFaq }
      : null;
    const info = fromCard || CFG.SHIPPING;
    const faq = info && info.FAQ ? info.FAQ : [];
    if (!faq.length) return; // los enlaces se quedan `hidden` como en el HTML

    const notice = info.NOTICE
      ? `<p class="shipnotice">${esc(info.NOTICE)}</p>`
      : "";
    const items = faq.map((it) =>
      `<div class="faq-item"><p class="faq-q">${esc(it.q)}</p>` +
      `<p class="faq-a">${esc(it.a)}</p></div>`
    ).join("");
    $("shipBody").innerHTML = notice + items;

    $("footShipping").hidden = false;
    $("coShipping").hidden = false;
  }

  function openShipping() {
    $("shippingSheet").hidden = false;
    document.body.style.overflow = "hidden";
  }
  function closeShipping() {
    $("shippingSheet").hidden = true;
    // Se puede abrir ENCIMA de "Datos de contacto" (esa hoja sigue ahí
    // debajo, con su propio bloqueo de scroll); solo se libera si de verdad
    // no queda ninguna otra hoja abierta.
    if ($("checkoutSheet").hidden) document.body.style.overflow = "";
  }

  // ---- Portada y banners ----
  /// Los anuncios los administra el dueño desde el POS. Mientras no suba
  /// ninguno, se muestran los de ejemplo de `config.js`, para que la tienda
  /// nunca se vea a medias.
  let COVER_SRC = CFG.COVER;
  let BANNER_LIST = CFG.BANNERS || [];

  function applyPublishedBanners(rows) {
    if (!rows || !rows.length) return;
    const cover = rows.find((r) => r.is_cover);
    const rest = rows.filter((r) => !r.is_cover)
      .sort((a, b) => a.position - b.position);
    if (cover) COVER_SRC = cover.url;
    if (rest.length) {
      BANNER_LIST = rest.map((r) => ({
        image: r.url,
        alt: r.caption || "",
        link: r.link || null,
      }));
    }
  }

  function renderCover() {
    const src = COVER_SRC;
    if (!src) return;
    const el = $("cover");
    el.innerHTML = '<img src="' + esc(src) + '" alt="' +
      esc(CFG.SHOP_NAME || "") + '" />';
    el.hidden = false;
  }

  /// Banners que rotan solos. Se detienen en cuanto el usuario los toca: nada
  /// más molesto que un carrusel que se mueve mientras lo estás viendo.
  // ---- Tira de anuncios (ticker): textos + imágenes pequeñas que rotan ----
  let tkIdx = 0;
  let tkTimer = null;
  function renderTicker(list) {
    // Prioriza la tira publicada desde el POS (Admin → Tira de anuncios); si no
    // hay, cae a los ejemplos de config.js.
    const source = (list && list.length) ? list : (CFG.TICKER || []);
    const items = source.filter((t) => t && (t.text || t.image));
    const box = $("ticker");
    if (!items.length) { box.hidden = true; return; }
    box.hidden = false;

    const paint = () => {
      const t = items[tkIdx % items.length];
      const el = $("tkItem");
      el.style.opacity = "0";
      setTimeout(() => {
        const inner =
          (t.image ? '<img src="' + esc(t.image) + '" alt="" />' : "") +
          "<span>" + esc(t.text || "") + "</span>";
        el.innerHTML = t.link
          ? '<a href="' + esc(t.link) + '" target="_blank" rel="noopener">' + inner + "</a>"
          : inner;
        el.style.opacity = "1";
      }, 150);
    };
    const go = (d) => { tkIdx = (tkIdx + d + items.length) % items.length; paint(); };
    const stop = () => { if (tkTimer) { clearInterval(tkTimer); tkTimer = null; } };
    const start = () => {
      stop();
      if (items.length > 1) {
        tkTimer = setInterval(() => go(1),
          Math.max(3, CFG.TICKER_SECONDS || 5) * 1000);
      }
    };

    const single = items.length < 2;
    $("tkPrev").hidden = single;
    $("tkNext").hidden = single;
    $("tkPrev").onclick = () => { go(-1); start(); };
    $("tkNext").onclick = () => { go(1); start(); };

    tkIdx = 0;
    paint();
    start();
  }

  function renderBanners() {
    const list = BANNER_LIST;
    if (!list.length) return;
    const box = $("banners");
    const track = $("btrack");
    const dots = $("bdots");

    track.innerHTML = list.map((b, i) => {
      // El primero se carga de inmediato (es lo primero que se ve); los demás
      // pueden esperar a que el usuario deslice.
      const img = '<img src="' + esc(b.image) + '" alt="' + esc(b.alt || "") +
        '"' + (i === 0 ? "" : ' loading="lazy"') + " />";
      return b.link
        ? '<a href="' + esc(b.link) + '" target="_blank" rel="noopener">' + img + "</a>"
        : "<span>" + img + "</span>";
    }).join("");
    dots.innerHTML = list.length > 1
      ? list.map((_, i) => '<span class="dot' + (i === 0 ? " on" : "") + '"></span>').join("")
      : "";
    box.hidden = false;
    if (list.length < 2) return;

    const paint = (i) => dots.querySelectorAll(".dot")
      .forEach((d, k) => d.classList.toggle("on", k === i));

    let timer = null;
    const step = () => {
      const i = Math.round(track.scrollLeft / track.clientWidth);
      const next = (i + 1) % list.length;
      track.scrollTo({ left: next * track.clientWidth, behavior: "smooth" });
    };
    const start = () => {
      stop();
      timer = setInterval(step, Math.max(2, CFG.BANNER_SECONDS || 5) * 1000);
    };
    const stop = () => { if (timer) { clearInterval(timer); timer = null; } };

    track.onscroll = () => paint(Math.round(track.scrollLeft / track.clientWidth));
    // Si el usuario interactúa, se detiene y ya no vuelve a arrancar solo.
    ["pointerdown", "touchstart", "wheel"].forEach((ev) =>
      track.addEventListener(ev, stop, { passive: true }));
    // Tampoco corre si la pestaña está en segundo plano.
    document.addEventListener("visibilitychange", () =>
      document.hidden ? stop() : (timer && start()));
    start();
  }

  // ---- Categorías ----
  /* El orden y las archivadas los decide el POS (tabla `catalog_categories`,
   * SQL 0007). Reglas:
   *
   *  - Con lista publicada: manda ella. Sale la categoría que esté ACTIVA y que
   *    además tenga productos a la venta; en el orden que el dueño acomodó, no
   *    alfabético. Una categoría archivada no sale ni con productos colgando.
   *  - Sin lista (proyecto sin el SQL 0007, o publicado por un POS viejo): se
   *    deducen de los productos y se acomodan por nombre, como antes.
   *  - Una categoría que viene en los productos pero no en la lista (publicada
   *    por una versión anterior) se agrega al final, alfabética: es mejor que
   *    esconder mercancía. */
  function orderedCategories() {
    const enUso = new Set(PRODUCTS.map((p) => p.category).filter(Boolean));
    if (!CATEGORIES.length) return [...enUso].sort();
    const conocidas = new Set(CATEGORIES.map((c) => c.name));
    const orden = CATEGORIES.filter((c) => c.active !== false && enUso.has(c.name))
      .sort((a, b) => (a.position || 0) - (b.position || 0))
      .map((c) => c.name);
    const sueltas = [...enUso].filter((n) => !conocidas.has(n)).sort();
    return [...orden, ...sueltas];
  }

  function renderChips() {
    const cats = orderedCategories();
    const el = $("chips");
    el.innerHTML = "";
    const mk = (label, value) => {
      const b = document.createElement("button");
      b.className = "chip";
      b.type = "button";
      b.textContent = label;
      b.setAttribute("aria-pressed", String(categoryFilter === value));
      b.onclick = () => { categoryFilter = value; renderChips(); renderGrid(); };
      return b;
    };
    el.appendChild(mk("Ver todos", null));
    for (const c of cats) el.appendChild(mk(c, c));
  }

  // ---- Rejilla ----
  function visibleProducts() {
    const q = query.trim().toLowerCase();
    let list = PRODUCTS.filter((p) => {
      if (categoryFilter != null && p.category !== categoryFilter) return false;
      if (q && !(p.name + " " + (p.description || "") + " " + (p.brand || ""))
        .toLowerCase().includes(q)) return false;
      return true;
    });
    const price = (p) => {
      const o = priceOf(p.id);
      return o == null ? Number.MAX_SAFE_INTEGER : offerOf(p, o);
    };
    if (sortBy === "price-asc") list = list.slice().sort((a, b) => price(a) - price(b));
    else if (sortBy === "price-desc") list = list.slice().sort((a, b) => price(b) - price(a));
    else if (sortBy === "name-asc") list = list.slice().sort((a, b) => a.name.localeCompare(b.name, "es"));
    else if (sortBy === "name-desc") list = list.slice().sort((a, b) => b.name.localeCompare(a.name, "es"));
    return list;
  }

  function thumbHtml(p) {
    const imgs = imagesOf(p.id);
    if (!imgs.length) return '<div class="thumb"></div>';
    return '<div class="thumb"><img src="' + esc(imgs[0]) + '" alt="' + esc(p.name) +
      '" loading="lazy" /></div>';
  }

  function renderGrid() {
    const grid = $("grid");
    const list = visibleProducts();
    grid.classList.toggle("list", listView);
    if (!list.length) {
      $("state").hidden = false;
      $("state").textContent = query
        ? 'Sin resultados para "' + query + '".'
        : "No hay productos en esta categoría.";
      grid.innerHTML = "";
      return;
    }
    $("state").hidden = true;
    grid.innerHTML = "";
    for (const p of list) {
      const soldOut = stockOf(p.id) <= 0;
      const price = priceOf(p.id);
      const card = document.createElement("article");
      card.className = "card" + (soldOut ? " soldout" : "");
      card.innerHTML =
        thumbHtml(p) +
        (hasOffer(p) && offerOf(p, price) < price ? offerBadge(p, price) : "") +
        "<div>" +
        "<h3>" + esc(p.name) + "</h3>" +
        (p.description ? '<p class="desc">' + esc(p.description) + "</p>" : "") +
        (soldOut
          ? '<p class="out">Producto agotado</p>'
          : priceHtml(p, price)) +
        "</div>";
      card.querySelector(".thumb").onclick = () => openDetail(p);
      card.querySelector("h3").onclick = () => openDetail(p);
      if (!soldOut) {
        // Dos botones, como pidió el cliente: "Agregar al carrito" y "Comprar
        // ahora" (agrega y salta al checkout). Si hay talla/color que elegir, se
        // abre la ficha para no adivinar la variante.
        const vs = variantsOf(p.id).filter((v) => v.stock > 0);
        const needsChoice =
          vs.length !== 1 || !!(vs[0].size || vs[0].color);
        const actions = document.createElement("div");
        actions.className = "cardacts";

        const addBtn = document.createElement("button");
        addBtn.className = "cbtn"; addBtn.type = "button";
        addBtn.innerHTML =
          '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6h15l-1.5 9h-12z"/>' +
          '<circle cx="9" cy="20" r="1.4"/><circle cx="18" cy="20" r="1.4"/>' +
          '<path d="M6 6 5 3H2"/></svg><span>Agregar al carrito</span>';
        addBtn.onclick = (e) => {
          e.stopPropagation();
          if (needsChoice) { openDetail(p); return; }
          addToCart(p, vs[0], 1);
          toast("Agregado al carrito");
        };

        const buyBtn = document.createElement("button");
        buyBtn.className = "cbtn"; buyBtn.type = "button";
        buyBtn.textContent = "Comprar ahora";
        buyBtn.onclick = (e) => {
          e.stopPropagation();
          if (needsChoice) { openDetail(p); return; }
          addToCart(p, vs[0], 1);
          openCheckout();
        };

        actions.appendChild(addBtn);
        actions.appendChild(buyBtn);
        card.appendChild(actions);
      }
      grid.appendChild(card);
    }
  }

  /** Etiqueta de oferta en la esquina del mosaico (−30% o "OFERTA"). */
  function offerBadge(product, origCents) {
    const label = product.discount_kind === "percent"
      ? "-" + product.discount_value + "%"
      : "-" + money(origCents - offerOf(product, origCents));
    return '<span class="offer-badge">' + esc(label) + "</span>";
  }

  // ---- Ficha de producto ----
  function variantLabel(v) {
    return [v.size, v.color].filter(Boolean).join(" · ") || (v.sku || "Único");
  }

  function openDetail(p) {
    current = p;
    const vs = variantsOf(p.id);
    currentVariant = vs.find((v) => v.stock > 0) || vs[0] || null;
    $("dName").textContent = p.name;
    $("dDesc").textContent = p.description || "";
    $("dDesc").hidden = !p.description;
    $("dQty").value = "1";

    // Galería: si no hay fotos, un marcador para no dejar el hueco vacío.
    const imgs = imagesOf(p.id);
    const strip = $("dStrip");
    strip.innerHTML = imgs.length
      ? imgs.map((u, i) =>
          '<img src="' + esc(u) + '" alt="Imagen ' + (i + 1) + " de " + esc(p.name) + '" />').join("")
      : '<div style="flex:0 0 100%;aspect-ratio:1/1"></div>';
    const dots = $("dDots");
    dots.innerHTML = imgs.length > 1
      ? imgs.map((_, i) => '<span class="dot' + (i === 0 ? " on" : "") + '"></span>').join("")
      : "";
    strip.onscroll = () => {
      if (imgs.length < 2) return;
      const i = Math.round(strip.scrollLeft / strip.clientWidth);
      dots.querySelectorAll(".dot").forEach((d, k) => d.classList.toggle("on", k === i));
    };

    // Precio de mayoreo, si el producto lo tiene. Se activa por el total del
    // carrito, así que se anuncia con el umbral global.
    const tEl = $("dTiers");
    const w = p.wholesale_price_cents;
    tEl.hidden = w == null;
    if (w != null) {
      tEl.textContent =
        "Mayoreo " + money(w) + " c/u (desde " + WHOLESALE_THRESHOLD +
        " piezas en el carrito)";
    }

    drawVariants();
    $("detail").hidden = false;
    document.body.style.overflow = "hidden";
  }

  function drawVariants() {
    const vs = variantsOf(current.id);
    const box = $("dVariants");
    // Con una sola variante sin talla ni color no hay nada que elegir.
    const trivial = vs.length <= 1 && !(vs[0] && (vs[0].size || vs[0].color));
    box.hidden = trivial;
    box.innerHTML = trivial ? "" : vs.map((v) =>
      '<button class="vbtn" type="button" data-v="' + v.id + '"' +
      (v.stock <= 0 ? " disabled" : "") +
      ' aria-pressed="' + String(currentVariant && v.id === currentVariant.id) + '">' +
      esc(variantLabel(v)) + "</button>").join("");
    box.querySelectorAll("[data-v]").forEach((b) => {
      b.onclick = () => {
        currentVariant = vs.find((v) => String(v.id) === b.dataset.v);
        drawVariants();
        drawAddTotal();
      };
    });
    drawAddTotal();
  }

  function drawAddTotal() {
    const max = currentVariant ? currentVariant.stock : 0;
    // Se recorta la cantidad al stock: el carrito ya lo hace al agregar, y sin
    // esto el botón prometía un total ("$3,600") que no se iba a respetar.
    let qty = Math.max(1, parseInt($("dQty").value, 10) || 1);
    if (max > 0 && qty > max) { qty = max; $("dQty").value = String(max); }
    const orig = currentVariant ? currentVariant.price_cents : priceOf(current.id) || 0;
    const price = offerOf(current, orig);
    // Si hay oferta, muestra el precio anterior tachado junto al de oferta.
    $("dPrice").innerHTML = (hasOffer(current) && price < orig)
      ? '<span class="was">' + money(orig) + '</span> ' +
        '<span class="now">' + money(price) + "</span>"
      : money(price);
    $("dAddTotal").textContent = money(price * qty);
    $("dAdd").disabled = !currentVariant || max <= 0;
  }

  function closeDetail() {
    $("detail").hidden = true;
    document.body.style.overflow = "";
    renderGrid();
  }

  // ---- Carrito ----
  function renderCartCount() {
    const n = cartCount();
    const el = $("cartCount");
    el.textContent = String(n);
    el.hidden = n === 0;
    // Barra fija "Ver mi pedido": siempre a la mano cuando ya hay algo.
    const bar = $("orderBar");
    if (bar) {
      bar.hidden = n === 0;
      $("orderBarText").textContent =
        "Ver mi pedido (" + n + (n === 1 ? " pieza" : " piezas") + ")";
      $("orderBarTotal").textContent = money(cartTotal());
      document.body.classList.toggle("has-orderbar", n > 0);
    }
  }

  function openCart() {
    const lines = pricedCart();
    const body = $("cartBody");
    if (!lines.length) {
      body.innerHTML = '<p class="empty">Tu carrito está vacío.</p>';
      $("cartTotals").innerHTML = "";
      $("checkout").disabled = true;
    } else {
      body.innerHTML = lines.map((l) => {
        const img = imagesOf(l.product.id)[0];
        const meta = [l.variant.size, l.variant.color].filter(Boolean).join(" · ");
        return '<div class="cline">' +
          (img ? '<img src="' + esc(img) + '" alt="" />' : '<img alt="" />') +
          '<div class="cinfo">' +
          '<p class="cname">' + esc(l.product.name) + "</p>" +
          '<p class="cmeta">' + (meta ? esc(meta) + " · " : "") + money(l.unit) + " c/u" +
          (l.wholesale ? " · mayoreo" : "") + "</p>" +
          '<div class="qstep sm" data-v="' + l.variant.id + '">' +
          '<button type="button" data-dec aria-label="Quitar uno">−</button>' +
          '<span class="n">' + l.qty + "</span>" +
          '<button type="button" data-inc aria-label="Agregar uno"' +
          (l.qty >= l.variant.stock ? " disabled" : "") + ">+</button>" +
          "</div>" +
          "</div>" +
          '<div class="cright">' +
          '<span class="cprice">' + money(l.lineTotal) + "</span>" +
          '<button class="icon" data-del="' + l.variant.id + '" aria-label="Quitar">' +
          '<svg viewBox="0 0 24 24"><path d="M5 7h14M10 11v6M14 11v6M6 7l1 13h10l1-13M9 7V4h6v3"/></svg>' +
          "</button></div></div>";
      }).join("");
      const entryOf = (b) => cart.get(Number(b.closest("[data-v]").dataset.v));
      body.querySelectorAll("[data-del]").forEach((b) => {
        b.onclick = () => { cart.delete(Number(b.dataset.del)); renderCartCount(); openCart(); };
      });
      body.querySelectorAll("[data-dec]").forEach((b) => {
        b.onclick = () => {
          const e = entryOf(b);
          if (e) { addToCart(e.product, e.variant, -1); renderCartCount(); openCart(); }
        };
      });
      body.querySelectorAll("[data-inc]").forEach((b) => {
        b.onclick = () => {
          const e = entryOf(b);
          if (e) { addToCart(e.product, e.variant, 1); renderCartCount(); openCart(); }
        };
      });
      const n = cartCount();
      $("cartTotals").innerHTML =
        "<div><span>" + n + (n === 1 ? " artículo" : " artículos") + "</span><span></span></div>" +
        '<div class="grand"><span>Total</span><span>' + money(cartTotal()) + "</span></div>";
      $("checkout").disabled = false;
    }
    $("cartSheet").hidden = false;
    document.body.style.overflow = "hidden";
  }

  function closeCart() {
    $("cartSheet").hidden = true;
    document.body.style.overflow = "";
    renderGrid();
  }

  // ---- Datos de contacto ----
  const isDelivery = () =>
    document.querySelector('input[name="entrega"]:checked')?.value === "delivery";

  function openCheckout() {
    $("cartSheet").hidden = true;
    $("checkoutSheet").hidden = false;
    document.body.style.overflow = "hidden";
    syncDelivery();
    drawCheckoutTotal();
  }

  function closeCheckout() {
    $("checkoutSheet").hidden = true;
    openCart();
  }

  /// La dirección de calle solo aplica a domicilio: si es para recoger, ni se
  /// pide ni se valida. El CP sí se pide siempre (ayuda al antifraude de MP).
  function syncDelivery() {
    const dom = isDelivery();
    $("addrBox").hidden = !dom;
    if (!dom) {
      clearError("coStreet", "errStreet");
      clearError("coColonia", "errColonia");
      clearError("coCity", "errCity");
    }
    drawCheckoutTotal(); // el envío depende de si es domicilio
  }

  function drawCheckoutTotal() {
    const n = cartCount();
    $("coCount").textContent = String(n);
    $("coTotal").textContent = money(orderTotal());
    const note = $("coShipNote");
    if (!isDelivery() || SHIPPING_CENTS <= 0) {
      note.hidden = true;
      return;
    }
    const ship = shippingFee();
    if (ship > 0) {
      let txt = "Incluye envío a domicilio: " + money(ship);
      if (FREE_SHIP_CENTS > 0) {
        const falta = FREE_SHIP_CENTS - cartTotal();
        if (falta > 0) {
          txt += " · Te faltan " + money(falta) + " para envío gratis";
        }
      }
      note.textContent = txt;
      note.hidden = false;
    } else if (FREE_SHIP_CENTS > 0 && cartTotal() >= FREE_SHIP_CENTS) {
      note.textContent = "¡Envío gratis! 🎉";
      note.hidden = false;
    } else {
      note.hidden = true;
    }
  }

  /** Valida el cupón contra el servidor y lo aplica (o lo quita si está vacío). */
  async function applyCoupon() {
    const code = $("coCoupon").value.trim();
    const msg = $("coCouponMsg");
    if (!code) {
      COUPON = null;
      msg.hidden = true;
      drawCheckoutTotal();
      return;
    }
    msg.hidden = false;
    msg.className = "coupon-msg";
    msg.textContent = "Validando…";
    try {
      const res = await fetch(CFG.SUPABASE_URL + "/rest/v1/rpc/validate_coupon", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          apikey: CFG.SUPABASE_ANON,
          Authorization: "Bearer " + CFG.SUPABASE_ANON,
        },
        body: JSON.stringify({ p_code: code }),
      });
      const rows = await res.json().catch(() => []);
      const cp = Array.isArray(rows) && rows.length ? rows[0] : null;
      if (!cp) {
        COUPON = null;
        msg.className = "coupon-msg bad";
        msg.textContent = "Cupón no válido o inactivo";
      } else {
        COUPON = { code: cp.code, kind: cp.kind, value: cp.value };
        const label = cp.kind === "percent"
          ? cp.value + "% de descuento"
          : money(cp.value) + " de descuento";
        msg.className = "coupon-msg ok";
        msg.textContent = "Cupón aplicado: " + label;
      }
    } catch (_) {
      COUPON = null;
      msg.className = "coupon-msg bad";
      msg.textContent = "No se pudo validar el cupón";
    }
    drawCheckoutTotal();
  }

  function markError(inputId, errId, bad) {
    $(inputId).classList.toggle("bad", bad);
    $(errId).hidden = !bad;
  }
  function clearError(inputId, errId) { markError(inputId, errId, false); }

  /** Valida y devuelve los datos, o `null` si algo falta. */
  function readContact() {
    const first = $("coFirst").value.trim();
    const last = $("coLast").value.trim();
    // Se compara por dígitos: el cliente puede escribir 899-703-49-22.
    const phoneDigits = $("coPhone").value.replace(/\D/g, "");
    const zip = $("coZip").value.replace(/\D/g, "");
    const street = $("coStreet").value.trim();
    const colonia = $("coColonia").value.trim();
    const city = $("coCity").value.trim();
    const state = $("coState").value;
    const dom = isDelivery();

    const badFirst = first.length < 2;
    const badLast = last.length < 2;
    const badPhone = phoneDigits.length < 10;
    const badZip = zip.length !== 5;
    const badStreet = dom && street.length < 5;
    const badColonia = dom && colonia.length < 2;
    const badCity = dom && city.length < 2;
    markError("coFirst", "errFirst", badFirst);
    markError("coLast", "errLast", badLast);
    markError("coPhone", "errPhone", badPhone);
    markError("coZip", "errZip", badZip);
    if (dom) {
      markError("coStreet", "errStreet", badStreet);
      markError("coColonia", "errColonia", badColonia);
      markError("coCity", "errCity", badCity);
    }

    if (badFirst || badLast || badPhone || badZip || badStreet || badColonia || badCity) {
      const firstBad = badFirst ? "coFirst" : badLast ? "coLast"
        : badPhone ? "coPhone" : badZip ? "coZip"
        : badStreet ? "coStreet" : badColonia ? "coColonia" : "coCity";
      $(firstBad).focus();
      return null;
    }

    // Dirección legible para el ticket/WhatsApp y el pedido guardado.
    const addr = dom
      ? [street, colonia ? "Col. " + colonia : "", "CP " + zip, city, state]
          .filter(Boolean).join(", ")
      : "";

    return {
      name: (first + " " + last).trim(),
      first,
      last,
      phone: phoneDigits,
      zip,
      street,
      colonia,
      city,
      state,
      addr,
      delivery: dom,
      notes: $("coNotes").value.trim(),
    };
  }

  // ---- Pedido por WhatsApp ----
  /** Arma el mensaje del pedido, listo para pegar en el chat de la tienda. */
  function orderMessage(contact) {
    const lines = pricedCart();
    const out = [
      `*Pedido ${CFG.SHOP_NAME || ""}*`.trim(),
      "",
      ...lines.map((l) => {
        const meta = [l.variant.size, l.variant.color].filter(Boolean).join(" ");
        return `• ${l.qty} x ${l.product.name}${meta ? " (" + meta + ")" : ""}` +
          `${l.wholesale ? " [mayoreo]" : ""} — ${money(l.lineTotal)}`;
      }),
      "",
      ...(couponDiscount() > 0
        ? [`Cupón ${COUPON.code}: −${money(couponDiscount())}`]
        : []),
      ...(shippingFee() > 0 ? [`Envío: ${money(shippingFee())}`] : []),
      `*Total: ${money(orderTotal())}*`,
      "",
      contact.delivery
        ? `Envío a domicilio: ${contact.addr}`
        : "Recoger en tienda",
      `Nombre: ${contact.name}`,
      `Celular: ${contact.phone}`,
    ];
    if (contact.notes) out.push(`Comentarios: ${contact.notes}`);
    return out.join("\n");
  }

  function openPay() {
    $("checkoutSheet").hidden = true;
    $("paySheet").hidden = false;
  }

  function closePay() {
    $("paySheet").hidden = true;
    $("checkoutSheet").hidden = false;
  }

  function sendWhatsApp() {
    const contact = readContact();
    if (!contact) { closePay(); return; }
    const phone = (CFG.WHATSAPP || "").replace(/\D/g, "");
    if (!phone) { toast("Falta configurar el WhatsApp de la tienda"); return; }
    const url = "https://wa.me/" + phone + "?text=" +
      encodeURIComponent(orderMessage(contact));
    // `noopener` por seguridad al abrir en pestaña nueva.
    window.open(url, "_blank", "noopener");
  }

  // ---- Pago con tarjeta (Mercado Pago — checkout transparente / Bricks) ----
  // El cliente paga SIN salir de la tienda: el Payment Brick tokeniza la tarjeta
  // en el navegador (con la Public Key) y la Edge Function `process-payment`
  // crea el cobro real recalculando el precio desde el catálogo publicado.
  let mpInstance = null;
  let brickController = null;

  function mpClient() {
    if (mpInstance) return mpInstance;
    if (typeof MercadoPago === "undefined" || !CFG.MP_PUBLIC_KEY) return null;
    mpInstance = new MercadoPago(CFG.MP_PUBLIC_KEY, { locale: "es-MX" });
    return mpInstance;
  }

  /** Mensaje humano para el motivo de rechazo de Mercado Pago. */
  function mpRejectMessage(detail) {
    const m = {
      cc_rejected_insufficient_amount: "Fondos insuficientes en la tarjeta.",
      cc_rejected_bad_filled_security_code: "El código de seguridad es incorrecto.",
      cc_rejected_bad_filled_date: "La fecha de vencimiento es incorrecta.",
      cc_rejected_bad_filled_other: "Revisa los datos de la tarjeta.",
      cc_rejected_call_for_authorize: "Autoriza el pago con tu banco e intenta de nuevo.",
      cc_rejected_card_disabled: "La tarjeta está inhabilitada; llama a tu banco.",
      cc_rejected_high_risk: "El pago fue rechazado. Prueba con otra tarjeta.",
      cc_rejected_max_attempts: "Demasiados intentos. Prueba con otra tarjeta.",
      cc_rejected_duplicated_payment: "Ya hiciste un pago igual hace un momento.",
    };
    return m[detail] || "El pago fue rechazado. Intenta con otra tarjeta.";
  }

  function unmountBrick() {
    if (brickController) {
      try { brickController.unmount(); } catch (_) {}
      brickController = null;
    }
  }

  function closeMp() {
    unmountBrick();
    $("mpSheet").hidden = true;
    $("paySheet").hidden = false;
  }

  // Datos del último pedido confirmado, para el botón de WhatsApp de la
  // ventana de confirmación.
  let lastOrder = null;

  /** Éxito de pago: limpia el carrito y muestra la ventana de confirmación. */
  function showDone({ status, orderId, contact, orderMsg, totalCents }) {
    unmountBrick();
    cart.clear();
    renderCartCount();
    // El cupón y su descuento ya fueron usados en esta compra.
    COUPON = null;
    if ($("coCoupon")) $("coCoupon").value = "";
    if ($("coCouponMsg")) $("coCouponMsg").hidden = true;
    $("mpSheet").hidden = true;
    $("paySheet").hidden = true;
    $("checkoutSheet").hidden = true;
    $("cartSheet").hidden = true;
    const ref = orderId ? String(orderId).slice(0, 8).toUpperCase() : "—";
    const approved = status === "approved";
    $("doneRef").textContent = ref;
    $("doneTotal").textContent = money(totalCents);
    $("doneTitle").textContent = approved ? "¡Compra confirmada!" : "Pago en revisión";
    $("doneMsg").textContent = approved
      ? "Gracias por tu compra. Nos pondremos en contacto contigo para coordinar la entrega de tu pedido."
      : "Tu pago quedó en revisión. En cuanto se confirme nos pondremos en contacto contigo. Guarda tu número de pedido.";
    lastOrder = { ref, orderMsg, status };
    $("doneSheet").hidden = false;
    document.body.style.overflow = "hidden";
  }

  function closeDone() {
    $("doneSheet").hidden = true;
    document.body.style.overflow = "";
  }

  /** Manda el comprobante del pedido al WhatsApp de la tienda. */
  function doneWhatsApp() {
    const phone = (CFG.WHATSAPP || "").replace(/\D/g, "");
    if (!phone || !lastOrder) { closeDone(); return; }
    const header = "*Comprobante de compra*\n" +
      "Pedido: " + lastOrder.ref + "\n" +
      (lastOrder.status === "approved" ? "Pago: APROBADO ✅" : "Pago: EN REVISIÓN ⏳");
    const msg = header + "\n\n" + (lastOrder.orderMsg || "");
    window.open("https://wa.me/" + phone + "?text=" + encodeURIComponent(msg),
      "_blank", "noopener");
  }

  /** Abre la hoja de tarjeta y monta el Payment Brick con el total del carrito. */
  async function openMpBrick() {
    const contact = readContact();
    if (!contact) { closePay(); return; }
    const lines = pricedCart();
    if (!lines.length) return;
    const mp = mpClient();
    if (!mp) { toast("No se pudo cargar el pago con tarjeta"); return; }

    // El servidor recalcula el precio; solo mandamos qué variante y cuántas.
    const cartLines = lines.map((l) => ({ variant_id: l.variant.id, qty: l.qty }));
    const amount = orderTotal() / 100; // pesos (productos + envío), para el Brick

    $("paySheet").hidden = true;
    $("mpSheet").hidden = false;
    $("mpAmount").textContent = money(orderTotal());
    $("mpBrick").innerHTML = "";
    unmountBrick();

    try {
      const bricks = mp.bricks();
      brickController = await bricks.create("payment", "mpBrick", {
        initialization: {
          amount,
          payer: { email: contact.email || "" },
        },
        customization: {
          paymentMethods: { creditCard: "all", debitCard: "all" },
        },
        callbacks: {
          onReady: () => {},
          onSubmit: ({ formData }) =>
            new Promise((resolve, reject) => {
              fetch(CFG.SUPABASE_URL + "/functions/v1/process-payment", {
                method: "POST",
                headers: {
                  "Content-Type": "application/json",
                  apikey: CFG.SUPABASE_ANON,
                  Authorization: "Bearer " + CFG.SUPABASE_ANON,
                },
                body: JSON.stringify({
                  form_data: formData,
                  cart: cartLines,
                  customer: contact,
                  coupon: COUPON ? COUPON.code : null,
                  // Huella del dispositivo (antifraude de MP) — la define
                  // security.js; reduce los rechazos por "riesgo alto".
                  device_id: window.MP_DEVICE_SESSION_ID || null,
                }),
              })
                .then((r) => r.json().then((d) => ({ ok: r.ok, d })).catch(() => ({ ok: false, d: {} })))
                .then(({ ok, d }) => {
                  const approved = ok && d.status === "approved";
                  const pending = ok && (d.status === "in_process" || d.status === "pending");
                  if (approved || pending) {
                    resolve();
                    // Capturar total y mensaje ANTES de limpiar el carrito.
                    const totalCents = orderTotal();
                    const orderMsg = orderMessage(contact);
                    showDone({
                      status: approved ? "approved" : "pending",
                      orderId: d.order_id,
                      contact,
                      orderMsg,
                      totalCents,
                    });
                  } else if (d.status === "rejected") {
                    reject();
                    toast(mpRejectMessage(d.status_detail));
                  } else {
                    reject();
                    toast(d.error || "No se pudo procesar el pago");
                  }
                })
                .catch(() => { reject(); toast("Error de red al procesar el pago"); });
            }),
          onError: (error) => { console.error("MP Brick:", error); },
        },
      });
    } catch (_) {
      toast("No se pudo cargar el formulario de pago");
      closeMp();
    }
  }

  /** Al volver de Mercado Pago (?pago=exito/error/pendiente) avisa y limpia. */
  function handlePaymentReturn() {
    const p = new URLSearchParams(location.search).get("pago");
    if (!p) return;
    if (p === "exito") {
      cart.clear();
      renderCartCount();
      toast("¡Pago recibido! Gracias por tu compra 🧢");
    } else if (p === "pendiente") {
      toast("Tu pago quedó pendiente de confirmación.");
    } else {
      toast("El pago no se completó.");
    }
    // Limpia el parámetro para que no reaparezca al recargar.
    history.replaceState(null, "", location.origin + location.pathname);
  }

  // ---- Arranque ----
  function wire() {
    $("search").oninput = (e) => { query = e.target.value; renderGrid(); };
    $("sort").onchange = (e) => { sortBy = e.target.value; renderGrid(); };
    $("viewGrid").onclick = () => {
      listView = false;
      $("viewGrid").classList.add("on"); $("viewList").classList.remove("on");
      renderGrid();
    };
    $("viewList").onclick = () => {
      listView = true;
      $("viewList").classList.add("on"); $("viewGrid").classList.remove("on");
      renderGrid();
    };
    $("brandHome").onclick = (e) => {
      e.preventDefault();
      categoryFilter = null; query = ""; $("search").value = "";
      renderChips(); renderGrid(); window.scrollTo({ top: 0, behavior: "smooth" });
    };

    $("dBack").onclick = closeDetail;
    $("detail").onclick = (e) => { if (e.target === $("detail")) closeDetail(); };
    $("dCart").onclick = () => { closeDetail(); openCart(); };
    $("dMinus").onclick = () => {
      $("dQty").value = String(Math.max(1, (parseInt($("dQty").value, 10) || 1) - 1));
      drawAddTotal();
    };
    $("dPlus").onclick = () => {
      const max = currentVariant ? currentVariant.stock : 1;
      $("dQty").value = String(Math.min(max, (parseInt($("dQty").value, 10) || 1) + 1));
      drawAddTotal();
    };
    $("dQty").oninput = drawAddTotal;
    $("dAdd").onclick = () => {
      if (!currentVariant) return;
      const qty = Math.max(1, parseInt($("dQty").value, 10) || 1);
      addToCart(current, currentVariant, qty);
      closeDetail();
      toast("Agregado al carrito");
    };

    $("cartBtn").onclick = openCart;
    if ($("orderBar")) $("orderBar").onclick = openCart;
    $("cBack").onclick = closeCart;
    $("cartSheet").onclick = (e) => { if (e.target === $("cartSheet")) closeCart(); };
    $("checkout").onclick = openCheckout;
    $("coBack").onclick = closeCheckout;
    $("checkoutSheet").onclick = (e) => {
      if (e.target === $("checkoutSheet")) closeCheckout();
    };
    for (const r of document.querySelectorAll('input[name="entrega"]')) {
      r.onchange = syncDelivery;
    }
    $("coCouponBtn").onclick = applyCoupon;
    $("coSend").onclick = () => { if (readContact()) openPay(); };
    $("payBack").onclick = closePay;
    $("paySheet").onclick = (e) => { if (e.target === $("paySheet")) closePay(); };
    $("payWa").onclick = sendWhatsApp;
    $("mpBack").onclick = closeMp;
    $("mpSheet").onclick = (e) => { if (e.target === $("mpSheet")) closeMp(); };
    $("doneClose").onclick = closeDone;
    $("doneWa").onclick = doneWhatsApp;
    $("doneSheet").onclick = (e) => { if (e.target === $("doneSheet")) closeDone(); };

    $("footShipping").onclick = openShipping;
    $("coShipping").onclick = openShipping;
    $("shipBack").onclick = closeShipping;
    $("shippingSheet").onclick = (e) => {
      if (e.target === $("shippingSheet")) closeShipping();
    };

    // Pago con tarjeta: el botón solo aparece si está habilitado en config.js,
    // hay Public Key y el SDK de Mercado Pago cargó (todo listo para el Brick).
    const mpBtn = $("payMp");
    if (mpBtn) {
      const mpReady = CFG.MP_ENABLED && CFG.MP_PUBLIC_KEY &&
        typeof MercadoPago !== "undefined";
      if (mpReady) {
        mpBtn.disabled = false;
        mpBtn.onclick = openMpBrick;
        const small = mpBtn.querySelector("small");
        if (small) small.remove();
      } else {
        mpBtn.hidden = true;
      }
    }
    // Avisa si venimos de regreso del checkout de Mercado Pago.
    handlePaymentReturn();

    document.onkeydown = (e) => {
      if (e.key !== "Escape") return;
      if (!$("doneSheet").hidden) closeDone();
      else if (!$("detail").hidden) closeDetail();
      else if (!$("shippingSheet").hidden) closeShipping();
      else if (!$("mpSheet").hidden) closeMp();
      else if (!$("paySheet").hidden) closePay();
      else if (!$("checkoutSheet").hidden) closeCheckout();
      else if (!$("cartSheet").hidden) closeCart();
    };
  }

  async function init() {
    renderShopBar();
    renderTicker();
    wire();
    renderCartCount();

    // La tarjeta digital (Admin → Tarjeta digital) es la fuente editable de
    // la FAQ de envíos; sin ella (o sin el SQL 0006) se usa `config.js`.
    let cardData = null;
    try {
      const rows = await rest("business_card?select=data&id=eq.1");
      cardData = rows && rows[0] ? rows[0].data : null;
    } catch (_) {
      // Sin tabla `business_card`: renderShipping cae a CFG.SHIPPING.
    }
    renderShipping(cardData);
    // La tira de anuncios publicada desde el POS gana sobre los ejemplos.
    if (cardData && Array.isArray(cardData.ticker) && cardData.ticker.length) {
      renderTicker(cardData.ticker);
    }
    // Costo de envío a domicilio publicado desde el POS (+ umbral gratis).
    if (cardData && typeof cardData.shippingCents === "number") {
      SHIPPING_CENTS = cardData.shippingCents;
    }
    if (cardData && typeof cardData.freeShippingCents === "number") {
      FREE_SHIP_CENTS = cardData.freeShippingCents;
    }

    // Los anuncios se piden aparte y primero: son lo primero que se ve, y si
    // el catálogo tardara no tiene por qué retrasarlos.
    try {
      applyPublishedBanners(
          await rest("catalog_banners?select=*&order=position.asc"));
    } catch (_) {
      // Sin tabla de anuncios (proyecto sin el SQL 0004) se usan los de ejemplo.
    }
    renderCover();
    renderBanners();

    try {
      const [products, variants, images, categories, settings] =
          await Promise.all([
        rest("catalog_products?select=*&active=eq.true&order=name.asc"),
        rest("catalog_variants?select=*&active=eq.true"),
        rest("catalog_images?select=*&order=position.asc").catch(() => []),
        // Sin el SQL 0007 esta tabla no existe: se sigue sin ella (categorías
        // deducidas de los productos, alfabéticas).
        rest("catalog_categories?select=*&order=position.asc").catch(() => []),
        // Sin el SQL 0009 no existe: el umbral queda en su valor por defecto (10)
        // y `wholesale_price_cents` simplemente no viene en los productos.
        rest("catalog_settings?select=*&limit=1").catch(() => []),
      ]);
      PRODUCTS = products;
      CATEGORIES = Array.isArray(categories) ? categories : [];
      if (Array.isArray(settings) && settings.length &&
          settings[0].wholesale_threshold != null) {
        WHOLESALE_THRESHOLD = settings[0].wholesale_threshold;
      }
      VARIANTS = new Map(); IMAGES = new Map();
      const push = (map, key, val) => {
        if (!map.has(key)) map.set(key, []);
        map.get(key).push(val);
      };
      for (const v of variants) push(VARIANTS, v.product_id, v);
      for (const im of images) push(IMAGES, im.product_id, im.url);

      if (!PRODUCTS.length) {
        $("state").textContent =
          "El catálogo está vacío. Publícalo desde el POS (Admin → Catálogo web).";
        return;
      }
      renderChips();
      renderGrid();
    } catch (e) {
      $("state").textContent = "No se pudo cargar el catálogo: " + e.message;
    }
  }

  init();
})();
