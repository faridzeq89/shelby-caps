-- ============================================================================
-- 0016 — Solicitudes de recolección (limpieza a domicilio).
--
-- Pedido del cliente (dic 2026): el cliente final llena un formulario público
-- (web-catalogo/recoleccion/) con sus datos, las piezas y los extras; el negocio
-- recibe el aviso, pasa por las piezas, las limpia y las regresa. El POS ve las
-- solicitudes y les cambia el estatus; el cliente final consulta ese estatus con
-- la liga privada que recibe al enviar (el id es un uuid, no adivinable).
--
-- Seguridad (mismo criterio que web_orders / coupons):
--   * `pickup_requests` tiene RLS SIN políticas para anon: nadie la lee ni la
--     escribe directo con la llave pública.
--   * Crear: solo por `create_pickup_request` (security definer), que valida y
--     RECALCULA el total en el servidor con `pickup_services`. El navegador
--     nunca decide el precio.
--   * Listar / cambiar estatus: validan el secreto de publicación
--     (catalog_config.publish_secret), igual que list_orders.
--   * `pickup_services` (la lista de precios) sí es legible por anon: es lo que
--     la página muestra.
--
-- Idempotente: se puede correr más de una vez.
-- ============================================================================

-- ---------- Lista de precios ----------
create table if not exists public.pickup_services (
  key         text primary key,
  kind        text not null check (kind in ('service', 'extra', 'logistics')),
  category    text,                       -- Tenis / Gorras / Bolsas (servicios)
  name        text not null,
  -- Centavos. NULL = "bajo cotización" (no suma al total; se cotiza por WhatsApp).
  price_cents integer check (price_cents is null or price_cents >= 0),
  position    integer not null default 0,
  active      boolean not null default true
);

alter table public.pickup_services enable row level security;
drop policy if exists "pickup_services anon read" on public.pickup_services;
create policy "pickup_services anon read"
  on public.pickup_services for select to anon, authenticated
  using (true);

-- Precios que dictó el cliente. `on conflict do nothing`: si el dueño ya los
-- cambió en la nube, volver a correr esta migración no se los pisa.
insert into public.pickup_services (key, kind, category, name, price_cents, position) values
  ('tenis_piel_tela', 'service',   'Tenis',  'Tenis piel o tela',                20000, 10),
  ('tenis_gamuza',    'service',   'Tenis',  'Tenis gamuza',                     25000, 11),
  ('tenis_alta_gama', 'service',   'Tenis',  'Tenis alta gama',                  30000, 12),
  ('gorra_new_era',   'service',   'Gorras', 'Gorra New Era',                    15000, 20),
  ('gorra_gamuza',    'service',   'Gorras', 'Gorra gamuza tipo dandy o barbas', 20000, 21),
  ('bolsa',           'service',   'Bolsas', 'Bolsa',                             null, 30),
  ('ext_blanqueo',    'extra',     null,     'Blanqueamiento de suela',          10000, 40),
  ('ext_pegado',      'extra',     null,     'Pegado de suela',                  10000, 41),
  ('ext_repelente',   'extra',     null,     'Repelente contra el agua',          5000, 42),
  ('log_recoleccion', 'logistics', null,     'Recolección',                      10000, 50),
  ('log_entrega',     'logistics', null,     'Entrega de artículos listos',      10000, 51)
on conflict (key) do nothing;

-- A qué categoría aplica un extra (NULL = a todas). La suela solo es de tenis.
alter table public.pickup_services add column if not exists applies_to text;
update public.pickup_services set applies_to = 'Tenis'
  where key in ('ext_blanqueo', 'ext_pegado') and applies_to is null;

-- Piezas a partir de las cuales la recolección es gratis.
create table if not exists public.pickup_settings (
  id                  integer primary key default 1 check (id = 1),
  free_pickup_min_qty integer not null default 5
);
insert into public.pickup_settings (id) values (1) on conflict (id) do nothing;
alter table public.pickup_settings enable row level security;
drop policy if exists "pickup_settings anon read" on public.pickup_settings;
create policy "pickup_settings anon read"
  on public.pickup_settings for select to anon, authenticated
  using (true);

-- ---------- Solicitudes ----------
create table if not exists public.pickup_requests (
  id                 uuid primary key default gen_random_uuid(),
  number             bigint generated always as identity,
  customer_name      text not null,
  whatsapp           text not null,
  address            text not null,
  maps_url           text,
  pickup_date        date not null,
  pickup_slot        text not null,
  -- [{key, name, category, qty, unit_cents|null, extras:[{key,name,unit_cents}], line_cents|null}]
  items              jsonb not null,
  item_count         integer not null,
  delivery           boolean not null default true,
  pickup_fee_cents   integer not null default 0,
  delivery_fee_cents integer not null default 0,
  -- Suma de lo que tiene precio. Si `needs_quote`, falta lo que va bajo cotización.
  total_cents        integer not null,
  needs_quote        boolean not null default false,
  payment_method     text not null check (payment_method in ('efectivo', 'transferencia')),
  notes              text,
  status             text not null default 'recibida' check (status in
                       ('recibida', 'en_camino', 'limpieza', 'lista',
                        'en_entrega', 'entregada', 'cancelada')),
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);
create index if not exists pickup_requests_created_idx
  on public.pickup_requests (created_at desc);

alter table public.pickup_requests enable row level security;
-- (sin políticas => anon/authenticated no la tocan directo)

-- ---------- Crear (formulario público) ----------
-- p_items: [{"key": "tenis_gamuza", "qty": 2, "extras": ["ext_blanqueo"]}, ...]
-- Los extras se cobran por pieza (qty).
create or replace function public.create_pickup_request(
  p_name text, p_whatsapp text, p_address text, p_maps_url text,
  p_date date, p_slot text, p_items jsonb, p_delivery boolean,
  p_payment text, p_notes text)
returns table(id uuid, number bigint, total_cents integer, needs_quote boolean)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_item      jsonb;
  v_svc       public.pickup_services;
  v_ext       public.pickup_services;
  v_ext_key   text;
  v_qty       integer;
  v_unit      integer;
  v_line      integer;
  v_extras    jsonb;
  v_out       jsonb := '[]'::jsonb;
  v_count     integer := 0;
  v_sum       integer := 0;
  v_quote     boolean := false;
  v_pick_fee  integer := 0;
  v_deliv_fee integer := 0;
  v_free_min  integer;
  v_digits    text;
  v_today     date := (now() at time zone 'America/Mexico_City')::date;
  v_row       public.pickup_requests;
begin
  -- Datos del cliente
  if length(trim(coalesce(p_name, ''))) < 2 or length(p_name) > 120 then
    raise exception 'nombre invalido';
  end if;
  v_digits := regexp_replace(coalesce(p_whatsapp, ''), '\D', '', 'g');
  if length(v_digits) < 10 or length(v_digits) > 13 then
    raise exception 'whatsapp invalido';
  end if;
  if length(trim(coalesce(p_address, ''))) < 8 or length(p_address) > 500 then
    raise exception 'direccion invalida';
  end if;
  if p_maps_url is not null and length(p_maps_url) > 500 then
    raise exception 'ubicacion invalida';
  end if;
  if p_date is null or p_date < v_today or p_date > v_today + 60 then
    raise exception 'fecha invalida';
  end if;
  if length(trim(coalesce(p_slot, ''))) = 0 or length(p_slot) > 60 then
    raise exception 'horario invalido';
  end if;
  if p_payment is null or p_payment not in ('efectivo', 'transferencia') then
    raise exception 'pago invalido';
  end if;
  if p_notes is not null and length(p_notes) > 1000 then
    raise exception 'notas demasiado largas';
  end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array'
     or jsonb_array_length(p_items) = 0 or jsonb_array_length(p_items) > 30 then
    raise exception 'articulos invalidos';
  end if;

  -- Piezas: el precio sale de pickup_services, nunca del navegador.
  for v_item in select * from jsonb_array_elements(p_items) loop
    select * into v_svc from public.pickup_services s
      where s.key = v_item->>'key' and s.kind = 'service' and s.active;
    if not found then
      raise exception 'servicio invalido';
    end if;
    begin
      v_qty := coalesce((v_item->>'qty')::integer, 0);
    exception when others then
      raise exception 'cantidad invalida';
    end;
    if v_qty < 1 or v_qty > 50 then
      raise exception 'cantidad invalida';
    end if;

    v_unit := v_svc.price_cents;          -- null = bajo cotización
    v_extras := '[]'::jsonb;
    if jsonb_typeof(v_item->'extras') = 'array' then
      for v_ext_key in
        select distinct e from jsonb_array_elements_text(v_item->'extras') e
      loop
        select * into v_ext from public.pickup_services s
          where s.key = v_ext_key and s.kind = 'extra' and s.active
            and (s.applies_to is null or s.applies_to = v_svc.category);
        if not found then
          raise exception 'extra invalido';
        end if;
        v_extras := v_extras || jsonb_build_object(
          'key', v_ext.key, 'name', v_ext.name, 'unit_cents', v_ext.price_cents);
        if v_unit is not null then
          v_unit := v_unit + coalesce(v_ext.price_cents, 0);
        end if;
      end loop;
    end if;

    if v_unit is null then
      v_quote := true;
      v_line := null;
    else
      v_line := v_unit * v_qty;
      v_sum := v_sum + v_line;
    end if;
    v_count := v_count + v_qty;
    v_out := v_out || jsonb_build_object(
      'key', v_svc.key, 'name', v_svc.name, 'category', v_svc.category,
      'qty', v_qty, 'unit_cents', v_svc.price_cents,
      'extras', v_extras, 'line_cents', v_line);
  end loop;

  if v_count > 100 then
    raise exception 'demasiadas piezas';
  end if;

  -- Logística: recolección gratis desde N piezas; entrega solo si la piden.
  select free_pickup_min_qty into v_free_min from public.pickup_settings where pickup_settings.id = 1;
  if v_count < coalesce(v_free_min, 5) then
    select coalesce(s.price_cents, 0) into v_pick_fee
      from public.pickup_services s where s.key = 'log_recoleccion' and s.active;
    v_pick_fee := coalesce(v_pick_fee, 0);
  end if;
  if coalesce(p_delivery, true) then
    select coalesce(s.price_cents, 0) into v_deliv_fee
      from public.pickup_services s where s.key = 'log_entrega' and s.active;
    v_deliv_fee := coalesce(v_deliv_fee, 0);
  end if;

  insert into public.pickup_requests (
    customer_name, whatsapp, address, maps_url, pickup_date, pickup_slot,
    items, item_count, delivery, pickup_fee_cents, delivery_fee_cents,
    total_cents, needs_quote, payment_method, notes)
  values (
    trim(p_name), v_digits, trim(p_address), nullif(trim(coalesce(p_maps_url, '')), ''),
    p_date, trim(p_slot), v_out, v_count, coalesce(p_delivery, true),
    v_pick_fee, v_deliv_fee, v_sum + v_pick_fee + v_deliv_fee, v_quote,
    p_payment, nullif(trim(coalesce(p_notes, '')), ''))
  returning * into v_row;

  return query select v_row.id, v_row.number, v_row.total_cents, v_row.needs_quote;
end;
$$;
revoke all on function public.create_pickup_request(
  text, text, text, text, date, text, jsonb, boolean, text, text) from public;
grant execute on function public.create_pickup_request(
  text, text, text, text, date, text, jsonb, boolean, text, text) to anon, authenticated;

-- ---------- Estatus para el cliente final (con su liga) ----------
-- Solo lo mínimo: sin dirección ni teléfono, por si la liga se reenvía.
create or replace function public.get_pickup_status(p_id uuid)
returns table(number bigint, status text, pickup_date date, pickup_slot text,
              item_count integer, total_cents integer, needs_quote boolean,
              delivery boolean, updated_at timestamptz)
language sql
security definer
set search_path = public
as $$
  select r.number, r.status, r.pickup_date, r.pickup_slot, r.item_count,
         r.total_cents, r.needs_quote, r.delivery, r.updated_at
  from public.pickup_requests r where r.id = p_id;
$$;
revoke all on function public.get_pickup_status(uuid) from public;
grant execute on function public.get_pickup_status(uuid) to anon, authenticated;

-- ---------- POS: listar ----------
create or replace function public.list_pickup_requests(p_secret text, p_limit integer default 200)
returns setof public.pickup_requests
language plpgsql
security definer
set search_path = public
as $$
declare
  v_secret text;
begin
  select publish_secret into v_secret from public.catalog_config where id = 1;
  if v_secret is null or p_secret is null or p_secret <> v_secret then
    raise exception 'secreto invalido';
  end if;
  return query select * from public.pickup_requests
    order by created_at desc
    limit greatest(least(coalesce(p_limit, 200), 1000), 1);
end;
$$;
revoke all on function public.list_pickup_requests(text, integer) from public;
grant execute on function public.list_pickup_requests(text, integer) to anon, authenticated;

-- ---------- POS: cambiar estatus ----------
create or replace function public.set_pickup_status(p_secret text, p_id uuid, p_status text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_secret text;
begin
  select publish_secret into v_secret from public.catalog_config where id = 1;
  if v_secret is null or p_secret is null or p_secret <> v_secret then
    raise exception 'secreto invalido';
  end if;
  if p_status is null or p_status not in ('recibida', 'en_camino', 'limpieza', 'lista',
                      'en_entrega', 'entregada', 'cancelada') then
    raise exception 'estatus invalido';
  end if;
  update public.pickup_requests set status = p_status, updated_at = now()
    where pickup_requests.id = p_id;
  if not found then
    raise exception 'solicitud no encontrada';
  end if;
end;
$$;
revoke all on function public.set_pickup_status(text, uuid, text) from public;
grant execute on function public.set_pickup_status(text, uuid, text) to anon, authenticated;
