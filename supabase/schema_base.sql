-- =====================================================================
-- Baseline del esquema de delivery_app
-- =====================================================================
-- Este archivo reproduce el esquema REAL del proyecto remoto:
-- extensiones, 9 tablas, restricciones, índices, RLS, políticas,
-- funciones, triggers, GRANTs y el bucket de Storage `courier-documents`.
--
-- Ya está aplicado en el proyecto remoto (no hace falta re-ejecutarlo).
-- Sirve para:
--   1. Recrear el backend en un proyecto Supabase nuevo.
--   2. Tener el esquema real bajo control de versiones.
--
-- Orden de uso en un proyecto nuevo:
--   1. supabase/schema_base.sql   (este archivo)
--   2. Nada más: incluye ya el estado final de Fase 1, Fase 2, Bloque 1 y Bloque 2.
--
-- Los archivos `orders.sql`, `tracking.sql` y `fix_order_items_menu_item_uuid.sql`
-- quedan como HISTÓRICO: documentan cómo se llegó hasta aquí y no se re-ejecutan.
-- `fase1_seguridad.sql` y `fase2_optimizacion_rls.sql` son las migraciones
-- incrementales que se aplicaron sobre el proyecto existente.
--
-- Idempotente: CREATE TABLE/INDEX IF NOT EXISTS, CREATE OR REPLACE FUNCTION,
-- DROP POLICY/TRIGGER IF EXISTS y GRANTs explícitos. Se puede releer sin daño.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. Extensiones (en Supabase viven en el esquema `extensions`)
-- ---------------------------------------------------------------------
create schema if not exists extensions;

create extension if not exists pgcrypto  with schema extensions;
create extension if not exists "uuid-ossp" with schema extensions;

-- ---------------------------------------------------------------------
-- 1. Tablas
-- ---------------------------------------------------------------------

-- Perfil espejo de auth.users.user_metadata. NO es autoritativo:
-- el usuario puede editar su propio user_metadata, así que nunca sirve
-- para permisos. Para permisos manda couriers.status.
create table if not exists public.profiles (
  id         uuid primary key references auth.users (id) on delete cascade,
  full_name  text,
  phone      text,
  avatar_url text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Catálogo
create table if not exists public.restaurants (
  id          uuid primary key default extensions.uuid_generate_v4(),
  name        text not null,
  description text,
  image_url   text,
  category    text,
  rating      numeric(2,1) default 0,
  address     text,
  is_open     boolean default true,
  created_at  timestamptz not null default now(),
  lat         double precision,
  lng         double precision
);

create table if not exists public.menu_items (
  id            uuid primary key default extensions.uuid_generate_v4(),
  restaurant_id uuid not null references public.restaurants (id) on delete cascade,
  name          text not null,
  description   text,
  price         numeric(10,2) not null,
  image_url     text,
  category      text,
  is_available  boolean default true,
  created_at    timestamptz not null default now(),
  is_featured   boolean default false
);

-- Repartidores
create table if not exists public.couriers (
  id           uuid primary key references auth.users (id) on delete cascade,
  full_name    text not null,
  phone        text not null,
  vehicle_type text not null,
  plate        text,
  status       text not null default 'pending',
  is_online    boolean not null default false,
  created_at   timestamptz not null default now(),
  constraint couriers_status_check
    check (status in ('pending', 'approved', 'rejected')),
  constraint couriers_vehicle_type_check
    check (vehicle_type in ('bicicleta', 'moto', 'auto'))
);

create table if not exists public.courier_documents (
  id          uuid primary key default extensions.gen_random_uuid(),
  courier_id  uuid not null references public.couriers (id) on delete cascade,
  doc_type    text not null,
  file_path   text not null,
  status      text not null default 'pending',
  uploaded_at timestamptz not null default now(),
  constraint courier_documents_courier_id_doc_type_key
    unique (courier_id, doc_type),
  constraint courier_documents_doc_type_check
    check (doc_type in ('license', 'id_card', 'insurance')),
  constraint courier_documents_status_check
    check (status in ('pending', 'approved', 'rejected'))
);

-- Pedidos
create table if not exists public.orders (
  id                       uuid primary key default extensions.gen_random_uuid(),
  user_id                  uuid not null references auth.users (id),
  status                   text not null default 'pending',
  total                    numeric(10,2) not null,
  currency                 text not null default 'mxn',
  stripe_payment_intent_id text,
  receipt_url              text,
  paid_at                  timestamptz,
  created_at               timestamptz not null default now(),
  dropoff_address          text,
  dropoff_lat              double precision,
  dropoff_lng              double precision,
  tip                     numeric(10,2) not null default 0,
  constraint orders_status_check
    check (status in ('pending', 'paid', 'failed')),
  constraint orders_total_check
    check (total > 0),
  constraint orders_tip_check
    check (tip >= 0),
  constraint orders_stripe_payment_intent_id_key
    unique (stripe_payment_intent_id)
);

create table if not exists public.order_items (
  id           uuid primary key default extensions.gen_random_uuid(),
  order_id     uuid not null references public.orders (id) on delete cascade,
  menu_item_id uuid not null references public.menu_items (id) on delete restrict,
  name         text not null,
  unit_price   numeric(10,2) not null,
  quantity     integer not null,
  constraint order_items_quantity_check check (quantity > 0)
);

create table if not exists public.order_tracking (
  order_id         uuid primary key references public.orders (id) on delete cascade,
  stage            text not null default 'preparing',
  restaurant_name  text,
  restaurant_lat   double precision,
  restaurant_lng   double precision,
  dropoff_address  text,
  dropoff_lat      double precision,
  dropoff_lng      double precision,
  eta_minutes      integer not null default 20,
  on_the_way_at    timestamptz,
  delivered_at     timestamptz,
  updated_at       timestamptz not null default now(),
  courier_id       uuid references public.couriers (id) on delete set null,
  courier_lat      double precision,
  courier_lng      double precision,
  courier_heading  double precision,
  accepted_at      timestamptz,
  picked_up_at     timestamptz,
  constraint order_tracking_stage_check
    check (stage in ('preparing', 'assigned', 'picked_up', 'arriving', 'delivered'))
);

create table if not exists public.deliveries (
  id              uuid primary key default extensions.gen_random_uuid(),
  courier_id      uuid not null references public.couriers (id) on delete cascade,
  order_id        uuid references public.orders (id) on delete set null,
  restaurant_name text not null,
  dropoff_address text not null,
  distance_km     numeric(6,2)  not null default 0,
  earnings        numeric(10,2) not null default 0,
  tip             numeric(10,2) not null default 0,
  status          text not null default 'completed',
  completed_at    timestamptz not null default now(),
  constraint deliveries_status_check
    check (status in ('completed', 'cancelled'))
);

-- ---------------------------------------------------------------------
-- 2. Índices secundarios
-- ---------------------------------------------------------------------
create index if not exists idx_menu_items_restaurant_id
  on public.menu_items (restaurant_id);
create index if not exists order_items_order_id_idx
  on public.order_items (order_id);
create index if not exists order_items_menu_item_id_idx
  on public.order_items (menu_item_id);
create index if not exists deliveries_courier_idx
  on public.deliveries (courier_id, completed_at desc);
create index if not exists deliveries_order_id_idx
  on public.deliveries (order_id);
-- Cubre "Mis pedidos" (user_id + created_at DESC).
create index if not exists orders_user_id_created_at_idx
  on public.orders (user_id, created_at desc);

-- Bandeja de pedidos disponibles para repartidores.
create index if not exists order_tracking_disponibles_idx
  on public.order_tracking (stage)
  where courier_id is null;

-- Evita dos viajes activos del mismo repartidor.
create unique index if not exists order_tracking_courier_activo_key
  on public.order_tracking (courier_id)
  where stage in ('assigned', 'picked_up', 'arriving');

-- Evita viajes duplicados por pedido.
create unique index if not exists deliveries_order_id_unico
  on public.deliveries (order_id)
  where order_id is not null;

-- ---------------------------------------------------------------------
-- 3. RLS
-- ---------------------------------------------------------------------
alter table public.profiles          enable row level security;
alter table public.restaurants       enable row level security;
alter table public.menu_items        enable row level security;
alter table public.couriers          enable row level security;
alter table public.courier_documents enable row level security;
alter table public.orders            enable row level security;
alter table public.order_items       enable row level security;
alter table public.order_tracking    enable row level security;
alter table public.deliveries        enable row level security;

-- Catálogo: lectura pública (no llama a auth.uid(), no dispara initplan).
drop policy if exists "Anyone can view restaurants" on public.restaurants;
create policy "Anyone can view restaurants" on public.restaurants
  for select to public
  using (true);

drop policy if exists "Anyone can view menu items" on public.menu_items;
create policy "Anyone can view menu items" on public.menu_items
  for select to public
  using (true);

-- Perfil propio (patrón InitPlan: auth.uid() dentro de un subselect).
drop policy if exists "perfil: leer propio" on public.profiles;
create policy "perfil: leer propio" on public.profiles
  for select to authenticated
  using ((select auth.uid()) = id);

drop policy if exists "perfil: actualizar propio" on public.profiles;
create policy "perfil: actualizar propio" on public.profiles
  for update to authenticated
  using ((select auth.uid()) = id)
  with check ((select auth.uid()) = id);

-- Repartidor: solo su propia fila. El status real lo controla el trigger.
drop policy if exists "courier: leer propio" on public.couriers;
create policy "courier: leer propio" on public.couriers
  for select to authenticated
  using ((select auth.uid()) = id);

drop policy if exists "courier: crear propio" on public.couriers;
create policy "courier: crear propio" on public.couriers
  for insert to authenticated
  with check ((select auth.uid()) = id);

drop policy if exists "courier: actualizar propio" on public.couriers;
create policy "courier: actualizar propio" on public.couriers
  for update to authenticated
  using ((select auth.uid()) = id)
  with check ((select auth.uid()) = id);

-- Documentos de repartidor.
drop policy if exists "docs: leer propios" on public.courier_documents;
create policy "docs: leer propios" on public.courier_documents
  for select to authenticated
  using ((select auth.uid()) = courier_id);

drop policy if exists "docs: crear propios" on public.courier_documents;
create policy "docs: crear propios" on public.courier_documents
  for insert to authenticated
  with check ((select auth.uid()) = courier_id);

drop policy if exists "docs: actualizar propios" on public.courier_documents;
create policy "docs: actualizar propios" on public.courier_documents
  for update to authenticated
  using ((select auth.uid()) = courier_id)
  with check ((select auth.uid()) = courier_id);

-- Viajes del repartidor.
drop policy if exists "viajes: leer propios" on public.deliveries;
create policy "viajes: leer propios" on public.deliveries
  for select to authenticated
  using ((select auth.uid()) = courier_id);

-- Pedidos: solo los del usuario autenticado.
drop policy if exists "Ver mis pedidos" on public.orders;
create policy "Ver mis pedidos" on public.orders
  for select to authenticated
  using (user_id = (select auth.uid()));

drop policy if exists "Ver los productos de mis pedidos" on public.order_items;
create policy "Ver los productos de mis pedidos" on public.order_items
  for select to authenticated
  using (
    exists (
      select 1
        from public.orders o
       where o.id = order_items.order_id
         and o.user_id = (select auth.uid())
    )
  );

drop policy if exists "tracking: leer tracking" on public.order_tracking;
create policy "tracking: leer tracking" on public.order_tracking
  for select to authenticated
  using (
    exists (
      select 1
        from public.orders o
       where o.id = order_tracking.order_id
         and o.user_id = (select auth.uid())
    )
    or courier_id = (select auth.uid())
    or (
      courier_id is null
      and stage = 'preparing'
      and exists (
        select 1
          from public.couriers c
         where c.id = (select auth.uid())
           and c.status = 'approved'
           and c.is_online = true
      )
    )
  );

drop policy if exists "tracking: actualizar mi ubicación" on public.order_tracking;
create policy "tracking: actualizar mi ubicación" on public.order_tracking
  for update to authenticated
  using (courier_id = (select auth.uid()) and stage in ('assigned', 'picked_up', 'arriving'))
  with check (courier_id = (select auth.uid()) and stage in ('assigned', 'picked_up', 'arriving'));

-- ---------------------------------------------------------------------
-- 4. Funciones
-- ---------------------------------------------------------------------

-- Guardia de repartidores: la BD impide la auto-aprobación. Sin identidad
-- de usuario final (SQL Editor o service_role) se permite aprobar a mano.
create or replace function public.couriers_guard()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if auth.uid() is null then
    return new;
  end if;

  if tg_op = 'INSERT' then
    new.status := 'pending';
    new.is_online := false;
  else
    -- Un repartidor NUNCA puede cambiar su propio status.
    new.status := old.status;
  end if;

  if new.is_online and new.status <> 'approved' then
    raise exception 'Tu cuenta aún no está aprobada';
  end if;

  return new;
end;
$$;

revoke execute on function public.couriers_guard() from public, anon, authenticated;

-- Guardia de documentos: siempre vuelven a revisión y deben vivir en la
-- carpeta del propio repartidor.
create or replace function public.courier_documents_guard()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if auth.uid() is null then
    return new;
  end if;

  new.status := 'pending';
  new.uploaded_at := now();

  if new.file_path is null
     or split_part(new.file_path, '/', 1) <> new.courier_id::text then
    raise exception 'La ruta del documento no es válida';
  end if;

  return new;
end;
$$;

revoke execute on function public.courier_documents_guard() from public, anon, authenticated;

-- Espejo de auth.users -> public.profiles (INSERT y UPDATE de metadata).
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.profiles
     set full_name  = coalesce(nullif(new.raw_user_meta_data ->> 'full_name', ''), full_name),
         phone      = coalesce(nullif(new.raw_user_meta_data ->> 'phone', ''), phone),
         updated_at = now()
   where id = new.id;

  if not found then
    insert into public.profiles (id, full_name, phone)
    values (
      new.id,
      nullif(new.raw_user_meta_data ->> 'full_name', ''),
      nullif(new.raw_user_meta_data ->> 'phone', '')
    )
    on conflict (id) do nothing;
  end if;

  return new;
end;
$$;

revoke execute on function public.handle_new_user() from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- Schema privado para las RPCs SECURITY DEFINER del Bloque 1.
-- ---------------------------------------------------------------------
create schema if not exists private;
grant usage on schema private to authenticated, service_role;

-- ---------------------------------------------------------------------
-- Bloque 1: aceptar y avanzar viajes (implementación en `private`,
-- wrappers SECURITY INVOKER en `public` para no disparar el linter).
-- ---------------------------------------------------------------------

create or replace function private.accept_order_delivery(p_order_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid;
  v_ok  boolean;
  v_n   int;
begin
  v_uid := auth.uid();
  if v_uid is null then
    raise exception 'Debes iniciar sesión para tomar un pedido.';
  end if;

  select exists (
    select 1 from public.couriers
    where id = v_uid and status = 'approved' and is_online = true
  ) into v_ok;
  if not v_ok then
    raise exception 'Tu cuenta de repartidor no está aprobada o no estás en línea.';
  end if;

  if exists (
    select 1 from public.order_tracking
    where courier_id = v_uid and stage in ('assigned', 'picked_up', 'arriving')
  ) then
    raise exception 'Ya tienes un viaje activo. Termínalo antes de tomar otro.';
  end if;

  update public.order_tracking
     set courier_id = v_uid, stage = 'assigned', accepted_at = now()
   where order_id = p_order_id and courier_id is null and stage = 'preparing';
  get diagnostics v_n = row_count;
  if v_n = 0 then
    raise exception 'El pedido ya fue tomado por otro repartidor o no está disponible.';
  end if;
exception
  when unique_violation then
    raise exception 'El pedido ya fue tomado por otro repartidor o no está disponible.';
end;
$$;

revoke execute on function private.accept_order_delivery(uuid) from public, anon;
grant execute on function private.accept_order_delivery(uuid) to authenticated;

create or replace function public.accept_order_delivery(p_order_id uuid)
returns void
language sql
security invoker
set search_path = ''
as $$
  select private.accept_order_delivery(p_order_id);
$$;

revoke execute on function public.accept_order_delivery(uuid) from public, anon;
grant execute on function public.accept_order_delivery(uuid) to authenticated;

-- Tarifa del repartidor: base $25 + $6 por km (mínimo $25), redondeado a 2.
create or replace function private.calc_courier_earnings(p_distance_km numeric)
returns numeric
language sql
immutable
set search_path = ''
as $$
  select round(greatest(25::numeric, 25::numeric + 6::numeric * coalesce(p_distance_km, 0))::numeric, 2);
$$;

revoke execute on function private.calc_courier_earnings(numeric) from public, anon;
grant execute on function private.calc_courier_earnings(numeric) to authenticated;

-- Distancia Haversine (km) entre dos puntos; 0 si falta alguna coordenada.
create or replace function private.calc_distance_km(
  lat1 double precision, lng1 double precision,
  lat2 double precision, lng2 double precision
)
returns numeric
language plpgsql
immutable
set search_path = ''
as $$
declare
  r constant numeric := 6371;
  dlat numeric;
  dlng numeric;
  a numeric;
  c numeric;
begin
  if lat1 is null or lng1 is null or lat2 is null or lng2 is null then
    return 0;
  end if;
  dlat := radians(lat2 - lat1);
  dlng := radians(lng2 - lng1);
  a := sin(dlat / 2) ^ 2
       + cos(radians(lat1)) * cos(radians(lat2)) * sin(dlng / 2) ^ 2;
  c := 2 * atan2(sqrt(a), sqrt(1 - a));
  return round((r * c)::numeric, 2);
end;
$$;

revoke execute on function private.calc_distance_km(double precision, double precision, double precision, double precision) from public, anon;
grant execute on function private.calc_distance_km(double precision, double precision, double precision, double precision) to authenticated;

create or replace function private.advance_delivery_status(p_order_id uuid, p_new_status text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid        uuid;
  v_stage      text;
  v_distance   numeric;
  v_earnings   numeric;
  v_tip        numeric;
begin
  v_uid := auth.uid();
  if v_uid is null then
    raise exception 'Debes iniciar sesión.';
  end if;

  if p_new_status not in ('picked_up', 'arriving', 'delivered') then
    raise exception 'Estado no válido.';
  end if;

  select stage into v_stage
    from public.order_tracking
   where order_id = p_order_id and courier_id = v_uid
   for update;
  if not found then
    raise exception 'No tienes asignado este pedido.';
  end if;

  if (v_stage = 'assigned'  and p_new_status <> 'picked_up') or
     (v_stage = 'picked_up' and p_new_status <> 'arriving')  or
     (v_stage = 'arriving'  and p_new_status <> 'delivered') then
    raise exception 'Transición no válida: % -> %', v_stage, p_new_status;
  end if;

  update public.order_tracking
     set stage       = p_new_status,
         picked_up_at = case when p_new_status = 'picked_up' then now() else picked_up_at end,
         delivered_at = case when p_new_status = 'delivered' then now() else delivered_at end
   where order_id = p_order_id;

  if p_new_status = 'delivered' then
    select private.calc_distance_km(t.restaurant_lat, t.restaurant_lng, t.dropoff_lat, t.dropoff_lng)
      into v_distance
      from public.order_tracking t
     where t.order_id = p_order_id;

    v_earnings := private.calc_courier_earnings(v_distance);

    select coalesce(o.tip, 0) into v_tip
      from public.orders o
     where o.id = p_order_id;

    insert into public.deliveries (
      courier_id, order_id, restaurant_name, dropoff_address,
      distance_km, earnings, tip
    )
    select v_uid, t.order_id,
           coalesce(t.restaurant_name, 'Restaurante'),
           coalesce(nullif(trim(t.dropoff_address), ''), 'Sin dirección'),
           v_distance, v_earnings, v_tip
      from public.order_tracking t
     where t.order_id = p_order_id
       and not exists (select 1 from public.deliveries d where d.order_id = t.order_id);
  end if;
end;
$$;

revoke execute on function private.advance_delivery_status(uuid, text) from public, anon;
grant execute on function private.advance_delivery_status(uuid, text) to authenticated;

create or replace function public.advance_delivery_status(p_order_id uuid, p_new_status text)
returns void
language sql
security invoker
set search_path = ''
as $$
  select private.advance_delivery_status(p_order_id, p_new_status);
$$;

revoke execute on function public.advance_delivery_status(uuid, text) from public, anon;
grant execute on function public.advance_delivery_status(uuid, text) to authenticated;

create or replace function private.get_assigned_courier(p_order_id uuid)
returns table (full_name text, vehicle_type text, plate text)
language sql
security definer
set search_path = ''
stable
as $$
  select c.full_name, c.vehicle_type, c.plate
    from public.order_tracking t
    join public.orders   o on o.id = t.order_id
    join public.couriers c on c.id = t.courier_id
   where t.order_id = p_order_id
     and o.user_id   = auth.uid()
     and t.courier_id is not null;
$$;

revoke execute on function private.get_assigned_courier(uuid) from public, anon;
grant execute on function private.get_assigned_courier(uuid) to authenticated;

create or replace function public.get_assigned_courier(p_order_id uuid)
returns table (full_name text, vehicle_type text, plate text)
language sql
security invoker
set search_path = ''
as $$
  select * from private.get_assigned_courier(p_order_id);
$$;

revoke execute on function public.get_assigned_courier(uuid) from public, anon;
grant execute on function public.get_assigned_courier(uuid) to authenticated;

grant execute on all functions in schema private to authenticated;
alter default privileges in schema private grant execute on functions to authenticated;

-- Al marcar un pedido como pagado, garantiza la fila de seguimiento.
-- Copiar restaurante/coordenadas es "best effort": si falla, NO revierte
-- el UPDATE que marca el pedido como pagado.
create or replace function public.orders_create_tracking()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  begin
    insert into public.order_tracking (order_id, restaurant_name, restaurant_lat, restaurant_lng,
      dropoff_address, dropoff_lat, dropoff_lng)
    select new.id, r.name, r.lat, r.lng,
           new.dropoff_address, new.dropoff_lat, new.dropoff_lng
      from public.order_items oi
      join public.menu_items mi on mi.id = oi.menu_item_id
      join public.restaurants r on r.id = mi.restaurant_id
     where oi.order_id = new.id
     limit 1
    on conflict (order_id) do nothing;
  exception when others then
    raise warning 'No se pudo copiar el restaurante al tracking del pedido %: %', new.id, sqlerrm;
  end;

  insert into public.order_tracking (order_id, dropoff_address, dropoff_lat, dropoff_lng)
  values (new.id, new.dropoff_address, new.dropoff_lat, new.dropoff_lng)
  on conflict (order_id) do nothing;

  return new;
end;
$$;

revoke execute on function public.orders_create_tracking() from public, anon, authenticated;

-- Timestamps del tracking.
create or replace function public.order_tracking_touch()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  new.updated_at := now();
  if new.stage = 'delivered' and old.stage is distinct from 'delivered' then
    new.delivered_at := now();
  end if;
  return new;
end;
$$;

revoke execute on function public.order_tracking_touch() from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 5. Triggers
-- ---------------------------------------------------------------------
drop trigger if exists couriers_guard_trg on public.couriers;
create trigger couriers_guard_trg
  before insert or update on public.couriers
  for each row execute function public.couriers_guard();

drop trigger if exists courier_documents_guard_trg on public.courier_documents;
create trigger courier_documents_guard_trg
  before insert or update on public.courier_documents
  for each row execute function public.courier_documents_guard();

drop trigger if exists orders_create_tracking_trg on public.orders;
create trigger orders_create_tracking_trg
  after update of status on public.orders
  for each row when (new.status = 'paid' and old.status is distinct from 'paid')
  execute function public.orders_create_tracking();

drop trigger if exists order_tracking_touch_trg on public.order_tracking;
create trigger order_tracking_touch_trg
  before update on public.order_tracking
  for each row execute function public.order_tracking_touch();

-- Espejo de perfiles en auth.users.
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

drop trigger if exists on_auth_user_updated on auth.users;
create trigger on_auth_user_updated
  after update of raw_user_meta_data on auth.users
  for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------------
-- 6. GRANTs mínimos
-- ---------------------------------------------------------------------
revoke truncate, references, trigger on
  public.profiles, public.restaurants, public.menu_items, public.couriers,
  public.courier_documents, public.orders, public.order_items,
  public.order_tracking, public.deliveries
from anon, authenticated;

revoke all on public.profiles, public.couriers, public.courier_documents,
  public.deliveries, public.orders, public.order_items, public.order_tracking
from anon;

revoke insert, update, delete on public.restaurants, public.menu_items from anon;
revoke insert, update, delete on public.restaurants, public.menu_items,
  public.orders, public.order_items, public.order_tracking, public.deliveries
from authenticated;

revoke insert, delete on public.profiles from authenticated;
revoke delete on public.couriers, public.courier_documents from authenticated;

grant select on public.restaurants, public.menu_items to anon, authenticated;

grant select on public.orders, public.order_items, public.order_tracking,
  public.deliveries to authenticated;
grant insert, update on public.couriers, public.courier_documents to authenticated;
grant update on public.profiles to authenticated;
grant update (courier_lat, courier_lng, courier_heading) on public.order_tracking to authenticated;

-- Los INSERT/UPDATE de pedidos los hacen las Edge Functions con service_role,
-- por eso authenticated no tiene permiso de escritura ahí.

-- ---------------------------------------------------------------------
-- 7. Storage: bucket y políticas de courier-documents
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'courier-documents',
  'courier-documents',
  false,
  5242880, -- 5 MB
  array['image/jpeg', 'image/png', 'application/pdf']
)
on conflict (id) do update
  set public             = excluded.public,
      file_size_limit    = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- Nota: en las políticas de Storage `auth.uid()` va suelto (así está hoy en el
-- proyecto remoto). El linter `auth_rls_initplan` solo revisa `public`, así que
-- no avisa aquí. Si algún día se quiere el mismo InitPlan, basta envolverlo en
-- `(select auth.uid())`: la lógica es idéntica.
drop policy if exists "docs storage: leer propios" on storage.objects;
create policy "docs storage: leer propios" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'courier-documents'
    and (storage.foldername(name))[1] = (auth.uid())::text
  );

drop policy if exists "docs storage: subir propios" on storage.objects;
create policy "docs storage: subir propios" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'courier-documents'
    and (storage.foldername(name))[1] = (auth.uid())::text
  );

drop policy if exists "docs storage: reemplazar propios" on storage.objects;
create policy "docs storage: reemplazar propios" on storage.objects
  for update to authenticated
  using (
    bucket_id = 'courier-documents'
    and (storage.foldername(name))[1] = (auth.uid())::text
  )
  with check (
    bucket_id = 'courier-documents'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );
