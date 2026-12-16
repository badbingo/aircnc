-- Keep exactly one landlord membership/context row per property. Portfolio
-- cards need all real Units, but returning them as membership rows makes
-- context switching ambiguous. Carry read-only summaries on the property row
-- instead; an empty array means no real Unit, never a synthetic NULL Unit.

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
  p.archived_at as property_archived_at,
  coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', u.id,
      'name', u.name,
      'usage_mode', u.usage_mode,
      'active_tenancy_id', (
        select t.id from public.tenancies t
        where t.property_id = u.property_id
          and t.unit_id = u.id
          and t.status = 'active'
        order by t.created_at desc
        limit 1
      ),
      'bedrooms', u.bedrooms,
      'bathrooms', u.bathrooms,
      'square_feet', u.square_feet,
      'status', u.status
    ) order by u.created_at asc, u.name asc)
    from public.units u
    where u.property_id = p.id and u.archived_at is null
  ), '[]'::jsonb) as unit_summaries
from public.properties p
where p.owner_id = auth.uid() and p.archived_at is null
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
  p.archived_at as property_archived_at,
  null::jsonb as unit_summaries
from public.tenant_members tm
join public.tenancies t on t.id = tm.tenancy_id
join public.properties p on p.id = t.property_id
left join public.units u on u.id = t.unit_id and u.property_id = t.property_id
where tm.user_id = auth.uid() and t.status = 'active' and tm.status = 'active';

grant select on public.memberships to authenticated;
