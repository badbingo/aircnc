-- T9: durable in-app notifications and retryable, generic push/email delivery.
-- Notification rows contain copy keys and resource references only: no message
-- bodies, maintenance notes, email addresses, invitation tokens or signed URLs.
-- Clients access their inbox through RPCs; workers re-check preference and
-- current resource authorization immediately before contacting a provider.

create type public.notification_view as (
  id uuid,
  category text,
  kind text,
  title_key text,
  body_key text,
  body_params jsonb,
  resource_type text,
  resource_id uuid,
  tenancy_id uuid,
  unit_id uuid,
  read_at timestamptz,
  created_at timestamptz,
  can_open boolean
);

create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  category text not null check (category in ('message', 'maintenance', 'invitation', 'system')),
  kind text not null check (char_length(kind) between 1 and 60),
  title_key text not null check (char_length(title_key) between 1 and 120),
  body_key text not null check (char_length(body_key) between 1 and 120),
  body_params jsonb not null default '{}'::jsonb check (
    jsonb_typeof(body_params) = 'object' and pg_column_size(body_params) <= 1000
  ),
  resource_type text not null check (resource_type in ('message', 'maintenance_request', 'invitation')),
  resource_id uuid not null,
  tenancy_id uuid references public.tenancies(id) on delete cascade,
  unit_id uuid references public.units(id) on delete cascade,
  event_key text not null check (char_length(event_key) between 1 and 180),
  read_at timestamptz,
  created_at timestamptz not null default now(),
  unique (recipient_id, event_key)
);

create index notifications_inbox_idx on public.notifications(recipient_id, created_at desc, id desc);
create index notifications_unread_idx on public.notifications(recipient_id, created_at desc) where read_at is null;

create table public.notification_preferences (
  user_id uuid not null references public.profiles(id) on delete cascade,
  category text not null check (category in ('message', 'maintenance', 'invitation', 'system')),
  channel text not null check (channel in ('push', 'email')),
  enabled boolean not null default true,
  updated_at timestamptz not null default now(),
  primary key (user_id, category, channel)
);

create table public.push_devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  token text not null unique check (char_length(token) between 32 and 256),
  platform text not null default 'ios' check (platform = 'ios'),
  bundle_id text check (char_length(bundle_id) <= 160),
  last_seen_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
create index push_devices_user_idx on public.push_devices(user_id);

create table public.notification_deliveries (
  id bigint generated always as identity primary key,
  notification_id uuid not null references public.notifications(id) on delete cascade,
  channel text not null check (channel in ('push', 'email')),
  status text not null default 'pending' check (status in ('pending', 'processing', 'retry', 'sent', 'suppressed', 'failed')),
  attempts integer not null default 0 check (attempts >= 0),
  max_attempts integer not null default 5 check (max_attempts between 1 and 10),
  next_attempt_at timestamptz not null default now(),
  locked_at timestamptz,
  lock_expires_at timestamptz,
  last_error_code text check (last_error_code is null or char_length(last_error_code) <= 80),
  sent_at timestamptz,
  created_at timestamptz not null default now(),
  unique (notification_id, channel)
);
create index notification_deliveries_due_idx
  on public.notification_deliveries(status, next_attempt_at)
  where status in ('pending', 'retry', 'processing');

alter table public.notifications enable row level security;
alter table public.notification_preferences enable row level security;
alter table public.push_devices enable row level security;
alter table public.notification_deliveries enable row level security;

revoke all on public.notifications, public.notification_preferences, public.push_devices, public.notification_deliveries from anon, authenticated;
grant select, insert, update, delete on public.notifications, public.notification_preferences, public.push_devices, public.notification_deliveries to service_role;
grant usage, select on sequence public.notification_deliveries_id_seq to service_role;
grant usage on type public.notification_view to authenticated, service_role;

-- Resource authorization for an explicit recipient. This function is internal:
-- authenticated callers must not be able to probe another user's access by
-- supplying p_user, so execute is revoked and only definer RPCs invoke it.
create or replace function authz.notification_can_open(
  n public.notifications,
  p_user_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select case n.resource_type
    when 'message' then exists (
      select 1
      from public.messages m
      join public.tenancies t on t.id = m.tenancy_id
      join public.units u on u.id = t.unit_id
      join public.properties p on p.id = u.property_id
      where m.id = n.resource_id
        and (
          p.owner_id = p_user_id
          or (t.status = 'active' and exists (
            select 1 from public.tenant_members tm
            where tm.tenancy_id = t.id and tm.user_id = p_user_id
              and tm.status = 'active' and m.created_at >= tm.joined_at
          ))
        )
    )
    when 'maintenance_request' then exists (
      select 1
      from public.maintenance_requests r
      join public.tenancies t on t.id = r.tenancy_id
      join public.units u on u.id = t.unit_id
      join public.properties p on p.id = u.property_id
      where r.id = n.resource_id
        and (
          p.owner_id = p_user_id
          or (t.status = 'active' and exists (
            select 1 from public.tenant_members tm
            where tm.tenancy_id = t.id and tm.user_id = p_user_id and tm.status = 'active'
          ))
        )
    )
    when 'invitation' then exists (
      select 1 from public.invitations i
      where i.id = n.resource_id and i.invited_by = p_user_id
    )
    else false
  end;
$$;
revoke all on function authz.notification_can_open(public.notifications, uuid) from public, anon, authenticated;
grant execute on function authz.notification_can_open(public.notifications, uuid) to service_role;

create or replace function authz.notification_view(
  n public.notifications,
  p_user_id uuid
)
returns public.notification_view
language sql
stable
security definer
set search_path = public
as $$
  select row(
    n.id, n.category, n.kind, n.title_key, n.body_key, n.body_params,
    n.resource_type, n.resource_id, n.tenancy_id, n.unit_id,
    n.read_at, n.created_at, authz.notification_can_open(n, p_user_id)
  )::public.notification_view;
$$;
revoke all on function authz.notification_view(public.notifications, uuid) from public, anon, authenticated;
grant execute on function authz.notification_view(public.notifications, uuid) to service_role;

create or replace function authz.emit_notification(
  p_recipient_id uuid,
  p_category text,
  p_kind text,
  p_title_key text,
  p_body_key text,
  p_resource_type text,
  p_resource_id uuid,
  p_tenancy_id uuid,
  p_unit_id uuid,
  p_event_key text,
  p_body_params jsonb default '{}'::jsonb
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_notification_id uuid;
begin
  if p_recipient_id is null or p_recipient_id = auth.uid() then return; end if;

  insert into public.notifications (
    recipient_id, category, kind, title_key, body_key, body_params,
    resource_type, resource_id, tenancy_id, unit_id, event_key
  ) values (
    p_recipient_id, p_category, p_kind, p_title_key, p_body_key,
    coalesce(p_body_params, '{}'::jsonb), p_resource_type, p_resource_id,
    p_tenancy_id, p_unit_id, p_event_key
  )
  on conflict (recipient_id, event_key) do nothing
  returning id into v_notification_id;

  if v_notification_id is null then return; end if;

  insert into public.notification_deliveries (notification_id, channel)
  values (v_notification_id, 'push'), (v_notification_id, 'email')
  on conflict do nothing;
end;
$$;
revoke all on function authz.emit_notification(uuid, text, text, text, text, text, uuid, uuid, uuid, text, jsonb) from public, anon, authenticated;
grant execute on function authz.emit_notification(uuid, text, text, text, text, text, uuid, uuid, uuid, text, jsonb) to service_role;

create or replace function public.get_notification_inbox(
  p_limit integer default 30,
  p_before timestamptz default null
)
returns setof public.notification_view
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  if p_limit < 1 or p_limit > 100 then raise exception 'invalid notification limit'; end if;
  return query
  select v.*
  from public.notifications n
  cross join lateral authz.notification_view(n, auth.uid()) v
  where n.recipient_id = auth.uid()
    and (p_before is null or n.created_at < p_before)
  order by n.created_at desc, n.id desc
  limit p_limit;
end;
$$;
revoke all on function public.get_notification_inbox(integer, timestamptz) from public, anon;
grant execute on function public.get_notification_inbox(integer, timestamptz) to authenticated;

create or replace function public.get_notification_unread_count()
returns table (unread_count bigint)
language sql
stable
security definer
set search_path = public
as $$
  select count(*) from public.notifications n
  where n.recipient_id = auth.uid() and n.read_at is null;
$$;
revoke all on function public.get_notification_unread_count() from public, anon;
grant execute on function public.get_notification_unread_count() to authenticated;

create or replace function public.mark_notification_read(p_notification_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  update public.notifications
  set read_at = coalesce(read_at, now())
  where id = p_notification_id and recipient_id = auth.uid() and read_at is null;
end;
$$;
revoke all on function public.mark_notification_read(uuid) from public, anon;
grant execute on function public.mark_notification_read(uuid) to authenticated;

create or replace function public.mark_all_notifications_read()
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  update public.notifications set read_at = now()
  where recipient_id = auth.uid() and read_at is null;
end;
$$;
revoke all on function public.mark_all_notifications_read() from public, anon;
grant execute on function public.mark_all_notifications_read() to authenticated;

-- Opening always re-checks current resource authorization. Inaccessible or
-- vanished resources return zero rows and remain unread.
create or replace function public.open_notification(p_notification_id uuid)
returns setof public.notification_view
language plpgsql
security definer
set search_path = public
as $$
declare
  n public.notifications;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  update public.notifications target
  set read_at = coalesce(target.read_at, now())
  where target.id = p_notification_id and target.recipient_id = auth.uid()
    and authz.notification_can_open(target, auth.uid())
  returning * into n;
  if n.id is null then return; end if;
  return query select v.* from authz.notification_view(n, auth.uid()) v;
end;
$$;
revoke all on function public.open_notification(uuid) from public, anon;
grant execute on function public.open_notification(uuid) to authenticated;

create or replace function public.get_notification_preferences()
returns table (category text, channel text, enabled boolean)
language sql
stable
security definer
set search_path = public
as $$
  with categories(category) as (values ('message'), ('maintenance'), ('invitation'), ('system')),
       channels(channel) as (values ('push'), ('email'))
  select c.category, ch.channel, coalesce(p.enabled, true)
  from categories c cross join channels ch
  left join public.notification_preferences p
    on p.user_id = auth.uid() and p.category = c.category and p.channel = ch.channel
  where auth.uid() is not null
  order by c.category, ch.channel;
$$;
revoke all on function public.get_notification_preferences() from public, anon;
grant execute on function public.get_notification_preferences() to authenticated;

create or replace function public.set_notification_preference(
  p_category text,
  p_channel text,
  p_enabled boolean
)
returns table (category text, channel text, enabled boolean)
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  if p_category not in ('message', 'maintenance', 'invitation', 'system')
     or p_channel not in ('push', 'email') or p_enabled is null then
    raise exception 'invalid notification preference';
  end if;
  insert into public.notification_preferences as p (user_id, category, channel, enabled, updated_at)
  values (auth.uid(), p_category, p_channel, p_enabled, now())
  on conflict (user_id, category, channel) do update
    set enabled = excluded.enabled, updated_at = now();
  return query select p.category, p.channel, p.enabled
  from public.notification_preferences p
  where p.user_id = auth.uid() and p.category = p_category and p.channel = p_channel;
end;
$$;
revoke all on function public.set_notification_preference(text, text, boolean) from public, anon;
grant execute on function public.set_notification_preference(text, text, boolean) to authenticated;

create or replace function public.register_push_device(
  p_token text,
  p_platform text default 'ios',
  p_bundle_id text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  if p_platform <> 'ios' or p_token is null
     or char_length(p_token) not between 32 and 256 then
    raise exception 'invalid push device';
  end if;
  insert into public.push_devices (user_id, token, platform, bundle_id, last_seen_at)
  values (auth.uid(), p_token, p_platform, p_bundle_id, now())
  on conflict (token) do update
    set user_id = excluded.user_id, bundle_id = excluded.bundle_id, last_seen_at = now();
end;
$$;
revoke all on function public.register_push_device(text, text, text) from public, anon;
grant execute on function public.register_push_device(text, text, text) to authenticated;

create or replace function public.unregister_push_device(p_token text)
returns void
language sql
security definer
set search_path = public
as $$
  delete from public.push_devices d
  where d.token = p_token and d.user_id = auth.uid();
$$;
revoke all on function public.unregister_push_device(text) from public, anon;
grant execute on function public.unregister_push_device(text) to authenticated;

-- Atomically lease due deliveries. Stale worker leases become retryable again.
create or replace function public.claim_notification_deliveries(p_limit integer default 10)
returns setof bigint
language plpgsql
security definer
set search_path = public
as $$
begin
  if current_user not in ('postgres', 'service_role') then
    raise exception 'service role required' using errcode = '42501';
  end if;
  if p_limit < 1 or p_limit > 50 then raise exception 'invalid batch size'; end if;

  update public.notification_deliveries d
  set status = case when d.attempts >= d.max_attempts then 'failed' else 'retry' end,
      next_attempt_at = now()
  where d.status = 'processing' and d.lock_expires_at < now();

  return query
  with due as (
    select d.id from public.notification_deliveries d
    where d.status in ('pending', 'retry')
      and d.next_attempt_at <= now()
      and d.attempts < d.max_attempts
    order by d.next_attempt_at, d.id
    for update skip locked
    limit p_limit
  ), claimed as (
    update public.notification_deliveries d
    set status = 'processing', attempts = d.attempts + 1,
        locked_at = now(), lock_expires_at = now() + interval '2 minutes'
    from due
    where d.id = due.id
    returning d.id
  )
  select id from claimed order by id;
end;
$$;
revoke all on function public.claim_notification_deliveries(integer) from public, anon, authenticated;
grant execute on function public.claim_notification_deliveries(integer) to service_role;

-- Provider targets are returned only after a fresh preference/authorization
-- check. Email addresses and device tokens never enter notification rows.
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
  device_tokens text[]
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
    v_allowed, v_code, v_email, v_tokens;
end;
$$;
revoke all on function public.get_notification_delivery(bigint) from public, anon, authenticated;
grant execute on function public.get_notification_delivery(bigint) to service_role;

create or replace function public.complete_notification_delivery(
  p_delivery_id bigint,
  p_outcome text,
  p_error_code text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_attempts integer;
  v_max integer;
begin
  if current_user not in ('postgres', 'service_role') then
    raise exception 'service role required' using errcode = '42501';
  end if;
  if p_outcome not in ('sent', 'retry', 'suppressed', 'failed') then
    raise exception 'invalid delivery outcome';
  end if;
  select d.attempts, d.max_attempts into v_attempts, v_max
  from public.notification_deliveries d where d.id = p_delivery_id for update;
  if v_attempts is null then return; end if;

  update public.notification_deliveries d set
    status = case
      when p_outcome = 'sent' then 'sent'
      when p_outcome = 'suppressed' then 'suppressed'
      when p_outcome = 'failed' or v_attempts >= v_max then 'failed'
      else 'retry'
    end,
    last_error_code = left(coalesce(p_error_code, d.last_error_code), 80),
    next_attempt_at = case when p_outcome = 'retry' and v_attempts < v_max
      then now() + make_interval(secs => least(3600, 30 * power(2, greatest(0, v_attempts - 1))::integer))
      else d.next_attempt_at end,
    locked_at = null,
    lock_expires_at = null,
    sent_at = case when p_outcome = 'sent' then now() else d.sent_at end
  where d.id = p_delivery_id;
end;
$$;
revoke all on function public.complete_notification_delivery(bigint, text, text) from public, anon, authenticated;
grant execute on function public.complete_notification_delivery(bigint, text, text) to service_role;

-- Event producers -----------------------------------------------------------

create or replace function public.notify_message_inserted()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_recipient uuid;
  v_title text;
  v_body text;
  v_category text;
begin
  if new.kind not in ('user', 'system') then return new; end if;
  if new.kind = 'system' then
    v_category := 'system';
    v_title := 'notification.title.system';
    v_body := 'notification.body.system';
  else
    v_category := 'message';
    v_title := 'notification.title.message';
    v_body := 'notification.body.message';
  end if;

  for v_recipient in
    select p.owner_id
    from public.units u join public.properties p on p.id = u.property_id
    where u.id = new.unit_id and p.owner_id <> new.sender_id
    union
    select tm.user_id from public.tenant_members tm
    where tm.tenancy_id = new.tenancy_id and tm.status = 'active'
      and tm.user_id <> new.sender_id
  loop
    perform authz.emit_notification(
      v_recipient, v_category, coalesce(new.event_code, 'message.new'),
      v_title, v_body, 'message', new.id, new.tenancy_id, new.unit_id,
      'message:' || new.id::text
    );
  end loop;
  return new;
end;
$$;
revoke all on function public.notify_message_inserted() from public, anon, authenticated;

drop trigger if exists notifications_message_inserted on public.messages;
create trigger notifications_message_inserted
after insert on public.messages
for each row execute function public.notify_message_inserted();

create or replace function public.notify_maintenance_event_inserted()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.maintenance_requests%rowtype;
  v_recipient uuid;
  v_body_key text;
begin
  select * into r from public.maintenance_requests where id = new.request_id;
  if r.id is null then return new; end if;
  v_body_key := 'notification.body.maintenance.' || new.event_type;

  for v_recipient in
    select p.owner_id
    from public.units u join public.properties p on p.id = u.property_id
    where u.id = r.unit_id and p.owner_id <> new.actor_id
    union
    select tm.user_id from public.tenant_members tm
    where tm.tenancy_id = r.tenancy_id and tm.status = 'active'
      and tm.user_id <> new.actor_id
  loop
    perform authz.emit_notification(
      v_recipient, 'maintenance', new.event_type,
      'notification.title.maintenance', v_body_key,
      'maintenance_request', r.id, r.tenancy_id, r.unit_id,
      'maintenance-event:' || new.id::text,
      jsonb_build_object('reference', 'MR-' || lpad(r.ticket_number::text, 6, '0'))
    );
  end loop;
  return new;
end;
$$;
revoke all on function public.notify_maintenance_event_inserted() from public, anon, authenticated;

drop trigger if exists notifications_maintenance_event_inserted on public.maintenance_events;
create trigger notifications_maintenance_event_inserted
after insert on public.maintenance_events
for each row execute function public.notify_maintenance_event_inserted();

create or replace function public.notify_invitation_accepted()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_unit public.units%rowtype;
begin
  if new.status <> 'accepted' or old.status = 'accepted' then return new; end if;
  select * into v_unit from public.units where id = new.unit_id;
  perform authz.emit_notification(
    new.invited_by, 'invitation', 'accepted',
    'notification.title.invitation', 'notification.body.invitation.accepted',
    'invitation', new.id, new.tenancy_id, new.unit_id,
    'invitation-accepted:' || new.id::text
  );
  return new;
end;
$$;
revoke all on function public.notify_invitation_accepted() from public, anon, authenticated;

drop trigger if exists notifications_invitation_accepted on public.invitations;
create trigger notifications_invitation_accepted
after update of status on public.invitations
for each row execute function public.notify_invitation_accepted();

notify pgrst, 'reload schema';
