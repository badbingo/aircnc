#!/usr/bin/env node
// Transactional local PostgreSQL checks for Task 6 maintenance approvals and
// house-rule versions. Every synthetic row is rolled back. No existing business
// rows are read or printed: all object ids below are randomly generated.
import { spawnSync } from 'node:child_process';

const sql = String.raw`
begin;

create table pg_temp.test_state (checks integer not null default 0);
insert into pg_temp.test_state default values;
create table pg_temp.fixtures (key text primary key, id uuid not null);
grant select on pg_temp.fixtures to authenticated;
grant select, update on pg_temp.test_state to authenticated;

create or replace function pg_temp.fid(p_key text)
returns uuid language sql stable as $$
  select id from pg_temp.fixtures where key = p_key;
$$;

create or replace function pg_temp.expect_true(p_ok boolean, p_message text)
returns void language plpgsql as $$
begin
  if not coalesce(p_ok, false) then
    raise exception 'ASSERT FAILED: %', p_message;
  end if;
end;
$$;

create or replace function pg_temp.expect_error(
  p_sql text,
  p_state text,
  p_message_fragment text default null
)
returns void language plpgsql as $$
begin
  begin
    execute p_sql;
  exception when others then
    if sqlstate <> p_state then
      raise exception 'ASSERT FAILED: expected SQLSTATE %, got %: % (statement: %)',
        p_state, sqlstate, sqlerrm, p_sql;
    end if;
    if p_message_fragment is not null and position(p_message_fragment in sqlerrm) = 0 then
      raise exception 'ASSERT FAILED: expected error containing %, got %: %',
        p_message_fragment, sqlstate, sqlerrm;
    end if;
    return;
  end;
  raise exception 'ASSERT FAILED: expected statement to fail with % %: %',
    p_state, coalesce(p_message_fragment, ''), p_sql;
end;
$$;

create or replace function pg_temp.pass_group(p_name text)
returns void language plpgsql as $$
declare
  v_checks integer;
begin
  update pg_temp.test_state set checks = checks + 1 returning checks into v_checks;
  raise notice 'PASS group %: %', v_checks, p_name;
end;
$$;

create or replace function pg_temp.as_user(p_user uuid)
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_user)::text, true);
end;
$$;

-- Synthetic fixture writer only; production RPCs are used for the behavior
-- under test. The optional legacy fields emulate pre-Task-6 requests.
create or replace function pg_temp.make_request(
  p_tenancy uuid,
  p_user uuid,
  p_category text default 'plumbing',
  p_urgency text default 'routine',
  p_amount numeric default null,
  p_currency text default null,
  p_client uuid default gen_random_uuid(),
  p_description text default 'synthetic maintenance request'
)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_unit uuid;
  v_property uuid;
  v_request public.maintenance_requests;
begin
  select t.unit_id, u.property_id into v_unit, v_property
  from public.tenancies t join public.units u on u.id = t.unit_id
  where t.id = p_tenancy;
  if v_unit is null then raise exception 'synthetic tenancy missing'; end if;

  insert into public.maintenance_requests (
    tenancy_id, unit_id, property_id, created_by, client_request_id,
    category, urgency, description, estimated_amount, currency
  ) values (
    p_tenancy, v_unit, v_property, p_user, p_client,
    p_category, p_urgency, p_description, p_amount, p_currency
  ) returning * into v_request;

  insert into public.maintenance_events (
    request_id, actor_id, client_event_id, event_type, to_status, body
  ) values (
    v_request.id, p_user, p_client, 'submitted', 'submitted', p_description
  );
  return v_request.id;
end;
$$;

create or replace function pg_temp.request_row(p_request uuid)
returns public.maintenance_requests language sql stable security definer
set search_path = public as $$
  select * from public.maintenance_requests r where r.id = p_request;
$$;

create or replace function pg_temp.event_count(p_request uuid, p_action text default null)
returns integer language sql stable security definer set search_path = public as $$
  select count(*)::integer from public.maintenance_authorization_events e
  where e.request_id = p_request and (p_action is null or e.action = p_action);
$$;

create or replace function pg_temp.assess_default(
  p_unit uuid,
  p_category text,
  p_urgency text,
  p_amount numeric,
  p_currency text,
  p_quote_status text
)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_policy public.maintenance_policies;
begin
  select * into v_policy from public.maintenance_policies p
  where p.unit_id = p_unit and p.tenancy_id is null;
  return authz.maintenance_policy_assessment(
    v_policy, p_category, p_urgency, p_amount, p_currency, p_quote_status
  );
end;
$$;

-- The upsert RPC represents a complete settings form, not a partial PATCH.
-- Keep the synthetic baseline explicit for tests that vary one policy field.
create or replace function pg_temp.save_policy(
  p_unit uuid,
  p_per_request numeric default 1000,
  p_self_limit numeric default 200,
  p_tenant_self boolean default true,
  p_quote_threshold numeric default 500,
  p_categories text[] default null,
  p_emergency_self boolean default false,
  p_emergency_quote boolean default false
)
returns jsonb language plpgsql as $$
declare
  v_categories text[] := coalesce(p_categories, array[
    'plumbing', 'electrical', 'heating_cooling', 'appliance',
    'lock_security', 'water_leak', 'pest', 'other'
  ]::text[]);
begin
  return public.upsert_maintenance_policy(
    p_unit_id => p_unit,
    p_tenancy_id => null,
    p_currency => 'USD',
    p_per_request_limit => p_per_request,
    p_self_arrange_limit => p_self_limit,
    p_tenant_can_self_arrange => p_tenant_self,
    p_quote_threshold => p_quote_threshold,
    p_allowed_categories => v_categories,
    p_emergency_contact => '',
    p_emergency_instructions => '',
    p_emergency_self_arrange => p_emergency_self,
    p_emergency_quote_waiver => p_emergency_quote,
    p_notes => ''
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Synthetic identities and relationships.
-- ---------------------------------------------------------------------------
do $$
declare
  oa uuid := gen_random_uuid();
  ob uuid := gen_random_uuid();
  t1 uuid := gen_random_uuid();
  t2 uuid := gen_random_uuid();
  t3 uuid := gen_random_uuid();
  prop uuid := gen_random_uuid();
  prop_b uuid := gen_random_uuid();
  unit uuid := gen_random_uuid();
  unit2 uuid := gen_random_uuid();
  unit_b uuid := gen_random_uuid();
  ta uuid := gen_random_uuid();
  ta2 uuid := gen_random_uuid();
  tb uuid := gen_random_uuid();
  tu2 uuid := gen_random_uuid();
  v_city text := 'ZZ' || replace(gen_random_uuid()::text, '-', '');
begin
  insert into auth.users(id, email) values
    (oa, oa::text || '@example.invalid'),
    (ob, ob::text || '@example.invalid'),
    (t1, t1::text || '@example.invalid'),
    (t2, t2::text || '@example.invalid'),
    (t3, t3::text || '@example.invalid');
  insert into public.profiles(id) values (oa), (ob), (t1), (t2), (t3)
    on conflict do nothing;

  insert into public.properties(
    id, owner_id, name, address_line1, address_line2, city, state, postal_code
  ) values
    (prop, oa, 'SYNTHETIC PROPERTY A', 'SYNTHETIC ADDRESS A', '', v_city, 'TS', '90001'),
    (prop_b, ob, 'SYNTHETIC PROPERTY B', 'SYNTHETIC ADDRESS B', '', v_city, 'TS', '90002');
  insert into public.units(id, property_id, name, bedrooms, bathrooms, square_feet) values
    (unit, prop, 'SYNTHETIC UNIT A1', 2, 1, 800),
    (unit2, prop, 'SYNTHETIC UNIT A2', 1, 1, 600),
    (unit_b, prop_b, 'SYNTHETIC UNIT B1', 1, 1, 500);

  insert into public.tenancies(id, unit_id, status, starts_on) values
    (ta, unit, 'active', current_date - 30),
    (ta2, unit, 'active', current_date - 20),
    (tb, unit_b, 'active', current_date - 10),
    (tu2, unit2, 'active', current_date - 10);
  insert into public.tenant_members(tenancy_id, user_id, role, status, joined_at) values
    (ta, t1, 'tenant', 'active', now() - interval '30 days'),
    (ta2, t2, 'tenant', 'active', now() - interval '20 days'),
    (tb, t3, 'tenant', 'active', now() - interval '10 days'),
    (tu2, t2, 'tenant', 'active', now() - interval '10 days');

  insert into pg_temp.fixtures(key, id) values
    ('owner', oa), ('other_owner', ob), ('tenant', t1), ('tenant2', t2),
    ('other_tenant', t3), ('property', prop), ('other_property', prop_b),
    ('unit', unit), ('unit2', unit2), ('other_unit', unit_b),
    ('tenancy', ta), ('tenancy2', ta2), ('other_tenancy', tb), ('unit2_tenancy', tu2);

  execute 'set local role authenticated';
  perform pg_temp.as_user(oa);
end;
$$;

-- ---------------------------------------------------------------------------
-- 1. Owner policy validation, scope and tenant projection.
-- ---------------------------------------------------------------------------
do $$
declare
  v_unit uuid := pg_temp.fid('unit');
  v_unit2 uuid := pg_temp.fid('unit2');
  v_other_unit uuid := pg_temp.fid('other_unit');
  v_tenancy uuid := pg_temp.fid('tenancy');
  v_tu2 uuid := pg_temp.fid('unit2_tenancy');
  v_owner uuid := pg_temp.fid('owner');
  v_policy_id uuid;
  v_second_id uuid;
  v_json jsonb;
begin
  perform pg_temp.as_user(v_owner);
  select public.upsert_maintenance_policy(
    p_unit_id => v_unit,
    p_currency => 'usd',
    p_per_request_limit => 1000,
    p_self_arrange_limit => 200,
    p_tenant_can_self_arrange => true,
    p_quote_threshold => 500,
    p_allowed_categories => array[
      'plumbing', 'electrical', 'heating_cooling', 'appliance',
      'lock_security', 'water_leak', 'pest', 'other'
    ],
    p_notes => 'SYNTHETIC OWNER ONLY POLICY NOTE'
  ) into v_json;
  v_policy_id := (v_json->>'id')::uuid;
  perform pg_temp.expect_true(v_json->>'created' = 'true', 'first policy insert reports created');
  perform pg_temp.expect_true(v_json->>'currency' = 'USD', 'policy currency normalized to uppercase');

  select public.upsert_maintenance_policy(
    p_unit_id => v_unit,
    p_currency => 'USD',
    p_per_request_limit => 1000,
    p_self_arrange_limit => 200,
    p_tenant_can_self_arrange => true,
    p_quote_threshold => 500
  ) into v_json;
  v_second_id := (v_json->>'id')::uuid;
  perform pg_temp.expect_true(v_second_id = v_policy_id and v_json->>'created' = 'false',
    'unit default upsert remains the same row');

  perform pg_temp.expect_error(format(
    'select public.upsert_maintenance_policy(%L, p_self_arrange_limit => 300, p_per_request_limit => 200)',
    v_unit), 'P0001', 'self-arrange limit');
  perform pg_temp.expect_error(format(
    'select public.upsert_maintenance_policy(%L, p_currency => ''US'')', v_unit),
    'P0001', 'invalid maintenance currency');
  perform pg_temp.expect_error(format(
    'select public.upsert_maintenance_policy(%L, p_allowed_categories => array[]::text[])', v_unit),
    'P0001', 'invalid or empty maintenance categories');
  perform pg_temp.expect_error(format(
    'select public.upsert_maintenance_policy(%L, p_allowed_categories => array[''plumbing'',''bogus''])', v_unit),
    'P0001', 'invalid or empty maintenance categories');
  perform pg_temp.expect_error(format(
    'select public.upsert_maintenance_policy(%L, p_tenancy_id => %L)', v_unit, v_tu2),
    '42501', 'tenancy not found in this unit');

  perform pg_temp.as_user(pg_temp.fid('other_owner'));
  perform pg_temp.expect_error(format(
    'select public.upsert_maintenance_policy(%L, p_notes => ''cross landlord'')', v_unit),
    '42501', 'unit not found or access denied');

  perform pg_temp.as_user(pg_temp.fid('tenant'));
  select public.get_maintenance_policy(v_unit, v_tenancy) into v_json;
  perform pg_temp.expect_true(v_json is not null and v_json->'effective'->>'currency' = 'USD',
    'active tenant can read effective policy');
  perform pg_temp.expect_true(not (v_json->'effective' ? 'notes')
    and not (v_json->'unit_default' ? 'notes'), 'tenant policy projection hides owner notes');
  perform pg_temp.expect_true(v_json->'effective'->'allowed_categories' is not null,
    'tenant receives allowed categories');

  perform pg_temp.as_user(pg_temp.fid('other_tenant'));
  select public.get_maintenance_policy(v_unit, v_tenancy) into v_json;
  perform pg_temp.expect_true(v_json is null, 'unrelated tenant cannot read another tenancy policy');

  perform pg_temp.pass_group('policy validation, owner scope and tenant-safe projection');
end;
$$;

-- ---------------------------------------------------------------------------
-- 2. Pure policy boundaries: equality, currency, category and emergency.
-- ---------------------------------------------------------------------------
do $$
declare
  v_unit uuid := pg_temp.fid('unit');
  v_owner uuid := pg_temp.fid('owner');
  v_json jsonb;
begin
  perform pg_temp.as_user(v_owner);
  v_json := pg_temp.assess_default(v_unit, 'plumbing', 'routine', 200, 'USD', 'not_requested');
  perform pg_temp.expect_true((v_json->>'can_tenant_self_approve')::boolean
    and not (v_json->>'quote_required')::boolean, 'self-arrange limit is inclusive');

  v_json := pg_temp.assess_default(v_unit, 'plumbing', 'routine', 200.01, 'USD', 'not_requested');
  perform pg_temp.expect_true(not (v_json->>'can_tenant_self_approve')::boolean
    and (v_json->>'requires_landlord_approval')::boolean
    and not (v_json->>'quote_required')::boolean, 'one cent above self limit needs landlord but not quote');

  v_json := pg_temp.assess_default(v_unit, 'plumbing', 'routine', 499.99, 'USD', 'not_requested');
  perform pg_temp.expect_true(not (v_json->>'quote_required')::boolean,
    'below quote threshold does not require quote');
  v_json := pg_temp.assess_default(v_unit, 'plumbing', 'routine', 500, 'USD', 'not_requested');
  perform pg_temp.expect_true((v_json->>'quote_required')::boolean
    and v_json->'blocked_reasons' ? 'quote_required', 'quote threshold is inclusive');
  v_json := pg_temp.assess_default(v_unit, 'plumbing', 'routine', 500, 'USD', 'received');
  perform pg_temp.expect_true((v_json->>'quote_received')::boolean
    and not (v_json->'blocked_reasons' ? 'quote_required'), 'received quote satisfies threshold');

  v_json := pg_temp.assess_default(v_unit, 'plumbing', 'routine', 1000, 'USD', 'received');
  perform pg_temp.expect_true((v_json->>'within_per_request_limit')::boolean
    and not (v_json->'blocked_reasons' ? 'amount_over_limit'), 'hard per-request limit is inclusive');
  v_json := pg_temp.assess_default(v_unit, 'plumbing', 'routine', 1000.01, 'USD', 'received');
  perform pg_temp.expect_true(v_json->'blocked_reasons' ? 'amount_over_limit',
    'one cent above hard limit is blocked');
  v_json := pg_temp.assess_default(v_unit, 'plumbing', 'routine', 100, 'EUR', 'received');
  perform pg_temp.expect_true(v_json->'blocked_reasons' ? 'currency_mismatch',
    'policy currency mismatch is blocked');

  perform pg_temp.save_policy(v_unit,
    p_categories => array['plumbing']::text[]);
  v_json := pg_temp.assess_default(v_unit, 'electrical', 'routine', 100, 'USD', 'received');
  perform pg_temp.expect_true(v_json->'blocked_reasons' ? 'category_not_allowed',
    'category outside allowlist is blocked');
  perform pg_temp.save_policy(v_unit);

  perform pg_temp.save_policy(v_unit,
    p_emergency_self => true, p_emergency_quote => true);
  v_json := pg_temp.assess_default(v_unit, 'plumbing', 'emergency', 1000, 'USD', 'not_requested');
  perform pg_temp.expect_true((v_json->>'can_tenant_self_approve')::boolean
    and (v_json->>'quote_waived')::boolean
    and not (v_json->'blocked_reasons' ? 'quote_required'),
    'emergency flags can waive quote and raise self permission to hard limit');
  v_json := pg_temp.assess_default(v_unit, 'plumbing', 'routine', 600, 'USD', 'not_requested');
  perform pg_temp.expect_true(v_json->'blocked_reasons' ? 'quote_required',
    'emergency waiver does not apply to routine requests');

  perform pg_temp.save_policy(v_unit,
    p_emergency_self => false, p_emergency_quote => true);
  v_json := pg_temp.assess_default(v_unit, 'plumbing', 'emergency', 600, 'USD', 'not_requested');
  perform pg_temp.expect_true((v_json->>'quote_waived')::boolean
    and not (v_json->>'can_tenant_self_approve')::boolean
    and (v_json->>'requires_landlord_approval')::boolean,
    'quote waiver alone does not raise the self-arrange amount limit');

  perform pg_temp.save_policy(v_unit);
  perform pg_temp.pass_group('self/hard limits, quote equality, currency, category and emergency');
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. v2 idempotency, including historical NULL currency from the old RPC.
-- ---------------------------------------------------------------------------
do $$
declare
  v_tenancy uuid := pg_temp.fid('tenancy');
  v_tenant uuid := pg_temp.fid('tenant');
  v_client uuid := gen_random_uuid();
  v_legacy_client uuid := gen_random_uuid();
  v_request uuid;
  v_legacy uuid;
  v_json jsonb;
  v_row public.maintenance_requests;
  v_version integer;
begin
  perform pg_temp.as_user(v_tenant);
  select public.submit_maintenance_request_v2(
    p_tenancy_id => v_tenancy,
    p_client_request_id => v_client,
    p_category => 'plumbing',
    p_description => 'synthetic idempotent request',
    p_estimated_amount => 100,
    p_currency => 'USD'
  ) into v_json;
  v_request := (v_json->>'id')::uuid;
  v_version := (v_json->>'workflow_version')::integer;
  perform pg_temp.expect_true(v_json->>'duplicate' = 'false' and v_version = 1,
    'first v2 submit initializes workflow version');

  select public.submit_maintenance_request_v2(
    p_tenancy_id => v_tenancy,
    p_client_request_id => v_client,
    p_category => 'plumbing',
    p_description => 'synthetic idempotent request',
    p_estimated_amount => 100
  ) into v_json;
  perform pg_temp.expect_true((v_json->>'id')::uuid = v_request
    and v_json->>'duplicate' = 'true'
    and (v_json->>'workflow_version')::integer = v_version,
    'same v2 key replay with omitted currency is idempotent');

  perform pg_temp.expect_error(format(
    'select public.submit_maintenance_request_v2(p_tenancy_id => %L, p_client_request_id => %L, p_category => ''plumbing'', p_description => ''synthetic idempotent request'', p_estimated_amount => 101, p_currency => ''USD'')',
    v_tenancy, v_client), '23505', 'different estimate or quote content');

  v_legacy := pg_temp.make_request(
    v_tenancy, v_tenant, 'plumbing', 'routine', 100, null,
    v_legacy_client, 'legacy currency retry'
  );
  select public.submit_maintenance_request_v2(
    p_tenancy_id => v_tenancy,
    p_client_request_id => v_legacy_client,
    p_category => 'plumbing',
    p_description => 'legacy currency retry',
    p_estimated_amount => 100
  ) into v_json;
  perform pg_temp.expect_true((v_json->>'id')::uuid = v_legacy
    and v_json->>'duplicate' = 'true',
    'historical NULL currency does not make an omitted p_currency replay differ');
  select * into v_row from pg_temp.request_row(v_legacy);
  perform pg_temp.expect_true(v_row.currency is null and v_row.workflow_version = 0,
    'duplicate replay does not backfill or mutate the historical request');
  perform pg_temp.expect_true(pg_temp.event_count(v_legacy) = 0,
    'duplicate replay does not append a second authorization event');

  perform pg_temp.expect_error(format(
    'select public.submit_maintenance_request_v2(p_tenancy_id => %L, p_client_request_id => %L, p_category => ''plumbing'', p_description => ''legacy currency retry'', p_estimated_amount => 100, p_currency => ''USD'')',
    v_tenancy, v_legacy_client), '23505', 'different estimate or quote content');

  perform pg_temp.pass_group('v2 submit idempotency and legacy NULL currency replay');
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. Self approval, landlord-only excess, hard/category/currency blocks and
--    attempts to lower the authorized amount to bypass request-level gates.
-- ---------------------------------------------------------------------------
do $$
declare
  v_unit uuid := pg_temp.fid('unit');
  v_tenancy uuid := pg_temp.fid('tenancy');
  v_tenant uuid := pg_temp.fid('tenant');
  v_owner uuid := pg_temp.fid('owner');
  v_request uuid;
  v_self uuid;
  v_json jsonb;
  v_row public.maintenance_requests;
  v_version integer;
begin
  perform pg_temp.as_user(v_tenant);

  v_self := pg_temp.make_request(v_tenancy, v_tenant, 'plumbing', 'routine', 200, 'USD');
  select public.approve_maintenance_request(v_self) into v_json;
  perform pg_temp.expect_true(v_json->>'approval_status' = 'approved'
    and (v_json->>'approved_amount')::numeric = 200
    and (v_json->>'approved_by')::uuid = v_tenant
    and v_json->>'approved_at' is not null,
    'tenant may self-approve exactly at the self limit');
  perform pg_temp.expect_true(pg_temp.event_count(v_self, 'self_approved') = 1,
    'self approval writes one self_approved ledger event');
  v_version := (v_json->>'workflow_version')::integer;
  select public.approve_maintenance_request(v_self, p_expected_version => v_version) into v_json;
  perform pg_temp.expect_true(v_json->>'duplicate' = 'true'
    and pg_temp.event_count(v_self) = 1, 'repeated same approval is idempotent');
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L, 201)', v_self),
    '23505', 'different amount or currency');

  v_request := pg_temp.make_request(v_tenancy, v_tenant, 'plumbing', 'routine', 200.01, 'USD');
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L)', v_request),
    '42501', 'tenant cannot self-approve');
  perform pg_temp.as_user(v_owner);
  select public.approve_maintenance_request(v_request) into v_json;
  perform pg_temp.expect_true(v_json->>'approval_status' = 'approved'
    and (v_json->>'approved_by')::uuid = v_owner,
    'landlord can approve above self limit but below hard limit');

  perform pg_temp.as_user(v_tenant);
  v_request := pg_temp.make_request(v_tenancy, v_tenant, 'plumbing', 'routine', 1000.01, 'USD');
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L, 100)', v_request),
    '42501', 'amount_over_limit');
  perform pg_temp.as_user(v_owner);
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L, 100)', v_request),
    '42501', 'amount_over_limit');
  select * into v_row from pg_temp.request_row(v_request);
  perform pg_temp.expect_true(v_row.approval_status <> 'approved' and v_row.approved_at is null,
    'over-hard-limit request cannot become approved');

  perform pg_temp.as_user(v_tenant);
  v_request := pg_temp.make_request(v_tenancy, v_tenant, 'plumbing', 'routine', 600, 'USD');
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L, 100)', v_request),
    '42501', 'quote_required');
  perform pg_temp.expect_true(pg_temp.event_count(v_request, 'self_approved') = 0,
    'lower authorized amount cannot bypass quote requirement');

  v_request := pg_temp.make_request(v_tenancy, v_tenant, 'electrical', 'routine', 100, 'USD');
  perform pg_temp.as_user(v_owner);
  perform pg_temp.save_policy(v_unit,
    p_categories => array['plumbing']::text[]);
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L)', v_request),
    '42501', 'category_not_allowed');
  perform pg_temp.as_user(v_owner);
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L)', v_request),
    '42501', 'category_not_allowed');
  perform pg_temp.save_policy(v_unit);

  perform pg_temp.as_user(v_tenant);
  v_request := pg_temp.make_request(v_tenancy, v_tenant, 'plumbing', 'routine', 100, 'EUR');
  perform pg_temp.as_user(v_owner);
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L)', v_request),
    '42501', 'currency_mismatch');

  v_request := pg_temp.make_request(v_tenancy, v_tenant, 'plumbing', 'routine', 100, 'USD');
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L, 0)', v_request), 'P0001', 'positive authorization amount');
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L, -1)', v_request), 'P0001', 'positive authorization amount');
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L, 100.001)', v_request), 'P0001', 'at most two decimals');
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L, 101)', v_request), 'P0001', 'cannot exceed the latest estimate');

  perform pg_temp.as_user(v_tenant);
  v_request := pg_temp.make_request(v_tenancy, v_tenant, 'plumbing', 'emergency', 1000, 'USD');
  perform pg_temp.as_user(v_owner);
  perform pg_temp.save_policy(v_unit,
    p_emergency_self => true, p_emergency_quote => true);
  perform pg_temp.as_user(v_tenant);
  select public.approve_maintenance_request(v_request) into v_json;
  perform pg_temp.expect_true(v_json->>'approval_status' = 'approved'
    and (v_json->>'approved_amount')::numeric = 1000,
    'emergency self-arrange and quote waiver work through the real approval RPC');
  perform pg_temp.as_user(v_owner);
  perform pg_temp.save_policy(v_unit);

  perform pg_temp.pass_group('self/hard limits, request-level gates, currency/category and amount validation');
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. Quote request/update/decision state projection and duplicate decisions.
-- ---------------------------------------------------------------------------
do $$
declare
  v_tenancy uuid := pg_temp.fid('tenancy');
  v_tenant uuid := pg_temp.fid('tenant');
  v_owner uuid := pg_temp.fid('owner');
  v_request uuid;
  v_json jsonb;
  v_row public.maintenance_requests;
  v_version integer;
begin
  perform pg_temp.as_user(v_tenant);
  select public.submit_maintenance_request_v2(
    p_tenancy_id => v_tenancy,
    p_client_request_id => gen_random_uuid(),
    p_category => 'plumbing',
    p_description => 'synthetic quote required request',
    p_estimated_amount => 600,
    p_currency => 'USD'
  ) into v_json;
  v_request := (v_json->>'id')::uuid;
  perform pg_temp.expect_true(v_json->>'approval_status' = 'info_requested'
    and (v_json->>'requires_quote')::boolean, 'initial over-threshold request asks for quote');

  perform pg_temp.as_user(v_owner);
  select public.request_maintenance_quote(v_request, 'please provide a written quote') into v_json;
  perform pg_temp.expect_true(v_json->>'quote_status' = 'requested',
    'landlord can request a quote');

  perform pg_temp.as_user(v_tenant);
  perform pg_temp.expect_error(format(
    'select public.decide_maintenance_quote(%L, ''accepted'')', v_request),
    '42501', 'only the landlord');
  select public.update_maintenance_quote(
    p_request_id => v_request,
    p_quote_amount => 600,
    p_currency => 'USD',
    p_vendor_name => 'SYNTHETIC VENDOR',
    p_quote_reference => 'SYNTHETIC QUOTE 1'
  ) into v_json;
  perform pg_temp.expect_true(v_json->>'quote_status' = 'received'
    and v_json->>'approval_status' = 'pending_approval',
    'received quote moves landlord-amount request to pending approval');
  perform pg_temp.expect_true(not (v_json->>'requires_quote')::boolean
    and not (v_json->>'can_self_arrange')::boolean
    and (v_json->>'requires_approval')::boolean,
    'quote update refreshes quote/self/approval projection');

  perform pg_temp.as_user(v_owner);
  select public.decide_maintenance_quote(v_request, 'accepted') into v_json;
  perform pg_temp.expect_true(v_json->>'quote_status' = 'accepted',
    'landlord accepts received quote');
  v_version := (v_json->>'workflow_version')::integer;
  select public.decide_maintenance_quote(
    v_request, 'accepted', p_expected_version => v_version
  ) into v_json;
  perform pg_temp.expect_true(v_json->>'duplicate' = 'true',
    'repeated identical quote acceptance is idempotent');
  perform pg_temp.expect_true(pg_temp.event_count(v_request, 'quote_accepted') = 1,
    'duplicate quote acceptance does not append event');
  perform pg_temp.expect_error(format(
    'select public.update_maintenance_quote(%L, 550)', v_request),
    'P0001', 'accepted quote is locked');
  select public.approve_maintenance_request(v_request) into v_json;
  perform pg_temp.expect_true(v_json->>'approval_status' = 'approved'
    and not (v_json->>'requires_approval')::boolean
    and not (v_json->>'requires_quote')::boolean
    and not (v_json->>'can_self_arrange')::boolean,
    'approval clears outstanding action flags and retains accepted quote');

  perform pg_temp.as_user(v_tenant);
  select public.submit_maintenance_request_v2(
    p_tenancy_id => v_tenancy,
    p_client_request_id => gen_random_uuid(),
    p_category => 'plumbing',
    p_description => 'synthetic quote rejection request',
    p_estimated_amount => 600,
    p_currency => 'USD'
  ) into v_json;
  v_request := (v_json->>'id')::uuid;
  select public.update_maintenance_quote(v_request, 600, 'USD') into v_json;
  perform pg_temp.as_user(v_owner);
  perform pg_temp.expect_error(format(
    'select public.decide_maintenance_quote(%L, ''rejected'', ''x'')', v_request),
    'P0001', 'rejection reason is required');
  select public.decide_maintenance_quote(v_request, 'rejected', 'quote needs revision') into v_json;
  perform pg_temp.expect_true(v_json->>'quote_status' = 'rejected'
    and v_json->>'approval_status' = 'info_requested'
    and (v_json->>'requires_quote')::boolean
    and not (v_json->>'can_self_arrange')::boolean,
    'rejected quote reopens quote requirement and clears self-arrange');
  select public.decide_maintenance_quote(v_request, 'rejected', 'quote needs revision') into v_json;
  perform pg_temp.expect_true(v_json->>'duplicate' = 'true',
    'repeated quote rejection is idempotent');

  perform pg_temp.as_user(v_tenant);
  select public.update_maintenance_quote(v_request, 550, 'USD') into v_json;
  perform pg_temp.expect_true(v_json->>'quote_status' = 'received'
    and v_json->>'approval_status' = 'pending_approval'
    and not (v_json->>'requires_quote')::boolean,
    'replacement quote after rejection clears quote requirement');

  perform pg_temp.pass_group('quote thresholds, update/accept/reject, duplicate decisions and projections');
end;
$$;

-- ---------------------------------------------------------------------------
-- 6. Information response, rejection/resubmission, revocation and versions.
-- ---------------------------------------------------------------------------
do $$
declare
  v_tenancy uuid := pg_temp.fid('tenancy');
  v_tenant uuid := pg_temp.fid('tenant');
  v_owner uuid := pg_temp.fid('owner');
  v_request uuid;
  v_json jsonb;
  v_row public.maintenance_requests;
  v_version integer;
begin
  perform pg_temp.as_user(v_tenant);
  v_request := pg_temp.make_request(v_tenancy, v_tenant, 'plumbing', 'routine', 250, 'USD');
  select public.get_maintenance_request_v2(v_request) into v_json;
  v_version := (v_json->>'workflow_version')::integer;

  perform pg_temp.as_user(v_owner);
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L, p_expected_version => %L)',
    v_request, v_version + 99), '40001', 'workflow changed');
  perform pg_temp.expect_true(pg_temp.event_count(v_request, 'approved') = 0,
    'stale version does not approve or append event');

  select public.request_maintenance_info(v_request, 'please send a photo') into v_json;
  perform pg_temp.expect_true(v_json->>'approval_status' = 'info_requested',
    'landlord can request maintenance information');
  perform pg_temp.as_user(v_tenant);
  select public.respond_maintenance_info(v_request, 'photo added') into v_json;
  perform pg_temp.expect_true(v_json->>'approval_status' = 'pending_approval',
    'tenant response returns landlord-amount request to pending');

  perform pg_temp.as_user(v_owner);
  select public.reject_maintenance_request(v_request, 'not approved at this time') into v_json;
  perform pg_temp.expect_true(v_json->>'approval_status' = 'rejected', 'landlord rejection persists');
  select public.reject_maintenance_request(v_request, 'not approved at this time') into v_json;
  perform pg_temp.expect_true(v_json->>'duplicate' = 'true'
    and pg_temp.event_count(v_request, 'rejected') = 1,
    'repeated rejection is idempotent');
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L)', v_request),
    'P0001', 'rejected request must be resubmitted');

  perform pg_temp.as_user(v_tenant);
  perform pg_temp.expect_error(format(
    'select public.request_maintenance_approval(%L)', v_request),
    'P0001', 'note is required when resubmitting');
  select public.request_maintenance_approval(v_request, 'additional context for review') into v_json;
  perform pg_temp.expect_true(v_json->>'approval_status' = 'pending_approval',
    'rejected request can be resubmitted with note');

  perform pg_temp.as_user(v_owner);
  select public.approve_maintenance_request(v_request, 200, 'USD', 'approved at lower amount') into v_json;
  perform pg_temp.expect_true(v_json->>'approval_status' = 'approved'
    and (v_json->>'approved_amount')::numeric = 200,
    'landlord may authorize a lower amount within policy');
  select * into v_row from pg_temp.request_row(v_request);
  perform pg_temp.expect_true(v_row.approved_by = v_owner and v_row.approved_at is not null
    and v_row.last_decision_at is not null, 'approval actor and decision timestamps retained');

  select public.revoke_maintenance_approval(v_request, 'authorization withdrawn for review') into v_json;
  perform pg_temp.expect_true(v_json->>'approval_status' = 'revoked'
    and (v_json->>'approved_amount')::numeric = 200
    and (v_json->>'requires_approval')::boolean,
    'revocation retains authorized amount and requires renewed landlord approval');
  select * into v_row from pg_temp.request_row(v_request);
  perform pg_temp.expect_true(v_row.approved_by = v_owner and v_row.approved_at is not null,
    'revocation does not erase original approval attribution');
  select public.revoke_maintenance_approval(v_request, 'authorization withdrawn for review') into v_json;
  perform pg_temp.expect_true(v_json->>'duplicate' = 'true'
    and pg_temp.event_count(v_request, 'revoked') = 1, 'repeated revocation is idempotent');

  perform pg_temp.as_user(v_tenant);
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L)', v_request),
    '42501', 'renewed landlord approval');
  perform pg_temp.as_user(v_owner);
  select public.approve_maintenance_request(v_request) into v_json;
  perform pg_temp.expect_true(v_json->>'approval_status' = 'approved',
    'landlord can renew a revoked authorization');

  perform pg_temp.pass_group('information, rejection/resubmission, stale version, partial approval and revocation');
end;
$$;

-- ---------------------------------------------------------------------------
-- 7. Tenancy override inheritance and cross-tenancy policy isolation.
-- ---------------------------------------------------------------------------
do $$
declare
  v_unit uuid := pg_temp.fid('unit');
  v_tenancy uuid := pg_temp.fid('tenancy');
  v_tenancy2 uuid := pg_temp.fid('tenancy2');
  v_owner uuid := pg_temp.fid('owner');
  v_json jsonb;
  v_override_id uuid;
begin
  perform pg_temp.as_user(v_owner);
  select public.upsert_maintenance_policy(
    p_unit_id => v_unit,
    p_tenancy_id => v_tenancy,
    p_currency => 'USD',
    p_per_request_limit => 1500,
    p_self_arrange_limit => 100,
    p_tenant_can_self_arrange => false,
    p_quote_threshold => 700,
    p_notes => 'SYNTHETIC TENANCY OVERRIDE NOTE'
  ) into v_json;
  v_override_id := (v_json->>'id')::uuid;

  perform pg_temp.as_user(pg_temp.fid('tenant'));
  select public.get_maintenance_policy(v_unit, v_tenancy) into v_json;
  perform pg_temp.expect_true(v_json->>'has_tenancy_override' = 'true'
    and (v_json->'effective'->>'id')::uuid = v_override_id
    and (v_json->'effective'->>'self_arrange_limit')::numeric = 100
    and (v_json->'unit_default'->>'self_arrange_limit')::numeric = 200,
    'matching tenancy uses override while retaining unit default');
  perform pg_temp.expect_true(not (v_json->'effective' ? 'notes'),
    'tenant override notes are hidden');

  perform pg_temp.as_user(pg_temp.fid('tenant2'));
  select public.get_maintenance_policy(v_unit, v_tenancy2) into v_json;
  perform pg_temp.expect_true(v_json->>'has_tenancy_override' = 'false'
    and (v_json->'effective'->>'self_arrange_limit')::numeric = 200,
    'other tenancy remains on unit default and cannot use first tenancy override');

  select public.get_maintenance_policy(v_unit, v_tenancy) into v_json;
  perform pg_temp.expect_true(v_json is null,
    'tenant2 cannot explicitly read tenant1 tenancy policy');

  perform pg_temp.as_user(pg_temp.fid('other_tenant'));
  select public.get_maintenance_policy(v_unit, v_tenancy) into v_json;
  perform pg_temp.expect_true(v_json is null,
    'unrelated tenant cannot read policy for this unit/tenancy');

  perform pg_temp.pass_group('tenancy override inheritance and cross-tenancy isolation');
end;
$$;

-- ---------------------------------------------------------------------------
-- 8. Access revocation and cross-landlord/cross-tenant workflow attempts.
-- ---------------------------------------------------------------------------
do $$
declare
  v_tenancy uuid := pg_temp.fid('tenancy');
  v_tenant uuid := pg_temp.fid('tenant');
  v_owner uuid := pg_temp.fid('owner');
  v_request uuid;
  v_json jsonb;
begin
  v_request := pg_temp.make_request(v_tenancy, v_tenant, 'plumbing', 'routine', 250, 'USD');

  perform pg_temp.as_user(pg_temp.fid('other_owner'));
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L)', v_request),
    '42501', 'access');
  perform pg_temp.expect_error(format(
    'select public.reject_maintenance_request(%L, ''cross landlord rejection'')', v_request),
    '42501', 'access');
  perform pg_temp.expect_error(format(
    'select public.request_maintenance_info(%L, ''cross landlord info'')', v_request),
    '42501', 'access');
  perform pg_temp.expect_true(public.get_maintenance_request_v2(v_request) is null,
    'other landlord cannot read request detail');

  perform pg_temp.as_user(pg_temp.fid('tenant2'));
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L)', v_request),
    '42501', 'access');
  perform pg_temp.expect_error(format(
    'select public.update_maintenance_quote(%L, 250)', v_request),
    '42501', 'access');
  perform pg_temp.expect_error(format(
    'select public.respond_maintenance_info(%L, ''cross tenant response'')', v_request),
    '42501', 'access');
  perform pg_temp.expect_true(public.get_maintenance_request_v2(v_request) is null,
    'another tenant cannot read request detail');

  -- End the tenancy while retaining its synthetic request. The owner retains
  -- read access, but neither former tenant nor landlord-only transitions may
  -- accidentally grant write access through a stale JWT subject.
  perform pg_temp.as_user(v_owner);
  update public.tenancies set status = 'ended' where id = v_tenancy;

  perform pg_temp.as_user(v_tenant);
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L)', v_request),
    '42501', 'active maintenance tenancy required');
  perform pg_temp.expect_error(format(
    'select public.request_maintenance_approval(%L)', v_request),
    '42501', 'active maintenance tenancy required');
  perform pg_temp.expect_error(format(
    'select public.update_maintenance_quote(%L, 240)', v_request),
    '42501', 'active maintenance tenancy required');
  perform pg_temp.expect_error(format(
    'select public.respond_maintenance_info(%L, ''after lease end'')', v_request),
    '42501', 'active maintenance tenancy required');
  perform pg_temp.expect_true(public.get_maintenance_request_v2(v_request) is null,
    'ended tenant loses request detail');

  perform pg_temp.as_user(v_owner);
  select public.get_maintenance_request_v2(v_request) into v_json;
  perform pg_temp.expect_true(v_json is not null and v_json->>'can_write' = 'false',
    'owner retains read-only history after tenancy end');
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L)', v_request),
    '42501', 'active maintenance tenancy required');

  perform pg_temp.pass_group('cross-landlord/cross-tenant denial and ended-tenancy revocation');
end;
$$;

-- ---------------------------------------------------------------------------
-- 9. Immutable workflow ledger and direct table privilege boundaries.
-- ---------------------------------------------------------------------------
do $$
declare
  v_request uuid;
  v_event uuid;
  v_tenancy uuid := pg_temp.fid('tenancy2');
  v_tenant uuid := pg_temp.fid('tenant2');
  v_owner uuid := pg_temp.fid('owner');
  v_json jsonb;
  v_count integer;
begin
  -- tenancy2 remains active; create a fresh request solely for ledger checks.
  v_request := pg_temp.make_request(v_tenancy, v_tenant, 'plumbing', 'routine', 100, 'USD');
  perform pg_temp.as_user(v_tenant);
  perform public.approve_maintenance_request(v_request);
  select public.get_maintenance_request_v2(v_request) into v_json;
  select e->>'id' into v_event
  from jsonb_array_elements(v_json->'authorization_events') e
  where e->>'action' = 'self_approved' limit 1;

  execute 'reset role';
  perform pg_temp.expect_error(format(
    'update public.maintenance_authorization_events set note = ''forged'' where id = %L', v_event),
    '42501', 'immutable');
  perform pg_temp.expect_error(format(
    'delete from public.maintenance_authorization_events where id = %L', v_event),
    '42501', 'immutable');

  execute 'set local role authenticated';
  perform pg_temp.as_user(v_owner);
  perform pg_temp.expect_error(format(
    'insert into public.maintenance_authorization_events(request_id,tenancy_id,unit_id,property_id,actor_id,actor_role,action,amount,currency) select id,tenancy_id,unit_id,property_id,%L,''landlord'',''approved'',100,''USD'' from public.maintenance_requests where id = %L',
    v_owner, v_request), '42501');
  perform pg_temp.expect_error('select count(*) from public.maintenance_policies', '42501');
  execute 'select count(*) from public.house_rule_confirmations' into v_count;
  perform pg_temp.expect_true(v_count = 0,
    'direct confirmation reads return only RLS-visible synthetic rows, not an unscoped table');
  perform pg_temp.expect_error(format(
    'insert into public.house_rule_confirmations(rule_version_id,property_id,unit_id,tenancy_id,user_id) values (%L,%L,%L,%L,%L)',
    gen_random_uuid(), pg_temp.fid('property'), pg_temp.fid('unit'),
    v_tenancy, v_owner), '42501');
  perform pg_temp.pass_group('immutable authorization ledger and scoped client table privileges');
end;
$$;

-- ---------------------------------------------------------------------------
-- 10. House-rule publish/confirm/revise/reconfirm and tenancy isolation.
-- ---------------------------------------------------------------------------
do $$
declare
  v_unit uuid := pg_temp.fid('unit');
  v_tenancy uuid := pg_temp.fid('tenancy2');
  v_tenant uuid := pg_temp.fid('tenant2');
  v_owner uuid := pg_temp.fid('owner');
  v_rule1 uuid;
  v_rule2 uuid;
  v_confirmation uuid;
  v_new_tenancy uuid := gen_random_uuid();
  v_json jsonb;
  v_count integer;
begin
  perform pg_temp.as_user(v_owner);
  perform pg_temp.expect_error(format(
    'select public.publish_house_rules(%L, '''', ''body'')', v_unit),
    'P0001', 'invalid rule title');
  perform pg_temp.as_user(pg_temp.fid('other_owner'));
  perform pg_temp.expect_error(format(
    'select public.publish_house_rules(%L, ''cross landlord'', ''denied'')', v_unit),
    '42501', 'unit not found or access denied');

  perform pg_temp.as_user(v_owner);
  select public.publish_house_rules(
    v_unit, 'SYNTHETIC HOUSE RULES V1', 'SYNTHETIC RULE BODY V1', 'initial synthetic version'
  ) into v_json;
  v_rule1 := (v_json->>'id')::uuid;
  perform pg_temp.expect_true((v_json->>'version')::integer = 1
    and v_json->>'revision' = 'false' and v_json->>'effective_at' is not null,
    'first house-rule version is published');

  perform pg_temp.as_user(v_tenant);
  select public.get_house_rules(v_unit, v_tenancy) into v_json;
  perform pg_temp.expect_true((v_json->>'current_rule_id')::uuid = v_rule1
    and v_json->>'needs_reconfirmation' = 'true'
    and v_json->>'is_legal_contract' = 'false',
    'new rule requires tenant confirmation and is not a legal contract');
  select public.confirm_house_rules(v_rule1, v_tenancy) into v_json;
  v_confirmation := (v_json->>'confirmation_id')::uuid;
  perform pg_temp.expect_true(v_confirmation is not null and v_json->>'duplicate' = 'false',
    'active tenant confirms current version');
  select public.confirm_house_rules(v_rule1, v_tenancy) into v_json;
  perform pg_temp.expect_true((v_json->>'confirmation_id')::uuid = v_confirmation
    and v_json->>'duplicate' = 'true', 'duplicate confirmation is idempotent');
  select public.get_house_rules(v_unit, v_tenancy) into v_json;
  perform pg_temp.expect_true(v_json->>'needs_reconfirmation' = 'false',
    'confirmed current version clears reconfirmation flag');
  select count(*) into v_count from public.house_rule_confirmations c
  where c.rule_version_id = v_rule1 and c.tenancy_id = v_tenancy;
  perform pg_temp.expect_true(v_count = 1, 'only one confirmation row per user/version/tenancy');

  perform pg_temp.expect_error(format(
    'select public.confirm_house_rules(%L, %L)', v_rule1, pg_temp.fid('other_tenancy')),
    '42501', 'active tenant tenancy required');
  perform pg_temp.expect_error(format(
    'select public.confirm_house_rules(%L, %L)', v_rule1, pg_temp.fid('tenancy')),
    '42501', 'active tenant tenancy required');

  perform pg_temp.as_user(v_owner);
  select public.get_house_rules(v_unit, v_tenancy) into v_json;
  perform pg_temp.expect_true((v_json->'versions'->0->>'confirmation_count')::integer = 1,
    'landlord sees per-version confirmation count');

  select public.publish_house_rules(
    v_unit, 'SYNTHETIC HOUSE RULES V2', 'SYNTHETIC RULE BODY V2', 'synthetic revision'
  ) into v_json;
  v_rule2 := (v_json->>'id')::uuid;
  perform pg_temp.expect_true((v_json->>'version')::integer = 2
    and v_json->>'revision' = 'true'
    and (v_json->>'supersedes_version_id')::uuid = v_rule1,
    'revision preserves supersession chain');

  perform pg_temp.as_user(v_tenant);
  select public.get_house_rules(v_unit, v_tenancy) into v_json;
  perform pg_temp.expect_true((v_json->>'current_rule_id')::uuid = v_rule2
    and v_json->>'needs_reconfirmation' = 'true',
    'new revision requires reconfirmation');
  perform pg_temp.expect_true((
    select count(*) from jsonb_array_elements(v_json->'versions') v
    where v->>'id' = v_rule1::text and (v->>'confirmed')::boolean
      and v->>'body' = 'SYNTHETIC RULE BODY V1'
  ) = 1, 'old version body and confirmation remain visible');
  perform pg_temp.expect_error(format(
    'select public.confirm_house_rules(%L, %L)', v_rule1, v_tenancy),
    '40001', 'newer house-rule version');
  select public.confirm_house_rules(v_rule2, v_tenancy) into v_json;
  perform pg_temp.expect_true(v_json->>'duplicate' = 'false'
    and (v_json->>'current_version')::integer = 2,
    'tenant confirms revised current version');

  -- A later tenancy for the same unit must confirm independently even when
  -- the same user already confirmed under a prior tenancy.
  perform pg_temp.as_user(v_owner);
  insert into public.tenancies(id, unit_id, status, starts_on)
  values (v_new_tenancy, v_unit, 'active', current_date);
  insert into public.tenant_members(tenancy_id, user_id, role, status, joined_at)
  values (v_new_tenancy, v_tenant, 'tenant', 'active', now());
  perform pg_temp.as_user(v_tenant);
  select public.get_house_rules(v_unit, v_new_tenancy) into v_json;
  perform pg_temp.expect_true(v_json->>'needs_reconfirmation' = 'true',
    'new tenancy does not inherit prior tenancy confirmation');
  select public.confirm_house_rules(v_rule2, v_new_tenancy) into v_json;
  perform pg_temp.expect_true(v_json->>'duplicate' = 'false',
    'same user confirms current version separately for new tenancy');

  execute 'reset role';
  perform pg_temp.expect_error(format(
    'update public.house_rule_versions set body = ''forged'' where id = %L', v_rule1),
    '42501', 'immutable');
  perform pg_temp.expect_error(format(
    'delete from public.house_rule_confirmations where rule_version_id = %L', v_rule1),
    '42501', 'immutable');

  execute 'set local role authenticated';
  perform pg_temp.as_user(v_owner);
  perform pg_temp.pass_group('house-rule versions, duplicate confirmation, revision and per-tenancy reconfirmation');
end;
$$;

-- ---------------------------------------------------------------------------
-- 11. No-policy/manual legacy requests remain conservative.
-- ---------------------------------------------------------------------------
do $$
declare
  v_tenancy uuid := pg_temp.fid('unit2_tenancy');
  v_unit uuid := pg_temp.fid('unit2');
  v_tenant uuid := pg_temp.fid('tenant2');
  v_owner uuid := pg_temp.fid('owner');
  v_request uuid;
  v_json jsonb;
begin
  perform pg_temp.as_user(v_tenant);
  v_request := pg_temp.make_request(v_tenancy, v_tenant, 'plumbing', 'routine', 100, 'USD');
  perform pg_temp.expect_error(format(
    'select public.approve_maintenance_request(%L)', v_request),
    'P0001', 'policy is required');
  perform pg_temp.expect_error(format(
    'select public.request_maintenance_approval(%L)', v_request),
    'P0001', 'policy is required');

  select public.submit_maintenance_request_v2(
    p_tenancy_id => v_tenancy,
    p_client_request_id => gen_random_uuid(),
    p_category => 'plumbing',
    p_description => 'synthetic no policy estimate',
    p_estimated_amount => 100,
    p_currency => 'USD'
  ) into v_json;
  perform pg_temp.expect_true(v_json->>'approval_status' = 'pending_approval'
    and (v_json->>'requires_approval')::boolean,
    'new estimate without policy requires landlord approval rather than self-approval');

  perform pg_temp.as_user(v_owner);
  perform public.upsert_maintenance_policy(
    p_unit_id => v_unit,
    p_per_request_limit => 0,
    p_self_arrange_limit => 0,
    p_tenant_can_self_arrange => true,
    p_quote_threshold => 0
  );
  perform pg_temp.as_user(v_tenant);
  v_request := pg_temp.make_request(v_tenancy, v_tenant, 'other', 'routine', null, null);
  select public.request_maintenance_approval(v_request) into v_json;
  perform pg_temp.expect_true(v_json->>'approval_status' = 'info_requested',
    'missing amount requests information even at zero-valued limits');

  perform pg_temp.pass_group('missing policy and missing amount remain conservative');
end;
$$;

do $$
declare
  v_checks integer;
begin
  select checks into v_checks from pg_temp.test_state;
  execute 'reset role';
  raise notice 'PASS v2 maintenance rules transactional checks: % groups', v_checks;
end
$$;
rollback;
`;

const container = process.env.SUPABASE_DB_CONTAINER || 'supabase_db_aircnc';
const result = spawnSync('docker', [
  'exec', '-i', container, 'psql', '-U', 'postgres', '-d', 'postgres',
  '-v', 'ON_ERROR_STOP=1',
], { input: sql, encoding: 'utf8' });

if (result.error) {
  console.error(result.error.message);
  process.exit(1);
}
if (result.status !== 0) {
  process.stderr.write(result.stderr || result.stdout || 'psql failed');
  process.exit(result.status || 1);
}
const groups = [...result.stderr.matchAll(/PASS group \d+: ([^\n]+)/g)];
for (const match of groups) console.log(`PASS ${match[1]}`);
const summary = result.stderr.match(/PASS v2 maintenance rules[^\n]*/);
console.log((summary ? summary[0].replace(/^NOTICE:\s*/, '') : `PASS ${groups.length} groups`));
