-- Storage object namespaces must point at real property content records.
--
-- Clients upload before inserting attachments/asset_documents so that a failed
-- metadata request can be rolled back. Authorization therefore checks the
-- parent profile_item/asset, not the later registration row. This prevents
-- objects being written under nonexistent item/asset UUIDs where even the
-- owner could never read or remove them.
--
-- Owner DELETE deliberately uses the parent too: clients delete the metadata
-- row before best-effort Storage cleanup, so requiring the registration row
-- would make that cleanup fail after a successful metadata deletion.

create or replace function authz.can_manage_asset_file(path text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.property_assets a
    where a.id::text = lower((storage.foldername(path))[2])
      and lower((storage.foldername(path))[1]) = coalesce(a.unit_id::text, a.property_id::text)
      and authz.can_manage_scope(a.property_id, a.unit_id)
  );
$$;

revoke all on function authz.can_manage_asset_file(text) from public, anon;
grant execute on function authz.can_manage_asset_file(text) to authenticated;

create or replace function authz.can_manage_property_file(path text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.profile_items pi
    where pi.id::text = lower((storage.foldername(path))[2])
      and lower((storage.foldername(path))[1]) = coalesce(pi.unit_id::text, pi.property_id::text)
      and authz.can_manage_scope(pi.property_id, pi.unit_id)
  );
$$;

revoke all on function authz.can_manage_property_file(text) from public, anon;
grant execute on function authz.can_manage_property_file(text) to authenticated;

drop policy if exists "asset files owner select" on storage.objects;
create policy "asset files owner select" on storage.objects for select to authenticated
using (bucket_id = 'asset-files' and authz.can_manage_asset_file(name));

drop policy if exists "asset files owner insert" on storage.objects;
create policy "asset files owner insert" on storage.objects for insert to authenticated
with check (bucket_id = 'asset-files' and authz.can_manage_asset_file(name));

drop policy if exists "asset files owner update" on storage.objects;
create policy "asset files owner update" on storage.objects for update to authenticated
using (bucket_id = 'asset-files' and authz.can_manage_asset_file(name))
with check (bucket_id = 'asset-files' and authz.can_manage_asset_file(name));

drop policy if exists "asset files owner delete" on storage.objects;
create policy "asset files owner delete" on storage.objects for delete to authenticated
using (bucket_id = 'asset-files' and authz.can_manage_asset_file(name));

drop policy if exists "property files insert owner" on storage.objects;
create policy "property files insert owner" on storage.objects for insert to authenticated
with check (bucket_id = 'property-files' and authz.can_manage_property_file(name));

drop policy if exists "property files update owner" on storage.objects;
create policy "property files update owner" on storage.objects for update to authenticated
using (bucket_id = 'property-files' and authz.can_manage_property_file(name))
with check (bucket_id = 'property-files' and authz.can_manage_property_file(name));
