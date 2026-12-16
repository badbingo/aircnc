-- R7: explicit, owner-only permanent deletion for properties and units.
--
-- A dependency is a row in a public table reached through a non-CASCADE FK
-- (RESTRICT, NO ACTION, SET NULL or SET DEFAULT) that references the property,
-- one of its units, or the unit being deleted. Counts are grouped by referring
-- table and count each row once even when that table has several such FKs.
-- Composite FKs are supported through pg_constraint.conkey/confkey mapping.
-- audit_events is always checked explicitly and blocks deletion when it has
-- matching history, despite its legacy ON DELETE CASCADE anchors.
--
-- Storage objects are NOT deleted by these RPCs. In particular, CASCADE may
-- remove attachment/photo metadata rows while leaving objects in Storage;
-- the client or a separate trusted cleanup job must delete those objects and
-- handle best-effort cleanup failures. This migration never touches
-- storage.objects.

-- CASCADE deletes profile_items/attachments after their unit/property parent
-- is gone. The original AFTER DELETE audit trigger then tried to insert the
-- now-deleted unit_id/property_id and failed the audit FK. Preserve the audit
-- row and its entity/action metadata, dropping anchors whose parent is gone
-- or is the property currently being deleted by delete_property_safely.
-- Ordinary child deletes while the parents exist are unchanged.
create or replace function public.audit_property_content_change()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_action text;
  v_entity uuid;
  v_property uuid;
  v_unit uuid;
  v_changed jsonb;
begin
  v_entity := coalesce(new.id, old.id);
  v_property := coalesce(new.property_id, old.property_id);
  v_unit := coalesce(new.unit_id, old.unit_id);

  if tg_op = 'INSERT' then
    v_action := case tg_table_name
      when 'profile_items' then 'profile_item.created'
      else 'attachment.created'
    end;
  elsif tg_op = 'UPDATE' then
    if new.archived_at is distinct from null and old.archived_at is null then
      v_action := case tg_table_name
        when 'profile_items' then 'profile_item.archived'
        else 'attachment.archived'
      end;
    else
      v_action := case tg_table_name
        when 'profile_items' then 'profile_item.updated'
        else 'attachment.updated'
      end;
    end if;

    v_changed := (
      select jsonb_agg(key order by key)
      from jsonb_each(to_jsonb(new)) n
      where n.key in (
        'title', 'body', 'category', 'sort_order', 'archived_at',
        'original_name', 'mime_type', 'size_bytes', 'ready_at'
      )
        and n.value is distinct from (to_jsonb(old) -> n.key)
    );
  else
    v_action := case tg_table_name
      when 'profile_items' then 'profile_item.deleted'
      else 'attachment.deleted'
    end;

    if v_property is not null
       and coalesce(current_setting('r7.deleting_property_id', true), '')
           = v_property::text then
      -- During property cascade the unit may still exist when this trigger
      -- runs. Clear both anchors so the new audit row is not deleted by the
      -- later unit/property cascade.
      v_unit := null;
      v_property := null;
    else
      if v_unit is not null
         and not exists (select 1 from public.units u where u.id = v_unit) then
        v_unit := null;
      end if;
      if v_property is not null
         and not exists (
           select 1 from public.properties p where p.id = v_property
         ) then
        v_property := null;
      end if;
    end if;
  end if;

  insert into public.audit_events (
    actor_id, action, entity_type, entity_id, property_id, unit_id, metadata
  ) values (
    auth.uid(),
    v_action,
    case tg_table_name
      when 'profile_items' then 'profile_item'
      else 'attachment'
    end,
    v_entity,
    v_property,
    v_unit,
    jsonb_strip_nulls(jsonb_build_object(
      'category', case when tg_table_name = 'profile_items'
        then coalesce(to_jsonb(new) ->> 'category', to_jsonb(old) ->> 'category')
      end,
      'changed_fields', coalesce(v_changed, '[]'::jsonb)
    ))
  );
  return coalesce(new, old);
end;
$$;

revoke all on function public.audit_property_content_change()
  from public, anon, authenticated;

create or replace function authz.r7_delete_dependency_counts(
  p_mode text,
  p_property_id uuid,
  p_unit_id uuid
)
returns jsonb
language plpgsql
volatile
security invoker
set search_path = public, pg_temp
as $$
declare
  v_table record;
  v_count bigint;
  v_dependencies jsonb := '[]'::jsonb;
begin
  if p_mode not in ('property', 'unit') then
    raise exception 'invalid dependency scan mode' using errcode = '22023';
  end if;

  -- R7 preserves audit history even though the original schema used CASCADE
  -- on both audit anchors. Check these columns explicitly rather than
  -- relying on confdeltype. For a property, include property-level events and
  -- events attached to any of its units; for one unit, only that unit's events
  -- block (property-level and other-unit history do not).
  if p_mode = 'property' then
    select count(*)
      into v_count
    from public.audit_events a
    where a.property_id = p_property_id
       or a.unit_id in (
         select u.id from public.units u where u.property_id = p_property_id
       );
  else
    select count(*)
      into v_count
    from public.audit_events a
    where a.unit_id = p_unit_id;
  end if;

  if v_count > 0 then
    v_dependencies := v_dependencies || jsonb_build_array(
      jsonb_build_object('table', 'audit_events', 'count', v_count)
    );
  end if;

  for v_table in
    select
      d.table_schema,
      d.table_name,
      string_agg(d.predicate, ' or ' order by d.predicate) as predicate_sql
    from (
      select
        c.conrelid,
        n.nspname as table_schema,
        r.relname as table_name,
        case
          when p_mode = 'property'
               and c.confrelid = 'public.properties'::regclass then
            format(
              '(%s) in (select %s from public.properties target where target.id = $1)',
              key_columns.local_columns,
              key_columns.referenced_columns
            )
          when p_mode = 'property'
               and c.confrelid = 'public.units'::regclass then
            format(
              '(%s) in (select %s from public.units target where target.property_id = $1)',
              key_columns.local_columns,
              key_columns.referenced_columns
            )
          when p_mode = 'unit'
               and c.confrelid = 'public.units'::regclass
               and key_columns.references_unit_id then
            format(
              '(%s) in (select %s from public.units target where target.id = $2)',
              key_columns.local_columns,
              key_columns.referenced_columns
            )
          else null
        end as predicate
      from pg_constraint c
      join pg_class r on r.oid = c.conrelid
      join pg_namespace n on n.oid = r.relnamespace
      cross join lateral (
        select
          string_agg(format('%I', local_column.attname), ','
            order by key_position.k) as local_columns,
          string_agg(format('target.%I', referenced_column.attname), ','
            order by key_position.k) as referenced_columns,
          bool_or(referenced_column.attname = 'id') as references_unit_id
        from generate_subscripts(c.confkey, 1) as key_position(k)
        join pg_attribute local_column
          on local_column.attrelid = c.conrelid
         and local_column.attnum = c.conkey[key_position.k]
        join pg_attribute referenced_column
          on referenced_column.attrelid = c.confrelid
         and referenced_column.attnum = c.confkey[key_position.k]
      ) key_columns
      where c.contype = 'f'
        and c.confdeltype <> 'c'
        and n.nspname = 'public'
        and r.relkind in ('r', 'p')
        and not (n.nspname = 'public' and r.relname = 'audit_events')
        and (
          (
            p_mode = 'property'
            and c.confrelid in (
              'public.properties'::regclass,
              'public.units'::regclass
            )
          )
          or (
            p_mode = 'unit'
            and c.confrelid = 'public.units'::regclass
          )
        )
    ) d
    where d.predicate is not null
    group by d.conrelid, d.table_schema, d.table_name
    order by d.table_schema, d.table_name
  loop
    execute format(
      'select count(*) from %I.%I where %s',
      v_table.table_schema,
      v_table.table_name,
      v_table.predicate_sql
    )
    into v_count
    using p_property_id, p_unit_id;

    if v_count > 0 then
      v_dependencies := v_dependencies || jsonb_build_array(
        jsonb_build_object('table', v_table.table_name, 'count', v_count)
      );
    end if;
  end loop;

  return v_dependencies;
end;
$$;

-- Only the two public RPCs should be callable by application roles. The
-- helper runs as the invoking (already definer-elevated) function owner.
revoke all on function authz.r7_delete_dependency_counts(text, uuid, uuid)
  from public, anon, authenticated;

create or replace function public.delete_property_safely(p_property_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid;
  v_locked_property_id uuid;
  v_dependencies jsonb;
  v_row_count integer;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;
  if p_property_id is null then
    raise exception 'property_id is required' using errcode = '22023';
  end if;
  perform set_config('r7.deleting_property_id', '', true);

  -- Use the same stable error for missing and non-owned properties so this
  -- RPC cannot be used to probe another owner's dependency graph.
  if not authz.is_property_owner(p_property_id, v_user_id) then
    raise exception 'access denied' using errcode = '42501';
  end if;

  select p.id
    into v_locked_property_id
  from public.properties p
  where p.id = p_property_id
  for update;

  if v_locked_property_id is null
     or not authz.is_property_owner(p_property_id, v_user_id) then
    raise exception 'access denied' using errcode = '42501';
  end if;

  -- Property deletion cascades through units. Lock all of them in a stable
  -- order so dependency counts and concurrent delete operations cannot race.
  perform u.id
  from public.units u
  where u.property_id = p_property_id
  order by u.id
  for update;

  v_dependencies := authz.r7_delete_dependency_counts(
    'property', p_property_id, null
  );
  if jsonb_array_length(v_dependencies) > 0 then
    return jsonb_build_object(
      'deleted', false,
      'reason', 'dependencies',
      'dependencies', v_dependencies
    );
  end if;

  perform set_config('r7.deleting_property_id', p_property_id::text, true);
  begin
    delete from public.properties p
    where p.id = p_property_id;
  exception when others then
    perform set_config('r7.deleting_property_id', '', true);
    raise;
  end;
  perform set_config('r7.deleting_property_id', '', true);
  get diagnostics v_row_count = row_count;
  if v_row_count <> 1 then
    raise exception 'property delete did not affect exactly one row'
      using errcode = '40001';
  end if;

  return jsonb_build_object(
    'deleted', true,
    'property_id', p_property_id
  );
end;
$$;

drop function if exists public.delete_unit_safely(uuid);
create or replace function public.delete_unit_safely(
  p_unit_id uuid,
  p_expected_property_id uuid
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid;
  v_property_id uuid;
  v_locked_property_id uuid;
  v_unit_property_id uuid;
  v_unit_count integer;
  v_dependencies jsonb;
  v_row_count integer;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;
  if p_unit_id is null or p_expected_property_id is null then
    raise exception 'unit_id and expected_property_id are required' using errcode = '22023';
  end if;
  perform set_config('r7.deleting_property_id', '', true);

  -- Resolve ownership before exposing any dependency information. Missing
  -- units and units in properties owned by somebody else share one error.
  select u.property_id
    into v_property_id
  from public.units u
  where u.id = p_unit_id;

  if v_property_id is null
     or v_property_id is distinct from p_expected_property_id
     or not authz.is_property_owner(v_property_id, v_user_id) then
    raise exception 'access denied' using errcode = '42501';
  end if;

  -- Match delete_property_safely's property-before-unit lock order. The
  -- property row lock also prevents a concurrent first unit from being added
  -- while the last-unit check is in progress.
  select p.id
    into v_locked_property_id
  from public.properties p
  where p.id = v_property_id
  for update;

  if v_locked_property_id is null
     or not authz.is_property_owner(v_property_id, v_user_id) then
    raise exception 'access denied' using errcode = '42501';
  end if;

  select u.property_id
    into v_unit_property_id
  from public.units u
  where u.id = p_unit_id
  for update;

  if v_unit_property_id is null then
    raise exception 'access denied' using errcode = '42501';
  end if;

  if v_unit_property_id is distinct from v_property_id then
    if not authz.is_property_owner(v_unit_property_id, v_user_id) then
      raise exception 'access denied' using errcode = '42501';
    end if;
    -- A concurrent move between two properties owned by this caller changed
    -- the lock order; ask the caller to retry rather than risk a race.
    raise exception 'unit changed concurrently; retry the delete'
      using errcode = '40001';
  end if;

  if not authz.is_property_owner(v_unit_property_id, v_user_id) then
    raise exception 'access denied' using errcode = '42501';
  end if;

  v_dependencies := authz.r7_delete_dependency_counts(
    'unit', v_property_id, p_unit_id
  );
  if jsonb_array_length(v_dependencies) > 0 then
    return jsonb_build_object(
      'deleted', false,
      'reason', 'dependencies',
      'dependencies', v_dependencies
    );
  end if;

  -- Simple and predictable rule: a property must retain at least one unit
  -- row, including archived units. This avoids separate active/archived
  -- interpretations and keeps the property workspace structurally valid.
  select count(*)::integer
    into v_unit_count
  from public.units u
  where u.property_id = v_property_id;

  if v_unit_count <= 1 then
    return jsonb_build_object('deleted', false, 'reason', 'last_unit');
  end if;

  delete from public.units u
  where u.id = p_unit_id
    and u.property_id = v_property_id;
  get diagnostics v_row_count = row_count;
  if v_row_count <> 1 then
    raise exception 'unit delete did not affect exactly one row'
      using errcode = '40001';
  end if;

  return jsonb_build_object(
    'deleted', true,
    'unit_id', p_unit_id
  );
end;
$$;

-- Backwards-compatible single-argument RPC. The two-argument form adds an
-- expected-property guard for clients that already know the current parent.
create or replace function public.delete_unit_safely(p_unit_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid;
  v_property_id uuid;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;
  if p_unit_id is null then
    raise exception 'unit_id is required' using errcode = '22023';
  end if;

  select u.property_id
    into v_property_id
  from public.units u
  where u.id = p_unit_id;

  if v_property_id is null
     or not authz.is_property_owner(v_property_id, v_user_id) then
    raise exception 'access denied' using errcode = '42501';
  end if;

  return public.delete_unit_safely(p_unit_id, v_property_id);
end;
$$;

revoke all on function public.delete_property_safely(uuid)
  from public, anon, authenticated;
grant execute on function public.delete_property_safely(uuid)
  to authenticated;

revoke all on function public.delete_unit_safely(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.delete_unit_safely(uuid, uuid)
  to authenticated;

revoke all on function public.delete_unit_safely(uuid)
  from public, anon, authenticated;
grant execute on function public.delete_unit_safely(uuid)
  to authenticated;

comment on function public.delete_property_safely(uuid) is
  'Owner-only safe property deletion. Returns dependency counts without deleting when non-CASCADE FK rows exist. Storage objects require separate cleanup.';
comment on function public.delete_unit_safely(uuid, uuid) is
  'Owner-only safe unit deletion with expected property guard. Returns dependency counts or last_unit without deleting. Storage objects require separate cleanup.';
comment on function public.delete_unit_safely(uuid) is
  'Owner-only safe unit deletion using the unit current property. Returns dependency counts or last_unit without deleting. Storage objects require separate cleanup.';
