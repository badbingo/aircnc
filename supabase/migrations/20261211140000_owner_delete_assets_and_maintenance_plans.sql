-- Explicit permanent deletion for owner-managed assets and recurring plans.
-- Existing foreign keys provide the intended dependent behavior:
--   maintenance_plans.asset_id -> property_assets.id ON DELETE SET NULL
--   maintenance_plan_completions.plan_id -> maintenance_plans.id ON DELETE CASCADE
-- Maintenance requests are independent and are never deleted here.
-- Completion history remains insert-only through its existing owner workflow;
-- no direct DELETE grant is added for it.

revoke delete on public.maintenance_plan_completions from authenticated, anon;
grant delete on public.property_assets, public.maintenance_plans to authenticated;

drop policy if exists "property assets owner delete" on public.property_assets;
create policy "property assets owner delete" on public.property_assets
for delete to authenticated
using (authz.can_manage_unit(unit_id));

drop policy if exists "maintenance plans owner delete" on public.maintenance_plans;
create policy "maintenance plans owner delete" on public.maintenance_plans
for delete to authenticated
using (authz.can_manage_unit(unit_id));
