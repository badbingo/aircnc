-- Task5/Task7: bulk profile sharing follows the target tenancy's exact
-- property/unit scope. p_unit_id remains in the signature for compatibility;
-- the tenancy is authoritative, including NULL units for whole-home and
-- property-level tenancies.

create or replace function public.set_unit_profile_grants(
  p_unit_id uuid,
  p_tenancy_id uuid,
  p_mode text
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_tenancy public.tenancies%rowtype;
  v_item public.profile_items%rowtype;
  v_count integer := 0;
  v_enabled boolean;
begin
  if p_tenancy_id is null then
    raise exception 'tenancy is required' using errcode = '23514';
  end if;
  if p_mode not in ('all', 'none', 'recommended') then
    raise exception 'invalid grant mode' using errcode = '22023';
  end if;

  select * into v_tenancy
  from public.tenancies
  where id = p_tenancy_id and status = 'active';
  if v_tenancy.id is null
     or not authz.can_manage_scope(v_tenancy.property_id, v_tenancy.unit_id) then
    raise exception 'tenancy scope not found or access denied' using errcode = '42501';
  end if;

  for v_item in
    select *
    from public.profile_items
    where property_id = v_tenancy.property_id
      and unit_id is not distinct from v_tenancy.unit_id
      and archived_at is null
  loop
    -- Financial and private categories never enter any bulk mode.
    if not authz.profile_item_category_shareable(v_item.category) then
      continue;
    end if;

    v_enabled := p_mode = 'all'
      or (p_mode = 'recommended' and v_item.category in (
        'check_in', 'check_out', 'parking_access', 'utilities', 'internet',
        'appliances', 'instructions', 'maintenance'
      ));

    perform public.set_profile_item_grant(v_item.id, p_tenancy_id, v_enabled, null);
    v_count := v_count + 1;
  end loop;

  return v_count;
end;
$$;

revoke all on function public.set_unit_profile_grants(uuid, uuid, text) from public, anon;
grant execute on function public.set_unit_profile_grants(uuid, uuid, text) to authenticated;

notify pgrst, 'reload schema';
