-- =====================================================================
-- Bloque 1: Despacho en vivo y GPS real del repartidor
-- Aplicado al proyecto remoto como migraciones:
--   bloque1_tracking_vivo, bloque1_tracking_vivo_rls_combine,
--   bloque1_tracking_vivo_hardening, bloque1_tracking_vivo_private_usage.
-- Este archivo es el registro versionado y consolidado de todo lo aplicado.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Extender order_tracking
-- ---------------------------------------------------------------------
alter table public.order_tracking
  add column if not exists courier_id      uuid references public.couriers (id) on delete set null,
  add column if not exists courier_lat     double precision,
  add column if not exists courier_lng     double precision,
  add column if not exists courier_heading double precision,
  add column if not exists accepted_at    timestamptz,
  add column if not exists picked_up_at    timestamptz;
-- delivered_at ya existía.

alter table public.order_tracking
  drop constraint if exists order_tracking_stage_check;
alter table public.order_tracking
  add constraint order_tracking_stage_check
  check (stage in ('preparing','assigned','picked_up','arriving','delivered'));

create index if not exists order_tracking_disponibles_idx
  on public.order_tracking (stage)
  where courier_id is null;

create unique index if not exists order_tracking_courier_activo_key
  on public.order_tracking (courier_id)
  where stage in ('assigned','picked_up','arriving');

create unique index if not exists deliveries_order_id_unico
  on public.deliveries (order_id)
  where order_id is not null;

-- ---------------------------------------------------------------------
-- 2. Funciones RPC (implementación en schema `private`, wrappers en public)
-- ---------------------------------------------------------------------
create schema if not exists private;
grant usage on schema private to authenticated, service_role;

-- 2.1 Aceptar un pedido (atómico).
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
    where courier_id = v_uid and stage in ('assigned','picked_up','arriving')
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

-- 2.2 Avanzar el estado del viaje.
create or replace function private.advance_delivery_status(p_order_id uuid, p_new_status text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid   uuid;
  v_stage text;
begin
  v_uid := auth.uid();
  if v_uid is null then
    raise exception 'Debes iniciar sesión.';
  end if;

  if p_new_status not in ('picked_up','arriving','delivered') then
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
    insert into public.deliveries (courier_id, order_id, restaurant_name, dropoff_address)
    select v_uid, t.order_id,
           coalesce(t.restaurant_name, 'Restaurante'),
           coalesce(t.dropoff_address, 'Sin dirección')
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

-- 2.3 Datos públicos del repartidor asignado (solo para el dueño del pedido).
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

-- ---------------------------------------------------------------------
-- 3. RLS en order_tracking
-- ---------------------------------------------------------------------
drop policy if exists "tracking: disponible para repartidores" on public.order_tracking;
drop policy if exists "tracking: leer mi viaje asignado" on public.order_tracking;
drop policy if exists "tracking: leer propios" on public.order_tracking;

-- Una sola política SELECT combinada (evita multiple_permissive_policies).
create policy "tracking: leer tracking" on public.order_tracking
  for select to authenticated
  using (
    exists (
      select 1 from public.orders o
       where o.id = order_tracking.order_id
         and o.user_id = (select auth.uid())
    )
    or courier_id = (select auth.uid())
    or (
      courier_id is null
      and stage = 'preparing'
      and exists (
        select 1 from public.couriers c
         where c.id = (select auth.uid())
           and c.status = 'approved'
           and c.is_online = true
      )
    )
  );

drop policy if exists "tracking: actualizar mi ubicación" on public.order_tracking;
create policy "tracking: actualizar mi ubicación" on public.order_tracking
  for update to authenticated
  using (courier_id = (select auth.uid()) and stage in ('assigned','picked_up','arriving'))
  with check (courier_id = (select auth.uid()) and stage in ('assigned','picked_up','arriving'));

grant update (courier_lat, courier_lng, courier_heading) on public.order_tracking to authenticated;

-- ---------------------------------------------------------------------
-- 4. Trigger de timestamps (simplificado).
-- ---------------------------------------------------------------------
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
