-- Property-scope core: property_id is mandatory; unit_id is optional only for
-- explicit property-level relationships (whole_home in the current model).
-- No development rows are copied, backfilled or deleted.

do $$
declare
  v_unit_count bigint;
begin
  select count(*) into v_unit_count from public.units;
  if v_unit_count > 0 then
    raise exception
      'PROPERTY_SCOPE_RESET_REQUIRED: public.units contains % row(s). This rebuild does not migrate legacy unit-scoped rows. Obtain explicit user confirmation for the intended development database and clear/recreate it before applying this migration; no rows were deleted by this migration.',
      v_unit_count
      using errcode = 'P0001';
  end if;
end
$$;

-- ---------------------------------------------------------------------------
-- Scope columns and integrity
-- ---------------------------------------------------------------------------

alter table public.tenancies
  add column if not exists property_id uuid references public.properties(id) on delete restrict;
alter table public.invitations
  add column if not exists property_id uuid references public.properties(id) on delete restrict;
alter table public.messages
  add column if not exists property_id uuid references public.properties(id) on delete restrict;

alter table public.tenancies alter column unit_id drop not null;
alter table public.invitations alter column unit_id drop not null;
alter table public.messages alter column unit_id drop not null;

-- The guard above proves the legacy unit-backed tables are empty. These
-- statements therefore do not fabricate property values for existing rows.
alter table public.tenancies alter column property_id set not null;
alter table public.invitations alter column property_id set not null;
alter table public.messages alter column property_id set not null;

do $$
declare
  v_table text;
  v_constraint text;
begin
  foreach v_table in array array['tenancies', 'invitations', 'messages']
  loop
    v_constraint := v_table || '_property_id_fkey';
    if not exists (
      select 1 from pg_constraint c
      join pg_class r on r.oid = c.conrelid
      join pg_namespace n on n.oid = r.relnamespace
      where n.nspname = 'public' and r.relname = v_table and c.conname = v_constraint
    ) then
      execute format(
        'alter table public.%I add constraint %I foreign key (property_id) references public.properties(id) on delete restrict',
        v_table, v_constraint
      );
    end if;
  end loop;
end
$$;

create index if not exists tenancies_property_unit_idx
  on public.tenancies(property_id, unit_id);
create index if not exists invitations_property_unit_status_idx
  on public.invitations(property_id, unit_id, status, created_at desc);
create index if not exists messages_property_unit_created_idx
  on public.messages(property_id, unit_id, created_at desc);

-- MATCH SIMPLE means a NULL unit skips the composite FK while property_id
-- remains mandatory. A non-null unit can never point at another property or
-- be moved to another property while dependent rows exist.
do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'units_property_id_id_key'
      and conrelid = 'public.units'::regclass
  ) then
    alter table public.units
      add constraint units_property_id_id_key unique (property_id, id);
  end if;
end
$$;

do $$
declare
  v_table text;
  v_delete_action text;
  v_constraint text;
begin
  foreach v_table in array array['tenancies', 'invitations', 'messages']
  loop
    v_constraint := v_table || '_property_unit_fkey';
    if not exists (
      select 1 from pg_constraint c
      join pg_class r on r.oid = c.conrelid
      join pg_namespace n on n.oid = r.relnamespace
      where n.nspname = 'public' and r.relname = v_table and c.conname = v_constraint
    ) then
      v_delete_action := case when v_table = 'messages' then 'cascade' else 'restrict' end;
      execute format(
        'alter table public.%I add constraint %I foreign key (property_id, unit_id) references public.units(property_id, id) on delete %s',
        v_table, v_constraint, v_delete_action
      );
    end if;
  end loop;
end
$$;

create or replace function authz.assert_property_unit_scope(
  p_property_id uuid,
  p_unit_id uuid,
  p_require_unit_in_multi_unit boolean
)
returns void
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_layout_mode text;
  v_unit_property_id uuid;
begin
  if p_property_id is null then
    raise exception 'property_id is required' using errcode = '23514';
  end if;

  select p.layout_mode into v_layout_mode
  from public.properties p where p.id = p_property_id
  for update;
  if not found then
    raise exception 'property not found' using errcode = '23503';
  end if;

  -- NULL is the pre-layout-mode legacy value. Treat it conservatively as
  -- whole_home for new relationships instead of allowing a null-mode bypass.
  if coalesce(v_layout_mode, 'whole_home') = 'whole_home' and p_unit_id is not null then
    raise exception 'whole_home scope cannot contain a unit' using errcode = '23514';
  end if;

  if p_unit_id is not null then
    select u.property_id into v_unit_property_id
    from public.units u where u.id = p_unit_id;
    if v_unit_property_id is null or v_unit_property_id <> p_property_id then
      raise exception 'unit must belong to property' using errcode = '23514';
    end if;
  elsif p_require_unit_in_multi_unit and v_layout_mode = 'multi_unit' then
    raise exception 'multi-unit tenancy/invitation/message requires unit_id'
      using errcode = '23514';
  end if;
end;
$$;

revoke all on function authz.assert_property_unit_scope(uuid, uuid, boolean)
  from public, anon, authenticated;

create or replace function authz.validate_tenancy_invitation_scope()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'UPDATE' then
    if old.property_id is distinct from new.property_id
       or old.unit_id is distinct from new.unit_id then
      raise exception 'tenancy/invitation property and unit scope are immutable'
        using errcode = '23514';
    end if;
  end if;
  -- Multi_unit permits property-level tenancies (shared/common scope), but
  -- invitations remain unit-bound unless the whole home is the only scope.
  perform authz.assert_property_unit_scope(
    new.property_id, new.unit_id, tg_table_name = 'invitations'
  );
  return new;
end;
$$;

revoke all on function authz.validate_tenancy_invitation_scope()
  from public, anon, authenticated;

drop trigger if exists validate_tenancy_property_scope on public.tenancies;
create trigger validate_tenancy_property_scope
before insert or update of property_id, unit_id on public.tenancies
for each row execute function authz.validate_tenancy_invitation_scope();

drop trigger if exists validate_invitation_property_scope on public.invitations;
create trigger validate_invitation_property_scope
before insert or update of property_id, unit_id on public.invitations
for each row execute function authz.validate_tenancy_invitation_scope();

create or replace function authz.validate_message_property_scope()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_tenancy public.tenancies%rowtype;
begin
  select * into v_tenancy from public.tenancies t where t.id = new.tenancy_id;
  if v_tenancy.id is null then
    raise exception 'message tenancy not found' using errcode = '23503';
  end if;
  if v_tenancy.property_id is distinct from new.property_id
     or v_tenancy.unit_id is distinct from new.unit_id then
    raise exception 'message scope must match its tenancy' using errcode = '23514';
  end if;
  perform authz.assert_property_unit_scope(new.property_id, new.unit_id, false);
  return new;
end;
$$;

revoke all on function authz.validate_message_property_scope()
  from public, anon, authenticated;

drop trigger if exists validate_message_property_scope on public.messages;
create trigger validate_message_property_scope
before insert or update of tenancy_id, property_id, unit_id on public.messages
for each row execute function authz.validate_message_property_scope();

create or replace function authz.validate_unit_layout_scope()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_layout_mode text;
begin
  select p.layout_mode into v_layout_mode
  from public.properties p where p.id = new.property_id
  for update;
  if found and coalesce(v_layout_mode, 'whole_home') = 'whole_home' then
    raise exception 'whole_home property cannot contain units' using errcode = '23514';
  end if;

  if tg_op = 'UPDATE' and old.property_id is distinct from new.property_id then
    raise exception 'unit property_id is immutable; recreate development data after explicit confirmation'
      using errcode = '23514';
  end if;
  return new;
end;
$$;

revoke all on function authz.validate_unit_layout_scope()
  from public, anon, authenticated;

drop trigger if exists validate_unit_layout_scope on public.units;
create trigger validate_unit_layout_scope
before insert or update of property_id on public.units
for each row execute function authz.validate_unit_layout_scope();

create or replace function authz.validate_property_layout_transition()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if coalesce(new.layout_mode, 'whole_home') = 'whole_home' and exists (
    select 1 from public.units u where u.property_id = new.id
  ) then
    raise exception 'cannot switch a property with units to whole_home; recreate development data after explicit confirmation'
      using errcode = '23514';
  end if;

  if new.layout_mode = 'multi_unit' and exists (
    select 1 from public.invitations i
    where i.property_id = new.id and i.unit_id is null
  ) then
    raise exception 'property-level invitation rows require unit assignment before multi_unit mode'
      using errcode = '23514';
  end if;
  return new;
end;
$$;

revoke all on function authz.validate_property_layout_transition()
  from public, anon, authenticated;

drop trigger if exists validate_property_layout_transition on public.properties;
create trigger validate_property_layout_transition
before update of layout_mode on public.properties
for each row execute function authz.validate_property_layout_transition();

-- ---------------------------------------------------------------------------
-- Centralized authorization. Relationship lookups are definer-owned to avoid
-- recursive RLS and never accept a role from the caller.
-- ---------------------------------------------------------------------------

create or replace function authz.is_active_tenant_for_scope(
  target_property uuid,
  target_unit uuid,
  target_user uuid default auth.uid()
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_user is not null and target_property is not null and exists (
    select 1
    from public.tenancies t
    join public.tenant_members tm on tm.tenancy_id = t.id
    where t.property_id = target_property
      and t.unit_id is not distinct from target_unit
      and t.status = 'active'
      and tm.user_id = target_user
      and tm.status = 'active'
  );
$$;

create or replace function authz.can_manage_scope(
  target_property uuid,
  target_unit uuid,
  target_user uuid default auth.uid()
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_user is not null and exists (
    select 1
    from public.properties p
    where p.id = target_property
      and p.owner_id = target_user
      and (
        target_unit is null
        or exists (
          select 1 from public.units u
          where u.id = target_unit and u.property_id = p.id
        )
      )
  );
$$;

create or replace function authz.can_access_scope(
  target_property uuid,
  target_unit uuid,
  target_user uuid default auth.uid()
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_user is not null and (
    authz.can_manage_scope(target_property, target_unit, target_user)
    or authz.is_active_tenant_for_scope(target_property, target_unit, target_user)
  );
$$;

create or replace function authz.can_manage_unit(
  target_unit uuid,
  target_user uuid default auth.uid()
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_user is not null and target_unit is not null and exists (
    select 1 from public.units u
    where u.id = target_unit
      and authz.can_manage_scope(u.property_id, u.id, target_user)
  );
$$;

create or replace function authz.is_active_tenant_for_unit(
  target_unit uuid,
  target_user uuid default auth.uid()
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_user is not null and target_unit is not null and exists (
    select 1
    from public.tenancies t
    join public.tenant_members tm on tm.tenancy_id = t.id
    where t.unit_id = target_unit
      and t.status = 'active'
      and tm.user_id = target_user
      and tm.status = 'active'
  );
$$;

create or replace function authz.is_active_tenant_for_property(
  target_property uuid,
  target_user uuid default auth.uid()
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_user is not null and target_property is not null and exists (
    select 1
    from public.tenancies t
    join public.tenant_members tm on tm.tenancy_id = t.id
    where t.property_id = target_property
      and t.status = 'active'
      and tm.user_id = target_user
      and tm.status = 'active'
  );
$$;

create or replace function authz.can_access_unit(
  target_unit uuid,
  target_user uuid default auth.uid()
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_user is not null and target_unit is not null and exists (
    select 1 from public.units u
    where u.id = target_unit
      and authz.can_access_scope(u.property_id, u.id, target_user)
  );
$$;

create or replace function authz.can_access_property(
  target_property uuid,
  target_user uuid default auth.uid()
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_user is not null and (
    authz.is_property_owner(target_property, target_user)
    or exists (
      select 1
      from public.tenancies t
      join public.tenant_members tm on tm.tenancy_id = t.id
      where t.property_id = target_property
        and t.status = 'active'
        and tm.user_id = target_user
        and tm.status = 'active'
    )
  );
$$;

create or replace function authz.can_manage_tenancy(
  target_tenancy uuid,
  target_user uuid default auth.uid()
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_user is not null and exists (
    select 1 from public.tenancies t
    where t.id = target_tenancy
      and authz.can_manage_scope(t.property_id, t.unit_id, target_user)
  );
$$;

create or replace function authz.can_access_tenancy(
  target_tenancy uuid,
  target_user uuid default auth.uid()
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_user is not null and (
    authz.can_manage_tenancy(target_tenancy, target_user)
    or exists (
      select 1
      from public.tenant_members tm
      join public.tenancies t on t.id = tm.tenancy_id
      where tm.tenancy_id = target_tenancy
        and tm.user_id = target_user
        and tm.status = 'active'
        and t.status = 'active'
    )
  );
$$;

revoke all on function authz.is_active_tenant_for_scope(uuid, uuid, uuid) from public, anon;
revoke all on function authz.can_manage_scope(uuid, uuid, uuid) from public, anon;
revoke all on function authz.can_access_scope(uuid, uuid, uuid) from public, anon;
revoke all on function authz.is_property_owner(uuid, uuid) from public, anon;
revoke all on function authz.can_manage_unit(uuid, uuid) from public, anon;
revoke all on function authz.can_access_unit(uuid, uuid) from public, anon;
revoke all on function authz.can_access_property(uuid, uuid) from public, anon;
revoke all on function authz.can_manage_tenancy(uuid, uuid) from public, anon;
revoke all on function authz.can_access_tenancy(uuid, uuid) from public, anon;
revoke all on function authz.is_active_tenant_for_unit(uuid, uuid) from public, anon;
revoke all on function authz.is_active_tenant_for_property(uuid, uuid) from public, anon;
revoke all on function authz.is_active_tenant_for_tenancy(uuid, uuid) from public, anon;

grant execute on function
  authz.is_active_tenant_for_scope(uuid, uuid, uuid),
  authz.can_manage_scope(uuid, uuid, uuid),
  authz.can_access_scope(uuid, uuid, uuid),
  authz.is_property_owner(uuid, uuid),
  authz.can_manage_unit(uuid, uuid),
  authz.can_access_unit(uuid, uuid),
  authz.can_access_property(uuid, uuid),
  authz.can_manage_tenancy(uuid, uuid),
  authz.can_access_tenancy(uuid, uuid),
  authz.is_active_tenant_for_unit(uuid, uuid),
  authz.is_active_tenant_for_property(uuid, uuid),
  authz.is_active_tenant_for_tenancy(uuid, uuid)
  to authenticated;

-- ---------------------------------------------------------------------------
-- Tenancy and membership policies
-- ---------------------------------------------------------------------------

drop policy if exists "tenancies select accessible" on public.tenancies;
create policy "tenancies select accessible" on public.tenancies for select to authenticated
using (authz.can_access_tenancy(id));

drop policy if exists "tenancies insert managed" on public.tenancies;
create policy "tenancies insert managed" on public.tenancies for insert to authenticated
with check (authz.can_manage_scope(property_id, unit_id));

drop policy if exists "tenancies update managed" on public.tenancies;
create policy "tenancies update managed" on public.tenancies for update to authenticated
using (authz.can_manage_tenancy(id))
with check (authz.can_manage_scope(property_id, unit_id));

drop policy if exists "units select accessible" on public.units;
create policy "units select accessible" on public.units for select to authenticated
using (
  authz.can_manage_scope(property_id, id)
  or authz.is_active_tenant_for_scope(property_id, id)
);

drop policy if exists "units insert owned" on public.units;
create policy "units insert owned" on public.units for insert to authenticated
with check (authz.is_property_owner(property_id));

drop policy if exists "units update owned" on public.units;
create policy "units update owned" on public.units for update to authenticated
using (authz.can_manage_scope(property_id, id))
with check (authz.can_manage_scope(property_id, id));

create or replace function public.audit_tenant_member_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_tenancy uuid;
  v_unit uuid;
  v_property uuid;
  v_action text;
begin
  v_tenancy = coalesce(new.tenancy_id, old.tenancy_id);
  select t.unit_id, t.property_id into v_unit, v_property
  from public.tenancies t where t.id = v_tenancy;

  if tg_op = 'INSERT' then v_action = 'membership.created';
  elsif tg_op = 'UPDATE' then
    if new.status = 'removed' and old.status is distinct from 'removed' then
      v_action = 'membership.revoked';
    else
      v_action = 'membership.updated';
    end if;
  else v_action = 'membership.removed';
  end if;

  insert into public.audit_events
    (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (
    auth.uid(), v_action, 'tenant_member', coalesce(new.id, old.id),
    v_property, v_unit,
    jsonb_build_object(
      'role', coalesce(new.role, old.role),
      'status', coalesce(new.status, old.status)
    )
  );
  return coalesce(new, old);
end;
$$;

revoke all on function public.audit_tenant_member_change()
  from public, anon, authenticated;

create or replace function public.audit_tenancy_lifecycle_change()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_action text;
begin
  if tg_op = 'INSERT' then v_action := 'tenancy.created';
  elsif tg_op = 'UPDATE' then
    if new.status = 'ended' and old.status is distinct from 'ended' then
      v_action := 'tenancy.ended';
    else
      v_action := 'tenancy.updated';
    end if;
  else v_action := 'tenancy.deleted';
  end if;

  insert into public.audit_events
    (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (
    auth.uid(), v_action, 'tenancy', coalesce(new.id, old.id),
    coalesce(new.property_id, old.property_id),
    coalesce(new.unit_id, old.unit_id),
    jsonb_build_object('status', coalesce(new.status, old.status))
  );
  return coalesce(new, old);
end;
$$;

revoke all on function public.audit_tenancy_lifecycle_change()
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- memberships: exactly one landlord row per property; tenant rows preserve
-- the tenancy's nullable unit scope. Column order matches the latest view.
-- ---------------------------------------------------------------------------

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

-- ---------------------------------------------------------------------------
-- Invitations and acceptance
-- ---------------------------------------------------------------------------

revoke all on public.invitations from anon, authenticated;
grant select (
  id, property_id, unit_id, tenancy_id, invited_by, email, role, status,
  expires_at, accepted_at, revoked_at, created_at, application_id, listing_id
) on public.invitations to authenticated;

drop policy if exists "invitations select managing landlord" on public.invitations;
create policy "invitations select managing landlord" on public.invitations
for select to authenticated
using (authz.can_manage_scope(property_id, unit_id));

-- Property-aware creation. p_unit_id is null for a property-level lease; in
-- multi_unit mode the scope trigger rejects null.
create or replace function public.create_unit_invitation(
  p_property_id uuid,
  p_unit_id uuid,
  p_email text,
  p_expires_in_seconds integer default 604800,
  p_tenancy_id uuid default null,
  p_role text default 'tenant'
)
returns table (
  id uuid,
  property_id uuid,
  unit_id uuid,
  tenancy_id uuid,
  email text,
  role text,
  status text,
  expires_at timestamptz,
  created_at timestamptz,
  token text
)
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_email text;
  v_token text;
  v_invitation public.invitations%rowtype;
begin
  if auth.uid() is null
     or not authz.can_manage_scope(p_property_id, p_unit_id, auth.uid()) then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  if p_expires_in_seconds < 1 or p_expires_in_seconds > 2592000 then
    raise exception 'invalid invitation expiry';
  end if;
  if p_role not in ('tenant', 'co_tenant') then
    raise exception 'invalid invitation role';
  end if;

  v_email := lower(btrim(coalesce(p_email, '')));
  if char_length(v_email) > 254
     or v_email !~* '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
    raise exception 'invalid invitation email';
  end if;

  if p_tenancy_id is not null and not exists (
    select 1 from public.tenancies t
    where t.id = p_tenancy_id
      and t.property_id = p_property_id
      and t.unit_id is not distinct from p_unit_id
      and t.status = 'active'
  ) then
    raise exception 'invalid tenancy for property scope';
  end if;

  v_token := replace(replace(encode(gen_random_bytes(32), 'base64'), '+', '-'), '/', '_');
  v_token := rtrim(v_token, '=');

  insert into public.invitations (
    property_id, unit_id, tenancy_id, invited_by, email, token_hash,
    role, expires_at
  ) values (
    p_property_id, p_unit_id, p_tenancy_id, auth.uid(), v_email,
    encode(digest(v_token, 'sha256'), 'hex'), p_role,
    now() + make_interval(secs => p_expires_in_seconds)
  )
  returning * into v_invitation;

  insert into public.audit_events
    (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (
    auth.uid(), 'invitation.created', 'invitation', v_invitation.id,
    v_invitation.property_id, v_invitation.unit_id,
    jsonb_build_object('role', v_invitation.role, 'expires_at', v_invitation.expires_at)
  );

  return query select
    v_invitation.id, v_invitation.property_id, v_invitation.unit_id,
    v_invitation.tenancy_id, v_invitation.email, v_invitation.role,
    v_invitation.status, v_invitation.expires_at, v_invitation.created_at, v_token;
end;
$$;

-- Retain the original signature for existing unit callers (including the
-- marketplace RPC). A null unit has no inferable property and must use the
-- explicit property-aware signature above.
create or replace function public.create_unit_invitation(
  p_unit_id uuid,
  p_email text,
  p_expires_in_seconds integer default 604800,
  p_tenancy_id uuid default null,
  p_role text default 'tenant'
)
returns table (
  id uuid,
  unit_id uuid,
  tenancy_id uuid,
  email text,
  role text,
  status text,
  expires_at timestamptz,
  created_at timestamptz,
  token text
)
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_property_id uuid;
begin
  select u.property_id into v_property_id
  from public.units u where u.id = p_unit_id;

  return query
  select c.id, c.unit_id, c.tenancy_id, c.email, c.role, c.status,
         c.expires_at, c.created_at, c.token
  from public.create_unit_invitation(
    v_property_id, p_unit_id, p_email, p_expires_in_seconds,
    p_tenancy_id, p_role
  ) c;
end;
$$;

create or replace function public.revoke_unit_invitation(p_invitation_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_invitation public.invitations%rowtype;
begin
  if auth.uid() is null then raise exception 'not authorized'; end if;
  select * into v_invitation from public.invitations i
  where i.id = p_invitation_id for update;

  if v_invitation.id is null
     or not authz.can_manage_scope(
       v_invitation.property_id, v_invitation.unit_id, auth.uid()
     ) then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  if v_invitation.status <> 'pending' then
    raise exception 'invitation is not pending';
  end if;

  update public.invitations i
  set status = 'revoked', revoked_by = auth.uid(), revoked_at = now()
  where i.id = p_invitation_id;

  insert into public.audit_events
    (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (
    auth.uid(), 'invitation.revoked', 'invitation', v_invitation.id,
    v_invitation.property_id, v_invitation.unit_id, '{}'::jsonb
  );
end;
$$;

create or replace function public.preview_unit_invitation(p_token text)
returns table (
  status text,
  unit_name text,
  property_name text,
  property_city text,
  invited_email_hint text,
  expires_at timestamptz
)
language plpgsql
security definer
set search_path = public, auth, extensions
as $$
declare
  v_invitation public.invitations%rowtype;
  v_email text;
  v_local text;
  v_domain text;
  v_email_hint text;
begin
  select * into v_invitation from public.invitations i
  where i.token_hash = encode(digest(coalesce(p_token, ''), 'sha256'), 'hex');
  if v_invitation.id is null then
    return query select
      'not_found'::text, null::text, null::text, null::text,
      null::text, null::timestamptz;
    return;
  end if;

  v_email := v_invitation.email;
  v_local := split_part(v_email, '@', 1);
  v_domain := split_part(v_email, '@', 2);
  v_email_hint := case when char_length(v_local) <= 1 then '***@' || v_domain
    else left(v_local, 1) || '***@' || v_domain end;

  if v_invitation.status = 'revoked' then
    v_invitation.status := 'revoked';
  elsif v_invitation.status = 'accepted' then
    v_invitation.status := 'accepted';
  elsif v_invitation.expires_at <= now() then
    v_invitation.status := 'expired';
  else
    v_invitation.status := 'pending';
  end if;

  return query
  select v_invitation.status, u.name, p.name, p.city,
         v_email_hint, v_invitation.expires_at
  from public.properties p
  left join public.units u
    on u.id = v_invitation.unit_id and u.property_id = p.id
  where p.id = v_invitation.property_id;
end;
$$;

create or replace function public.accept_unit_invitation(p_token text)
returns table (
  tenancy_id uuid,
  membership_id uuid,
  unit_id uuid,
  unit_name text,
  property_id uuid,
  property_name text,
  role text
)
language plpgsql
security definer
set search_path = public, auth, extensions
as $$
declare
  v_invitation public.invitations%rowtype;
  v_user_email text;
  v_tenancy public.tenancies%rowtype;
  v_member public.tenant_members%rowtype;
begin
  if auth.uid() is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;

  select * into v_invitation from public.invitations i
  where i.token_hash = encode(digest(coalesce(p_token, ''), 'sha256'), 'hex')
  for update;
  if v_invitation.id is null then raise exception 'invitation_not_found'; end if;
  if v_invitation.status = 'revoked' then raise exception 'invitation_revoked'; end if;
  if v_invitation.status = 'accepted' then raise exception 'invitation_used'; end if;
  if v_invitation.expires_at <= now() then raise exception 'invitation_expired'; end if;

  select lower(u.email) into v_user_email from auth.users u
  where u.id = auth.uid()
    and u.email_confirmed_at is not null
    and u.banned_until is null;
  if v_user_email is null or v_user_email <> v_invitation.email then
    raise exception 'invitation_email_mismatch';
  end if;

  -- Invitations always target a concrete unit in multi-unit properties.
  -- Property-level tenancies may have NULL units, but a forged legacy NULL
  -- invitation must not become an acceptance path into the common scope.
  perform authz.assert_property_unit_scope(
    v_invitation.property_id, v_invitation.unit_id, true
  );

  if v_invitation.tenancy_id is not null then
    select * into v_tenancy from public.tenancies t
    where t.id = v_invitation.tenancy_id for update;
  else
    insert into public.tenancies (property_id, unit_id, status)
    values (v_invitation.property_id, v_invitation.unit_id, 'active')
    returning * into v_tenancy;
  end if;

  if v_tenancy.id is null
     or v_tenancy.property_id is distinct from v_invitation.property_id
     or v_tenancy.unit_id is distinct from v_invitation.unit_id
     or v_tenancy.status <> 'active' then
    raise exception 'tenancy_not_active';
  end if;

  select * into v_member from public.tenant_members tm
  where tm.tenancy_id = v_tenancy.id and tm.user_id = auth.uid()
  for update;
  if v_member.id is null then
    insert into public.tenant_members (tenancy_id, user_id, role, status, joined_at)
    values (v_tenancy.id, auth.uid(), v_invitation.role, 'active', now())
    returning * into v_member;
  elsif v_member.status = 'removed' then
    raise exception 'membership_revoked';
  elsif v_member.status <> 'active' then
    update public.tenant_members tm
    set status = 'active', joined_at = coalesce(tm.joined_at, now()), removed_at = null
    where tm.id = v_member.id
    returning * into v_member;
  end if;

  update public.invitations i
  set status = 'accepted', accepted_by = auth.uid(), accepted_at = now()
  where i.id = v_invitation.id;

  insert into public.audit_events
    (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (
    auth.uid(), 'invitation.accepted', 'invitation', v_invitation.id,
    v_invitation.property_id, v_invitation.unit_id,
    jsonb_build_object('tenancy_id', v_tenancy.id, 'role', v_member.role)
  );

  return query
  select v_tenancy.id, v_member.id, u.id, u.name, p.id, p.name, v_member.role
  from public.properties p
  left join public.units u
    on u.id = v_invitation.unit_id and u.property_id = p.id
  where p.id = v_invitation.property_id;
end;
$$;

revoke all on function public.create_unit_invitation(uuid, text, integer, uuid, text)
  from public, anon;
revoke all on function public.create_unit_invitation(uuid, uuid, text, integer, uuid, text)
  from public, anon;
grant execute on function public.create_unit_invitation(uuid, text, integer, uuid, text),
  public.create_unit_invitation(uuid, uuid, text, integer, uuid, text)
  to authenticated;

revoke all on function public.revoke_unit_invitation(uuid) from public, anon;
grant execute on function public.revoke_unit_invitation(uuid) to authenticated;
revoke all on function public.accept_unit_invitation(text) from public, anon;
grant execute on function public.accept_unit_invitation(text) to authenticated;
revoke all on function public.preview_unit_invitation(text) from public, anon, authenticated;
grant execute on function public.preview_unit_invitation(text) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- Message authorization and RPCs
-- ---------------------------------------------------------------------------

create or replace function authz.message_owner_scope(p_tenancy_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.tenancies t
    where t.id = p_tenancy_id
      and authz.can_manage_scope(t.property_id, t.unit_id, auth.uid())
  );
$$;

create or replace function authz.message_receipt_summary(
  p_tenancy_id uuid, p_sender_id uuid, p_seq bigint, p_created_at timestamptz
)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_result jsonb;
begin
  with recipients as (
    select p.owner_id as user_id, null::timestamptz as joined_at
    from public.tenancies t
    join public.properties p on p.id = t.property_id
    where t.id = p_tenancy_id
    union all
    select tm.user_id, tm.joined_at
    from public.tenant_members tm
    where tm.tenancy_id = p_tenancy_id and tm.status = 'active'
  ), eligible as (
    select r.user_id from recipients r
    where r.user_id <> p_sender_id
      and (r.joined_at is null or p_created_at >= r.joined_at)
    group by r.user_id
  )
  select jsonb_build_object(
    'recipient_count', count(*),
    'delivered_count', count(*) filter (where rs.last_delivered_seq >= p_seq),
    'read_count', count(*) filter (where rs.last_read_seq >= p_seq)
  ) into v_result
  from eligible e
  left join public.message_read_states rs
    on rs.tenancy_id = p_tenancy_id and rs.user_id = e.user_id;

  return coalesce(v_result, jsonb_build_object(
    'recipient_count', 0, 'delivered_count', 0, 'read_count', 0
  ));
end;
$$;

revoke all on function authz.message_receipt_summary(uuid, uuid, bigint, timestamptz)
  from public, anon, authenticated;

create or replace function public.list_message_conversations()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_result jsonb;
begin
  if auth.uid() is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;

  with accessible as (
    select t.id as tenancy_id, t.property_id, t.unit_id,
           t.status as tenancy_status, p.name as property_name, u.name as unit_name,
           tm.id as member_id, tm.role as member_role, tm.joined_at,
           case when p.owner_id = auth.uid() then 'landlord'
                else coalesce(tm.role, 'tenant') end as viewer_role
    from public.tenancies t
    join public.properties p on p.id = t.property_id
    left join public.units u
      on u.id = t.unit_id and u.property_id = t.property_id
    left join public.tenant_members tm
      on tm.tenancy_id = t.id and tm.user_id = auth.uid() and tm.status = 'active'
    where p.owner_id = auth.uid()
       or (t.status = 'active' and tm.id is not null)
  ), visible_messages as (
    select m.* from public.messages m
    join accessible a on a.tenancy_id = m.tenancy_id
    where a.viewer_role = 'landlord' or m.created_at >= coalesce(a.joined_at, m.created_at)
  ), last_message as (
    select distinct on (vm.tenancy_id) vm.*
    from visible_messages vm
    order by vm.tenancy_id, vm.seq desc
  ), unread as (
    select vm.tenancy_id, count(*)::integer as count
    from visible_messages vm
    left join public.message_read_states rs
      on rs.tenancy_id = vm.tenancy_id and rs.user_id = auth.uid()
    where vm.sender_id <> auth.uid()
      and vm.seq > coalesce(rs.last_read_seq, 0)
    group by vm.tenancy_id
  )
  select coalesce((
    select jsonb_agg(row_json order by last_activity desc, unit_name)
    from (
      select jsonb_build_object(
        'tenancy', jsonb_build_object(
          'id', a.tenancy_id,
          'property_id', a.property_id,
          'unit_id', a.unit_id,
          'status', a.tenancy_status
        ),
        'property', jsonb_build_object('id', a.property_id, 'name', a.property_name),
        'unit', case when a.unit_id is null then null else jsonb_build_object(
          'id', a.unit_id, 'name', a.unit_name
        ) end,
        'viewer_role', a.viewer_role,
        'member_id', a.member_id,
        'last_message', case when lm.id is null then null else jsonb_build_object(
          'id', lm.id, 'body', lm.body, 'sender_id', lm.sender_id,
          'kind', lm.kind, 'event_code', lm.event_code,
          'created_at', lm.created_at, 'has_image', exists (
            select 1 from public.message_attachments ma where ma.message_id = lm.id
          )
        ) end,
        'unread_count', coalesce(u.count, 0),
        'last_read_seq', coalesce(rs.last_read_seq, 0),
        'last_delivered_seq', coalesce(rs.last_delivered_seq, 0)
      ) as row_json,
      coalesce(lm.created_at, t_created.created_at) as last_activity,
      a.unit_name as unit_name
      from accessible a
      join public.tenancies t_created on t_created.id = a.tenancy_id
      left join last_message lm on lm.tenancy_id = a.tenancy_id
      left join unread u on u.tenancy_id = a.tenancy_id
      left join public.message_read_states rs
        on rs.tenancy_id = a.tenancy_id and rs.user_id = auth.uid()
    ) rows
  ), '[]'::jsonb) into v_result;

  return v_result;
end;
$$;

revoke all on function public.list_message_conversations() from public, anon;
grant execute on function public.list_message_conversations() to authenticated;

create or replace function public.send_message(
  p_tenancy_id uuid,
  p_client_message_id uuid,
  p_body text default '',
  p_storage_path text default null,
  p_mime_type text default null,
  p_size_bytes integer default null
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_tenancy public.tenancies;
  v_is_owner boolean;
  v_member public.tenant_members;
  v_existing public.messages;
  v_message public.messages;
  v_attachment public.message_attachments;
  v_body text;
  v_rate record;
  v_object storage.objects;
  v_recipient uuid;
begin
  if auth.uid() is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;
  if p_client_message_id is null then
    raise exception 'client_message_id is required';
  end if;
  v_body := btrim(coalesce(p_body, ''));
  if char_length(v_body) > 4000 then
    raise exception 'message too long' using errcode = '22001';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(auth.uid()::text || ':' || p_client_message_id::text, 0)
  );

  select * into v_existing from public.messages m
  where m.sender_id = auth.uid() and m.client_message_id = p_client_message_id;
  if v_existing.id is not null then
    if v_existing.tenancy_id <> p_tenancy_id or v_existing.body <> v_body
       or exists (
         select 1 from public.message_attachments ma
         where ma.message_id = v_existing.id
           and (p_storage_path is null or ma.storage_path <> p_storage_path
                or ma.mime_type is distinct from p_mime_type
                or ma.size_bytes is distinct from p_size_bytes)
       )
       or (p_storage_path is not null and not exists (
         select 1 from public.message_attachments ma
         where ma.message_id = v_existing.id and ma.storage_path = p_storage_path
           and ma.mime_type = p_mime_type and ma.size_bytes = p_size_bytes
       )) then
      raise exception 'idempotency key reused with different message content'
        using errcode = '23505';
    end if;
    return jsonb_build_object(
      'id', v_existing.id, 'seq', v_existing.seq,
      'tenancy_id', v_existing.tenancy_id, 'created_at', v_existing.created_at,
      'client_message_id', v_existing.client_message_id, 'duplicate', true
    );
  end if;

  select * into v_tenancy from public.tenancies t
  where t.id = p_tenancy_id for update;
  if v_tenancy.id is null then
    raise exception 'active tenancy not found or access denied' using errcode = '42501';
  end if;

  v_is_owner := authz.message_owner_scope(p_tenancy_id);
  select * into v_member from public.tenant_members tm
  where tm.tenancy_id = p_tenancy_id and tm.user_id = auth.uid()
    and tm.status = 'active'
  for update;
  if v_tenancy.status <> 'active' or (not v_is_owner and v_member.id is null) then
    raise exception 'active tenancy not found or access denied' using errcode = '42501';
  end if;

  if v_body = '' and p_storage_path is null then
    raise exception 'message body or image is required';
  end if;

  if p_storage_path is not null then
    if p_mime_type not in ('image/jpeg', 'image/png', 'image/webp')
       or p_size_bytes is null or p_size_bytes <= 0 or p_size_bytes > 10485760 then
      raise exception 'invalid message image metadata';
    end if;
    select * into v_object from storage.objects o
    where o.bucket_id = 'message-files' and o.name = p_storage_path;
    if v_object.id is null or not authz.can_upload_message_file(p_storage_path)
       or (storage.foldername(p_storage_path))[1]::uuid <> p_tenancy_id then
      raise exception 'message image not found in sender scope' using errcode = '42501';
    end if;
    if exists (
      select 1 from public.message_attachments ma where ma.storage_path = p_storage_path
    ) then
      raise exception 'message image already attached' using errcode = '23505';
    end if;
  end if;

  select * into v_rate from public.edge_consume_rate_limit(
    'message-send', auth.uid()::text, 30, 60
  );
  if not v_rate.allowed then
    raise exception 'message rate limit exceeded; retry after % seconds',
      v_rate.retry_after_seconds using errcode = '42501';
  end if;

  insert into public.messages (
    tenancy_id, property_id, unit_id, sender_id, client_message_id, body
  ) values (
    p_tenancy_id, v_tenancy.property_id, v_tenancy.unit_id,
    auth.uid(), p_client_message_id, v_body
  )
  returning * into v_message;

  if p_storage_path is not null then
    insert into public.message_attachments
      (message_id, tenancy_id, uploader_id, storage_path, mime_type, size_bytes)
    values
      (v_message.id, p_tenancy_id, auth.uid(), p_storage_path, p_mime_type, p_size_bytes)
    returning * into v_attachment;
  end if;

  for v_recipient in
    select p.owner_id from public.properties p
    where p.id = v_tenancy.property_id and p.owner_id <> auth.uid()
    union
    select tm.user_id from public.tenant_members tm
    where tm.tenancy_id = p_tenancy_id and tm.status = 'active'
      and tm.user_id <> auth.uid()
  loop
    insert into public.message_notification_jobs (message_id, recipient_id)
    values (v_message.id, v_recipient) on conflict do nothing;
  end loop;

  insert into public.audit_events
    (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (
    auth.uid(), 'message.sent', 'message', v_message.id,
    v_message.property_id, v_message.unit_id,
    jsonb_build_object('tenancy_id', p_tenancy_id, 'has_image', p_storage_path is not null)
  );

  return jsonb_build_object(
    'id', v_message.id, 'seq', v_message.seq,
    'tenancy_id', v_message.tenancy_id, 'created_at', v_message.created_at,
    'client_message_id', v_message.client_message_id,
    'attachment', case when v_attachment.id is null then null else jsonb_build_object(
      'id', v_attachment.id,
      'mime_type', v_attachment.mime_type,
      'size_bytes', v_attachment.size_bytes
    ) end,
    'duplicate', false
  );
end;
$$;

revoke all on function public.send_message(uuid, uuid, text, text, text, integer)
  from public, anon;
grant execute on function public.send_message(uuid, uuid, text, text, text, integer)
  to authenticated;

create or replace function public.record_message_system_event()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_tenancy_id uuid;
  v_property_id uuid;
  v_unit_id uuid;
  v_owner_id uuid;
  v_actor uuid := auth.uid();
  v_recipient uuid;
  v_message public.messages;
  v_code text;
begin
  if tg_table_name = 'tenant_members' then
    if new.status is distinct from 'removed' or old.status = 'removed' then
      return new;
    end if;
    v_tenancy_id := new.tenancy_id;
    v_code := 'member.removed';
  elsif tg_table_name = 'tenancies' then
    if new.status is distinct from 'ended' or old.status = 'ended' then
      return new;
    end if;
    v_tenancy_id := new.id;
    v_code := 'tenancy.ended';
  else
    return new;
  end if;

  select t.property_id, t.unit_id, p.owner_id
    into v_property_id, v_unit_id, v_owner_id
  from public.tenancies t
  join public.properties p on p.id = t.property_id
  where t.id = v_tenancy_id;
  if v_property_id is null then return new; end if;

  insert into public.messages
    (tenancy_id, property_id, unit_id, sender_id, client_message_id, body, kind, event_code)
  values (
    v_tenancy_id, v_property_id, v_unit_id, coalesce(v_actor, v_owner_id),
    gen_random_uuid(), '', 'system', v_code
  )
  returning * into v_message;

  for v_recipient in
    select v_owner_id where v_owner_id <> coalesce(
      v_actor, '00000000-0000-0000-0000-000000000000'
    )
    union
    select tm.user_id from public.tenant_members tm
    where tm.tenancy_id = v_tenancy_id and tm.status = 'active'
      and tm.user_id <> coalesce(v_actor, '00000000-0000-0000-0000-000000000000')
  loop
    insert into public.message_notification_jobs (message_id, recipient_id)
    values (v_message.id, v_recipient) on conflict do nothing;
  end loop;
  return new;
end;
$$;

revoke all on function public.record_message_system_event()
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Notification authorization/producers must not inner-join units for messages
-- or tenancies. Maintenance tables themselves remain unit-scoped.
-- ---------------------------------------------------------------------------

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
      join public.tenancies t on t.id = r.tenancy_id
      join public.properties p on p.id = r.property_id
      where r.id = n.resource_id
        and (
          p.owner_id = p_user_id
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

create or replace function public.notify_message_inserted()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_recipient uuid;
  v_title text;
  v_body text;
  v_category text;
begin
  if new.kind not in ('user', 'system') then return new; end if;
  if new.kind = 'system' then
    v_category := 'system';
    v_title := 'notification.title.system';
    v_body := 'notification.body.system';
  else
    v_category := 'message';
    v_title := 'notification.title.message';
    v_body := 'notification.body.message';
  end if;

  for v_recipient in
    select p.owner_id from public.properties p
    where p.id = new.property_id and p.owner_id <> new.sender_id
    union
    select tm.user_id from public.tenant_members tm
    where tm.tenancy_id = new.tenancy_id and tm.status = 'active'
      and tm.user_id <> new.sender_id
  loop
    perform authz.emit_notification(
      v_recipient, v_category, coalesce(new.event_code, 'message.new'),
      v_title, v_body, 'message', new.id, new.tenancy_id, new.unit_id,
      'message:' || new.id::text
    );
  end loop;
  return new;
end;
$$;

revoke all on function public.notify_message_inserted()
  from public, anon, authenticated;

-- Property realtime topics supplement, rather than replace, existing unit and
-- tenancy message topics. There is deliberately no client send policy.
-- Keep marketplace invitation links aligned with nullable property scope.
create or replace function public.validate_invitation_marketplace_link()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_application public.applications%rowtype;
  v_listing public.listings%rowtype;
begin
  if new.application_id is null and new.listing_id is null then return new; end if;
  if new.application_id is null or new.listing_id is null then
    raise exception 'invitation application/listing link must be complete' using errcode = '23514';
  end if;
  select * into v_application from public.applications a where a.id = new.application_id;
  select * into v_listing from public.listings l where l.id = new.listing_id;
  if v_application.id is null or v_listing.id is null
     or v_application.listing_id <> new.listing_id
     or v_listing.property_id is distinct from new.property_id
     or v_listing.unit_id is distinct from new.unit_id then
    raise exception 'invitation marketplace link scope mismatch' using errcode = '23514';
  end if;
  return new;
end;
$$;

revoke all on function public.validate_invitation_marketplace_link()
  from public, anon, authenticated;
drop trigger if exists validate_invitation_marketplace_link on public.invitations;
create trigger validate_invitation_marketplace_link
before insert or update of application_id, listing_id, property_id, unit_id
on public.invitations
for each row execute function public.validate_invitation_marketplace_link();

drop policy if exists "property realtime select accessible" on realtime.messages;
create policy "property realtime select accessible" on realtime.messages
for select to authenticated
using (
  realtime.topic() ~ '^property:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  and authz.can_access_property(substring(realtime.topic() from 10)::uuid)
);

notify pgrst, 'reload schema';
