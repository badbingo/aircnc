-- Repeatable, non-destructive Task 2 scope/RLS/RPC checks.
-- Run with psql -v ON_ERROR_STOP=1 -1 -f this-file.
-- Everything, including synthetic auth.users, is rolled back.

\set ON_ERROR_STOP on
begin;
set local search_path = public, auth, extensions;

create temporary table scope_test_results (
  id integer generated always as identity,
  name text not null,
  ok boolean not null,
  detail text
) on commit drop;
create temporary table scope_fixtures (
  key text primary key,
  id uuid,
  token text
) on commit drop;
grant all on scope_test_results, scope_fixtures to authenticated, anon;

create or replace function pg_temp.become(p_uid uuid)
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end;
$$;

create or replace function pg_temp.back_postgres()
returns void language plpgsql as $$
begin
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
end;
$$;

create or replace function pg_temp.check_true(
  p_name text, p_condition boolean, p_detail text default ''
) returns void language plpgsql security definer as $$
begin
  insert into scope_test_results(name, ok, detail)
  values (p_name, coalesce(p_condition, false), left(p_detail, 1000));
end;
$$;

create or replace function pg_temp.expect_success(
  p_name text, p_sql text
) returns void language plpgsql as $$
declare v_state text; v_message text; v_rows integer;
begin
  begin
    execute p_sql;
    get diagnostics v_rows = row_count;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate, v_message = message_text;
    perform pg_temp.check_true(p_name, false, v_state || ': ' || v_message);
    return;
  end;
  perform pg_temp.check_true(p_name, v_rows > 0, 'rows=' || coalesce(v_rows,0));
end;
$$;

create or replace function pg_temp.expect_scope_error(
  p_name text, p_sql text
) returns void language plpgsql as $$
declare
  v_state text;
  v_message text;
begin
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate, v_message = message_text;
    -- 23514/23503 are scope invariants; 42501/42P01 may be authorization or
    -- missing SQL. Undefined table/column/function (42P01/42703/42883) are
    -- explicitly rejected below rather than counted as security passes.
    if v_state in ('23514', '23503', '42501', 'P0002')
       and v_message !~* '(column .* does not exist|function .* does not exist|relation .* does not exist|null value in column|violates not-null constraint)' then
      perform pg_temp.check_true(p_name, true, v_state || ': ' || v_message);
    else
      perform pg_temp.check_true(p_name, false, v_state || ': ' || v_message);
    end if;
    return;
  end;
  perform pg_temp.check_true(p_name, false, 'statement unexpectedly succeeded');
end;
$$;

create or replace function pg_temp.expect_invalid_parameter(
  p_name text, p_sql text
) returns void language plpgsql as $$
declare v_state text; v_message text;
begin
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate, v_message = message_text;
    perform pg_temp.check_true(
      p_name,
      v_state = '22023'
        and v_message !~* '(column .* does not exist|function .* does not exist|relation .* does not exist)',
      v_state || ': ' || v_message
    );
    return;
  end;
  perform pg_temp.check_true(p_name, false, 'statement unexpectedly succeeded');
end;
$$;

-- Fixed IDs make reruns readable; transaction rollback removes every row.
select pg_temp.back_postgres();
insert into auth.users (id, instance_id, aud, role, email, encrypted_password,
  email_confirmed_at, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'owner@scope.test', 'x', now(), now(), now()),
  ('00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'tenant-a@scope.test', 'x', now(), now(), now()),
  ('00000000-0000-0000-0000-000000000103', '00000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'tenant-b@scope.test', 'x', now(), now(), now()),
  ('00000000-0000-0000-0000-000000000104', '00000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'outsider@scope.test', 'x', now(), now(), now()),
  ('00000000-0000-0000-0000-000000000105', '00000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'whole@scope.test', 'x', now(), now(), now()),
  ('00000000-0000-0000-0000-000000000106', '00000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'other-owner@scope.test', 'x', now(), now(), now())
on conflict (id) do nothing;

insert into public.profiles(id) select id from auth.users where email like '%@scope.test' on conflict (id) do nothing;

insert into public.properties(id, owner_id, name, layout_mode, city, state, country)
values
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000101', 'Whole Home', 'whole_home', 'Testville', 'TS', 'US'),
  ('10000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000101', 'Multi Home', 'multi_unit', 'Testville', 'TS', 'US'),
  ('10000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000106', 'Other Property', 'multi_unit', 'Elsewhere', 'TS', 'US');

insert into public.units(id, property_id, name)
values
  ('20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000002', 'A'),
  ('20000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000002', 'B'),
  ('20000000-0000-0000-0000-000000000003', '10000000-0000-0000-0000-000000000003', 'Other');

-- ---------------------------------------------------------------------------
-- Structural invariants and direct writes.
-- ---------------------------------------------------------------------------
select pg_temp.expect_scope_error('whole_home rejects unit on asset', $$
  insert into public.property_assets(property_id, unit_id, brand, category)
  values ('10000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001', 'bad', 'other')
$$);
select pg_temp.expect_scope_error('cross-property asset unit rejected', $$
  insert into public.property_assets(property_id, unit_id, brand, category)
  values ('10000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000003', 'bad', 'other')
$$);
select pg_temp.expect_scope_error('multi_unit listing requires unit', $$
  insert into public.listings(property_id, unit_id, created_by)
  values ('10000000-0000-0000-0000-000000000002', null, '00000000-0000-0000-0000-000000000101')
$$);
with inserted as (
  insert into public.property_assets(property_id, unit_id, brand, category)
  values ('10000000-0000-0000-0000-000000000001', null, 'Whole fridge', 'appliance')
  returning 1
)
select pg_temp.check_true('whole_home property asset inserted', (select count(*) from inserted) = 1);
with inserted as (
  insert into public.property_assets(property_id, unit_id, brand, category) values
    ('10000000-0000-0000-0000-000000000002', null, 'Common boiler', 'appliance'),
    ('10000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000001', 'A fridge', 'appliance'),
    ('10000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000002', 'B fridge', 'appliance')
  returning 1
)
select pg_temp.check_true('multi_unit common/A/B assets inserted', (select count(*) = 3 from inserted));
with inserted as (
  insert into public.maintenance_plans(property_id, unit_id, title, next_due_on, created_by) values
    ('10000000-0000-0000-0000-000000000001', null, 'Whole filter', current_date + 30, '00000000-0000-0000-0000-000000000101'),
    ('10000000-0000-0000-0000-000000000002', null, 'Common filter', current_date + 30, '00000000-0000-0000-0000-000000000101'),
    ('10000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000001', 'A filter', current_date + 30, '00000000-0000-0000-0000-000000000101'),
    ('10000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000002', 'B filter', current_date + 30, '00000000-0000-0000-0000-000000000101')
  returning 1
)
select pg_temp.check_true('common/A/B plans and whole plan inserted', (select count(*) = 4 from inserted));
with inserted as (
  insert into public.unit_photos(property_id, unit_id, storage_path, caption, shared_with_tenants) values
    ('10000000-0000-0000-0000-000000000002', null, 'common/a.jpg', 'common', true),
    ('10000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000001', 'a/a.jpg', 'a', true),
    ('10000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000002', 'b/b.jpg', 'b', true)
  returning 1
)
select pg_temp.check_true('common/A/B photos inserted', (select count(*) = 3 from inserted));
with inserted as (
  insert into public.unit_photos(property_id, unit_id, storage_path, caption, shared_with_tenants)
  values ('10000000-0000-0000-0000-000000000001', null, 'whole/home.jpg', 'whole home', true)
  returning 1
)
select pg_temp.check_true('whole_home property photo inserted without unit', (select count(*) = 1 from inserted));

-- Active tenancies: A, B and a property-level tenancy.
insert into public.tenancies(id, property_id, unit_id, status, starts_on)
values
  ('30000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000001', 'active', current_date - 30),
  ('30000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000002', 'active', current_date - 30),
  ('30000000-0000-0000-0000-000000000003', '10000000-0000-0000-0000-000000000002', null, 'active', current_date - 30),
  ('30000000-0000-0000-0000-000000000004', '10000000-0000-0000-0000-000000000001', null, 'active', current_date - 30);
insert into public.tenant_members(tenancy_id, user_id, role, status, joined_at) values
  ('30000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000102', 'tenant', 'active', now() - interval '20 days'),
  ('30000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000103', 'tenant', 'active', now() - interval '20 days'),
  ('30000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000105', 'tenant', 'active', now() - interval '20 days'),
  ('30000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-000000000105', 'tenant', 'active', now() - interval '20 days');

-- One request per scope, owned by landlord for stable direct RLS checks.
insert into public.maintenance_requests(id, property_id, unit_id, tenancy_id,
  created_by, client_request_id, category, description, status, last_event_at)
values
  ('40000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', null, null, '00000000-0000-0000-0000-000000000101', '50000000-0000-0000-0000-000000000001', 'other', 'whole request', 'submitted', now()),
  ('40000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000002', null, null, '00000000-0000-0000-0000-000000000101', '50000000-0000-0000-0000-000000000002', 'other', 'common request', 'submitted', now()),
  ('40000000-0000-0000-0000-000000000003', '10000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000001', '30000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000102', '50000000-0000-0000-0000-000000000003', 'other', 'A request', 'submitted', now()),
  ('40000000-0000-0000-0000-000000000004', '10000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000002', '30000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000103', '50000000-0000-0000-0000-000000000004', 'other', 'B request', 'submitted', now());

-- ---------------------------------------------------------------------------
-- Authenticated RLS and RPC visibility.
-- ---------------------------------------------------------------------------
select pg_temp.become('00000000-0000-0000-0000-000000000101');
select pg_temp.check_true('owner membership remains one property context with two real Unit summaries', (
  select count(*) from public.memberships
  where property_id='10000000-0000-0000-0000-000000000002'
) = 1 and (
  select count(*) from public.memberships
  where property_id='10000000-0000-0000-0000-000000000002'
    and unit_id is null
    and jsonb_array_length(unit_summaries) = 2
) = 1 and (
  select count(*) from public.memberships
  where property_id='10000000-0000-0000-0000-000000000002'
    and unit_summaries @> jsonb_build_array(jsonb_build_object('id','20000000-0000-0000-0000-000000000001'))
    and unit_summaries @> jsonb_build_array(jsonb_build_object('id','20000000-0000-0000-0000-000000000002'))
) = 1);
select pg_temp.check_true('whole-home membership has one empty summary array and no synthetic Unit', (
  select count(*) from public.memberships
  where property_id='10000000-0000-0000-0000-000000000001'
) = 1 and (
  select unit_id is null and unit_summaries = '[]'::jsonb from public.memberships
  where property_id='10000000-0000-0000-0000-000000000001'
));
select pg_temp.check_true('owner sees common/A/B assets', (select count(*) from public.property_assets where property_id='10000000-0000-0000-0000-000000000002') = 3);
select pg_temp.expect_success('owner submits common request via RPC', $$
  select public.submit_landlord_maintenance_request(
    null, gen_random_uuid(), 'other', 'owner common', 'routine', null, '[]'::jsonb,
    '10000000-0000-0000-0000-000000000002'
  )
$$);
select pg_temp.check_true('owner list RPC returns all 4 multi-property requests', (
  select count(*) from jsonb_array_elements(public.list_maintenance_requests(null, '10000000-0000-0000-0000-000000000002'))
) = 4);
select pg_temp.check_true('owner list RPC unit A returns only A', (
  select count(*) from jsonb_array_elements(public.list_maintenance_requests('20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000002'))
) = 1);
select pg_temp.check_true('owner explicit property_all includes shared and every unit', (
  select count(*) from jsonb_array_elements(public.list_maintenance_requests(
    null, '10000000-0000-0000-0000-000000000002', 'property_all'))
) = 4);
select pg_temp.check_true('owner explicit public returns only null-unit rows', (
  select count(*) from jsonb_array_elements(public.list_maintenance_requests(
    null, '10000000-0000-0000-0000-000000000002', 'public'))
) = 2);
select pg_temp.check_true('owner explicit unit with null id means property/public only', (
  select count(*) from jsonb_array_elements(public.list_maintenance_requests(
    null, '10000000-0000-0000-0000-000000000002', 'unit'))
) = 2);
select pg_temp.expect_invalid_parameter('invalid explicit maintenance scope rejected', $$
  select public.list_maintenance_requests(null, '10000000-0000-0000-0000-000000000002', 'all_units_without_property')
$$);

select pg_temp.become('00000000-0000-0000-0000-000000000102');
select pg_temp.check_true('tenant A membership still exposes only its own real Unit', (
  select count(*) from public.memberships where role='tenant'
) = 1 and (
  select unit_id from public.memberships where role='tenant' limit 1
) = '20000000-0000-0000-0000-000000000001' and (
  select unit_summaries is null from public.memberships where role='tenant' limit 1
));
select pg_temp.check_true('tenant A request context limited to A',
  authz.can_read_maintenance_request('40000000-0000-0000-0000-000000000003')
  and not authz.can_read_maintenance_request('40000000-0000-0000-0000-000000000004')
  and not authz.can_read_maintenance_request('40000000-0000-0000-0000-000000000002'));
select pg_temp.check_true('tenant A cannot read B request RPC', public.get_maintenance_request('40000000-0000-0000-0000-000000000004') is null);
select pg_temp.check_true('tenant A cannot read common request RPC', public.get_maintenance_request('40000000-0000-0000-0000-000000000002') is null);
select pg_temp.check_true('tenant A list RPC returns only A', (
  select coalesce(count(*),0) from jsonb_array_elements(public.list_maintenance_requests(null, '10000000-0000-0000-0000-000000000002'))
) = 1);
select pg_temp.check_true('tenant A property_all still returns only A', (
  select coalesce(count(*),0) from jsonb_array_elements(public.list_maintenance_requests(
    null, '10000000-0000-0000-0000-000000000002', 'property_all'))
) = 1);
select pg_temp.check_true('tenant A sees only own shared photos', (select count(*) from public.unit_photos where property_id='10000000-0000-0000-0000-000000000002') = 1);
select pg_temp.expect_scope_error('tenant A cannot insert B asset', $$
  insert into public.property_assets(property_id, unit_id, brand, category)
  values ('10000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000002', 'stolen', 'other')
$$);
select pg_temp.expect_scope_error('tenant A cannot insert common plan', $$
  insert into public.maintenance_plans(property_id, unit_id, title, next_due_on)
  values ('10000000-0000-0000-0000-000000000002', null, 'stolen', current_date)
$$);

select pg_temp.become('00000000-0000-0000-0000-000000000105');
select pg_temp.check_true('property tenant reads null-scope request via RPC', public.get_maintenance_request('40000000-0000-0000-0000-000000000002') is not null);
select pg_temp.check_true('property tenant list includes common only', (
  select count(*) from jsonb_array_elements(public.list_maintenance_requests(null, '10000000-0000-0000-0000-000000000002'))
) = 2);

select pg_temp.become('00000000-0000-0000-0000-000000000104');
select pg_temp.check_true('outsider sees no assets', not exists(select 1 from public.property_assets));
select pg_temp.check_true('outsider list RPC empty', jsonb_array_length(public.list_maintenance_requests(null, null)) = 0);
select pg_temp.check_true('outsider cannot read request RPC', public.get_maintenance_request('40000000-0000-0000-0000-000000000003') is null);
select pg_temp.expect_scope_error('outsider cannot insert asset', $$
  insert into public.property_assets(property_id, unit_id, brand, category)
  values ('10000000-0000-0000-0000-000000000002', null, 'bad', 'other')
$$);
select pg_temp.expect_scope_error('outsider landlord submit denied', $$
  select public.submit_landlord_maintenance_request(null, gen_random_uuid(), 'other', 'bad',
    'routine', null, '[]'::jsonb, '10000000-0000-0000-0000-000000000002')
$$);

-- ---------------------------------------------------------------------------
-- Invitations and messages: exercise real RPC, not only table constraints.
-- ---------------------------------------------------------------------------
select pg_temp.become('00000000-0000-0000-0000-000000000101');
with created as (
  select * from public.create_unit_invitation(
    '10000000-0000-0000-0000-000000000001', null, 'whole@scope.test', 3600
  )
)
insert into scope_fixtures(key,id,token)
select 'whole_invitation', id, token from created;
select pg_temp.check_true('owner creates whole_home property invitation',
  exists(select 1 from scope_fixtures where key='whole_invitation' and id is not null));
select pg_temp.expect_scope_error('forged null invitation for multi_unit rejected', $$
  insert into public.invitations(property_id, unit_id, invited_by, email, token_hash, expires_at)
  values ('10000000-0000-0000-0000-000000000002', null, '00000000-0000-0000-0000-000000000101',
          'forged@scope.test', repeat('a',64), now()+interval '1 hour')
$$);

select pg_temp.become('00000000-0000-0000-0000-000000000105');
select pg_temp.check_true('whole_home tenancy inserted directly with null unit', exists(
  select 1 from public.tenancies where id='30000000-0000-0000-0000-000000000004' and unit_id is null
));
select pg_temp.expect_success('whole_home tenant sends null-unit message', $$
  select public.send_message('30000000-0000-0000-0000-000000000004',
    '60000000-0000-0000-0000-000000000003', 'whole hello')
$$);
select pg_temp.become('00000000-0000-0000-0000-000000000101');
with updated as (
  update public.properties
  set bedrooms = 3.5, bathrooms = 2, square_feet = 1800
  where id = '10000000-0000-0000-0000-000000000001'
  returning id, bedrooms, bathrooms, square_feet
)
select pg_temp.check_true('whole-home property facts persist on property row',
  (select bedrooms from updated) = 3.5
  and (select bathrooms from updated) = 2
  and (select square_feet from updated) = 1800);
select pg_temp.expect_scope_error('invalid whole-home bedroom rejected', $$
  update public.properties set bedrooms = 51
  where id = '10000000-0000-0000-0000-000000000001'
$$);
select pg_temp.expect_scope_error('invalid whole-home area rejected', $$
  update public.properties set square_feet = 0
  where id = '10000000-0000-0000-0000-000000000001'
$$);
select pg_temp.become('00000000-0000-0000-0000-000000000104');
with unchanged as (
  update public.properties set bedrooms = 4
  where id = '10000000-0000-0000-0000-000000000001'
  returning id
)
select pg_temp.check_true('outsider property-fact update affects zero rows',
  not exists(select 1 from unchanged));
select pg_temp.become('00000000-0000-0000-0000-000000000101');
with updated as (
  update public.units set usage_mode='rented', status='occupied'
  where id='20000000-0000-0000-0000-000000000002'
  returning usage_mode, status
)
select pg_temp.check_true('owner records manually rented Unit with coherent legacy status', (
  select usage_mode from updated
) = 'rented' and (select status from updated) = 'occupied');
select pg_temp.check_true('outsider property-fact update did not change value',
  (select bedrooms from public.properties
   where id = '10000000-0000-0000-0000-000000000001') = 3.5);
with inserted as (
  insert into public.units(property_id, name, bedrooms, bathrooms, square_feet, status, usage_mode)
  values ('10000000-0000-0000-0000-000000000002', 'New returning Unit', 2, 1.5, 900,
          'available', 'rental_ready')
  returning id, property_id, name, bedrooms, bathrooms, square_feet
)
select pg_temp.check_true('owner creates Unit with RETURNING under SELECT RLS',
  (select count(*) from inserted) = 1
  and (select property_id from inserted) = '10000000-0000-0000-0000-000000000002'
  and (select name from inserted) = 'New returning Unit'
  and (select bedrooms from inserted) = 2
  and (select bathrooms from inserted) = 1.5
  and (select square_feet from inserted) = 900);
select pg_temp.become('00000000-0000-0000-0000-000000000104');
select pg_temp.expect_scope_error('outsider cannot create Unit', $$
  insert into public.units(property_id, name)
  values ('10000000-0000-0000-0000-000000000002', 'Outsider Unit')
  returning id, property_id, name
$$);
select pg_temp.become('00000000-0000-0000-0000-000000000101');
with inserted as (
  insert into public.maintenance_plans(property_id, unit_id, title, next_due_on, created_by)
  values ('10000000-0000-0000-0000-000000000001', null, 'Whole owner plan',
          current_date + 60, auth.uid())
  returning 1
)
select pg_temp.check_true('whole_home landlord creates property maintenance plan',
  (select count(*) from inserted)=1);
select pg_temp.expect_success('whole_home landlord submits property request', $$
  select public.submit_landlord_maintenance_request(
    null, gen_random_uuid(), 'other', 'whole rpc', 'routine', null, '[]'::jsonb,
    '10000000-0000-0000-0000-000000000001')
$$);
select pg_temp.become('00000000-0000-0000-0000-000000000105');
with accepted as (
  select * from public.accept_unit_invitation((select token from scope_fixtures where key='whole_invitation'))
), stored as (
  insert into scope_fixtures(key,id)
  select 'accepted_tenancy', tenancy_id from accepted
  returning 1
)
select pg_temp.check_true('whole_home accepts null-unit invitation with property result',
  (select count(*) from stored)=1
  and (select property_id from accepted)='10000000-0000-0000-0000-000000000001'
  and (select unit_id from accepted) is null);
select pg_temp.back_postgres();
select pg_temp.check_true('accepted whole-home invitation created matching null-unit tenancy', exists(
  select 1 from public.invitations i
  join public.tenant_members tm on tm.user_id='00000000-0000-0000-0000-000000000105' and tm.status='active'
  join public.tenancies t on t.id=tm.tenancy_id
  where i.id=(select id from scope_fixtures where key='whole_invitation')
    and t.id=(select id from scope_fixtures where key='accepted_tenancy')
    and i.status='accepted' and i.accepted_by=tm.user_id
    and t.property_id=i.property_id and t.unit_id is null and t.status='active'
));

-- ---------------------------------------------------------------------------
-- Messages inherit property/unit from their tenancy.
-- ---------------------------------------------------------------------------
select pg_temp.become('00000000-0000-0000-0000-000000000105');
select pg_temp.check_true('whole_home tenant reads only own property photos', (
  select count(*) from public.unit_photos
  where property_id='10000000-0000-0000-0000-000000000001' and unit_id is null
    and shared_with_tenants
) = 1);
with submitted as (
  select * from public.submit_maintenance_request(
    '30000000-0000-0000-0000-000000000004', gen_random_uuid(), 'other',
    'whole home tenant request', 'routine', null, '[]'::jsonb)
)
select pg_temp.check_true('whole_home tenant submits request without unit input',
  nullif((select * from submitted)->>'id','') is not null);
select pg_temp.check_true('whole_home tenant request inherits null unit and property', exists(
  select 1 from jsonb_array_elements(
    public.list_maintenance_requests(null, '10000000-0000-0000-0000-000000000001')
  ) r
  where r->>'description'='whole home tenant request'
    and r->>'property_id'='10000000-0000-0000-0000-000000000001'
    and r->>'unit_id' is null
));
select pg_temp.expect_success('property tenant sends null-unit message', $$
  select public.send_message('30000000-0000-0000-0000-000000000004',
    '60000000-0000-0000-0000-000000000001', 'common hello')
$$);
select pg_temp.check_true('property tenant reads null-unit messages', (
  select count(*) from public.get_messages('30000000-0000-0000-0000-000000000004', null, 50)
) >= 1);
select pg_temp.expect_scope_error('property tenant cannot send into A tenancy', $$
  select public.send_message('30000000-0000-0000-0000-000000000001',
    '60000000-0000-0000-0000-000000000002', 'cross unit')
$$);
select pg_temp.become('00000000-0000-0000-0000-000000000101');
select pg_temp.expect_success('whole_home landlord replies in null-unit tenancy', $$
  select public.send_message('30000000-0000-0000-0000-000000000004',
    '60000000-0000-0000-0000-000000000001', 'whole home reply')
$$);
select pg_temp.check_true('whole_home landlord and tenant read both messages', (
  select count(*) from jsonb_array_elements(
    public.get_messages('30000000-0000-0000-0000-000000000004', null, 50)->'messages')
) >= 2);
select pg_temp.become('00000000-0000-0000-0000-000000000105');
select pg_temp.check_true('whole_home tenant reads landlord reply', exists(
  select 1 from jsonb_array_elements(
    public.get_messages('30000000-0000-0000-0000-000000000004', null, 50)->'messages') m
  where m->>'body'='whole home reply'
));

-- ---------------------------------------------------------------------------
-- Listings/applications inherit and enforce the same property scope.
-- ---------------------------------------------------------------------------
select pg_temp.become('00000000-0000-0000-0000-000000000101');
insert into public.units(id,property_id,name)
values ('20000000-0000-0000-0000-000000000006','10000000-0000-0000-0000-000000000002','Vacant listing C');
select pg_temp.expect_scope_error('owner cannot create listing for other property', $$
  select public.create_listing('20000000-0000-0000-0000-000000000003', '{}'::jsonb,
    '10000000-0000-0000-0000-000000000003')
$$);
with created as (
  select * from public.create_listing('20000000-0000-0000-0000-000000000006', '{}'::jsonb,
    '10000000-0000-0000-0000-000000000002')
), stored as (
  insert into scope_fixtures(key,id) select 'listing_a', id from created returning 1
)
select pg_temp.check_true('A listing created with inherited property/unit',
  (select count(*) from stored)=1
  and (select property_id from created)='10000000-0000-0000-0000-000000000002'
  and (select unit_id from created)='20000000-0000-0000-0000-000000000006');
select pg_temp.expect_success('owner saves A listing', $$
  select public.save_listing((select id from scope_fixtures where key='listing_a'),
    '{"title":"A test home","rent_amount":1000}'::jsonb)
$$);
select pg_temp.expect_success('owner publishes A listing with generated form', $$
  select public.transition_listing((select id from scope_fixtures where key='listing_a'), 'published')
$$);
select pg_temp.become('00000000-0000-0000-0000-000000000102');
with submitted as (
  select * from public.submit_application(
    (select id from scope_fixtures where key='listing_a'), '{}'::jsonb,
    '70000000-0000-0000-0000-000000000001')
), stored as (
  insert into scope_fixtures(key,id) select 'application_a', id from submitted returning 1
)
select pg_temp.check_true('tenant A application inherits listing property/unit',
  (select count(*) from stored)=1
  and (select property_id from submitted)='10000000-0000-0000-0000-000000000002'
  and (select unit_id from submitted)='20000000-0000-0000-0000-000000000006');

select pg_temp.back_postgres();
with inserted as (
  insert into public.applications(
    listing_id, applicant_id, form_version_id, form_snapshot, client_submission_id,
    property_id, unit_id)
  select l.id, '00000000-0000-0000-0000-000000000104', v.id, '{}'::jsonb,
    '70000000-0000-0000-0000-000000000002',
    '10000000-0000-0000-0000-000000000003', '20000000-0000-0000-0000-000000000003'
  from public.listings l
  join public.application_form_versions v on v.form_id=l.application_form_id and v.status='published'
  where l.id=(select id from scope_fixtures where key='listing_a')
  order by v.version desc limit 1
  returning property_id, unit_id
)
select pg_temp.check_true('application spoofed cross-property scope normalized to listing',
  (select property_id from inserted)='10000000-0000-0000-0000-000000000002'
  and (select unit_id from inserted)='20000000-0000-0000-0000-000000000006');
with inserted as (
  insert into public.applications(
    listing_id, applicant_id, form_version_id, form_snapshot, client_submission_id,
    property_id, unit_id)
  select l.id, '00000000-0000-0000-0000-000000000106', v.id, '{}'::jsonb,
    '70000000-0000-0000-0000-000000000003',
    '10000000-0000-0000-0000-000000000002', null
  from public.listings l
  join public.application_form_versions v on v.form_id=l.application_form_id and v.status='published'
  where l.id=(select id from scope_fixtures where key='listing_a')
  order by v.version desc limit 1
  returning property_id, unit_id
)
select pg_temp.check_true('application null unit normalized from multi-unit listing',
  (select property_id from inserted)='10000000-0000-0000-0000-000000000002'
  and (select unit_id from inserted)='20000000-0000-0000-0000-000000000006');

-- Use a separate vacant whole-home property for marketing; the original has
-- an active tenancy for the message and RLS checks above.
select pg_temp.back_postgres();
insert into public.properties(id,owner_id,name,layout_mode,city,state,country)
values ('10000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000101','Whole Vacant','whole_home','Testville','TS','US');
-- Resident invitation access uses an active, undated tenancy. It is not a
-- formal lease and must not suppress marketing for the same home.
insert into public.tenancies(id,property_id,unit_id,status)
values ('30000000-0000-0000-0000-000000000005','10000000-0000-0000-0000-000000000005',null,'active');

-- A whole-home listing/application stays at property scope without a Unit row.
select pg_temp.become('00000000-0000-0000-0000-000000000101');
with created as (
  select * from public.create_listing(null, '{}'::jsonb, '10000000-0000-0000-0000-000000000005')
), stored as (
  insert into scope_fixtures(key,id) select 'listing_whole', id from created returning 1
)
select pg_temp.check_true('whole_home listing created with null unit',
  (select count(*) from stored)=1
  and (select property_id from created)='10000000-0000-0000-0000-000000000005'
  and (select unit_id from created) is null);
select pg_temp.expect_success('owner saves whole-home listing', $$
  select public.save_listing((select id from scope_fixtures where key='listing_whole'),
    '{"title":"Whole test home","rent_amount":2000}'::jsonb)
$$);
select pg_temp.expect_success('owner publishes whole-home listing', $$
  select public.transition_listing((select id from scope_fixtures where key='listing_whole'), 'published')
$$);
select pg_temp.become('00000000-0000-0000-0000-000000000104');
with submitted as (
  select * from public.submit_application(
    (select id from scope_fixtures where key='listing_whole'), '{}'::jsonb,
    '70000000-0000-0000-0000-000000000004')
), stored as (
  insert into scope_fixtures(key,id) select 'application_whole', id from submitted returning 1
)
select pg_temp.check_true('whole_home application inherits null unit and property',
  (select count(*) from stored)=1
  and (select property_id from submitted)='10000000-0000-0000-0000-000000000005'
  and (select unit_id from submitted) is null);

select pg_temp.become('00000000-0000-0000-0000-000000000101');
with created as (
  select * from public.create_invitation_for_application(
    (select id from scope_fixtures where key='application_whole'),
    'outsider@scope.test'
  )
), stored as (
  insert into scope_fixtures(key,id,token)
  select 'application_whole_invitation', id, token from created returning 1
)
select pg_temp.check_true('whole_home application invitation created at property scope',
  (select count(*) from stored)=1
  and (select unit_id from created) is null
  and (select application_id from created)=(select id from scope_fixtures where key='application_whole'));
select pg_temp.become('00000000-0000-0000-0000-000000000104');
with accepted as (
  select * from public.accept_unit_invitation(
    (select token from scope_fixtures where key='application_whole_invitation')
  )
), stored as (
  insert into scope_fixtures(key,id)
  select 'application_accepted_tenancy', tenancy_id from accepted returning 1
)
select pg_temp.check_true('accepted whole-home application invitation returns null unit',
  (select count(*) from stored)=1
  and (select property_id from accepted)='10000000-0000-0000-0000-000000000005'
  and (select unit_id from accepted) is null);
select pg_temp.back_postgres();
select pg_temp.check_true('accepted whole-home application created matching null-unit tenancy', exists(
  select 1 from public.invitations i
  join public.tenant_members tm on tm.user_id='00000000-0000-0000-0000-000000000104' and tm.status='active'
  join public.tenancies t on t.id=tm.tenancy_id
  where i.id=(select id from scope_fixtures where key='application_whole_invitation')
    and t.id=(select id from scope_fixtures where key='application_accepted_tenancy')
    and i.status='accepted' and i.accepted_by=tm.user_id
    and t.property_id=i.property_id and t.unit_id is null and t.status='active'
));
select pg_temp.check_true('accepted application invitation closes whole-home marketing', exists(
  select 1 from public.listings
  where id=(select id from scope_fixtures where key='listing_whole')
    and status='rented' and rented_at is not null
));
select pg_temp.expect_scope_error('accepted application-invitation tenancy blocks new applications', $$
  insert into public.applications(id,listing_id,applicant_id,form_version_id,form_snapshot,answers,client_submission_id,status)
  values ('63000000-0000-0000-0000-000000000099',
    (select id from scope_fixtures where key='listing_whole'),
    '00000000-0000-0000-0000-000000000106',
    '62000000-0000-0000-0000-000000000001','{"fields":[]}'::jsonb,'{}'::jsonb,
    '73000000-0000-0000-0000-000000000099','new')
$$);
select pg_temp.expect_scope_error('accepted application-invitation tenancy blocks new inquiries', $$
  insert into public.market_inquiries(listing_id,applicant_id,listing_title)
  values ((select id from scope_fixtures where key='listing_whole'),
    '00000000-0000-0000-0000-000000000106','Whole test home')
$$);
select pg_temp.expect_scope_error('leased whole-home listing cannot be republished', $$
  update public.listings set status='published'
  where id=(select id from scope_fixtures where key='listing_whole')
$$);
update public.tenant_members set status='removed'
where tenancy_id=(select id from scope_fixtures where key='application_accepted_tenancy')
  and user_id='00000000-0000-0000-0000-000000000104';
select pg_temp.expect_scope_error('removed applicant membership does not make lease informal', $$
  update public.listings set status='published'
  where id=(select id from scope_fixtures where key='listing_whole')
$$);

-- A tenant cannot read another tenancy conversation.
select pg_temp.become('00000000-0000-0000-0000-000000000102');
select pg_temp.expect_scope_error('A cannot read B messages', $$
  select public.get_messages('30000000-0000-0000-0000-000000000002', null, 50)
$$);
select pg_temp.expect_scope_error('A cannot read property-level messages', $$
  select public.get_messages('30000000-0000-0000-0000-000000000004', null, 50)
$$);

-- A forged legacy NULL invitation for a multi-unit property must not become
-- an acceptance path into the common tenancy, even if inserted by a definer.
select pg_temp.back_postgres();
set session_replication_role = replica;
insert into public.invitations(id, property_id, unit_id, invited_by, email, token_hash, expires_at)
values ('80000000-0000-0000-0000-000000000099',
        '10000000-0000-0000-0000-000000000002', null,
        '00000000-0000-0000-0000-000000000101', 'whole@scope.test',
        encode(digest('forged-null-token', 'sha256'), 'hex'), now() + interval '1 hour');
set session_replication_role = origin;
select pg_temp.become('00000000-0000-0000-0000-000000000105');
select pg_temp.expect_scope_error('accept forged multi-unit NULL invitation rejected', $$
  select * from public.accept_unit_invitation('forged-null-token')
$$);

-- ---------------------------------------------------------------------------
-- Real storage.objects rows and home-photos policies. Paths are:
--   <property-id-or-unit-id>/<photo-uuid>.jpg
-- SELECT/DELETE policies join unit_photos, so postgres adds the business row
-- after the owner uploads the object, matching the real two-step workflow.
-- ---------------------------------------------------------------------------
select pg_temp.become('00000000-0000-0000-0000-000000000101');
select pg_temp.expect_success('owner inserts property-namespace photo object', $$
  insert into storage.objects(bucket_id, name, owner, owner_id, metadata)
  values ('home-photos',
    '10000000-0000-0000-0000-000000000001/80000000-0000-0000-0000-000000000001.jpg',
    auth.uid(), auth.uid()::text, '{"mimetype":"image/jpeg","size":123}'::jsonb)
$$);
select pg_temp.expect_success('owner inserts common property-namespace photo object', $$
  insert into storage.objects(bucket_id, name, owner, owner_id, metadata)
  values ('home-photos',
    '10000000-0000-0000-0000-000000000002/80000000-0000-0000-0000-000000000002.jpg',
    auth.uid(), auth.uid()::text, '{"mimetype":"image/jpeg","size":123}'::jsonb)
$$);
select pg_temp.expect_success('owner inserts unit A namespace photo object', $$
  insert into storage.objects(bucket_id, name, owner, owner_id, metadata)
  values ('home-photos',
    '20000000-0000-0000-0000-000000000001/80000000-0000-0000-0000-000000000003.jpg',
    auth.uid(), auth.uid()::text, '{"mimetype":"image/jpeg","size":123}'::jsonb)
$$);
select pg_temp.expect_success('owner inserts unit B namespace photo object', $$
  insert into storage.objects(bucket_id, name, owner, owner_id, metadata)
  values ('home-photos',
    '20000000-0000-0000-0000-000000000002/80000000-0000-0000-0000-000000000004.jpg',
    auth.uid(), auth.uid()::text, '{"mimetype":"image/jpeg","size":123}'::jsonb)
$$);

select pg_temp.back_postgres();
insert into public.unit_photos(property_id, unit_id, storage_path, caption, shared_with_tenants)
values ('10000000-0000-0000-0000-000000000001', null,
  '10000000-0000-0000-0000-000000000001/80000000-0000-0000-0000-000000000001.jpg',
  'whole object', true);
update public.unit_photos set storage_path =
  '10000000-0000-0000-0000-000000000002/80000000-0000-0000-0000-000000000002.jpg'
  where property_id='10000000-0000-0000-0000-000000000002' and unit_id is null;
update public.unit_photos set storage_path =
  '20000000-0000-0000-0000-000000000001/80000000-0000-0000-0000-000000000003.jpg'
  where unit_id='20000000-0000-0000-0000-000000000001';
update public.unit_photos set storage_path =
  '20000000-0000-0000-0000-000000000002/80000000-0000-0000-0000-000000000004.jpg'
  where unit_id='20000000-0000-0000-0000-000000000002';

select pg_temp.become('00000000-0000-0000-0000-000000000101');
select pg_temp.check_true('owner SELECT sees property and unit storage objects', (
  select count(*) from storage.objects
  where bucket_id='home-photos' and (
    name like '10000000-0000-0000-0000-000000000001/%'
    or name like '10000000-0000-0000-0000-000000000002/%'
    or name like '20000000-0000-0000-0000-000000000001/%'
    or name like '20000000-0000-0000-0000-000000000002/%')
) = 4);
select pg_temp.expect_success('owner UPDATEs property-namespace object', $$
  update storage.objects set metadata='{"mimetype":"image/jpeg","size":124}'::jsonb
  where name='10000000-0000-0000-0000-000000000001/80000000-0000-0000-0000-000000000001.jpg'
  returning id
$$);
-- Storage DELETE is intentionally not executed through SQL: current Storage
-- rejects all direct deletes and requires the Storage API. Real API deletion
-- is verified separately with user JWTs; a trigger error is not counted as RLS.

select pg_temp.become('00000000-0000-0000-0000-000000000102');
select pg_temp.check_true('unit A tenant SELECTs only A storage object', (
  select count(*) from storage.objects where bucket_id='home-photos' and (
    name like '10000000-0000-0000-0000-000000000002/%'
    or name like '20000000-0000-0000-0000-000000000001/%'
    or name like '20000000-0000-0000-0000-000000000002/%')
) = 1 and exists (
  select 1 from storage.objects where
    name='20000000-0000-0000-0000-000000000001/80000000-0000-0000-0000-000000000003.jpg'
));
select pg_temp.expect_scope_error('unit A cannot INSERT into B namespace', $$
  insert into storage.objects(bucket_id, name, owner, owner_id)
  values ('home-photos',
    '20000000-0000-0000-0000-000000000002/80000000-0000-0000-0000-000000000011.jpg',
    auth.uid(), auth.uid()::text)
$$);
select pg_temp.expect_scope_error('unit A cannot INSERT into common property namespace', $$
  insert into storage.objects(bucket_id, name, owner, owner_id)
  values ('home-photos',
    '10000000-0000-0000-0000-000000000002/80000000-0000-0000-0000-000000000012.jpg',
    auth.uid(), auth.uid()::text)
$$);
select pg_temp.expect_scope_error('unit A cannot INSERT into other property namespace', $$
  insert into storage.objects(bucket_id, name, owner, owner_id)
  values ('home-photos',
    '20000000-0000-0000-0000-000000000003/80000000-0000-0000-0000-000000000013.jpg',
    auth.uid(), auth.uid()::text)
$$);
with changed as (
  update storage.objects set metadata='{"mimetype":"image/jpeg","size":999}'::jsonb
  where name='20000000-0000-0000-0000-000000000002/80000000-0000-0000-0000-000000000004.jpg'
  returning id
)
select pg_temp.check_true('unit A UPDATE B object affects zero rows', not exists(select 1 from changed));
-- Unit A DELETE on B is exercised through the Storage API, not direct SQL.

select pg_temp.become('00000000-0000-0000-0000-000000000105');
select pg_temp.check_true('property-level tenant SELECTs common but not A storage object', (
  select count(*) from storage.objects where bucket_id='home-photos' and (
    name like '10000000-0000-0000-0000-000000000002/%'
    or name like '20000000-0000-0000-0000-000000000001/%')
) = 1 and exists (
  select 1 from storage.objects where
    name='10000000-0000-0000-0000-000000000002/80000000-0000-0000-0000-000000000002.jpg'
));
select pg_temp.expect_scope_error('property-level tenant cannot INSERT common namespace', $$
  insert into storage.objects(bucket_id, name, owner, owner_id)
  values ('home-photos',
    '10000000-0000-0000-0000-000000000002/80000000-0000-0000-0000-000000000014.jpg',
    auth.uid(), auth.uid()::text)
$$);
select pg_temp.become('00000000-0000-0000-0000-000000000106');
select pg_temp.expect_scope_error('other landlord cannot INSERT owner property namespace', $$
  insert into storage.objects(bucket_id, name, owner, owner_id)
  values ('home-photos',
    '10000000-0000-0000-0000-000000000002/80000000-0000-0000-0000-000000000015.jpg',
    auth.uid(), auth.uid()::text)
$$);
select pg_temp.become('00000000-0000-0000-0000-000000000101');
select pg_temp.expect_success('owner UPDATEs unit A namespace object', $$
  update storage.objects set metadata='{"mimetype":"image/jpeg","size":125}'::jsonb
  where name='20000000-0000-0000-0000-000000000001/80000000-0000-0000-0000-000000000003.jpg'
  returning id
$$);
-- Owner DELETE on unit B is exercised through the Storage API separately.

-- ---------------------------------------------------------------------------
-- Bulk profile sharing is authoritative from the active tenancy, including
-- NULL-unit whole-home/property-level scopes.
-- ---------------------------------------------------------------------------
select pg_temp.back_postgres();
insert into public.profile_items(id, property_id, unit_id, category, title, body, sort_order, created_by)
values
  ('90000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', null,
   'internet', 'Whole internet', 'whole-wifi-code', 1, '00000000-0000-0000-0000-000000000101'),
  ('90000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000001', null,
   'warranty', 'Whole warranty', 'not-in-recommended', 2, '00000000-0000-0000-0000-000000000101'),
  ('90000000-0000-0000-0000-000000000003', '10000000-0000-0000-0000-000000000001', null,
   'financial', 'Whole private finance', 'never-share', 3, '00000000-0000-0000-0000-000000000101'),
  ('90000000-0000-0000-0000-000000000004', '10000000-0000-0000-0000-000000000002',
   '20000000-0000-0000-0000-000000000001', 'internet', 'A internet', 'a-wifi-code', 1,
   '00000000-0000-0000-0000-000000000101'),
  ('90000000-0000-0000-0000-000000000005', '10000000-0000-0000-0000-000000000002',
   '20000000-0000-0000-0000-000000000002', 'internet', 'B internet', 'b-wifi-code', 1,
   '00000000-0000-0000-0000-000000000101'),
  ('90000000-0000-0000-0000-000000000006', '10000000-0000-0000-0000-000000000003',
   '20000000-0000-0000-0000-000000000003', 'internet', 'Other internet', 'other-wifi', 1,
   '00000000-0000-0000-0000-000000000106');
insert into public.unit_photos(id, property_id, unit_id, storage_path, caption, shared_with_tenants)
values ('91000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', null,
        'whole/rental.jpg', 'whole rental photo', true);

select pg_temp.become('00000000-0000-0000-0000-000000000101');
select pg_temp.check_true('whole_home recommended bulk grant handles null unit and skips private',
  public.set_unit_profile_grants(null, '30000000-0000-0000-0000-000000000004', 'recommended') = 2);
select pg_temp.check_true('whole_home recommended grants internet only, never financial', (
  select count(*) = 1 from public.profile_item_grants
  where tenancy_id='30000000-0000-0000-0000-000000000004'
    and revoked_at is null
    and profile_item_id='90000000-0000-0000-0000-000000000001'
    and property_id='10000000-0000-0000-0000-000000000001' and unit_id is null
) and exists (
  select 1 from public.profile_item_grants
  where tenancy_id='30000000-0000-0000-0000-000000000004'
    and profile_item_id='90000000-0000-0000-0000-000000000002'
    and revoked_at is not null
) and not exists (
  select 1 from public.profile_item_grants
  where tenancy_id='30000000-0000-0000-0000-000000000004'
    and profile_item_id='90000000-0000-0000-0000-000000000003'
));
select pg_temp.check_true('whole_home all mode includes warranty but still excludes financial',
  public.set_unit_profile_grants('20000000-0000-0000-0000-000000000001',
    '30000000-0000-0000-0000-000000000004', 'all') = 2);
select public.set_unit_profile_grants(null, '30000000-0000-0000-0000-000000000004', 'none');
select pg_temp.check_true('whole_home none revokes every shareable grant', not exists (
  select 1 from public.profile_item_grants
  where tenancy_id='30000000-0000-0000-0000-000000000004' and revoked_at is null
));
select pg_temp.check_true('A tenancy with forged B p_unit only bulk-grants A',
  public.set_unit_profile_grants('20000000-0000-0000-0000-000000000002',
    '30000000-0000-0000-0000-000000000001', 'all') = 1);
select pg_temp.check_true('A/B mismatch creates no grants for B item', not exists(
  select 1 from public.profile_item_grants
  where tenancy_id='30000000-0000-0000-0000-000000000001'
    and profile_item_id='90000000-0000-0000-0000-000000000005'
));
select pg_temp.become('00000000-0000-0000-0000-000000000106');
select pg_temp.expect_scope_error('other landlord cannot bulk grant to test tenancy', $$
  select public.set_unit_profile_grants(null, '30000000-0000-0000-0000-000000000001', 'all')
$$);
select pg_temp.become('00000000-0000-0000-0000-000000000101');
select pg_temp.expect_scope_error('null tenancy rejected for bulk grants', $$
  select public.set_unit_profile_grants(null, null, 'all')
$$);

-- Re-share whole_home internet before exercising the tenant read model.
select pg_temp.check_true('whole_home re-enable internet for rental read',
  public.set_unit_profile_grants(null, '30000000-0000-0000-0000-000000000004', 'recommended') = 2);
select pg_temp.become('00000000-0000-0000-0000-000000000105');
select pg_temp.check_true('whole_home get_my_rental returns property, null unit, shared item and photo', (
  with rental as (
    select public.get_my_rental('30000000-0000-0000-0000-000000000004') as value
  )
  select (value->'property'->>'id')='10000000-0000-0000-0000-000000000001'
    and value->'unit' = 'null'::jsonb
    and jsonb_array_length(value->'items') = 1
    and value->'items'->0->>'id'='90000000-0000-0000-0000-000000000001'
    and value->'items'->0->>'body'='whole-wifi-code'
    and jsonb_array_length(value->'photos') >= 2
    and exists (
      select 1 from jsonb_array_elements(value->'photos') photo
      where photo->>'id'='91000000-0000-0000-0000-000000000001'
    )
  from rental
));
select pg_temp.check_true('whole_home search returns only granted property item', (
  select count(*) = 1 from public.search_my_rental_items(
    '30000000-0000-0000-0000-000000000004', 'wifi')
));
select pg_temp.check_true('whole_home private financial item is not directly readable',
  not authz.can_read_profile_item('90000000-0000-0000-0000-000000000003'));

select pg_temp.become('00000000-0000-0000-0000-000000000101');
with granted as (
  select * from public.set_profile_item_grant('90000000-0000-0000-0000-000000000004',
    '30000000-0000-0000-0000-000000000001', true, null)
)
select pg_temp.check_true('owner shares A item to A tenancy',
  (select id from granted) is not null and (select revoked_at from granted) is null);
select pg_temp.expect_scope_error('A item cannot be granted to B tenancy directly', $$
  select public.set_profile_item_grant('90000000-0000-0000-0000-000000000004',
    '30000000-0000-0000-0000-000000000002', true, null)
$$);
select pg_temp.become('00000000-0000-0000-0000-000000000102');
select pg_temp.check_true('A rental returns A property/unit/item and no B item', (
  with rental as (
    select public.get_my_rental('30000000-0000-0000-0000-000000000001') as value
  )
  select (value->'property'->>'id')='10000000-0000-0000-0000-000000000002'
    and (value->'unit'->>'id')='20000000-0000-0000-0000-000000000001'
    and jsonb_array_length(value->'items') = 1
    and value->'items'->0->>'id'='90000000-0000-0000-0000-000000000004'
  from rental
));
select pg_temp.check_true('A search finds A wifi only', (
  select count(*) = 1 from public.search_my_rental_items(
    '30000000-0000-0000-0000-000000000001', 'wifi')
));
select pg_temp.expect_scope_error('A cannot search with B tenancy', $$
  select public.search_my_rental_items('30000000-0000-0000-0000-000000000002', 'wifi')
$$);
select pg_temp.check_true('A cannot directly read B or other property profile item',
  not authz.can_read_profile_item('90000000-0000-0000-0000-000000000005')
  and not authz.can_read_profile_item('90000000-0000-0000-0000-000000000006'));

-- Anonymous role must not execute bulk profile grants.
reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);
select pg_temp.expect_scope_error('anon cannot execute bulk profile grants', $$
  select public.set_unit_profile_grants(null, '30000000-0000-0000-0000-000000000004', 'all')
$$);

-- Return to postgres for summary and rollback.
select pg_temp.back_postgres();

-- ---------------------------------------------------------------------------
-- Whole-home house rules: publish/read/confirm without a Unit row.
-- ---------------------------------------------------------------------------
select pg_temp.become('00000000-0000-0000-0000-000000000101');
with published as (
  select public.publish_house_rules(
    null, 'Whole home guide', 'Synthetic whole-home rules.', null,
    '10000000-0000-0000-0000-000000000001') as value
), stored as (
  insert into scope_fixtures(key,id)
  select 'whole_rule', (value->>'id')::uuid from published returning 1
)
select pg_temp.check_true('whole_home landlord publishes null-unit rules',
  (select count(*) from stored)=1
  and (select value->>'unit_id' from published) is null);
select pg_temp.become('00000000-0000-0000-0000-000000000105');
select pg_temp.check_true('whole_home tenant reads property rules', (
  select value->>'current_rule_id' = (select id::text from scope_fixtures where key='whole_rule')
    and value->>'unit_id' is null
    and jsonb_array_length(value->'versions') = 1
  from public.get_house_rules(null, '30000000-0000-0000-0000-000000000004',
    '10000000-0000-0000-0000-000000000001') value
));
select pg_temp.expect_success('whole_home tenant confirms property rules', $$
  select public.confirm_house_rules(
    (select id from scope_fixtures where key='whole_rule'),
    '30000000-0000-0000-0000-000000000004')
$$);
select pg_temp.back_postgres();

-- ---------------------------------------------------------------------------
-- Notification inbox/open/delivery scope. Notifications are emitted through
-- the real definer API, which also creates push/email delivery rows.
-- ---------------------------------------------------------------------------
select pg_temp.back_postgres();
select authz.emit_notification(
  '00000000-0000-0000-0000-000000000101', 'maintenance', 'request_submitted',
  'notification.title.maintenance', 'notification.body.maintenance.submitted',
  'maintenance_request', '40000000-0000-0000-0000-000000000002',
  null, null, 'task7-common-owner');
select authz.emit_notification(
  '00000000-0000-0000-0000-000000000105', 'maintenance', 'request_submitted',
  'notification.title.maintenance', 'notification.body.maintenance.submitted',
  'maintenance_request', '40000000-0000-0000-0000-000000000002',
  null, null, 'task7-common-tenant');
select authz.emit_notification(
  '00000000-0000-0000-0000-000000000102', 'maintenance', 'request_submitted',
  'notification.title.maintenance', 'notification.body.maintenance.submitted',
  'maintenance_request', '40000000-0000-0000-0000-000000000003',
  '30000000-0000-0000-0000-000000000001',
  '20000000-0000-0000-0000-000000000001', 'task7-a-tenant');
select authz.emit_notification(
  '00000000-0000-0000-0000-000000000103', 'maintenance', 'request_submitted',
  'notification.title.maintenance', 'notification.body.maintenance.submitted',
  'maintenance_request', '40000000-0000-0000-0000-000000000003',
  '30000000-0000-0000-0000-000000000001',
  '20000000-0000-0000-0000-000000000001', 'task7-a-misdirected-b');
select authz.emit_notification(
  '00000000-0000-0000-0000-000000000102', 'maintenance', 'request_submitted',
  'notification.title.maintenance', 'notification.body.maintenance.submitted',
  'maintenance_request', '40000000-0000-0000-0000-000000000002',
  null, null, 'task7-common-misdirected-a');

select pg_temp.check_true('emitted notifications inherit exact property/unit scope', (
  select count(*) = 5 from public.notifications
  where event_key like 'task7-%'
    and property_id='10000000-0000-0000-0000-000000000002'
    and (
      (event_key in ('task7-common-owner','task7-common-tenant','task7-common-misdirected-a')
       and unit_id is null and tenancy_id is null)
      or (event_key in ('task7-a-tenant','task7-a-misdirected-b')
          and unit_id='20000000-0000-0000-0000-000000000001'
          and tenancy_id='30000000-0000-0000-0000-000000000001')
    )
));
select authz.emit_notification(
  '00000000-0000-0000-0000-000000000101', 'maintenance', 'request_submitted',
  'notification.title.maintenance', 'notification.body.maintenance.submitted',
  'maintenance_request',
  (select id from public.maintenance_requests
   where property_id='10000000-0000-0000-0000-000000000001'
   order by created_at desc limit 1),
  null, null, 'task7-whole-owner');
insert into scope_fixtures(key,id)
select event_key, id from public.notifications where event_key like 'task7-%'
on conflict (key) do update set id=excluded.id;
select pg_temp.check_true('common owner can_open true without tenancy join',
  authz.notification_can_open(
    (select n from public.notifications n where event_key='task7-common-owner'),
    '00000000-0000-0000-0000-000000000101'));
select pg_temp.check_true('common tenant can_open true only for same null scope',
  authz.notification_can_open(
    (select n from public.notifications n where event_key='task7-common-tenant'),
    '00000000-0000-0000-0000-000000000105')
  and not authz.notification_can_open(
    (select n from public.notifications n where event_key='task7-common-misdirected-a'),
    '00000000-0000-0000-0000-000000000102'));
select pg_temp.check_true('A notification cannot be opened by B or outsider',
  authz.notification_can_open(
    (select n from public.notifications n where event_key='task7-a-tenant'),
    '00000000-0000-0000-0000-000000000102')
  and not authz.notification_can_open(
    (select n from public.notifications n where event_key='task7-a-tenant'),
    '00000000-0000-0000-0000-000000000103')
  and not authz.notification_can_open(
    (select n from public.notifications n where event_key='task7-a-misdirected-b'),
    '00000000-0000-0000-0000-000000000103')
  and not authz.notification_can_open(
    (select n from public.notifications n where event_key='task7-a-tenant'),
    '00000000-0000-0000-0000-000000000104'));

select pg_temp.become('00000000-0000-0000-0000-000000000101');
select pg_temp.check_true('owner inbox exposes property_id and null unit with can_open', exists(
  select 1 from public.get_notification_inbox(100, null, null) v
  where v.id=(select id from scope_fixtures where key='task7-common-owner')
    and v.property_id='10000000-0000-0000-0000-000000000002'
    and v.unit_id is null and v.tenancy_id is null and v.can_open
));
with opened as (
  select * from public.open_notification(
    (select id from scope_fixtures where key='task7-common-owner'))
)
select pg_temp.check_true('owner opens property-level notification successfully',
  (select count(*) from opened)=1
  and (select property_id from opened)='10000000-0000-0000-0000-000000000002'
  and (select unit_id from opened) is null
  and (select can_open from opened));

with opened as (
  select * from public.open_notification(
    (select id from scope_fixtures where key='task7-whole-owner'))
)
select pg_temp.check_true('whole_home notification opens with property and null unit',
  (select count(*) from opened)=1
  and (select property_id from opened)='10000000-0000-0000-0000-000000000001'
  and (select unit_id from opened) is null
  and (select can_open from opened));

select pg_temp.become('00000000-0000-0000-0000-000000000105');
select pg_temp.check_true('common tenant inbox exposes null scope and can_open', exists(
  select 1 from public.get_notification_inbox(100, null, null) v
  where v.id=(select id from scope_fixtures where key='task7-common-tenant')
    and v.property_id='10000000-0000-0000-0000-000000000002'
    and v.unit_id is null and v.can_open
));

select pg_temp.become('00000000-0000-0000-0000-000000000102');
select pg_temp.check_true('A inbox exposes A property/unit and can_open', exists(
  select 1 from public.get_notification_inbox(100, null, null) v
  where v.id=(select id from scope_fixtures where key='task7-a-tenant')
    and v.property_id='10000000-0000-0000-0000-000000000002'
    and v.unit_id='20000000-0000-0000-0000-000000000001'
    and v.tenancy_id='30000000-0000-0000-0000-000000000001'
    and v.can_open
));
select pg_temp.check_true('misdirected common notification listed but cannot_open', exists(
  select 1 from public.get_notification_inbox(100, null, null) v
  where v.id=(select id from scope_fixtures where key='task7-common-misdirected-a')
    and v.property_id='10000000-0000-0000-0000-000000000002'
    and v.unit_id is null and not v.can_open
));
with opened as (
  select * from public.open_notification(
    (select id from scope_fixtures where key='task7-common-misdirected-a'))
)
select pg_temp.check_true('A cannot open common notification without null-scope membership',
  not exists(select 1 from opened));

select pg_temp.become('00000000-0000-0000-0000-000000000103');
select pg_temp.check_true('B inbox does not contain A notification addressed to A', not exists(
  select 1 from public.get_notification_inbox(100, null, null) v
  where v.id=(select id from scope_fixtures where key='task7-a-tenant')
));
select pg_temp.check_true('B misdirected A notification listed but cannot_open', exists(
  select 1 from public.get_notification_inbox(100, null, null) v
  where v.id=(select id from scope_fixtures where key='task7-a-misdirected-b')
    and v.property_id='10000000-0000-0000-0000-000000000002'
    and v.unit_id='20000000-0000-0000-0000-000000000001'
    and not v.can_open
));
with opened as (
  select * from public.open_notification(
    (select id from scope_fixtures where key='task7-a-tenant'))
)
select pg_temp.check_true('B cannot open A notification addressed to A', not exists(select 1 from opened));
with opened as (
  select * from public.open_notification(
    (select id from scope_fixtures where key='task7-a-misdirected-b'))
)
select pg_temp.check_true('B cannot open misdirected A notification', not exists(select 1 from opened));

select pg_temp.back_postgres();
set local role service_role;
with delivery as (
  select * from public.get_notification_delivery((
    select dl.id from public.notification_deliveries dl
    join public.notifications n on n.id=dl.notification_id
    where n.event_key='task7-common-owner' and dl.channel='email'))
)
select pg_temp.check_true('common owner delivery preserves null scope and permits access',
  (select recipient_id from delivery)='00000000-0000-0000-0000-000000000101'
  and (select property_id from delivery)='10000000-0000-0000-0000-000000000002'
  and (select unit_id from delivery) is null
  and (select tenancy_id from delivery) is null
  and (select allowed from delivery)
  and (select suppression_code from delivery) is null);
with delivery as (
  select * from public.get_notification_delivery((
    select dl.id from public.notification_deliveries dl
    join public.notifications n on n.id=dl.notification_id
    where n.event_key='task7-a-tenant' and dl.channel='email'))
)
select pg_temp.check_true('A tenant delivery preserves A unit/property and permits access',
  (select recipient_id from delivery)='00000000-0000-0000-0000-000000000102'
  and (select property_id from delivery)='10000000-0000-0000-0000-000000000002'
  and (select unit_id from delivery)='20000000-0000-0000-0000-000000000001'
  and (select allowed from delivery)
  and (select suppression_code from delivery) is null);
with delivery as (
  select * from public.get_notification_delivery((
    select dl.id from public.notification_deliveries dl
    join public.notifications n on n.id=dl.notification_id
    where n.event_key='task7-a-misdirected-b' and dl.channel='email'))
)
select pg_temp.check_true('misdirected A-to-B delivery keeps A scope and is access_revoked',
  (select recipient_id from delivery)='00000000-0000-0000-0000-000000000103'
  and (select property_id from delivery)='10000000-0000-0000-0000-000000000002'
  and (select unit_id from delivery)='20000000-0000-0000-0000-000000000001'
  and not (select allowed from delivery)
  and (select suppression_code from delivery)='access_revoked');
with delivery as (
  select * from public.get_notification_delivery((
    select dl.id from public.notification_deliveries dl
    join public.notifications n on n.id=dl.notification_id
    where n.event_key='task7-common-misdirected-a' and dl.channel='email'))
)
select pg_temp.check_true('null-unit scope does not bypass delivery access for A',
  (select recipient_id from delivery)='00000000-0000-0000-0000-000000000102'
  and (select property_id from delivery)='10000000-0000-0000-0000-000000000002'
  and (select unit_id from delivery) is null
  and not (select allowed from delivery)
  and (select suppression_code from delivery)='access_revoked');

-- Anonymous role must not read resource tables or execute authenticated RPCs.
reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);
select pg_temp.expect_scope_error('anon asset SELECT denied', $$
  select count(*) from public.property_assets
$$);
select pg_temp.expect_scope_error('anon list maintenance denied', $$
  select public.list_maintenance_requests(null, null)
$$);

-- Return to postgres for summary and rollback.
select pg_temp.back_postgres();
do $$
declare v_failed integer; v_total integer; r record;
begin
  select count(*), count(*) filter (where not ok) into v_total, v_failed from scope_test_results;
  raise notice 'PROPERTY_SCOPE_ASSERTIONS total=% passed=% failed=%', v_total, v_total-v_failed, v_failed;
  if v_failed > 0 then
    for r in select name, detail from scope_test_results where not ok order by id loop
      raise warning 'FAILED_ASSERTION % | %', r.name, coalesce(r.detail, '');
    end loop;
  end if;
  if v_failed > 0 then
    raise exception 'PROPERTY_SCOPE_TEST_FAILED failed=% total=%', v_failed, v_total;
  end if;
end $$;
select id, name, ok, detail from scope_test_results where not ok order by id;
select name, detail from scope_test_results where ok order by id;

-- Explicitly discard every fixture and side effect. ON_ERROR_STOP also
-- disconnects and rolls back if an assertion/error aborts before this line.
rollback;
