-- Application invitations must preserve property scope. The previous listing
-- flow inferred the property from unit_id, which cannot represent a whole-home
-- listing (unit_id IS NULL). Keep the public result shape and all existing
-- authorization/status behavior; pass the listing's explicit property anchor.

create or replace function public.create_invitation_for_application(
  p_application_id uuid,
  p_email text,
  p_role text default 'tenant',
  p_expires_in_seconds integer default 604800
)
returns table (
  id uuid,
  unit_id uuid,
  tenancy_id uuid,
  application_id uuid,
  listing_id uuid,
  email text,
  role text,
  status text,
  expires_at timestamptz,
  created_at timestamptz,
  token text
)
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_application public.applications%rowtype;
  v_listing public.listings%rowtype;
  v_invitation record;
begin
  if auth.uid() is null then raise exception 'not authorized' using errcode = '42501'; end if;
  select * into v_application from public.applications a where a.id = p_application_id for update;
  if v_application.id is null or not authz.can_manage_application(p_application_id, auth.uid()) then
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
  select * into v_listing from public.listings l where l.id = v_application.listing_id;

  update public.invitations i set
    status = 'revoked', revoked_by = auth.uid(), revoked_at = now()
  where i.application_id = p_application_id and i.status = 'pending';

  select * into v_invitation from public.create_unit_invitation(
    v_listing.property_id, v_listing.unit_id, p_email, p_expires_in_seconds, null, p_role
  ) i;

  update public.invitations i set
    application_id = p_application_id,
    listing_id = v_application.listing_id
  where i.id = v_invitation.id;

  insert into public.audit_events (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (auth.uid(), 'application.invitation_created', 'application', p_application_id,
          v_listing.property_id, v_listing.unit_id,
          jsonb_build_object('invitation_id', v_invitation.id, 'listing_id', v_application.listing_id));

  return query select v_invitation.id, v_invitation.unit_id, v_invitation.tenancy_id,
    p_application_id, v_application.listing_id, v_invitation.email, v_invitation.role,
    v_invitation.status, v_invitation.expires_at, v_invitation.created_at, v_invitation.token;
end;
$$;

revoke all on function public.create_invitation_for_application(uuid, text, text, integer)
  from public, anon;
grant execute on function public.create_invitation_for_application(uuid, text, text, integer)
  to authenticated;
