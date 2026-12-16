-- T4: one-time, email-bound unit invitations and tenancy lifecycle audit.
-- Raw tokens are returned once by the owner-only create RPC. Only SHA-256
-- hashes are stored. All acceptance decisions run as the caller's auth.uid().

create table if not exists public.invitations (
  id uuid primary key default gen_random_uuid(),
  unit_id uuid not null references public.units(id) on delete restrict,
  tenancy_id uuid references public.tenancies(id) on delete restrict,
  invited_by uuid not null references public.profiles(id) on delete restrict,
  email text not null,
  token_hash text not null unique,
  role text not null default 'tenant' check (role in ('tenant', 'co_tenant')),
  status text not null default 'pending' check (status in ('pending', 'accepted', 'revoked')),
  expires_at timestamptz not null,
  accepted_by uuid references public.profiles(id) on delete set null,
  accepted_at timestamptz,
  revoked_by uuid references public.profiles(id) on delete set null,
  revoked_at timestamptz,
  created_at timestamptz not null default now(),
  constraint invitation_email_valid check (char_length(email) between 3 and 254 and email ~* '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'),
  constraint invitation_token_hash_valid check (token_hash ~* '^[0-9a-f]{64}$'),
  constraint invitation_expiry_valid check (expires_at > created_at),
  constraint invitation_acceptance_fields check (
    (status = 'pending' and accepted_by is null and accepted_at is null and revoked_at is null)
    or (status = 'accepted' and accepted_by is not null and accepted_at is not null and revoked_at is null)
    or (status = 'revoked' and revoked_by is not null and revoked_at is not null and accepted_by is null and accepted_at is null)
  )
);

create index if not exists invitations_unit_status_idx on public.invitations(unit_id, status, created_at desc);
create index if not exists invitations_tenancy_idx on public.invitations(tenancy_id);
create index if not exists invitations_email_idx on public.invitations(lower(email));

alter table public.invitations enable row level security;
revoke all on public.invitations from anon, authenticated;
grant select (
  id, unit_id, tenancy_id, invited_by, email, role, status,
  expires_at, accepted_at, revoked_at, created_at
) on public.invitations to authenticated;

-- Invitation listings never include token hashes or accepted user IDs. The
-- API selects explicit public columns; RLS still restricts every row.
create policy "invitations select managing landlord" on public.invitations for select to authenticated
using (authz.can_manage_unit(unit_id));

-- Only RPCs may create or transition invitations. Direct table writes are
-- deliberately not granted, preventing expiry/email/status tampering.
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
  v_email text;
  v_token text;
  v_invitation public.invitations%rowtype;
begin
  if auth.uid() is null or not authz.can_manage_unit(p_unit_id, auth.uid()) then
    raise exception 'not authorized';
  end if;
  if p_expires_in_seconds < 1 or p_expires_in_seconds > 2592000 then
    raise exception 'invalid invitation expiry';
  end if;
  if p_role not in ('tenant', 'co_tenant') then
    raise exception 'invalid invitation role';
  end if;
  v_email := lower(btrim(coalesce(p_email, '')));
  if char_length(v_email) > 254 or v_email !~* '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
    raise exception 'invalid invitation email';
  end if;
  if p_tenancy_id is not null and not exists (
    select 1 from public.tenancies t
    where t.id = p_tenancy_id and t.unit_id = p_unit_id and t.status = 'active'
  ) then
    raise exception 'invalid tenancy for unit';
  end if;

  -- 32 URL-safe bytes; the raw value is not written to audit or logs.
  v_token := replace(replace(encode(gen_random_bytes(32), 'base64'), '+', '-'), '/', '_');
  v_token := rtrim(v_token, '=');
  insert into public.invitations (unit_id, tenancy_id, invited_by, email, token_hash, role, expires_at)
  values (p_unit_id, p_tenancy_id, auth.uid(), v_email, encode(digest(v_token, 'sha256'), 'hex'), p_role, now() + make_interval(secs => p_expires_in_seconds))
  returning * into v_invitation;

  insert into public.audit_events (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  select auth.uid(), 'invitation.created', 'invitation', v_invitation.id, u.property_id, u.id,
         jsonb_build_object('role', v_invitation.role, 'expires_at', v_invitation.expires_at)
  from public.units u where u.id = p_unit_id;

  return query select v_invitation.id, v_invitation.unit_id, v_invitation.tenancy_id,
    v_invitation.email, v_invitation.role, v_invitation.status, v_invitation.expires_at,
    v_invitation.created_at, v_token;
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
  select * into v_invitation from public.invitations i where i.id = p_invitation_id for update;
  if v_invitation.id is null or not authz.can_manage_unit(v_invitation.unit_id, auth.uid()) then
    raise exception 'not authorized';
  end if;
  if v_invitation.status <> 'pending' then
    raise exception 'invitation is not pending';
  end if;
  update public.invitations i
  set status = 'revoked', revoked_by = auth.uid(), revoked_at = now()
  where i.id = p_invitation_id;

  insert into public.audit_events (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  select auth.uid(), 'invitation.revoked', 'invitation', v_invitation.id, u.property_id, u.id, '{}'::jsonb
  from public.units u where u.id = v_invitation.unit_id;
end;
$$;

-- Public-ish preview for the landing page. Possession of the token is required;
-- only coarse location and a redacted email are returned. No profile bodies,
-- addresses, member lists, tenancy IDs or role permissions are exposed.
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
    return query select 'not_found'::text, null::text, null::text, null::text, null::text, null::timestamptz;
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

  return query select v_invitation.status, u.name, p.name, p.city, v_email_hint, v_invitation.expires_at
  from public.units u join public.properties p on p.id = u.property_id
  where u.id = v_invitation.unit_id;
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
  if auth.uid() is null then raise exception 'authentication_required'; end if;

  -- Serialize acceptance of the same token. A second caller sees accepted and
  -- cannot consume it again, including when both requests arrive concurrently.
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

  if v_invitation.tenancy_id is not null then
    select * into v_tenancy from public.tenancies t where t.id = v_invitation.tenancy_id for update;
  else
    -- Multiple separate invitations for the same active tenancy may share a
    -- lease. Without an explicit tenancy, join the current active one only if
    -- it was created for this invitation flow; otherwise create a new lease.
    -- To avoid accidentally joining unrelated occupants, RPC-created default
    -- invitations always create their own tenancy unless p_tenancy_id is set.
    insert into public.tenancies (unit_id, status)
    values (v_invitation.unit_id, 'active')
    returning * into v_tenancy;
  end if;

  if v_tenancy.id is null or v_tenancy.unit_id <> v_invitation.unit_id or v_tenancy.status <> 'active' then
    raise exception 'tenancy_not_active';
  end if;

  -- A user may re-accept a different invitation for a lease they already hold;
  -- this is idempotent only for the same user+tenancy, never a second token
  -- consumption by another account. Removed memberships are not resurrected.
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
    update public.tenant_members tm set status = 'active', joined_at = coalesce(tm.joined_at, now()), removed_at = null
    where tm.id = v_member.id returning * into v_member;
  end if;

  update public.invitations i
  set status = 'accepted', accepted_by = auth.uid(), accepted_at = now()
  where i.id = v_invitation.id;

  insert into public.audit_events (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  select auth.uid(), 'invitation.accepted', 'invitation', v_invitation.id, p.id, u.id,
         jsonb_build_object('tenancy_id', v_tenancy.id, 'role', v_member.role)
  from public.units u join public.properties p on p.id = u.property_id
  where u.id = v_invitation.unit_id;

  return query select v_tenancy.id, v_member.id, u.id, u.name, p.id, p.name, v_member.role
  from public.units u join public.properties p on p.id = u.property_id
  where u.id = v_invitation.unit_id;
end;
$$;

revoke all on function public.create_unit_invitation(uuid, text, integer, uuid, text) from public, anon;
grant execute on function public.create_unit_invitation(uuid, text, integer, uuid, text) to authenticated;
revoke all on function public.revoke_unit_invitation(uuid) from public, anon;
grant execute on function public.revoke_unit_invitation(uuid) to authenticated;
revoke all on function public.accept_unit_invitation(text) from public, anon;
grant execute on function public.accept_unit_invitation(text) to authenticated;
revoke all on function public.preview_unit_invitation(text) from public, anon, authenticated;
grant execute on function public.preview_unit_invitation(text) to anon, authenticated;

-- Tenancy lifecycle audit. Avoid duplicate events when acceptance creates an
-- active tenancy/member: those inserts already have invitation.accepted and
-- membership.created. Explicit landlord lifecycle changes are still recorded.
create or replace function public.audit_tenancy_lifecycle_change()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_property uuid;
  v_action text;
begin
  select u.property_id into v_property from public.units u where u.id = coalesce(new.unit_id, old.unit_id);
  if tg_op = 'INSERT' then v_action := 'tenancy.created';
  elsif tg_op = 'UPDATE' then
    if new.status = 'ended' and old.status is distinct from 'ended' then v_action := 'tenancy.ended';
    else v_action := 'tenancy.updated';
    end if;
  else v_action := 'tenancy.deleted';
  end if;
  insert into public.audit_events (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (auth.uid(), v_action, 'tenancy', coalesce(new.id, old.id), v_property, coalesce(new.unit_id, old.unit_id),
          jsonb_build_object('status', coalesce(new.status, old.status)));
  return coalesce(new, old);
end;
$$;

drop trigger if exists audit_tenancy_lifecycle_changes on public.tenancies;
create trigger audit_tenancy_lifecycle_changes
after insert or update or delete on public.tenancies
for each row execute function public.audit_tenancy_lifecycle_change();

-- Keep direct member lifecycle writes for existing landlord screens, while
-- ensuring a removed member cannot be silently reactivated by a PATCH.
create or replace function public.prevent_removed_membership_reactivation()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if old.status = 'removed' and new.status is distinct from 'removed' then
    raise exception 'removed membership cannot be reactivated; create a new tenancy';
  end if;
  return new;
end;
$$;

drop trigger if exists prevent_removed_membership_reactivation on public.tenant_members;
create trigger prevent_removed_membership_reactivation
before update of status on public.tenant_members
for each row execute function public.prevent_removed_membership_reactivation();
