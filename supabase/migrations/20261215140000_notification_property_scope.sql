-- Task7: expose property scope in the inbox and allow property-level
-- maintenance notifications without requiring a non-NULL tenancy.

do $$
begin
  if not exists (
    select 1 from pg_attribute a
    where a.attrelid = 'public.notification_view'::regclass
      and a.attname = 'property_id' and a.attnum > 0 and not a.attisdropped
  ) then
    alter type public.notification_view add attribute property_id uuid;
  end if;
end
$$;

create or replace function authz.notification_view(
  n public.notifications,
  p_user_id uuid
)
returns public.notification_view
language sql
stable
security definer
set search_path = public
as $$
  select row(
    n.id, n.category, n.kind, n.title_key, n.body_key, n.body_params,
    n.resource_type, n.resource_id, n.tenancy_id, n.unit_id,
    n.read_at, n.created_at, authz.notification_can_open(n, p_user_id),
    n.property_id
  )::public.notification_view;
$$;

revoke all on function authz.notification_view(public.notifications, uuid)
  from public, anon, authenticated;
grant execute on function authz.notification_view(public.notifications, uuid)
  to service_role;

create or replace function authz.notification_can_open(
  n public.notifications,
  p_user_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select case n.resource_type
    when 'message' then exists (
      select 1
      from public.messages m
      join public.tenancies t on t.id = m.tenancy_id
      join public.properties p on p.id = t.property_id
      where m.id = n.resource_id
        and (
          p.owner_id = p_user_id
          or (t.status = 'active' and exists (
            select 1 from public.tenant_members tm
            where tm.tenancy_id = t.id and tm.user_id = p_user_id
              and tm.status = 'active' and m.created_at >= tm.joined_at
          ))
        )
    )
    when 'maintenance_request' then exists (
      select 1
      from public.maintenance_requests r
      join public.properties p on p.id = r.property_id
      left join public.tenancies t on t.id = r.tenancy_id
      where r.id = n.resource_id
        and (
          p.owner_id = p_user_id
          or (r.tenancy_id is null
              and authz.is_active_tenant_for_scope(r.property_id, r.unit_id, p_user_id))
          or (t.status = 'active' and exists (
            select 1 from public.tenant_members tm
            where tm.tenancy_id = t.id and tm.user_id = p_user_id
              and tm.status = 'active'
          ))
        )
    )
    when 'invitation' then exists (
      select 1 from public.invitations i
      where i.id = n.resource_id and i.invited_by = p_user_id
    )
    else false
  end;
$$;

revoke all on function authz.notification_can_open(public.notifications, uuid)
  from public, anon, authenticated;
grant execute on function authz.notification_can_open(public.notifications, uuid)
  to service_role;

notify pgrst, 'reload schema';
