-- R1: landlords may create requests for units they own without inventing a
-- tenancy. Tenant submission and tenant access rules remain unchanged.

alter table public.maintenance_requests
  alter column tenancy_id drop not null;

alter table public.maintenance_attachments
  alter column tenancy_id drop not null;

alter table public.maintenance_authorization_events
  alter column tenancy_id drop not null;

-- Request-scoped context for both tenancy-backed and landlord-created rows.
create or replace function authz.maintenance_request_context(p_request_id uuid)
returns table (
  is_owner boolean, member_id uuid, unit_id uuid, property_id uuid,
  tenancy_status text, active boolean
)
language sql stable security definer set search_path = public as $$
  select
    (p.owner_id = auth.uid()),
    tm.id,
    r.unit_id,
    r.property_id,
    t.status,
    case
      when r.tenancy_id is null then p.owner_id = auth.uid()
        and u.archived_at is null and p.archived_at is null
      else t.status = 'active'
    end
  from public.maintenance_requests r
  join public.units u on u.id = r.unit_id
  join public.properties p on p.id = u.property_id
  left join public.tenancies t on t.id = r.tenancy_id
  left join public.tenant_members tm
    on tm.tenancy_id = r.tenancy_id
   and tm.user_id = auth.uid()
   and tm.status = 'active'
  where r.id = p_request_id
    and (
      p.owner_id = auth.uid()
      or (t.status = 'active' and tm.id is not null)
    );
$$;

revoke all on function authz.maintenance_request_context(uuid) from public, anon;
grant execute on function authz.maintenance_request_context(uuid) to authenticated;

create or replace function authz.can_read_maintenance_request(p_request_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1
    from public.maintenance_requests r
    left join public.tenancies t on t.id = r.tenancy_id
    join public.units u on u.id = r.unit_id
    join public.properties p on p.id = u.property_id
    left join public.tenant_members tm
      on tm.tenancy_id = r.tenancy_id
     and tm.user_id = auth.uid()
     and tm.status = 'active'
    where r.id = p_request_id
      and (
        p.owner_id = auth.uid()
        or (t.status = 'active' and tm.id is not null)
      )
  );
$$;

-- Landlord uploads use the unit ID as the first storage folder. Tenant uploads
-- continue to use their tenancy ID; both require the current user's folder.
create or replace function authz.can_upload_maintenance_file(path text)
returns boolean language sql stable security definer set search_path = public as $$
  select authz.maintenance_file_path_valid(path)
    and (storage.foldername(path))[2]::uuid = auth.uid()
    and (
      exists (
        select 1 from authz.maintenance_context((storage.foldername(path))[1]::uuid) c
        where c.active and not c.is_owner
      )
      or exists (
        select 1
        from public.units u
        join public.properties p on p.id = u.property_id
        where u.id = (storage.foldername(path))[1]::uuid
          and p.owner_id = auth.uid()
          and u.archived_at is null
          and p.archived_at is null
      )
    );
$$;

create or replace function authz.can_read_maintenance_file(path text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.maintenance_attachments a
    where a.storage_path = path and authz.can_read_maintenance_request(a.request_id)
  ) or (
    not exists (select 1 from public.maintenance_attachments a where a.storage_path = path)
    and authz.maintenance_file_path_valid(path)
    and (storage.foldername(path))[2]::uuid = auth.uid()
    and authz.can_upload_maintenance_file(path)
  );
$$;

create or replace function public.list_maintenance_requests(p_unit_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_result jsonb;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;

  select coalesce(jsonb_agg(row_json order by last_event_at desc, created_at desc), '[]'::jsonb)
  into v_result
  from (
    select jsonb_build_object(
      'id', r.id,
      'reference', 'MR-' || lpad(r.ticket_number::text, 6, '0'),
      'category', r.category,
      'urgency', r.urgency,
      'description', r.description,
      'access_window', r.access_window,
      'status', r.status,
      'created_at', r.created_at,
      'last_event_at', r.last_event_at,
      'tenancy_id', r.tenancy_id,
      'unit_id', r.unit_id,
      'property_id', r.property_id,
      'viewer_role', case when c.is_owner then 'landlord' else 'tenant' end,
      'property', jsonb_build_object('id', p.id, 'name', p.name),
      'unit', jsonb_build_object('id', u.id, 'name', u.name),
      'photo_count', (select count(*)::integer from public.maintenance_attachments a where a.request_id = r.id),
      'event_count', (select count(*)::integer from public.maintenance_events e where e.request_id = r.id)
    ) as row_json,
    r.last_event_at, r.created_at
    from public.maintenance_requests r
    cross join lateral authz.maintenance_request_context(r.id) c
    join public.units u on u.id = r.unit_id
    join public.properties p on p.id = r.property_id
    where (p_unit_id is null or r.unit_id = p_unit_id)
  ) rows;

  return v_result;
end;
$$;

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
    'can_write', c.active and (c.is_owner or (r.tenancy_id is not null and c.member_id is not null)),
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

  return v_result;
end;
$$;

revoke all on function public.list_maintenance_requests(uuid) from public, anon;
revoke all on function public.get_maintenance_request(uuid) from public, anon;
grant execute on function public.list_maintenance_requests(uuid) to authenticated;
grant execute on function public.get_maintenance_request(uuid) to authenticated;

-- Workflow actions: owners may act on unit-scoped requests without a tenancy.
create or replace function authz.require_maintenance_workflow_participant(
  p_request_id uuid,
  p_require_landlord boolean default false,
  p_require_tenant boolean default false
)
returns record
language plpgsql volatile security definer set search_path = public as $$
declare
  v_request public.maintenance_requests%rowtype;
  v_context record;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  select * into v_request from public.maintenance_requests r where r.id = p_request_id for update;
  if v_request.id is null then
    raise exception 'maintenance request not found' using errcode = '42501';
  end if;
  perform 1 from public.tenancies t where t.id = v_request.tenancy_id for update;
  perform 1 from public.tenant_members tm
  where tm.tenancy_id = v_request.tenancy_id and tm.user_id = auth.uid()
  for update;

  select * into v_context from authz.maintenance_request_context(v_request.id) c;
  if v_context.unit_id is null or not v_context.active then
    raise exception 'active maintenance tenancy required or access revoked' using errcode = '42501';
  end if;
  if p_require_landlord and not v_context.is_owner then
    raise exception 'only the landlord may perform this action' using errcode = '42501';
  end if;
  if not v_context.is_owner and v_context.member_id is null then
    raise exception 'access denied' using errcode = '42501';
  end if;
  if p_require_tenant and (v_context.is_owner or v_context.member_id is null) then
    raise exception 'only an active tenant may perform this action' using errcode = '42501';
  end if;
  return v_context;
end;
$$;

revoke all on function authz.require_maintenance_workflow_participant(uuid, boolean, boolean)
  from public, anon, authenticated;

-- Validate event attachments against the actual request storage namespace.
-- Existing tenancy-backed rows keep the original validator and its rules.
create or replace function public.validate_landlord_unit_maintenance_attachments(
  p_unit_id uuid, p_attachments jsonb, p_allow_invoice boolean
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_normalized jsonb;
  v_item jsonb;
  v_path text;
  v_object storage.objects;
begin
  v_normalized := authz.maintenance_normalize_attachments(p_attachments);
  for v_item in select value from jsonb_array_elements(v_normalized) value loop
    v_path := v_item->>'storage_path';
    if v_path is null or v_item->>'mime_type' not in ('image/jpeg', 'image/png', 'image/webp', 'application/pdf')
       or (v_item->>'size_bytes')::bigint <= 0
       or (v_item->>'size_bytes')::bigint > 10485760
       or v_item->>'kind' not in ('photo', 'completion', 'invoice')
       or (not p_allow_invoice and (v_item->>'kind' <> 'photo' or v_item->>'mime_type' = 'application/pdf'))
       or (v_item->>'kind' = 'invoice' and not p_allow_invoice) then
      raise exception 'invalid maintenance attachment';
    end if;
    select * into v_object from storage.objects o
    where o.bucket_id = 'maintenance-files' and o.name = v_path;
    if v_object.id is null or not authz.can_upload_maintenance_file(v_path)
       or (storage.foldername(v_path))[1]::uuid <> p_unit_id
       or exists (select 1 from public.maintenance_attachments a where a.storage_path = v_path) then
      raise exception 'maintenance attachment not found in submitter scope' using errcode = '42501';
    end if;
    if v_object.metadata->>'mimetype' is distinct from v_item->>'mime_type'
       or (v_object.metadata->>'size')::bigint is distinct from (v_item->>'size_bytes')::bigint then
      raise exception 'maintenance attachment metadata does not match stored object';
    end if;
    v_normalized := (
      select jsonb_agg(case when value->>'storage_path' = v_path then
        value || jsonb_build_object(
          'mime_type', v_object.metadata->>'mimetype',
          'size_bytes', (v_object.metadata->>'size')::bigint
        ) else value end order by value->>'storage_path')
      from jsonb_array_elements(v_normalized) value
    );
  end loop;
  return v_normalized;
end;
$$;

revoke all on function public.validate_landlord_unit_maintenance_attachments(uuid, jsonb, boolean)
  from public, anon, authenticated;

-- Keep the original state machine and idempotency behavior. Only the access
-- context and attachment namespace differ for NULL-tenancy landlord requests.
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
  if p_action not in ('comment', 'acknowledge', 'resolve', 'close', 'reopen') then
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
    if p_action = 'acknowledge' then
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

-- Notification deep links use the same request-level owner/tenant scope.
create or replace function authz.notification_can_open(
  n public.notifications,
  p_user_id uuid
)
returns boolean language sql stable security definer set search_path = public as $$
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
      join public.units u on u.id = r.unit_id
      join public.properties p on p.id = u.property_id
      left join public.tenancies t on t.id = r.tenancy_id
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

revoke all on function authz.notification_can_open(public.notifications, uuid)
  from public, anon, authenticated;
grant execute on function authz.notification_can_open(public.notifications, uuid) to service_role;

-- Landlord submission has the same validation, idempotency, rate limit and
-- attachment checks as tenant submission, but authorizes by owned unit.
create or replace function public.submit_landlord_maintenance_request(
  p_unit_id uuid,
  p_client_request_id uuid,
  p_category text,
  p_description text,
  p_urgency text default 'routine',
  p_access_window text default null,
  p_attachments jsonb default '[]'::jsonb
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_property_id uuid;
  v_existing public.maintenance_requests;
  v_request public.maintenance_requests;
  v_event public.maintenance_events;
  v_normalized jsonb;
  v_existing_attachments jsonb;
  v_item jsonb;
  v_rate record;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  if p_unit_id is null or p_client_request_id is null then
    raise exception 'unit_id and client_request_id are required';
  end if;
  p_description := btrim(coalesce(p_description, ''));
  p_access_window := nullif(btrim(coalesce(p_access_window, '')), '');
  if char_length(p_description) not between 1 and 2000 then raise exception 'invalid maintenance description'; end if;
  if char_length(coalesce(p_access_window, '')) > 200 then raise exception 'access window is too long'; end if;
  if p_category not in ('plumbing', 'electrical', 'heating_cooling', 'appliance', 'lock_security', 'water_leak', 'pest', 'other') then
    raise exception 'invalid maintenance category';
  end if;
  if p_urgency not in ('routine', 'urgent', 'emergency') then raise exception 'invalid maintenance urgency'; end if;

  perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text || ':maintenance-request:' || p_client_request_id::text, 0));

  select * into v_existing from public.maintenance_requests r
  where r.created_by = auth.uid() and r.client_request_id = p_client_request_id;
  v_normalized := authz.maintenance_normalize_attachments(p_attachments);
  if v_existing.id is not null then
    if v_existing.tenancy_id is not null
       or not authz.can_read_maintenance_request(v_existing.id) then
      raise exception 'access denied' using errcode = '42501';
    end if;
    select coalesce(jsonb_agg(jsonb_build_object(
      'storage_path', a.storage_path, 'mime_type', a.mime_type,
      'size_bytes', a.size_bytes, 'kind', a.kind
    ) order by a.storage_path), '[]'::jsonb) into v_existing_attachments
    from public.maintenance_attachments a
    join public.maintenance_events e on e.id = a.event_id
    where a.request_id = v_existing.id and e.event_type = 'submitted';
    if v_existing.unit_id <> p_unit_id or v_existing.category <> p_category
       or v_existing.description <> p_description or v_existing.urgency <> p_urgency
       or v_existing.access_window is distinct from p_access_window
       or v_existing_attachments <> v_normalized then
      raise exception 'idempotency key reused with different request content' using errcode = '23505';
    end if;
    return jsonb_build_object('id', v_existing.id, 'reference', 'MR-' || lpad(v_existing.ticket_number::text, 6, '0'),
      'status', v_existing.status, 'created_at', v_existing.created_at, 'duplicate', true);
  end if;

  select u.property_id into v_property_id
  from public.units u
  join public.properties p on p.id = u.property_id
  where u.id = p_unit_id and p.owner_id = auth.uid()
    and u.archived_at is null and p.archived_at is null;
  if v_property_id is null then
    raise exception 'owned active unit not found or access denied' using errcode = '42501';
  end if;

  -- Verify storage bytes, MIME, size and ownership in the unit namespace.
  -- Existing-request idempotent returns happen before this duplicate check.
  v_normalized := public.validate_landlord_unit_maintenance_attachments(
    p_unit_id, p_attachments, false
  );

  select * into v_rate from public.edge_consume_rate_limit('maintenance-create', auth.uid()::text, 12, 60);
  if not v_rate.allowed then
    raise exception 'maintenance rate limit exceeded; retry after % seconds', v_rate.retry_after_seconds using errcode = '42501';
  end if;

  insert into public.maintenance_requests (
    tenancy_id, unit_id, property_id, created_by, client_request_id,
    category, urgency, description, access_window,
    approval_status, requires_approval, can_self_arrange
  ) values (
    null, p_unit_id, v_property_id, auth.uid(), p_client_request_id,
    p_category, p_urgency, p_description, p_access_window,
    'not_required', false, false
  ) returning * into v_request;

  insert into public.maintenance_events (
    request_id, actor_id, client_event_id, event_type, to_status, body
  ) values (
    v_request.id, auth.uid(), p_client_request_id, 'submitted', 'submitted', p_description
  ) returning * into v_event;

  for v_item in select value from jsonb_array_elements(v_normalized) loop
    insert into public.maintenance_attachments (
      request_id, event_id, tenancy_id, unit_id, uploader_id,
      storage_path, mime_type, size_bytes, kind
    ) values (
      v_request.id, v_event.id, null, v_request.unit_id, auth.uid(),
      v_item->>'storage_path', v_item->>'mime_type', (v_item->>'size_bytes')::bigint,
      v_item->>'kind'
    );
  end loop;

  insert into public.audit_events (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (auth.uid(), 'maintenance.landlord_submitted', 'maintenance_request', v_request.id,
          v_request.property_id, v_request.unit_id,
          jsonb_build_object('category', p_category, 'urgency', p_urgency,
                             'photo_count', jsonb_array_length(v_normalized)));

  return jsonb_build_object('id', v_request.id, 'reference', 'MR-' || lpad(v_request.ticket_number::text, 6, '0'),
    'status', v_request.status, 'created_at', v_request.created_at, 'duplicate', false);
end;
$$;

revoke all on function public.submit_landlord_maintenance_request(uuid, uuid, text, text, text, text, jsonb)
  from public, anon;
grant execute on function public.submit_landlord_maintenance_request(uuid, uuid, text, text, text, text, jsonb)
  to authenticated;

-- NULL tenancy is valid for landlord-created requests on both sides.
create or replace function public.validate_maintenance_authorization_event_scope()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_request public.maintenance_requests%rowtype;
begin
  select * into v_request from public.maintenance_requests r where r.id = new.request_id;
  if v_request.id is null
     or v_request.tenancy_id is distinct from new.tenancy_id
     or v_request.unit_id <> new.unit_id
     or v_request.property_id <> new.property_id then
    raise exception 'authorization event request scope mismatch' using errcode = '23514';
  end if;
  if new.actor_id is distinct from auth.uid() then
    raise exception 'authorization event actor must be the authenticated caller' using errcode = '42501';
  end if;
  return new;
end;
$$;

revoke all on function public.validate_maintenance_authorization_event_scope()
  from public, anon, authenticated;
