-- R7: private acquisition records can be cleared by their property owner.
-- The original table uses property_id as its primary key. Add a stable row ID
-- for the platform's scoped DELETE contract without rebuilding that key or
-- changing any existing values. No tenant/public read grant is added.

alter table public.property_private_details
  add column if not exists id uuid;

update public.property_private_details
set id = gen_random_uuid()
where id is null;

alter table public.property_private_details
  alter column id set default gen_random_uuid(),
  alter column id set not null;

create unique index if not exists property_private_details_id_key
  on public.property_private_details(id);

revoke delete on public.property_private_details from public, anon;
grant delete on public.property_private_details to authenticated;

drop policy if exists "property private details owner delete" on public.property_private_details;
create policy "property private details owner delete"
  on public.property_private_details
  for delete to authenticated
  using (authz.is_property_owner(property_id));

comment on column public.property_private_details.id is
  'Stable row identifier for owner-scoped mutations; property_id remains the original primary key.';
comment on policy "property private details owner delete" on public.property_private_details is
  'Only the property owner may permanently clear private acquisition details.';
