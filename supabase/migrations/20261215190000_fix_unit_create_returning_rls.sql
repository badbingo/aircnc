-- Creating a Unit through PostgREST uses INSERT ... RETURNING because the
-- client decodes the created row. The combined SELECT policy called
-- authz.can_manage_scope(property_id, id), whose Unit existence subquery could
-- not see the just-inserted row under the statement's RLS snapshot. The INSERT
-- WITH CHECK passed, but RETURNING raised 42501 and rolled the insert back.
--
-- Owners already pass the INSERT check using only properties.owner_id. Use the
-- same direct ownership lookup for Unit reads, while retaining the existing
-- tenant policy for active Unit/property-scoped tenancies.

drop policy if exists "units select owner" on public.units;
create policy "units select owner"
on public.units
for select
to authenticated
using (authz.is_property_owner(property_id));

-- Keep the pre-existing combined policy for tenant access. Its OR already
-- grants owners access to committed rows; the direct owner policy additionally
-- makes the new row visible to RETURNING without recursive Unit lookup.
