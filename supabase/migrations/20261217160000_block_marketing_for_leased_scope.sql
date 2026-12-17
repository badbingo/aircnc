-- Prevent a leased property/unit from remaining available for new business.
-- The scope is exact: whole-home uses unit_id IS NULL; multi-unit listings
-- continue to apply only to their own unit.

create or replace function authz.scope_has_active_tenancy(
  p_property_id uuid,
  p_unit_id uuid
)
returns boolean
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
begin
  if p_property_id is null then
    return false;
  end if;
  return exists (
    select 1
    from public.tenancies t
    where t.property_id = p_property_id
      and t.unit_id is not distinct from p_unit_id
      and t.status = 'active'
      and (
        -- Dated tenancies, accepted rental offers, and accepted invitations
        -- originating from an application/listing are formal leases.
        -- Undated rows created by a resident-access invitation alone are
        -- collaboration access and must not block future marketing.
        t.starts_on is not null
        or t.ends_on is not null
        or exists (
          select 1 from public.rental_offers ro
          where ro.tenancy_id = t.id and ro.status = 'accepted'
        )
        or exists (
          select 1
          from public.invitations i
          join public.tenant_members tm
            on tm.user_id = i.accepted_by
           and tm.tenancy_id = t.id
          where i.status = 'accepted'
            and (i.application_id is not null or i.listing_id is not null)
            and i.property_id = t.property_id
            and i.unit_id is not distinct from t.unit_id
            and (i.tenancy_id is null or i.tenancy_id = t.id)
        )
      )
  );
end;
$$;

revoke all on function authz.scope_has_active_tenancy(uuid, uuid)
  from public, anon, authenticated;

create or replace function authz.block_leased_listing_publication()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if new.status = 'published'
     and (tg_op = 'INSERT' or old.status is distinct from new.status)
     and authz.scope_has_active_tenancy(new.property_id, new.unit_id) then
    raise exception 'active_tenancy_already_exists' using errcode = '23514';
  end if;
  return new;
end;
$$;

revoke all on function authz.block_leased_listing_publication()
  from public, anon, authenticated;

drop trigger if exists block_leased_listing_publication on public.listings;
create trigger block_leased_listing_publication
before insert or update of status on public.listings
for each row execute function authz.block_leased_listing_publication();

create or replace function authz.close_marketing_for_lease_scope(
  p_property_id uuid,
  p_unit_id uuid
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_listing public.listings%rowtype;
begin
  for v_listing in
    select l.*
    from public.listings l
    where l.property_id = p_property_id
      and l.unit_id is not distinct from p_unit_id
      and l.status in ('published', 'paused')
    order by l.id
    for update
  loop
    update public.listings l
    set status = 'rented', rented_at = coalesce(l.rented_at, now()), updated_at = now()
    where l.id = v_listing.id;

    insert into public.listing_status_events
      (listing_id, actor_id, from_status, to_status, property_id, unit_id)
    values
      (v_listing.id, null, v_listing.status, 'rented', p_property_id, p_unit_id);
  end loop;
end;
$$;

revoke all on function authz.close_marketing_for_lease_scope(uuid, uuid)
  from public, anon, authenticated;

create or replace function authz.close_marketing_for_new_tenancy()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if new.status = 'active'
     and authz.scope_has_active_tenancy(new.property_id, new.unit_id) then
    perform authz.close_marketing_for_lease_scope(new.property_id, new.unit_id);
  end if;
  return new;
end;
$$;

revoke all on function authz.close_marketing_for_new_tenancy()
  from public, anon, authenticated;

drop trigger if exists close_marketing_for_new_tenancy on public.tenancies;
create trigger close_marketing_for_new_tenancy
after insert or update of status, starts_on, ends_on on public.tenancies
for each row execute function authz.close_marketing_for_new_tenancy();

-- The accepted offer link is authoritative even when both lease dates are
-- blank. This second trigger covers the order: tenancy inserted, offer accepted.
create or replace function authz.close_marketing_for_accepted_offer()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if new.status = 'accepted' and new.tenancy_id is not null then
    perform authz.close_marketing_for_lease_scope(new.property_id, new.unit_id);
  end if;
  return new;
end;
$$;

revoke all on function authz.close_marketing_for_accepted_offer()
  from public, anon, authenticated;

drop trigger if exists close_marketing_for_accepted_offer on public.rental_offers;
create trigger close_marketing_for_accepted_offer
after insert or update of status on public.rental_offers
for each row execute function authz.close_marketing_for_accepted_offer();

create or replace function authz.close_marketing_for_accepted_invitation()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if new.status = 'accepted'
     and (new.application_id is not null or new.listing_id is not null) then
    perform authz.close_marketing_for_lease_scope(new.property_id, new.unit_id);
  end if;
  return new;
end;
$$;

revoke all on function authz.close_marketing_for_accepted_invitation()
  from public, anon, authenticated;

drop trigger if exists close_marketing_for_accepted_invitation on public.invitations;
create trigger close_marketing_for_accepted_invitation
after update of status on public.invitations
for each row execute function authz.close_marketing_for_accepted_invitation();

-- Block new applications/inquiries at the write boundary. Existing records and
-- messages remain readable; idempotent replay returns before insertion.
create or replace function authz.block_new_business_for_leased_listing()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_listing public.listings%rowtype;
begin
  select * into v_listing from public.listings l where l.id = new.listing_id for share;
  if v_listing.id is not null
     and authz.scope_has_active_tenancy(v_listing.property_id, v_listing.unit_id) then
    raise exception 'listing_not_available' using errcode = '42501';
  end if;
  return new;
end;
$$;

revoke all on function authz.block_new_business_for_leased_listing()
  from public, anon, authenticated;

drop trigger if exists block_leased_listing_applications on public.applications;
create trigger block_leased_listing_applications
before insert on public.applications
for each row execute function authz.block_new_business_for_leased_listing();

drop trigger if exists block_leased_listing_inquiries on public.market_inquiries;
create trigger block_leased_listing_inquiries
before insert on public.market_inquiries
for each row execute function authz.block_new_business_for_leased_listing();

-- Repair existing published/paused listings that already have an active lease.
with targets as (
  select l.id, l.property_id, l.unit_id, l.status as old_status
  from public.listings l
  where l.status in ('published', 'paused')
    and authz.scope_has_active_tenancy(l.property_id, l.unit_id)
  for update of l
), closed as (
  update public.listings l
  set status = 'rented', rented_at = coalesce(l.rented_at, now()), updated_at = now()
  from targets t
  where l.id = t.id
  returning l.id, l.property_id, l.unit_id, t.old_status
)
insert into public.listing_status_events
  (listing_id, actor_id, from_status, to_status, property_id, unit_id)
select id, null, old_status, 'rented', property_id, unit_id
from closed;

notify pgrst, 'reload schema';
