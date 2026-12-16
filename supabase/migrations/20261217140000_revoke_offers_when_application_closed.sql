-- Rejecting or withdrawing an application must invalidate every unused offer
-- link for that application. This complements the original invitation-only
-- cleanup and covers both application_id paths (offer and invitation).

create or replace function public.revoke_rental_offers_for_closed_application()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp as $$
declare
  v_offer_count integer := 0;
  v_invitation_count integer := 0;
  v_property uuid;
  v_unit uuid;
begin
  if pg_trigger_depth() <> 1 then return new; end if;
  if new.status not in ('rejected', 'withdrawn')
     or old.status is not distinct from new.status then
    return new;
  end if;

  -- Lock/update offers first, then invitations. Acceptance now acquires the
  -- application lock before touching either row, so this order cannot invert
  -- with accept_rental_offer.
  update public.rental_offers o set
    status = 'revoked', updated_at = now()
  where o.status in ('sent', 'draft')
    and (
      o.application_id = new.id
      or o.invitation_id in (
        select i.id from public.invitations i where i.application_id = new.id
      )
    );
  get diagnostics v_offer_count = row_count;

  update public.invitations i set
    status = 'revoked', revoked_by = auth.uid(), revoked_at = now()
  where i.status = 'pending'
    and (
      i.application_id = new.id
      or i.id in (
        select o.invitation_id from public.rental_offers o
        where o.application_id = new.id
      )
    );
  get diagnostics v_invitation_count = row_count;

  if v_offer_count > 0 or v_invitation_count > 0 then
    select l.property_id, l.unit_id into v_property, v_unit
    from public.listings l where l.id = new.listing_id;

    insert into public.audit_events
      (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
    values
      (coalesce(auth.uid(), new.applicant_id), 'application.offers_revoked',
       'application', new.id, v_property, v_unit,
       jsonb_build_object(
         'application_status', new.status,
         'offer_count', v_offer_count,
         'invitation_count', v_invitation_count
       ));
  end if;

  return new;
end;
$$;

revoke all on function public.revoke_rental_offers_for_closed_application()
  from public, anon, authenticated;

drop trigger if exists applications_revoke_open_offers on public.applications;
create trigger applications_revoke_open_offers
after update of status on public.applications
for each row execute function public.revoke_rental_offers_for_closed_application();

-- ---------------------------------------------------------------------------
-- Lock ordering: application -> invitation -> offer.
--
-- The original acceptance body remains unchanged under a new internal name.
-- This wrapper locks the linked application first (when present), then calls
-- it. Without this, acceptance locked invitation -> application while
-- rejection locked application -> invitation, creating a deadlock window.
-- ---------------------------------------------------------------------------

do $$
begin
  if to_regprocedure('public.accept_invitation_internal_without_application_lock(text,text,text,boolean,boolean)') is null then
    alter function public.accept_invitation_internal(text, text, text, boolean, boolean)
      rename to accept_invitation_internal_without_application_lock;
  end if;
end $$;

revoke all on function public.accept_invitation_internal_without_application_lock(
  text, text, text, boolean, boolean
) from public, anon, authenticated;

create or replace function public.accept_invitation_internal(
  p_token text,
  p_terms_hash text default null,
  p_rules_hash text default null,
  p_confirmed boolean default false,
  p_decline boolean default false
)
returns table (
  tenancy_id uuid,
  membership_id uuid,
  unit_id uuid,
  unit_name text,
  property_id uuid,
  property_name text,
  role text
)
language plpgsql
security definer
set search_path = public, auth, extensions
as $$
declare
  v_application_id uuid;
begin
  if auth.uid() is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;

  select coalesce(o.application_id, i.application_id)
    into v_application_id
  from public.invitations i
  left join public.rental_offers o on o.invitation_id = i.id
  where i.token_hash = encode(digest(coalesce(p_token, ''), 'sha256'), 'hex')
  limit 1;

  if v_application_id is not null then
    perform 1 from public.applications a where a.id = v_application_id for update;
  end if;

  return query
  select * from public.accept_invitation_internal_without_application_lock(
    p_token, p_terms_hash, p_rules_hash, p_confirmed, p_decline
  );
end;
$$;

revoke all on function public.accept_invitation_internal(
  text, text, text, boolean, boolean
) from public, anon, authenticated;

-- Recreate public entry points so their resolved internal call is explicit.
create or replace function public.accept_unit_invitation(p_token text)
returns table (
  tenancy_id uuid,
  membership_id uuid,
  unit_id uuid,
  unit_name text,
  property_id uuid,
  property_name text,
  role text
)
language plpgsql
security definer
set search_path = public, auth, extensions
as $$
begin
  return query select * from public.accept_invitation_internal(p_token, null, null, false, false);
end;
$$;
revoke all on function public.accept_unit_invitation(text) from public, anon;
grant execute on function public.accept_unit_invitation(text) to authenticated;

create or replace function public.accept_rental_offer(
  p_token text,
  p_terms_hash text,
  p_rules_hash text default null,
  p_confirmed boolean default false
)
returns table (
  tenancy_id uuid,
  membership_id uuid,
  unit_id uuid,
  unit_name text,
  property_id uuid,
  property_name text,
  role text
)
language plpgsql
security definer
set search_path = public, auth, extensions
as $$
begin
  return query select * from public.accept_invitation_internal(
    p_token, p_terms_hash, p_rules_hash, p_confirmed, false
  );
end;
$$;
revoke all on function public.accept_rental_offer(text, text, text, boolean) from public, anon;
grant execute on function public.accept_rental_offer(text, text, text, boolean) to authenticated;
