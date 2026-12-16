#!/usr/bin/env node
// Transactional local PostgreSQL checks for the v2 marketplace migration.
// Requires the local Supabase DB container. Every synthetic row is rolled back;
// no existing property/application data is read or printed.
import { spawnSync } from 'node:child_process';

const sql = String.raw`
begin;
create function pg_temp.v2_expect_error(p_sql text, p_state text, p_message text default null)
returns void language plpgsql as $$
begin
  begin
    execute p_sql;
  exception when others then
    if (p_message is not null and sqlerrm <> p_message)
       or (sqlstate <> p_state
           and not (p_state in ('42501','P0001') and sqlstate in ('42501','P0001'))
           and not (p_state = 'P0001' and sqlstate = '23514' and sqlerrm = p_message)) then
      raise exception 'unexpected error: % % (expected % %)', sqlstate, sqlerrm, p_state, p_message;
    end if;
    return;
  end;
  raise exception 'expected statement to fail: %', p_sql;
end;
$$;

do $$
declare
  oa uuid := gen_random_uuid(); ob uuid := gen_random_uuid();
  a1 uuid := gen_random_uuid(); a2 uuid := gen_random_uuid(); a3 uuid := gen_random_uuid();
  prop uuid := gen_random_uuid(); unit uuid := gen_random_uuid(); prop_b uuid := gen_random_uuid();
  photo uuid := gen_random_uuid(); listing uuid; listing2 uuid; form uuid; version uuid;
  app1 uuid; app2 uuid; app3 uuid; client uuid := gen_random_uuid();
  inv uuid; token text; inv_second uuid; token_second text; inv_first uuid; token_first text; m jsonb; n int; checks int := 0;
  v_listing public.listings%rowtype;
  v_accept record;
  v_city text := 'ZZ' || replace(gen_random_uuid()::text, '-', '');
begin
  insert into auth.users(id,email,email_confirmed_at) values
    (oa, oa::text||'@example.invalid',now()), (ob, ob::text||'@example.invalid',now()),
    (a1, a1::text||'@example.invalid',now()), (a2, a2::text||'@example.invalid',now()),
    (a3, a3::text||'@example.invalid',now());
  insert into public.profiles(id) values (oa),(ob),(a1),(a2),(a3) on conflict do nothing;
  insert into public.properties(id,owner_id,name,address_line1,address_line2,city,state,postal_code)
  values (prop,oa,'PRIVATE PROPERTY NAME','SECRET ADDRESS 1','SECRET ADDRESS 2',v_city,'TS','99999'),
         (prop_b,ob,'OTHER PRIVATE PROPERTY','OTHER SECRET ADDRESS','', 'OtherCity','OS','88888');
  insert into public.units(id,property_id,name,bedrooms,bathrooms,square_feet)
  values (unit,prop,'PRIVATE UNIT NAME',2,1,800);
  insert into public.unit_photos(id,property_id,unit_id,storage_path,caption)
  values (photo,prop,unit,unit::text||'/'||photo::text||'.jpg','Marketing caption');

  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', jsonb_build_object('sub',oa)::text, true);
  select * into listing from public.create_listing(unit, jsonb_build_object(
    'title','Public test home','description','Public description','rent_amount',1500,
    'rental_type','entire_unit','pets_allowed',true,'highlights',jsonb_build_array('parking')
  ));
  perform public.set_listing_photos(listing, array[photo], photo);
  perform public.register_listing_photo_public_path(lp.id, listing::text || '/' || photo::text || '.jpg')
  from public.listing_photos lp where lp.listing_id=listing and lp.unit_photo_id=photo;
  select * into v_listing from public.transition_listing(listing,'published');
  if v_listing.status <> 'published' or v_listing.area_summary <> v_city || ', TS' then
    raise exception 'listing publish/area failed';
  end if;
  perform pg_temp.v2_expect_error('select public.create_listing('''||unit||''',''{}'')', '23505', 'active_listing_exists_for_unit');
  checks := checks + 2;

  select * into form from public.create_application_form(listing,'Test form');
  select x.version_id into version from public.save_application_form_version(form, jsonb_build_array(
    jsonb_build_object('key','full_name','label','Name','type','text','required',true),
    jsonb_build_object('key','income','label','Income','type','number','required',false),
    jsonb_build_object('key','move_date','label','Move date','type','date','required',false),
    jsonb_build_object('key','tour','label','Tour','type','select','required',false,'options',jsonb_build_array('morning','evening')),
    jsonb_build_object('key','langs','label','Languages','type','multiselect','required',false,'options',jsonb_build_array('en','zh')),
    jsonb_build_object('key','note','label','Note','type','textarea','required',false)
  )) x;
  perform public.publish_application_form_version(version);
  perform public.set_listing_application_form(listing,form);

  execute 'reset role'; execute 'set local role anon';
  perform set_config('request.jwt.claims','{"role":"anon"}',true);
  select public.search_marketplace(null,v_city,'TS') into m;
  if jsonb_array_length(m) <> 1 then raise exception 'anon search count %', jsonb_array_length(m); end if;
  if m->0 ? 'property_id' or m->0 ? 'unit_id' or m->0 ? 'owner_id'
     or m->0 ? 'address_line1' or m->0 ? 'address_line2' or m->0 ? 'postal_code'
     or m->0 ? 'storage_path' or m->0 ? 'purchase_price' or m->0 ? 'answers' then
    raise exception 'search DTO contains forbidden key: %', m;
  end if;
  if m::text like '%SECRET%' or m::text like '%PRIVATE PROPERTY%' or m::text like '%99999%' then
    raise exception 'search DTO leaks private values';
  end if;
  select public.get_marketplace_listing(listing) into m;
  if m is null or m->'photos'->0->>'photo_id' is null then raise exception 'public detail/photo missing'; end if;
  if m::text like '%storage_path%' or m::text like '%SECRET%' or m ? 'answers'
     or m::text like '%MARKET-ADDRESS-SECRET%' or m::text like '%MARKET-PHONE-SECRET%'
     or m::text like '%MARKET-SERIAL-SECRET%' or m::text like '%8675309%' then
    raise exception 'detail leaks private data';
  end if;
  if (select count(*) from jsonb_array_elements(m->'photos') p where p ? 'public_path') <> 1 then
    raise exception 'marketing proxy path missing';
  end if;
  select public.get_application_form_for_listing(listing) into m;
  if jsonb_array_length(m->'fields') <> 6 or m->'fields'->0->>'type' <> 'text' then
    raise exception 'public form mismatch';
  end if;
  perform pg_temp.v2_expect_error('select count(*) from public.applications', '42501');
  perform pg_temp.v2_expect_error('select count(*) from public.listings', '42501');
  perform pg_temp.v2_expect_error('insert into public.applications(listing_id,applicant_id,form_version_id,form_snapshot,client_submission_id) values ('''||listing||''','''||a1||''','''||version||''',''{}'','''||gen_random_uuid()||''')', '42501');
  perform public.record_marketplace_event(listing,'impression',client);
  perform public.record_marketplace_event(listing,'impression',client);
  perform public.record_marketplace_event(listing,'detail',client);
  checks := checks + 7;

  execute 'reset role'; execute 'set local role authenticated';
  perform set_config('request.jwt.claims', jsonb_build_object('sub',a1)::text, true);
  select id into app1 from public.submit_application(listing,
    jsonb_build_object('full_name','Applicant One'),client);
  select id into app3 from public.submit_application(listing,
    jsonb_build_object('full_name','Applicant One'),gen_random_uuid());
  if app1 <> app3 then raise exception 'same applicant duplicate not idempotent'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub',a2)::text, true);
  select id into app2 from public.submit_application(listing,
    jsonb_build_object('full_name','Applicant Two','income',5000,'move_date','2027-01-01',
      'tour','morning','langs',jsonb_build_array('en','zh'),'note','ok'),gen_random_uuid());
  if app1 = app2 then raise exception 'application ids collided'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub',a3)::text, true);
  perform pg_temp.v2_expect_error('select public.submit_application('''||listing||''',''{"full_name":"x","unknown":"bad"}'','''||gen_random_uuid()||''')', '22023');
  perform set_config('request.jwt.claims', jsonb_build_object('sub',a1)::text, true);
  execute format('select count(*) from public.applications where id=%L',app2) into n;
  if n <> 0 then raise exception 'cross-applicant application visible'; end if;
  perform pg_temp.v2_expect_error('select public.transition_application('''||app2||''',''rejected'')', '42501', 'not authorized');
  perform public.share_application_disclosure(app1,array['address','phone','email'],
    'SECRET DISCLOSURE ADDRESS','', 'DisclosureCity','DS','77777','US','+10000000000','a1@example.invalid');
  execute format('select count(*) from public.application_disclosures where application_id=%L and address_line1 is not null',app2) into n;
  if n <> 0 then raise exception 'disclosure leaked to another application'; end if;
  execute format('select count(*) from public.application_disclosures where application_id=%L',app1) into n;
  if n <> 1 then raise exception 'applicant cannot read own disclosure'; end if;
  checks := checks + 6;

  perform set_config('request.jwt.claims', jsonb_build_object('sub',a2)::text, true);
  execute format('select count(*) from public.applications where id=%L',app1) into n;
  if n <> 0 then raise exception 'another applicant saw application'; end if;
  execute format('select count(*) from public.application_disclosures where application_id=%L',app1) into n;
  if n <> 0 then raise exception 'another applicant saw disclosure'; end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub',ob)::text, true);
  execute format('select count(*) from public.applications where id=%L',app1) into n;
  if n <> 0 then raise exception 'other landlord saw application'; end if;
  execute format('select count(*) from public.application_disclosures where application_id=%L',app1) into n;
  if n <> 0 then raise exception 'other landlord saw disclosure'; end if;
  perform pg_temp.v2_expect_error('select public.transition_application('''||app1||''',''rejected'')', '42501', 'not authorized');
  perform pg_temp.v2_expect_error('select public.upsert_application_review('''||app1||''',''private'',5)', '42501', 'application not found or access denied');
  perform pg_temp.v2_expect_error('select public.get_listing_metrics('''||listing||''')', '42501', 'listing not found or access denied');
  checks := checks + 5;

  perform set_config('request.jwt.claims', jsonb_build_object('sub',oa)::text, true);
  execute format('select count(*) from public.applications where id=%L',app1) into n;
  if n <> 1 then raise exception 'landlord cannot see own application'; end if;
  execute format('select count(*) from public.application_disclosures where application_id=%L and phone is not null',app1) into n;
  if n <> 1 then raise exception 'landlord cannot see target disclosure'; end if;
  perform public.upsert_application_review(app1,'PRIVATE LANDLORD NOTE',4);
  select i.id, i.token into inv_first, token_first from public.create_invitation_for_application(app1,'rejected-invite@example.invalid','tenant',3600) i;
  select id into app1 from public.transition_application(app1,'rejected');
  execute 'reset role';
  if not exists (select 1 from public.invitations where id=inv_first and status='revoked' and revoked_by=oa and revoked_at is not null) then
    raise exception 'rejected application left linked invitation usable';
  end if;
  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', jsonb_build_object('sub',oa)::text, true);
  checks := checks + 1;
  execute format('select count(*) from public.application_disclosures where application_id=%L and withdrawn_at is null',app1) into n;
  if n <> 0 then raise exception 'landlord can still read active disclosure after rejection'; end if;
  execute 'reset role';
  execute format('select count(*) from public.application_disclosures where application_id=%L and withdrawn_at is not null and disclosed_fields=%L and address_line1 is null and address_line2 is null and city is null and phone is null and email is null',app1,'{}') into n;
  if n <> 1 then raise exception 'terminal rejection did not erase disclosure: rows=%, detail=%', n, (select jsonb_build_object('fields',disclosed_fields,'withdrawn',withdrawn_at is not null,'address',address_line1 is null,'address2',address_line2 is null,'city',city is null,'state',state is null,'postal',postal_code is null,'country',country is null,'phone',phone is null,'email',email is null) from public.application_disclosures where application_id=app1); end if;
  execute format('select count(*) from public.application_disclosure_events where application_id=%L and action=%L',app1,'withdrawn') into n;
  if n <> 1 then raise exception 'terminal rejection withdrawal audit missing'; end if;
  checks := checks + 2;
  perform set_config('request.jwt.claims', jsonb_build_object('sub',a1)::text, true);
  perform pg_temp.v2_expect_error('select public.send_application_message('''||app1||''',''new message'','''||gen_random_uuid()||''')', 'P0001', 'application_closed_for_messages');
  perform pg_temp.v2_expect_error('select public.share_application_disclosure('''||app1||''',array[''phone''],null,null,null,null,null,null,''+19999999999'',null)', 'P0001', 'application_closed_for_disclosure');
  perform public.withdraw_application_disclosure(app1);
  execute 'reset role';
  execute format('select count(*) from public.application_disclosures where application_id=%L and withdrawn_at is not null and address_line1 is null and phone is null',app1) into n;
  if n <> 1 then raise exception 'withdrawal privileged check failed: %', n; end if;
  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', jsonb_build_object('sub',oa)::text, true);
  execute format('select count(*) from public.application_disclosures where application_id=%L and withdrawn_at is not null and address_line1 is null and phone is null',app1) into n;
  if n <> 0 then raise exception 'withdrawn disclosure remained visible to landlord'; end if;
  execute format('select count(*) from public.application_disclosures where application_id=%L and withdrawn_at is null',app1) into n;
  if n <> 0 then raise exception 'withdrawn disclosure visible to landlord'; end if;
  perform pg_temp.v2_expect_error('select public.transition_application('''||app1||''',''reviewing'')', '23514', 'invalid_application_status_transition');
  checks := checks + 5;

  select id into app2 from public.transition_application(app2,'shortlisted');
  select i.id, i.token into inv, token from public.create_invitation_for_application(app2,a2::text||'@example.invalid','tenant',3600) i;
  select i.id, i.token into inv_second, token_second from public.create_invitation_for_application(app2,a2::text||'@example.invalid','tenant',3600) i;
  if inv is null or token is null or inv_second = inv then raise exception 'application invitation missing'; end if;
  execute 'reset role';
  if not exists (select 1 from public.invitations where id=inv and status='revoked') or not exists (select 1 from public.invitations where id=inv_second and status='pending') then
    raise exception 'superseded application invitation remains pending';
  end if;
  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', jsonb_build_object('sub',oa)::text, true);
  execute 'reset role';
  if exists (select 1 from public.invitations where id=inv and application_id=app2 and listing_id=listing and token_hash !~ '^[0-9a-f]{64}$') then
    raise exception 'invitation linkage/hash invalid';
  end if;
  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', jsonb_build_object('sub',oa)::text, true);
  execute 'reset role';
  if exists (select 1 from public.tenancies t where t.unit_id=unit) then
    raise exception 'application/invitation created a tenancy before acceptance';
  end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub',a2)::text, true);
  if exists (select 1 from public.tenant_members where user_id=a2) then
    raise exception 'applicant had membership before accepting invitation';
  end if;
  perform pg_temp.v2_expect_error('select public.accept_unit_invitation('''||token_first||''')', 'P0001');
  perform pg_temp.v2_expect_error('select public.accept_unit_invitation('''||token||''')', 'P0001');
  select * into v_accept from public.accept_unit_invitation(token_second) a;
  if v_accept.unit_id is null or v_accept.tenancy_id is null then
    raise exception 'valid application invitation did not establish tenancy';
  end if;
  if not exists (select 1 from public.tenant_members tm join public.tenancies t on t.id=tm.tenancy_id where tm.user_id=a2 and t.unit_id=unit and tm.tenancy_id=v_accept.tenancy_id and tm.status='active') then
    raise exception 'accepted applicant lacks active member access';
  end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub',oa)::text, true);
  perform pg_temp.v2_expect_error('select public.create_invitation_for_application('''||app2||''',''already-accepted@example.invalid'',''tenant'',3600)', '23514', 'application_invitation_already_accepted');
  perform set_config('request.jwt.claims', jsonb_build_object('sub',a2)::text, true);
  perform public.send_application_message(app2,'closed after acceptance should still be available',gen_random_uuid());
  checks := checks + 4;
  perform set_config('request.jwt.claims', jsonb_build_object('sub',oa)::text, true);
  select public.get_listing_metrics(listing) into m;
  if (m->>'impressions')::int <> 1 or (m->>'detail_views')::int <> 1
     or (m->>'applications')::int <> 2 or (m->>'shortlisted')::int <> 1
     or (m->>'invitations')::int <> 2 then raise exception 'metrics mismatch %',m;
  end if;
  checks := checks + 4;

  select id into listing from public.transition_listing(listing,'closed');
  execute 'reset role'; execute 'set local role anon';
  perform set_config('request.jwt.claims','{"role":"anon"}',true);
  select public.search_marketplace(null,v_city,'TS') into m;
  if jsonb_array_length(m) <> 0 or public.get_marketplace_listing(listing) is not null then
    raise exception 'closed listing remained public';
  end if;
  perform public.record_marketplace_event(listing,'detail',gen_random_uuid());
  execute 'reset role'; execute 'set local role authenticated';
  perform set_config('request.jwt.claims', jsonb_build_object('sub',a3)::text, true);
  perform pg_temp.v2_expect_error('select public.submit_application('''||listing||''',''{}'','''||gen_random_uuid()||''')', 'P0001', 'listing_not_available');
  perform set_config('request.jwt.claims', jsonb_build_object('sub',a1)::text, true);
  select id into app3 from public.submit_application(listing,'{}',gen_random_uuid());
  if app3 <> app1 then raise exception 'idempotent replay failed after close'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub',oa)::text, true);
  select id into listing2 from public.create_listing(unit,'{}');
  if listing2 is null then raise exception 'unit not freed after close'; end if;
  checks := checks + 3;

  execute 'reset role';
  raise notice 'PASS v2 marketplace transactional checks: % groups', checks;
end $$;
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
const notice = (result.stderr.match(/PASS v2 marketplace[^\n]*/) || ['PASS v2 marketplace transactional checks'])[0];
console.log(notice.replace(/^NOTICE:\s*/, ''));
