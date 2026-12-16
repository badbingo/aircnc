-- M1: versioned rental offers and explicit tenant confirmation.
-- Legacy invitations without an offer keep the existing acceptance path.
-- An offer cannot be accepted by the legacy one-argument RPC.

create table if not exists public.rental_offers (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id) on delete restrict,
  unit_id uuid references public.units(id) on delete restrict,
  invitation_id uuid not null unique references public.invitations(id) on delete restrict,
  tenancy_id uuid references public.tenancies(id) on delete restrict,
  email text not null,
  role text not null check (role in ('tenant', 'co_tenant')),
  status text not null default 'sent'
    check (status in ('draft', 'sent', 'accepted', 'declined', 'revoked', 'expired', 'superseded')),
  version integer not null default 1 check (version > 0),
  terms jsonb not null default '{}'::jsonb,
  terms_hash text not null check (terms_hash ~* '^[0-9a-f]{64}$'),
  rule_version_id uuid references public.house_rule_versions(id) on delete restrict,
  rules_snapshot jsonb,
  rules_hash text check (rules_hash is null or rules_hash ~* '^[0-9a-f]{64}$'),
  requires_rule_confirmation boolean not null default false,
  expires_at timestamptz not null,
  accepted_by uuid references public.profiles(id) on delete set null,
  accepted_at timestamptz,
  declined_at timestamptz,
  created_by uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint rental_offer_scope_valid check (property_id is not null),
  constraint rental_offer_rules_hash check (
    (requires_rule_confirmation = false and rule_version_id is null and rules_snapshot is null and rules_hash is null)
    or (requires_rule_confirmation = true and rule_version_id is not null and rules_snapshot is not null and rules_hash is not null)
  ),
  constraint rental_offer_response_fields check (
    (status = 'accepted' and accepted_by is not null and accepted_at is not null)
    or (status <> 'accepted' and accepted_by is null and accepted_at is null)
  )
);

create index if not exists rental_offers_property_idx
  on public.rental_offers(property_id, unit_id, created_at desc);
create index if not exists rental_offers_tenancy_idx on public.rental_offers(tenancy_id);
create index if not exists rental_offers_status_expiry_idx on public.rental_offers(status, expires_at);

create table if not exists public.rental_offer_confirmations (
  id uuid primary key default gen_random_uuid(),
  offer_id uuid not null references public.rental_offers(id) on delete restrict,
  user_id uuid not null references public.profiles(id) on delete restrict,
  terms_hash text not null,
  rules_hash text,
  confirmed boolean not null,
  decision text not null check (decision in ('accepted', 'declined')),
  created_at timestamptz not null default now(),
  constraint rental_offer_confirmation_unique unique (offer_id, user_id, decision)
);

create index if not exists rental_offer_confirmations_user_idx
  on public.rental_offer_confirmations(user_id, created_at desc);

alter table public.rental_offers enable row level security;
alter table public.rental_offer_confirmations enable row level security;
revoke all on public.rental_offers, public.rental_offer_confirmations from anon, authenticated;
grant select (
  id, property_id, unit_id, invitation_id, tenancy_id, email, role, status,
  version, terms, terms_hash, rule_version_id, rules_snapshot, rules_hash,
  requires_rule_confirmation, expires_at, accepted_at, declined_at,
  created_by, created_at, updated_at
) on public.rental_offers to authenticated;

drop policy if exists "rental offers select managing landlord" on public.rental_offers;
create policy "rental offers select managing landlord" on public.rental_offers
for select to authenticated
using (authz.can_manage_scope(property_id, unit_id, auth.uid()));

-- Only RPCs write offers/confirmations. Confirmation evidence is immutable.
create or replace function public.prevent_rental_offer_confirmation_mutation()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  raise exception 'rental offer confirmation evidence is immutable';
end;
$$;
revoke all on function public.prevent_rental_offer_confirmation_mutation() from public, anon, authenticated;

drop trigger if exists rental_offer_confirmations_immutable on public.rental_offer_confirmations;
create trigger rental_offer_confirmations_immutable
before update or delete on public.rental_offer_confirmations
for each row execute function public.prevent_rental_offer_confirmation_mutation();

create or replace function public.sync_revoked_rental_offer()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'revoked' and old.status is distinct from 'revoked' then
    update public.rental_offers
    set status = 'revoked', updated_at = now()
    where invitation_id = new.id and status in ('sent', 'draft');
  end if;
  return new;
end;
$$;
revoke all on function public.sync_revoked_rental_offer() from public, anon, authenticated;

drop trigger if exists invitations_sync_revoked_rental_offer on public.invitations;
create trigger invitations_sync_revoked_rental_offer
after update of status on public.invitations
for each row execute function public.sync_revoked_rental_offer();

-- Create the invitation and its immutable terms/rules snapshot atomically.
create or replace function public.send_rental_offer(
  p_property_id uuid,
  p_unit_id uuid,
  p_email text,
  p_terms jsonb default '{}'::jsonb,
  p_rule_version_id uuid default null,
  p_rule_title text default null,
  p_rule_body text default null,
  p_rule_change_summary text default '',
  p_expires_in_seconds integer default 604800,
  p_role text default 'tenant',
  p_tenancy_id uuid default null
)
returns table (
  invitation_id uuid,
  offer_id uuid,
  property_id uuid,
  unit_id uuid,
  tenancy_id uuid,
  email text,
  role text,
  status text,
  expires_at timestamptz,
  created_at timestamptz,
  token text,
  terms_hash text,
  rules_hash text
)
language plpgsql
security definer
set search_path = public, auth, extensions
as $$
declare
  v_email text;
  v_token text;
  v_invitation public.invitations%rowtype;
  v_offer public.rental_offers%rowtype;
  v_rule public.house_rule_versions%rowtype;
  v_previous public.house_rule_versions%rowtype;
  v_terms jsonb;
  v_terms_hash text;
  v_rules jsonb;
  v_published jsonb;
  v_rules_hash text;
  v_title text;
  v_body text;
  v_text text;
  v_rent numeric;
  v_deposit numeric;
  v_starts date;
  v_ends date;
  v_payment_note text;
  v_additional text;
  v_currency text;
  v_expires timestamptz;
begin
  if auth.uid() is null or not authz.can_manage_scope(p_property_id, p_unit_id, auth.uid()) then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  perform authz.assert_property_unit_scope(p_property_id, p_unit_id, true);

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
  if p_tenancy_id is not null and p_role <> 'co_tenant' then
    raise exception 'existing tenancy invitations require co_tenant role';
  end if;
  if p_role = 'co_tenant' and p_tenancy_id is null then
    raise exception 'invalid tenancy for property scope';
  end if;

  p_terms := coalesce(p_terms, '{}'::jsonb);
  if jsonb_typeof(p_terms) <> 'object' then
    raise exception 'invalid rental terms';
  end if;

  v_currency := upper(btrim(coalesce(p_terms->>'currency', 'USD')));
  if char_length(v_currency) <> 3 or v_currency !~ '^[A-Z]{3}$' then
    raise exception 'invalid currency';
  end if;

  begin
    if coalesce(p_terms->>'monthly_rent', '') <> '' then
      v_rent := (p_terms->>'monthly_rent')::numeric;
      if v_rent < 0 or v_rent > 100000000 then raise exception 'out of range'; end if;
    end if;
    if coalesce(p_terms->>'deposit', '') <> '' then
      v_deposit := (p_terms->>'deposit')::numeric;
      if v_deposit < 0 or v_deposit > 100000000 then raise exception 'out of range'; end if;
    end if;
    if coalesce(p_terms->>'starts_on', '') <> '' then
      v_starts := (p_terms->>'starts_on')::date;
    end if;
    if coalesce(p_terms->>'ends_on', '') <> '' then
      v_ends := (p_terms->>'ends_on')::date;
    end if;
  exception when others then
    raise exception 'invalid rental terms';
  end;
  if v_starts is not null and v_ends is not null and v_ends < v_starts then
    raise exception 'invalid rental date range';
  end if;

  v_payment_note := btrim(coalesce(p_terms->>'payment_note', ''));
  v_additional := btrim(coalesce(p_terms->>'additional_terms', ''));
  if char_length(v_payment_note) > 2000 or char_length(v_additional) > 10000 then
    raise exception 'rental terms are too long';
  end if;

  v_terms := jsonb_strip_nulls(jsonb_build_object(
    'monthly_rent', v_rent,
    'currency', v_currency,
    'deposit', v_deposit,
    'starts_on', v_starts,
    'ends_on', v_ends,
    'payment_note', nullif(v_payment_note, ''),
    'additional_terms', nullif(v_additional, '')
  ));
  v_terms_hash := encode(digest(v_terms::text, 'sha256'), 'hex');

  v_title := btrim(coalesce(p_rule_title, ''));
  v_body := btrim(coalesce(p_rule_body, ''));
  if (v_title = '') <> (v_body = '') then
    raise exception 'rule title and body must be provided together';
  end if;

  if p_rule_version_id is not null and (v_title <> '' or v_body <> '') then
    raise exception 'choose an existing rule version or a new rule body, not both';
  end if;

  if p_rule_version_id is not null then
    select * into v_rule from public.house_rule_versions r where r.id = p_rule_version_id;
    if v_rule.id is null
       or v_rule.property_id is distinct from p_property_id
       or v_rule.unit_id is distinct from p_unit_id then
      raise exception 'house-rule version not found or access denied' using errcode = '42501';
    end if;
  elsif v_body <> '' then
    if char_length(v_title) not between 1 and 160 then raise exception 'invalid rule title'; end if;
    if char_length(v_body) not between 1 and 50000 then raise exception 'invalid rule body'; end if;

    select * into v_previous from public.house_rule_versions r
    where r.property_id = p_property_id and r.unit_id is not distinct from p_unit_id
    order by r.version desc limit 1;

    if v_previous.id is not null and v_previous.title = v_title and v_previous.body = v_body then
      v_rule := v_previous;
    else
      -- Call the publisher as a standalone assignment. Putting it in the
      -- WHERE clause of a SELECT from an empty rules table would never
      -- evaluate the expression, so no version would be published.
      v_published := public.publish_house_rules(
        p_unit_id, v_title, v_body, coalesce(p_rule_change_summary, ''), p_property_id
      );
      select * into v_rule from public.house_rule_versions r
      where r.id = (v_published->>'id')::uuid;
    end if;
  else
    -- Omitting an explicit rule selection uses the current version, so an
    -- existing landlord policy cannot be accidentally bypassed by a new offer.
    select * into v_rule from public.house_rule_versions r
    where r.property_id = p_property_id and r.unit_id is not distinct from p_unit_id
    order by r.version desc limit 1;
  end if;

  if v_rule.id is null then
    raise exception 'rental offer requires current house rules';
  end if;

  if v_rule.id is not null then
    v_rules := jsonb_build_object(
      'rule_version_id', v_rule.id,
      'version', v_rule.version,
      'title', v_rule.title,
      'body', v_rule.body,
      'change_summary', v_rule.change_summary,
      'effective_at', v_rule.effective_at
    );
    v_rules_hash := encode(digest(v_rules::text, 'sha256'), 'hex');
  end if;

  v_token := replace(replace(encode(gen_random_bytes(32), 'base64'), '+', '-'), '/', '_');
  v_token := rtrim(v_token, '=');
  v_expires := now() + make_interval(secs => p_expires_in_seconds);

  insert into public.invitations (
    property_id, unit_id, tenancy_id, invited_by, email, token_hash,
    role, expires_at
  ) values (
    p_property_id, p_unit_id, p_tenancy_id, auth.uid(), v_email,
    encode(digest(v_token, 'sha256'), 'hex'), p_role, v_expires
  ) returning * into v_invitation;

  insert into public.rental_offers (
    property_id, unit_id, invitation_id, tenancy_id, email, role,
    status, terms, terms_hash, rule_version_id, rules_snapshot, rules_hash,
    requires_rule_confirmation, expires_at, created_by
  ) values (
    p_property_id, p_unit_id, v_invitation.id, p_tenancy_id, v_email, p_role,
    'sent', v_terms, v_terms_hash, v_rule.id, v_rules, v_rules_hash,
    v_rule.id is not null, v_expires, auth.uid()
  ) returning * into v_offer;

  insert into public.audit_events
    (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (
    auth.uid(), 'rental_offer.sent', 'rental_offer', v_offer.id,
    p_property_id, p_unit_id,
    jsonb_build_object(
      'invitation_id', v_invitation.id,
      'terms_hash', v_terms_hash,
      'rules_hash', v_rules_hash,
      'rule_version_id', v_rule.id,
      'expires_at', v_expires
    )
  );

  return query select
    v_invitation.id, v_offer.id, v_invitation.property_id, v_invitation.unit_id,
    v_invitation.tenancy_id, v_invitation.email, v_invitation.role,
    v_invitation.status, v_invitation.expires_at, v_invitation.created_at,
    v_token, v_offer.terms_hash, v_offer.rules_hash;
end;
$$;

revoke all on function public.send_rental_offer(uuid, uuid, text, jsonb, uuid, text, text, text, integer, text, uuid)
  from public, anon;
grant execute on function public.send_rental_offer(uuid, uuid, text, jsonb, uuid, text, text, text, integer, text, uuid)
  to authenticated;

-- Redacted preview plus the commercial/rules snapshot intended for the
-- token holder. No landlord-private notes or applicant data are included.
create or replace function public.preview_invitation_details(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, extensions
as $$
declare
  v_invitation public.invitations%rowtype;
  v_offer public.rental_offers%rowtype;
  v_email text;
  v_local text;
  v_domain text;
  v_status text;
  v_offer_status text;
  v_result jsonb;
begin
  select * into v_invitation from public.invitations i
  where i.token_hash = encode(digest(coalesce(p_token, ''), 'sha256'), 'hex');
  if v_invitation.id is null then
    return jsonb_build_object('status', 'not_found', 'offer', null);
  end if;

  if v_invitation.status = 'revoked' then v_status := 'revoked';
  elsif v_invitation.status = 'accepted' then v_status := 'accepted';
  elsif v_invitation.expires_at <= now() then v_status := 'expired';
  else v_status := 'pending';
  end if;

  v_email := v_invitation.email;
  v_local := split_part(v_email, '@', 1);
  v_domain := split_part(v_email, '@', 2);

  select * into v_offer from public.rental_offers o
  where o.invitation_id = v_invitation.id;

  if v_offer.id is not null then
    if v_offer.status = 'sent' and v_offer.expires_at <= now() then
      v_offer_status := 'expired';
    else
      v_offer_status := v_offer.status;
    end if;
  end if;

  select jsonb_build_object(
    'status', v_status,
    'unit_name', u.name,
    'property_name', p.name,
    'property_city', p.city,
    'invited_email_hint',
      case when char_length(v_local) <= 1 then '***@' || v_domain
           else left(v_local, 1) || '***@' || v_domain end,
    'expires_at', v_invitation.expires_at,
    'property_id', p.id,
    'unit_id', v_invitation.unit_id,
    'role', v_invitation.role,
    'offer', case when v_offer.id is null then null else jsonb_build_object(
      'id', v_offer.id,
      'status', v_offer_status,
      'version', v_offer.version,
      'terms', v_offer.terms,
      'terms_hash', v_offer.terms_hash,
      'rules', v_offer.rules_snapshot,
      'rules_hash', v_offer.rules_hash,
      'requires_rule_confirmation', v_offer.requires_rule_confirmation,
      'expires_at', v_offer.expires_at
    ) end
  ) into v_result
  from public.properties p
  left join public.units u on u.id = v_invitation.unit_id and u.property_id = p.id
  where p.id = v_invitation.property_id;

  return coalesce(v_result, jsonb_build_object('status', 'not_found', 'offer', null));
end;
$$;

revoke all on function public.preview_invitation_details(text) from public, anon, authenticated;
grant execute on function public.preview_invitation_details(text) to anon, authenticated;

-- Internal acceptance implementation. The caller chooses whether an offer is
-- allowed and supplies the exact hashes shown to the accepting user.
create or replace function public.accept_invitation_internal(
  p_token text,
  p_terms_hash text default null,
  p_rules_hash text default null,
  p_confirmed boolean default false,
  p_decline boolean default false
)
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
  v_offer public.rental_offers%rowtype;
  v_user_email text;
  v_tenancy public.tenancies%rowtype;
  v_member public.tenant_members%rowtype;
  v_confirmation public.house_rule_confirmations%rowtype;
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

  perform authz.assert_property_unit_scope(
    v_invitation.property_id, v_invitation.unit_id, true
  );

  select * into v_offer from public.rental_offers o
  where o.invitation_id = v_invitation.id
  for update;

  if v_offer.id is not null then
    if v_offer.status <> 'sent' or v_offer.expires_at <= now() then
      raise exception 'rental_offer_not_pending';
    end if;

    if p_decline then
      update public.rental_offers
      set status = 'declined', declined_at = now(), updated_at = now()
      where id = v_offer.id;
      insert into public.rental_offer_confirmations
        (offer_id, user_id, terms_hash, rules_hash, confirmed, decision)
      values (v_offer.id, auth.uid(), v_offer.terms_hash, v_offer.rules_hash, false, 'declined');
      update public.invitations
      set status = 'revoked', revoked_by = auth.uid(), revoked_at = now()
      where id = v_invitation.id and status = 'pending';
      insert into public.audit_events
        (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
      values (auth.uid(), 'rental_offer.declined', 'rental_offer', v_offer.id,
              v_invitation.property_id, v_invitation.unit_id, '{}'::jsonb);
      return;
    end if;

    if not p_confirmed then
      raise exception 'rental_offer_confirmation_required';
    end if;
    if p_terms_hash is null or lower(p_terms_hash) <> v_offer.terms_hash then
      raise exception 'rental_offer_terms_changed';
    end if;
    if v_offer.requires_rule_confirmation
       and (p_rules_hash is null or lower(p_rules_hash) <> v_offer.rules_hash) then
      raise exception 'rental_offer_rules_changed';
    end if;
  elsif p_decline then
    raise exception 'rental_offer_not_found';
  end if;

  if v_invitation.tenancy_id is not null then
    select * into v_tenancy from public.tenancies t
    where t.id = v_invitation.tenancy_id for update;
  else
    -- Serialize first-tenancy acceptance per property/unit. Checking without
    -- this lock would allow two different offers to create parallel leases.
    perform pg_advisory_xact_lock(hashtextextended(
      'aircnc:tenancy:' || v_invitation.property_id::text || ':' || coalesce(v_invitation.unit_id::text, ''),
      0
    ));
    if v_offer.id is not null and v_invitation.role = 'tenant' and exists (
      select 1 from public.tenancies t
      where t.property_id = v_invitation.property_id
        and t.unit_id is not distinct from v_invitation.unit_id
        and t.status = 'active'
    ) then
      raise exception 'active_tenancy_already_exists';
    end if;

    insert into public.tenancies (property_id, unit_id, status, starts_on, ends_on)
    values (
      v_invitation.property_id, v_invitation.unit_id, 'active',
      case when v_offer.id is null then null else nullif(v_offer.terms->>'starts_on', '')::date end,
      case when v_offer.id is null then null else nullif(v_offer.terms->>'ends_on', '')::date end
    ) returning * into v_tenancy;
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
    update public.tenant_members tm set status = 'active', joined_at = coalesce(tm.joined_at, now()), removed_at = null
    where tm.id = v_member.id returning * into v_member;
  end if;

  if v_offer.id is not null then
    insert into public.rental_offer_confirmations
      (offer_id, user_id, terms_hash, rules_hash, confirmed, decision)
    values (v_offer.id, auth.uid(), v_offer.terms_hash, v_offer.rules_hash, true, 'accepted');

    if v_offer.rule_version_id is not null then
      select * into v_confirmation from public.house_rule_confirmations c
      where c.rule_version_id = v_offer.rule_version_id
        and c.tenancy_id = v_tenancy.id and c.user_id = auth.uid();
      if v_confirmation.id is null then
        insert into public.house_rule_confirmations
          (rule_version_id, property_id, unit_id, tenancy_id, user_id)
        values (
          v_offer.rule_version_id, v_offer.property_id, v_offer.unit_id,
          v_tenancy.id, auth.uid()
        );
      end if;
    end if;

    update public.rental_offers
    set status = 'accepted', accepted_by = auth.uid(), accepted_at = now(),
        tenancy_id = v_tenancy.id, updated_at = now()
    where id = v_offer.id;
  end if;

  update public.invitations i
  set status = 'accepted', accepted_by = auth.uid(), accepted_at = now()
  where i.id = v_invitation.id;

  insert into public.audit_events
    (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (
    auth.uid(), 'invitation.accepted', 'invitation', v_invitation.id,
    v_invitation.property_id, v_invitation.unit_id,
    jsonb_build_object(
      'tenancy_id', v_tenancy.id,
      'role', v_member.role,
      'offer_id', v_offer.id,
      'terms_hash', v_offer.terms_hash
    )
  );

  return query
  select v_tenancy.id, v_member.id, u.id, u.name, p.id, p.name, v_member.role
  from public.properties p
  left join public.units u on u.id = v_invitation.unit_id and u.property_id = p.id
  where p.id = v_invitation.property_id;
end;
$$;

revoke all on function public.accept_invitation_internal(text, text, text, boolean, boolean)
  from public, anon, authenticated;

-- Preserve the old signature for already deployed clients. It works only for
-- legacy invitations; offers deliberately fail closed.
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
begin
  return query select * from public.accept_invitation_internal(p_token, null, null, false, false);
end;
$$;

create or replace function public.accept_rental_offer(
  p_token text,
  p_terms_hash text,
  p_rules_hash text default null,
  p_confirmed boolean default false
)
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
begin
  return query select * from public.accept_invitation_internal(
    p_token, p_terms_hash, p_rules_hash, p_confirmed, false
  );
end;
$$;

create or replace function public.decline_rental_offer(p_token text)
returns void
language plpgsql
security definer
set search_path = public, auth, extensions
as $$
declare
  v_result record;
begin
  select * into v_result from public.accept_invitation_internal(p_token, null, null, false, true);
end;
$$;

revoke all on function public.accept_unit_invitation(text) from public, anon;
grant execute on function public.accept_unit_invitation(text) to authenticated;
revoke all on function public.accept_rental_offer(text, text, text, boolean) from public, anon;
grant execute on function public.accept_rental_offer(text, text, text, boolean) to authenticated;
revoke all on function public.decline_rental_offer(text) from public, anon;
grant execute on function public.decline_rental_offer(text) to authenticated;

-- No direct table privileges for offer confirmation inserts.
revoke all on function public.prevent_rental_offer_confirmation_mutation() from public, anon, authenticated;
