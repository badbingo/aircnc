-- Explicit permanent deletion for owner-managed household service contacts.
-- These rows are descriptive only and are not referenced by maintenance
-- requests or plans. Archiving remains available for reversible removal.

revoke delete on public.household_service_providers from public, anon, authenticated;
grant delete on public.household_service_providers to authenticated;

drop policy if exists "household service providers owner delete"
  on public.household_service_providers;
create policy "household service providers owner delete"
on public.household_service_providers for delete to authenticated
using (authz.is_property_owner(property_id));
