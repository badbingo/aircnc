-- M1 rental offer checks. Everything, including auth users and tokens, rolls back.
-- Run: psql ... -v ON_ERROR_STOP=1 -1 -f supabase/tests/rental_offers.sql
\set ON_ERROR_STOP on
begin;
set local search_path = public, auth, extensions;

create temporary table offer_results(name text primary key, ok boolean not null, detail text) on commit drop;
create temporary table offer_fixtures(key text primary key, id uuid, token text, terms_hash text, rules_hash text) on commit drop;
grant all on offer_results, offer_fixtures to authenticated, anon;

create or replace function pg_temp.become(p_uid uuid)
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end;
$$;
create or replace function pg_temp.back_postgres() returns void language plpgsql as $$
begin reset role; perform set_config('request.jwt.claims', '', true); end; $$;
create or replace function pg_temp.check_true(p_name text, p_ok boolean, p_detail text default '')
returns void language plpgsql security definer as $$
begin insert into offer_results values (p_name, coalesce(p_ok,false), left(p_detail,800))
on conflict (name) do update set ok=excluded.ok, detail=excluded.detail; end; $$;

create or replace function pg_temp.expect_offer_error(p_name text, p_expected text, p_sql text)
returns void language plpgsql as $$
declare v_message text; v_state text;
begin
  begin execute p_sql;
  exception when others then
    get stacked diagnostics v_message=message_text, v_state=returned_sqlstate;
    perform pg_temp.check_true(p_name, v_message like '%'||p_expected||'%', v_state||': '||v_message);
    return;
  end;
  perform pg_temp.check_true(p_name,false,'statement unexpectedly succeeded');
end; $$;

select pg_temp.back_postgres();
insert into auth.users(id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-0000-0000-000000001101','00000000-0000-0000-0000-000000000001','authenticated','authenticated','offer-owner@test.invalid','x',now(),now(),now()),
 ('00000000-0000-0000-0000-000000001102','00000000-0000-0000-0000-000000000001','authenticated','authenticated','offer-tenant@test.invalid','x',now(),now(),now()),
 ('00000000-0000-0000-0000-000000001103','00000000-0000-0000-0000-000000000001','authenticated','authenticated','offer-other@test.invalid','x',now(),now(),now()),
 ('00000000-0000-0000-0000-000000001104','00000000-0000-0000-0000-000000000001','authenticated','authenticated','offer-whole@test.invalid','x',now(),now(),now()),
 ('00000000-0000-0000-0000-000000001105','00000000-0000-0000-0000-000000000001','authenticated','authenticated','offer-legacy@test.invalid','x',now(),now(),now()),
 ('00000000-0000-0000-0000-000000001106','00000000-0000-0000-0000-000000000001','authenticated','authenticated','offer-co-tenant@test.invalid','x',now(),now(),now()),
 ('00000000-0000-0000-0000-000000001107','00000000-0000-0000-0000-000000000001','authenticated','authenticated','offer-conflict@test.invalid','x',now(),now(),now()),
 ('00000000-0000-0000-0000-000000001108','00000000-0000-0000-0000-000000000001','authenticated','authenticated','offer-revoke@test.invalid','x',now(),now(),now()),
 ('00000000-0000-0000-0000-000000001109','00000000-0000-0000-0000-000000000001','authenticated','authenticated','offer-conflict-two@test.invalid','x',now(),now(),now())
on conflict (id) do nothing;
insert into public.profiles(id) select id from auth.users where email like 'offer-%@test.invalid' on conflict do nothing;
insert into public.properties(id,owner_id,name,layout_mode,city,state,country)
values ('10000000-0000-0000-0000-000000001101','00000000-0000-0000-0000-000000001101','Offer Multi','multi_unit','Testville','TS','US'),
       ('10000000-0000-0000-0000-000000001102','00000000-0000-0000-0000-000000001103','Other Owner','whole_home','Elsewhere','TS','US'),
       ('10000000-0000-0000-0000-000000001103','00000000-0000-0000-0000-000000001101','Offer Whole Home','whole_home','Testville','TS','US');
insert into public.units(id,property_id,name)
values ('20000000-0000-0000-0000-000000001101','10000000-0000-0000-0000-000000001101','A'),
       ('20000000-0000-0000-0000-000000001102','10000000-0000-0000-0000-000000001101','B'),
       ('20000000-0000-0000-0000-000000001103','10000000-0000-0000-0000-000000001101','C');

select pg_temp.become('00000000-0000-0000-0000-000000001101');
select pg_temp.expect_offer_error('offer requires rules', 'rental offer requires current house rules', $$
 select * from public.send_rental_offer(
  '10000000-0000-0000-0000-000000001101','20000000-0000-0000-0000-000000001101',
  'offer-tenant@test.invalid','{"monthly_rent":3000,"currency":"USD"}'::jsonb,
  null,null,null,'',604800,'tenant',null)
$$);
-- The failed function also rolls back its rule publication. Publish explicitly.
select public.publish_house_rules(
 '20000000-0000-0000-0000-000000001101','House rules','Please keep common areas clean.','initial',
 '10000000-0000-0000-0000-000000001101');

with sent as (
 select * from public.send_rental_offer(
  '10000000-0000-0000-0000-000000001101','20000000-0000-0000-0000-000000001101',
  'offer-tenant@test.invalid',
  '{"monthly_rent":3000,"currency":"USD","deposit":3000,"starts_on":"2027-01-01","ends_on":"2027-12-31"}'::jsonb,
  null,null,null,'',604800,'tenant',null)
)
insert into offer_fixtures select 'offer', offer_id, token, terms_hash, rules_hash from sent;
select pg_temp.check_true('offer token and hashes returned',
 (select token is not null and length(terms_hash)=64 and length(rules_hash)=64 from offer_fixtures where key='offer'));

select pg_temp.become('00000000-0000-0000-0000-000000001103');
select pg_temp.expect_offer_error('other landlord cannot send offer','not authorized', $$
 select * from public.send_rental_offer(
  '10000000-0000-0000-0000-000000001101','20000000-0000-0000-0000-000000001101',
  'offer-tenant@test.invalid','{}'::jsonb)
$$);

select pg_temp.become('00000000-0000-0000-0000-000000001102');
select pg_temp.expect_offer_error('legacy accept cannot bypass offer confirmation','rental_offer_confirmation_required',
 'select * from public.accept_unit_invitation((select token from offer_fixtures where key=''offer''))');
select pg_temp.expect_offer_error('must explicitly confirm','rental_offer_confirmation_required',
 'select * from public.accept_rental_offer((select token from offer_fixtures where key=''offer''),(select terms_hash from offer_fixtures where key=''offer''),(select rules_hash from offer_fixtures where key=''offer''),false)');
select pg_temp.expect_offer_error('wrong terms hash rejected','rental_offer_terms_changed',
 'select * from public.accept_rental_offer((select token from offer_fixtures where key=''offer''),repeat(''0'',64),(select rules_hash from offer_fixtures where key=''offer''),true)');
select pg_temp.expect_offer_error('wrong rules hash rejected','rental_offer_rules_changed',
 'select * from public.accept_rental_offer((select token from offer_fixtures where key=''offer''),(select terms_hash from offer_fixtures where key=''offer''),repeat(''0'',64),true)');

-- A different authenticated account matching no invitation cannot consume it.
select pg_temp.become('00000000-0000-0000-0000-000000001103');
select pg_temp.expect_offer_error('email mismatch cannot consume offer','invitation_email_mismatch',
 'select * from public.accept_rental_offer((select token from offer_fixtures where key=''offer''),(select terms_hash from offer_fixtures where key=''offer''),(select rules_hash from offer_fixtures where key=''offer''),true)');

-- Use the intended tenant account for success.
select pg_temp.become('00000000-0000-0000-0000-000000001102');
with accepted as (
 select * from public.accept_rental_offer(
  (select token from offer_fixtures where key='offer'),
  (select terms_hash from offer_fixtures where key='offer'),
  (select rules_hash from offer_fixtures where key='offer'), true)
)
insert into offer_fixtures(key,id) select 'tenancy',tenancy_id from accepted;

select pg_temp.check_true('offer accepted creates active scoped tenancy', exists(
 select 1 from public.tenancies t join offer_fixtures f on f.id=t.id and f.key='tenancy'
 where t.status='active' and t.property_id='10000000-0000-0000-0000-000000001101'
   and t.unit_id='20000000-0000-0000-0000-000000001101'
   and t.starts_on='2027-01-01' and t.ends_on='2027-12-31'));
select pg_temp.check_true('active member created', exists(
 select 1 from public.tenant_members where tenancy_id=(select id from offer_fixtures where key='tenancy')
 and user_id='00000000-0000-0000-0000-000000001102' and status='active'));
select pg_temp.back_postgres();
select pg_temp.check_true('offer and confirmation persisted', exists(
 select 1 from public.rental_offers o join public.invitations i on i.id=o.invitation_id
 where i.token_hash=encode(digest((select token from offer_fixtures where key='offer'),'sha256'),'hex')
 and o.status='accepted' and o.accepted_by='00000000-0000-0000-0000-000000001102'
 and exists(select 1 from public.rental_offer_confirmations c where c.offer_id=o.id and c.confirmed and c.decision='accepted')));
select pg_temp.check_true('house rule confirmation created', exists(
 select 1 from public.house_rule_confirmations where tenancy_id=(select id from offer_fixtures where key='tenancy')
 and user_id='00000000-0000-0000-0000-000000001102'));
select pg_temp.become('00000000-0000-0000-0000-000000001102');
select pg_temp.expect_offer_error('same token cannot be replayed','invitation_used',
 'select * from public.accept_rental_offer((select token from offer_fixtures where key=''offer''),(select terms_hash from offer_fixtures where key=''offer''),(select rules_hash from offer_fixtures where key=''offer''),true)');

-- Decline consumes the offer/invitation and cannot be accepted afterwards.
select pg_temp.become('00000000-0000-0000-0000-000000001101');
select public.publish_house_rules(
 '20000000-0000-0000-0000-000000001102','B rules','B body','',
 '10000000-0000-0000-0000-000000001101');
select pg_temp.expect_offer_error('co-tenant offer requires explicit active tenancy','invalid tenancy for property scope', $$
 select * from public.send_rental_offer(
  '10000000-0000-0000-0000-000000001101','20000000-0000-0000-0000-000000001102',
  'offer-co-tenant@test.invalid','{"monthly_rent":1000}'::jsonb,null,null,null,'',
  604800,'co_tenant',null)
$$);
with sent as (
 select * from public.send_rental_offer(
  '10000000-0000-0000-0000-000000001101','20000000-0000-0000-0000-000000001102',
  'offer-other@test.invalid','{"monthly_rent":2000}'::jsonb)
)
insert into offer_fixtures select 'decline',offer_id,token,terms_hash,rules_hash from sent;
select pg_temp.become('00000000-0000-0000-0000-000000001103');
select public.decline_rental_offer((select token from offer_fixtures where key='decline'));
select pg_temp.back_postgres();
select pg_temp.check_true('declined offer revokes invitation', exists(
 select 1 from public.rental_offers o join public.invitations i on i.id=o.invitation_id
 where o.id=(select id from offer_fixtures where key='decline')
 and o.status='declined' and i.status='revoked'),
 (select string_agg(o.status || '/' || i.status, ',') from public.rental_offers o
  join public.invitations i on i.id=o.invitation_id
  where o.id=(select id from offer_fixtures where key='decline')));
select pg_temp.become('00000000-0000-0000-0000-000000001103');
select pg_temp.expect_offer_error('declined offer cannot be accepted','invitation_revoked',
 'select * from public.accept_rental_offer((select token from offer_fixtures where key=''decline''),(select terms_hash from offer_fixtures where key=''decline''),(select rules_hash from offer_fixtures where key=''decline''),true)');

-- Whole-home offers use property scope with an explicit NULL unit everywhere.
select pg_temp.become('00000000-0000-0000-0000-000000001101');
select public.publish_house_rules(
  null, 'Whole offer rules', 'Whole-home quiet hours.', '',
  '10000000-0000-0000-0000-000000001103');
with sent as (
  select * from public.send_rental_offer(
    '10000000-0000-0000-0000-000000001103', null, 'offer-whole@test.invalid',
    '{"monthly_rent":5000,"currency":"USD"}'::jsonb)
)
insert into offer_fixtures select 'whole',offer_id,token,terms_hash,rules_hash from sent;
select pg_temp.check_true('whole-home preview exposes null unit and terms', (
  select p->>'property_id'='10000000-0000-0000-0000-000000001103'
    and p->>'unit_id' is null and p->'offer'->>'terms_hash'=(select terms_hash from offer_fixtures where key='whole')
  from public.preview_invitation_details((select token from offer_fixtures where key='whole')) p
));
select pg_temp.become('00000000-0000-0000-0000-000000001104');
with accepted as (
  select * from public.accept_rental_offer(
    (select token from offer_fixtures where key='whole'),
    (select terms_hash from offer_fixtures where key='whole'),
    (select rules_hash from offer_fixtures where key='whole'), true)
)
insert into offer_fixtures(key,id) select 'whole_tenancy',tenancy_id from accepted;
select pg_temp.back_postgres();
select pg_temp.check_true('whole-home offer creates null-unit tenancy and rule confirmation', exists(
  select 1 from public.tenancies t where t.id=(select id from offer_fixtures where key='whole_tenancy')
    and t.property_id='10000000-0000-0000-0000-000000001103' and t.unit_id is null and t.status='active'
) and exists(
  select 1 from public.house_rule_confirmations where tenancy_id=(select id from offer_fixtures where key='whole_tenancy')
    and property_id='10000000-0000-0000-0000-000000001103' and unit_id is null
    and user_id='00000000-0000-0000-0000-000000001104'
));

-- Legacy invitations have no offer and continue through the old RPC.
select pg_temp.become('00000000-0000-0000-0000-000000001101');
with sent as (
  select * from public.create_unit_invitation(
    '10000000-0000-0000-0000-000000001101','20000000-0000-0000-0000-000000001103',
    'offer-legacy@test.invalid',604800,null,'tenant')
)
insert into offer_fixtures(key,id,token) select 'legacy',id,token from sent;
select pg_temp.become('00000000-0000-0000-0000-000000001105');
with accepted as (
  select * from public.accept_unit_invitation((select token from offer_fixtures where key='legacy'))
)
insert into offer_fixtures(key,id) select 'legacy_tenancy',tenancy_id from accepted;
select pg_temp.check_true('legacy invitation still accepts without offer hashes', exists(
  select 1 from public.tenancies where id=(select id from offer_fixtures where key='legacy_tenancy')
    and unit_id='20000000-0000-0000-0000-000000001103' and status='active'
));

-- A co-tenant joins the specified active lease instead of creating another one.
select pg_temp.become('00000000-0000-0000-0000-000000001101');
select public.publish_house_rules(
  '20000000-0000-0000-0000-000000001101','A rules','A body','',
  '10000000-0000-0000-0000-000000001101');
with sent as (
  select * from public.send_rental_offer(
    '10000000-0000-0000-0000-000000001101','20000000-0000-0000-0000-000000001101',
    'offer-co-tenant@test.invalid','{"monthly_rent":1000}'::jsonb,null,null,null,'',
    604800,'co_tenant',(select id from offer_fixtures where key='tenancy'))
)
insert into offer_fixtures select 'co_offer',offer_id,token,terms_hash,rules_hash from sent;
select pg_temp.become('00000000-0000-0000-0000-000000001106');
select * from public.accept_rental_offer(
  (select token from offer_fixtures where key='co_offer'),
  (select terms_hash from offer_fixtures where key='co_offer'),
  (select rules_hash from offer_fixtures where key='co_offer'), true);
select pg_temp.back_postgres();
select pg_temp.check_true('co-tenant offer joins existing tenancy', exists(
  select 1 from public.tenant_members where tenancy_id=(select id from offer_fixtures where key='tenancy')
    and user_id='00000000-0000-0000-0000-000000001106' and role='co_tenant' and status='active'
) and (select count(*) from public.tenancies
  where property_id='10000000-0000-0000-0000-000000001101'
    and unit_id='20000000-0000-0000-0000-000000001101' and status='active')=1
);

-- Two independent primary-tenant offers cannot both activate the same unit.
select pg_temp.become('00000000-0000-0000-0000-000000001101');
select public.publish_house_rules(
  '20000000-0000-0000-0000-000000001102','B rules','B body','',
  '10000000-0000-0000-0000-000000001101');
with sent_one as (
  select * from public.send_rental_offer(
    '10000000-0000-0000-0000-000000001101','20000000-0000-0000-0000-000000001102',
    'offer-conflict@test.invalid','{"monthly_rent":2200}'::jsonb)
), stored_one as (
  insert into offer_fixtures select 'conflict_one',offer_id,token,terms_hash,rules_hash from sent_one
), sent_two as (
  select * from public.send_rental_offer(
    '10000000-0000-0000-0000-000000001101','20000000-0000-0000-0000-000000001102',
    'offer-conflict-two@test.invalid','{"monthly_rent":2300}'::jsonb)
)
insert into offer_fixtures select 'conflict_two',offer_id,token,terms_hash,rules_hash from sent_two;
select pg_temp.become('00000000-0000-0000-0000-000000001107');
with accepted as (
  select * from public.accept_rental_offer(
    (select token from offer_fixtures where key='conflict_one'),
    (select terms_hash from offer_fixtures where key='conflict_one'),
    (select rules_hash from offer_fixtures where key='conflict_one'), true)
)
insert into offer_fixtures(key,id) select 'conflict_tenancy',tenancy_id from accepted;
select pg_temp.become('00000000-0000-0000-0000-000000001109');
select pg_temp.expect_offer_error('second primary offer cannot create another active tenancy','active_tenancy_already_exists',
 'select * from public.accept_rental_offer((select token from offer_fixtures where key=''conflict_two''),(select terms_hash from offer_fixtures where key=''conflict_two''),(select rules_hash from offer_fixtures where key=''conflict_two''),true)');

-- Landlord revocation propagates to the offer and blocks acceptance.
select pg_temp.become('00000000-0000-0000-0000-000000001101');
with sent as (
  select * from public.send_rental_offer(
    '10000000-0000-0000-0000-000000001101','20000000-0000-0000-0000-000000001102',
    'offer-revoke@test.invalid','{"monthly_rent":2400}'::jsonb)
)
insert into offer_fixtures(key,id,token,terms_hash,rules_hash)
  select 'revoke',offer_id,token,terms_hash,rules_hash from sent;
select public.revoke_unit_invitation((
  select invitation_id from public.rental_offers where id=(select id from offer_fixtures where key='revoke')
));
select pg_temp.back_postgres();
select pg_temp.check_true('landlord revocation revokes pending offer', exists(
  select 1 from public.rental_offers where id=(select id from offer_fixtures where key='revoke') and status='revoked'
));
select pg_temp.become('00000000-0000-0000-0000-000000001108');
select pg_temp.expect_offer_error('revoked offer cannot be accepted','invitation_revoked',
 'select * from public.accept_rental_offer((select token from offer_fixtures where key=''revoke''),(select terms_hash from offer_fixtures where key=''revoke''),(select rules_hash from offer_fixtures where key=''revoke''),true)');

select pg_temp.back_postgres();
select name, ok, detail from offer_results order by name;
do $$ declare v_failed integer; begin
 select count(*) into v_failed from offer_results where not ok;
 if v_failed > 0 then raise exception '% rental offer tests failed', v_failed; end if;
 raise notice 'ALL % RENTAL OFFER CHECKS PASSED', (select count(*) from offer_results);
end $$;
rollback;
