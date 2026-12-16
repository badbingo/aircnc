-- UI overhaul: explicit unit usage intent, independent of market lifecycle.
-- Historical rows remain unknown; available must not be inferred as rental-ready
-- or owner-occupied. Existing clients continue to read/write units.status.

alter table public.units
  add column if not exists usage_mode text not null default 'unknown';

alter table public.units
  drop constraint if exists units_usage_mode_valid;
alter table public.units
  add constraint units_usage_mode_valid
  check (usage_mode in ('unknown', 'rental_ready', 'owner_occupied', 'unavailable'));

-- The membership view is the lightweight portfolio source for iOS and Web.
-- Keep its original columns/order-compatible names and append nullable fields;
-- PostgreSQL views cannot drop/reorder existing columns with create or replace.
create or replace view public.memberships
with (security_invoker = true) as
select
  p.id as membership_id,
  p.id as property_id,
  p.name as property_name,
  u.id as unit_id,
  u.name as unit_name,
  null::uuid as tenancy_id,
  'landlord'::text as role,
  'active'::text as status,
  p.created_at as joined_at,
  u.usage_mode,
  (
    select t.id
    from public.tenancies t
    where t.unit_id = u.id and t.status = 'active'
    order by t.created_at desc
    limit 1
  ) as active_tenancy_id,
  u.bedrooms,
  u.bathrooms,
  u.square_feet,
  u.status as unit_status,
  p.city,
  p.state,
  p.property_type,
  p.archived_at as property_archived_at
from public.properties p
join public.units u on u.property_id = p.id
where p.owner_id = auth.uid() and u.archived_at is null and p.archived_at is null
union all
select
  tm.id as membership_id,
  p.id as property_id,
  p.name as property_name,
  u.id as unit_id,
  u.name as unit_name,
  t.id as tenancy_id,
  tm.role as role,
  tm.status,
  tm.joined_at,
  u.usage_mode,
  t.id as active_tenancy_id,
  u.bedrooms,
  u.bathrooms,
  u.square_feet,
  u.status as unit_status,
  p.city,
  p.state,
  p.property_type,
  p.archived_at as property_archived_at
from public.tenant_members tm
join public.tenancies t on t.id = tm.tenancy_id
join public.units u on u.id = t.unit_id
join public.properties p on p.id = u.property_id
where tm.user_id = auth.uid() and t.status = 'active' and tm.status = 'active';

grant select on public.memberships to authenticated;

comment on column public.units.usage_mode is
  'Explicit landlord usage intent. Unknown is not evidence of vacancy or owner occupancy. Active tenancy takes display precedence.';
