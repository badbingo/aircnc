#!/usr/bin/env node
// Transactional local checks for private acquisition/assets, shared photos and
// preventive-plan isolation. Every synthetic row is rolled back.
import { spawnSync } from 'node:child_process';

const sql = String.raw`
begin;
create function pg_temp.v2_expect_error(p_sql text, p_message text)
returns void language plpgsql as $$
begin
  begin execute p_sql;
  exception when insufficient_privilege or check_violation or not_null_violation or foreign_key_violation then
    if p_message is not null and sqlerrm <> p_message then
      raise exception 'unexpected error: % (expected %)', sqlerrm, p_message;
    end if;
    return;
  end;
  raise exception 'expected statement to fail: %', p_sql;
end;
$$;

do $$
declare
  owner uuid := gen_random_uuid(); other uuid := gen_random_uuid(); tenant uuid := gen_random_uuid();
  prop uuid := gen_random_uuid(); unit uuid := gen_random_uuid(); tenancy uuid := gen_random_uuid();
  asset uuid := gen_random_uuid(); photo uuid := gen_random_uuid(); photo2 uuid := gen_random_uuid();
  plan uuid := gen_random_uuid(); member uuid := gen_random_uuid();
  n int; j jsonb; path text;
begin
  insert into auth.users(id,email) values
    (owner,owner::text||'@example.invalid'),(other,other::text||'@example.invalid'),
    (tenant,tenant::text||'@example.invalid');
  insert into public.profiles(id) values (owner),(other),(tenant) on conflict do nothing;
  insert into public.properties(id,owner_id,name,address_line1,city,state,postal_code)
  values (prop,owner,'V2 PRIVATE PROPERTY','V2 ADDRESS SECRET','TestCity','TS','99999');
  insert into public.units(id,property_id,name) values (unit,prop,'V2 UNIT');
  insert into public.tenancies(id,unit_id,status,starts_on) values (tenancy,unit,'active',current_date-1);
  insert into public.tenant_members(id,tenancy_id,user_id,role,status)
  values (member,tenancy,tenant,'tenant','active');

  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', jsonb_build_object('sub',owner)::text, true);
  insert into public.property_private_details(property_id,year_built,purchase_year,purchase_price,private_note)
  values (prop,2004,2019,8675309.25,'V2 PRIVATE NOTE SECRET');
  perform pg_temp.v2_expect_error(
    'update public.property_private_details set purchase_year=2201 where property_id='''||prop||'''',
    'new row for relation "property_private_details" violates check constraint "property_private_purchase_year"'
  );
  perform pg_temp.v2_expect_error(
    'update public.property_private_details set year_built=null, renovated_year=null, purchased_on=null, purchase_year=null, purchase_price=null, lot_square_feet=null, insurance_note='''', tax_note='''', private_note='''', ownership_type=null, ownership_entity='''', parcel_apn='''', insurance_provider='''', insurance_policy_number='''', insurance_coverage_amount=null, insurance_renews_on=null, annual_property_tax=null, hoa_name='''', hoa_amount=null, hoa_frequency=null, mortgage_lender='''', mortgage_monthly_amount=null where property_id='''||prop||'''', null
  );
  update public.properties set rental_intent='not_renting' where id=prop;
  perform pg_temp.v2_expect_error(
    'update public.properties set rental_intent=''weekly'' where id='''||prop||'''', null
  );
  update public.property_private_details set
    ownership_type='trust', ownership_entity='R8 HOLDING TRUST', parcel_apn='R8-APN-001',
    insurance_provider='R8 INSURER', insurance_policy_number='R8-POLICY-SECRET',
    insurance_coverage_amount=750000.50, insurance_renews_on='2027-06-30',
    annual_property_tax=12345.67, hoa_name='R8 HOA', hoa_amount=450.00,
    hoa_frequency='monthly', mortgage_lender='R8 LENDER', mortgage_monthly_amount=3200.25
  where property_id=prop;
  perform set_config('request.jwt.claims', jsonb_build_object('sub',other)::text, true);
  perform pg_temp.v2_expect_error(
    'insert into public.property_private_details(property_id,insurance_provider) values ('''||prop||''',''STOLEN'')', null
  );
  perform set_config('request.jwt.claims', jsonb_build_object('sub',owner)::text, true);
  perform pg_temp.v2_expect_error(
    'update public.property_private_details set insurance_coverage_amount=-1 where property_id='''||prop||'''', null
  );
  perform pg_temp.v2_expect_error(
    'update public.property_private_details set hoa_frequency=''weekly'' where property_id='''||prop||'''', null
  );
  insert into public.property_assets(id,property_id,unit_id,brand,model,serial_number,purchase_price,support_phone)
  values (asset,prop,unit,'V2BRAND','V2MODEL','V2-SERIAL-SECRET',4242.50,'+15550100000');
  reset role;
  insert into storage.buckets(id,name) values ('home-photos','home-photos') on conflict do nothing;
  set local role authenticated;
  perform set_config('request.jwt.claims', jsonb_build_object('sub',owner)::text, true);
  path := unit::text || '/' || photo::text || '.jpg';
  insert into public.unit_photos(id,property_id,unit_id,storage_path,caption,shared_with_tenants)
  values (photo,prop,unit,path,'V2 shared caption',false);
  insert into storage.objects(bucket_id,name,owner,metadata)
  values ('home-photos',path,owner,'{"mimetype":"image/jpeg","size":123}'::jsonb);

  insert into public.maintenance_plans(id,property_id,unit_id,title,interval_value,interval_unit,next_due_on)
  values (plan,prop,unit,'V2 gutter cleaning',6,'month',current_date+3);

  perform set_config('request.jwt.claims', jsonb_build_object('sub',other)::text, true);
  execute format('select count(*) from public.property_private_details where property_id=%L',prop) into n;
  if n <> 0 then raise exception 'other landlord can read private details'; end if;
  execute format('select count(*) from public.property_assets where id=%L',asset) into n;
  if n <> 0 then raise exception 'other landlord can read asset'; end if;
  execute format('select count(*) from public.unit_photos where id=%L',photo) into n;
  if n <> 0 then raise exception 'other landlord can read photo'; end if;
  execute format('select count(*) from public.maintenance_plans where id=%L',plan) into n;
  if n <> 0 then raise exception 'other landlord can read maintenance plan'; end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub',tenant)::text, true);
  execute 'select public.get_my_rental('''||tenancy||''')' into j;
  if j::text like '%V2-SERIAL-SECRET%' or j::text like '%8675309%' or j::text like '%V2 PRIVATE NOTE SECRET%'
     or j::text like '%R8-POLICY-SECRET%' or j::text like '%R8 HOLDING TRUST%' or j::text like '%12345.67%'
     or j::text like '%storage_path%' then
    raise exception 'rental DTO leaks private asset/acquisition data: %', j;
  end if;
  execute format('select count(*) from public.property_private_details where property_id=%L',prop) into n;
  if n <> 0 then raise exception 'tenant can read private details'; end if;
  execute format('select count(*) from public.property_assets where id=%L',asset) into n;
  if n <> 0 then raise exception 'tenant can read asset ledger'; end if;
  execute format('select count(*) from public.maintenance_plans where id=%L',plan) into n;
  if n <> 0 then raise exception 'tenant can read preventive plan'; end if;
  execute format('select jsonb_array_length(public.rental_photos(%L))',tenancy) into n;
  if n <> 0 then
    raise exception 'unshared photo appears in rental photos: uid=% tenant=% photos=%', auth.uid(), tenant, public.rental_photos(tenancy);
  end if;
  execute format('select count(*) from storage.objects where bucket_id=''home-photos'' and name=%L',path) into n;
  if n <> 0 then raise exception 'tenant can read unshared storage object'; end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub',owner)::text, true);
  update public.unit_photos set shared_with_tenants=true where id=photo;
  perform set_config('request.jwt.claims', jsonb_build_object('sub',tenant)::text, true);
  execute format('select jsonb_array_length(public.rental_photos(%L))',tenancy) into n;
  if n <> 1 then raise exception 'shared photo missing from rental photos'; end if;
  execute format('select count(*) from storage.objects where bucket_id=''home-photos'' and name=%L',path) into n;
  if n <> 1 then raise exception 'tenant cannot read shared storage object'; end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub',owner)::text, true);
  update public.unit_photos set shared_with_tenants=false where id=photo;
  perform set_config('request.jwt.claims', jsonb_build_object('sub',tenant)::text, true);
  execute format('select count(*) from storage.objects where bucket_id=''home-photos'' and name=%L',path) into n;
  if n <> 0 then raise exception 'revoked photo remains storage-readable'; end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub',tenant)::text, true);
  perform pg_temp.v2_expect_error('insert into public.property_assets(property_id,unit_id) values ('''||prop||''','''||unit||''')', null);
  perform pg_temp.v2_expect_error('insert into public.maintenance_plans(property_id,unit_id,title,interval_value,interval_unit,next_due_on) values ('''||prop||''','''||unit||''',''x'',1,''month'',current_date)', null);

  raise notice 'PASS v2 property/assets/photo/plan transactional checks';
end $$;
rollback;
`;

const result = spawnSync('docker', ['exec', '-i', 'supabase_db_aircnc', 'psql', '-U', 'postgres', '-d', 'postgres', '-v', 'ON_ERROR_STOP=1'], {
  input: sql, encoding: 'utf8', maxBuffer: 8 * 1024 * 1024,
});
process.stdout.write(result.stdout || '');
process.stderr.write(result.stderr || '');
if (result.error) throw result.error;
process.exit(result.status ?? 1);
