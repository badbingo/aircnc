-- Restore real landlord Unit rows for portfolio counts, filters and deep links.
-- The property-level row remains separate (unit_id = NULL); a NULL unit is
-- never a synthetic Unit. Explicit whole-home properties have no Unit rows.

create or replace view public.memberships
with (security_invoker = true) as
select
  p.id as membership_id,
  p.id as property_id,
  p.name as property_name,
  null::uuid as unit_id,
  null::text as unit_name,
  null::uuid as tenancy_id,
  'landlord'::text as role,
  'active'::text as status,
  p.created_at as joined_at,
  null::text as usage_mode,
  null::uuid as active_tenancy_id,
  null::numeric(3,1) as bedrooms,
  null::numeric(3,1) as bathrooms,
  null::integer as square_feet,
  null::text as unit_status,
  p.city,
  p.state,
  p.property_type,
  p.archived_at as property_archived_at
from public.properties p
where p.owner_id = auth.uid() and p.archived_at is null
union all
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
    where t.property_id = p.id
      and t.unit_id = u.id
      and t.status = 'active'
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
where p.owner_id = auth.uid()
  and p.archived_at is null
  and u.archived_at is null
union all
select
  tm.id as membership_id,
  p.id as property_id,
  p.name as property_name,
  t.unit_id,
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
join public.properties p on p.id = t.property_id
left join public.units u on u.id = t.unit_id and u.property_id = t.property_id
where tm.user_id = auth.uid() and t.status = 'active' and tm.status = 'active';

grant select on public.memberships to authenticated;

-- A landlord can record an existing rental without first creating a login or
-- tenancy. This is occupancy evidence, not a replacement tenancy record.
alter table public.units
  drop constraint if exists units_usage_mode_valid;
alter table public.units
  add constraint units_usage_mode_valid
  check (usage_mode in ('unknown', 'rental_ready', 'rented', 'owner_occupied', 'unavailable'));

comment on column public.units.usage_mode is
  'Explicit occupancy/use intent. Rented means actually occupied by a tenant; active tenancy still takes display precedence and is managed in leasing.';
