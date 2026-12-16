-- Delivery worker selects a fixed bilingual generic template from the
-- recipient's explicit profile preference. No free-form body is sent.
drop function if exists public.get_notification_delivery(bigint);

create or replace function public.get_notification_delivery(p_delivery_id bigint)
returns table (
  delivery_id bigint,
  notification_id uuid,
  recipient_id uuid,
  channel text,
  category text,
  kind text,
  resource_type text,
  resource_id uuid,
  tenancy_id uuid,
  unit_id uuid,
  attempt integer,
  allowed boolean,
  suppression_code text,
  email text,
  device_tokens text[],
  preferred_language text
)
language plpgsql
stable
security definer
set search_path = public, auth
as $$
declare
  d public.notification_deliveries%rowtype;
  n public.notifications%rowtype;
  v_enabled boolean;
  v_email text;
  v_tokens text[];
  v_language text;
  v_allowed boolean := false;
  v_code text;
begin
  if current_user not in ('postgres', 'service_role') then
    raise exception 'service role required' using errcode = '42501';
  end if;
  select * into d from public.notification_deliveries where id = p_delivery_id;
  select * into n from public.notifications where id = d.notification_id;
  if d.id is null or n.id is null then return; end if;

  select coalesce((
    select p.enabled from public.notification_preferences p
    where p.user_id = n.recipient_id and p.category = n.category and p.channel = d.channel
  ), true) into v_enabled;

  select pr.preferred_language into v_language
  from public.profiles pr where pr.id = n.recipient_id;

  if not v_enabled then
    v_code := 'preference_disabled';
  elsif not authz.notification_can_open(n, n.recipient_id) then
    v_code := 'access_revoked';
  elsif d.channel = 'email' then
    select lower(u.email) into v_email from auth.users u
    where u.id = n.recipient_id and u.email_confirmed_at is not null and u.banned_until is null;
    if v_email is null then v_code := 'no_confirmed_email'; else v_allowed := true; end if;
  else
    select array_agg(pd.token) into v_tokens
    from public.push_devices pd where pd.user_id = n.recipient_id;
    if coalesce(array_length(v_tokens, 1), 0) = 0 then v_code := 'no_device'; else v_allowed := true; end if;
  end if;

  return query select d.id, n.id, n.recipient_id, d.channel, n.category, n.kind,
    n.resource_type, n.resource_id, n.tenancy_id, n.unit_id, d.attempts,
    v_allowed, v_code, v_email, v_tokens, coalesce(v_language, 'en');
end;
$$;
revoke all on function public.get_notification_delivery(bigint) from public, anon, authenticated;
grant execute on function public.get_notification_delivery(bigint) to service_role;

notify pgrst, 'reload schema';
