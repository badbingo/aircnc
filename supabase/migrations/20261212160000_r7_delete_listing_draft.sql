-- R7: permanent deletion of an owner's draft listing only.
--
-- Applications, invitations and every other referencing table are preserved.
-- The function scans all current FKs to listings, including CASCADE FKs, so a
-- future dependent table cannot be removed silently merely by adding ON DELETE
-- CASCADE. Only listing_photos, listing_analytics_events and the initial
-- listing_status_events rows belonging to this exact draft are removed.
-- listing.created audit events have no listing FK and intentionally remain.
--
-- Registered Storage paths are returned after a successful database delete so
-- the web client can make a best-effort object cleanup attempt. Storage failure
-- never rolls back or blocks the listing deletion.

-- The original marketplace status-event trigger is append-only. Allow only the
-- initial draft event of the listing named by this transaction-local guard to
-- be deleted, and only by the security-definer delete RPC path. Application,
-- disclosure and message history remain immutable. Authenticated roles have no
-- DELETE grant on this table even if they can set an arbitrary session GUC.
create or replace function public.marketplace_event_immutable()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_actor_column text := tg_argv[0];
begin
  if tg_op = 'DELETE'
     and tg_table_name = 'listing_status_events'
     and current_setting('r7.deleting_draft_listing_id', true)
         = (to_jsonb(old) ->> 'listing_id')
     and (to_jsonb(old) ->> 'from_status') is null
     and (to_jsonb(old) ->> 'to_status') = 'draft' then
    return old;
  end if;

  -- Account deletion may only null the actor reference; factual event data is
  -- otherwise immutable. No update/delete grant exists for clients.
  if tg_op = 'UPDATE' and v_actor_column <> ''
     and (to_jsonb(old) - v_actor_column) = (to_jsonb(new) - v_actor_column)
     and (to_jsonb(new) ->> v_actor_column) is null then
    return new;
  end if;
  raise exception 'marketplace events are immutable' using errcode = '42501';
end;
$$;
revoke all on function public.marketplace_event_immutable() from public, anon, authenticated;

create or replace function public.delete_draft_listing(p_listing_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid;
  v_listing public.listings%rowtype;
  v_dependency record;
  v_count bigint;
  v_dependencies jsonb := '[]'::jsonb;
  v_storage_paths jsonb := '[]'::jsonb;
  v_row_count integer;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;
  if p_listing_id is null then
    raise exception 'listing_id is required' using errcode = '22023';
  end if;

  perform set_config('r7.deleting_draft_listing_id', '', true);

  -- Lock before checking state and dependencies. Missing and non-owned
  -- listings share one error to avoid exposing another owner's listing.
  select *
    into v_listing
  from public.listings l
  where l.id = p_listing_id
  for update;

  if v_listing.id is null
     or not authz.can_manage_listing(v_listing.id, v_user_id) then
    raise exception 'access denied' using errcode = '42501';
  end if;

  if v_listing.status <> 'draft' then
    raise exception 'only draft listings can be deleted' using errcode = '23514';
  end if;

  -- A normal draft has exactly its initial null -> draft event. Any transition
  -- history is meaningful marketplace history and blocks permanent deletion.
  select count(*)
    into v_count
  from public.listing_status_events e
  where e.listing_id = p_listing_id
    and (e.from_status is not null or e.to_status <> 'draft');
  if v_count > 0 then
    v_dependencies := v_dependencies || jsonb_build_array(
      jsonb_build_object('table', 'listing_status_events', 'count', v_count)
    );
  end if;

  -- Enumerate every FK referencing listings, not only RESTRICT/NO ACTION.
  -- Composite FKs are handled through conkey/confkey. The three allowlisted
  -- child tables are explicitly deleted below; every other non-empty table
  -- blocks deletion even if its FK is ON DELETE CASCADE or SET NULL.
  for v_dependency in
    select
      n.nspname as schema_name,
      r.relname as table_name,
      string_agg(format('%I', key_columns.local_name), ','
        order by key_columns.position) as local_columns,
      string_agg(format('target.%I', key_columns.referenced_name), ','
        order by key_columns.position) as referenced_columns
    from pg_constraint c
    join pg_class r on r.oid = c.conrelid
    join pg_namespace n on n.oid = r.relnamespace
    cross join lateral (
      select
        key_position.k as position,
        local_column.attname as local_name,
        referenced_column.attname as referenced_name
      from generate_subscripts(c.conkey, 1) as key_position(k)
      join pg_attribute local_column
        on local_column.attrelid = c.conrelid
       and local_column.attnum = c.conkey[key_position.k]
      join pg_attribute referenced_column
        on referenced_column.attrelid = c.confrelid
       and referenced_column.attnum = c.confkey[key_position.k]
    ) key_columns
    where c.contype = 'f'
      and c.confrelid = 'public.listings'::regclass
      and n.nspname = 'public'
      and r.relkind in ('r', 'p')
      and r.relname not in (
        'listing_photos', 'listing_analytics_events', 'listing_status_events'
      )
    group by c.oid, c.conrelid, n.nspname, r.relname
  loop
    execute format(
      'select count(*) from %I.%I child where (%s) in (select %s from public.listings target where target.id = $1)',
      v_dependency.schema_name,
      v_dependency.table_name,
      v_dependency.local_columns,
      v_dependency.referenced_columns
    )
    into v_count
    using p_listing_id;

    if v_count > 0 then
      v_dependencies := v_dependencies || jsonb_build_array(
        jsonb_build_object('table', v_dependency.table_name, 'count', v_count)
      );
    end if;
  end loop;

  if jsonb_array_length(v_dependencies) > 0 then
    return jsonb_build_object(
      'deleted', false,
      'reason', 'dependencies',
      'dependencies', v_dependencies
    );
  end if;

  -- Read actual object names before removing photo metadata. This also covers
  -- an uploaded object whose registration failed and therefore has no
  -- public_storage_path yet. No storage row is deleted inside the database.
  select coalesce(jsonb_agg(o.name order by o.name), '[]'::jsonb)
  into v_storage_paths
  from storage.objects o
  where o.bucket_id = 'market-photos'
    and o.name like p_listing_id::text || '/%';

  delete from public.listing_analytics_events e
  where e.listing_id = p_listing_id;

  delete from public.listing_photos p
  where p.listing_id = p_listing_id;

  perform set_config('r7.deleting_draft_listing_id', p_listing_id::text, true);
  delete from public.listing_status_events e
  where e.listing_id = p_listing_id
    and e.from_status is null
    and e.to_status = 'draft';
  perform set_config('r7.deleting_draft_listing_id', '', true);

  delete from public.listings l
  where l.id = p_listing_id
    and l.status = 'draft';
  get diagnostics v_row_count = row_count;
  if v_row_count <> 1 then
    raise exception 'draft listing delete did not affect exactly one row'
      using errcode = '40001';
  end if;

  insert into public.audit_events (
    actor_id, action, entity_type, entity_id, property_id, unit_id, metadata
  ) values (
    v_user_id,
    'listing.draft_deleted',
    'listing',
    p_listing_id,
    v_listing.property_id,
    v_listing.unit_id,
    jsonb_build_object('storage_photo_count', jsonb_array_length(v_storage_paths))
  );

  return jsonb_build_object(
    'deleted', true,
    'listing_id', p_listing_id,
    'storage_paths', v_storage_paths
  );
end;
$$;

revoke all on function public.delete_draft_listing(uuid)
  from public, anon, authenticated;
grant execute on function public.delete_draft_listing(uuid)
  to authenticated;

comment on function public.delete_draft_listing(uuid) is
  'Owner-only permanent deletion of a draft without application, invitation, transition or other dependent history. Removes only this draft photos, analytics and initial status event; returns registered storage paths for best-effort client cleanup.';

-- Once the listing row is gone, the original can_manage_listing Storage DELETE
-- policy no longer matches. The delete audit records the exact listing ID and
-- property. A definer helper avoids audit RLS inside the Storage policy and
-- still checks current property ownership. This policy grants DELETE only,
-- never SELECT, INSERT or UPDATE, and only for the exact listing prefix.
create or replace function authz.can_cleanup_deleted_draft_listing_objects(
  target_listing uuid,
  target_user uuid default auth.uid()
)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select target_user is not null and exists (
    select 1
    from public.audit_events a
    join public.properties p on p.id = a.property_id
    where a.action = 'listing.draft_deleted'
      and a.entity_type = 'listing'
      and a.entity_id = target_listing
      and p.owner_id = target_user
  );
$$;
revoke all on function authz.can_cleanup_deleted_draft_listing_objects(uuid, uuid)
  from public, anon;
grant execute on function authz.can_cleanup_deleted_draft_listing_objects(uuid, uuid)
  to authenticated;

drop policy if exists "deleted draft market photos owner delete" on storage.objects;
create policy "deleted draft market photos owner delete" on storage.objects
for delete to authenticated
using (
  bucket_id = 'market-photos'
  and (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  and authz.can_cleanup_deleted_draft_listing_objects(
    ((storage.foldername(name))[1])::uuid
  )
);
