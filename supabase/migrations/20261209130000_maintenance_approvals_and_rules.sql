-- Aircnc v2 Task 6 (database only): maintenance spending workflow and
-- versioned house-rule acknowledgements.
--
-- Additive and re-runnable. Existing requests keep their original status
-- machine and timeline. Approval/quote state is a separate workflow, and all
-- workflow facts are appended to an immutable audit ledger.
--
-- An approval is only permission to continue inside the maintenance process.
-- It is not a payment, reimbursement, third-party contract or legal opinion.

do $$
begin
  if to_regclass('public.maintenance_requests') is null
     or to_regclass('public.maintenance_events') is null
     or to_regclass('public.tenancies') is null
     or to_regclass('public.tenant_members') is null
     or to_regclass('public.units') is null
     or to_regclass('public.properties') is null then
    raise exception 'Task 6 requires the existing property, tenancy and maintenance migrations';
  end if;
end
$$;

-- ---------------------------------------------------------------------------
-- Request estimate / quote / current approval projection.
-- ---------------------------------------------------------------------------

alter table public.maintenance_requests
  add column if not exists estimated_amount numeric(14,2),
  add column if not exists currency char(3),
  add column if not exists vendor_name text,
  add column if not exists vendor_contact text,
  add column if not exists quote_reference text,
  add column if not exists quote_amount numeric(14,2),
  add column if not exists quote_status text not null default 'not_requested',
  add column if not exists approval_status text not null default 'not_required',
  add column if not exists requires_approval boolean not null default false,
  add column if not exists requires_quote boolean not null default false,
  add column if not exists can_self_arrange boolean not null default false,
  add column if not exists workflow_version integer not null default 0,
  add column if not exists approval_requested_at timestamptz,
  add column if not exists last_decision_at timestamptz,
  add column if not exists approved_amount numeric(14,2),
  add column if not exists approved_currency char(3),
  add column if not exists approved_by uuid,
  add column if not exists approved_at timestamptz,
  add column if not exists policy_evaluation jsonb not null default '{}'::jsonb;

alter table public.maintenance_requests
  drop constraint if exists maintenance_estimated_amount_valid,
  drop constraint if exists maintenance_quote_amount_valid,
  drop constraint if exists maintenance_currency_valid,
  drop constraint if exists maintenance_approved_currency_valid,
  drop constraint if exists maintenance_quote_status_valid,
  drop constraint if exists maintenance_approval_status_valid,
  drop constraint if exists maintenance_workflow_version_valid,
  drop constraint if exists maintenance_policy_evaluation_object,
  drop constraint if exists maintenance_vendor_text_length;

alter table public.maintenance_requests
  add constraint maintenance_estimated_amount_valid
    check (estimated_amount is null or estimated_amount >= 0),
  add constraint maintenance_quote_amount_valid
    check (quote_amount is null or quote_amount >= 0),
  add constraint maintenance_currency_valid
    check (currency is null or currency ~ '^[A-Z]{3}$'),
  add constraint maintenance_approved_currency_valid
    check (approved_currency is null or approved_currency ~ '^[A-Z]{3}$'),
  add constraint maintenance_quote_status_valid check (quote_status in (
    'not_requested', 'requested', 'received', 'accepted', 'rejected'
  )),
  add constraint maintenance_approval_status_valid check (approval_status in (
    'not_required', 'info_requested', 'pending_approval',
    'approved', 'rejected', 'revoked', 'blocked'
  )),
  add constraint maintenance_workflow_version_valid check (workflow_version >= 0),
  add constraint maintenance_policy_evaluation_object
    check (jsonb_typeof(policy_evaluation) = 'object'),
  add constraint maintenance_vendor_text_length check (
    char_length(coalesce(vendor_name, '')) <= 160
    and char_length(coalesce(vendor_contact, '')) <= 200
    and char_length(coalesce(quote_reference, '')) <= 160
  );

create index if not exists maintenance_requests_approval_status_idx
  on public.maintenance_requests(approval_status, last_decision_at desc)
  where approval_status <> 'not_required';

-- ---------------------------------------------------------------------------
-- Unit default and optional tenancy override policies.
-- A tenancy override must belong to the same unit and only applies to that
-- tenancy. per_request_limit is a hard authorization ceiling;
-- self_arrange_limit controls when an active tenant may self-approve.
-- ---------------------------------------------------------------------------

create table if not exists public.maintenance_policies (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id) on delete restrict,
  unit_id uuid not null references public.units(id) on delete restrict,
  tenancy_id uuid references public.tenancies(id) on delete restrict,
  currency char(3) not null default 'USD',
  per_request_limit numeric(14,2) not null default 5000.00
    check (per_request_limit >= 0),
  self_arrange_limit numeric(14,2) not null default 200.00
    check (self_arrange_limit >= 0),
  tenant_can_self_arrange boolean not null default false,
  quote_threshold numeric(14,2) not null default 500.00
    check (quote_threshold >= 0),
  allowed_categories text[] not null default array[
    'plumbing', 'electrical', 'heating_cooling', 'appliance',
    'lock_security', 'water_leak', 'pest', 'other'
  ]::text[],
  emergency_contact text not null default '',
  emergency_instructions text not null default '',
  emergency_self_arrange boolean not null default false,
  emergency_quote_waiver boolean not null default false,
  notes text not null default '',
  created_by uuid references public.profiles(id) on delete set null,
  updated_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint maintenance_policy_tenancy_unique unique (tenancy_id),
  constraint maintenance_policy_limits_ordered
    check (self_arrange_limit <= per_request_limit),
  constraint maintenance_policy_currency_valid check (currency ~ '^[A-Z]{3}$'),
  constraint maintenance_policy_categories_valid check (
    cardinality(allowed_categories) > 0
    and allowed_categories <@ array[
      'plumbing', 'electrical', 'heating_cooling', 'appliance',
      'lock_security', 'water_leak', 'pest', 'other'
    ]::text[]
  ),
  constraint maintenance_policy_text_length check (
    char_length(emergency_contact) <= 200
    and char_length(emergency_instructions) <= 2000
    and char_length(notes) <= 4000
  )
);

create unique index if not exists maintenance_policies_one_unit_default
  on public.maintenance_policies(unit_id)
  where tenancy_id is null;
create index if not exists maintenance_policies_unit_idx
  on public.maintenance_policies(unit_id, tenancy_id);
create index if not exists maintenance_policies_property_idx
  on public.maintenance_policies(property_id);

drop trigger if exists set_maintenance_policies_updated_at on public.maintenance_policies;
create trigger set_maintenance_policies_updated_at
before update on public.maintenance_policies
for each row execute function public.set_updated_at();

create or replace function public.validate_maintenance_policy_scope()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_unit public.units%rowtype;
  v_tenancy_unit uuid;
begin
  select * into v_unit from public.units u where u.id = new.unit_id;
  if v_unit.id is null or v_unit.property_id <> new.property_id then
    raise exception 'maintenance policy property/unit mismatch' using errcode = '23514';
  end if;
  if new.tenancy_id is not null then
    select t.unit_id into v_tenancy_unit from public.tenancies t where t.id = new.tenancy_id;
    if v_tenancy_unit is null or v_tenancy_unit <> new.unit_id then
      raise exception 'maintenance policy tenancy/unit mismatch' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists validate_maintenance_policy_scope on public.maintenance_policies;
create trigger validate_maintenance_policy_scope
before insert or update of property_id, unit_id, tenancy_id on public.maintenance_policies
for each row execute function public.validate_maintenance_policy_scope();

revoke all on function public.validate_maintenance_policy_scope() from public, anon, authenticated;

alter table public.maintenance_policies enable row level security;
revoke all on public.maintenance_policies from public, anon, authenticated;
-- No direct table grant: RPCs project owner-only notes/audit columns away from
-- tenants and enforce ownership before returning either scope.

drop policy if exists "maintenance policies scoped select" on public.maintenance_policies;
create policy "maintenance policies scoped select" on public.maintenance_policies
for select to authenticated
using (
  authz.can_manage_unit(unit_id)
  or (
    tenancy_id is null
    and authz.is_active_tenant_for_unit(unit_id)
  )
  or (
    tenancy_id is not null
    and authz.is_active_tenant_for_tenancy(tenancy_id)
  )
);

-- ---------------------------------------------------------------------------
-- Immutable approval / quote workflow ledger. Approved rows carry the exact
-- authorized amount and currency; other decisions carry the requested amount
-- when known. Notes and actor/time are retained for every transition.
-- ---------------------------------------------------------------------------

create table if not exists public.maintenance_authorization_events (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.maintenance_requests(id) on delete restrict,
  tenancy_id uuid not null references public.tenancies(id) on delete restrict,
  unit_id uuid not null references public.units(id) on delete restrict,
  property_id uuid not null references public.properties(id) on delete restrict,
  actor_id uuid not null references public.profiles(id) on delete restrict,
  actor_role text not null check (actor_role in ('landlord', 'tenant')),
  action text not null check (action in (
    'requested', 'info_requested', 'info_received',
    'quote_requested', 'quote_received', 'quote_accepted', 'quote_rejected',
    'approved', 'self_approved', 'rejected', 'revoked'
  )),
  amount numeric(14,2),
  currency char(3),
  note text not null default '',
  from_approval_status text,
  to_approval_status text,
  from_quote_status text,
  to_quote_status text,
  request_version integer not null default 0,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  constraint maintenance_authorization_event_note_length
    check (char_length(note) <= 2000),
  constraint maintenance_authorization_event_amount_shape check (
    (amount is null and currency is null)
    or (amount >= 0 and currency ~ '^[A-Z]{3}$')
  ),
  constraint maintenance_authorization_event_decision_amount check (
    action not in ('approved', 'self_approved', 'revoked')
    or amount is not null
  ),
  constraint maintenance_authorization_event_approval_statuses check (
    (from_approval_status is null or from_approval_status in (
      'not_required', 'info_requested', 'pending_approval',
      'approved', 'rejected', 'revoked', 'blocked'
    ))
    and (to_approval_status is null or to_approval_status in (
      'not_required', 'info_requested', 'pending_approval',
      'approved', 'rejected', 'revoked', 'blocked'
    ))
  ),
  constraint maintenance_authorization_event_quote_statuses check (
    (from_quote_status is null or from_quote_status in (
      'not_requested', 'requested', 'received', 'accepted', 'rejected'
    ))
    and (to_quote_status is null or to_quote_status in (
      'not_requested', 'requested', 'received', 'accepted', 'rejected'
    ))
  ),
  constraint maintenance_authorization_event_metadata_object
    check (jsonb_typeof(metadata) = 'object' and pg_column_size(metadata) <= 8000)
);

create index if not exists maintenance_authorization_events_request_idx
  on public.maintenance_authorization_events(request_id, created_at, id);
create index if not exists maintenance_authorization_events_actor_idx
  on public.maintenance_authorization_events(actor_id, created_at desc);

create or replace function public.validate_maintenance_authorization_event_scope()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_request public.maintenance_requests%rowtype;
begin
  select * into v_request from public.maintenance_requests r where r.id = new.request_id;
  if v_request.id is null
     or v_request.tenancy_id <> new.tenancy_id
     or v_request.unit_id <> new.unit_id
     or v_request.property_id <> new.property_id then
    raise exception 'authorization event request scope mismatch' using errcode = '23514';
  end if;
  if new.actor_id is distinct from auth.uid() then
    raise exception 'authorization event actor must be the authenticated caller' using errcode = '42501';
  end if;
  return new;
end;
$$;

create or replace function public.prevent_maintenance_audit_mutation()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  raise exception '% is immutable', tg_table_name using errcode = '42501';
end;
$$;

drop trigger if exists validate_maintenance_authorization_event_scope on public.maintenance_authorization_events;
create trigger validate_maintenance_authorization_event_scope
before insert on public.maintenance_authorization_events
for each row execute function public.validate_maintenance_authorization_event_scope();
drop trigger if exists maintenance_authorization_events_immutable on public.maintenance_authorization_events;
create trigger maintenance_authorization_events_immutable
before update or delete on public.maintenance_authorization_events
for each row execute function public.prevent_maintenance_audit_mutation();

revoke all on function public.validate_maintenance_authorization_event_scope() from public, anon, authenticated;
revoke all on function public.prevent_maintenance_audit_mutation() from public, anon, authenticated;

alter table public.maintenance_authorization_events enable row level security;
revoke all on public.maintenance_authorization_events from public, anon, authenticated;

drop policy if exists "maintenance authorization events participant select" on public.maintenance_authorization_events;
create policy "maintenance authorization events participant select"
on public.maintenance_authorization_events for select to authenticated
using (authz.can_read_maintenance_request(request_id));

-- ---------------------------------------------------------------------------
-- House rules: immutable published versions and per-tenancy confirmations.
-- A new tenancy must confirm the current version even if a previous tenant or
-- another tenancy in the same unit already confirmed it.
-- ---------------------------------------------------------------------------

create table if not exists public.house_rule_versions (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id) on delete restrict,
  unit_id uuid not null references public.units(id) on delete restrict,
  version integer not null check (version > 0),
  title text not null check (char_length(btrim(title)) between 1 and 160),
  body text not null check (char_length(btrim(body)) between 1 and 50000),
  change_summary text not null default '' check (char_length(change_summary) <= 1000),
  published_by uuid not null references public.profiles(id) on delete restrict,
  published_at timestamptz not null default now(),
  effective_at timestamptz not null default now(),
  supersedes_version_id uuid references public.house_rule_versions(id) on delete restrict,
  constraint house_rule_versions_unit_version_unique unique (unit_id, version)
);

create index if not exists house_rule_versions_unit_current_idx
  on public.house_rule_versions(unit_id, version desc, effective_at desc);

create table if not exists public.house_rule_confirmations (
  id uuid primary key default gen_random_uuid(),
  rule_version_id uuid not null references public.house_rule_versions(id) on delete restrict,
  property_id uuid not null references public.properties(id) on delete restrict,
  unit_id uuid not null references public.units(id) on delete restrict,
  tenancy_id uuid not null references public.tenancies(id) on delete restrict,
  user_id uuid not null references public.profiles(id) on delete restrict,
  confirmed_at timestamptz not null default now(),
  constraint house_rule_confirmations_unique
    unique (rule_version_id, tenancy_id, user_id)
);

create index if not exists house_rule_confirmations_tenancy_idx
  on public.house_rule_confirmations(tenancy_id, rule_version_id, confirmed_at);
create index if not exists house_rule_confirmations_unit_idx
  on public.house_rule_confirmations(unit_id, rule_version_id);

create or replace function public.validate_house_rule_confirmation_scope()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_rule public.house_rule_versions%rowtype;
  v_tenancy public.tenancies%rowtype;
  v_member public.tenant_members%rowtype;
begin
  select * into v_rule from public.house_rule_versions r where r.id = new.rule_version_id;
  select * into v_tenancy from public.tenancies t where t.id = new.tenancy_id;
  if v_rule.id is null or v_tenancy.id is null
     or v_rule.unit_id <> new.unit_id or v_rule.property_id <> new.property_id
     or v_tenancy.unit_id <> v_rule.unit_id then
    raise exception 'house-rule confirmation scope mismatch' using errcode = '23514';
  end if;
  if new.user_id is distinct from auth.uid() then
    raise exception 'confirmation user must be the authenticated caller' using errcode = '42501';
  end if;
  if v_tenancy.status <> 'active' then
    raise exception 'active tenancy required' using errcode = '42501';
  end if;
  select * into v_member from public.tenant_members tm
  where tm.tenancy_id = new.tenancy_id and tm.user_id = new.user_id;
  if v_member.id is null or v_member.status <> 'active' then
    raise exception 'active tenant membership required' using errcode = '42501';
  end if;
  return new;
end;
$$;

drop trigger if exists validate_house_rule_confirmation_scope on public.house_rule_confirmations;
create trigger validate_house_rule_confirmation_scope
before insert on public.house_rule_confirmations
for each row execute function public.validate_house_rule_confirmation_scope();
drop trigger if exists house_rule_versions_immutable on public.house_rule_versions;
create trigger house_rule_versions_immutable
before update or delete on public.house_rule_versions
for each row execute function public.prevent_maintenance_audit_mutation();
drop trigger if exists house_rule_confirmations_immutable on public.house_rule_confirmations;
create trigger house_rule_confirmations_immutable
before update or delete on public.house_rule_confirmations
for each row execute function public.prevent_maintenance_audit_mutation();

revoke all on function public.validate_house_rule_confirmation_scope() from public, anon, authenticated;

alter table public.house_rule_versions enable row level security;
alter table public.house_rule_confirmations enable row level security;

revoke all on public.house_rule_versions, public.house_rule_confirmations
  from public, anon, authenticated;
grant select on public.house_rule_versions to authenticated;
grant select on public.house_rule_confirmations to authenticated;

drop policy if exists "house rules scoped select" on public.house_rule_versions;
create policy "house rules scoped select" on public.house_rule_versions
for select to authenticated
using (authz.can_manage_unit(unit_id) or authz.is_active_tenant_for_unit(unit_id));

drop policy if exists "house rule confirmations self or owner select" on public.house_rule_confirmations;
create policy "house rule confirmations self or owner select" on public.house_rule_confirmations
for select to authenticated
using (
  authz.can_manage_unit(unit_id)
  or (
    user_id = auth.uid()
    and authz.is_active_tenant_for_tenancy(tenancy_id)
  )
);

-- ---------------------------------------------------------------------------
-- Policy lookup and pure assessment helpers.
-- ---------------------------------------------------------------------------

create or replace function authz.effective_maintenance_policy(
  p_unit_id uuid,
  p_tenancy_id uuid
)
returns public.maintenance_policies
language sql stable security definer set search_path = public as $$
  select p.*
  from public.maintenance_policies p
  where p.unit_id = p_unit_id
    and (
      (p_tenancy_id is null and p.tenancy_id is null)
      or (p_tenancy_id is not null and (p.tenancy_id is null or p.tenancy_id = p_tenancy_id))
    )
  order by (p.tenancy_id is not null) desc
  limit 1;
$$;

revoke all on function authz.effective_maintenance_policy(uuid, uuid)
  from public, anon, authenticated;

create or replace function authz.maintenance_policy_assessment(
  p_policy public.maintenance_policies,
  p_category text,
  p_urgency text,
  p_amount numeric,
  p_currency text,
  p_quote_status text
)
returns jsonb
language plpgsql immutable security definer set search_path = public as $$
declare
  v_reasons jsonb := '[]'::jsonb;
  v_emergency boolean := coalesce(p_urgency = 'emergency', false);
  v_category_allowed boolean;
  v_currency_matches boolean;
  v_within_self boolean := false;
  v_within_hard_limit boolean := false;
  v_quote_required boolean := false;
  v_quote_received boolean := false;
  v_quote_waived boolean := false;
  v_effective_self_limit numeric(14,2) := p_policy.self_arrange_limit;
  v_self_permission boolean := false;
  v_can_self boolean := false;
  v_requires_landlord boolean := false;
  v_next text;
begin
  if p_policy.id is null then
    return jsonb_build_object(
      'has_policy', false,
      'blocked_reasons', '[]'::jsonb,
      'can_tenant_self_approve', false,
      'requires_landlord_approval', false,
      'requires_quote', false,
      'next_action', 'policy_required'
    );
  end if;

  v_category_allowed := p_category = any(p_policy.allowed_categories);
  v_currency_matches := p_currency is not null and upper(p_currency) = p_policy.currency;
  v_within_hard_limit := p_amount is not null and p_amount <= p_policy.per_request_limit;
  if v_emergency and p_policy.emergency_self_arrange then
    v_effective_self_limit := p_policy.per_request_limit;
  end if;
  v_within_self := p_amount is not null and p_amount <= v_effective_self_limit;
  v_quote_required := p_amount is not null and p_amount >= p_policy.quote_threshold;
  v_quote_received := coalesce(p_quote_status in ('received', 'accepted'), false);
  v_quote_waived := v_emergency and p_policy.emergency_quote_waiver;
  v_self_permission := p_policy.tenant_can_self_arrange
    or (v_emergency and p_policy.emergency_self_arrange);

  if p_amount is null then
    v_reasons := v_reasons || jsonb_build_array('amount_missing');
  elsif not v_currency_matches then
    v_reasons := v_reasons || jsonb_build_array('currency_mismatch');
  end if;
  if not v_category_allowed then
    v_reasons := v_reasons || jsonb_build_array('category_not_allowed');
  end if;
  if p_amount is not null and not v_within_hard_limit then
    v_reasons := v_reasons || jsonb_build_array('amount_over_limit');
  end if;
  if v_quote_required and not v_quote_received and not v_quote_waived then
    v_reasons := v_reasons || jsonb_build_array('quote_required');
  end if;

  v_can_self := jsonb_array_length(v_reasons) = 0 and v_within_self and v_self_permission;
  v_requires_landlord := jsonb_array_length(v_reasons) = 0 and not v_can_self;

  if jsonb_array_length(v_reasons) > 0 then
    v_next := v_reasons->>0;
  elsif v_can_self then
    v_next := 'self_arrange_allowed';
  else
    v_next := 'landlord_approval_required';
  end if;

  return jsonb_build_object(
    'has_policy', true,
    'currency', p_policy.currency,
    'per_request_limit', p_policy.per_request_limit,
    'self_arrange_limit', p_policy.self_arrange_limit,
    'effective_self_limit', v_effective_self_limit,
    'quote_threshold', p_policy.quote_threshold,
    'amount', p_amount,
    'within_self_arrange_limit', v_within_self,
    'within_per_request_limit', v_within_hard_limit,
    'category_allowed', v_category_allowed,
    'currency_matches', v_currency_matches,
    'emergency_exception', v_emergency and (p_policy.emergency_self_arrange or v_quote_waived),
    'quote_required', v_quote_required,
    'quote_received', v_quote_received,
    'quote_waived', v_quote_waived,
    'self_arrange_permitted', v_self_permission,
    'can_tenant_self_approve', v_can_self,
    'requires_landlord_approval', v_requires_landlord,
    'blocked_reasons', v_reasons,
    'next_action', v_next
  );
end;
$$;

revoke all on function authz.maintenance_policy_assessment(
  public.maintenance_policies, text, text, numeric, text, text
) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Owner-only policy upsert.
-- ---------------------------------------------------------------------------

create or replace function public.upsert_maintenance_policy(
  p_unit_id uuid,
  p_tenancy_id uuid default null,
  p_currency text default 'USD',
  p_per_request_limit numeric(14,2) default 5000.00,
  p_self_arrange_limit numeric(14,2) default 200.00,
  p_tenant_can_self_arrange boolean default false,
  p_quote_threshold numeric(14,2) default 500.00,
  p_allowed_categories text[] default null,
  p_emergency_contact text default '',
  p_emergency_instructions text default '',
  p_emergency_self_arrange boolean default false,
  p_emergency_quote_waiver boolean default false,
  p_notes text default ''
)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_unit public.units%rowtype;
  v_tenancy public.tenancies%rowtype;
  v_policy public.maintenance_policies%rowtype;
  v_categories text[];
  v_currency text;
  v_created boolean;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;

  select * into v_unit from public.units u where u.id = p_unit_id for update;
  if v_unit.id is null or not authz.can_manage_unit(v_unit.id) then
    raise exception 'unit not found or access denied' using errcode = '42501';
  end if;
  if p_tenancy_id is not null then
    select * into v_tenancy from public.tenancies t where t.id = p_tenancy_id;
    if v_tenancy.id is null or v_tenancy.unit_id <> v_unit.id then
      raise exception 'tenancy not found in this unit' using errcode = '42501';
    end if;
  end if;

  v_currency := upper(btrim(coalesce(p_currency, '')));
  if v_currency !~ '^[A-Z]{3}$' then raise exception 'invalid maintenance currency'; end if;
  if p_per_request_limit is null or p_per_request_limit < 0
     or p_per_request_limit <> round(p_per_request_limit, 2) then
    raise exception 'invalid per-request limit';
  end if;
  if p_self_arrange_limit is null or p_self_arrange_limit < 0
     or p_self_arrange_limit <> round(p_self_arrange_limit, 2)
     or p_self_arrange_limit > p_per_request_limit then
    raise exception 'self-arrange limit must be between zero and the per-request limit';
  end if;
  if p_quote_threshold is null or p_quote_threshold < 0
     or p_quote_threshold <> round(p_quote_threshold, 2) then
    raise exception 'invalid quote threshold';
  end if;
  if char_length(coalesce(p_emergency_contact, '')) > 200
     or char_length(coalesce(p_emergency_instructions, '')) > 2000
     or char_length(coalesce(p_notes, '')) > 4000 then
    raise exception 'maintenance policy text is too long';
  end if;

  v_categories := coalesce(p_allowed_categories, array[
    'plumbing', 'electrical', 'heating_cooling', 'appliance',
    'lock_security', 'water_leak', 'pest', 'other'
  ]::text[]);
  if cardinality(v_categories) = 0
     or exists (
       select 1 from unnest(v_categories) category
       where category is null or category not in (
         'plumbing', 'electrical', 'heating_cooling', 'appliance',
         'lock_security', 'water_leak', 'pest', 'other'
       )
     ) then
    raise exception 'invalid or empty maintenance categories';
  end if;
  select array_agg(distinct category order by category) into v_categories
  from unnest(v_categories) category;

  select * into v_policy from public.maintenance_policies p
  where p.unit_id = p_unit_id
    and (
      (p_tenancy_id is null and p.tenancy_id is null)
      or p.tenancy_id = p_tenancy_id
    )
  for update;
  v_created := v_policy.id is null;

  if v_created then
    insert into public.maintenance_policies (
      property_id, unit_id, tenancy_id, currency,
      per_request_limit, self_arrange_limit, tenant_can_self_arrange,
      quote_threshold, allowed_categories, emergency_contact,
      emergency_instructions, emergency_self_arrange,
      emergency_quote_waiver, notes, created_by, updated_by
    ) values (
      v_unit.property_id, v_unit.id, p_tenancy_id, v_currency,
      p_per_request_limit, p_self_arrange_limit, coalesce(p_tenant_can_self_arrange, false),
      p_quote_threshold, v_categories, btrim(coalesce(p_emergency_contact, '')),
      btrim(coalesce(p_emergency_instructions, '')), coalesce(p_emergency_self_arrange, false),
      coalesce(p_emergency_quote_waiver, false), btrim(coalesce(p_notes, '')),
      auth.uid(), auth.uid()
    ) returning * into v_policy;
  else
    update public.maintenance_policies p set
      currency = v_currency,
      per_request_limit = p_per_request_limit,
      self_arrange_limit = p_self_arrange_limit,
      tenant_can_self_arrange = coalesce(p_tenant_can_self_arrange, false),
      quote_threshold = p_quote_threshold,
      allowed_categories = v_categories,
      emergency_contact = btrim(coalesce(p_emergency_contact, '')),
      emergency_instructions = btrim(coalesce(p_emergency_instructions, '')),
      emergency_self_arrange = coalesce(p_emergency_self_arrange, false),
      emergency_quote_waiver = coalesce(p_emergency_quote_waiver, false),
      notes = btrim(coalesce(p_notes, '')),
      updated_by = auth.uid()
    where p.id = v_policy.id
    returning * into v_policy;
  end if;

  insert into public.audit_events (
    actor_id, action, entity_type, entity_id, property_id, unit_id, metadata
  ) values (
    auth.uid(),
    case when v_created then 'maintenance_policy.created' else 'maintenance_policy.updated' end,
    'maintenance_policy', v_policy.id, v_policy.property_id, v_policy.unit_id,
    jsonb_strip_nulls(jsonb_build_object(
      'tenancy_id', v_policy.tenancy_id,
      'currency', v_policy.currency,
      'per_request_limit', v_policy.per_request_limit,
      'self_arrange_limit', v_policy.self_arrange_limit,
      'quote_threshold', v_policy.quote_threshold,
      'allowed_category_count', cardinality(v_policy.allowed_categories)
    ))
  );

  return to_jsonb(v_policy) || jsonb_build_object('created', v_created);
end;
$$;

revoke all on function public.upsert_maintenance_policy(
  uuid, uuid, text, numeric, numeric, boolean, numeric, text[],
  text, text, boolean, boolean, text
) from public, anon;
grant execute on function public.upsert_maintenance_policy(
  uuid, uuid, text, numeric, numeric, boolean, numeric, text[],
  text, text, boolean, boolean, text
) to authenticated;

create or replace function public.get_maintenance_policy(
  p_unit_id uuid,
  p_tenancy_id uuid default null
)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_unit public.units%rowtype;
  v_context record;
  v_policy public.maintenance_policies%rowtype;
  v_effective public.maintenance_policies%rowtype;
  v_is_owner boolean := false;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  select * into v_unit from public.units u where u.id = p_unit_id;
  if v_unit.id is null then return null; end if;

  if p_tenancy_id is null then
    v_is_owner := authz.can_manage_unit(p_unit_id);
    if not v_is_owner and not authz.is_active_tenant_for_unit(p_unit_id) then
      return null;
    end if;
  else
    select * into v_context from authz.maintenance_context(p_tenancy_id) c;
    if v_context.unit_id is null or v_context.unit_id <> p_unit_id
       or (not v_context.is_owner and not v_context.active) then
      return null;
    end if;
    v_is_owner := v_context.is_owner;
  end if;

  select * into v_policy from public.maintenance_policies p
  where p.unit_id = p_unit_id and p.tenancy_id is null;
  v_effective := authz.effective_maintenance_policy(p_unit_id, p_tenancy_id);

  return jsonb_build_object(
    'unit_id', p_unit_id,
    'tenancy_id', p_tenancy_id,
    'unit_default', case
      when v_policy.id is null then null
      when v_is_owner then to_jsonb(v_policy)
      else to_jsonb(v_policy) - array['notes', 'created_by', 'updated_by']
    end,
    'effective', case
      when v_effective.id is null then null
      when v_is_owner then to_jsonb(v_effective)
      else to_jsonb(v_effective) - array['notes', 'created_by', 'updated_by']
    end,
    'has_tenancy_override', v_effective.id is not null and v_effective.tenancy_id is not null
  );
end;
$$;

revoke all on function public.get_maintenance_policy(uuid, uuid) from public, anon;
grant execute on function public.get_maintenance_policy(uuid, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Enhanced detail. The original get/list RPCs remain untouched and compatible.
-- ---------------------------------------------------------------------------

create or replace function public.get_maintenance_request_v2(p_request_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_result jsonb;
  v_request public.maintenance_requests%rowtype;
  v_policy public.maintenance_policies%rowtype;
  v_assessment jsonb;
  v_events jsonb;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  v_result := public.get_maintenance_request(p_request_id);
  if v_result is null then return null; end if;

  select * into v_request from public.maintenance_requests r where r.id = p_request_id;
  v_policy := authz.effective_maintenance_policy(v_request.unit_id, v_request.tenancy_id);
  v_assessment := authz.maintenance_policy_assessment(
    v_policy, v_request.category, v_request.urgency,
    coalesce(v_request.quote_amount, v_request.estimated_amount),
    coalesce(v_request.currency, v_request.approved_currency),
    v_request.quote_status
  );

  select coalesce(jsonb_agg(event_json order by created_at, id), '[]'::jsonb)
  into v_events
  from (
    select e.id, e.action, e.actor_id, coalesce(nullif(pr.display_name, ''), '') as actor_name,
           e.actor_role, e.amount, e.currency, e.note,
           e.from_approval_status, e.to_approval_status,
           e.from_quote_status, e.to_quote_status,
           e.request_version, e.metadata, e.created_at
    from public.maintenance_authorization_events e
    left join public.profiles pr on pr.id = e.actor_id
    where e.request_id = p_request_id
  ) event_json;

  return v_result || jsonb_build_object(
    'estimated_amount', v_request.estimated_amount,
    'currency', v_request.currency,
    'vendor_name', v_request.vendor_name,
    'vendor_contact', v_request.vendor_contact,
    'quote_reference', v_request.quote_reference,
    'quote_amount', v_request.quote_amount,
    'quote_status', v_request.quote_status,
    'approval_status', v_request.approval_status,
    'requires_approval', v_request.requires_approval,
    'requires_quote', v_request.requires_quote,
    'can_self_arrange', v_request.can_self_arrange,
    'workflow_version', v_request.workflow_version,
    'approval_requested_at', v_request.approval_requested_at,
    'last_decision_at', v_request.last_decision_at,
    'approved_amount', v_request.approved_amount,
    'approved_currency', v_request.approved_currency,
    'approved_by', v_request.approved_by,
    'approved_at', v_request.approved_at,
    'policy', case
      when v_policy.id is null then null
      when v_result->>'viewer_role' = 'landlord' then to_jsonb(v_policy)
      else to_jsonb(v_policy) - array['notes', 'created_by', 'updated_by']
    end,
    'policy_assessment', v_assessment,
    'authorization_events', v_events,
    'represents_payment', false
  );
end;
$$;

revoke all on function public.get_maintenance_request_v2(uuid) from public, anon;
grant execute on function public.get_maintenance_request_v2(uuid) to authenticated;

-- The original detail/list functions were re-granted to anon by an earlier
-- local grant state. Reading a maintenance request always requires a user.
revoke all on function public.get_maintenance_request(uuid) from public, anon;
revoke all on function public.list_maintenance_requests(uuid) from public, anon;
grant execute on function public.get_maintenance_request(uuid) to authenticated;
grant execute on function public.list_maintenance_requests(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- New-request entry point. It deliberately delegates the original create,
-- attachment, idempotency and rate-limit flow before adding estimate fields.
-- ---------------------------------------------------------------------------

create or replace function public.submit_maintenance_request_v2(
  p_tenancy_id uuid,
  p_client_request_id uuid,
  p_category text,
  p_description text,
  p_urgency text default 'routine',
  p_access_window text default null,
  p_attachments jsonb default '[]'::jsonb,
  p_estimated_amount numeric default null,
  p_currency text default null,
  p_vendor_name text default null,
  p_vendor_contact text default null,
  p_quote_reference text default null,
  p_quote_amount numeric default null,
  p_quote_status text default null
)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_original jsonb;
  v_request public.maintenance_requests%rowtype;
  v_policy public.maintenance_policies%rowtype;
  v_assessment jsonb;
  v_currency text;
  v_quote_status text;
  v_next text;
  v_new_status text;
  v_duplicate boolean;
  v_version integer;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;

  if p_estimated_amount is not null and (
       p_estimated_amount <= 0 or p_estimated_amount <> round(p_estimated_amount, 2)) then
    raise exception 'estimated amount must have at most two decimals and be greater than zero';
  end if;
  if p_quote_amount is not null and (
       p_quote_amount <= 0 or p_quote_amount <> round(p_quote_amount, 2)) then
    raise exception 'quote amount must have at most two decimals and be greater than zero';
  end if;
  if char_length(coalesce(p_vendor_name, '')) > 160
     or char_length(coalesce(p_vendor_contact, '')) > 200
     or char_length(coalesce(p_quote_reference, '')) > 160 then
    raise exception 'vendor or quote information is too long';
  end if;
  if p_quote_status is not null and p_quote_status not in ('not_requested', 'requested', 'received') then
    raise exception 'invalid initial quote status';
  end if;
  if p_estimated_amount is null and (
       p_quote_amount is not null or p_vendor_name is not null
       or p_vendor_contact is not null or p_quote_reference is not null) then
    raise exception 'estimated amount is required with quote information';
  end if;

  v_original := public.submit_maintenance_request(
    p_tenancy_id, p_client_request_id, p_category, p_description,
    p_urgency, p_access_window, p_attachments
  );
  v_duplicate := coalesce((v_original->>'duplicate')::boolean, false);

  select * into v_request from public.maintenance_requests r
  where r.id = (v_original->>'id')::uuid for update;
  v_policy := authz.effective_maintenance_policy(v_request.unit_id, v_request.tenancy_id);
  v_currency := upper(btrim(coalesce(p_currency, v_request.currency, v_policy.currency, '')));
  if v_currency <> '' and v_currency !~ '^[A-Z]{3}$' then
    raise exception 'invalid maintenance currency';
  end if;
  if p_estimated_amount is not null and v_currency = '' and not v_duplicate then
    raise exception 'currency is required with an estimated amount';
  end if;
  v_quote_status := coalesce(p_quote_status,
    case when p_quote_amount is not null then 'received' else null end,
    v_request.quote_status, 'not_requested');
  if p_quote_amount is not null and v_quote_status = 'not_requested' then
    v_quote_status := 'received';
  end if;

  if v_duplicate then
    if v_request.estimated_amount is distinct from p_estimated_amount
       or (nullif(btrim(coalesce(p_currency, '')), '') is not null
           and v_request.currency is distinct from upper(btrim(p_currency)))
       or v_request.vendor_name is distinct from nullif(btrim(coalesce(p_vendor_name, '')), '')
       or v_request.vendor_contact is distinct from nullif(btrim(coalesce(p_vendor_contact, '')), '')
       or v_request.quote_reference is distinct from nullif(btrim(coalesce(p_quote_reference, '')), '')
       or v_request.quote_amount is distinct from p_quote_amount
       or (p_quote_status is not null and v_request.quote_status <> v_quote_status) then
      raise exception 'idempotency key reused with different estimate or quote content' using errcode = '23505';
    end if;
    return public.get_maintenance_request_v2(v_request.id) || jsonb_build_object('duplicate', true);
  end if;

  v_assessment := authz.maintenance_policy_assessment(
    v_policy, v_request.category, v_request.urgency,
    coalesce(p_quote_amount, p_estimated_amount),
    nullif(v_currency, ''), v_quote_status
  );
  v_next := v_assessment->>'next_action';
  v_new_status := case
    when v_policy.id is null and p_estimated_amount is not null then 'pending_approval'
    when v_policy.id is null then 'not_required'
    when v_next in ('amount_missing', 'quote_required') then 'info_requested'
    when v_next in ('category_not_allowed', 'amount_over_limit', 'currency_mismatch') then 'blocked'
    when v_next = 'landlord_approval_required' then 'pending_approval'
    else 'not_required'
  end;

  update public.maintenance_requests r set
    estimated_amount = p_estimated_amount,
    currency = nullif(v_currency, ''),
    vendor_name = nullif(btrim(coalesce(p_vendor_name, '')), ''),
    vendor_contact = nullif(btrim(coalesce(p_vendor_contact, '')), ''),
    quote_reference = nullif(btrim(coalesce(p_quote_reference, '')), ''),
    quote_amount = p_quote_amount,
    quote_status = v_quote_status,
    approval_status = v_new_status,
    requires_approval = (v_policy.id is null and p_estimated_amount is not null)
      or coalesce((v_assessment->'requires_landlord_approval')::boolean, false)
      or v_next in ('category_not_allowed', 'amount_over_limit', 'currency_mismatch'),
    requires_quote = coalesce((v_assessment->>'quote_required')::boolean, false)
      and not coalesce((v_assessment->>'quote_received')::boolean, false)
      and not coalesce((v_assessment->>'quote_waived')::boolean, false),
    can_self_arrange = coalesce((v_assessment->>'can_tenant_self_approve')::boolean, false),
    approval_requested_at = case when v_new_status = 'not_required' then null else now() end,
    workflow_version = 1,
    last_event_at = now(),
    policy_evaluation = v_assessment
  where r.id = v_request.id
  returning * into v_request;

  if p_estimated_amount is not null then
    insert into public.maintenance_authorization_events (
      request_id, tenancy_id, unit_id, property_id, actor_id, actor_role,
      action, amount, currency, note, from_approval_status, to_approval_status,
      from_quote_status, to_quote_status, request_version, metadata
    ) values (
      v_request.id, v_request.tenancy_id, v_request.unit_id, v_request.property_id,
      auth.uid(), 'tenant', 'requested',
      coalesce(p_quote_amount, p_estimated_amount), nullif(v_currency, ''), '',
      'not_required', v_new_status, 'not_requested', v_quote_status, 1, v_assessment
    );
  end if;

  insert into public.audit_events (
    actor_id, action, entity_type, entity_id, property_id, unit_id, metadata
  ) values (
    auth.uid(), 'maintenance.approval_requested', 'maintenance_request', v_request.id,
    v_request.property_id, v_request.unit_id,
    jsonb_build_object('approval_status', v_new_status, 'quote_status', v_quote_status)
  );

  return public.get_maintenance_request_v2(v_request.id) || jsonb_build_object('duplicate', false);
end;
$$;

revoke all on function public.submit_maintenance_request_v2(
  uuid, uuid, text, text, text, text, jsonb,
  numeric, text, text, text, text, numeric, text
) from public, anon;
grant execute on function public.submit_maintenance_request_v2(
  uuid, uuid, text, text, text, text, jsonb,
  numeric, text, text, text, text, numeric, text
) to authenticated;

-- ---------------------------------------------------------------------------
-- Workflow transitions. Every function locks the request row before checking
-- state, then conditionally checks workflow_version for optimistic callers.
-- ---------------------------------------------------------------------------

-- Relationship validation is performed by each transition after it locks the
-- request row. It never accepts a caller-supplied role, user or tenancy.
create or replace function authz.require_maintenance_workflow_participant(
  p_request_id uuid,
  p_require_landlord boolean default false,
  p_require_tenant boolean default false
)
returns record
language plpgsql volatile security definer set search_path = public as $$
declare
  v_request public.maintenance_requests%rowtype;
  v_context record;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  select * into v_request from public.maintenance_requests r where r.id = p_request_id;
  if v_request.id is null then
    raise exception 'maintenance request not found or access denied' using errcode = '42501';
  end if;
  -- Lock the same tenancy/membership anchors used by revocation. A membership
  -- removal commits before this lookup, or waits for the request transition.
  perform 1 from public.tenancies t where t.id = v_request.tenancy_id for update;
  perform 1 from public.tenant_members tm
  where tm.tenancy_id = v_request.tenancy_id and tm.user_id = auth.uid()
  for update;
  select * into v_context from authz.maintenance_context(v_request.tenancy_id) c;
  if v_context.unit_id is null or not v_context.active then
    raise exception 'active maintenance tenancy required or access revoked' using errcode = '42501';
  end if;
  if p_require_landlord and not v_context.is_owner then
    raise exception 'only the landlord may perform this action' using errcode = '42501';
  end if;
  if p_require_tenant and (v_context.is_owner or v_context.member_id is null) then
    raise exception 'only an active tenant may perform this action' using errcode = '42501';
  end if;
  if not v_context.is_owner and v_context.member_id is null then
    raise exception 'access denied' using errcode = '42501';
  end if;
  return v_context;
end;
$$;

revoke all on function authz.require_maintenance_workflow_participant(uuid, boolean, boolean)
  from public, anon, authenticated;

create or replace function public.request_maintenance_approval(
  p_request_id uuid,
  p_note text default '',
  p_expected_version integer default null
)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_request public.maintenance_requests%rowtype;
  v_context record;
  v_policy public.maintenance_policies%rowtype;
  v_assessment jsonb;
  v_next text;
  v_new_status text;
  v_action text;
  v_amount numeric;
begin
  select * into v_request from public.maintenance_requests r where r.id = p_request_id for update;
  v_context := authz.require_maintenance_workflow_participant(p_request_id);
  if p_expected_version is not null and p_expected_version <> v_request.workflow_version then
    raise exception 'maintenance workflow changed; refresh and retry' using errcode = '40001';
  end if;
  p_note := btrim(coalesce(p_note, ''));
  if char_length(p_note) > 2000 then raise exception 'note is too long'; end if;

  if v_request.approval_status = 'pending_approval'
     and v_request.approval_requested_at is not null then
    return public.get_maintenance_request_v2(p_request_id) || jsonb_build_object('duplicate', true);
  end if;
  if v_request.approval_status = 'revoked' and not v_context.is_owner then
    raise exception 'revoked authorization requires renewed landlord approval' using errcode = '42501';
  end if;
  if v_request.approval_status = 'rejected' and p_note = '' then
    raise exception 'a note is required when resubmitting a rejected request';
  end if;

  v_policy := authz.effective_maintenance_policy(v_request.unit_id, v_request.tenancy_id);
  v_amount := coalesce(v_request.quote_amount, v_request.estimated_amount);
  v_assessment := authz.maintenance_policy_assessment(
    v_policy, v_request.category, v_request.urgency, v_amount,
    coalesce(v_request.currency, v_policy.currency), v_request.quote_status
  );
  v_next := v_assessment->>'next_action';

  if not v_policy.id is null and v_next in ('category_not_allowed', 'amount_over_limit', 'currency_mismatch') then
    raise exception 'maintenance request cannot be approved under the current policy: %', v_next;
  end if;

  if v_next in ('amount_missing', 'quote_required') then
    v_new_status := 'info_requested';
    v_action := case when v_next = 'quote_required' then 'quote_requested' else 'info_requested' end;
  elsif v_next = 'policy_required' then
    raise exception 'a maintenance policy is required before requesting approval';
  else
    v_new_status := 'pending_approval';
    v_action := 'requested';
  end if;

  insert into public.maintenance_authorization_events (
    request_id, tenancy_id, unit_id, property_id, actor_id, actor_role,
    action, amount, currency, note, from_approval_status, to_approval_status,
    from_quote_status, to_quote_status, request_version, metadata
  ) values (
    v_request.id, v_request.tenancy_id, v_request.unit_id, v_request.property_id,
    auth.uid(), case when v_context.is_owner then 'landlord' else 'tenant' end,
    v_action, v_amount, v_request.currency, p_note,
    v_request.approval_status, v_new_status, v_request.quote_status, v_request.quote_status,
    v_request.workflow_version + 1, v_assessment
  );

  update public.maintenance_requests r set
    approval_status = v_new_status,
    approval_requested_at = now(),
    last_decision_at = now(),
    workflow_version = r.workflow_version + 1,
    policy_evaluation = v_assessment,
    requires_quote = v_next = 'quote_required',
    last_event_at = now()
  where r.id = v_request.id
  returning * into v_request;

  perform public.audit_maintenance_workflow(
    v_request, 'maintenance.approval_requested', v_new_status, v_amount
  );
  return public.get_maintenance_request_v2(p_request_id) || jsonb_build_object('duplicate', false);
end;
$$;

create or replace function public.approve_maintenance_request(
  p_request_id uuid,
  p_amount numeric default null,
  p_currency text default null,
  p_note text default '',
  p_expected_version integer default null
)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_request public.maintenance_requests%rowtype;
  v_context record;
  v_policy public.maintenance_policies%rowtype;
  v_assessment jsonb;
  v_amount numeric(14,2);
  v_currency text;
  v_action text;
  v_next text;
  v_requested_amount numeric(14,2);
begin
  select * into v_request from public.maintenance_requests r where r.id = p_request_id for update;
  v_context := authz.require_maintenance_workflow_participant(p_request_id);
  if p_expected_version is not null and p_expected_version <> v_request.workflow_version then
    raise exception 'maintenance workflow changed; refresh and retry' using errcode = '40001';
  end if;
  p_note := btrim(coalesce(p_note, ''));
  if char_length(p_note) > 2000 then raise exception 'approval note is too long'; end if;

  if v_request.approval_status = 'approved' then
    if (p_amount is null or round(p_amount, 2) = v_request.approved_amount)
       and (p_currency is null or upper(p_currency) = v_request.approved_currency) then
      return public.get_maintenance_request_v2(p_request_id) || jsonb_build_object('duplicate', true);
    end if;
    raise exception 'request is already approved with a different amount or currency' using errcode = '23505';
  end if;
  if v_request.approval_status = 'revoked' and not v_context.is_owner then
    raise exception 'revoked authorization requires renewed landlord approval' using errcode = '42501';
  end if;
  if v_request.approval_status = 'rejected' then
    raise exception 'rejected request must be resubmitted before approval';
  end if;

  v_policy := authz.effective_maintenance_policy(v_request.unit_id, v_request.tenancy_id);
  if v_policy.id is null then
    raise exception 'a maintenance policy is required before approval';
  end if;

  v_currency := upper(btrim(coalesce(v_request.currency, v_policy.currency)));
  if nullif(btrim(coalesce(p_currency, '')), '') is not null
     and upper(btrim(p_currency)) <> v_currency then
    raise exception 'approval currency does not match the request currency' using errcode = '42501';
  end if;
  if v_request.currency is not null and v_request.currency <> v_policy.currency then
    raise exception 'approval blocked by current policy: currency_mismatch' using errcode = '42501';
  end if;
  v_requested_amount := coalesce(v_request.quote_amount, v_request.estimated_amount);
  v_amount := round(coalesce(p_amount, v_requested_amount), 2);
  if v_amount is null or v_amount <= 0 or v_amount <> coalesce(p_amount, v_amount) then
    raise exception 'a positive authorization amount with at most two decimals is required';
  end if;
  if v_requested_amount is not null and v_amount > v_requested_amount then
    raise exception 'authorization amount cannot exceed the latest estimate or quote; submit an updated quote first';
  end if;

  -- Policy gates describe the latest submitted estimate/quote, not a smaller
  -- authorization amount chosen by the approver. Otherwise a large request
  -- could bypass quote/hard-limit checks by approving a nominal partial amount.
  -- The actual authorized amount above is still capped by that requested total.
  v_assessment := authz.maintenance_policy_assessment(
    v_policy, v_request.category, v_request.urgency,
    v_requested_amount, v_currency, v_request.quote_status
  );
  v_next := v_assessment->>'next_action';

  if v_next in ('amount_missing', 'currency_mismatch', 'category_not_allowed', 'amount_over_limit', 'quote_required') then
    raise exception 'approval blocked by current policy: %', v_next using errcode = '42501';
  end if;

  if v_context.is_owner then
    v_action := 'approved';
  else
    v_action := 'self_approved';
    if not coalesce((v_assessment->>'can_tenant_self_approve')::boolean, false) then
      raise exception 'tenant cannot self-approve this amount or category; landlord approval required' using errcode = '42501';
    end if;
  end if;

  insert into public.maintenance_authorization_events (
    request_id, tenancy_id, unit_id, property_id, actor_id, actor_role,
    action, amount, currency, note, from_approval_status, to_approval_status,
    from_quote_status, to_quote_status, request_version, metadata
  ) values (
    v_request.id, v_request.tenancy_id, v_request.unit_id, v_request.property_id,
    auth.uid(), case when v_context.is_owner then 'landlord' else 'tenant' end,
    v_action, v_amount, v_currency, p_note,
    v_request.approval_status, 'approved', v_request.quote_status, v_request.quote_status,
    v_request.workflow_version + 1, v_assessment
  );

  update public.maintenance_requests r set
    approval_status = 'approved',
    approved_amount = v_amount,
    approved_currency = v_currency,
    approved_by = auth.uid(),
    approved_at = now(),
    last_decision_at = now(),
    workflow_version = r.workflow_version + 1,
    currency = coalesce(r.currency, v_currency),
    policy_evaluation = v_assessment,
    requires_approval = false,
    requires_quote = false,
    can_self_arrange = false,
    last_event_at = now()
  where r.id = v_request.id
  returning * into v_request;

  perform public.audit_maintenance_workflow(
    v_request,
    case when v_action = 'approved' then 'maintenance.approved' else 'maintenance.self_approved' end,
    'approved', v_amount
  );
  return public.get_maintenance_request_v2(p_request_id) || jsonb_build_object('duplicate', false);
end;
$$;

create or replace function public.reject_maintenance_request(
  p_request_id uuid,
  p_note text,
  p_expected_version integer default null
)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_request public.maintenance_requests%rowtype;
  v_context record;
  v_amount numeric;
  v_currency text;
begin
  select * into v_request from public.maintenance_requests r where r.id = p_request_id for update;
  v_context := authz.require_maintenance_workflow_participant(p_request_id, true);
  if p_expected_version is not null and p_expected_version <> v_request.workflow_version then
    raise exception 'maintenance workflow changed; refresh and retry' using errcode = '40001';
  end if;
  p_note := btrim(coalesce(p_note, ''));
  if char_length(p_note) < 3 or char_length(p_note) > 2000 then
    raise exception 'a rejection reason between 3 and 2000 characters is required';
  end if;
  if v_request.approval_status = 'rejected' then
    return public.get_maintenance_request_v2(p_request_id) || jsonb_build_object('duplicate', true);
  end if;
  if v_request.approval_status in ('approved', 'revoked') then
    raise exception 'use revoke for an approved authorization';
  end if;

  v_amount := coalesce(v_request.quote_amount, v_request.estimated_amount);
  v_currency := v_request.currency;
  insert into public.maintenance_authorization_events (
    request_id, tenancy_id, unit_id, property_id, actor_id, actor_role,
    action, amount, currency, note, from_approval_status, to_approval_status,
    from_quote_status, to_quote_status, request_version
  ) values (
    v_request.id, v_request.tenancy_id, v_request.unit_id, v_request.property_id,
    auth.uid(), 'landlord', 'rejected', v_amount, v_currency, p_note,
    v_request.approval_status, 'rejected', v_request.quote_status, v_request.quote_status,
    v_request.workflow_version + 1
  );

  update public.maintenance_requests r set
    approval_status = 'rejected', last_decision_at = now(),
    workflow_version = r.workflow_version + 1, last_event_at = now()
  where r.id = v_request.id returning * into v_request;
  perform public.audit_maintenance_workflow(v_request, 'maintenance.rejected', 'rejected', v_amount);
  return public.get_maintenance_request_v2(p_request_id) || jsonb_build_object('duplicate', false);
end;
$$;

create or replace function public.revoke_maintenance_approval(
  p_request_id uuid,
  p_note text,
  p_expected_version integer default null
)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_request public.maintenance_requests%rowtype;
  v_context record;
begin
  select * into v_request from public.maintenance_requests r where r.id = p_request_id for update;
  v_context := authz.require_maintenance_workflow_participant(p_request_id, true);
  if p_expected_version is not null and p_expected_version <> v_request.workflow_version then
    raise exception 'maintenance workflow changed; refresh and retry' using errcode = '40001';
  end if;
  p_note := btrim(coalesce(p_note, ''));
  if char_length(p_note) < 3 or char_length(p_note) > 2000 then
    raise exception 'a revocation reason between 3 and 2000 characters is required';
  end if;
  if v_request.approval_status = 'revoked' then
    return public.get_maintenance_request_v2(p_request_id) || jsonb_build_object('duplicate', true);
  end if;
  if v_request.approval_status <> 'approved' then
    raise exception 'only an approved request can be revoked';
  end if;

  insert into public.maintenance_authorization_events (
    request_id, tenancy_id, unit_id, property_id, actor_id, actor_role,
    action, amount, currency, note, from_approval_status, to_approval_status,
    from_quote_status, to_quote_status, request_version
  ) values (
    v_request.id, v_request.tenancy_id, v_request.unit_id, v_request.property_id,
    auth.uid(), 'landlord', 'revoked', v_request.approved_amount, v_request.approved_currency,
    p_note, 'approved', 'revoked', v_request.quote_status, v_request.quote_status,
    v_request.workflow_version + 1
  );

  update public.maintenance_requests r set
    approval_status = 'revoked', last_decision_at = now(),
    workflow_version = r.workflow_version + 1,
    requires_approval = true,
    can_self_arrange = false, last_event_at = now()
  where r.id = v_request.id returning * into v_request;
  perform public.audit_maintenance_workflow(
    v_request, 'maintenance.approval_revoked', 'revoked', v_request.approved_amount
  );
  return public.get_maintenance_request_v2(p_request_id) || jsonb_build_object('duplicate', false);
end;
$$;

-- Shared minimal audit writer. Amounts are retained in the immutable workflow
-- ledger, while the general audit log only records a coarse currency bucket.
create or replace function public.audit_maintenance_workflow(
  p_request public.maintenance_requests,
  p_action text,
  p_status text,
  p_amount numeric
)
returns void
language plpgsql security definer set search_path = public as $$
begin
  insert into public.audit_events (
    actor_id, action, entity_type, entity_id, property_id, unit_id, metadata
  ) values (
    auth.uid(), p_action, 'maintenance_request', p_request.id,
    p_request.property_id, p_request.unit_id,
    jsonb_strip_nulls(jsonb_build_object(
      'tenancy_id', p_request.tenancy_id,
      'approval_status', p_status,
      'currency', p_request.currency
    ))
  );
end;
$$;

revoke all on function public.audit_maintenance_workflow(
  public.maintenance_requests, text, text, numeric
) from public, anon, authenticated;

-- The audit helper is referenced by functions created above. PostgreSQL only
-- resolves the call at execution time, so the later CREATE is safe.

create or replace function public.request_maintenance_info(
  p_request_id uuid,
  p_note text,
  p_expected_version integer default null,
  p_request_type text default 'info'
)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_request public.maintenance_requests%rowtype;
  v_context record;
  v_action text;
  v_quote_status text;
  v_amount numeric;
begin
  -- Lock the request before relationship/state checks so revocation and a
  -- concurrent decision cannot interleave with this transition.
  select * into v_request from public.maintenance_requests r where r.id = p_request_id for update;
  v_context := authz.require_maintenance_workflow_participant(p_request_id, true);
  if p_request_type not in ('info', 'quote') then
    raise exception 'invalid information request type';
  end if;
  p_note := btrim(coalesce(p_note, ''));
  if char_length(p_note) < 3 or char_length(p_note) > 2000 then
    raise exception 'a request note between 3 and 2000 characters is required';
  end if;
  if p_expected_version is not null and p_expected_version <> v_request.workflow_version then
    raise exception 'maintenance workflow changed; refresh and retry' using errcode = '40001';
  end if;
  if v_request.approval_status in ('approved', 'revoked') then
    raise exception 'approved or revoked authorization cannot be sent back for information';
  end if;
  if v_request.approval_status = 'info_requested'
     and (p_request_type = 'info' or v_request.quote_status = 'requested') then
    return public.get_maintenance_request_v2(p_request_id) || jsonb_build_object('duplicate', true);
  end if;

  v_action := case when p_request_type = 'quote' then 'quote_requested' else 'info_requested' end;
  v_quote_status := case when p_request_type = 'quote' then 'requested' else v_request.quote_status end;
  v_amount := coalesce(v_request.quote_amount, v_request.estimated_amount);

  insert into public.maintenance_authorization_events (
    request_id, tenancy_id, unit_id, property_id, actor_id, actor_role,
    action, amount, currency, note, from_approval_status, to_approval_status,
    from_quote_status, to_quote_status, request_version
  ) values (
    v_request.id, v_request.tenancy_id, v_request.unit_id, v_request.property_id,
    auth.uid(), 'landlord', v_action, v_amount, v_request.currency, p_note,
    v_request.approval_status, 'info_requested', v_request.quote_status, v_quote_status,
    v_request.workflow_version + 1
  );

  update public.maintenance_requests r set
    approval_status = 'info_requested',
    quote_status = v_quote_status,
    approval_requested_at = now(),
    workflow_version = r.workflow_version + 1,
    last_event_at = now()
  where r.id = v_request.id returning * into v_request;
  return public.get_maintenance_request_v2(p_request_id) || jsonb_build_object('duplicate', false);
end;
$$;

create or replace function public.request_maintenance_quote(
  p_request_id uuid,
  p_note text default '',
  p_expected_version integer default null
)
returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  return public.request_maintenance_info(p_request_id, p_note, p_expected_version, 'quote');
end;
$$;

create or replace function public.respond_maintenance_info(
  p_request_id uuid,
  p_note text,
  p_expected_version integer default null
)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_request public.maintenance_requests%rowtype;
  v_context record;
  v_policy public.maintenance_policies%rowtype;
  v_assessment jsonb;
  v_next text;
  v_new_status text;
begin
  select * into v_request from public.maintenance_requests r where r.id = p_request_id for update;
  v_context := authz.require_maintenance_workflow_participant(p_request_id, false, true);
  p_note := btrim(coalesce(p_note, ''));
  if char_length(p_note) < 1 or char_length(p_note) > 2000 then
    raise exception 'response note is required and must not exceed 2000 characters';
  end if;
  if p_expected_version is not null and p_expected_version <> v_request.workflow_version then
    raise exception 'maintenance workflow changed; refresh and retry' using errcode = '40001';
  end if;
  if v_request.approval_status = 'approved' then
    raise exception 'approved request cannot be reopened for information';
  end if;

  v_policy := authz.effective_maintenance_policy(v_request.unit_id, v_request.tenancy_id);
  v_assessment := authz.maintenance_policy_assessment(
    v_policy, v_request.category, v_request.urgency,
    coalesce(v_request.quote_amount, v_request.estimated_amount),
    coalesce(v_request.currency, v_policy.currency), v_request.quote_status
  );
  v_next := v_assessment->>'next_action';
  v_new_status := case
    when v_next in ('amount_missing', 'quote_required') then 'info_requested'
    when v_next in ('category_not_allowed', 'amount_over_limit', 'currency_mismatch') then 'blocked'
    when v_next = 'landlord_approval_required' then 'pending_approval'
    when v_next = 'self_arrange_allowed' then 'not_required'
    else v_request.approval_status
  end;

  insert into public.maintenance_authorization_events (
    request_id, tenancy_id, unit_id, property_id, actor_id, actor_role,
    action, amount, currency, note, from_approval_status, to_approval_status,
    from_quote_status, to_quote_status, request_version, metadata
  ) values (
    v_request.id, v_request.tenancy_id, v_request.unit_id, v_request.property_id,
    auth.uid(), 'tenant', 'info_received',
    coalesce(v_request.quote_amount, v_request.estimated_amount), v_request.currency,
    p_note, v_request.approval_status, v_new_status,
    v_request.quote_status, v_request.quote_status,
    v_request.workflow_version + 1, v_assessment
  );

  update public.maintenance_requests r set
    approval_status = v_new_status, workflow_version = r.workflow_version + 1,
    policy_evaluation = v_assessment, last_event_at = now()
  where r.id = v_request.id returning * into v_request;
  return public.get_maintenance_request_v2(p_request_id) || jsonb_build_object('duplicate', false);
end;
$$;

create or replace function public.update_maintenance_quote(
  p_request_id uuid,
  p_quote_amount numeric,
  p_currency text default null,
  p_vendor_name text default null,
  p_vendor_contact text default null,
  p_quote_reference text default null,
  p_note text default '',
  p_expected_version integer default null
)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_request public.maintenance_requests%rowtype;
  v_context record;
  v_policy public.maintenance_policies%rowtype;
  v_assessment jsonb;
  v_currency text;
  v_next text;
  v_new_status text;
  v_quote_required boolean;
  v_quote_waived boolean;
begin
  -- Serialize with approval/revocation before validating caller-supplied data.
  select * into v_request from public.maintenance_requests r where r.id = p_request_id for update;
  v_context := authz.require_maintenance_workflow_participant(p_request_id);
  if p_quote_amount is null or p_quote_amount <= 0
     or p_quote_amount <> round(p_quote_amount, 2) then
    raise exception 'quote amount must be positive with at most two decimals';
  end if;
  if char_length(coalesce(p_vendor_name, '')) > 160
     or char_length(coalesce(p_vendor_contact, '')) > 200
     or char_length(coalesce(p_quote_reference, '')) > 160
     or char_length(coalesce(p_note, '')) > 2000 then
    raise exception 'quote text is too long';
  end if;
  if p_expected_version is not null and p_expected_version <> v_request.workflow_version then
    raise exception 'maintenance workflow changed; refresh and retry' using errcode = '40001';
  end if;
  if v_request.approval_status = 'approved' then
    raise exception 'approved request quote is locked';
  end if;
  if v_request.quote_status = 'accepted' then
    raise exception 'accepted quote is locked; reject it before requesting a replacement';
  end if;
  if v_request.approval_status = 'revoked' and not v_context.is_owner then
    raise exception 'revoked authorization must be reviewed by the landlord before resubmission' using errcode = '42501';
  end if;

  v_policy := authz.effective_maintenance_policy(v_request.unit_id, v_request.tenancy_id);
  v_currency := upper(btrim(coalesce(p_currency, v_request.currency, v_policy.currency, '')));
  if v_currency !~ '^[A-Z]{3}$' then raise exception 'invalid quote currency'; end if;
  v_assessment := authz.maintenance_policy_assessment(
    v_policy, v_request.category, v_request.urgency,
    p_quote_amount, v_currency, 'received'
  );
  v_next := v_assessment->>'next_action';
  v_new_status := case
    when v_next in ('amount_missing', 'quote_required') then 'info_requested'
    when v_next in ('category_not_allowed', 'amount_over_limit', 'currency_mismatch') then 'blocked'
    when v_next = 'landlord_approval_required' then 'pending_approval'
    when v_next = 'self_arrange_allowed' then 'not_required'
    else 'pending_approval'
  end;
  v_quote_required := coalesce((v_assessment->>'quote_required')::boolean, false);
  v_quote_waived := coalesce((v_assessment->>'quote_waived')::boolean, false);

  insert into public.maintenance_authorization_events (
    request_id, tenancy_id, unit_id, property_id, actor_id, actor_role,
    action, amount, currency, note, from_approval_status, to_approval_status,
    from_quote_status, to_quote_status, request_version, metadata
  ) values (
    v_request.id, v_request.tenancy_id, v_request.unit_id, v_request.property_id,
    auth.uid(), case when v_context.is_owner then 'landlord' else 'tenant' end,
    'quote_received', p_quote_amount, v_currency, btrim(coalesce(p_note, '')),
    v_request.approval_status, v_new_status, v_request.quote_status, 'received',
    v_request.workflow_version + 1, v_assessment
  );

  update public.maintenance_requests r set
    quote_amount = p_quote_amount,
    currency = v_currency,
    quote_status = 'received',
    vendor_name = coalesce(nullif(btrim(coalesce(p_vendor_name, '')), ''), r.vendor_name),
    vendor_contact = coalesce(nullif(btrim(coalesce(p_vendor_contact, '')), ''), r.vendor_contact),
    quote_reference = coalesce(nullif(btrim(coalesce(p_quote_reference, '')), ''), r.quote_reference),
    approval_status = v_new_status,
    requires_approval = v_new_status in ('pending_approval', 'blocked'),
    requires_quote = v_quote_required
      and not coalesce((v_assessment->>'quote_received')::boolean, false)
      and not v_quote_waived,
    can_self_arrange = coalesce((v_assessment->>'can_tenant_self_approve')::boolean, false),
    workflow_version = r.workflow_version + 1,
    policy_evaluation = v_assessment,
    last_event_at = now()
  where r.id = v_request.id returning * into v_request;
  return public.get_maintenance_request_v2(p_request_id) || jsonb_build_object('duplicate', false);
end;
$$;

create or replace function public.decide_maintenance_quote(
  p_request_id uuid,
  p_decision text,
  p_note text default '',
  p_expected_version integer default null
)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_request public.maintenance_requests%rowtype;
  v_context record;
  v_new_quote_status text;
  v_new_approval_status text;
  v_action text;
  v_policy public.maintenance_policies%rowtype;
  v_assessment jsonb;
  v_next text;
begin
  -- Take the same request lock as every other decision before authorization
  -- and input validation, preventing a stale quote decision after approval.
  select * into v_request from public.maintenance_requests r where r.id = p_request_id for update;
  v_context := authz.require_maintenance_workflow_participant(p_request_id, true);
  if p_decision not in ('accepted', 'rejected') then
    raise exception 'quote decision must be accepted or rejected';
  end if;
  p_note := btrim(coalesce(p_note, ''));
  if char_length(p_note) > 2000
     or (p_decision = 'rejected' and char_length(p_note) < 3) then
    raise exception 'rejection reason is required; note is too long';
  end if;
  if p_expected_version is not null and p_expected_version <> v_request.workflow_version then
    raise exception 'maintenance workflow changed; refresh and retry' using errcode = '40001';
  end if;
  v_new_quote_status := case when p_decision = 'accepted' then 'accepted' else 'rejected' end;
  if v_request.quote_status = v_new_quote_status then
    return public.get_maintenance_request_v2(p_request_id) || jsonb_build_object('duplicate', true);
  end if;
  if v_request.quote_status <> 'received' then
    raise exception 'a received quote is required before this decision';
  end if;
  if v_request.approval_status = 'approved' then
    raise exception 'quote decision is locked after approval';
  end if;

  v_policy := authz.effective_maintenance_policy(v_request.unit_id, v_request.tenancy_id);
  v_assessment := authz.maintenance_policy_assessment(
    v_policy, v_request.category, v_request.urgency,
    coalesce(v_request.quote_amount, v_request.estimated_amount),
    coalesce(v_request.currency, v_policy.currency), v_new_quote_status
  );
  v_next := v_assessment->>'next_action';
  if p_decision = 'rejected' then
    v_new_approval_status := case
      when v_next in ('category_not_allowed', 'amount_over_limit', 'currency_mismatch') then 'blocked'
      else 'info_requested'
    end;
  else
    v_new_approval_status := v_request.approval_status;
  end if;
  v_action := case when p_decision = 'accepted' then 'quote_accepted' else 'quote_rejected' end;

  insert into public.maintenance_authorization_events (
    request_id, tenancy_id, unit_id, property_id, actor_id, actor_role,
    action, amount, currency, note, from_approval_status, to_approval_status,
    from_quote_status, to_quote_status, request_version, metadata
  ) values (
    v_request.id, v_request.tenancy_id, v_request.unit_id, v_request.property_id,
    auth.uid(), 'landlord', v_action, v_request.quote_amount, v_request.currency,
    p_note, v_request.approval_status, v_new_approval_status,
    'received', v_new_quote_status, v_request.workflow_version + 1, v_assessment
  );

  update public.maintenance_requests r set
    quote_status = v_new_quote_status,
    approval_status = v_new_approval_status,
    requires_approval = v_new_approval_status in ('pending_approval', 'blocked'),
    requires_quote = coalesce((v_assessment->>'quote_required')::boolean, false)
      and not coalesce((v_assessment->>'quote_received')::boolean, false)
      and not coalesce((v_assessment->>'quote_waived')::boolean, false),
    can_self_arrange = coalesce((v_assessment->>'can_tenant_self_approve')::boolean, false),
    policy_evaluation = v_assessment,
    workflow_version = r.workflow_version + 1,
    last_decision_at = now(), last_event_at = now()
  where r.id = v_request.id returning * into v_request;
  return public.get_maintenance_request_v2(p_request_id) || jsonb_build_object('duplicate', false);
end;
$$;

-- Grants for all workflow RPCs.
revoke all on function authz.require_maintenance_workflow_participant(uuid, boolean, boolean)
  from public, anon, authenticated;

do $$
declare
  v_function text;
begin
  foreach v_function in array array[
    'public.request_maintenance_approval(uuid,text,integer)',
    'public.approve_maintenance_request(uuid,numeric,text,text,integer)',
    'public.reject_maintenance_request(uuid,text,integer)',
    'public.revoke_maintenance_approval(uuid,text,integer)',
    'public.request_maintenance_info(uuid,text,integer,text)',
    'public.request_maintenance_quote(uuid,text,integer)',
    'public.respond_maintenance_info(uuid,text,integer)',
    'public.update_maintenance_quote(uuid,numeric,text,text,text,text,text,integer)',
    'public.decide_maintenance_quote(uuid,text,text,integer)'
  ] loop
    execute format('revoke all on function %s from public, anon', v_function);
    execute format('grant execute on function %s to authenticated', v_function);
  end loop;
end
$$;

-- ---------------------------------------------------------------------------
-- House-rule RPCs.
-- ---------------------------------------------------------------------------

create or replace function public.publish_house_rules(
  p_unit_id uuid,
  p_title text,
  p_body text,
  p_change_summary text default ''
)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_unit public.units%rowtype;
  v_rule public.house_rule_versions%rowtype;
  v_previous public.house_rule_versions%rowtype;
  v_version integer;
  v_revision boolean;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  select * into v_unit from public.units u where u.id = p_unit_id for update;
  if v_unit.id is null or not authz.can_manage_unit(v_unit.id) then
    raise exception 'unit not found or access denied' using errcode = '42501';
  end if;
  p_title := btrim(coalesce(p_title, ''));
  p_body := btrim(coalesce(p_body, ''));
  p_change_summary := btrim(coalesce(p_change_summary, ''));
  if char_length(p_title) not between 1 and 160 then raise exception 'invalid rule title'; end if;
  if char_length(p_body) not between 1 and 50000 then raise exception 'invalid rule body'; end if;
  if char_length(p_change_summary) > 1000 then raise exception 'change summary is too long'; end if;

  select * into v_previous from public.house_rule_versions r
  where r.unit_id = p_unit_id order by r.version desc limit 1;
  v_version := coalesce(v_previous.version, 0) + 1;
  v_revision := v_previous.id is not null;

  insert into public.house_rule_versions (
    property_id, unit_id, version, title, body, change_summary,
    published_by, published_at, effective_at, supersedes_version_id
  ) values (
    v_unit.property_id, v_unit.id, v_version, p_title, p_body, p_change_summary,
    auth.uid(), now(), now(), v_previous.id
  ) returning * into v_rule;

  insert into public.audit_events (
    actor_id, action, entity_type, entity_id, property_id, unit_id, metadata
  ) values (
    auth.uid(),
    case when v_revision then 'house_rules.revised' else 'house_rules.published' end,
    'house_rule_version', v_rule.id, v_rule.property_id, v_rule.unit_id,
    jsonb_build_object('rule_version_id', v_rule.id, 'version', v_rule.version)
  );

  return jsonb_build_object(
    'id', v_rule.id, 'unit_id', v_rule.unit_id, 'version', v_rule.version,
    'title', v_rule.title, 'effective_at', v_rule.effective_at,
    'supersedes_version_id', v_rule.supersedes_version_id,
    'revision', v_revision, 'duplicate', false
  );
end;
$$;

revoke all on function public.publish_house_rules(uuid, text, text, text) from public, anon;
grant execute on function public.publish_house_rules(uuid, text, text, text) to authenticated;

create or replace function public.confirm_house_rules(
  p_rule_version_id uuid,
  p_tenancy_id uuid
)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_rule public.house_rule_versions%rowtype;
  v_current public.house_rule_versions%rowtype;
  v_context record;
  v_confirmation public.house_rule_confirmations%rowtype;
  v_existing public.house_rule_confirmations%rowtype;
  v_duplicate boolean := false;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  select * into v_rule from public.house_rule_versions r where r.id = p_rule_version_id;
  if v_rule.id is null then
    raise exception 'house-rule version not found or access denied' using errcode = '42501';
  end if;
  select * into v_context from authz.maintenance_context(p_tenancy_id) c;
  if v_context.unit_id is null or v_context.unit_id <> v_rule.unit_id
     or v_context.is_owner or not v_context.active or v_context.member_id is null then
    raise exception 'active tenant tenancy required or access denied' using errcode = '42501';
  end if;

  -- Serialize confirmation against publication of a newer revision.
  perform 1 from public.units u where u.id = v_rule.unit_id for update;
  select * into v_current from public.house_rule_versions r
  where r.unit_id = v_rule.unit_id order by r.version desc limit 1;
  if v_current.id <> v_rule.id then
    raise exception 'a newer house-rule version requires confirmation' using errcode = '40001';
  end if;

  select * into v_existing from public.house_rule_confirmations c
  where c.rule_version_id = p_rule_version_id and c.tenancy_id = p_tenancy_id
    and c.user_id = auth.uid();
  if v_existing.id is not null then
    return jsonb_build_object(
      'confirmation_id', v_existing.id, 'rule_version_id', p_rule_version_id,
      'tenancy_id', p_tenancy_id, 'confirmed_at', v_existing.confirmed_at,
      'duplicate', true, 'current_version', v_current.version
    );
  end if;

  insert into public.house_rule_confirmations (
    rule_version_id, property_id, unit_id, tenancy_id, user_id
  ) values (
    v_rule.id, v_rule.property_id, v_rule.unit_id, p_tenancy_id, auth.uid()
  )
  on conflict (rule_version_id, tenancy_id, user_id) do nothing
  returning * into v_confirmation;

  if v_confirmation.id is null then
    select * into v_confirmation from public.house_rule_confirmations c
    where c.rule_version_id = p_rule_version_id and c.tenancy_id = p_tenancy_id
      and c.user_id = auth.uid();
    v_duplicate := true;
  else
    insert into public.audit_events (
      actor_id, action, entity_type, entity_id, property_id, unit_id, metadata
    ) values (
      auth.uid(), 'house_rules.confirmed', 'house_rule_version', v_rule.id,
      v_rule.property_id, v_rule.unit_id,
      jsonb_build_object('rule_version_id', v_rule.id, 'version', v_rule.version,
                         'tenancy_id', p_tenancy_id)
    );
  end if;

  return jsonb_build_object(
    'confirmation_id', v_confirmation.id, 'rule_version_id', p_rule_version_id,
    'tenancy_id', p_tenancy_id, 'confirmed_at', v_confirmation.confirmed_at,
    'duplicate', v_duplicate, 'current_version', v_current.version
  );
end;
$$;

revoke all on function public.confirm_house_rules(uuid, uuid) from public, anon;
grant execute on function public.confirm_house_rules(uuid, uuid) to authenticated;

create or replace function public.get_house_rules(
  p_unit_id uuid,
  p_tenancy_id uuid default null
)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_context record;
  v_is_owner boolean := false;
  v_rule public.house_rule_versions%rowtype;
  v_versions jsonb;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;

  if p_tenancy_id is not null then
    select * into v_context from authz.maintenance_context(p_tenancy_id) c;
    if v_context.unit_id is null or v_context.unit_id <> p_unit_id
       or (not v_context.is_owner and (not v_context.active or v_context.member_id is null)) then
      return null;
    end if;
    v_is_owner := v_context.is_owner;
  else
    v_is_owner := authz.can_manage_unit(p_unit_id);
    if not v_is_owner and not authz.is_active_tenant_for_unit(p_unit_id) then
      return null;
    end if;
    if not v_is_owner then
      select tm.tenancy_id into p_tenancy_id from public.tenant_members tm
      join public.tenancies t on t.id = tm.tenancy_id
      where tm.user_id = auth.uid() and tm.status = 'active' and t.status = 'active'
        and t.unit_id = p_unit_id
      order by t.created_at desc limit 1;
    end if;
  end if;

  select * into v_rule from public.house_rule_versions r
  where r.unit_id = p_unit_id order by r.version desc limit 1;

  select coalesce(jsonb_agg(version_json order by version desc), '[]'::jsonb)
  into v_versions
  from (
    select r.id, r.version, r.title, r.body, r.change_summary,
           r.published_by, r.published_at, r.effective_at, r.supersedes_version_id,
           c.id as confirmation_id, c.confirmed_at,
           case when p_tenancy_id is null then false else c.id is not null end as confirmed,
           case when v_is_owner then (
             select count(*)::integer from public.house_rule_confirmations x
             where x.rule_version_id = r.id
           ) else null end as confirmation_count
    from public.house_rule_versions r
    left join public.house_rule_confirmations c
      on c.rule_version_id = r.id and c.user_id = auth.uid()
      and (p_tenancy_id is null or c.tenancy_id = p_tenancy_id)
    where r.unit_id = p_unit_id
  ) version_json;

  return jsonb_build_object(
    'unit_id', p_unit_id,
    'tenancy_id', p_tenancy_id,
    'viewer_role', case when v_is_owner then 'landlord' else 'tenant' end,
    'current_version', v_rule.version,
    'current_rule_id', v_rule.id,
    'needs_reconfirmation', not v_is_owner and v_rule.id is not null and not exists (
      select 1 from public.house_rule_confirmations c
      where c.rule_version_id = v_rule.id and c.tenancy_id = p_tenancy_id
        and c.user_id = auth.uid()
    ),
    'versions', v_versions,
    'record_kind', 'house_rules_collaboration_history',
    'is_legal_contract', false
  );
end;
$$;

revoke all on function public.get_house_rules(uuid, uuid) from public, anon;
grant execute on function public.get_house_rules(uuid, uuid) to authenticated;

notify pgrst, 'reload schema';
