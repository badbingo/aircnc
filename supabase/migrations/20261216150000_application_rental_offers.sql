-- M2: turn an approved rental application into the same immutable,
-- tenant-confirmed offer used by the landlord invitation flow. Applications
-- remain a separate pre-tenancy context; no application message is added to
-- tenancy conversations by this migration.

alter table public.rental_offers
  add column if not exists application_id uuid references public.applications(id) on delete set null,
  add column if not exists listing_id uuid references public.listings(id) on delete set null;

create index if not exists rental_offers_application_idx
  on public.rental_offers(application_id, created_at desc);
create index if not exists rental_offers_listing_idx
  on public.rental_offers(listing_id, created_at desc);

create or replace function public.create_rental_offer_for_application(
  p_application_id uuid,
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
  application_id uuid,
  listing_id uuid,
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
set search_path = public, extensions, pg_temp
as $$
declare
  v_application public.applications%rowtype;
  v_listing public.listings%rowtype;
  v_email text;
  v_from_status text;
  v_offer record;
begin
  if auth.uid() is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;

  -- Serialize repeated clicks and concurrent decisions for this application.
  select * into v_application
  from public.applications a
  where a.id = p_application_id
  for update;

  if v_application.id is null
     or not authz.can_manage_application(p_application_id, auth.uid()) then
    raise exception 'application not found or access denied' using errcode = '42501';
  end if;
  if v_application.status in ('rejected', 'withdrawn') then
    raise exception 'application_closed_for_invitation' using errcode = '23514';
  end if;
  if exists (
    select 1 from public.invitations i
    where i.application_id = p_application_id and i.status = 'accepted'
  ) then
    raise exception 'application_invitation_already_accepted' using errcode = '23514';
  end if;
  if p_role = 'co_tenant' and p_tenancy_id is null then
    raise exception 'invalid tenancy for property scope' using errcode = '23514';
  end if;

  select * into v_listing
  from public.listings l
  where l.id = v_application.listing_id;
  if v_listing.id is null then
    raise exception 'listing not found' using errcode = 'P0002';
  end if;

  select lower(u.email) into v_email
  from auth.users u
  where u.id = v_application.applicant_id
    and u.email_confirmed_at is not null
    and u.banned_until is null;
  if v_email is null then
    raise exception 'applicant_email_unavailable' using errcode = '23514';
  end if;

  -- Preserve the existing application-invitation behavior: a newly issued link
  -- supersedes earlier unused links for this application.
  update public.invitations i
  set status = 'revoked', revoked_by = auth.uid(), revoked_at = now()
  where i.application_id = p_application_id and i.status = 'pending';

  select * into v_offer
  from public.send_rental_offer(
    v_listing.property_id,
    v_listing.unit_id,
    v_email,
    p_terms,
    p_rule_version_id,
    p_rule_title,
    p_rule_body,
    p_rule_change_summary,
    p_expires_in_seconds,
    p_role,
    p_tenancy_id
  ) o;

  update public.invitations i
  set application_id = p_application_id,
      listing_id = v_application.listing_id
  where i.id = v_offer.invitation_id;

  -- rental_offers has one-to-one invitation linkage. Keep the application
  -- relation on the offer too for landlord history even if the invitation is
  -- later revoked or deleted by a future retention process.
  update public.rental_offers o
  set application_id = p_application_id,
      listing_id = v_application.listing_id
  where o.id = v_offer.offer_id;

  v_from_status := v_application.status;
  if v_from_status in ('new', 'reviewing') then
    update public.applications a
    set status = 'shortlisted', last_status_at = now(), updated_at = now()
    where a.id = p_application_id
    returning * into v_application;

    insert into public.application_status_events
      (application_id, actor_id, from_status, to_status)
    values
      (p_application_id, auth.uid(), v_from_status, 'shortlisted');
  end if;

  insert into public.audit_events
    (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values
    (auth.uid(), 'application.rental_offer_created', 'application', p_application_id,
     v_listing.property_id, v_listing.unit_id,
     jsonb_build_object(
       'invitation_id', v_offer.invitation_id,
       'offer_id', v_offer.offer_id,
       'listing_id', v_application.listing_id,
       'terms_hash', v_offer.terms_hash,
       'rules_hash', v_offer.rules_hash
     ));

  return query
  select
    v_offer.invitation_id, v_offer.offer_id, p_application_id, v_application.listing_id,
    v_offer.property_id, v_offer.unit_id, v_offer.tenancy_id, v_offer.email,
    v_offer.role, v_offer.status, v_offer.expires_at, v_offer.created_at,
    v_offer.token, v_offer.terms_hash, v_offer.rules_hash;
end;
$$;

revoke all on function public.create_rental_offer_for_application(
  uuid, jsonb, uuid, text, text, text, integer, text, uuid
) from public, anon;
grant execute on function public.create_rental_offer_for_application(
  uuid, jsonb, uuid, text, text, text, integer, text, uuid
) to authenticated;
