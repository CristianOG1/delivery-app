-- =====================================================================
-- Fase 1: Seguridad y salud de BD/Pagos
-- Aplicado al proyecto remoto como migración `fase1_seguridad_salud_bd`.
-- Este archivo es el registro versionado de lo que quedó en la BD.
--
-- Resumen:
--   1. couriers_guard: la auto-aprobación sigue bloqueada; se quita el
--      auth.role() deprecado y la ejecución pública (SECURITY INVOKER).
--   2. courier_documents_guard: idem + valida que file_path viva en la
--      carpeta del propio repartidor.
--   3. Bucket courier-documents: límite real de 5 MB y MIME permitidos.
--   4. profiles: espejo sincronizado de auth.users.user_metadata.
--      NO es autoritativo (user_metadata es editable por el usuario).
--   5. order_tracking_touch: search_path fijo.
--   6. orders_create_tracking: "best effort"; ya no puede revertir el pago.
--   7. GRANTs mínimos para anon/authenticated.
--   8. Índices que faltaban en las FKs.
-- =====================================================================

-- ---------------------------------------------------------------------
-- BLOQUE 1: couriers_guard
-- ---------------------------------------------------------------------
create or replace function public.couriers_guard()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  -- Sin identidad de usuario final (SQL Editor o service_role) no es una
  -- petición de cliente: se permite cambiar el status (aprobación manual).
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

-- ---------------------------------------------------------------------
-- BLOQUE 2: courier_documents_guard
-- ---------------------------------------------------------------------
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

  -- Cada vez que el repartidor sube o reemplaza un archivo, vuelve a revisión.
  new.status := 'pending';
  new.uploaded_at := now();

  -- El archivo tiene que vivir en la carpeta del propio repartidor.
  if new.file_path is null
     or split_part(new.file_path, '/', 1) <> new.courier_id::text then
    raise exception 'La ruta del documento no es válida';
  end if;

  return new;
end;
$$;

revoke execute on function public.courier_documents_guard() from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- BLOQUE 3: límites del bucket + WITH CHECK explícito en Storage
-- ---------------------------------------------------------------------
update storage.buckets
   set file_size_limit   = 5242880,  -- 5 MB
       allowed_mime_types = array['image/jpeg','image/png','application/pdf']
 where id = 'courier-documents';

alter policy "docs storage: reemplazar propios" on storage.objects
  with check (
    bucket_id = 'courier-documents'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

-- ---------------------------------------------------------------------
-- BLOQUE 4: sincronizar public.profiles con auth.users
-- ---------------------------------------------------------------------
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

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

drop trigger if exists on_auth_user_updated on auth.users;
create trigger on_auth_user_updated
  after update of raw_user_meta_data on auth.users
  for each row execute function public.handle_new_user();

-- Backfill de las filas que estaban desincronizadas.
update public.profiles p
   set full_name  = coalesce(nullif(u.raw_user_meta_data ->> 'full_name', ''), p.full_name),
       phone      = coalesce(nullif(u.raw_user_meta_data ->> 'phone', ''), p.phone),
       updated_at = now()
  from auth.users u
 where u.id = p.id
   and (   p.full_name is distinct from coalesce(nullif(u.raw_user_meta_data ->> 'full_name', ''), p.full_name)
        or p.phone     is distinct from coalesce(nullif(u.raw_user_meta_data ->> 'phone', ''), p.phone));

drop policy "Users can view own profile"   on public.profiles;
drop policy "Users can update own profile" on public.profiles;

create policy "perfil: leer propio" on public.profiles
  for select to authenticated
  using ((select auth.uid()) = id);

create policy "perfil: actualizar propio" on public.profiles
  for update to authenticated
  using ((select auth.uid()) = id)
  with check ((select auth.uid()) = id);

-- ---------------------------------------------------------------------
-- BLOQUE 5: search_path fijo + revocar RPC del trigger de tracking
-- ---------------------------------------------------------------------
create or replace function public.order_tracking_touch()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  new.updated_at := now();
  if new.stage = 'on_the_way' and old.stage is distinct from 'on_the_way' then
    new.on_the_way_at := now();
  end if;
  if new.stage = 'delivered' and old.stage is distinct from 'delivered' then
    new.delivered_at := now();
  end if;
  return new;
end;
$$;

revoke execute on function public.orders_create_tracking() from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- BLOQUE 6: orders_create_tracking a prueba de fallos
-- ---------------------------------------------------------------------
create or replace function public.orders_create_tracking()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- Copiar restaurante/coordenadas es "best effort": si falla, NO debe
  -- revertir el UPDATE que marca el pedido como pagado.
  begin
    insert into public.order_tracking (order_id, restaurant_name, restaurant_lat, restaurant_lng)
    select new.id, r.name, r.lat, r.lng
      from public.order_items oi
      join public.menu_items mi on mi.id = oi.menu_item_id
      join public.restaurants r on r.id = mi.restaurant_id
     where oi.order_id = new.id
     limit 1
    on conflict (order_id) do nothing;
  exception when others then
    raise warning 'No se pudo copiar el restaurante al tracking del pedido %: %', new.id, sqlerrm;
  end;

  -- Garantizar SIEMPRE una fila de seguimiento.
  insert into public.order_tracking (order_id) values (new.id)
  on conflict (order_id) do nothing;

  return new;
end;
$$;

revoke execute on function public.orders_create_tracking() from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- BLOQUE 7: GRANTs mínimos
-- ---------------------------------------------------------------------
revoke truncate, references, trigger on
  public.couriers, public.courier_documents, public.deliveries,
  public.profiles, public.orders, public.order_items, public.order_tracking,
  public.restaurants, public.menu_items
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

-- ---------------------------------------------------------------------
-- BLOQUE 8: índices faltantes
-- ---------------------------------------------------------------------
create index if not exists order_items_menu_item_id_idx on public.order_items (menu_item_id);
create index if not exists deliveries_order_id_idx      on public.deliveries (order_id);
