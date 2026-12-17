-- M2 application -> rental offer checks. All rows roll back; no real data changes.
\set ON_ERROR_STOP on
begin;
set local search_path = public, auth, extensions;

create temporary table app_offer_results(name text primary key, ok boolean not null, detail text) on commit drop;
create temporary table app_offer_fixtures(key text primary key, id uuid, token text, terms_hash text, rules_hash text) on commit drop;
create temporary table app_offer_saved(name text primary key, value text) on commit drop;
grant all on app_offer_results, app_offer_fixtures, app_offer_saved to authenticated, anon;

create or replace function pg_temp.become(p_uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub',p_uid,'role','authenticated')::text, true);
  execute 'set local role authenticated';
end; $$;
create or replace function pg_temp.back_postgres() returns void language plpgsql as $$
begin reset role; perform set_config('request.jwt.claims','',true); end; $$;
create or replace function pg_temp.check_true(p_name text,p_ok boolean,p_detail text default '')
returns void language plpgsql security definer as $$
begin insert into app_offer_results values(p_name,coalesce(p_ok,false),left(p_detail,800))
on conflict(name) do update set ok=excluded.ok,detail=excluded.detail; end; $$;
create or replace function pg_temp.expect_app_offer_error(p_name text,p_expected text,p_sql text)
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
 ('30000000-0000-0000-0000-000000002101','00000000-0000-0000-0000-000000000001','authenticated','authenticated','app-offer-owner@test.invalid','x',now(),now(),now()),
 ('30000000-0000-0000-0000-000000002102','00000000-0000-0000-0000-000000000001','authenticated','authenticated','app-offer-applicant@test.invalid','x',now(),now(),now()),
 ('30000000-0000-0000-0000-000000002103','00000000-0000-0000-0000-000000000001','authenticated','authenticated','app-offer-outsider@test.invalid','x',now(),now(),now()),
 ('30000000-0000-0000-0000-000000002104','00000000-0000-0000-0000-000000000001','authenticated','authenticated','app-offer-rejected@test.invalid','x',now(),now(),now())
on conflict(id) do nothing;
insert into public.properties(id,owner_id,name,layout_mode,city,state,country)
values ('40000000-0000-0000-0000-000000002101','30000000-0000-0000-0000-000000002101','Application Offer Synthetic','multi_unit','Testville','TS','US');
insert into public.units(id,property_id,name)
values ('50000000-0000-0000-0000-000000002101','40000000-0000-0000-0000-000000002101','A');
insert into public.listings(id,property_id,unit_id,status,title,rent_amount,rent_currency)
values ('60000000-0000-0000-0000-000000002101','40000000-0000-0000-0000-000000002101','50000000-0000-0000-0000-000000002101','draft','Synthetic listing',2500,'USD');
insert into public.application_forms(id,property_id,unit_id,name,created_by)
values ('61000000-0000-0000-0000-000000002101','40000000-0000-0000-0000-000000002101','50000000-0000-0000-0000-000000002101','Synthetic form','30000000-0000-0000-0000-000000002101');
insert into public.application_form_versions(id,form_id,version,status,published_at,created_by)
values ('62000000-0000-0000-0000-000000002101','61000000-0000-0000-0000-000000002101',1,'published',now(),'30000000-0000-0000-0000-000000002101');

insert into public.applications(id,listing_id,applicant_id,form_version_id,form_snapshot,answers,client_submission_id,status)
values
 ('63000000-0000-0000-0000-000000002101','60000000-0000-0000-0000-000000002101','30000000-0000-0000-0000-000000002102','62000000-0000-0000-0000-000000002101','{"fields":[]}'::jsonb,'{}'::jsonb,'73000000-0000-0000-0000-000000002101','new'),
 ('63000000-0000-0000-0000-000000002102','60000000-0000-0000-0000-000000002101','30000000-0000-0000-0000-000000002104','62000000-0000-0000-0000-000000002101','{"fields":[]}'::jsonb,'{}'::jsonb,'73000000-0000-0000-0000-000000002102','new');
insert into public.application_status_events(application_id,actor_id,from_status,to_status)
values ('63000000-0000-0000-0000-000000002101','30000000-0000-0000-0000-000000002102',null,'new'),
       ('63000000-0000-0000-0000-000000002102','30000000-0000-0000-0000-000000002104',null,'new');

select pg_temp.become('30000000-0000-0000-0000-000000002103');
select pg_temp.expect_app_offer_error('outsider landlord cannot create application offer','application not found or access denied', $$
 select * from public.create_rental_offer_for_application(
  '63000000-0000-0000-0000-000000002101','{"monthly_rent":2500}'::jsonb,
  null,'Rules','Body','',604800,'tenant',null)
$$);

select pg_temp.back_postgres();
update auth.users set email_confirmed_at=null where id='30000000-0000-0000-0000-000000002102';
select pg_temp.become('30000000-0000-0000-0000-000000002101');
select pg_temp.expect_app_offer_error('unconfirmed applicant email cannot receive offer','applicant_email_unavailable', $$
 select * from public.create_rental_offer_for_application(
  '63000000-0000-0000-0000-000000002101','{"monthly_rent":2500}'::jsonb,
  null,'Rules','Body','',604800,'tenant',null)
$$);
select pg_temp.back_postgres();
update auth.users set email_confirmed_at=now() where id='30000000-0000-0000-0000-000000002102';

select pg_temp.become('30000000-0000-0000-0000-000000002101');
with sent as (
 select * from public.create_rental_offer_for_application(
  '63000000-0000-0000-0000-000000002101','{"monthly_rent":2500,"currency":"USD"}'::jsonb,
  null,'Application rules','Please respect the home.','initial',604800,'tenant',null)
)
insert into app_offer_fixtures select 'first',offer_id,token,terms_hash,rules_hash from sent;
select pg_temp.back_postgres();
select pg_temp.check_true('first application offer links listing and shortlists new application', exists(
 select 1 from public.rental_offers o where o.id=(select id from app_offer_fixtures where key='first')
  and o.application_id='63000000-0000-0000-0000-000000002101'
  and o.listing_id='60000000-0000-0000-0000-000000002101'
) and exists(
 select 1 from public.applications where id='63000000-0000-0000-0000-000000002101' and status='shortlisted'
) and exists(
 select 1 from public.application_status_events where application_id='63000000-0000-0000-0000-000000002101'
  and from_status='new' and to_status='shortlisted'
));

-- A second send supersedes the first unused invitation and returns fresh hashes.
select pg_temp.become('30000000-0000-0000-0000-000000002101');
with sent as (
 select * from public.create_rental_offer_for_application(
  '63000000-0000-0000-0000-000000002101','{"monthly_rent":2600,"currency":"USD"}'::jsonb,
  null,'Application rules','Please respect the home.','',604800,'tenant',null)
)
insert into app_offer_fixtures select 'second',offer_id,token,terms_hash,rules_hash from sent;
select pg_temp.back_postgres();
select pg_temp.check_true('resending application offer revokes only previous unused invitation', (
 select i.status from public.invitations i join public.rental_offers o on o.invitation_id=i.id
 where o.id=(select id from app_offer_fixtures where key='first')
)='revoked' and (
 select i.status from public.invitations i join public.rental_offers o on o.invitation_id=i.id
 where o.id=(select id from app_offer_fixtures where key='second')
)='pending');

select pg_temp.back_postgres();
update public.listings set status='published', published_at=now(), published_version=1
where id='60000000-0000-0000-0000-000000002101';
select pg_temp.become('30000000-0000-0000-0000-000000002102');
with accepted as (
 select * from public.accept_rental_offer(
  (select token from app_offer_fixtures where key='second'),
  (select terms_hash from app_offer_fixtures where key='second'),
  (select rules_hash from app_offer_fixtures where key='second'),true)
)
insert into app_offer_fixtures(key,id) select 'tenancy',tenancy_id from accepted;
select pg_temp.back_postgres();
select pg_temp.check_true('accepted application offer keeps application/listing/tenancy links', exists(
 select 1 from public.rental_offers o where o.id=(select id from app_offer_fixtures where key='second')
  and o.status='accepted' and o.tenancy_id=(select id from app_offer_fixtures where key='tenancy')
  and o.application_id='63000000-0000-0000-0000-000000002101'
) and exists(
 select 1 from public.invitations i where i.application_id='63000000-0000-0000-0000-000000002101'
  and i.listing_id='60000000-0000-0000-0000-000000002101' and i.status='accepted'
) and exists(
 select 1 from public.tenancies where id=(select id from app_offer_fixtures where key='tenancy')
  and property_id='40000000-0000-0000-0000-000000002101'
  and unit_id='50000000-0000-0000-0000-000000002101' and status='active'
));
select pg_temp.check_true('accepting offer rents and closes published marketing', (
 select status='rented' and rented_at is not null from public.listings
 where id='60000000-0000-0000-0000-000000002101'
) and exists(
 select 1 from public.listing_status_events
 where listing_id='60000000-0000-0000-0000-000000002101'
   and from_status='published' and to_status='rented'
));
select pg_temp.expect_app_offer_error('leased unit cannot receive another application','listing_not_available', $$
 insert into public.applications(id,listing_id,applicant_id,form_version_id,form_snapshot,answers,client_submission_id,status)
 values ('63000000-0000-0000-0000-000000002199','60000000-0000-0000-0000-000000002101','30000000-0000-0000-0000-000000002103','62000000-0000-0000-0000-000000002101','{"fields":[]}'::jsonb,'{}'::jsonb,'73000000-0000-0000-0000-000000002199','new')
$$);
select pg_temp.expect_app_offer_error('leased unit cannot be republished','active_tenancy_already_exists', $$
 update public.listings set status='published', published_at=now(), published_version=2
 where id='60000000-0000-0000-0000-000000002101'
$$);
select pg_temp.check_true('accepting offer marks application accepted exactly once', (
 select status='accepted' and last_status_at >= submitted_at
 from public.applications where id='63000000-0000-0000-0000-000000002101'
) and (
 select count(*) from public.application_status_events
 where application_id='63000000-0000-0000-0000-000000002101'
   and from_status='shortlisted' and to_status='accepted'
)=1 and (
 select count(*) from public.audit_events
 where action='application.rental_offer_accepted'
   and entity_type='application' and entity_id='63000000-0000-0000-0000-000000002101'
   and metadata->>'offer_id'=(select id::text from app_offer_fixtures where key='second')
   and metadata->>'tenancy_id'=(select id::text from app_offer_fixtures where key='tenancy')
)=1);
select pg_temp.become('30000000-0000-0000-0000-000000002102');
select public.send_application_message(
 '63000000-0000-0000-0000-000000002101',
 'Accepted application remains in contact.',
 '73000000-0000-0000-0000-000000002109'
);
select pg_temp.check_true('accepted application can still send messages', exists(
 select 1 from public.application_messages
 where application_id='63000000-0000-0000-0000-000000002101'
   and client_message_id='73000000-0000-0000-0000-000000002109'
));
select pg_temp.expect_app_offer_error('accepted offer cannot be replayed','invitation_used', $$
 select * from public.accept_rental_offer(
  (select token from app_offer_fixtures where key='second'),
  (select terms_hash from app_offer_fixtures where key='second'),
  (select rules_hash from app_offer_fixtures where key='second'),true)
$$);
select pg_temp.check_true('replayed acceptance does not duplicate status event', (
 select count(*) from public.application_status_events
 where application_id='63000000-0000-0000-0000-000000002101' and to_status='accepted'
)=1);
select pg_temp.become('30000000-0000-0000-0000-000000002101');
select pg_temp.check_true('listing metrics include accepted count', (
 select (public.get_listing_metrics('60000000-0000-0000-0000-000000002101')->>'accepted')::int = 1
));
select pg_temp.expect_app_offer_error('landlord cannot manually forge accepted status','accepted_application_requires_offer_acceptance', $$
 select public.transition_application('63000000-0000-0000-0000-000000002102','accepted')
$$);
select pg_temp.expect_app_offer_error('accepted application cannot be rejected','invalid_application_status_transition', $$
 select public.transition_application('63000000-0000-0000-0000-000000002101','rejected')
$$);
select pg_temp.become('30000000-0000-0000-0000-000000002102');
select pg_temp.expect_app_offer_error('accepted application cannot be withdrawn','invalid_application_status_transition', $$
 select public.transition_application('63000000-0000-0000-0000-000000002101','withdrawn')
$$);
select pg_temp.become('30000000-0000-0000-0000-000000002101');
select pg_temp.expect_app_offer_error('accepted application cannot issue another offer','application_invitation_already_accepted', $$
 select * from public.create_rental_offer_for_application(
  '63000000-0000-0000-0000-000000002101','{"monthly_rent":2600}'::jsonb,
  null,'Rules','Body','',604800,'tenant',null)
$$);
-- Rejection must revoke an actually issued pending offer, not merely prevent
-- future offers. Issue one for applicant 2104 before rejecting it.
with sent as (
 select * from public.create_rental_offer_for_application(
  '63000000-0000-0000-0000-000000002102','{"monthly_rent":2500}'::jsonb,
  null,'Rules','Body','',604800,'tenant',null)
)
insert into app_offer_fixtures select 'reject_revoke',offer_id,token,terms_hash,rules_hash from sent;
select public.transition_application('63000000-0000-0000-0000-000000002102','rejected');
select pg_temp.back_postgres();
select pg_temp.check_true('rejecting application revokes sent offer and pending invitation', (
 select o.status='revoked' and i.status='revoked' and i.revoked_by='30000000-0000-0000-0000-000000002101'
 from public.rental_offers o join public.invitations i on i.id=o.invitation_id
 where o.id=(select id from app_offer_fixtures where key='reject_revoke')
) and exists(
 select 1 from public.audit_events
 where action='application.offers_revoked' and entity_id='63000000-0000-0000-0000-000000002102'
   and metadata->>'application_status'='rejected'
   and (metadata->>'offer_count')::int >= 1
   and (metadata->>'invitation_count')::int >= 1
));
select pg_temp.become('30000000-0000-0000-0000-000000002104');
select pg_temp.expect_app_offer_error('revoked offer cannot be accepted after rejection','invitation_revoked', $$
 select * from public.accept_rental_offer(
  (select token from app_offer_fixtures where key='reject_revoke'),
  (select terms_hash from app_offer_fixtures where key='reject_revoke'),
  (select rules_hash from app_offer_fixtures where key='reject_revoke'),true)
$$);
select pg_temp.become('30000000-0000-0000-0000-000000002101');
select pg_temp.expect_app_offer_error('rejected application cannot receive offer','application_closed_for_invitation', $$
 select * from public.create_rental_offer_for_application(
  '63000000-0000-0000-0000-000000002102','{"monthly_rent":2500}'::jsonb,
  null,'Rules','Body','',604800,'tenant',null)
$$);

-- Withdrawal by the applicant follows the same invalidation path.
select pg_temp.back_postgres();
insert into auth.users(id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at) values
 ('30000000-0000-0000-0000-000000002106','00000000-0000-0000-0000-000000000001','authenticated','authenticated','app-offer-withdraw@test.invalid','x',now(),now(),now());
insert into public.units(id,property_id,name)
values ('50000000-0000-0000-0000-000000002106','40000000-0000-0000-0000-000000002101','C');
insert into public.listings(id,property_id,unit_id,status,title,rent_amount,rent_currency)
values ('60000000-0000-0000-0000-000000002106','40000000-0000-0000-0000-000000002101','50000000-0000-0000-0000-000000002106','draft','Withdraw synthetic listing',2500,'USD');
insert into public.applications(id,listing_id,applicant_id,form_version_id,form_snapshot,answers,client_submission_id,status)
values ('63000000-0000-0000-0000-000000002106','60000000-0000-0000-0000-000000002106','30000000-0000-0000-0000-000000002106','62000000-0000-0000-0000-000000002101','{"fields":[]}'::jsonb,'{}'::jsonb,'73000000-0000-0000-0000-000000002106','reviewing');
insert into public.application_status_events(application_id,actor_id,from_status,to_status)
values ('63000000-0000-0000-0000-000000002106','30000000-0000-0000-0000-000000002106',null,'new'),
       ('63000000-0000-0000-0000-000000002106','30000000-0000-0000-0000-000000002101','new','reviewing');
select pg_temp.become('30000000-0000-0000-0000-000000002101');
with sent as (
 select * from public.create_rental_offer_for_application(
  '63000000-0000-0000-0000-000000002106','{"monthly_rent":2500}'::jsonb,
  null,'Rules','Body','',604800,'tenant',null)
)
insert into app_offer_fixtures select 'withdraw_revoke',offer_id,token,terms_hash,rules_hash from sent;
select pg_temp.become('30000000-0000-0000-0000-000000002106');
select public.transition_application('63000000-0000-0000-0000-000000002106','withdrawn');
select pg_temp.back_postgres();
select pg_temp.check_true('withdrawing application revokes offer with applicant actor', (
 select o.status='revoked' and i.status='revoked' and i.revoked_by='30000000-0000-0000-0000-000000002106'
 from public.rental_offers o join public.invitations i on i.id=o.invitation_id
 where o.id=(select id from app_offer_fixtures where key='withdraw_revoke')
) and exists(
 select 1 from public.audit_events
 where action='application.offers_revoked' and entity_id='63000000-0000-0000-0000-000000002106'
   and actor_id='30000000-0000-0000-0000-000000002106'
   and metadata->>'application_status'='withdrawn'
));
select pg_temp.check_true('already accepted offer remains accepted after other applications close', (
 select status='accepted' from public.rental_offers
 where id=(select id from app_offer_fixtures where key='second')
));

-- A corrupted application/listing scope must roll back the ENTIRE acceptance,
-- including the tenancy/member/offer confirmation and application transition.
select pg_temp.back_postgres();
insert into auth.users(id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at) values
 ('30000000-0000-0000-0000-000000002105','00000000-0000-0000-0000-000000000001','authenticated','authenticated','app-offer-rollback@test.invalid','x',now(),now(),now());
insert into public.units(id,property_id,name)
values ('50000000-0000-0000-0000-000000002105','40000000-0000-0000-0000-000000002101','B');
insert into public.listings(id,property_id,unit_id,status,title,rent_amount,rent_currency)
values ('60000000-0000-0000-0000-000000002105','40000000-0000-0000-0000-000000002101','50000000-0000-0000-0000-000000002105','draft','Rollback synthetic listing',2500,'USD');
insert into public.applications(id,listing_id,applicant_id,form_version_id,form_snapshot,answers,client_submission_id,status)
values ('63000000-0000-0000-0000-000000002105','60000000-0000-0000-0000-000000002105','30000000-0000-0000-0000-000000002105','62000000-0000-0000-0000-000000002101','{"fields":[]}'::jsonb,'{}'::jsonb,'73000000-0000-0000-0000-000000002105','reviewing');
insert into public.application_status_events(application_id,actor_id,from_status,to_status)
values ('63000000-0000-0000-0000-000000002105','30000000-0000-0000-0000-000000002105',null,'new'),
       ('63000000-0000-0000-0000-000000002105','30000000-0000-0000-0000-000000002101','new','reviewing');
select pg_temp.become('30000000-0000-0000-0000-000000002101');
with sent as (
 select * from public.create_rental_offer_for_application(
  '63000000-0000-0000-0000-000000002105','{"monthly_rent":2500}'::jsonb,
  null,'Rollback rules','Body','',604800,'tenant',null)
)
insert into app_offer_fixtures select 'rollback',offer_id,token,terms_hash,rules_hash from sent;
select pg_temp.back_postgres();
-- Corrupt only the direct offer link, leaving the valid invitation link. The
-- trigger must detect that the direct listing does not match the application.
update public.rental_offers set listing_id='60000000-0000-0000-0000-000000002101'
where id=(select id from app_offer_fixtures where key='rollback');
insert into app_offer_saved values ('rollback_tenancies',(
 select count(*)::text from public.tenancies
 where property_id='40000000-0000-0000-0000-000000002101'
   and unit_id='50000000-0000-0000-0000-000000002105'));
select pg_temp.become('30000000-0000-0000-0000-000000002105');
select pg_temp.expect_app_offer_error('scope mismatch rolls back offer acceptance','accepted_offer_application_scope_mismatch', $$
 select * from public.accept_rental_offer(
  (select token from app_offer_fixtures where key='rollback'),
  (select terms_hash from app_offer_fixtures where key='rollback'),
  (select rules_hash from app_offer_fixtures where key='rollback'),true)
$$);
select pg_temp.back_postgres();
select pg_temp.check_true('failed acceptance leaves offer pending and application non-accepted', (
 select status='sent' from public.rental_offers where id=(select id from app_offer_fixtures where key='rollback')
) and (
 select status='shortlisted' from public.applications where id='63000000-0000-0000-0000-000000002105'
) and not exists (
 select 1 from public.application_status_events
 where application_id='63000000-0000-0000-0000-000000002105' and to_status='accepted'
) and (
 select count(*) from public.tenancies
 where property_id='40000000-0000-0000-0000-000000002101'
   and unit_id='50000000-0000-0000-0000-000000002105'
)=(select value::int from app_offer_saved where name='rollback_tenancies') and not exists (
 select 1 from public.rental_offer_confirmations
 where offer_id=(select id from app_offer_fixtures where key='rollback') and confirmed=true
));

select name,ok,detail from app_offer_results order by name;
do $$ declare v_count int; v_failed int;
begin
 select count(*),count(*) filter(where not ok) into v_count,v_failed from app_offer_results;
 if v_failed<>0 then raise exception '% of % application offer checks failed',v_failed,v_count; end if;
 raise notice 'ALL % APPLICATION OFFER CHECKS PASSED',v_count;
end $$;
rollback;
