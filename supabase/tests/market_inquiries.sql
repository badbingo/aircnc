-- Marketplace inquiry isolation, lifecycle and idempotency. Rolls everything back.
\set ON_ERROR_STOP on
begin;
set local search_path = public, auth, extensions;

create temporary table inquiry_results(name text primary key, ok boolean not null, detail text) on commit drop;
create temporary table inquiry_fixtures(key text primary key, id uuid) on commit drop;
grant all on inquiry_results, inquiry_fixtures to authenticated, anon;

create or replace function pg_temp.become(p_uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub',p_uid,'role','authenticated')::text, true);
  execute 'set local role authenticated';
end; $$;
create or replace function pg_temp.back_postgres() returns void language plpgsql as $$
begin reset role; perform set_config('request.jwt.claims','',true); end; $$;
create or replace function pg_temp.check_true(p_name text,p_ok boolean,p_detail text default '')
returns void language plpgsql security definer as $$
begin insert into inquiry_results values(p_name,coalesce(p_ok,false),left(p_detail,800))
on conflict(name) do update set ok=excluded.ok,detail=excluded.detail; end; $$;
create or replace function pg_temp.inquiry_record() returns jsonb
language sql stable security definer as $$
 select to_jsonb(q) from public.market_inquiries q
 where q.id=(select id from inquiry_fixtures where key='inquiry');
$$;
create or replace function pg_temp.inquiry_message_count() returns bigint
language sql stable security definer as $$
 select count(*) from public.market_inquiry_messages m
 where m.inquiry_id=(select id from inquiry_fixtures where key='inquiry');
$$;
create or replace function pg_temp.inquiry_tenancy_count() returns bigint
language sql stable security definer as $$
 select count(*) from public.tenancies
 where property_id='40000000-0000-0000-0000-000000002201';
$$;
create or replace function pg_temp.expect_inquiry_error(p_name text,p_expected text,p_sql text)
returns void language plpgsql as $$
declare v_message text; v_state text;
begin
  begin execute p_sql;
  exception when others then
    get stacked diagnostics v_message=message_text,v_state=returned_sqlstate;
    perform pg_temp.check_true(p_name,v_message like '%'||p_expected||'%',v_state||': '||v_message);
    return;
  end;
  perform pg_temp.check_true(p_name,false,'statement unexpectedly succeeded');
end; $$;

select pg_temp.back_postgres();
insert into auth.users(id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at) values
 ('30000000-0000-0000-0000-000000002201','00000000-0000-0000-0000-000000000001','authenticated','authenticated','inquiry-owner@test.invalid','x',now(),now(),now()),
 ('30000000-0000-0000-0000-000000002202','00000000-0000-0000-0000-000000000001','authenticated','authenticated','inquiry-applicant@test.invalid','x',now(),now(),now()),
 ('30000000-0000-0000-0000-000000002203','00000000-0000-0000-0000-000000000001','authenticated','authenticated','inquiry-outsider@test.invalid','x',now(),now(),now()),
 ('30000000-0000-0000-0000-000000002204','00000000-0000-0000-0000-000000000001','authenticated','authenticated','inquiry-second@test.invalid','x',now(),now(),now())
on conflict(id) do nothing;
insert into public.properties(id,owner_id,name,layout_mode,city,state,country)
values ('40000000-0000-0000-0000-000000002201','30000000-0000-0000-0000-000000002201','Inquiry Synthetic','multi_unit','Openville','TS','US');
insert into public.units(id,property_id,name)
values ('50000000-0000-0000-0000-000000002201','40000000-0000-0000-0000-000000002201','A');
insert into public.listings(id,property_id,unit_id,status,title,rent_amount,rent_currency,area_summary)
values ('60000000-0000-0000-0000-000000002201','40000000-0000-0000-0000-000000002201','50000000-0000-0000-0000-000000002201','draft','Inquiry Synthetic Home',2400,'USD','Openville, TS');

select pg_temp.become('30000000-0000-0000-0000-000000002202');
select pg_temp.expect_inquiry_error('cannot start inquiry on draft listing','listing_not_available', $$
 select public.start_market_inquiry('60000000-0000-0000-0000-000000002201','Is it available?','74000000-0000-0000-0000-000000002201')
$$);
select pg_temp.back_postgres();
update public.listings set status='published', published_at=now(), last_published_at=now(), published_version=1
where id='60000000-0000-0000-0000-000000002201';

select pg_temp.become('30000000-0000-0000-0000-000000002201');
select pg_temp.expect_inquiry_error('landlord cannot inquire about own listing','landlord_cannot_inquire_about_own_listing', $$
 select public.start_market_inquiry('60000000-0000-0000-0000-000000002201','Self inquiry','74000000-0000-0000-0000-000000002209')
$$);

select pg_temp.become('30000000-0000-0000-0000-000000002202');
with started as (
 select public.start_market_inquiry('60000000-0000-0000-0000-000000002201','Is it available?','74000000-0000-0000-0000-000000002201') as row
)
insert into inquiry_fixtures select 'inquiry',(row->>'id')::uuid from started;
select pg_temp.back_postgres();
insert into inquiry_fixtures select 'first_message',id from public.market_inquiry_messages
where client_message_id='74000000-0000-0000-0000-000000002201';
select pg_temp.become('30000000-0000-0000-0000-000000002202');
select pg_temp.check_true('start creates applicant conversation with public summary only', (
 pg_temp.inquiry_record()->>'applicant_id'='30000000-0000-0000-0000-000000002202'
 and pg_temp.inquiry_record()->>'status'='waiting_landlord'
 and pg_temp.inquiry_record()->>'listing_title'='Inquiry Synthetic Home'
 and pg_temp.inquiry_record()->>'area_summary'='Openville, TS'
) and (select row->>'viewer_role' from (
 select public.get_market_inquiry((select id from inquiry_fixtures where key='inquiry')) as row
) s)='applicant');

select pg_temp.expect_inquiry_error('participant cannot directly insert inquiry message','permission denied', $$
 insert into public.market_inquiry_messages(inquiry_id,sender_id,client_message_id,body)
 values ((select id from inquiry_fixtures where key='inquiry'),auth.uid(),gen_random_uuid(),'bypass')
$$);
select pg_temp.expect_inquiry_error('participant cannot directly select inquiry table','permission denied', $$
 select applicant_id from public.market_inquiries where id=(select id from inquiry_fixtures where key='inquiry')
$$);

select pg_temp.become('30000000-0000-0000-0000-000000002203');
select pg_temp.expect_inquiry_error('outsider cannot read inquiry','market inquiry not found or access denied', $$
 select public.get_market_inquiry((select id from inquiry_fixtures where key='inquiry'))
$$);
select pg_temp.expect_inquiry_error('outsider cannot list messages','market inquiry not found or access denied', $$
 select public.list_market_inquiry_messages((select id from inquiry_fixtures where key='inquiry'))
$$);
select pg_temp.expect_inquiry_error('outsider cannot send message','market inquiry not found or access denied', $$
 select public.send_market_inquiry_message((select id from inquiry_fixtures where key='inquiry'),'intrusion','74000000-0000-0000-0000-000000002203',false)
$$);
select pg_temp.check_true('outsider list contains no conversation', jsonb_array_length(public.list_market_inquiries('all'))=0);

select pg_temp.become('30000000-0000-0000-0000-000000002201');
select pg_temp.check_true('landlord listing includes conversation without applicant identity', (
 select jsonb_array_length(public.list_market_inquiries('landlord'))=1
) and (
 select coalesce(bool_and(not (row ? 'applicant_id') and not (row ? 'property_id') and not (row ? 'unit_id')),true)
 from jsonb_array_elements(public.list_market_inquiries('landlord')) row
));
select pg_temp.check_true('landlord has one unread applicant message', (
 select row->>'unread_count' from (
  select public.get_market_inquiry((select id from inquiry_fixtures where key='inquiry')) row
 ) s
)='1');
select public.mark_market_inquiry_read((select id from inquiry_fixtures where key='inquiry'));
select pg_temp.check_true('landlord read receipt clears unread', (
 select row->>'unread_count' from (
  select public.get_market_inquiry((select id from inquiry_fixtures where key='inquiry')) row
 ) s
)='0');

with sent as (
 select public.send_market_inquiry_message((select id from inquiry_fixtures where key='inquiry'),'Yes, when would you like to see it?','74000000-0000-0000-0000-000000002202',false) row
)
insert into inquiry_fixtures select 'reply',(row->>'id')::uuid from sent;
select pg_temp.check_true('landlord reply moves status to waiting applicant',
 pg_temp.inquiry_record()->>'status'='waiting_applicant');

select pg_temp.become('30000000-0000-0000-0000-000000002202');
select pg_temp.check_true('applicant sees landlord reply as unread before opening', (
 select row->>'unread_count' from (
  select public.get_market_inquiry((select id from inquiry_fixtures where key='inquiry')) row
 ) s
)='1', (
 select row::text from (
  select public.get_market_inquiry((select id from inquiry_fixtures where key='inquiry')) row
 ) s
));
select public.mark_market_inquiry_read((select id from inquiry_fixtures where key='inquiry'));
with replay as (
 select public.send_market_inquiry_message((select id from inquiry_fixtures where key='inquiry'),'Is it available?','74000000-0000-0000-0000-000000002201',false) row
)
select pg_temp.check_true('same client message replay returns existing message', (
 select row->>'id' from replay
)=(select id::text from inquiry_fixtures where key='first_message'));
select pg_temp.become('30000000-0000-0000-0000-000000002201');
with replay as (
 select public.send_market_inquiry_message((select id from inquiry_fixtures where key='inquiry'),'Yes, when would you like to see it?','74000000-0000-0000-0000-000000002202',false) row
)
select pg_temp.check_true('landlord replay returns saved reply without another row', (
 select row->>'id' from replay
)=(select id::text from inquiry_fixtures where key='reply') and pg_temp.inquiry_message_count()=2);
select pg_temp.check_true('idempotent replay keeps exactly two messages',
 pg_temp.inquiry_message_count()=2);
select pg_temp.become('30000000-0000-0000-0000-000000002202');
select pg_temp.expect_inquiry_error('same client id cannot be reused with another body','client_message_id_reused_with_different_content', $$
 select public.send_market_inquiry_message((select id from inquiry_fixtures where key='inquiry'),'Changed body','74000000-0000-0000-0000-000000002201',false)
$$);

select public.close_market_inquiry((select id from inquiry_fixtures where key='inquiry'));
select pg_temp.expect_inquiry_error('closed inquiry blocks ordinary message','market_inquiry_closed', $$
 select public.send_market_inquiry_message((select id from inquiry_fixtures where key='inquiry'),'One more question','74000000-0000-0000-0000-000000002205',false)
$$);
select pg_temp.expect_inquiry_error('start listing entry cannot bypass closed conversation','market_inquiry_closed', $$
 select public.start_market_inquiry('60000000-0000-0000-0000-000000002201','One more question','74000000-0000-0000-0000-000000002205')
$$);
select public.send_market_inquiry_message((select id from inquiry_fixtures where key='inquiry'),'Please reopen this chat','74000000-0000-0000-0000-000000002206',true);
select pg_temp.check_true('explicit reopen clears closure and restores waiting landlord', (
 pg_temp.inquiry_record()->>'status'='waiting_landlord'
 and pg_temp.inquiry_record()->'closed_at'='null'::jsonb
 and pg_temp.inquiry_record()->'closed_by'='null'::jsonb
));
select pg_temp.check_true('inquiry grants no tenancy or property management role', (
 pg_temp.inquiry_tenancy_count()=0
) and not authz.can_manage_scope(
 '40000000-0000-0000-0000-000000002201','50000000-0000-0000-0000-000000002201',auth.uid()
));

select pg_temp.back_postgres();
update public.listings set status='paused' where id='60000000-0000-0000-0000-000000002201';
select pg_temp.become('30000000-0000-0000-0000-000000002204');
select pg_temp.expect_inquiry_error('paused listing cannot receive new inquiry','listing_not_available', $$
 select public.start_market_inquiry('60000000-0000-0000-0000-000000002201','New question','74000000-0000-0000-0000-000000002207')
$$);
select pg_temp.become('30000000-0000-0000-0000-000000002202');
select pg_temp.check_true('paused listing does not interrupt existing conversation', (
 select row->>'id' is not null from (
  select public.send_market_inquiry_message((select id from inquiry_fixtures where key='inquiry'),'Existing question continues','74000000-0000-0000-0000-000000002208',false) row
 ) s
));

select pg_temp.back_postgres();
do $$
declare v_failed text;
begin
  select string_agg(name || ': ' || coalesce(detail,''), '; ') into v_failed
  from inquiry_results where not ok;
  if v_failed is not null then
    raise exception 'market inquiry tests failed: %', v_failed;
  end if;
end $$;
select name,ok,detail from inquiry_results order by name;
