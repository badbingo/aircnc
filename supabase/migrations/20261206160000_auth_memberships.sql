-- HomePilot T2: identity, property ownership, tenancy membership and audit base.
-- All authorization is relationship-based. Client role claims are never trusted.

create extension if not exists pgcrypto;
create schema if not exists authz;
revoke all on schema authz from public, anon, authenticated;
grant usage on schema authz to authenticated;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default '',
  preferred_language text not null default 'en' check (preferred_language in ('en', 'zh-Hans')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint display_name_length check (char_length(display_name) between 0 and 80)
);

-- Reserved for a future organization/manager model. No organization role is enabled in MVP.
create table if not exists public.organizations (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.properties (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references public.profiles(id) on delete restrict,
  organization_id uuid references public.organizations(id) on delete set null,
  name text not null check (char_length(btrim(name)) between 1 and 120),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.units (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id) on delete cascade,
  name text not null check (char_length(btrim(name)) between 1 and 120),
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists units_property_id_idx on public.units(property_id);

create table if not exists public.tenancies (
  id uuid primary key default gen_random_uuid(),
  unit_id uuid not null references public.units(id) on delete restrict,
  status text not null default 'active' check (status in ('pending', 'active', 'ended')),
  starts_on date,
  ends_on date,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint tenancy_dates_valid check (ends_on is null or starts_on is null or ends_on >= starts_on)
);
create index if not exists tenancies_unit_id_idx on public.tenancies(unit_id);

create table if not exists public.tenant_members (
  id uuid primary key default gen_random_uuid(),
  tenancy_id uuid not null references public.tenancies(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  role text not null default 'tenant' check (role in ('tenant', 'co_tenant')),
  status text not null default 'active' check (status in ('invited', 'active', 'removed')),
  joined_at timestamptz,
  removed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists tenant_members_user_id_idx on public.tenant_members(user_id);
create index if not exists tenant_members_tenancy_id_idx on public.tenant_members(tenancy_id);
create unique index if not exists tenant_members_one_active_per_tenancy_user
  on public.tenant_members(tenancy_id, user_id)
  where status in ('invited', 'active');

create table if not exists public.audit_events (
  id bigint generated always as identity primary key,
  actor_id uuid references public.profiles(id) on delete set null,
  action text not null,
  entity_type text not null,
  entity_id uuid,
  property_id uuid references public.properties(id) on delete cascade,
  unit_id uuid references public.units(id) on delete cascade,
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata) = 'object'),
  created_at timestamptz not null default now()
);
create index if not exists audit_events_actor_created_idx on public.audit_events(actor_id, created_at desc);
create index if not exists audit_events_unit_created_idx on public.audit_events(unit_id, created_at desc);

create or replace function public.set_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists set_profiles_updated_at on public.profiles;
create trigger set_profiles_updated_at before update on public.profiles
for each row execute function public.set_updated_at();
drop trigger if exists set_properties_updated_at on public.properties;
create trigger set_properties_updated_at before update on public.properties
for each row execute function public.set_updated_at();
drop trigger if exists set_units_updated_at on public.units;
create trigger set_units_updated_at before update on public.units
for each row execute function public.set_updated_at();
drop trigger if exists set_tenancies_updated_at on public.tenancies;
create trigger set_tenancies_updated_at before update on public.tenancies
for each row execute function public.set_updated_at();
drop trigger if exists set_tenant_members_updated_at on public.tenant_members;
create trigger set_tenant_members_updated_at before update on public.tenant_members
for each row execute function public.set_updated_at();

create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = public, auth
as $$
begin
  insert into public.profiles (id, display_name, preferred_language)
  values (
    new.id,
    coalesce(nullif(new.raw_user_meta_data ->> 'display_name', ''), split_part(coalesce(new.email, ''), '@', 1)),
    case when lower(coalesce(new.raw_user_meta_data ->> 'preferred_language', '')) like 'zh%' then 'zh-Hans' else 'en' end
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute function public.handle_new_auth_user();

-- Relationship lookups run as the table owner to avoid recursive RLS. They never
-- trust a supplied role: the caller's auth.uid() is the default subject.
create or replace function authz.is_property_owner(target_property uuid, target_user uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_user is not null and exists (
    select 1 from public.properties p
    where p.id = target_property and p.owner_id = target_user
  );
$$;

create or replace function authz.can_manage_unit(target_unit uuid, target_user uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_user is not null and exists (
    select 1
    from public.units u
    join public.properties p on p.id = u.property_id
    where u.id = target_unit and p.owner_id = target_user
  );
$$;

create or replace function authz.is_active_tenant_for_unit(target_unit uuid, target_user uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_user is not null and exists (
    select 1
    from public.tenancies t
    join public.tenant_members tm on tm.tenancy_id = t.id
    where t.unit_id = target_unit
      and t.status = 'active'
      and tm.user_id = target_user
      and tm.status = 'active'
  );
$$;

create or replace function authz.is_active_tenant_for_property(target_property uuid, target_user uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_user is not null and exists (
    select 1
    from public.units u
    join public.tenancies t on t.unit_id = u.id
    join public.tenant_members tm on tm.tenancy_id = t.id
    where u.property_id = target_property
      and t.status = 'active'
      and tm.user_id = target_user
      and tm.status = 'active'
  );
$$;

create or replace function authz.is_active_tenant_for_tenancy(target_tenancy uuid, target_user uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_user is not null and exists (
    select 1
    from public.tenancies t
    join public.tenant_members tm on tm.tenancy_id = t.id
    where t.id = target_tenancy
      and t.status = 'active'
      and tm.user_id = target_user
      and tm.status = 'active'
  );
$$;

create or replace function authz.can_access_unit(target_unit uuid, target_user uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_user is not null and (
    authz.can_manage_unit(target_unit, target_user)
    or exists (
      select 1
      from public.tenancies t
      join public.tenant_members tm on tm.tenancy_id = t.id
      where t.unit_id = target_unit
        and t.status = 'active'
        and tm.user_id = target_user
        and tm.status = 'active'
    )
  );
$$;

create or replace function authz.can_access_property(target_property uuid, target_user uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_user is not null and (
    authz.is_property_owner(target_property, target_user)
    or exists (
      select 1 from public.units u
      where u.property_id = target_property
        and authz.can_access_unit(u.id, target_user)
    )
  );
-- Keep the owner branch explicit first: INSERT ... RETURNING must be able to
-- read a newly created property before any unit exists.
$$;

create or replace function authz.can_manage_tenancy(target_tenancy uuid, target_user uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_user is not null and exists (
    select 1
    from public.tenancies t
    where t.id = target_tenancy
      and authz.can_manage_unit(t.unit_id, target_user)
  );
$$;

create or replace function authz.can_access_tenancy(target_tenancy uuid, target_user uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_user is not null and (
    authz.can_manage_tenancy(target_tenancy, target_user)
    or exists (
      select 1 from public.tenant_members tm
      join public.tenancies t on t.id = tm.tenancy_id
      where tm.tenancy_id = target_tenancy
        and tm.user_id = target_user
        and tm.status = 'active'
        and t.status = 'active'
    )
  );
$$;

-- A single read model for both landlord and tenant contexts. Switching context
-- only changes the selected unit; it never elevates the database role.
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
  p.created_at as joined_at
from public.properties p
join public.units u on u.property_id = p.id
where p.owner_id = auth.uid() and u.archived_at is null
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
  tm.joined_at
from public.tenant_members tm
join public.tenancies t on t.id = tm.tenancy_id
join public.units u on u.id = t.unit_id
join public.properties p on p.id = u.property_id
where tm.user_id = auth.uid() and t.status = 'active' and tm.status = 'active';

revoke execute on function authz.is_property_owner(uuid, uuid) from public, anon;
revoke execute on function authz.can_manage_unit(uuid, uuid) from public, anon;
revoke execute on function authz.can_access_unit(uuid, uuid) from public, anon;
revoke execute on function authz.can_access_property(uuid, uuid) from public, anon;
revoke execute on function authz.can_manage_tenancy(uuid, uuid) from public, anon;
revoke execute on function authz.can_access_tenancy(uuid, uuid) from public, anon;
grant execute on function authz.is_property_owner(uuid, uuid),
  authz.can_manage_unit(uuid, uuid),
  authz.can_access_unit(uuid, uuid),
  authz.can_access_property(uuid, uuid),
  authz.can_manage_tenancy(uuid, uuid),
  authz.can_access_tenancy(uuid, uuid),
  authz.is_active_tenant_for_unit(uuid, uuid),
  authz.is_active_tenant_for_property(uuid, uuid),
  authz.is_active_tenant_for_tenancy(uuid, uuid) to authenticated;
-- Authenticated sessions need EXECUTE for RLS expressions, but authz is not in
-- PostgREST's exposed schema list, so these functions are not callable RPCs.

revoke all on public.profiles, public.organizations, public.properties, public.units,
  public.tenancies, public.tenant_members, public.audit_events from anon;
grant select, update on public.profiles to authenticated;
grant select, insert, update on public.properties to authenticated;
grant select, insert, update on public.units to authenticated;
grant select, insert, update on public.tenancies to authenticated;
grant select, insert, update on public.tenant_members to authenticated;
grant select on public.audit_events to authenticated;
grant select on public.memberships to authenticated;
revoke insert, update, delete on public.audit_events from authenticated, anon;

alter table public.profiles enable row level security;
alter table public.organizations enable row level security;
alter table public.properties enable row level security;
alter table public.units enable row level security;
alter table public.tenancies enable row level security;
alter table public.tenant_members enable row level security;
alter table public.audit_events enable row level security;

-- Organizations intentionally have no client policies in MVP.
create policy "profiles select own" on public.profiles for select to authenticated
using (id = auth.uid());
create policy "profiles update own" on public.profiles for update to authenticated
using (id = auth.uid()) with check (id = auth.uid());

create policy "properties select accessible" on public.properties for select to authenticated
using (owner_id = auth.uid() or authz.is_active_tenant_for_property(id));
create policy "properties insert owned" on public.properties for insert to authenticated
with check (owner_id = auth.uid());
create policy "properties update owned" on public.properties for update to authenticated
using (owner_id = auth.uid()) with check (owner_id = auth.uid());

create policy "units select accessible" on public.units for select to authenticated
using (
  exists (
    select 1 from public.properties p
    where p.id = property_id and p.owner_id = auth.uid()
  )
  or authz.is_active_tenant_for_unit(id)
);
create policy "units insert owned" on public.units for insert to authenticated
with check (authz.can_manage_unit(id) or exists (
  select 1 from public.properties p where p.id = property_id and p.owner_id = auth.uid()
));
create policy "units update owned" on public.units for update to authenticated
using (authz.can_manage_unit(id)) with check (authz.can_manage_unit(id));

create policy "tenancies select accessible" on public.tenancies for select to authenticated
using (authz.can_manage_unit(unit_id) or authz.is_active_tenant_for_tenancy(id));
create policy "tenancies insert managed" on public.tenancies for insert to authenticated
with check (authz.can_manage_unit(unit_id));
create policy "tenancies update managed" on public.tenancies for update to authenticated
using (authz.can_manage_tenancy(id)) with check (authz.can_manage_unit(unit_id));

create policy "tenant members select self or landlord" on public.tenant_members for select to authenticated
using (user_id = auth.uid() or authz.can_manage_tenancy(tenancy_id));
create policy "tenant members insert managed" on public.tenant_members for insert to authenticated
with check (authz.can_manage_tenancy(tenancy_id));
create policy "tenant members update managed" on public.tenant_members for update to authenticated
using (authz.can_manage_tenancy(tenancy_id)) with check (authz.can_manage_tenancy(tenancy_id));

create policy "audit events select actor or landlord" on public.audit_events for select to authenticated
using (
  (unit_id is null and property_id is null and actor_id = auth.uid())
  or (unit_id is not null and authz.can_manage_unit(unit_id))
  or (unit_id is null and property_id is not null and authz.is_property_owner(property_id))
);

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
  select t.unit_id, u.property_id into v_unit, v_property
  from public.tenancies t join public.units u on u.id = t.unit_id
  where t.id = v_tenancy;

  if tg_op = 'INSERT' then v_action = 'membership.created';
  elsif tg_op = 'UPDATE' then
    if new.status = 'removed' and old.status is distinct from 'removed' then v_action = 'membership.revoked';
    else v_action = 'membership.updated';
    end if;
  else v_action = 'membership.removed';
  end if;

  insert into public.audit_events (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (
    auth.uid(), v_action, 'tenant_member', coalesce(new.id, old.id), v_property, v_unit,
    jsonb_build_object('role', coalesce(new.role, old.role), 'status', coalesce(new.status, old.status))
  );
  return coalesce(new, old);
end;
$$;

drop trigger if exists audit_tenant_member_changes on public.tenant_members;
create trigger audit_tenant_member_changes
after insert or update or delete on public.tenant_members
for each row execute function public.audit_tenant_member_change();

create or replace function public.audit_auth_sign_in()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.last_sign_in_at is distinct from old.last_sign_in_at and new.last_sign_in_at is not null then
    insert into public.audit_events (actor_id, action, entity_type, entity_id, metadata)
    values (new.id, 'auth.signed_in', 'user', new.id, '{}'::jsonb);
  end if;
  return new;
end;
$$;

drop trigger if exists audit_auth_sign_ins on auth.users;
create trigger audit_auth_sign_ins
after update of last_sign_in_at on auth.users
for each row execute function public.audit_auth_sign_in();

-- Private property attachment bucket. T3 owns item-level metadata; T5 will add
-- per-item tenant grants. In T2 only the owner can read/write paths.
insert into storage.buckets (id, name, public, file_size_limit)
values ('property-files', 'property-files', false, 10485760)
on conflict (id) do update set public = false;

create policy "property files select owner" on storage.objects for select to authenticated
using (
  bucket_id = 'property-files'
  and authz.can_manage_unit(
    case when (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      then ((storage.foldername(name))[1])::uuid else null end
  )
);
create policy "property files insert owner" on storage.objects for insert to authenticated
with check (
  bucket_id = 'property-files'
  and authz.can_manage_unit(
    case when (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      then ((storage.foldername(name))[1])::uuid else null end
  )
);
create policy "property files update owner" on storage.objects for update to authenticated
using (
  bucket_id = 'property-files'
  and authz.can_manage_unit(
    case when (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      then ((storage.foldername(name))[1])::uuid else null end
  )
)
with check (
  bucket_id = 'property-files'
  and authz.can_manage_unit(
    case when (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      then ((storage.foldername(name))[1])::uuid else null end
  )
);
create policy "property files delete owner" on storage.objects for delete to authenticated
using (
  bucket_id = 'property-files'
  and authz.can_manage_unit(
    case when (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      then ((storage.foldername(name))[1])::uuid else null end
  )
);

-- Private Realtime broadcast topics: unit:<uuid>. No client send policy is
-- created; server-side functions may publish after their own authorization.
create policy "unit realtime select accessible" on realtime.messages for select to authenticated
using (
  realtime.topic() ~ '^unit:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  and authz.can_access_unit(substring(realtime.topic() from 6)::uuid)
);

-- Local/self-hosted databases may not have the default publication yet.
do $$
begin
  if not exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    create publication supabase_realtime;
  end if;
end $$;

do $$
begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'properties') then
    alter publication supabase_realtime add table public.properties;
  end if;
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'units') then
    alter publication supabase_realtime add table public.units;
  end if;
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'tenancies') then
    alter publication supabase_realtime add table public.tenancies;
  end if;
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'tenant_members') then
    alter publication supabase_realtime add table public.tenant_members;
  end if;
end $$;
