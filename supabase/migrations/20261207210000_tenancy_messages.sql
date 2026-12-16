-- T6: tenancy-scoped messaging, idempotent sends, read watermarks and private images.
-- Messages are never shared across tenancies. Residents only see messages sent
-- at/after their own membership join time; owners retain ended-tenancy history.

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  seq bigint generated always as identity unique,
  tenancy_id uuid not null references public.tenancies(id) on delete cascade,
  unit_id uuid not null references public.units(id) on delete cascade,
  sender_id uuid not null references public.profiles(id) on delete restrict,
  client_message_id uuid not null,
  body text not null default '' check (char_length(body) <= 4000),
  kind text not null default 'user' check (kind in ('user', 'system')),
  event_code text check (event_code is null or event_code in ('member.removed', 'tenancy.ended')),
  created_at timestamptz not null default now(),
  constraint messages_system_event_shape check (
    (kind = 'user' and event_code is null) or (kind = 'system' and body = '' and event_code is not null)
  ),
  constraint messages_body_not_blank check (char_length(btrim(body)) > 0 or body = ''),
  unique (sender_id, client_message_id)
);
create index if not exists messages_tenancy_seq_idx on public.messages(tenancy_id, seq desc);
create index if not exists messages_unit_created_idx on public.messages(unit_id, created_at desc);
alter table public.messages enable row level security;
revoke all on public.messages from anon;
grant select on public.messages to authenticated;
revoke insert, update, delete on public.messages from authenticated;

create table if not exists public.message_attachments (
  id uuid primary key default gen_random_uuid(),
  message_id uuid not null unique references public.messages(id) on delete cascade,
  tenancy_id uuid not null references public.tenancies(id) on delete cascade,
  uploader_id uuid not null references public.profiles(id) on delete restrict,
  storage_path text not null unique,
  mime_type text not null check (mime_type in ('image/jpeg', 'image/png', 'image/webp')),
  size_bytes integer not null check (size_bytes > 0 and size_bytes <= 10485760),
  created_at timestamptz not null default now()
);
create index if not exists message_attachments_message_idx on public.message_attachments(message_id);
alter table public.message_attachments enable row level security;
revoke all on public.message_attachments from anon, authenticated;

create table if not exists public.message_read_states (
  tenancy_id uuid not null references public.tenancies(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  last_delivered_seq bigint not null default 0 check (last_delivered_seq >= 0),
  last_read_seq bigint not null default 0 check (last_read_seq <= last_delivered_seq),
  updated_at timestamptz not null default now(),
  primary key (tenancy_id, user_id)
);
alter table public.message_read_states enable row level security;
revoke all on public.message_read_states from anon, authenticated;

-- T8 consumes this queue. It deliberately contains no body, filename or path.
create table if not exists public.message_notification_jobs (
  id bigint generated always as identity primary key,
  message_id uuid not null references public.messages(id) on delete cascade,
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'sent', 'failed')),
  attempts integer not null default 0,
  next_attempt_at timestamptz not null default now(),
  last_error_code text,
  created_at timestamptz not null default now(),
  sent_at timestamptz,
  unique (message_id, recipient_id)
);
create index if not exists message_notification_jobs_due_idx
  on public.message_notification_jobs(status, next_attempt_at) where status <> 'sent';
alter table public.message_notification_jobs enable row level security;
revoke all on public.message_notification_jobs from anon, authenticated;
grant select, insert, update, delete on public.message_notification_jobs to service_role;

create or replace function authz.message_owner_scope(p_tenancy_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.tenancies t
    join public.units u on u.id = t.unit_id
    join public.properties p on p.id = u.property_id
    where t.id = p_tenancy_id and p.owner_id = auth.uid()
  );
$$;

create or replace function authz.message_member_scope(p_tenancy_id uuid)
returns table (member_id uuid, joined_at timestamptz)
language sql stable security definer set search_path = public as $$
  select tm.id, tm.joined_at
  from public.tenancies t
  join public.tenant_members tm on tm.tenancy_id = t.id
  where t.id = p_tenancy_id and t.status = 'active'
    and tm.user_id = auth.uid() and tm.status = 'active';
$$;

create or replace function authz.can_read_message_tenancy(p_tenancy_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select authz.message_owner_scope(p_tenancy_id)
      or exists (select 1 from authz.message_member_scope(p_tenancy_id));
$$;

create or replace function authz.can_read_message(p_message public.messages)
returns boolean language sql stable security definer set search_path = public as $$
  select authz.message_owner_scope(p_message.tenancy_id)
      or exists (
        select 1 from authz.message_member_scope(p_message.tenancy_id) ms
        where p_message.created_at >= coalesce(ms.joined_at, p_message.created_at)
      );
$$;

create policy "messages select visible participants" on public.messages for select to authenticated
using (authz.can_read_message(messages));

-- Storage path: <tenancy-id>/<sender-user-id>/<upload-id>.<jpg|png|webp>.
create or replace function authz.message_file_path_valid(path text)
returns boolean language sql stable security definer set search_path = public as $$
  select array_length(storage.foldername(path), 1) = 2
    and (storage.foldername(path))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    and (storage.foldername(path))[2] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    and storage.filename(path) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}(-[a-z0-9_-]{1,40})?\.(jpg|jpeg|png|webp)$';
$$;

create or replace function authz.can_upload_message_file(path text)
returns boolean language sql stable security definer set search_path = public as $$
  select authz.message_file_path_valid(path)
    and (storage.foldername(path))[2]::uuid = auth.uid()
    and exists (
      select 1 from public.tenancies t
      where t.id = (storage.foldername(path))[1]::uuid and t.status = 'active'
    )
    and (
      authz.message_owner_scope((storage.foldername(path))[1]::uuid)
      or exists (select 1 from authz.message_member_scope((storage.foldername(path))[1]::uuid))
    );
$$;

create or replace function authz.can_read_message_file(path text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.message_attachments ma
    join public.messages m on m.id = ma.message_id
    where ma.storage_path = path and authz.can_read_message(m)
  );
$$;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('message-files', 'message-files', false, 10485760,
        array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update set
  public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "message files select participants" on storage.objects;
drop policy if exists "message files insert sender" on storage.objects;
create policy "message files select participants" on storage.objects for select to authenticated
using (bucket_id = 'message-files' and authz.can_read_message_file(name));
create policy "message files insert sender" on storage.objects for insert to authenticated
with check (bucket_id = 'message-files' and authz.can_upload_message_file(name));

revoke all on function authz.message_owner_scope(uuid) from public, anon;
revoke all on function authz.message_member_scope(uuid) from public, anon;
revoke all on function authz.can_read_message_tenancy(uuid) from public, anon;
revoke all on function authz.can_read_message(public.messages) from public, anon;
revoke all on function authz.message_file_path_valid(text) from public, anon;
revoke all on function authz.can_upload_message_file(text) from public, anon;
revoke all on function authz.can_read_message_file(text) from public, anon;
grant execute on function authz.message_owner_scope(uuid) to authenticated;
grant execute on function authz.message_member_scope(uuid) to authenticated;
grant execute on function authz.can_read_message_tenancy(uuid) to authenticated;
grant execute on function authz.can_read_message(public.messages) to authenticated;
grant execute on function authz.message_file_path_valid(text) to authenticated;
grant execute on function authz.can_upload_message_file(text) to authenticated;
grant execute on function authz.can_read_message_file(text) to authenticated;

create or replace function public.list_message_conversations()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_result jsonb;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;

  with accessible as (
    select t.id as tenancy_id, t.unit_id, t.status as tenancy_status,
           p.id as property_id, p.name as property_name, u.name as unit_name,
           tm.id as member_id, tm.role as member_role, tm.joined_at,
           case when p.owner_id = auth.uid() then 'landlord'
                else coalesce(tm.role, 'tenant') end as viewer_role
    from public.tenancies t
    join public.units u on u.id = t.unit_id
    join public.properties p on p.id = u.property_id
    left join public.tenant_members tm
      on tm.tenancy_id = t.id and tm.user_id = auth.uid() and tm.status = 'active'
    where p.owner_id = auth.uid()
       or (t.status = 'active' and tm.id is not null)
  ), visible_messages as (
    select m.* from public.messages m
    join accessible a on a.tenancy_id = m.tenancy_id
    where a.viewer_role = 'landlord' or m.created_at >= coalesce(a.joined_at, m.created_at)
  ), last_message as (
    select distinct on (vm.tenancy_id) vm.*
    from visible_messages vm order by vm.tenancy_id, vm.seq desc
  ), unread as (
    select vm.tenancy_id, count(*)::integer as count
    from visible_messages vm
    left join public.message_read_states rs
      on rs.tenancy_id = vm.tenancy_id and rs.user_id = auth.uid()
    where vm.sender_id <> auth.uid()
      and vm.seq > coalesce(rs.last_read_seq, 0)
    group by vm.tenancy_id
  )
  select coalesce((
    select jsonb_agg(row_json order by last_activity desc, unit_name)
    from (
      select jsonb_build_object(
        'tenancy', jsonb_build_object('id', a.tenancy_id, 'unit_id', a.unit_id, 'status', a.tenancy_status),
        'property', jsonb_build_object('id', a.property_id, 'name', a.property_name),
        'unit', jsonb_build_object('id', a.unit_id, 'name', a.unit_name),
        'viewer_role', a.viewer_role,
        'member_id', a.member_id,
        'last_message', case when lm.id is null then null else jsonb_build_object(
          'id', lm.id, 'body', lm.body, 'sender_id', lm.sender_id,
          'kind', lm.kind, 'event_code', lm.event_code,
          'created_at', lm.created_at, 'has_image', exists (
            select 1 from public.message_attachments ma where ma.message_id = lm.id
          )
        ) end,
        'unread_count', coalesce(u.count, 0),
        'last_read_seq', coalesce(rs.last_read_seq, 0),
        'last_delivered_seq', coalesce(rs.last_delivered_seq, 0)
      ) as row_json,
      coalesce(lm.created_at, t_created.created_at) as last_activity,
      a.unit_name as unit_name
      from accessible a
      join public.tenancies t_created on t_created.id = a.tenancy_id
      left join last_message lm on lm.tenancy_id = a.tenancy_id
      left join unread u on u.tenancy_id = a.tenancy_id
      left join public.message_read_states rs
        on rs.tenancy_id = a.tenancy_id and rs.user_id = auth.uid()
    ) rows
  ), '[]'::jsonb) into v_result;

  return v_result;
end;
$$;

revoke all on function public.list_message_conversations() from public, anon;
grant execute on function public.list_message_conversations() to authenticated;

create or replace function public.get_messages(
  p_tenancy_id uuid,
  p_before_seq bigint default null,
  p_limit integer default 40
)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_is_owner boolean;
  v_joined_at timestamptz;
  v_limit integer;
  v_result jsonb;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  v_limit := greatest(1, least(coalesce(p_limit, 40), 100));
  v_is_owner := authz.message_owner_scope(p_tenancy_id);
  select ms.joined_at into v_joined_at from authz.message_member_scope(p_tenancy_id) ms;
  if not v_is_owner and v_joined_at is null then
    raise exception 'active tenancy not found or access denied' using errcode = '42501';
  end if;

  with page as (
    select m.* from public.messages m
    where m.tenancy_id = p_tenancy_id
      and (v_is_owner or m.created_at >= v_joined_at)
      and (p_before_seq is null or m.seq < p_before_seq)
    order by m.seq desc limit v_limit
  )
  select jsonb_build_object(
    'messages', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'seq', p.seq, 'tenancy_id', p.tenancy_id,
        'sender_id', p.sender_id, 'sender_name', nullif(btrim(pr.display_name), ''),
        'body', p.body, 'kind', p.kind, 'event_code', p.event_code, 'created_at', p.created_at,
        'attachment', case when ma.id is null then null else jsonb_build_object(
          'id', ma.id, 'mime_type', ma.mime_type, 'size_bytes', ma.size_bytes
        ) end,
        'receipt', case when p.sender_id = auth.uid() and p.kind = 'user'
          then authz.message_receipt_summary(p.tenancy_id, p.sender_id, p.seq, p.created_at)
          else null end
      ) order by p.seq)
      from page p
      join public.profiles pr on pr.id = p.sender_id
      left join public.message_attachments ma on ma.message_id = p.id
    ), '[]'::jsonb),
    'has_more', (select count(*) from public.messages m
      where m.tenancy_id = p_tenancy_id and (v_is_owner or m.created_at >= v_joined_at)
        and (p_before_seq is null or m.seq < p_before_seq)) > v_limit,
    'last_read_seq', coalesce((select rs.last_read_seq from public.message_read_states rs
      where rs.tenancy_id = p_tenancy_id and rs.user_id = auth.uid()), 0)
  ) into v_result;

  return v_result;
end;
$$;

create or replace function authz.message_receipt_summary(
  p_tenancy_id uuid, p_sender_id uuid, p_seq bigint, p_created_at timestamptz
)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_result jsonb;
begin
  with recipients as (
    select p.owner_id as user_id, null::timestamptz as joined_at
    from public.tenancies t
    join public.units u on u.id = t.unit_id
    join public.properties p on p.id = u.property_id
    where t.id = p_tenancy_id
    union all
    select tm.user_id, tm.joined_at
    from public.tenant_members tm
    where tm.tenancy_id = p_tenancy_id and tm.status = 'active'
  ), eligible as (
    select r.user_id from recipients r
    where r.user_id <> p_sender_id
      and (r.joined_at is null or p_created_at >= r.joined_at)
    group by r.user_id
  )
  select jsonb_build_object(
    'recipient_count', count(*),
    'delivered_count', count(*) filter (where rs.last_delivered_seq >= p_seq),
    'read_count', count(*) filter (where rs.last_read_seq >= p_seq)
  ) into v_result
  from eligible e
  left join public.message_read_states rs
    on rs.tenancy_id = p_tenancy_id and rs.user_id = e.user_id;
  return coalesce(v_result, jsonb_build_object('recipient_count', 0, 'delivered_count', 0, 'read_count', 0));
end;
$$;
revoke all on function authz.message_receipt_summary(uuid, uuid, bigint, timestamptz) from public, anon, authenticated;

revoke all on function public.get_messages(uuid, bigint, integer) from public, anon;
grant execute on function public.get_messages(uuid, bigint, integer) to authenticated;

create or replace function public.send_message(
  p_tenancy_id uuid,
  p_client_message_id uuid,
  p_body text default '',
  p_storage_path text default null,
  p_mime_type text default null,
  p_size_bytes integer default null
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_tenancy public.tenancies;
  v_unit_id uuid;
  v_is_owner boolean;
  v_member public.tenant_members;
  v_existing public.messages;
  v_message public.messages;
  v_attachment public.message_attachments;
  v_body text;
  v_rate record;
  v_object storage.objects;
  v_recipient uuid;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  if p_client_message_id is null then raise exception 'client_message_id is required'; end if;
  v_body := btrim(coalesce(p_body, ''));
  if char_length(v_body) > 4000 then raise exception 'message too long' using errcode = '22001'; end if;

  -- Serialize retries with the same sender/client UUID so concurrent requests
  -- observe the winner instead of hitting the unique constraint.
  perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text || ':' || p_client_message_id::text, 0));

  select * into v_existing from public.messages m
  where m.sender_id = auth.uid() and m.client_message_id = p_client_message_id;
  if v_existing.id is not null then
    if v_existing.tenancy_id <> p_tenancy_id or v_existing.body <> v_body
       or exists (
         select 1 from public.message_attachments ma
         where ma.message_id = v_existing.id
           and (p_storage_path is null or ma.storage_path <> p_storage_path
                or ma.mime_type is distinct from p_mime_type
                or ma.size_bytes is distinct from p_size_bytes)
       )
       or (p_storage_path is not null and not exists (
         select 1 from public.message_attachments ma
         where ma.message_id = v_existing.id and ma.storage_path = p_storage_path
           and ma.mime_type = p_mime_type and ma.size_bytes = p_size_bytes
       )) then
      raise exception 'idempotency key reused with different message content' using errcode = '23505';
    end if;
    return jsonb_build_object('id', v_existing.id, 'seq', v_existing.seq,
      'tenancy_id', v_existing.tenancy_id, 'created_at', v_existing.created_at,
      'client_message_id', v_existing.client_message_id, 'duplicate', true);
  end if;

  select * into v_tenancy from public.tenancies t where t.id = p_tenancy_id for update;
  if v_tenancy.id is null then raise exception 'active tenancy not found or access denied' using errcode = '42501'; end if;
  v_unit_id := v_tenancy.unit_id;
  v_is_owner := authz.message_owner_scope(p_tenancy_id);
  select * into v_member from public.tenant_members tm
  where tm.tenancy_id = p_tenancy_id and tm.user_id = auth.uid() and tm.status = 'active'
  for update;
  if v_tenancy.status <> 'active' or (not v_is_owner and v_member.id is null) then
    raise exception 'active tenancy not found or access denied' using errcode = '42501';
  end if;
  if v_is_owner and not exists (
    select 1 from public.units u join public.properties p on p.id = u.property_id
    where u.id = v_unit_id and p.owner_id = auth.uid()
  ) then raise exception 'access denied' using errcode = '42501'; end if;

  if v_body = '' and p_storage_path is null then
    raise exception 'message body or image is required';
  end if;
  if p_storage_path is not null then
    if p_mime_type not in ('image/jpeg', 'image/png', 'image/webp')
       or p_size_bytes is null or p_size_bytes <= 0 or p_size_bytes > 10485760 then
      raise exception 'invalid message image metadata';
    end if;
    select * into v_object from storage.objects o
    where o.bucket_id = 'message-files' and o.name = p_storage_path;
    if v_object.id is null or not authz.can_upload_message_file(p_storage_path)
       or (storage.foldername(p_storage_path))[1]::uuid <> p_tenancy_id then
      raise exception 'message image not found in sender scope' using errcode = '42501';
    end if;
    if exists (select 1 from public.message_attachments ma where ma.storage_path = p_storage_path) then
      raise exception 'message image already attached' using errcode = '23505';
    end if;
  end if;

  select * into v_rate from public.edge_consume_rate_limit('message-send', auth.uid()::text, 30, 60);
  if not v_rate.allowed then
    raise exception 'message rate limit exceeded; retry after % seconds', v_rate.retry_after_seconds
      using errcode = '42501';
  end if;

  insert into public.messages (tenancy_id, unit_id, sender_id, client_message_id, body)
  values (p_tenancy_id, v_unit_id, auth.uid(), p_client_message_id, v_body)
  returning * into v_message;

  if p_storage_path is not null then
    insert into public.message_attachments (message_id, tenancy_id, uploader_id, storage_path, mime_type, size_bytes)
    values (v_message.id, p_tenancy_id, auth.uid(), p_storage_path, p_mime_type, p_size_bytes)
    returning * into v_attachment;
  end if;

  for v_recipient in
    select p.owner_id from public.units u join public.properties p on p.id = u.property_id
    where u.id = v_unit_id and p.owner_id <> auth.uid()
    union
    select tm.user_id from public.tenant_members tm
    where tm.tenancy_id = p_tenancy_id and tm.status = 'active' and tm.user_id <> auth.uid()
  loop
    insert into public.message_notification_jobs (message_id, recipient_id)
    values (v_message.id, v_recipient) on conflict do nothing;
  end loop;

  insert into public.audit_events (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  select auth.uid(), 'message.sent', 'message', v_message.id, p.id, v_unit_id,
         jsonb_build_object('tenancy_id', p_tenancy_id, 'has_image', p_storage_path is not null)
  from public.units u join public.properties p on p.id = u.property_id where u.id = v_unit_id;

  return jsonb_build_object('id', v_message.id, 'seq', v_message.seq,
    'tenancy_id', v_message.tenancy_id, 'created_at', v_message.created_at,
    'client_message_id', v_message.client_message_id,
    'attachment', case when v_attachment.id is null then null else jsonb_build_object(
      'id', v_attachment.id, 'mime_type', v_attachment.mime_type, 'size_bytes', v_attachment.size_bytes
    ) end, 'duplicate', false);
end;
$$;

revoke all on function public.send_message(uuid, uuid, text, text, text, integer) from public, anon;
grant execute on function public.send_message(uuid, uuid, text, text, text, integer) to authenticated;

create or replace function public.mark_messages_delivered(p_tenancy_id uuid, p_seq bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_is_owner boolean;
  v_joined_at timestamptz;
  v_max_seq bigint;
  v_seq bigint;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  v_is_owner := authz.message_owner_scope(p_tenancy_id);
  select ms.joined_at into v_joined_at from authz.message_member_scope(p_tenancy_id) ms;
  if not v_is_owner and v_joined_at is null then
    raise exception 'active tenancy not found or access denied' using errcode = '42501';
  end if;
  select max(m.seq) into v_max_seq from public.messages m
  where m.tenancy_id = p_tenancy_id and (v_is_owner or m.created_at >= v_joined_at);
  v_seq := least(greatest(coalesce(p_seq, 0), 0), coalesce(v_max_seq, 0));

  insert into public.message_read_states as rs
    (tenancy_id, user_id, last_delivered_seq, last_read_seq, updated_at)
  values (p_tenancy_id, auth.uid(), v_seq, 0, now())
  on conflict (tenancy_id, user_id) do update set
    last_delivered_seq = greatest(rs.last_delivered_seq, v_seq),
    last_read_seq = rs.last_read_seq,
    updated_at = now();

  return (select jsonb_build_object('tenancy_id', p_tenancy_id,
    'last_delivered_seq', rs.last_delivered_seq, 'last_read_seq', rs.last_read_seq)
    from public.message_read_states rs where rs.tenancy_id = p_tenancy_id and rs.user_id = auth.uid());
end;
$$;

revoke all on function public.mark_messages_delivered(uuid, bigint) from public, anon;
grant execute on function public.mark_messages_delivered(uuid, bigint) to authenticated;

create or replace function public.mark_messages_read(p_tenancy_id uuid, p_seq bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_is_owner boolean;
  v_joined_at timestamptz;
  v_max_seq bigint;
  v_seq bigint;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  v_is_owner := authz.message_owner_scope(p_tenancy_id);
  select ms.joined_at into v_joined_at from authz.message_member_scope(p_tenancy_id) ms;
  if not v_is_owner and v_joined_at is null then
    raise exception 'active tenancy not found or access denied' using errcode = '42501';
  end if;
  select max(m.seq) into v_max_seq from public.messages m
  where m.tenancy_id = p_tenancy_id and (v_is_owner or m.created_at >= v_joined_at);
  v_seq := least(greatest(coalesce(p_seq, 0), 0), coalesce(v_max_seq, 0));

  insert into public.message_read_states as rs
    (tenancy_id, user_id, last_delivered_seq, last_read_seq, updated_at)
  values (p_tenancy_id, auth.uid(), v_seq, v_seq, now())
  on conflict (tenancy_id, user_id) do update set
    last_delivered_seq = greatest(rs.last_delivered_seq, v_seq),
    last_read_seq = greatest(rs.last_read_seq, v_seq),
    updated_at = now();

  return (select jsonb_build_object('tenancy_id', p_tenancy_id,
    'last_delivered_seq', rs.last_delivered_seq, 'last_read_seq', rs.last_read_seq)
    from public.message_read_states rs where rs.tenancy_id = p_tenancy_id and rs.user_id = auth.uid());
end;
$$;

revoke all on function public.mark_messages_read(uuid, bigint) from public, anon;
grant execute on function public.mark_messages_read(uuid, bigint) to authenticated;

create or replace function public.get_message_attachment_access(p_attachment_id uuid)
returns table (attachment_id uuid, message_id uuid, mime_type text, size_bytes integer, storage_path text)
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then return; end if;
  return query
  select ma.id, ma.message_id, ma.mime_type, ma.size_bytes, ma.storage_path
  from public.message_attachments ma
  join public.messages m on m.id = ma.message_id
  where ma.id = p_attachment_id and authz.can_read_message(m);
end;
$$;

revoke all on function public.get_message_attachment_access(uuid) from public, anon;
grant execute on function public.get_message_attachment_access(uuid) to authenticated;

create or replace function public.record_message_system_event()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_tenancy_id uuid;
  v_unit_id uuid;
  v_actor uuid := auth.uid();
  v_recipient uuid;
  v_message public.messages;
  v_code text;
begin
  if tg_table_name = 'tenant_members' then
    if new.status is distinct from 'removed' or old.status = 'removed' then return new; end if;
    v_tenancy_id := new.tenancy_id;
    v_code := 'member.removed';
  elsif tg_table_name = 'tenancies' then
    if new.status is distinct from 'ended' or old.status = 'ended' then return new; end if;
    v_tenancy_id := new.id;
    v_code := 'tenancy.ended';
  else
    return new;
  end if;
  select unit_id into v_unit_id from public.tenancies where id = v_tenancy_id;
  if v_unit_id is null then return new; end if;
  insert into public.messages (tenancy_id, unit_id, sender_id, client_message_id, body, kind, event_code)
  values (v_tenancy_id, v_unit_id, coalesce(v_actor,
    (select owner_id from public.properties p join public.units u on u.property_id = p.id where u.id = v_unit_id)),
    gen_random_uuid(), '', 'system', v_code)
  returning * into v_message;

  for v_recipient in
    select p.owner_id from public.units u join public.properties p on p.id = u.property_id
    where u.id = v_unit_id and p.owner_id <> coalesce(v_actor, '00000000-0000-0000-0000-000000000000')
    union
    select tm.user_id from public.tenant_members tm
    where tm.tenancy_id = v_tenancy_id and tm.status = 'active'
      and tm.user_id <> coalesce(v_actor, '00000000-0000-0000-0000-000000000000')
  loop
    insert into public.message_notification_jobs (message_id, recipient_id)
    values (v_message.id, v_recipient) on conflict do nothing;
  end loop;
  return new;
end;
$$;
revoke all on function public.record_message_system_event() from public, anon, authenticated;

drop trigger if exists messages_system_member_removed on public.tenant_members;
create trigger messages_system_member_removed
after update of status on public.tenant_members
for each row execute function public.record_message_system_event();
drop trigger if exists messages_system_tenancy_ended on public.tenancies;
create trigger messages_system_tenancy_ended
after update of status on public.tenancies
for each row execute function public.record_message_system_event();

drop policy if exists "message realtime select participants" on realtime.messages;
create policy "message realtime select participants" on realtime.messages for select to authenticated
using (
  realtime.topic() ~ '^messages:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  and authz.can_read_message_tenancy(substring(realtime.topic() from 10)::uuid)
);

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'messages'
  ) then
    alter publication supabase_realtime add table public.messages;
  end if;
end $$;
