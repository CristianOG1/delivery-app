-- =====================================================================
-- Bloque 2: Dirección exacta del cliente + Ruta real por calles y ETA
-- Registro versionado de la migración del Bloque 2.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. orders: dirección exacta del cliente
-- ---------------------------------------------------------------------
alter table public.orders
  add column if not exists dropoff_address text,
  add column if not exists dropoff_lat     double precision,
  add column if not exists dropoff_lng     double precision;

-- order_tracking ya tenía dropoff_address/lat/lng; se mantienen.

-- ---------------------------------------------------------------------
-- 2. orders_create_tracking: copia la dirección del cliente al tracking
-- ---------------------------------------------------------------------
create or replace function public.orders_create_tracking()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  begin
    insert into public.order_tracking (
      order_id, restaurant_name, restaurant_lat, restaurant_lng,
      dropoff_address, dropoff_lat, dropoff_lng
    )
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

-- ---------------------------------------------------------------------
-- 3. advance_delivery_status: dropoff_address real al insertar en deliveries
-- ---------------------------------------------------------------------
-- Ya usa coalesce(t.dropoff_address, 'Sin dirección'); con Bloque 2
-- tracking.dropoff_address queda poblado desde orders. Se recrea la función
-- para dejar explícito el uso de la dirección real del pedido.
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
           coalesce(nullif(trim(t.dropoff_address), ''), 'Sin dirección')
      from public.order_tracking t
     where t.order_id = p_order_id
       and not exists (select 1 from public.deliveries d where d.order_id = t.order_id);
  end if;
end;
$$;

revoke execute on function private.advance_delivery_status(uuid, text) from public, anon;
grant execute on function private.advance_delivery_status(uuid, text) to authenticated;

-- El wrapper público ya existe; solo se recompila para apuntar a la nueva
-- implementación (CREATE OR REPLACE mantiene la firma).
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
