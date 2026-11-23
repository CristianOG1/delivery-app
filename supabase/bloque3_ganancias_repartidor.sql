-- =====================================================================
-- Bloque 3: Ganancias reales del repartidor (tarifa por distancia + propina)
-- ESTADO: PROPUESTO — pendiente de confirmación del usuario.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. orders: propina del cliente
-- ---------------------------------------------------------------------
alter table public.orders
  add column if not exists tip numeric(10,2) not null default 0;

alter table public.orders
  drop constraint if exists orders_tip_check;
alter table public.orders
  add constraint orders_tip_check check (tip >= 0);

-- ---------------------------------------------------------------------
-- 2. Funciones auxiliares inmutables en `private`
-- ---------------------------------------------------------------------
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

-- ---------------------------------------------------------------------
-- 3. advance_delivery_status: ganancia real + propina al entregar
-- ---------------------------------------------------------------------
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
