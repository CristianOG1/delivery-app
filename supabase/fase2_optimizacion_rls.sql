-- =====================================================================
-- Fase 2: optimización de RLS (InitPlan) + índice de "Mis pedidos"
-- Aplicado al proyecto remoto como migración `fase2_optimizacion_rls`.
-- Este archivo es el registro versionado de lo que quedó en la BD.
--
-- Contexto: el linter de rendimiento marcaba 10 avisos `auth_rls_initplan`
-- porque `auth.uid()` se evaluaba por fila en vez de una sola vez por
-- consulta. Envolverlo en `(select auth.uid())` crea un InitPlan y el
-- resultado se reutiliza.
--
-- Se conserva EXACTAMENTE la misma lógica y los mismos roles (`authenticated`)
-- que quedaron validados en la Fase 1. Idempotente: DROP POLICY IF EXISTS
-- antes de cada CREATE POLICY.
-- =====================================================================

-- ---------------------------------------------------------------------
-- couriers
-- ---------------------------------------------------------------------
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

-- ---------------------------------------------------------------------
-- courier_documents
-- ---------------------------------------------------------------------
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

-- ---------------------------------------------------------------------
-- deliveries
-- ---------------------------------------------------------------------
drop policy if exists "viajes: leer propios" on public.deliveries;
create policy "viajes: leer propios" on public.deliveries
  for select to authenticated
  using ((select auth.uid()) = courier_id);

-- ---------------------------------------------------------------------
-- orders
-- ---------------------------------------------------------------------
drop policy if exists "Ver mis pedidos" on public.orders;
create policy "Ver mis pedidos" on public.orders
  for select to authenticated
  using (user_id = (select auth.uid()));

-- ---------------------------------------------------------------------
-- order_items
-- ---------------------------------------------------------------------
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

-- ---------------------------------------------------------------------
-- order_tracking
-- ---------------------------------------------------------------------
drop policy if exists "tracking: leer propios" on public.order_tracking;
create policy "tracking: leer propios" on public.order_tracking
  for select to authenticated
  using (
    exists (
      select 1
        from public.orders o
       where o.id = order_tracking.order_id
         and o.user_id = (select auth.uid())
    )
  );

-- ---------------------------------------------------------------------
-- Índice compuesto para "Mis pedidos"
-- ---------------------------------------------------------------------
-- La consulta real (lib/providers/tracking_provider.dart) filtra por
-- user_id y ordena por created_at DESC con limit 50.
create index if not exists orders_user_id_created_at_idx
  on public.orders (user_id, created_at desc);

-- El índice simple quedaba cubierto por el compuesto (prefijo user_id).
drop index if exists public.orders_user_id_idx;
