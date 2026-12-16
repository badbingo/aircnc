-- Marketplace pre-application inquiries.
--
-- This is intentionally a separate communication context from tenancy messages
-- and application_messages. Participation grants no tenancy, Unit, disclosure,
-- maintenance or private application access. All writes go through RPCs; direct
-- table privileges are SELECT-only for participants and there are no client
-- INSERT/UPDATE/DELETE grants.

create table if not exists public.market_inquiries (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings(id) on delete restrict,
  applicant_id uuid not null references public.profiles(id) on delete restrict,
  -- Public listing summary only. Never copy an address, contact detail or answer.
  listing_title text not null check (char_length(btrim(listing_title)) between 1 and 120),
  area_summary text check (area_summary is null or char_length(area_summary) <= 160),
  status text not null default 'waiting_landlord'
    check (status in ('waiting_landlord', 'waiting_applicant', 'closed')),
  last_message_at timestamptz,
  last_sender_id uuid references public.profiles(id) on delete set null,
  closed_by uuid references public.profiles(id) on delete set null,
  closed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (listing_id, applicant_id)
);

create index if not exists market_inquiries_applicant_idx
  on public.market_inquiries(applicant_id, last_message_at desc nulls last, updated_at desc);
create index if not exists market_inquiries_listing_idx
  on public.market_inquiries(listing_id, updated_at desc);
create index if not exists market_inquiries_last_sender_idx
  on public.market_inquiries(last_sender_id);

create table if not exists public.market_inquiry_messages (
  id uuid primary key default gen_random_uuid(),
  inquiry_id uuid not null references public.market_inquiries(id) on delete restrict,
  sender_id uuid references public.profiles(id) on delete set null,
  client_message_id uuid not null,
  body text not null check (char_length(btrim(body)) between 1 and 4000),
  created_at timestamptz not null default now(),
  unique (sender_id, client_message_id)
);

create index if not exists market_inquiry_messages_inquiry_idx
  on public.market_inquiry_messages(inquiry_id, created_at, id);

create table if not exists public.market_inquiry_read_states (
  inquiry_id uuid not null references public.market_inquiries(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  last_read_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (inquiry_id, user_id)
);

create index if not exists market_inquiry_read_states_user_idx
  on public.market_inquiry_read_states(user_id, inquiry_id);

create or replace function authz.can_read_market_inquiry(
  target_inquiry uuid,
  target_user uuid default auth.uid()
)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp as $$
  select target_user is not null and exists (
    select 1 from public.market_inquiries q
    where q.id = target_inquiry
      and (
        q.applicant_id = target_user
        or authz.can_manage_listing(q.listing_id, target_user)
      )
  );
$$;

revoke all on function authz.can_read_market_inquiry(uuid, uuid) from public, anon;
grant execute on function authz.can_read_market_inquiry(uuid, uuid) to authenticated;

alter table public.market_inquiries enable row level security;
alter table public.market_inquiry_messages enable row level security;
alter table public.market_inquiry_read_states enable row level security;

revoke all on public.market_inquiries, public.market_inquiry_messages,
  public.market_inquiry_read_states from public, anon, authenticated;
-- Reads intentionally use the allowlisted JSON RPCs. In particular, do not
-- expose market_inquiries.applicant_id through a direct table SELECT grant.
-- Security-definer helper functions can still evaluate RLS/relationships.

drop policy if exists "market inquiries participants select" on public.market_inquiries;
create policy "market inquiries participants select" on public.market_inquiries
for select to authenticated
using (authz.can_read_market_inquiry(id, auth.uid()));

drop policy if exists "market inquiry messages participants select" on public.market_inquiry_messages;
create policy "market inquiry messages participants select" on public.market_inquiry_messages
for select to authenticated
using (authz.can_read_market_inquiry(inquiry_id, auth.uid()));

drop trigger if exists market_inquiry_messages_immutable on public.market_inquiry_messages;
create trigger market_inquiry_messages_immutable
before update or delete on public.market_inquiry_messages
for each row execute function public.marketplace_event_immutable('sender_id');

-- ---------------------------------------------------------------------------
-- Internal DTO helpers
-- ---------------------------------------------------------------------------

create or replace function public.market_inquiry_summary(p_inquiry_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp as $$
  select jsonb_build_object(
    'id', q.id,
    'listing_id', q.listing_id,
    'listing_title', q.listing_title,
    'area_summary', q.area_summary,
    'status', q.status,
    'last_message_at', q.last_message_at,
    'created_at', q.created_at,
    'updated_at', q.updated_at,
    'closed_at', q.closed_at,
    'viewer_role', case when q.applicant_id = auth.uid() then 'applicant' else 'landlord' end,
    'unread_count', (
      select count(*)::integer
      from public.market_inquiry_messages m
      where m.inquiry_id = q.id
        and m.sender_id is distinct from auth.uid()
        and m.created_at > coalesce((
          select r.last_read_at from public.market_inquiry_read_states r
          where r.inquiry_id = q.id and r.user_id = auth.uid()
        ), 'epoch'::timestamptz)
    ),
    'last_message_body', (
      select left(m.body, 240)
      from public.market_inquiry_messages m
      where m.inquiry_id = q.id
      order by m.created_at desc, m.id desc limit 1
    )
  )
  from public.market_inquiries q
  where q.id = p_inquiry_id;
$$;

revoke all on function public.market_inquiry_summary(uuid) from public, anon, authenticated;

create or replace function public.list_market_inquiries(p_scope text default 'all')
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'authentication_required' using errcode = '42501'; end if;
  if coalesce(p_scope, 'all') not in ('all', 'mine', 'landlord') then
    raise exception 'invalid inquiry scope' using errcode = '22023';
  end if;

  return coalesce((
    select jsonb_agg(public.market_inquiry_summary(q.id) order by q.updated_at desc, q.id desc)
    from public.market_inquiries q
    where (p_scope in ('all', 'mine') and q.applicant_id = auth.uid())
       or (p_scope in ('all', 'landlord') and authz.can_manage_listing(q.listing_id, auth.uid()))
  ), '[]'::jsonb);
end;
$$;

create or replace function public.get_market_inquiry(p_inquiry_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp as $$
begin
  if auth.uid() is null or not authz.can_read_market_inquiry(p_inquiry_id, auth.uid()) then
    raise exception 'market inquiry not found or access denied' using errcode = '42501';
  end if;
  return public.market_inquiry_summary(p_inquiry_id);
end;
$$;

create or replace function public.list_market_inquiry_messages(
  p_inquiry_id uuid,
  p_limit integer default 200
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp as $$
declare
  v_limit integer := greatest(1, least(coalesce(p_limit, 200), 500));
begin
  if auth.uid() is null or not authz.can_read_market_inquiry(p_inquiry_id, auth.uid()) then
    raise exception 'market inquiry not found or access denied' using errcode = '42501';
  end if;

  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', m.id,
      'inquiry_id', m.inquiry_id,
      'sender_id', m.sender_id,
      'sender_role', case when m.sender_id = q.applicant_id then 'applicant' else 'landlord' end,
      'mine', m.sender_id = auth.uid(),
      'body', m.body,
      'created_at', m.created_at
    ) order by m.created_at, m.id)
    from (
      select recent.* from public.market_inquiry_messages recent
      where recent.inquiry_id = p_inquiry_id
      order by recent.created_at desc, recent.id desc
      limit v_limit
    ) m
    cross join public.market_inquiries q
    where q.id = p_inquiry_id
  ), '[]'::jsonb);
end;
$$;

-- ---------------------------------------------------------------------------
-- Commands
-- ---------------------------------------------------------------------------

create or replace function public.start_market_inquiry(
  p_listing_id uuid,
  p_body text,
  p_client_message_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp as $$
declare
  v_listing public.listings%rowtype;
  v_inquiry public.market_inquiries%rowtype;
  v_message public.market_inquiry_messages%rowtype;
begin
  if auth.uid() is null or p_client_message_id is null then
    raise exception 'authentication_and_client_message_id_required' using errcode = '42501';
  end if;
  if char_length(btrim(coalesce(p_body, ''))) not between 1 and 4000 then
    raise exception 'invalid message body' using errcode = '22023';
  end if;

  -- A retry returns the original conversation even if the listing has since
  -- paused or closed, but never accepts a different body under the same key.
  select m.* into v_message from public.market_inquiry_messages m
  where m.sender_id = auth.uid() and m.client_message_id = p_client_message_id;
  if v_message.id is not null then
    select q.* into v_inquiry from public.market_inquiries q where q.id = v_message.inquiry_id;
    if v_inquiry.listing_id <> p_listing_id or v_message.body <> btrim(p_body) then
      raise exception 'client_message_id_reused_with_different_content' using errcode = '23505';
    end if;
    return public.market_inquiry_summary(v_inquiry.id);
  end if;

  select * into v_listing from public.listings l where l.id = p_listing_id for share;
  if v_listing.id is null or v_listing.status <> 'published' or v_listing.closed_at is not null then
    raise exception 'listing_not_available' using errcode = '42501';
  end if;
  if authz.can_manage_listing(v_listing.id, auth.uid()) then
    raise exception 'landlord_cannot_inquire_about_own_listing' using errcode = '42501';
  end if;

  select q.* into v_inquiry from public.market_inquiries q
  where q.listing_id = p_listing_id and q.applicant_id = auth.uid()
  for update;

  if v_inquiry.id is null then
    insert into public.market_inquiries (
      listing_id, applicant_id, listing_title, area_summary, status
    ) values (
      p_listing_id, auth.uid(), left(btrim(v_listing.title), 120),
      nullif(v_listing.area_summary, ''), 'waiting_landlord'
    )
    on conflict (listing_id, applicant_id) do nothing
    returning * into v_inquiry;

    if v_inquiry.id is null then
      select q.* into v_inquiry from public.market_inquiries q
      where q.listing_id = p_listing_id and q.applicant_id = auth.uid()
      for update;
    end if;
  end if;

  if v_inquiry.status = 'closed' then
    raise exception 'market_inquiry_closed' using errcode = '23514';
  end if;

  insert into public.market_inquiry_messages (inquiry_id, sender_id, client_message_id, body, created_at)
  values (v_inquiry.id, auth.uid(), p_client_message_id, btrim(p_body), clock_timestamp())
  on conflict (sender_id, client_message_id) do nothing
  returning * into v_message;

  if v_message.id is null then
    select m.* into v_message from public.market_inquiry_messages m
    where m.sender_id = auth.uid() and m.client_message_id = p_client_message_id;
    if v_message.inquiry_id <> v_inquiry.id or v_message.body <> btrim(p_body) then
      raise exception 'client_message_id_reused_with_different_content' using errcode = '23505';
    end if;
    return public.market_inquiry_summary(v_inquiry.id);
  end if;

  update public.market_inquiries q set
    status = 'waiting_landlord',
    last_message_at = v_message.created_at,
    last_sender_id = auth.uid(),
    closed_by = null,
    closed_at = null,
    updated_at = now()
  where q.id = v_inquiry.id
  returning * into v_inquiry;

  perform public.mark_inquiry_read_internal(v_inquiry.id, auth.uid());
  return public.market_inquiry_summary(v_inquiry.id);
exception when unique_violation then
  -- Concurrent first messages for the same listing/applicant converge on the
  -- existing conversation. The client still retries with its own idempotency
  -- key if its message did not win the insert.
  select q.* into v_inquiry from public.market_inquiries q
  where q.listing_id = p_listing_id and q.applicant_id = auth.uid();
  if v_inquiry.id is not null then
    select m.* into v_message from public.market_inquiry_messages m
    where m.sender_id = auth.uid() and m.client_message_id = p_client_message_id;
    if v_message.id is not null and v_message.body = btrim(p_body) then
      return public.market_inquiry_summary(v_inquiry.id);
    end if;
  end if;
  raise;
end;
$$;

-- Internal helper declared after start is allowed at execution time because
-- PL/pgSQL resolves the function when the statement runs.
create or replace function public.mark_inquiry_read_internal(
  p_inquiry_id uuid,
  p_user_id uuid
) returns void
language sql
security definer
set search_path = public, pg_temp as $$
  insert into public.market_inquiry_read_states (inquiry_id, user_id, last_read_at, updated_at)
  values (p_inquiry_id, p_user_id, clock_timestamp(), now())
  on conflict (inquiry_id, user_id) do update
    set last_read_at = greatest(public.market_inquiry_read_states.last_read_at, excluded.last_read_at),
        updated_at = now();
$$;

revoke all on function public.mark_inquiry_read_internal(uuid, uuid) from public, anon, authenticated;

create or replace function public.send_market_inquiry_message(
  p_inquiry_id uuid,
  p_body text,
  p_client_message_id uuid,
  p_reopen boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp as $$
declare
  v_inquiry public.market_inquiries%rowtype;
  v_message public.market_inquiry_messages%rowtype;
  v_is_landlord boolean;
  v_new_status text;
begin
  if auth.uid() is null or p_client_message_id is null then
    raise exception 'authentication_and_client_message_id_required' using errcode = '42501';
  end if;
  if char_length(btrim(coalesce(p_body, ''))) not between 1 and 4000 then
    raise exception 'invalid message body' using errcode = '22023';
  end if;

  select m.* into v_message from public.market_inquiry_messages m
  where m.sender_id = auth.uid() and m.client_message_id = p_client_message_id;
  if v_message.id is not null then
    if v_message.inquiry_id <> p_inquiry_id or v_message.body <> btrim(p_body) then
      raise exception 'client_message_id_reused_with_different_content' using errcode = '23505';
    end if;
    return jsonb_build_object(
      'id', v_message.id, 'inquiry_id', v_message.inquiry_id,
      'sender_id', v_message.sender_id, 'mine', true,
      'body', v_message.body, 'created_at', v_message.created_at
    );
  end if;

  select q.* into v_inquiry from public.market_inquiries q
  where q.id = p_inquiry_id for update;
  if v_inquiry.id is null or not authz.can_read_market_inquiry(p_inquiry_id, auth.uid()) then
    raise exception 'market inquiry not found or access denied' using errcode = '42501';
  end if;
  if v_inquiry.status = 'closed' and not p_reopen then
    raise exception 'market_inquiry_closed' using errcode = '23514';
  end if;

  v_is_landlord := v_inquiry.applicant_id <> auth.uid();
  v_new_status := case when v_is_landlord then 'waiting_applicant' else 'waiting_landlord' end;

  insert into public.market_inquiry_messages (inquiry_id, sender_id, client_message_id, body, created_at)
  values (p_inquiry_id, auth.uid(), p_client_message_id, btrim(p_body), clock_timestamp())
  on conflict (sender_id, client_message_id) do nothing
  returning * into v_message;

  if v_message.id is null then
    select m.* into v_message from public.market_inquiry_messages m
    where m.sender_id = auth.uid() and m.client_message_id = p_client_message_id;
    if v_message.inquiry_id <> p_inquiry_id or v_message.body <> btrim(p_body) then
      raise exception 'client_message_id_reused_with_different_content' using errcode = '23505';
    end if;
    return jsonb_build_object(
      'id', v_message.id, 'inquiry_id', v_message.inquiry_id,
      'sender_id', v_message.sender_id, 'mine', true,
      'body', v_message.body, 'created_at', v_message.created_at,
      'inquiry_status', v_inquiry.status
    );
  end if;

  update public.market_inquiries q set
    status = v_new_status,
    last_message_at = v_message.created_at,
    last_sender_id = auth.uid(),
    closed_by = null,
    closed_at = null,
    updated_at = now()
  where q.id = p_inquiry_id;

  perform public.mark_inquiry_read_internal(p_inquiry_id, auth.uid());

  return jsonb_build_object(
    'id', v_message.id, 'inquiry_id', v_message.inquiry_id,
    'sender_id', v_message.sender_id,
    'sender_role', case when v_is_landlord then 'landlord' else 'applicant' end,
    'mine', true, 'body', v_message.body, 'created_at', v_message.created_at,
    'inquiry_status', v_new_status
  );
end;
$$;

create or replace function public.close_market_inquiry(p_inquiry_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp as $$
declare
  v_inquiry public.market_inquiries%rowtype;
begin
  if auth.uid() is null or not authz.can_read_market_inquiry(p_inquiry_id, auth.uid()) then
    raise exception 'market inquiry not found or access denied' using errcode = '42501';
  end if;
  select q.* into v_inquiry from public.market_inquiries q where q.id = p_inquiry_id for update;
  if v_inquiry.status <> 'closed' then
    update public.market_inquiries q set
      status = 'closed', closed_by = auth.uid(), closed_at = now(), updated_at = now()
    where q.id = p_inquiry_id
    returning * into v_inquiry;
  end if;
  perform public.mark_inquiry_read_internal(p_inquiry_id, auth.uid());
  return public.market_inquiry_summary(p_inquiry_id);
end;
$$;

create or replace function public.mark_market_inquiry_read(p_inquiry_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp as $$
begin
  if auth.uid() is null or not authz.can_read_market_inquiry(p_inquiry_id, auth.uid()) then
    raise exception 'market inquiry not found or access denied' using errcode = '42501';
  end if;
  perform public.mark_inquiry_read_internal(p_inquiry_id, auth.uid());
end;
$$;

revoke all on function public.list_market_inquiries(text),
  public.get_market_inquiry(uuid), public.list_market_inquiry_messages(uuid, integer),
  public.start_market_inquiry(uuid, text, uuid),
  public.send_market_inquiry_message(uuid, text, uuid, boolean),
  public.close_market_inquiry(uuid), public.mark_market_inquiry_read(uuid)
  from public, anon;
grant execute on function public.list_market_inquiries(text),
  public.get_market_inquiry(uuid), public.list_market_inquiry_messages(uuid, integer),
  public.start_market_inquiry(uuid, text, uuid),
  public.send_market_inquiry_message(uuid, text, uuid, boolean),
  public.close_market_inquiry(uuid), public.mark_market_inquiry_read(uuid)
  to authenticated;
