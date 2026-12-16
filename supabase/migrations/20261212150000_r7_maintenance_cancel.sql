-- R7: safe cancellation of mistaken or abandoned maintenance requests.
-- Cancellation is a terminal read-only workflow state. The request, timeline
-- and attachments are retained; no hard delete or status-history rewrite is
-- introduced.

alter table public.maintenance_requests
  drop constraint if exists maintenance_requests_status_check;
alter table public.maintenance_requests
  add constraint maintenance_requests_status_check check (status in (
    'submitted', 'in_progress', 'resolved', 'closed', 'reopened', 'cancelled'
  ));

alter table public.maintenance_events
  drop constraint if exists maintenance_events_event_type_check;
alter table public.maintenance_events
  add constraint maintenance_events_event_type_check check (event_type in (
    'submitted', 'comment', 'acknowledge', 'resolve', 'close', 'reopen', 'cancel'
  ));

alter table public.maintenance_events
  drop constraint if exists maintenance_events_from_status_check;
alter table public.maintenance_events
  add constraint maintenance_events_from_status_check check (
    from_status is null or from_status in (
      'submitted', 'in_progress', 'resolved', 'closed', 'reopened', 'cancelled'
    )
  );

alter table public.maintenance_events
  drop constraint if exists maintenance_events_to_status_check;
alter table public.maintenance_events
  add constraint maintenance_events_to_status_check check (
    to_status is null or to_status in (
      'submitted', 'in_progress', 'resolved', 'closed', 'reopened', 'cancelled'
    )
  );

alter table public.maintenance_events
  drop constraint if exists maintenance_event_status_shape;
alter table public.maintenance_events
  add constraint maintenance_event_status_shape check (
    (event_type = 'comment' and from_status is null and to_status is null)
    or (event_type = 'submitted' and from_status is null and to_status = 'submitted')
    or (event_type in ('acknowledge', 'resolve', 'close', 'reopen', 'cancel')
        and from_status is not null and to_status is not null)
  );

-- Defence in depth for enhanced quote/approval RPCs as well as the legacy
-- timeline RPC. Once cancelled, no request columns may be updated. Existing
-- event and attachment immutability triggers remain unchanged.
create or replace function public.prevent_cancelled_maintenance_request_mutation()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if old.status = 'cancelled' then
    raise exception 'cancelled maintenance requests are read-only' using errcode = '55000';
  end if;
  return new;
end;
$$;

revoke all on function public.prevent_cancelled_maintenance_request_mutation()
  from public, anon, authenticated;

drop trigger if exists prevent_cancelled_maintenance_request_mutation
  on public.maintenance_requests;
create trigger prevent_cancelled_maintenance_request_mutation
before update on public.maintenance_requests
for each row execute function public.prevent_cancelled_maintenance_request_mutation();

-- Latest definition before this migration:
-- supabase/migrations/20261210140000_landlord_maintenance_submission.sql
-- Keep its owner/tenant scope, attachment validation, rate limit, audit and
-- idempotency semantics. Only the cancel action and terminal-state guard differ.
create or replace function public.add_maintenance_event(
  p_request_id uuid,
  p_client_event_id uuid,
  p_action text,
  p_body text default '',
  p_expected_status text default null,
  p_attachments jsonb default '[]'::jsonb
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_request public.maintenance_requests;
  v_context record;
  v_existing public.maintenance_events;
  v_event public.maintenance_events;
  v_normalized jsonb;
  v_existing_attachments jsonb;
  v_item jsonb;
  v_target text;
  v_is_owner boolean;
  v_rate record;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  if p_client_event_id is null then raise exception 'client_event_id is required'; end if;
  if p_action not in ('comment', 'acknowledge', 'resolve', 'close', 'reopen', 'cancel') then
    raise exception 'invalid maintenance action';
  end if;
  p_body := btrim(coalesce(p_body, ''));
  if char_length(p_body) > 2000 then raise exception 'event body is too long'; end if;

  perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text || ':maintenance-event:' || p_client_event_id::text, 0));
  select * into v_existing from public.maintenance_events e
  where e.actor_id = auth.uid() and e.client_event_id = p_client_event_id;
  v_normalized := authz.maintenance_normalize_attachments(p_attachments);

  if v_existing.id is not null then
    if not authz.can_read_maintenance_request(v_existing.request_id) then
      raise exception 'access denied' using errcode = '42501';
    end if;
    select coalesce(jsonb_agg(jsonb_build_object(
      'storage_path', a.storage_path, 'mime_type', a.mime_type,
      'size_bytes', a.size_bytes, 'kind', a.kind
    ) order by a.storage_path), '[]'::jsonb) into v_existing_attachments
    from public.maintenance_attachments a where a.event_id = v_existing.id;
    if v_existing.request_id <> p_request_id or v_existing.event_type <> p_action
       or v_existing.body <> p_body or v_existing_attachments <> v_normalized then
      raise exception 'idempotency key reused with different event content' using errcode = '23505';
    end if;
    return jsonb_build_object('id', v_existing.id, 'request_id', v_existing.request_id,
      'created_at', v_existing.created_at, 'duplicate', true);
  end if;

  select * into v_request from public.maintenance_requests r where r.id = p_request_id for update;
  if v_request.id is null then raise exception 'maintenance request not found or access denied' using errcode = '42501'; end if;
  if v_request.tenancy_id is null then
    if not exists (
      select 1 from public.units u
      join public.properties p on p.id = u.property_id
      where u.id = v_request.unit_id and p.owner_id = auth.uid()
        and u.archived_at is null and p.archived_at is null
    ) then
      raise exception 'active maintenance tenancy required or access revoked' using errcode = '42501';
    end if;
    v_is_owner := true;
  else
    select * into v_context from authz.maintenance_context(v_request.tenancy_id) c;
    if v_context.unit_id is null or not v_context.active then
      raise exception 'active maintenance tenancy not found or access denied' using errcode = '42501';
    end if;
    v_is_owner := v_context.is_owner;
    if not v_is_owner and v_context.member_id is null then
      raise exception 'access denied' using errcode = '42501';
    end if;
  end if;

  if v_request.status = 'cancelled' then
    raise exception 'cancelled maintenance requests are read-only';
  end if;

  if p_action = 'comment' then
    if p_body = '' and jsonb_array_length(v_normalized) = 0 then
      raise exception 'comment body or attachment is required';
    end if;
  elsif p_action = 'reopen' then
    if v_is_owner then raise exception 'only the resident can reopen a request'; end if;
    if char_length(p_body) < 5 then raise exception 'reopen reason is required'; end if;
    if v_request.status not in ('resolved', 'closed') then
      raise exception 'only resolved or closed requests can be reopened';
    end if;
    v_target := 'reopened';
  else
    if not v_is_owner then raise exception 'only the landlord can perform this status action' using errcode = '42501'; end if;
    if p_action = 'cancel' then
      if v_request.status not in ('submitted', 'reopened', 'in_progress') then
        raise exception 'only submitted, reopened or in-progress requests can be cancelled';
      end if;
      -- The reason is optional. An empty body remains a valid audit event.
      v_target := 'cancelled';
    elsif p_action = 'acknowledge' then
      if v_request.status not in ('submitted', 'reopened') then
        raise exception 'only submitted or reopened requests can be acknowledged';
      end if;
      v_target := 'in_progress';
    elsif p_action = 'resolve' then
      if v_request.status <> 'in_progress' then raise exception 'only in-progress requests can be resolved'; end if;
      if p_body = '' then raise exception 'resolution note is required'; end if;
      v_target := 'resolved';
    elsif p_action = 'close' then
      if v_request.status <> 'resolved' then raise exception 'only resolved requests can be closed'; end if;
      v_target := 'closed';
    end if;
  end if;

  if p_action <> 'comment' then
    if p_expected_status is null or p_expected_status <> v_request.status then
      raise exception 'request status changed; refresh the timeline and retry';
    end if;
  end if;

  if v_request.tenancy_id is null then
    v_normalized := public.validate_landlord_unit_maintenance_attachments(
      v_request.unit_id, p_attachments, v_is_owner
    );
  else
    v_normalized := public.validate_maintenance_attachments(v_request.tenancy_id, p_attachments, v_is_owner);
  end if;

  select * into v_rate from public.edge_consume_rate_limit('maintenance-event', auth.uid()::text, 60, 60);
  if not v_rate.allowed then
    raise exception 'maintenance rate limit exceeded; retry after % seconds', v_rate.retry_after_seconds using errcode = '42501';
  end if;

  insert into public.maintenance_events (
    request_id, actor_id, client_event_id, event_type,
    from_status, to_status, body
  ) values (
    v_request.id, auth.uid(), p_client_event_id, p_action,
    case when p_action = 'comment' then null else v_request.status end,
    case when p_action = 'comment' then null else v_target end,
    p_body
  ) returning * into v_event;

  for v_item in select value from jsonb_array_elements(v_normalized) value loop
    insert into public.maintenance_attachments (
      request_id, event_id, tenancy_id, unit_id, uploader_id,
      storage_path, mime_type, size_bytes, kind
    ) values (
      v_request.id, v_event.id, v_request.tenancy_id, v_request.unit_id, auth.uid(),
      v_item->>'storage_path', v_item->>'mime_type', (v_item->>'size_bytes')::bigint,
      v_item->>'kind'
    );
  end loop;

  update public.maintenance_requests
  set status = coalesce(v_target, status), last_event_at = now()
  where id = v_request.id;

  insert into public.audit_events (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (auth.uid(),
          case when p_action = 'comment' then 'maintenance.commented' else 'maintenance.status_changed' end,
          'maintenance_request', v_request.id, v_request.property_id, v_request.unit_id,
          jsonb_strip_nulls(jsonb_build_object(
            'tenancy_id', v_request.tenancy_id,
            'from_status', case when p_action = 'comment' then null else v_request.status end,
            'to_status', v_target,
            'event_type', p_action,
            'attachment_count', jsonb_array_length(v_normalized)
          )));

  return jsonb_build_object('id', v_event.id, 'request_id', v_request.id,
    'status', coalesce(v_target, v_request.status), 'created_at', v_event.created_at, 'duplicate', false);
end;
$$;

revoke all on function public.add_maintenance_event(uuid, uuid, text, text, text, jsonb) from public, anon;
grant execute on function public.add_maintenance_event(uuid, uuid, text, text, text, jsonb) to authenticated;

-- Keep the latest request-context lookup and event projection, exposing the
-- terminal state through can_write for older clients too.
create or replace function public.get_maintenance_request(p_request_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_result jsonb;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;

  select jsonb_build_object(
    'id', r.id,
    'reference', 'MR-' || lpad(r.ticket_number::text, 6, '0'),
    'category', r.category,
    'urgency', r.urgency,
    'description', r.description,
    'access_window', r.access_window,
    'status', r.status,
    'created_by', r.created_by,
    'created_at', r.created_at,
    'updated_at', r.updated_at,
    'last_event_at', r.last_event_at,
    'tenancy_id', r.tenancy_id,
    'unit_id', r.unit_id,
    'property_id', r.property_id,
    'can_write', r.status <> 'cancelled'
      and c.active and (c.is_owner or (r.tenancy_id is not null and c.member_id is not null)),
    'viewer_role', case when c.is_owner then 'landlord' else 'tenant' end,
    'property', jsonb_build_object('id', p.id, 'name', p.name),
    'unit', jsonb_build_object('id', u.id, 'name', u.name),
    'events', coalesce((
      select jsonb_agg(event_json order by e.created_at, e.id)
      from (
        select e.id, e.actor_id, e.event_type, e.from_status, e.to_status,
               e.body, e.created_at,
               jsonb_build_object(
                 'id', e.id,
                 'actor_id', e.actor_id,
                 'actor_name', nullif(pr.display_name, ''),
                 'event_type', e.event_type,
                 'from_status', e.from_status,
                 'to_status', e.to_status,
                 'body', e.body,
                 'created_at', e.created_at,
                 'attachments', coalesce((
                   select jsonb_agg(jsonb_build_object(
                     'id', a.id, 'mime_type', a.mime_type,
                     'size_bytes', a.size_bytes, 'kind', a.kind,
                     'created_at', a.created_at
                   ) order by a.created_at, a.id)
                   from public.maintenance_attachments a where a.event_id = e.id
                 ), '[]'::jsonb)
               ) as event_json
        from public.maintenance_events e
        left join public.profiles pr on pr.id = e.actor_id
        where e.request_id = r.id
      ) e
    ), '[]'::jsonb)
  ) into v_result
  from public.maintenance_requests r
  cross join lateral authz.maintenance_request_context(r.id) c
  join public.units u on u.id = r.unit_id
  join public.properties p on p.id = r.property_id
  where r.id = p_request_id;

  -- Zero rows intentionally indistinguishable from another tenant's request.
  return v_result;
end;
$$;

revoke all on function public.get_maintenance_request(uuid) from public, anon;
grant execute on function public.get_maintenance_request(uuid) to authenticated;

-- Enhanced quote/approval state is append-only in this table. Guard actual new
-- writes rather than replacing the common participant RPC: duplicate requests
-- must still be able to replay an already committed idempotent event after the
-- request reaches cancelled.
create or replace function public.prevent_cancelled_maintenance_authorization_write()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_status text;
begin
  select r.status into v_status
  from public.maintenance_requests r
  where r.id = new.request_id;
  if v_status = 'cancelled' then
    raise exception 'cancelled maintenance requests are read-only' using errcode = '55000';
  end if;
  return new;
end;
$$;

revoke all on function public.prevent_cancelled_maintenance_authorization_write()
  from public, anon, authenticated;

drop trigger if exists prevent_cancelled_maintenance_authorization_write
  on public.maintenance_authorization_events;
create trigger prevent_cancelled_maintenance_authorization_write
before insert on public.maintenance_authorization_events
for each row execute function public.prevent_cancelled_maintenance_authorization_write();

notify pgrst, 'reload schema';
