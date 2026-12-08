/* Formulario de recolección de SHELBY CAPS (limpieza a domicilio).
 *
 * El cliente final elige las piezas y extras, deja sus datos, fecha y horario,
 * y envía. La solicitud se guarda en Supabase por `create_pickup_request`, que
 * RECALCULA el total en el servidor (`pickup_services`): el total que se ve
 * aquí es solo una vista previa. Después se abre WhatsApp con el resumen para
 * avisarle al negocio, y queda una liga de seguimiento (`?id=<uuid>`) donde el
 * cliente ve el estatus que el negocio va cambiando desde el POS.
 *
 * Precios y extras salen de `pickup_services` (legible con la llave anon);
 * horarios y aviso, de `config.js` → PICKUP.
 */
(function () {
  "use strict";
  const CFG = window.CATALOGO_CONFIG;
  const PK = CFG.PICKUP || {};
  const HEADERS = {
    apikey: CFG.SUPABASE_ANON,
    Authorization: "Bearer " + CFG.SUPABASE_ANON,
    "Content-Type": "application/json",
  };
  const LAST_KEY = "shelby_pickup_last";
  const $ = (id) => document.getElementById(id);

  // Mismo orden y textos que el POS (PickupStatus en lib/services/pickup_service.dart).
  const STATUSES = [
    ["recibida", "Solicitud recibida"],
    ["en_camino", "Repartidor en camino a tu domicilio"],
    ["limpieza", "En proceso de limpieza"],
    ["lista", "Limpieza lista"],
    ["en_entrega", "En proceso de entrega"],
    ["entregada", "Entregada"],
  ];

  function esc(s) {
    return String(s == null ? "" : s).replace(/[&<>"']/g, (m) =>
      ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[m]));
  }
  const money = (c) =>
    "$" + (c / 100).toLocaleString("es-MX", { minimumFractionDigits: 0, maximumFractionDigits: 2 });

  async function rest(path) {
    const res = await fetch(CFG.SUPABASE_URL + "/rest/v1/" + path, { headers: HEADERS });
    if (!res.ok) throw new Error("HTTP " + res.status);
    return res.json();
  }
  async function rpc(fn, body) {
    const res = await fetch(CFG.SUPABASE_URL + "/rest/v1/rpc/" + fn, {
      method: "POST", headers: HEADERS, body: JSON.stringify(body),
    });
    const text = await res.text();
    let data = null;
    try { data = text ? JSON.parse(text) : null; } catch (_) { /* texto plano */ }
    if (!res.ok) throw new Error((data && data.message) || "HTTP " + res.status);
    return data;
  }

  function toast(msg) {
    const t = document.createElement("div");
    t.className = "toast";
    t.textContent = msg;
    document.body.appendChild(t);
    setTimeout(() => t.remove(), 2200);
  }

  /** Fecha de hoy en Reynosa (America/Mexico_City), `YYYY-MM-DD`. */
  function todayMx() {
    return new Intl.DateTimeFormat("en-CA", { timeZone: "America/Mexico_City" }).format(new Date());
  }
  function longDate(iso) {
    const [y, m, d] = iso.split("-").map(Number);
    return new Date(y, m - 1, d).toLocaleDateString("es-MX",
      { weekday: "long", day: "numeric", month: "long" });
  }

  // ---------- Estado ----------
  let services = [];   // kind = service
  let extras = [];     // kind = extra
  let fees = { pickup: 0, delivery: 0 };
  let freeMin = 5;
  // key -> { qty, extras:Set }
  const cart = new Map();
  let slot = "";

  // ---------- Carga ----------
  async function load() {
    $("shopName").textContent = CFG.SHOP_NAME || "SHELBY CAPS";
    $("footName").textContent = CFG.SHOP_NAME || "SHELBY CAPS";
    if (PK.NOTICE) { $("notice").textContent = PK.NOTICE; $("notice").hidden = false; }

    const id = new URLSearchParams(location.search).get("id");
    if (id) return showStatus(id);

    try {
      const [rows, settings] = await Promise.all([
        rest("pickup_services?select=*&active=eq.true&order=position"),
        rest("pickup_settings?select=free_pickup_min_qty&id=eq.1").catch(() => []),
      ]);
      services = rows.filter((r) => r.kind === "service");
      extras = rows.filter((r) => r.kind === "extra");
      for (const r of rows) {
        if (r.key === "log_recoleccion") fees.pickup = r.price_cents || 0;
        if (r.key === "log_entrega") fees.delivery = r.price_cents || 0;
      }
      if (settings[0]) freeMin = settings[0].free_pickup_min_qty;
      if (!services.length) throw new Error("sin servicios");
    } catch (e) {
      $("state").textContent =
        "No pudimos cargar el formulario. Revisa tu conexión o escríbenos por WhatsApp.";
      return;
    }
    $("state").hidden = true;
    renderServices();
    renderSlots();
    $("fDate").min = todayMx();
    $("deliveryFee").textContent = fees.delivery ? "+" + money(fees.delivery) : "Sin costo";
    $("form").hidden = false;
    $("bar").hidden = false;
    document.body.classList.add("has-bar");
    renderLast();
    update();
  }

  // ---------- Servicios ----------
  function renderServices() {
    const groups = new Map();
    for (const s of services) {
      const g = s.category || "Otros";
      if (!groups.has(g)) groups.set(g, []);
      groups.get(g).push(s);
    }
    let html = "";
    for (const [cat, list] of groups) {
      html += `<p class="pk-cat">${esc(cat)}</p>`;
      for (const s of list) {
        const price = s.price_cents == null
          ? `<span class="pk-quote">Bajo cotización</span>`
          : money(s.price_cents);
        const ex = extras.filter((e) => !e.applies_to || e.applies_to === s.category);
        html += `
          <div class="pk-svc" data-key="${esc(s.key)}">
            <div class="pk-svc-top">
              <div class="pk-svc-info">
                <span class="pk-svc-name">${esc(s.name)}</span>
                <span class="pk-svc-price">${price}</span>
              </div>
              <div class="qstep sm">
                <button type="button" data-act="dec" aria-label="Quitar uno">−</button>
                <span class="n">0</span>
                <button type="button" data-act="inc" aria-label="Agregar uno">+</button>
              </div>
            </div>
            ${ex.length ? `<div class="pk-extras" hidden>
              <span class="pk-extras-t">Extras (por pieza)</span>
              ${ex.map((e) => `
                <label class="pk-ext">
                  <input type="checkbox" value="${esc(e.key)}" />
                  <span>${esc(e.name)}</span>
                  <b>+${money(e.price_cents || 0)}</b>
                </label>`).join("")}
            </div>` : ""}
          </div>`;
      }
    }
    const box = $("services");
    box.innerHTML = html;

    box.addEventListener("click", (ev) => {
      const btn = ev.target.closest("button[data-act]");
      if (!btn) return;
      const card = btn.closest(".pk-svc");
      const key = card.dataset.key;
      const item = cart.get(key) || { qty: 0, extras: new Set() };
      item.qty = Math.max(0, Math.min(50, item.qty + (btn.dataset.act === "inc" ? 1 : -1)));
      if (item.qty === 0) {
        cart.delete(key);
        card.querySelectorAll(".pk-ext input").forEach((i) => (i.checked = false));
      } else {
        cart.set(key, item);
      }
      card.querySelector(".n").textContent = item.qty;
      card.classList.toggle("on", item.qty > 0);
      const exBox = card.querySelector(".pk-extras");
      if (exBox) exBox.hidden = item.qty === 0;
      $("errItems").hidden = true;
      update();
    });
    box.addEventListener("change", (ev) => {
      const input = ev.target.closest(".pk-ext input");
      if (!input) return;
      const item = cart.get(input.closest(".pk-svc").dataset.key);
      if (!item) return;
      if (input.checked) item.extras.add(input.value); else item.extras.delete(input.value);
      update();
    });
  }

  function renderSlots() {
    const slots = PK.SLOTS && PK.SLOTS.length ? PK.SLOTS : ["Mañana", "Tarde"];
    $("slots").innerHTML = slots.map((s) =>
      `<button type="button" class="chip" aria-pressed="false" data-slot="${esc(s)}">${esc(s)}</button>`).join("");
    $("slots").addEventListener("click", (ev) => {
      const b = ev.target.closest("[data-slot]");
      if (!b) return;
      slot = b.dataset.slot;
      $("slots").querySelectorAll(".chip").forEach((c) => c.setAttribute("aria-pressed", String(c === b)));
      $("errSlot").hidden = true;
    });
  }

  // ---------- Total (vista previa; el servidor recalcula) ----------
  function compute() {
    const delivery = document.querySelector('input[name="delivery"]:checked').value === "1";
    let count = 0, sum = 0, quote = false;
    const lines = [];
    for (const [key, it] of cart) {
      const s = services.find((x) => x.key === key);
      if (!s) continue;
      count += it.qty;
      const exList = extras.filter((e) => it.extras.has(e.key));
      if (s.price_cents == null) {
        quote = true;
        lines.push({ s, it, exList, line: null });
      } else {
        const unit = s.price_cents + exList.reduce((a, e) => a + (e.price_cents || 0), 0);
        sum += unit * it.qty;
        lines.push({ s, it, exList, line: unit * it.qty });
      }
    }
    const pickupFee = count > 0 && count < freeMin ? fees.pickup : 0;
    const deliveryFee = count > 0 && delivery ? fees.delivery : 0;
    return { count, lines, quote, pickupFee, deliveryFee, delivery,
      total: sum + pickupFee + deliveryFee };
  }

  function update() {
    const c = compute();
    $("barCount").textContent = c.count === 1 ? "1 artículo" : c.count + " artículos";
    $("barTotal").textContent = money(c.total) + (c.quote ? " + cotización" : "");

    if (!c.count) {
      $("summary").innerHTML = `<p class="pk-hint">Agrega tus artículos arriba para ver el total.</p>`;
      return;
    }
    let rows = c.lines.map(({ s, it, exList, line }) => `
      <div class="pk-sl">
        <span>${it.qty} × ${esc(s.name)}${exList.length
          ? `<small>${exList.map((e) => esc(e.name)).join(", ")}</small>` : ""}</span>
        <b>${line == null ? "Por cotizar" : money(line)}</b>
      </div>`).join("");
    const left = freeMin - c.count;
    rows += `
      <div class="pk-sl"><span>Recolección${left > 0
        ? `<small>Gratis desde ${freeMin} artículos (te faltan ${left})</small>`
        : `<small>Gratis por ${freeMin} artículos o más</small>`}</span>
        <b>${c.pickupFee ? money(c.pickupFee) : "Gratis"}</b></div>`;
    if (c.delivery) {
      rows += `<div class="pk-sl"><span>Entrega a domicilio</span>
        <b>${c.deliveryFee ? money(c.deliveryFee) : "Gratis"}</b></div>`;
    }
    rows += `<div class="pk-sl pk-sum"><span>Total</span><b>${money(c.total)}</b></div>`;
    if (c.quote) {
      rows += `<p class="pk-hint">Las bolsas se cotizan por WhatsApp; su precio se suma después.</p>`;
    }
    $("summary").innerHTML = `<p class="pk-cat">Resumen</p>${rows}`;
  }

  document.addEventListener("change", (ev) => {
    if (ev.target.name === "delivery") update();
  });

  // ---------- Ubicación ----------
  $("btnLoc").addEventListener("click", () => {
    const msg = $("locMsg");
    if (!navigator.geolocation) {
      msg.textContent = "Tu navegador no permite compartir la ubicación. Pega la liga de Google Maps.";
      msg.hidden = false;
      return;
    }
    msg.textContent = "Buscando tu ubicación…";
    msg.hidden = false;
    navigator.geolocation.getCurrentPosition(
      (pos) => {
        const { latitude, longitude } = pos.coords;
        $("fMaps").value =
          `https://www.google.com/maps?q=${latitude.toFixed(6)},${longitude.toFixed(6)}`;
        msg.textContent = "Listo: ubicación agregada.";
      },
      () => {
        msg.textContent = "No pudimos obtener tu ubicación. Pega la liga de Google Maps.";
      },
      { enableHighAccuracy: true, timeout: 15000 });
  });

  // ---------- Enviar ----------
  function validate() {
    let ok = true;
    const show = (id, bad, input) => {
      $(id).hidden = !bad;
      if (input) $(input).classList.toggle("bad", bad);
      if (bad && ok) {
        ok = false;
        ($(input) || $(id)).scrollIntoView({ behavior: "smooth", block: "center" });
      }
    };
    show("errItems", cart.size === 0, null);
    show("errName", $("fName").value.trim().length < 2, "fName");
    const digits = $("fPhone").value.replace(/\D/g, "");
    show("errPhone", digits.length < 10 || digits.length > 13, "fPhone");
    show("errAddress", $("fAddress").value.trim().length < 8, "fAddress");
    const d = $("fDate").value;
    show("errDate", !d || d < todayMx(), "fDate");
    show("errSlot", !slot, null);
    return ok;
  }

  const SERVER_ERRORS = {
    "fecha invalida": "La fecha no es válida: elige de hoy a 60 días.",
    "whatsapp invalido": "El número de WhatsApp no es válido.",
    "direccion invalida": "Escribe la dirección completa.",
  };

  $("form").addEventListener("submit", async (ev) => {
    ev.preventDefault();
    if (!validate()) return;
    const c = compute();
    const btn = $("btnSend");
    btn.disabled = true;
    btn.textContent = "Enviando…";
    $("errSend").hidden = true;
    const payload = {
      p_name: $("fName").value.trim(),
      p_whatsapp: $("fPhone").value.trim(),
      p_address: $("fAddress").value.trim(),
      p_maps_url: $("fMaps").value.trim() || null,
      p_date: $("fDate").value,
      p_slot: slot,
      p_items: [...cart].map(([key, it]) => ({ key, qty: it.qty, extras: [...it.extras] })),
      p_delivery: c.delivery,
      p_payment: document.querySelector('input[name="payment"]:checked').value,
      p_notes: $("fNotes").value.trim() || null,
    };
    try {
      const rows = await rpc("create_pickup_request", payload);
      const r = rows && rows[0];
      if (!r) throw new Error("sin respuesta");
      try { localStorage.setItem(LAST_KEY, r.id); } catch (_) { /* modo privado */ }
      showConfirmation(r, payload, c);
    } catch (e) {
      $("errSend").textContent = SERVER_ERRORS[e.message] ||
        "No se pudo enviar la solicitud. Revisa tu conexión e inténtalo de nuevo.";
      $("errSend").hidden = false;
      btn.disabled = false;
      btn.textContent = "Solicitar recolección";
    }
  });

  function trackUrl(id) {
    return location.origin + location.pathname + "?id=" + encodeURIComponent(id);
  }

  function waMessage(r, p, c) {
    const lines = [
      `Hola, acabo de solicitar una recolección (#${r.number}).`,
      "",
      `Nombre: ${p.p_name}`,
      `WhatsApp: ${p.p_whatsapp}`,
      `Dirección: ${p.p_address}`,
    ];
    if (p.p_maps_url) lines.push(`Ubicación: ${p.p_maps_url}`);
    lines.push(`Recolección: ${longDate(p.p_date)}, ${p.p_slot}`, "", "Artículos:");
    for (const { s, it, exList } of c.lines) {
      lines.push(`• ${it.qty} × ${s.name}` +
        (exList.length ? ` (${exList.map((e) => e.name).join(", ")})` : ""));
    }
    lines.push("",
      `Entrega: ${p.p_delivery ? "a domicilio" : "paso a la tienda"}`,
      `Pago: ${p.p_payment}`,
      `Total: ${money(r.total_cents)}${r.needs_quote ? " + cotización de bolsas" : ""}`);
    if (p.p_notes) lines.push(`Notas: ${p.p_notes}`);
    lines.push("", `Seguimiento: ${trackUrl(r.id)}`);
    return lines.join("\n");
  }

  function showConfirmation(r, p, c) {
    $("form").hidden = true;
    $("bar").hidden = true;
    document.body.classList.remove("has-bar");
    $("hero").hidden = true;
    const wa = CFG.WHATSAPP
      ? `https://wa.me/${CFG.WHATSAPP}?text=${encodeURIComponent(waMessage(r, p, c))}` : "";
    $("done").innerHTML = `
      <div class="pk-ok">
        <div class="pk-check" aria-hidden="true">
          <svg viewBox="0 0 24 24"><path d="m5 12.5 4.5 4.5L19 7.5"/></svg>
        </div>
        <h1>¡Solicitud recibida!</h1>
        <p>Folio <b>#${esc(r.number)}</b> · ${esc(longDate(p.p_date))}, ${esc(p.p_slot)}</p>
        <p class="pk-big">${money(r.total_cents)}${r.needs_quote
          ? `<small>+ cotización de bolsas</small>` : ""}</p>
      </div>
      ${wa ? `
        <p class="pk-hint pk-center">Último paso: avísanos por WhatsApp para confirmar tu recolección.</p>
        <a class="add pk-wa" href="${esc(wa)}" target="_blank" rel="noopener">
          <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M20 12a8 8 0 0 1-11.8 7L4 20l1.1-4A8 8 0 1 1 20 12Z"/></svg>
          Enviar por WhatsApp
        </a>` : ""}
      <a class="ghostbtn pk-link" href="${esc(trackUrl(r.id))}">Ver el estatus de mi solicitud</a>
      ${PK.NOTICE ? `<p class="notice">${esc(PK.NOTICE)}</p>` : ""}`;
    $("done").hidden = false;
    window.scrollTo({ top: 0, behavior: "smooth" });
  }

  // ---------- Seguimiento ----------
  function renderLast() {
    let last = null;
    try { last = localStorage.getItem(LAST_KEY); } catch (_) { /* modo privado */ }
    if (!last) return;
    const a = document.createElement("a");
    a.className = "pk-last";
    a.href = trackUrl(last);
    a.textContent = "Ver el estatus de mi última solicitud →";
    $("hero").appendChild(a);
  }

  async function showStatus(id) {
    $("hero").hidden = true;
    let r = null;
    try {
      const rows = await rpc("get_pickup_status", { p_id: id });
      r = rows && rows[0];
    } catch (_) { /* id mal formado o sin red */ }
    if (!r) {
      $("state").innerHTML = `No encontramos esa solicitud. <a href="${esc(location.pathname)}">Hacer una nueva</a>`;
      return;
    }
    $("state").hidden = true;
    let steps = STATUSES;
    if (!r.delivery) {
      steps = STATUSES.filter(([k]) => k !== "en_entrega")
        .map(([k, l]) => k === "lista" ? [k, "Limpieza lista: pasa por tus artículos"] : [k, l]);
    }
    const idx = steps.findIndex(([k]) => k === r.status);
    const cancelled = r.status === "cancelada";
    $("done").innerHTML = `
      <div class="pk-ok">
        <h1>Recolección #${esc(r.number)}</h1>
        <p>${esc(longDate(r.pickup_date))}, ${esc(r.pickup_slot)} · ${r.item_count} ${r.item_count === 1 ? "artículo" : "artículos"}</p>
        <p class="pk-big">${money(r.total_cents)}${r.needs_quote ? `<small>+ cotización de bolsas</small>` : ""}</p>
      </div>
      ${cancelled ? `<p class="notice">Esta solicitud fue cancelada. Si tienes dudas, escríbenos por WhatsApp.</p>` : `
      <ol class="pk-track">
        ${steps.map(([k, label], i) => `
          <li class="${i < idx ? "past" : i === idx ? "now" : ""}">
            <span class="pk-dot" aria-hidden="true"></span>
            <span>${esc(label)}</span>
          </li>`).join("")}
      </ol>`}
      <p class="pk-hint pk-center">Actualizado: ${esc(new Date(r.updated_at).toLocaleString("es-MX",
        { dateStyle: "medium", timeStyle: "short" }))}</p>
      ${PK.NOTICE ? `<p class="notice">${esc(PK.NOTICE)}</p>` : ""}
      <button type="button" class="ghostbtn" id="btnRefresh">Actualizar</button>
      <a class="ghostbtn pk-link" href="${esc(location.pathname)}">Hacer otra solicitud</a>`;
    $("done").hidden = false;
    $("btnRefresh").addEventListener("click", () => location.reload());
  }

  load();
})();
