-- Close the application loop when an applicant accepts a formal rental offer.
-- accepted is a system-generated terminal success state, not a manual landlord
-- transition. The same transaction that accepts the offer creates the tenancy,
-- writes this status event and writes the application audit record.

alter table public.applications
  drop constraint if exists applications_status_check;
alter table public.applications
  add constraint applications_status_check
  check (status in ('new', 'reviewing', 'shortlisted', 'accepted', 'rejected', 'withdrawn'));

alter table public.application_status_events
  drop constraint if exists application_status_events_from_status_check;
alter table public.application_status_events
  add constraint application_status_events_from_status_check
  check (from_status is null or from_status in
    ('new', 'reviewing', 'shortlisted', 'accepted', 'rejected', 'withdrawn'));

alter table public.application_status_events
  drop constraint if exists application_status_events_to_status_check;
alter table public.application_status_events
  add constraint application_status_events_to_status_check
  check (to_status in ('new', 'reviewing', 'shortlisted', 'accepted', 'rejected', 'withdrawn'));

create or replace function authz.application_transition_allowed(from_status text, to_status text)
returns boolean language sql immutable set search_path = public, pg_temp as $$
  select (from_status = 'new' and to_status in
            ('reviewing', 'shortlisted', 'rejected', 'withdrawn', 'accepted'))
      or (from_status = 'reviewing' and to_status in
            ('shortlisted', 'rejected', 'withdrawn', 'accepted'))
      or (from_status = 'shortlisted' and to_status in
            ('rejected', 'withdrawn', 'accepted'));
$$;
revoke all on function authz.application_transition_allowed(text, text) from public, anon, authenticated;

create or replace function public.accept_application_for_accepted_offer()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_application public.applications%rowtype;
  v_listing public.listings%rowtype;
  v_old_status text;
  v_actor uuid;
  v_invitation_id uuid;
  v_tenancy_id uuid;
  v_application_id uuid;
  v_listing_id uuid;
begin
  if pg_trigger_depth() <> 1 then return new; end if;
  if new.status <> 'accepted' or old.status is not distinct from new.status then
    return new;
  end if;

  -- M2 stores application_id directly on the offer. Also support application
  -- invitations created before that column existed, whose only link is on
  -- invitations. Never guess an application from email or applicant identity.
  select coalesce(new.application_id, i.application_id),
         coalesce(new.listing_id, i.listing_id), i.id
    into v_application_id, v_listing_id, v_invitation_id
  from public.invitations i
  where i.id = new.invitation_id;
  if v_application_id is null then return new; end if;

  -- The offer acceptance path has already locked the invitation/offer. Lock
  -- the application too, serializing a simultaneous rejection or withdrawal.
  select * into v_application
  from public.applications a
  where a.id = v_application_id
  for update;
  if v_application.id is null then
    raise exception 'accepted_offer_application_not_found' using errcode = 'P0002';
  end if;

  select * into v_listing from public.listings l where l.id = v_listing_id;
  if v_listing.id is null
     or v_listing.id is distinct from v_application.listing_id
     or v_listing.property_id is distinct from new.property_id
     or v_listing.unit_id is distinct from new.unit_id then
    raise exception 'accepted_offer_application_scope_mismatch' using errcode = '23514';
  end if;

  if v_application.applicant_id <> new.accepted_by then
    raise exception 'accepted_offer_application_applicant_mismatch' using errcode = '23514';
  end if;
  if v_application.status in ('rejected', 'withdrawn') then
    raise exception 'accepted_offer_application_closed' using errcode = '23514';
  end if;

  -- Acceptance is idempotent at the invitation boundary, but remain safe if a
  -- future administrative repair replays an already accepted offer update.
  if v_application.status = 'accepted' then return new; end if;

  v_old_status := v_application.status;
  v_actor := coalesce(new.accepted_by, auth.uid());

  update public.applications a set
    status = 'accepted', last_status_at = now(), updated_at = now()
  where a.id = v_application.id
  returning * into v_application;

  insert into public.application_status_events
    (application_id, actor_id, from_status, to_status)
  values
    (v_application_id, v_actor, v_old_status, 'accepted');

  v_tenancy_id := new.tenancy_id;

  insert into public.audit_events
    (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values
    (v_actor, 'application.rental_offer_accepted', 'application', v_application_id,
     new.property_id, new.unit_id,
     jsonb_build_object(
       'from_status', v_old_status,
       'to_status', 'accepted',
       'offer_id', new.id,
       'invitation_id', v_invitation_id,
       'tenancy_id', v_tenancy_id,
       'listing_id', v_listing_id
     ));

  return new;
end;
$$;

revoke all on function public.accept_application_for_accepted_offer()
  from public, anon, authenticated;

drop trigger if exists rental_offer_accept_application on public.rental_offers;
create trigger rental_offer_accept_application
after update of status on public.rental_offers
for each row execute function public.accept_application_for_accepted_offer();

-- Defense in depth for future issuance paths: never attach a new offer to an
-- accepted/closed application. Acceptance itself only changes status and
-- tenancy_id, so this BEFORE trigger does not block the accepted transition.
create or replace function public.enforce_rental_offer_application_open()
returns trigger language plpgsql security definer
set search_path = public, pg_temp as $$
declare v_status text;
begin
  if new.application_id is null then return new; end if;
  if tg_op = 'UPDATE' and old.application_id is not distinct from new.application_id then
    return new;
  end if;
  select a.status into v_status from public.applications a where a.id = new.application_id;
  if v_status = 'accepted' then
    raise exception 'application_invitation_already_accepted' using errcode = '23514';
  end if;
  if v_status in ('rejected', 'withdrawn') then
    raise exception 'application_closed_for_invitation' using errcode = '23514';
  end if;
  return new;
end;
$$;
revoke all on function public.enforce_rental_offer_application_open() from public, anon, authenticated;
drop trigger if exists rental_offer_application_must_be_open on public.rental_offers;
create trigger rental_offer_application_must_be_open
before insert or update of application_id on public.rental_offers
for each row execute function public.enforce_rental_offer_application_open();

-- An accepted application remains a successful rental record. Messaging and
-- previously granted disclosure access stay available until an explicit
-- withdrawal/rejection policy or tenancy transition says otherwise. The
-- existing rejected/withdrawn cleanup in transition_application is unchanged.

-- The metrics function already counts applications and shortlisted events.
-- Add accepted as an additive field without removing existing clients' fields.
create or replace function public.get_listing_metrics(p_listing_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  v_result jsonb;
begin
  if auth.uid() is null or not authz.can_manage_listing(p_listing_id, auth.uid()) then
    raise exception 'listing not found or access denied' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'impressions', (select count(*) from public.listing_analytics_events e
      where e.listing_id = p_listing_id and e.event_type = 'impression'),
    'detail_views', (select count(*) from public.listing_analytics_events e
      where e.listing_id = p_listing_id and e.event_type = 'detail'),
    'applications', (select count(*) from public.applications a where a.listing_id = p_listing_id),
    'shortlisted', (select count(distinct s.application_id)
      from public.application_status_events s
      join public.applications a on a.id = s.application_id
      where a.listing_id = p_listing_id and s.to_status = 'shortlisted'),
    'accepted', (select count(*) from public.applications a
      where a.listing_id = p_listing_id and a.status = 'accepted'),
    'invitations', (select count(distinct i.application_id) from public.invitations i
      where i.listing_id = p_listing_id and i.application_id is not null)
  ) into v_result;
  return v_result;
end;
$$;

revoke all on function public.get_listing_metrics(uuid) from public, anon;
grant execute on function public.get_listing_metrics(uuid) to authenticated;

-- Prevent the generic landlord/state API from manually forging accepted.
-- Internal acceptance updates run as table owner and do not use this RPC.
create or replace function public.transition_application(
  p_application_id uuid,
  p_to_status text
)
returns public.applications
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_application public.applications%rowtype;
  v_old_status text;
  v_is_owner boolean;
  v_property uuid;
  v_unit uuid;
  v_disclosure_fields text[];
begin
  if auth.uid() is null then raise exception 'not authorized' using errcode = '42501'; end if;
  if p_to_status = 'accepted' then
    raise exception 'accepted_application_requires_offer_acceptance' using errcode = '23514';
  end if;

  select * into v_application from public.applications a where a.id = p_application_id for update;
  if v_application.id is null then raise exception 'application not found' using errcode = '42501'; end if;
  v_is_owner := authz.can_manage_listing(v_application.listing_id, auth.uid());

  if p_to_status = 'withdrawn' then
    if v_application.applicant_id <> auth.uid() then raise exception 'not authorized' using errcode = '42501'; end if;
  else
    if not v_is_owner then raise exception 'not authorized' using errcode = '42501'; end if;
  end if;
  v_old_status := v_application.status;
  if p_to_status = v_old_status then return v_application; end if;
  if not authz.application_transition_allowed(v_old_status, p_to_status) then
    raise exception 'invalid_application_status_transition' using errcode = '23514';
  end if;

  update public.applications set status = p_to_status
  where id = p_application_id returning * into v_application;

  if p_to_status in ('rejected', 'withdrawn') then
    select d.disclosed_fields into v_disclosure_fields
    from public.application_disclosures d
    where d.application_id = p_application_id and d.withdrawn_at is null
    for update;
    if found then
      update public.application_disclosures d set
        disclosed_fields = '{}', address_line1 = null, address_line2 = null,
        city = null, state = null, postal_code = null, country = null,
        phone = null, email = null, withdrawn_at = now()
      where d.application_id = p_application_id and d.withdrawn_at is null;
      insert into public.application_disclosure_events
        (application_id, actor_id, action, disclosed_fields)
      values (p_application_id, auth.uid(), 'withdrawn', coalesce(v_disclosure_fields, '{}'));
    end if;

    update public.invitations i set
      status = 'revoked', revoked_by = auth.uid(), revoked_at = now()
    where i.application_id = p_application_id and i.status = 'pending';
  end if;

  insert into public.application_status_events (application_id, actor_id, from_status, to_status)
  values (p_application_id, auth.uid(), v_old_status, p_to_status);

  select l.property_id, l.unit_id into v_property, v_unit
  from public.listings l where l.id = v_application.listing_id;
  insert into public.audit_events (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (auth.uid(), 'application.status_changed', 'application', p_application_id,
          v_property, v_unit, jsonb_build_object('from_status', v_old_status, 'to_status', p_to_status));
  return v_application;
end;
$$;

revoke all on function public.transition_application(uuid, text) from public, anon;
grant execute on function public.transition_application(uuid, text) to authenticated;
