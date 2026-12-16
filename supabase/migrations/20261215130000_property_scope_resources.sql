-- Property-scope business resources.
-- Requires 20261215120000_property_scope_core.sql.
-- This migration is intentionally development-reset only: it never backfills
-- or deletes legacy business rows. Property-level means unit_id IS NULL; in
-- multi_unit mode listings/applications/forms still require a real unit.

do $$
declare
  v_table text;
  v_count bigint;
begin
  foreach v_table in array array[
    'units', 'property_assets', 'asset_documents', 'unit_photos',
    'maintenance_plans', 'maintenance_plan_completions', 'maintenance_requests',
    'maintenance_events', 'maintenance_attachments', 'maintenance_policies',
    'maintenance_authorization_events', 'house_rule_versions',
    'house_rule_confirmations', 'household_service_providers',
    'listings', 'listing_photos', 'listing_status_events',
    'listing_analytics_events', 'application_forms', 'applications',
    'application_status_events', 'application_messages',
    'application_disclosures', 'application_disclosure_events',
    'application_landlord_reviews', 'profile_items', 'attachments',
    'profile_item_grants'
  ] loop
    if to_regclass(format('public.%I', v_table)) is not null then
      execute format('select count(*) from public.%I', v_table) into v_count;
      if v_count > 0 then
        raise exception
          'PROPERTY_SCOPE_RESET_REQUIRED: public.% contains % legacy row(s). No row was changed; clear/recreate the confirmed development database before this migration.',
          v_table, v_count using errcode = 'P0001';
      end if;
    end if;
  end loop;
end
$$;

-- ---------------------------------------------------------------------------
-- Small catalog helpers. The source rewriter is session-local and refuses a
-- missed replacement, so later edits cannot silently skip a security check.
-- ---------------------------------------------------------------------------

create or replace function pg_temp.normalized_function_identity(p_oid oid)
returns text language sql stable as $$
  select string_agg(
    regexp_replace(replace(format_type(t.type_oid, null), 'public.', ''),
                    'numeric\([0-9]+,[[:space:]]*[0-9]+\)', 'numeric', 'g'),
    ', ' order by t.ordinal
  )
  from unnest((select proargtypes from pg_proc where oid = p_oid))
    with ordinality as t(type_oid, ordinal);
$$;

create or replace function pg_temp.rewrite_function(
  p_name text, p_arguments text, p_replacements text[]
) returns void language plpgsql as $$
declare
  v_oid oid;
  v_definition text;
  v_old text;
  v_new text;
  i integer;
begin
  select p.oid into v_oid
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = split_part(p_name, '.', 1)
    and p.proname = split_part(p_name, '.', 2)
    and pg_temp.normalized_function_identity(p.oid) = p_arguments;
  if v_oid is null then
    raise exception 'function not found: %(%)', p_name, p_arguments;
  end if;
  v_definition := pg_get_functiondef(v_oid);
  for i in 1 .. array_length(p_replacements, 1) by 2 loop
    v_old := p_replacements[i];
    v_new := p_replacements[i + 1];
    if position(v_old in v_definition) = 0 then
      raise exception 'expected source not found in %(%) [%]', p_name, p_arguments, left(v_old, 100);
    end if;
    v_definition := replace(v_definition, v_old, v_new);
  end loop;
  execute v_definition;
end
$$;

create or replace function pg_temp.clone_function_with_property(
  p_name text, p_arguments text, p_replacements text[]
) returns void language plpgsql as $$
declare
  v_oid oid;
  v_definition text;
  v_start integer;
  v_pos integer;
  v_depth integer := 0;
  v_ch char;
  v_old text;
  v_new text;
  i integer;
begin
  select p.oid into v_oid
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = split_part(p_name, '.', 1)
    and p.proname = split_part(p_name, '.', 2)
    and pg_temp.normalized_function_identity(p.oid) = p_arguments;
  if v_oid is null then raise exception 'function not found: %(%)', p_name, p_arguments; end if;
  v_definition := pg_get_functiondef(v_oid);
  v_start := position('(' in v_definition);
  v_pos := v_start;
  while v_pos <= char_length(v_definition) loop
    v_ch := substr(v_definition, v_pos, 1);
    if v_ch = '(' then v_depth := v_depth + 1;
    elsif v_ch = ')' then
      v_depth := v_depth - 1;
      if v_depth = 0 then exit; end if;
    end if;
    v_pos := v_pos + 1;
  end loop;
  if v_depth <> 0 then raise exception 'could not parse function arguments: %', p_name; end if;
  v_definition := left(v_definition, v_pos - 1)
    || ', p_property_id uuid default null' || substr(v_definition, v_pos);
  for i in 1 .. array_length(p_replacements, 1) by 2 loop
    v_old := p_replacements[i];
    v_new := p_replacements[i + 1];
    if position(v_old in v_definition) = 0 then
      raise exception 'expected clone source not found in % [%]', p_name, left(v_old, 100);
    end if;
    v_definition := replace(v_definition, v_old, v_new);
  end loop;
  execute v_definition;
  execute format('revoke all on function %s(%s, uuid) from public, anon, authenticated', p_name, p_arguments);
  execute format('grant execute on function %s(%s, uuid) to authenticated', p_name, p_arguments);
end
$$;

create or replace function authz.resource_scope_trigger()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.property_id is null then
    raise exception 'property_id is required' using errcode = '23514';
  end if;
  perform authz.assert_property_unit_scope(new.property_id, new.unit_id, false);
  if coalesce(tg_argv[0], 'false') = 'true' and new.unit_id is null
     and exists (select 1 from public.properties p
                 where p.id = new.property_id and p.layout_mode = 'multi_unit') then
    raise exception 'multi_unit listings/application forms require unit_id'
      using errcode = '23514';
  end if;
  return new;
end;
$$;
revoke all on function authz.resource_scope_trigger() from public, anon, authenticated;

create or replace function authz.maintenance_attachment_scope_trigger()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_request public.maintenance_requests%rowtype;
begin
  select * into v_request from public.maintenance_requests r where r.id = new.request_id;
  if v_request.id is null then
    raise exception 'maintenance request not found' using errcode = '23503';
  end if;
  new.property_id := v_request.property_id;
  new.unit_id := v_request.unit_id;
  perform authz.assert_property_unit_scope(new.property_id, new.unit_id, false);
  return new;
end;
$$;
revoke all on function authz.maintenance_attachment_scope_trigger() from public, anon, authenticated;

create or replace function authz.audit_scope_trigger()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  -- Account/global audit events may have neither anchor. Any property audit
  -- row must still obey the same property/unit invariants.
  if new.property_id is null and new.unit_id is null then
    return new;
  end if;
  perform authz.assert_property_unit_scope(new.property_id, new.unit_id, false);
  return new;
end;
$$;
revoke all on function authz.audit_scope_trigger() from public, anon, authenticated;

create or replace function authz.sync_parent_scope_trigger()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_parent_id uuid;
  v_property_id uuid;
  v_unit_id uuid;
  v_record jsonb;
begin
  v_parent_id := (to_jsonb(new) ->> tg_argv[1])::uuid;
  execute format(
    'select property_id, unit_id from public.%I where id = $1', tg_argv[0]
  ) into v_property_id, v_unit_id using v_parent_id;
  if v_property_id is null then
    raise exception 'parent % not found for %', tg_argv[0], tg_table_name
      using errcode = '23503';
  end if;
  v_record := to_jsonb(new) || jsonb_build_object(
    'property_id', v_property_id,
    'unit_id', v_unit_id
  );
  new := jsonb_populate_record(new, v_record);
  perform authz.assert_property_unit_scope(new.property_id, new.unit_id, false);
  return new;
end;
$$;
revoke all on function authz.sync_parent_scope_trigger() from public, anon, authenticated;

create or replace function authz.scope_storage_namespace(p_property_id uuid, p_unit_id uuid)
returns uuid language sql immutable as $$
  select coalesce(p_unit_id, p_property_id);
$$;
revoke all on function authz.scope_storage_namespace(uuid, uuid) from public, anon, authenticated;

create or replace function authz.can_manage_storage_namespace(p_namespace uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select p_namespace is not null and (
    authz.can_manage_scope(p_namespace, null)
    or exists (
      select 1 from public.units u
      where u.id = p_namespace
        and authz.can_manage_scope(u.property_id, u.id)
    )
  );
$$;
revoke all on function authz.can_manage_storage_namespace(uuid) from public, anon;
grant execute on function authz.can_manage_storage_namespace(uuid) to authenticated;

create or replace function authz.resolve_scope_property(p_property_id uuid, p_unit_id uuid)
returns uuid language plpgsql stable security definer set search_path = public as $$
declare
  v_property_id uuid;
begin
  if p_unit_id is not null then
    select u.property_id into v_property_id from public.units u where u.id = p_unit_id;
    if v_property_id is null or (p_property_id is not null and p_property_id <> v_property_id) then
      raise exception 'unit/property scope mismatch' using errcode = '23514';
    end if;
    return v_property_id;
  end if;
  return p_property_id;
end;
$$;
revoke all on function authz.resolve_scope_property(uuid, uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Direct resource tables: mandatory property, nullable unit.
-- ---------------------------------------------------------------------------

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.units'::regclass and contype = 'u'
      and conkey = array[
        (select attnum from pg_attribute where attrelid = 'public.units'::regclass and attname = 'property_id'),
        (select attnum from pg_attribute where attrelid = 'public.units'::regclass and attname = 'id')
      ]::smallint[]
  ) then
    alter table public.units add constraint units_property_id_id_key unique (property_id, id);
  end if;
end
$$;

do $$
declare
  v_table text;
  v_require_unit boolean;
  v_constraint text;
  v_delete char;
  v_delete_sql text;
begin
  foreach v_table in array array[
    'property_assets', 'asset_documents', 'unit_photos',
    'maintenance_plans', 'maintenance_plan_completions', 'maintenance_requests',
    'maintenance_policies',
    'maintenance_authorization_events', 'house_rule_versions',
    'house_rule_confirmations', 'household_service_providers', 'listings',
    'application_forms', 'profile_items', 'attachments', 'profile_item_grants'
  ] loop
    execute format('alter table public.%I add column if not exists property_id uuid', v_table);
    execute format('alter table public.%I add column if not exists unit_id uuid', v_table);
    execute format('alter table public.%I alter column unit_id drop not null', v_table);
    execute format('alter table public.%I alter column property_id set not null', v_table);

    v_constraint := v_table || '_property_id_fkey';
    if not exists (
      select 1 from pg_constraint c join pg_class r on r.oid = c.conrelid
      join pg_namespace n on n.oid = r.relnamespace
      where n.nspname = 'public' and r.relname = v_table and c.conname = v_constraint
    ) then
      execute format(
        'alter table public.%I add constraint %I foreign key (property_id) references public.properties(id) on delete restrict',
        v_table, v_constraint
      );
    end if;

    -- Preserve the delete behavior of the pre-existing single-unit FK while
    -- adding same-property protection. MATCH SIMPLE allows NULL unit.
    v_constraint := v_table || '_property_unit_fkey';
    if not exists (
      select 1 from pg_constraint c join pg_class r on r.oid = c.conrelid
      join pg_namespace n on n.oid = r.relnamespace
      where n.nspname = 'public' and r.relname = v_table
        and c.contype = 'f' and c.confrelid = 'public.units'::regclass
        and (
          c.conname = v_constraint
          or (
            array_length(c.conkey, 1) = 2
            and c.conkey[1] = (select a.attnum from pg_attribute a where a.attrelid = c.conrelid and a.attname = 'unit_id')
            and c.conkey[2] = (select a.attnum from pg_attribute a where a.attrelid = c.conrelid and a.attname = 'property_id')
            and c.confkey[1] = (select a.attnum from pg_attribute a where a.attrelid = c.confrelid and a.attname = 'id')
            and c.confkey[2] = (select a.attnum from pg_attribute a where a.attrelid = c.confrelid and a.attname = 'property_id')
          )
          or (
            array_length(c.conkey, 1) = 2
            and c.conkey[1] = (select a.attnum from pg_attribute a where a.attrelid = c.conrelid and a.attname = 'property_id')
            and c.conkey[2] = (select a.attnum from pg_attribute a where a.attrelid = c.conrelid and a.attname = 'unit_id')
            and c.confkey[1] = (select a.attnum from pg_attribute a where a.attrelid = c.confrelid and a.attname = 'property_id')
            and c.confkey[2] = (select a.attnum from pg_attribute a where a.attrelid = c.confrelid and a.attname = 'id')
          )
        )
    ) then
      select c.confdeltype into v_delete
      from pg_constraint c join pg_class r on r.oid = c.conrelid
      join pg_namespace n on n.oid = r.relnamespace
      where n.nspname = 'public' and r.relname = v_table
        and c.contype = 'f' and array_length(c.conkey, 1) = 1
        and c.conkey[1] = (select a.attnum from pg_attribute a
                           where a.attrelid = c.conrelid and a.attname = 'unit_id')
      order by case c.confdeltype when 'c' then 0 else 1 end limit 1;
      v_delete_sql := case v_delete
        when 'c' then 'on delete cascade'
        when 'r' then 'on delete restrict'
        when 'n' then 'on delete set null (unit_id)'
        else 'on delete no action'
      end;
      execute format(
        'alter table public.%I add constraint %I foreign key (property_id, unit_id) references public.units(property_id, id) match simple %s',
        v_table, v_constraint, v_delete_sql
      );
    end if;

    v_require_unit := v_table in ('listings', 'application_forms');
    execute format('drop trigger if exists validate_resource_property_scope on public.%I', v_table);
    execute format(
      'create trigger validate_resource_property_scope before insert or update of property_id, unit_id on public.%I for each row execute function authz.resource_scope_trigger(%L)',
      v_table, v_require_unit::text
    );
  end loop;

    -- Landlord-created property requests and their approval events have no tenancy.
  alter table public.maintenance_requests alter column tenancy_id drop not null;
  alter table public.maintenance_authorization_events alter column tenancy_id drop not null;

  -- Attachment scope is inherited from its request before the generic check.
  alter table public.maintenance_attachments add column if not exists property_id uuid;
  alter table public.maintenance_attachments alter column tenancy_id drop not null;
  alter table public.maintenance_attachments alter column unit_id drop not null;
  alter table public.maintenance_attachments alter column property_id set not null;
  if not exists (
    select 1 from pg_constraint where conname = 'maintenance_attachments_property_id_fkey'
      and conrelid = 'public.maintenance_attachments'::regclass
  ) then
    alter table public.maintenance_attachments
      add constraint maintenance_attachments_property_id_fkey
      foreign key (property_id) references public.properties(id) on delete restrict;
  end if;
  drop trigger if exists inherit_maintenance_attachment_scope on public.maintenance_attachments;
  create trigger inherit_maintenance_attachment_scope
    before insert or update of request_id, property_id, unit_id
    on public.maintenance_attachments
    for each row execute function authz.maintenance_attachment_scope_trigger();

  -- audit_events intentionally supports account-wide rows with no scope.
  if to_regclass('public.audit_events') is not null then
    drop trigger if exists validate_audit_property_scope on public.audit_events;
    create trigger validate_audit_property_scope
      before insert or update of property_id, unit_id on public.audit_events
      for each row execute function authz.audit_scope_trigger();
  end if;
end
$$;

create index if not exists property_assets_property_unit_idx
  on public.property_assets(property_id, unit_id, archived_at);
create index if not exists unit_photos_property_unit_order_idx
  on public.unit_photos(property_id, unit_id, archived_at, sort_order, created_at);
create index if not exists maintenance_plans_property_unit_due_idx
  on public.maintenance_plans(property_id, unit_id, is_active, next_due_on);
create index if not exists maintenance_requests_property_unit_last_idx
  on public.maintenance_requests(property_id, unit_id, last_event_at desc);
create index if not exists household_service_providers_property_unit_idx
  on public.household_service_providers(property_id, unit_id, archived_at);

-- NULLS NOT DISTINCT preserves one cover/default/live row for property scope.
drop index if exists public.unit_photos_one_cover_idx;
create unique index if not exists unit_photos_one_cover_scope_idx
  on public.unit_photos(property_id, coalesce(unit_id, property_id))
  where is_cover and archived_at is null;

drop index if exists public.maintenance_policies_one_unit_default;
create unique index if not exists maintenance_policies_one_scope_default
  on public.maintenance_policies(property_id, coalesce(unit_id, property_id))
  where tenancy_id is null;

alter table public.house_rule_versions
  drop constraint if exists house_rule_versions_unit_version_unique;
create unique index if not exists house_rule_versions_scope_version_unique
  on public.house_rule_versions(property_id, coalesce(unit_id, property_id), version);

drop index if exists public.listings_one_live_per_unit_idx;
create unique index if not exists listings_one_live_per_scope_idx
  on public.listings(property_id, coalesce(unit_id, property_id))
  where status in ('draft', 'published', 'paused', 'rented');

-- ---------------------------------------------------------------------------
-- Derived resources get their own property anchor and inherit parent scope.
-- ---------------------------------------------------------------------------

do $$
declare
  v_spec record;
  v_constraint text;
begin
  for v_spec in
    select * from (values
      ('maintenance_events', 'maintenance_requests', 'request_id', false),
      ('listing_photos', 'listings', 'listing_id', true),
      ('listing_status_events', 'listings', 'listing_id', true),
      ('listing_analytics_events', 'listings', 'listing_id', true),
      ('applications', 'listings', 'listing_id', true),
      ('application_status_events', 'applications', 'application_id', true),
      ('application_messages', 'applications', 'application_id', true),
      ('application_disclosures', 'applications', 'application_id', true),
      ('application_disclosure_events', 'applications', 'application_id', true),
      ('application_landlord_reviews', 'applications', 'application_id', true)
    ) as t(table_name, parent_table, parent_column, require_unit)
  loop
    if to_regclass(format('public.%I', v_spec.table_name)) is null then
      continue;
    end if;
    execute format('alter table public.%I add column if not exists property_id uuid', v_spec.table_name);
    execute format('alter table public.%I add column if not exists unit_id uuid', v_spec.table_name);
    execute format('alter table public.%I alter column property_id set not null', v_spec.table_name);
    execute format('alter table public.%I alter column unit_id drop not null', v_spec.table_name);

    v_constraint := v_spec.table_name || '_property_id_fkey';
    if not exists (
      select 1 from pg_constraint c join pg_class r on r.oid = c.conrelid
      join pg_namespace n on n.oid = r.relnamespace
      where n.nspname = 'public' and r.relname = v_spec.table_name and c.conname = v_constraint
    ) then
      execute format(
        'alter table public.%I add constraint %I foreign key (property_id) references public.properties(id) on delete cascade',
        v_spec.table_name, v_constraint
      );
    end if;

    execute format('drop trigger if exists sync_parent_property_scope on public.%I', v_spec.table_name);
    execute format(
      'create trigger sync_parent_property_scope before insert or update on public.%I for each row execute function authz.sync_parent_scope_trigger(%L, %L, %L)',
      v_spec.table_name,
      v_spec.parent_table, v_spec.parent_column, v_spec.require_unit::text
    );
  end loop;
end
$$;

-- Indexes for the inherited scope anchors used by RLS and read models.
do $$
declare
  v_table text;
begin
  foreach v_table in array array[
    'maintenance_events', 'maintenance_attachments', 'listing_photos',
    'listing_status_events', 'listing_analytics_events', 'applications',
    'application_status_events', 'application_messages',
    'application_disclosures', 'application_disclosure_events',
    'application_landlord_reviews'
  ] loop
    if to_regclass(format('public.%I', v_table)) is not null then
      execute format('create index if not exists %I_property_unit_idx on public.%I(property_id, unit_id)',
                     v_table || '_property_unit_idx', v_table);
    end if;
  end loop;
end
$$;

-- ---------------------------------------------------------------------------
-- Parent/path validators: NULL-safe comparisons and property namespace.
-- ---------------------------------------------------------------------------

create or replace function public.validate_property_child_scope()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform authz.assert_property_unit_scope(new.property_id, new.unit_id, false);
  return new;
end;
$$;

create or replace function public.validate_asset_document_scope()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  asset public.property_assets%rowtype;
  expected_prefix text;
begin
  select * into asset from public.property_assets where id = new.asset_id;
  if asset.id is null
     or asset.property_id is distinct from new.property_id
     or asset.unit_id is distinct from new.unit_id then
    raise exception 'asset document scope mismatch' using errcode = '23514';
  end if;
  return new;
end;
$$;

create or replace function public.validate_unit_photo_scope()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform authz.assert_property_unit_scope(new.property_id, new.unit_id, false);
  return new;
end;
$$;

create or replace function public.validate_attachment_scope()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  item public.profile_items%rowtype;
begin
  select * into item from public.profile_items where id = new.profile_item_id;
  if item.id is null
     or item.property_id is distinct from new.property_id
     or item.unit_id is distinct from new.unit_id then
    raise exception 'attachment/profile item scope mismatch' using errcode = '23514';
  end if;
  return new;
end;
$$;

create or replace function public.validate_profile_item_scope()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform authz.assert_property_unit_scope(new.property_id, new.unit_id, false);
  return new;
end;
$$;

select pg_temp.rewrite_function(
  'public.set_profile_item_grant', 'uuid, uuid, boolean, uuid',
  array[
    'if v_item.id is null or not authz.can_manage_unit(v_item.unit_id) then',
    'if v_item.id is null or not authz.can_manage_scope(v_item.property_id, v_item.unit_id) then',
    'if v_tenancy.id is null or v_tenancy.unit_id <> v_item.unit_id then',
    E'if v_tenancy.id is null\n     or v_tenancy.property_id is distinct from v_item.property_id\n     or v_tenancy.unit_id is distinct from v_item.unit_id then'
  ]
);

create or replace function public.validate_profile_item_grant_scope()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_item public.profile_items%rowtype;
  v_tenancy public.tenancies%rowtype;
  v_member public.tenant_members%rowtype;
begin
  select * into v_item from public.profile_items where id = new.profile_item_id;
  select * into v_tenancy from public.tenancies where id = new.tenancy_id;
  if v_item.id is null or v_tenancy.id is null
     or v_item.property_id is distinct from v_tenancy.property_id
     or v_item.unit_id is distinct from v_tenancy.unit_id
     or v_item.property_id is distinct from new.property_id
     or v_item.unit_id is distinct from new.unit_id then
    raise exception 'grant item/tenancy scope mismatch';
  end if;
  if new.revoked_at is null and not authz.profile_item_category_shareable(v_item.category) then
    raise exception 'category is permanently private';
  end if;
  if new.member_id is not null then
    select * into v_member from public.tenant_members where id = new.member_id;
    if v_member.id is null or v_member.tenancy_id <> new.tenancy_id
       or (new.revoked_at is null and v_member.status <> 'active') then
      raise exception 'grant member/tenancy mismatch or inactive member';
    end if;
  end if;
  return new;
end;
$$;

create or replace function public.validate_maintenance_plan_scope()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform authz.assert_property_unit_scope(new.property_id, new.unit_id, false);
  if new.asset_id is not null and not exists (
    select 1 from public.property_assets a
    where a.id = new.asset_id
      and a.property_id = new.property_id
      and a.unit_id is not distinct from new.unit_id
  ) then
    raise exception 'maintenance plan asset scope mismatch' using errcode = '23514';
  end if;
  return new;
end;
$$;

create or replace function public.validate_maintenance_completion_scope()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  plan public.maintenance_plans%rowtype;
begin
  select * into plan from public.maintenance_plans where id = new.plan_id;
  if plan.id is null then
    raise exception 'maintenance plan not found' using errcode = '23514';
  end if;
  new.property_id := plan.property_id;
  new.unit_id := plan.unit_id;
  if new.linked_request_id is not null and not exists (
    select 1 from public.maintenance_requests mr
    where mr.id = new.linked_request_id
      and mr.property_id = new.property_id
      and mr.unit_id is not distinct from new.unit_id
  ) then
    raise exception 'linked maintenance request scope mismatch' using errcode = '23514';
  end if;
  return new;
end;
$$;

create or replace function public.validate_maintenance_policy_scope()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_tenancy public.tenancies%rowtype;
begin
  perform authz.assert_property_unit_scope(new.property_id, new.unit_id, false);
  if new.tenancy_id is not null then
    select * into v_tenancy from public.tenancies t where t.id = new.tenancy_id;
    if v_tenancy.id is null
       or v_tenancy.property_id is distinct from new.property_id
       or v_tenancy.unit_id is distinct from new.unit_id then
      raise exception 'maintenance policy tenancy/scope mismatch' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;

create or replace function public.validate_house_rule_confirmation_scope()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_rule public.house_rule_versions%rowtype;
  v_tenancy public.tenancies%rowtype;
  v_member public.tenant_members%rowtype;
begin
  select * into v_rule from public.house_rule_versions r where r.id = new.rule_version_id;
  select * into v_tenancy from public.tenancies t where t.id = new.tenancy_id;
  if v_rule.id is null or v_tenancy.id is null
     or v_rule.property_id is distinct from new.property_id
     or v_rule.unit_id is distinct from new.unit_id
     or v_tenancy.property_id is distinct from v_rule.property_id
     or v_tenancy.unit_id is distinct from v_rule.unit_id then
    raise exception 'house-rule confirmation scope mismatch' using errcode = '23514';
  end if;
  if new.user_id is distinct from auth.uid() then
    raise exception 'confirmation user must be the authenticated caller' using errcode = '42501';
  end if;
  if v_tenancy.status <> 'active' then
    raise exception 'active tenancy required' using errcode = '42501';
  end if;
  select * into v_member from public.tenant_members tm
  where tm.tenancy_id = new.tenancy_id and tm.user_id = new.user_id;
  if v_member.id is null or v_member.status <> 'active' then
    raise exception 'active tenant membership required' using errcode = '42501';
  end if;
  return new;
end;
$$;

-- Null-safe replacement for the authorization-event validator.
create or replace function public.validate_maintenance_authorization_event_scope()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_request public.maintenance_requests%rowtype;
begin
  select * into v_request from public.maintenance_requests r where r.id = new.request_id;
  if v_request.id is null
     or v_request.tenancy_id is distinct from new.tenancy_id
     or v_request.unit_id is distinct from new.unit_id
     or v_request.property_id is distinct from new.property_id then
    raise exception 'authorization event request scope mismatch' using errcode = '23514';
  end if;
  if new.actor_id is distinct from auth.uid() then
    raise exception 'authorization event actor must be the authenticated caller' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function public.validate_maintenance_authorization_event_scope() from public, anon, authenticated;

create or replace function public.validate_listing_photo_scope()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_listing public.listings%rowtype;
  v_photo public.unit_photos%rowtype;
begin
  select * into v_listing from public.listings l where l.id = new.listing_id;
  select * into v_photo from public.unit_photos p where p.id = new.unit_photo_id;
  if v_listing.id is null or v_photo.id is null
     or v_listing.property_id is distinct from v_photo.property_id
     or v_listing.unit_id is distinct from v_photo.unit_id
     or v_photo.archived_at is not null then
    raise exception 'listing/photo scope mismatch' using errcode = '23514';
  end if;
  new.caption_snapshot := v_photo.caption;
  return new;
end;
$$;

create or replace function public.validate_listing_scope()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_city text;
  v_state text;
begin
  perform authz.assert_property_unit_scope(new.property_id, new.unit_id, true);
  select p.city, p.state into v_city, v_state
  from public.properties p where p.id = new.property_id;
  new.area_summary := concat_ws(', ', nullif(btrim(coalesce(v_city, '')), ''), nullif(btrim(coalesce(v_state, '')), ''));
  if tg_op = 'INSERT' and new.unit_id is not null then
    if new.bedrooms is null then select u.bedrooms into new.bedrooms from public.units u where u.id = new.unit_id; end if;
    if new.bathrooms is null then select u.bathrooms into new.bathrooms from public.units u where u.id = new.unit_id; end if;
    if new.square_feet is null then select u.square_feet into new.square_feet from public.units u where u.id = new.unit_id; end if;
    if new.property_type is null then select p.property_type into new.property_type from public.properties p where p.id = new.property_id; end if;
  end if;
  return new;
end;
$$;

create or replace function public.validate_listing_photo_scope()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_listing public.listings%rowtype;
  v_photo public.unit_photos%rowtype;
begin
  select * into v_listing from public.listings l where l.id = new.listing_id;
  select * into v_photo from public.unit_photos p where p.id = new.unit_photo_id;
  if v_listing.id is null or v_photo.id is null
     or v_listing.property_id is distinct from v_photo.property_id
     or v_listing.unit_id is distinct from v_photo.unit_id
     or v_photo.archived_at is not null then
    raise exception 'listing/photo scope mismatch' using errcode = '23514';
  end if;
  new.caption_snapshot := v_photo.caption;
  return new;
end;
$$;

-- ---------------------------------------------------------------------------
-- Preserve RLS semantics while changing only the scope predicate functions.
-- ---------------------------------------------------------------------------

do $$
declare
  p record;
  v_using text;
  v_check text;
  v_roles text;
  v_sql text;
  v_count integer := 0;
begin
  for p in
    select pol.*, c.relname as table_name,
           pg_get_expr(pol.polqual, pol.polrelid) as using_expr,
           pg_get_expr(pol.polwithcheck, pol.polrelid) as check_expr
    from pg_policy pol
    join pg_class c on c.oid = pol.polrelid
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind in ('r', 'p')
      and exists (select 1 from pg_attribute a
                  where a.attrelid = c.oid and a.attname = 'property_id')
      and exists (select 1 from pg_attribute a
                  where a.attrelid = c.oid and a.attname = 'unit_id')
      and (
        pg_get_expr(pol.polqual, pol.polrelid) ~ '(can_manage_unit|can_access_unit|is_active_tenant_for_unit)\s*\(\s*([A-Za-z_][A-Za-z0-9_]*\s*\.\s*)?unit_id\s*\)'
        or pg_get_expr(pol.polwithcheck, pol.polrelid) ~ '(can_manage_unit|can_access_unit|is_active_tenant_for_unit)\s*\(\s*([A-Za-z_][A-Za-z0-9_]*\s*\.\s*)?unit_id\s*\)'
      )
  loop
    v_using := p.using_expr;
    v_check := p.check_expr;
    v_using := regexp_replace(v_using, 'can_manage_unit\s*\(\s*([A-Za-z_][A-Za-z0-9_]*\s*\.\s*)?unit_id\s*\)', 'can_manage_scope(\1property_id, \1unit_id)', 'g');
    v_using := regexp_replace(v_using, 'can_access_unit\s*\(\s*([A-Za-z_][A-Za-z0-9_]*\s*\.\s*)?unit_id\s*\)', 'can_access_scope(\1property_id, \1unit_id)', 'g');
    v_using := regexp_replace(v_using, 'is_active_tenant_for_unit\s*\(\s*([A-Za-z_][A-Za-z0-9_]*\s*\.\s*)?unit_id\s*\)', 'is_active_tenant_for_scope(\1property_id, \1unit_id)', 'g');
    v_check := regexp_replace(v_check, 'can_manage_unit\s*\(\s*([A-Za-z_][A-Za-z0-9_]*\s*\.\s*)?unit_id\s*\)', 'can_manage_scope(\1property_id, \1unit_id)', 'g');
    v_check := regexp_replace(v_check, 'can_access_unit\s*\(\s*([A-Za-z_][A-Za-z0-9_]*\s*\.\s*)?unit_id\s*\)', 'can_access_scope(\1property_id, \1unit_id)', 'g');
    v_check := regexp_replace(v_check, 'is_active_tenant_for_unit\s*\(\s*([A-Za-z_][A-Za-z0-9_]*\s*\.\s*)?unit_id\s*\)', 'is_active_tenant_for_scope(\1property_id, \1unit_id)', 'g');

    select string_agg(case when role_oid = 0 or r.rolname = 'PUBLIC' then 'PUBLIC' else quote_ident(r.rolname) end, ', ')
      into v_roles
    from unnest(p.polroles) role_oid left join pg_roles r on r.oid = role_oid;
    execute format('drop policy %I on public.%I', p.polname, p.table_name);
    v_sql := format(
      'create policy %I on public.%I as %s for %s to %s',
      p.polname, p.table_name,
      case when p.polpermissive then 'permissive' else 'restrictive' end,
      case p.polcmd when 'r' then 'select' when 'a' then 'insert'
                    when 'w' then 'update' when 'd' then 'delete' else 'all' end,
      v_roles
    );
    if v_using is not null then
      v_sql := v_sql || ' using (' || v_using || ')';
    end if;
    if v_check is not null then
      v_sql := v_sql || ' with check (' || v_check || ')';
    end if;
    execute v_sql;
    v_count := v_count + 1;
  end loop;
  raise notice 'property-scope RLS policies rewritten: %', v_count;
end
$$;

-- ---------------------------------------------------------------------------
-- Photos/assets/profile access and cover maintenance.
-- ---------------------------------------------------------------------------

create or replace function authz.can_read_profile_item(
  target_item uuid, target_user uuid default auth.uid()
) returns boolean language sql stable security definer set search_path = public as $$
  select target_user is not null and exists (
    select 1 from public.profile_items pi
    where pi.id = target_item and pi.archived_at is null
      and (
        authz.can_manage_scope(pi.property_id, pi.unit_id, target_user)
        or (
          authz.profile_item_category_shareable(pi.category)
          and exists (
            select 1 from public.profile_item_grants g
            join public.tenancies t on t.id = g.tenancy_id
            join public.tenant_members tm on tm.tenancy_id = t.id
            where g.profile_item_id = pi.id
              and g.property_id = pi.property_id
              and g.unit_id is not distinct from pi.unit_id
              and g.revoked_at is null
              and t.property_id = pi.property_id
              and t.unit_id is not distinct from pi.unit_id
              and t.status = 'active'
              and tm.user_id = target_user and tm.status = 'active'
              and (g.member_id is null or g.member_id = tm.id)
          )
        )
      )
  );
$$;
revoke execute on function authz.can_read_profile_item(uuid, uuid) from public, anon;
grant execute on function authz.can_read_profile_item(uuid, uuid) to authenticated;

create or replace function public.set_unit_photo_cover(p_photo_id uuid)
returns jsonb language plpgsql security invoker set search_path = public as $$
declare photo public.unit_photos%rowtype;
begin
  select * into photo from public.unit_photos
  where id = p_photo_id and archived_at is null for update;
  if photo.id is null or not authz.can_manage_scope(photo.property_id, photo.unit_id) then
    raise exception 'photo not found' using errcode = 'P0002';
  end if;
  update public.unit_photos set is_cover = false
  where property_id = photo.property_id
    and unit_id is not distinct from photo.unit_id
    and is_cover and id <> photo.id;
  update public.unit_photos set is_cover = true where id = photo.id;
  return jsonb_build_object('id', photo.id, 'property_id', photo.property_id,
                            'unit_id', photo.unit_id, 'is_cover', true);
end;
$$;

create or replace function public.rental_photos(p_tenancy_id uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', p.id, 'caption', p.caption, 'storage_path', p.storage_path,
    'sort_order', p.sort_order, 'is_cover', p.is_cover,
    'width', p.width, 'height', p.height
  ) order by p.is_cover desc, p.sort_order, p.created_at) filter (where p.id is not null), '[]'::jsonb)
  from public.unit_photos p
  join public.tenancies t on t.id = p_tenancy_id
  join public.tenant_members tm on tm.tenancy_id = t.id
  where p.property_id = t.property_id
    and p.unit_id is not distinct from t.unit_id
    and t.status = 'active' and tm.user_id = auth.uid() and tm.status = 'active'
    and p.archived_at is null and p.shared_with_tenants;
$$;

select pg_temp.rewrite_function(
  'public.get_my_rental', 'uuid',
  array[
    'select * into v_property from public.properties where id = v_unit.property_id;',
    'select * into v_property from public.properties where id = v_tenancy.property_id;',
    'where pi.unit_id = v_unit.id and pi.archived_at is null',
    'where pi.property_id = v_tenancy.property_id and pi.unit_id is not distinct from v_tenancy.unit_id and pi.archived_at is null',
    E'''unit'', jsonb_build_object(\n      ''id'', v_unit.id, ''name'', v_unit.name,\n      ''bedrooms'', v_unit.bedrooms, ''bathrooms'', v_unit.bathrooms,\n      ''square_feet'', v_unit.square_feet\n    ),',
    E'''unit'', case when v_unit.id is null then null else jsonb_build_object(\n      ''id'', v_unit.id, ''name'', v_unit.name,\n      ''bedrooms'', v_unit.bedrooms, ''bathrooms'', v_unit.bathrooms,\n      ''square_feet'', v_unit.square_feet\n    ) end,'
  ]
);

select pg_temp.rewrite_function(
  'public.search_my_rental_items', 'uuid, text',
  array[
    'where pi.unit_id = (select t.unit_id from public.tenancies t where t.id = p_tenancy_id)',
    E'where pi.property_id = (select t.property_id from public.tenancies t where t.id = p_tenancy_id)\n    and pi.unit_id is not distinct from (select t.unit_id from public.tenancies t where t.id = p_tenancy_id)'
  ]
);

select pg_temp.rewrite_function(
  'public.get_attachment_access', 'uuid',
  array[
    'authz.is_active_tenant_for_unit(v_attachment.unit_id)',
    'authz.is_active_tenant_for_scope(v_attachment.property_id, v_attachment.unit_id)'
  ]
);

-- ---------------------------------------------------------------------------
-- Maintenance request contexts, list/get and landlord writes.
-- ---------------------------------------------------------------------------

create or replace function authz.maintenance_context(p_tenancy_id uuid)
returns table (
  is_owner boolean, member_id uuid, unit_id uuid, property_id uuid,
  tenancy_status text, active boolean
) language sql stable security definer set search_path = public as $$
  select
    authz.can_manage_scope(t.property_id, t.unit_id),
    tm.id, t.unit_id, t.property_id, t.status, t.status = 'active'
  from public.tenancies t
  join public.properties p on p.id = t.property_id
  left join public.tenant_members tm
    on tm.tenancy_id = t.id and tm.user_id = auth.uid() and tm.status = 'active'
  where t.id = p_tenancy_id
    and (
      authz.can_manage_scope(t.property_id, t.unit_id)
      or (t.status = 'active' and tm.id is not null)
    );
$$;
revoke all on function authz.maintenance_context(uuid) from public, anon;
grant execute on function authz.maintenance_context(uuid) to authenticated;

create or replace function authz.maintenance_request_context(p_request_id uuid)
returns table (
  is_owner boolean, member_id uuid, unit_id uuid, property_id uuid,
  tenancy_status text, active boolean
) language sql stable security definer set search_path = public as $$
  select
    authz.can_manage_scope(r.property_id, r.unit_id),
    tm.id, r.unit_id, r.property_id, t.status,
    case
      when r.tenancy_id is null then (
        authz.can_manage_scope(r.property_id, r.unit_id)
        or authz.is_active_tenant_for_scope(r.property_id, r.unit_id)
      )
      else t.status = 'active' and (
        authz.can_manage_scope(r.property_id, r.unit_id) or tm.id is not null
      )
    end
  from public.maintenance_requests r
  left join public.tenancies t on t.id = r.tenancy_id
  left join public.tenant_members tm
    on tm.tenancy_id = r.tenancy_id and tm.user_id = auth.uid() and tm.status = 'active'
  where r.id = p_request_id
    and (
      authz.can_manage_scope(r.property_id, r.unit_id)
      or (t.status = 'active' and tm.id is not null)
      or (
        r.tenancy_id is null
        and authz.is_active_tenant_for_scope(r.property_id, r.unit_id)
      )
    );
$$;

create or replace function authz.can_read_maintenance_request(p_request_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.maintenance_requests r
    left join public.tenancies t on t.id = r.tenancy_id
    left join public.tenant_members tm
      on tm.tenancy_id = r.tenancy_id and tm.user_id = auth.uid() and tm.status = 'active'
    where r.id = p_request_id
      and (
        authz.can_manage_scope(r.property_id, r.unit_id)
        or (t.status = 'active' and tm.id is not null)
        or (
          r.tenancy_id is null
          and authz.is_active_tenant_for_scope(r.property_id, r.unit_id)
        )
      )
  );
$$;

-- Request context is keyed by property_id + nullable unit_id; it must never
-- inner-join units because whole-home/shared-area rows have unit_id NULL.
revoke all on function authz.maintenance_request_context(uuid) from public, anon;
grant execute on function authz.maintenance_request_context(uuid) to authenticated;

drop function if exists public.list_maintenance_requests(uuid);
drop function if exists public.list_maintenance_requests(uuid, uuid);
create or replace function public.list_maintenance_requests(
  p_unit_id uuid default null,
  p_property_id uuid default null,
  p_scope text default null
) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_result jsonb;
  v_scope text := coalesce(
    nullif(btrim(p_scope), ''),
    case
      when p_unit_id is not null then 'unit'
      when p_property_id is not null then 'property_all'
      else 'accessible'
    end
  );
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  if v_scope not in ('property_all', 'public', 'unit', 'accessible') then
    raise exception 'invalid maintenance scope' using errcode = '22023';
  end if;
  if v_scope in ('property_all', 'public') and p_property_id is null then
    raise exception 'property_id is required for this maintenance scope' using errcode = '22023';
  end if;
  if v_scope = 'unit' and p_unit_id is null and p_property_id is null then
    raise exception 'property_id is required for property-level maintenance scope' using errcode = '22023';
  end if;
  select coalesce(jsonb_agg(row_json order by last_event_at desc, created_at desc), '[]'::jsonb)
  into v_result
  from (
    select jsonb_build_object(
      'id', r.id, 'reference', 'MR-' || lpad(r.ticket_number::text, 6, '0'),
      'category', r.category, 'urgency', r.urgency, 'description', r.description,
      'access_window', r.access_window, 'status', r.status,
      'created_at', r.created_at, 'last_event_at', r.last_event_at,
      'tenancy_id', r.tenancy_id, 'unit_id', r.unit_id, 'property_id', r.property_id,
      'viewer_role', case when c.is_owner then 'landlord' else 'tenant' end,
      'can_write', c.active and (c.is_owner or (r.tenancy_id is not null and c.member_id is not null)),
      'property', jsonb_build_object('id', p.id, 'name', p.name),
      'unit', case when u.id is null then null else jsonb_build_object('id', u.id, 'name', u.name) end,
      'photo_count', (select count(*)::integer from public.maintenance_attachments a where a.request_id = r.id),
      'event_count', (select count(*)::integer from public.maintenance_events e where e.request_id = r.id)
    ) as row_json, r.last_event_at, r.created_at
    from public.maintenance_requests r
    cross join lateral authz.maintenance_request_context(r.id) c
    join public.properties p on p.id = r.property_id
    left join public.units u on u.id = r.unit_id
    where (v_scope = 'accessible' or r.property_id = p_property_id)
      and (
        v_scope = 'property_all'
        or (v_scope = 'public' and r.unit_id is null)
        or (v_scope = 'unit' and r.unit_id is not distinct from p_unit_id)
        or v_scope = 'accessible'
      )
      and (
        c.is_owner
        or r.tenancy_id is not null
        or (r.tenancy_id is null and authz.is_active_tenant_for_scope(r.property_id, r.unit_id))
      )
  ) rows;
  return v_result;
end;
$$;
revoke all on function public.list_maintenance_requests(uuid, uuid, text) from public, anon;
grant execute on function public.list_maintenance_requests(uuid, uuid, text) to authenticated;

create or replace function public.get_maintenance_request(p_request_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_result jsonb;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  select jsonb_build_object(
    'id', r.id, 'reference', 'MR-' || lpad(r.ticket_number::text, 6, '0'),
    'category', r.category, 'urgency', r.urgency, 'description', r.description,
    'access_window', r.access_window, 'status', r.status,
    'created_by', r.created_by, 'created_at', r.created_at, 'updated_at', r.updated_at,
    'last_event_at', r.last_event_at, 'tenancy_id', r.tenancy_id,
    'unit_id', r.unit_id, 'property_id', r.property_id,
    'can_write', c.active and (c.is_owner or (r.tenancy_id is not null and c.member_id is not null)),
    'viewer_role', case when c.is_owner then 'landlord' else 'tenant' end,
    'property', jsonb_build_object('id', p.id, 'name', p.name),
    'unit', case when u.id is null then null else jsonb_build_object('id', u.id, 'name', u.name) end,
    'events', coalesce((
      select jsonb_agg(event_json order by e.created_at, e.id) from (
        select e.id, e.actor_id, e.event_type, e.from_status, e.to_status, e.body, e.created_at,
          jsonb_build_object('id', e.id, 'actor_id', e.actor_id,
            'actor_name', nullif(pr.display_name, ''), 'event_type', e.event_type,
            'from_status', e.from_status, 'to_status', e.to_status, 'body', e.body,
            'created_at', e.created_at,
            'attachments', coalesce((
              select jsonb_agg(jsonb_build_object('id', a.id, 'mime_type', a.mime_type,
                'size_bytes', a.size_bytes, 'kind', a.kind, 'created_at', a.created_at)
                order by a.created_at, a.id)
              from public.maintenance_attachments a where a.event_id = e.id
            ), '[]'::jsonb)
          ) as event_json
        from public.maintenance_events e left join public.profiles pr on pr.id = e.actor_id
        where e.request_id = r.id
      ) e
    ), '[]'::jsonb)
  ) into v_result
  from public.maintenance_requests r
  cross join lateral authz.maintenance_request_context(r.id) c
  join public.properties p on p.id = r.property_id
  left join public.units u on u.id = r.unit_id
  where r.id = p_request_id;
  return v_result;
end;
$$;

-- Landlord attachment validator with explicit property scope. Tenant uploads
-- still use their tenancy namespace and the original validator.
create or replace function public.validate_landlord_unit_maintenance_attachments(
  p_unit_id uuid, p_property_id uuid, p_attachments jsonb, p_allow_invoice boolean
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_normalized jsonb;
  v_item jsonb;
  v_path text;
  v_object storage.objects;
  v_namespace uuid := coalesce(p_unit_id, p_property_id);
begin
  if v_namespace is null then raise exception 'property scope is required' using errcode = '22023'; end if;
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
       or (storage.foldername(v_path))[1]::uuid <> v_namespace
       or exists (select 1 from public.maintenance_attachments a where a.storage_path = v_path) then
      raise exception 'maintenance attachment not found in submitter scope' using errcode = '42501';
    end if;
    if v_object.metadata->>'mimetype' is distinct from v_item->>'mime_type'
       or (v_object.metadata->>'size')::bigint is distinct from (v_item->>'size_bytes')::bigint then
      raise exception 'maintenance attachment metadata does not match stored object';
    end if;
    select jsonb_agg(case when value->>'storage_path' = v_path then
      value || jsonb_build_object('mime_type', v_object.metadata->>'mimetype',
                                  'size_bytes', (v_object.metadata->>'size')::bigint)
      else value end order by value->>'storage_path')
    into v_normalized from jsonb_array_elements(v_normalized) value;
  end loop;
  return v_normalized;
end;
$$;
revoke all on function public.validate_landlord_unit_maintenance_attachments(uuid, uuid, jsonb, boolean)
  from public, anon, authenticated;

create or replace function public.validate_landlord_unit_maintenance_attachments(
  p_unit_id uuid, p_attachments jsonb, p_allow_invoice boolean
) returns jsonb language plpgsql security definer set search_path = public as $$
declare v_property_id uuid;
begin
  select u.property_id into v_property_id from public.units u where u.id = p_unit_id;
  return public.validate_landlord_unit_maintenance_attachments(
    p_unit_id, v_property_id, p_attachments, p_allow_invoice
  );
end;
$$;

-- Update the existing event state machine only at its authorization and
-- attachment-scope lines. No status/quote rules are replaced.
select pg_temp.rewrite_function(
  'public.add_maintenance_event', 'uuid, uuid, text, text, text, jsonb',
  array[
    E'    if not exists (\n      select 1 from public.units u\n      join public.properties p on p.id = u.property_id\n      where u.id = v_request.unit_id and p.owner_id = auth.uid()\n        and u.archived_at is null and p.archived_at is null\n    ) then',
    E'    if not authz.can_manage_scope(v_request.property_id, v_request.unit_id) then',
    E'    v_is_owner := true;',
    E'    v_is_owner := true;\n    select * into v_context from authz.maintenance_request_context(v_request.id) c;',
    'if v_context.unit_id is null or not v_context.active then',
    'if v_context.active is not true then',
    E'v_request.unit_id, p_attachments, v_is_owner\n    );',
    E'v_request.unit_id, v_request.property_id, p_attachments, v_is_owner\n    );',
    E'if v_request.tenancy_id is null then\n    v_normalized := public.validate_landlord_unit_maintenance_attachments(',
    E'if v_request.tenancy_id is null or v_is_owner then\n    v_normalized := public.validate_landlord_unit_maintenance_attachments('
  ]
);

-- p_property_id is mandatory when p_unit_id is NULL.
drop function if exists public.submit_landlord_maintenance_request(uuid, uuid, text, text, text, text, jsonb);
create or replace function public.submit_landlord_maintenance_request(
  p_unit_id uuid, p_client_request_id uuid, p_category text, p_description text,
  p_urgency text default 'routine', p_access_window text default null,
  p_attachments jsonb default '[]'::jsonb, p_property_id uuid default null
) returns jsonb language plpgsql security definer set search_path = public as $$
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
  if p_client_request_id is null then raise exception 'client_request_id is required'; end if;
  v_property_id := authz.resolve_scope_property(p_property_id, p_unit_id);
  if v_property_id is null or not authz.can_manage_scope(v_property_id, p_unit_id) then
    raise exception 'owned property scope not found or access denied' using errcode = '42501';
  end if;
  if exists (
    select 1 from public.properties p where p.id = v_property_id and p.archived_at is not null
  ) or (p_unit_id is not null and exists (
    select 1 from public.units u where u.id = p_unit_id and u.archived_at is not null
  )) then
    raise exception 'owned active scope not found or access denied' using errcode = '42501';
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
    if v_existing.tenancy_id is not null or not authz.can_read_maintenance_request(v_existing.id) then
      raise exception 'access denied' using errcode = '42501';
    end if;
    select coalesce(jsonb_agg(jsonb_build_object('storage_path', a.storage_path,
      'mime_type', a.mime_type, 'size_bytes', a.size_bytes, 'kind', a.kind)
      order by a.storage_path), '[]'::jsonb) into v_existing_attachments
    from public.maintenance_attachments a
    join public.maintenance_events e on e.id = a.event_id
    where a.request_id = v_existing.id and e.event_type = 'submitted';
    if v_existing.property_id <> v_property_id
       or v_existing.unit_id is distinct from p_unit_id
       or v_existing.category <> p_category or v_existing.description <> p_description
       or v_existing.urgency <> p_urgency or v_existing.access_window is distinct from p_access_window
       or v_existing_attachments <> v_normalized then
      raise exception 'idempotency key reused with different request content' using errcode = '23505';
    end if;
    return jsonb_build_object('id', v_existing.id, 'reference', 'MR-' || lpad(v_existing.ticket_number::text, 6, '0'),
      'status', v_existing.status, 'created_at', v_existing.created_at, 'duplicate', true);
  end if;

  v_normalized := public.validate_landlord_unit_maintenance_attachments(
    p_unit_id, v_property_id, p_attachments, false
  );
  select * into v_rate from public.edge_consume_rate_limit('maintenance-create', auth.uid()::text, 12, 60);
  if not v_rate.allowed then raise exception 'maintenance rate limit exceeded; retry after % seconds', v_rate.retry_after_seconds using errcode = '42501'; end if;

  insert into public.maintenance_requests (
    tenancy_id, unit_id, property_id, created_by, client_request_id,
    category, urgency, description, access_window,
    approval_status, requires_approval, can_self_arrange
  ) values (
    null, p_unit_id, v_property_id, auth.uid(), p_client_request_id,
    p_category, p_urgency, p_description, p_access_window,
    'not_required', false, false
  ) returning * into v_request;

  insert into public.maintenance_events (request_id, actor_id, client_event_id, event_type, to_status, body)
  values (v_request.id, auth.uid(), p_client_request_id, 'submitted', 'submitted', p_description)
  returning * into v_event;

  for v_item in select value from jsonb_array_elements(v_normalized) loop
    insert into public.maintenance_attachments (
      request_id, event_id, tenancy_id, unit_id, property_id, uploader_id,
      storage_path, mime_type, size_bytes, kind
    ) values (
      v_request.id, v_event.id, null, v_request.unit_id, v_request.property_id, auth.uid(),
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

revoke all on function public.submit_landlord_maintenance_request(uuid, uuid, text, text, text, text, jsonb, uuid) from public, anon;
grant execute on function public.submit_landlord_maintenance_request(uuid, uuid, text, text, text, text, jsonb, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Maintenance plans/completions and listings.
-- ---------------------------------------------------------------------------

create or replace function authz.require_maintenance_workflow_participant(
  p_request_id uuid, p_require_landlord boolean default false,
  p_require_tenant boolean default false
) returns record language plpgsql volatile security definer set search_path = public as $$
declare
  v_request public.maintenance_requests%rowtype;
  v_context record;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  select * into v_request from public.maintenance_requests r where r.id = p_request_id;
  if v_request.id is null then
    raise exception 'maintenance request not found or access denied' using errcode = '42501';
  end if;
  perform 1 from public.tenancies t where t.id = v_request.tenancy_id for update;
  perform 1 from public.tenant_members tm
  where tm.tenancy_id = v_request.tenancy_id and tm.user_id = auth.uid()
  for update;
  if v_request.tenancy_id is null then
    select c.* into v_context from authz.maintenance_request_context(p_request_id) c;
    if v_context.is_owner is not true or v_context.active is not true then
      raise exception 'owner maintenance request access revoked' using errcode = '42501';
    end if;
  else
    select * into v_context from authz.maintenance_context(v_request.tenancy_id) c;
    if v_context.active is not true then
      raise exception 'active maintenance tenancy required or access revoked' using errcode = '42501';
    end if;
  end if;
  if p_require_landlord and not v_context.is_owner then
    raise exception 'only the landlord may perform this action' using errcode = '42501';
  end if;
  if p_require_tenant and (v_context.is_owner or v_context.member_id is null) then
    raise exception 'only an active tenant may perform this action' using errcode = '42501';
  end if;
  if not v_context.is_owner and v_context.member_id is null then
    raise exception 'access denied' using errcode = '42501';
  end if;
  return v_context;
end;
$$;
revoke all on function authz.require_maintenance_workflow_participant(uuid, boolean, boolean)
  from public, anon, authenticated;

select pg_temp.rewrite_function(
  'public.complete_maintenance_plan', 'uuid, date, text, uuid',
  array[
    'plan.id is null or not authz.can_manage_unit(plan.unit_id)',
    'plan.id is null or not authz.can_manage_scope(plan.property_id, plan.unit_id)'
  ]
);

drop function if exists public.create_listing(uuid, jsonb);
create or replace function public.create_listing(
  p_unit_id uuid, p_values jsonb default '{}'::jsonb, p_property_id uuid default null
) returns public.listings language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare
  v_property uuid;
  v_listing public.listings%rowtype;
begin
  if auth.uid() is null then raise exception 'not authorized' using errcode = '42501'; end if;
  v_property := authz.resolve_scope_property(p_property_id, p_unit_id);
  if v_property is null or not authz.can_manage_scope(v_property, p_unit_id, auth.uid()) then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  begin
    insert into public.listings (property_id, unit_id, created_by)
    values (v_property, p_unit_id, auth.uid()) returning * into v_listing;
  exception when unique_violation then
    raise exception 'active_listing_exists_for_scope' using errcode = '23505';
  end;
  perform authz.apply_listing_values(v_listing, p_values, 1);
  insert into public.listing_status_events (listing_id, actor_id, from_status, to_status)
  values (v_listing.id, auth.uid(), null, 'draft');
  insert into public.audit_events (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (auth.uid(), 'listing.created', 'listing', v_listing.id, v_property, p_unit_id, '{}'::jsonb);
  select * into v_listing from public.listings where id = v_listing.id;
  return v_listing;
end;
$$;
revoke all on function public.create_listing(uuid, jsonb, uuid) from public, anon;
grant execute on function public.create_listing(uuid, jsonb, uuid) to authenticated;

select pg_temp.rewrite_function(
  'public.transition_listing', 'uuid, text',
  array[
    'select u.property_id into v_property from public.units u where u.id = v_listing.unit_id;',
    'v_property := v_listing.property_id;'
  ]
);

select pg_temp.rewrite_function(
  'public.submit_application', 'uuid, jsonb, uuid, uuid',
  array[
    'select u.property_id into v_property from public.units u where u.id = v_listing.unit_id;',
    'v_property := v_listing.property_id;'
  ]
);

select pg_temp.rewrite_function(
  'public.set_listing_application_form', 'uuid, uuid',
  array[
    'v_form.unit_id <> v_listing.unit_id',
    'v_form.property_id is distinct from v_listing.property_id or v_form.unit_id is distinct from v_listing.unit_id'
  ]
);

-- ---------------------------------------------------------------------------
-- Policies/rules: make lookups NULL-safe. Entry RPCs can infer property for an
-- existing row; explicit property-aware overloads are added below where a new
-- property-level row is created.
-- ---------------------------------------------------------------------------

create or replace function authz.effective_maintenance_policy(
  p_unit_id uuid, p_tenancy_id uuid, p_property_id uuid
) returns public.maintenance_policies
language plpgsql stable security definer set search_path = public as $$
declare
  v_policy public.maintenance_policies%rowtype;
begin
  if p_property_id is null and p_unit_id is not null then
    select u.property_id into p_property_id from public.units u where u.id = p_unit_id;
  end if;
  if p_property_id is null and p_tenancy_id is not null then
    select t.property_id, t.unit_id into p_property_id, p_unit_id
    from public.tenancies t where t.id = p_tenancy_id;
  end if;
  if p_property_id is null then return null; end if;
  select p.* into v_policy
  from public.maintenance_policies p
  where p.property_id = p_property_id
    and p.unit_id is not distinct from p_unit_id
    and (
      (p_tenancy_id is null and p.tenancy_id is null)
      or (p_tenancy_id is not null and (p.tenancy_id is null or p.tenancy_id = p_tenancy_id))
    )
  order by (p.tenancy_id is not null) desc
  limit 1;
  return v_policy;
end;
$$;
revoke all on function authz.effective_maintenance_policy(uuid, uuid, uuid) from public, anon, authenticated;
grant execute on function authz.effective_maintenance_policy(uuid, uuid, uuid) to service_role;

create or replace function authz.effective_maintenance_policy(
  p_unit_id uuid, p_tenancy_id uuid
) returns public.maintenance_policies
language sql stable security definer set search_path = public as $$
  select * from authz.effective_maintenance_policy(p_unit_id, p_tenancy_id, null);
$$;
revoke all on function authz.effective_maintenance_policy(uuid, uuid) from public, anon, authenticated;

do $$
declare
  p record;
  v_def text;
  v_count integer := 0;
begin
  for p in
    select pr.oid, pg_get_functiondef(pr.oid) as definition
    from pg_proc pr join pg_namespace n on n.oid = pr.pronamespace
    where n.nspname = 'public' and pr.prokind = 'f'
      and pg_get_functiondef(pr.oid) like '%authz.effective_maintenance_policy(v_request.unit_id, v_request.tenancy_id)%'
  loop
    v_def := replace(
      p.definition,
      'authz.effective_maintenance_policy(v_request.unit_id, v_request.tenancy_id)',
      'authz.effective_maintenance_policy(v_request.unit_id, v_request.tenancy_id, v_request.property_id)'
    );
    execute v_def;
    v_count := v_count + 1;
  end loop;
  if v_count = 0 then
    raise exception 'no request maintenance-policy call sites found';
  end if;
end
$$;

select pg_temp.clone_function_with_property(
  'public.upsert_maintenance_policy', 'uuid, uuid, text, numeric, numeric, boolean, numeric, text[], text, text, boolean, boolean, text',
  array[
    E'  select * into v_unit from public.units u where u.id = p_unit_id for update;\n  if v_unit.id is null or not authz.can_manage_unit(v_unit.id) then',
    E'  v_unit.property_id := authz.resolve_scope_property(p_property_id, p_unit_id);\n  v_unit.id := p_unit_id;'
      || E'\n  if p_unit_id is not null and not exists (select 1 from public.units u where u.id = p_unit_id and u.property_id = v_unit.property_id) then\n    raise exception \'unit not found or access denied\' using errcode = \'42501\';\n  end if;'
      || E'\n  if v_unit.property_id is null or not authz.can_manage_scope(v_unit.property_id, p_unit_id) then',
    'v_tenancy.unit_id <> v_unit.id',
    'v_tenancy.property_id is distinct from v_unit.property_id or v_tenancy.unit_id is distinct from v_unit.id',
    'where p.unit_id = p_unit_id',
    'where p.property_id = v_unit.property_id and p.unit_id is not distinct from p_unit_id'
  ]
);

select pg_temp.rewrite_function(
  'public.upsert_maintenance_policy', 'uuid, uuid, text, numeric, numeric, boolean, numeric, text[], text, text, boolean, boolean, text',
  array[
    'if v_unit.id is null or not authz.can_manage_unit(v_unit.id) then',
    'if v_unit.id is null or not authz.can_manage_scope(v_unit.property_id, v_unit.id) then',
    'v_tenancy.unit_id <> v_unit.id',
    'v_tenancy.unit_id is distinct from v_unit.id',
    'where p.unit_id = p_unit_id',
    'where p.property_id = v_unit.property_id and p.unit_id is not distinct from p_unit_id',
    'v_unit.property_id, v_unit.id, p_tenancy_id',
    'v_unit.property_id, v_unit.id, p_tenancy_id'
  ]
);

select pg_temp.clone_function_with_property(
  'public.get_maintenance_policy', 'uuid, uuid',
  array[
    E'  select * into v_unit from public.units u where u.id = p_unit_id;\n  if v_unit.id is null then return null; end if;',
    E'  v_unit.property_id := authz.resolve_scope_property(p_property_id, p_unit_id);\n  if v_unit.property_id is null then return null; end if;'
      || E'\n  v_unit.id := p_unit_id;\n  if p_unit_id is not null and not exists (select 1 from public.units u where u.id = p_unit_id and u.property_id = v_unit.property_id) then return null; end if;',
    'v_is_owner := authz.can_manage_unit(p_unit_id);',
    'v_is_owner := authz.can_manage_scope(v_unit.property_id, p_unit_id);',
    'if not v_is_owner and not authz.is_active_tenant_for_unit(p_unit_id) then',
    'if not v_is_owner and not authz.is_active_tenant_for_scope(v_unit.property_id, p_unit_id) then',
    'if v_context.unit_id is null or v_context.unit_id <> p_unit_id',
    'if v_context.property_id is distinct from v_unit.property_id or v_context.unit_id is distinct from p_unit_id',
    'where p.unit_id = p_unit_id and p.tenancy_id is null',
    'where p.property_id = v_unit.property_id and p.unit_id is not distinct from p_unit_id and p.tenancy_id is null'
  ]
);

select pg_temp.rewrite_function(
  'public.get_maintenance_policy', 'uuid, uuid',
  array[
    'where p.unit_id = p_unit_id and p.tenancy_id is null',
    'where p.property_id = v_unit.property_id and p.unit_id is not distinct from p_unit_id and p.tenancy_id is null'
  ]
);

select pg_temp.clone_function_with_property(
  'public.publish_house_rules', 'uuid, text, text, text',
  array[
    E'  select * into v_unit from public.units u where u.id = p_unit_id for update;\n  if v_unit.id is null or not authz.can_manage_unit(v_unit.id) then',
    E'  v_unit.property_id := authz.resolve_scope_property(p_property_id, p_unit_id);\n  v_unit.id := p_unit_id;'
      || E'\n  if p_unit_id is not null and not exists (select 1 from public.units u where u.id = p_unit_id and u.property_id = v_unit.property_id) then\n    raise exception \'unit not found or access denied\' using errcode = \'42501\';\n  end if;'
      || E'\n  if v_unit.property_id is null or not authz.can_manage_scope(v_unit.property_id, p_unit_id) then',
    'where r.unit_id = p_unit_id order by r.version desc limit 1',
    'where r.property_id = v_unit.property_id and r.unit_id is not distinct from p_unit_id order by r.version desc limit 1'
  ]
);

select pg_temp.rewrite_function(
  'public.publish_house_rules', 'uuid, text, text, text',
  array[
    'where r.unit_id = p_unit_id order by r.version desc limit 1',
    'where r.property_id = v_unit.property_id and r.unit_id is not distinct from p_unit_id order by r.version desc limit 1'
  ]
);

select pg_temp.rewrite_function(
  'public.confirm_house_rules', 'uuid, uuid',
  array[
    'v_context.unit_id is null or v_context.unit_id <> v_rule.unit_id',
    'v_context.property_id is distinct from v_rule.property_id or v_context.unit_id is distinct from v_rule.unit_id',
    'where r.unit_id = v_rule.unit_id order by r.version desc limit 1',
    'where r.property_id = v_rule.property_id and r.unit_id is not distinct from v_rule.unit_id order by r.version desc limit 1'
  ]
);

select pg_temp.clone_function_with_property(
  'public.get_house_rules', 'uuid, uuid',
  array[
    E'declare\n  v_context record;',
    E'declare\n  v_property_id uuid;\n  v_context record;',
    E'  if auth.uid() is null then raise exception \'not authenticated\' using errcode = \'42501\'; end if;',
    E'  if auth.uid() is null then raise exception \'not authenticated\' using errcode = \'42501\'; end if;\n'
      || E'  v_property_id := authz.resolve_scope_property(p_property_id, p_unit_id);\n'
      || E'  if v_property_id is null then return null; end if;\n'
      || E'  if p_unit_id is not null and not exists (select 1 from public.units u where u.id = p_unit_id and u.property_id = v_property_id) then return null; end if;',
    'if v_context.unit_id is null or v_context.unit_id <> p_unit_id',
    'if v_context.property_id is distinct from v_property_id or v_context.unit_id is distinct from p_unit_id',
    'v_is_owner := authz.can_manage_unit(p_unit_id);',
    'v_is_owner := authz.can_manage_scope(v_property_id, p_unit_id);',
    'if not v_is_owner and not authz.is_active_tenant_for_unit(p_unit_id) then',
    'if not v_is_owner and not authz.is_active_tenant_for_scope(v_property_id, p_unit_id) then',
    'and t.unit_id = p_unit_id',
    'and t.property_id = v_property_id and t.unit_id is not distinct from p_unit_id',
    'where r.unit_id = p_unit_id order by r.version desc limit 1',
    'where r.property_id = v_property_id and r.unit_id is not distinct from p_unit_id order by r.version desc limit 1',
    'where r.unit_id = p_unit_id',
    'where r.property_id = v_property_id and r.unit_id is not distinct from p_unit_id'
  ]
);

select pg_temp.rewrite_function(
  'public.get_house_rules', 'uuid, uuid',
  array[
    'v_context.unit_id is null or v_context.unit_id <> p_unit_id',
    'v_context.unit_id is distinct from p_unit_id',
    'where r.unit_id = p_unit_id order by r.version desc limit 1',
    'where r.unit_id is not distinct from p_unit_id order by r.version desc limit 1',
    'where r.unit_id = p_unit_id',
    'where r.unit_id is not distinct from p_unit_id'
  ]
);

-- ---------------------------------------------------------------------------
-- Notifications carry an optional property anchor for deep links. System or
-- account-level notifications may have neither property nor unit. Recipient
-- RLS is intentionally unchanged and remains Task 7 territory.
-- ---------------------------------------------------------------------------

alter table public.notifications add column if not exists property_id uuid;
do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'notifications_property_id_fkey'
      and conrelid = 'public.notifications'::regclass
  ) then
    alter table public.notifications
      add constraint notifications_property_id_fkey
      foreign key (property_id) references public.properties(id) on delete cascade;
  end if;
end
$$;
create index if not exists notifications_property_unit_idx
  on public.notifications(property_id, unit_id);

create or replace function authz.emit_notification(
  p_recipient_id uuid, p_category text, p_kind text, p_title_key text,
  p_body_key text, p_resource_type text, p_resource_id uuid,
  p_tenancy_id uuid, p_unit_id uuid, p_event_key text,
  p_body_params jsonb default '{}'::jsonb
) returns void language plpgsql security definer set search_path = public as $$
declare
  v_notification_id uuid;
  v_property_id uuid;
  v_unit_id uuid;
begin
  if p_recipient_id is null or p_recipient_id = auth.uid() then return; end if;
  if p_resource_type = 'message' then
    select m.property_id, m.unit_id into v_property_id, v_unit_id
    from public.messages m where m.id = p_resource_id;
  elsif p_resource_type = 'maintenance_request' then
    select r.property_id, r.unit_id into v_property_id, v_unit_id
    from public.maintenance_requests r where r.id = p_resource_id;
  elsif p_resource_type = 'invitation' then
    select i.property_id, i.unit_id into v_property_id, v_unit_id
    from public.invitations i where i.id = p_resource_id;
  end if;
  if v_property_id is null then
    select t.property_id, t.unit_id into v_property_id, v_unit_id
    from public.tenancies t where t.id = p_tenancy_id;
  end if;
  if v_property_id is null and p_unit_id is not null then
    select u.property_id, u.id into v_property_id, v_unit_id
    from public.units u where u.id = p_unit_id;
  end if;
  if v_property_id is null and p_category <> 'system' then
    raise exception 'notification property scope could not be resolved' using errcode = '23514';
  end if;

  insert into public.notifications (
    recipient_id, category, kind, title_key, body_key, body_params,
    resource_type, resource_id, tenancy_id, property_id, unit_id, event_key
  ) values (
    p_recipient_id, p_category, p_kind, p_title_key, p_body_key,
    coalesce(p_body_params, '{}'::jsonb), p_resource_type, p_resource_id,
    p_tenancy_id, v_property_id, v_unit_id, p_event_key
  ) on conflict (recipient_id, event_key) do nothing returning id into v_notification_id;
  if v_notification_id is null then return; end if;
  insert into public.notification_deliveries (notification_id, channel)
  values (v_notification_id, 'push'), (v_notification_id, 'email')
  on conflict do nothing;
end;
$$;
revoke all on function authz.emit_notification(uuid, text, text, text, text, text, uuid, uuid, uuid, text, jsonb)
  from public, anon, authenticated;
grant execute on function authz.emit_notification(uuid, text, text, text, text, text, uuid, uuid, uuid, text, jsonb)
  to service_role;

create or replace function public.notify_maintenance_event_inserted()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  r public.maintenance_requests%rowtype;
  v_recipient uuid;
  v_body_key text;
begin
  select * into r from public.maintenance_requests where id = new.request_id;
  if r.id is null then return new; end if;
  v_body_key := 'notification.body.maintenance.' || new.event_type;
  for v_recipient in
    select p.owner_id from public.properties p
    where p.id = r.property_id and p.owner_id <> new.actor_id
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

-- ---------------------------------------------------------------------------
-- Storage: <unit-id>/... for unit scope and <property-id>/... for public scope.
-- Authorization never treats NULL as a wildcard.
-- ---------------------------------------------------------------------------

create or replace function authz.unit_photo_path_valid(path text)
returns boolean language sql stable security definer set search_path = public as $$
  select array_length(storage.foldername(path), 1) = 1
    and (storage.foldername(path))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    and exists (
      select 1 from public.unit_photos p
      where p.storage_path = path
        and (storage.foldername(path))[1]::uuid = coalesce(p.unit_id, p.property_id)
    );
$$;

create or replace function authz.can_read_asset_file(path text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.asset_documents d
    where d.storage_path = path
      and authz.can_manage_scope(d.property_id, d.unit_id)
  );
$$;
revoke all on function authz.can_read_asset_file(text) from public, anon;
grant execute on function authz.can_read_asset_file(text) to authenticated;

drop policy if exists "home photos owner select" on storage.objects;
create policy "home photos owner select" on storage.objects for select to authenticated
using (bucket_id = 'home-photos' and exists (
  select 1 from public.unit_photos p where p.storage_path = name
    and authz.can_manage_scope(p.property_id, p.unit_id)
));
drop policy if exists "home photos tenant select shared" on storage.objects;
create policy "home photos tenant select shared" on storage.objects for select to authenticated
using (bucket_id = 'home-photos' and exists (
  select 1 from public.unit_photos p
  where p.storage_path = name and p.archived_at is null and p.shared_with_tenants
    and authz.can_access_scope(p.property_id, p.unit_id)
));
drop policy if exists "home photos owner insert" on storage.objects;
create policy "home photos owner insert" on storage.objects for insert to authenticated
with check (bucket_id = 'home-photos'
  and authz.can_manage_storage_namespace((storage.foldername(name))[1]::uuid));
drop policy if exists "home photos owner update" on storage.objects;
create policy "home photos owner update" on storage.objects for update to authenticated
using (bucket_id = 'home-photos'
  and authz.can_manage_storage_namespace((storage.foldername(name))[1]::uuid))
with check (bucket_id = 'home-photos'
  and authz.can_manage_storage_namespace((storage.foldername(name))[1]::uuid));
drop policy if exists "home photos owner delete" on storage.objects;
create policy "home photos owner delete" on storage.objects for delete to authenticated
using (bucket_id = 'home-photos'
  and authz.can_manage_storage_namespace((storage.foldername(name))[1]::uuid));

drop policy if exists "asset files owner select" on storage.objects;
create policy "asset files owner select" on storage.objects for select to authenticated
using (bucket_id = 'asset-files' and authz.can_read_asset_file(name));
drop policy if exists "asset files owner insert" on storage.objects;
create policy "asset files owner insert" on storage.objects for insert to authenticated
with check (bucket_id = 'asset-files'
  and authz.can_manage_storage_namespace((storage.foldername(name))[1]::uuid));
drop policy if exists "asset files owner update" on storage.objects;
create policy "asset files owner update" on storage.objects for update to authenticated
using (bucket_id = 'asset-files'
  and authz.can_manage_storage_namespace((storage.foldername(name))[1]::uuid))
with check (bucket_id = 'asset-files'
  and authz.can_manage_storage_namespace((storage.foldername(name))[1]::uuid));
drop policy if exists "asset files owner delete" on storage.objects;
create policy "asset files owner delete" on storage.objects for delete to authenticated
using (bucket_id = 'asset-files' and authz.can_read_asset_file(name));

create or replace function authz.property_file_path_valid(path text)
returns boolean language sql stable security definer set search_path = public as $$
  select array_length(storage.foldername(path), 1) = 2
    and (storage.foldername(path))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    and (storage.foldername(path))[2] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    and exists (
      select 1 from public.profile_items pi
      where pi.id = ((storage.foldername(path))[2])::uuid
        and (storage.foldername(path))[1]::uuid = coalesce(pi.unit_id, pi.property_id)
    );
$$;

create or replace function authz.can_manage_property_file(path text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.profile_items pi
    where pi.id = ((storage.foldername(path))[2])::uuid
      and (storage.foldername(path))[1]::uuid = coalesce(pi.unit_id, pi.property_id)
      and authz.can_manage_scope(pi.property_id, pi.unit_id)
  );
$$;
revoke all on function authz.can_manage_property_file(text) from public, anon;
grant execute on function authz.can_manage_property_file(text) to authenticated;

drop policy if exists "property files select owner" on storage.objects;
create policy "property files select owner" on storage.objects for select to authenticated
using (bucket_id = 'property-files' and authz.can_manage_property_file(name));
drop policy if exists "property files insert owner" on storage.objects;
create policy "property files insert owner" on storage.objects for insert to authenticated
with check (bucket_id = 'property-files'
  and authz.can_manage_storage_namespace((storage.foldername(name))[1]::uuid));
drop policy if exists "property files update owner" on storage.objects;
create policy "property files update owner" on storage.objects for update to authenticated
using (bucket_id = 'property-files' and authz.can_manage_property_file(name))
with check (bucket_id = 'property-files'
  and authz.can_manage_storage_namespace((storage.foldername(name))[1]::uuid));
drop policy if exists "property files delete owner" on storage.objects;
create policy "property files delete owner" on storage.objects for delete to authenticated
using (bucket_id = 'property-files' and authz.can_manage_property_file(name));

-- Final landlord storage authorization accepts either a real unit namespace
-- or a property namespace, while preserving tenancy-namespace uploads.
create or replace function authz.can_upload_maintenance_file(path text)
returns boolean language sql stable security definer set search_path = public as $$
  select authz.maintenance_file_path_valid(path)
    and (storage.foldername(path))[2]::uuid = auth.uid()
    and (
      exists (
        select 1 from authz.maintenance_context((storage.foldername(path))[1]::uuid) c
        where c.active and not c.is_owner
      )
      or authz.can_manage_storage_namespace((storage.foldername(path))[1]::uuid)
    );
$$;
revoke all on function authz.can_upload_maintenance_file(text) from public, anon;
grant execute on function authz.can_upload_maintenance_file(text) to authenticated;

create or replace function authz.can_read_maintenance_file(path text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.maintenance_attachments a
    where a.storage_path = path and authz.can_read_maintenance_request(a.request_id)
  ) or (
    not exists (select 1 from public.maintenance_attachments a where a.storage_path = path)
    and authz.can_upload_maintenance_file(path)
  );
$$;
revoke all on function authz.can_read_maintenance_file(text) from public, anon;
grant execute on function authz.can_read_maintenance_file(text) to authenticated;

-- Notification workers need both property and optional unit routing context.
drop function if exists public.get_notification_delivery(bigint);
create function public.get_notification_delivery(p_delivery_id bigint)
returns table (
  delivery_id bigint,
  notification_id uuid,
  recipient_id uuid,
  channel text,
  category text,
  kind text,
  resource_type text,
  resource_id uuid,
  property_id uuid,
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

  select coalesce(p.enabled, true) into v_enabled
  from public.notification_preferences p
  where p.user_id = n.recipient_id and p.category = n.category and p.channel = d.channel;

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
    n.resource_type, n.resource_id, n.property_id, n.tenancy_id, n.unit_id, d.attempts,
    v_allowed, v_code, v_email, v_tokens;
end;
$$;
revoke all on function public.get_notification_delivery(bigint) from public, anon, authenticated;
grant execute on function public.get_notification_delivery(bigint) to service_role;

drop function pg_temp.rewrite_function(text, text, text[]);
notify pgrst, 'reload schema';
