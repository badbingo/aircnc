-- T5: item-level, tenancy-scoped visibility. Default remains private.
-- Grants never survive into a replacement tenancy and sensitive categories
-- cannot be shared even if a client attempts to call the RPC directly.

create table if not exists public.profile_item_grants (
  id uuid primary key default gen_random_uuid(),
  profile_item_id uuid not null references public.profile_items(id) on delete cascade,
  tenancy_id uuid not null references public.tenancies(id) on delete cascade,
  member_id uuid references public.tenant_members(id) on delete cascade,
  property_id uuid not null references public.properties(id) on delete cascade,
  unit_id uuid not null references public.units(id) on delete cascade,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  revoked_at timestamptz
);

create unique index if not exists profile_item_grants_tenant_member_key
  on public.profile_item_grants (
    profile_item_id, tenancy_id, coalesce(member_id, '00000000-0000-0000-0000-000000000000'::uuid)
  );
create index if not exists profile_item_grants_tenancy_idx
  on public.profile_item_grants(tenancy_id, revoked_at);
create index if not exists profile_item_grants_unit_idx
  on public.profile_item_grants(unit_id, profile_item_id);

create or replace function authz.profile_item_category_shareable(target_category text)
returns boolean language sql immutable as $$
  select target_category in (
    'check_in', 'check_out', 'parking_access', 'utilities', 'internet',
    'appliances', 'instructions', 'warranty', 'maintenance', 'other'
  );
$$;

create or replace function authz.can_read_profile_item(
  target_item uuid,
  target_user uuid default auth.uid()
)
returns boolean language sql stable security definer set search_path = public as $$
  select target_user is not null and exists (
    select 1
    from public.profile_items pi
    where pi.id = target_item
      and pi.archived_at is null
      and (
        authz.can_manage_unit(pi.unit_id, target_user)
        or (
          authz.profile_item_category_shareable(pi.category)
          and exists (
            select 1
            from public.profile_item_grants g
            join public.tenancies t on t.id = g.tenancy_id
            join public.tenant_members tm on tm.tenancy_id = t.id
            where g.profile_item_id = pi.id
              and g.unit_id = pi.unit_id
              and g.revoked_at is null
              and t.unit_id = pi.unit_id
              and t.status = 'active'
              and tm.user_id = target_user
              and tm.status = 'active'
              and (g.member_id is null or g.member_id = tm.id)
          )
        )
      )
  );
$$;

revoke execute on function authz.profile_item_category_shareable(text) from public, anon;
revoke execute on function authz.can_read_profile_item(uuid, uuid) from public, anon;
grant execute on function authz.profile_item_category_shareable(text),
  authz.can_read_profile_item(uuid, uuid) to authenticated;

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
     or v_item.unit_id <> v_tenancy.unit_id
     or v_item.property_id <> new.property_id
     or v_item.unit_id <> new.unit_id then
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

drop trigger if exists validate_profile_item_grant_scope on public.profile_item_grants;
create trigger validate_profile_item_grant_scope
before insert or update of profile_item_id, tenancy_id, member_id, revoked_at on public.profile_item_grants
for each row execute function public.validate_profile_item_grant_scope();

create or replace function public.audit_profile_item_grant_change()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_item public.profile_items%rowtype;
begin
  select * into v_item from public.profile_items where id = coalesce(new.profile_item_id, old.profile_item_id);
  insert into public.audit_events (
    actor_id, action, entity_type, entity_id, property_id, unit_id, metadata
  ) values (
    auth.uid(),
    case when coalesce(new.revoked_at, old.revoked_at) is null or (new.revoked_at is not null and old.revoked_at is null)
      then case when new.revoked_at is not null and old.revoked_at is null then 'profile_item.grant_revoked' else 'profile_item.granted' end
      else 'profile_item.grant_updated' end,
    'profile_item_grant', coalesce(new.id, old.id),
    coalesce(new.property_id, old.property_id), coalesce(new.unit_id, old.unit_id),
    jsonb_strip_nulls(jsonb_build_object(
      'category', v_item.category,
      'tenancy_id', coalesce(new.tenancy_id, old.tenancy_id),
      'member_id', coalesce(new.member_id, old.member_id)
    ))
  );
  -- Notify through the unit channel even when revocation makes the item row
  -- invisible to the tenant immediately. The units row carries no item body.
  update public.profile_items set updated_at = now()
  where id = coalesce(new.profile_item_id, old.profile_item_id);
  update public.units set updated_at = now()
  where id = coalesce(new.unit_id, old.unit_id);
  return coalesce(new, old);
end;
$$;

drop trigger if exists audit_profile_item_grant_changes on public.profile_item_grants;
create trigger audit_profile_item_grant_changes
after insert or update of revoked_at on public.profile_item_grants
for each row execute function public.audit_profile_item_grant_change();

alter table public.profile_item_grants enable row level security;
revoke all on public.profile_item_grants from anon, authenticated;
grant select on public.profile_item_grants to authenticated;
drop policy if exists "profile grants owner select" on public.profile_item_grants;
create policy "profile grants owner select" on public.profile_item_grants for select to authenticated
using (authz.can_manage_unit(unit_id));

create or replace function public.set_profile_item_grant(
  p_item_id uuid,
  p_tenancy_id uuid,
  p_enabled boolean,
  p_member_id uuid default null
)
returns public.profile_item_grants
language plpgsql security definer set search_path = public as $$
declare
  v_item public.profile_items%rowtype;
  v_tenancy public.tenancies%rowtype;
  v_grant public.profile_item_grants%rowtype;
begin
  select * into v_item from public.profile_items where id = p_item_id for update;
  if v_item.id is null or not authz.can_manage_unit(v_item.unit_id) then
    raise exception 'profile item not found or access denied' using errcode = '42501';
  end if;
  select * into v_tenancy from public.tenancies where id = p_tenancy_id;
  if v_tenancy.id is null or v_tenancy.unit_id <> v_item.unit_id then
    raise exception 'tenancy scope mismatch' using errcode = '23514';
  end if;
  if p_enabled and v_tenancy.status <> 'active' then
    raise exception 'cannot share to an ended tenancy' using errcode = '23514';
  end if;
  if p_enabled and not authz.profile_item_category_shareable(v_item.category) then
    raise exception 'category is permanently private' using errcode = '23514';
  end if;

  select * into v_grant from public.profile_item_grants
  where profile_item_id = p_item_id and tenancy_id = p_tenancy_id
    and coalesce(member_id, '00000000-0000-0000-0000-000000000000'::uuid)
        = coalesce(p_member_id, '00000000-0000-0000-0000-000000000000'::uuid)
  for update;

  if not p_enabled and p_member_id is not null and exists (
    select 1 from public.profile_item_grants g
    where g.profile_item_id = p_item_id and g.tenancy_id = p_tenancy_id
      and g.member_id is null and g.revoked_at is null
  ) then
    raise exception 'revoke tenancy-wide grant before disabling a member override' using errcode = '23514';
  end if;

  if v_grant.id is null then
    insert into public.profile_item_grants (
      profile_item_id, tenancy_id, member_id, property_id, unit_id, created_by, revoked_at
    ) values (
      p_item_id, p_tenancy_id, p_member_id, v_item.property_id, v_item.unit_id, auth.uid(),
      case when p_enabled then null else now() end
    ) returning * into v_grant;
  else
    update public.profile_item_grants
      set revoked_at = case when p_enabled then null else now() end
    where id = v_grant.id returning * into v_grant;
  end if;

  -- Disabling the tenancy-wide switch also disables member-specific grants.
  if not p_enabled and p_member_id is null then
    update public.profile_item_grants set revoked_at = now()
    where profile_item_id = p_item_id and tenancy_id = p_tenancy_id
      and member_id is not null and revoked_at is null;
  end if;
  return v_grant;
end;
$$;

create or replace function public.set_unit_profile_grants(
  p_unit_id uuid,
  p_tenancy_id uuid,
  p_mode text
)
returns integer
language plpgsql security definer set search_path = public as $$
declare
  v_item public.profile_items%rowtype;
  v_count integer := 0;
  v_enabled boolean;
begin
  if not authz.can_manage_unit(p_unit_id) then
    raise exception 'unit not found or access denied' using errcode = '42501';
  end if;
  if p_mode not in ('all', 'none', 'recommended') then
    raise exception 'invalid grant mode' using errcode = '22023';
  end if;
  for v_item in
    select * from public.profile_items
    where unit_id = p_unit_id and archived_at is null
  loop
    v_enabled := p_mode = 'all'
      or (p_mode = 'recommended' and v_item.category in (
        'check_in', 'check_out', 'parking_access', 'utilities', 'internet',
        'appliances', 'instructions', 'maintenance'
      ));
    if not authz.profile_item_category_shareable(v_item.category) then
      -- Financial and private notes are permanently outside every bulk mode.
      continue;
    end if;
    perform public.set_profile_item_grant(v_item.id, p_tenancy_id, v_enabled, null);
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

revoke all on function public.set_profile_item_grant(uuid, uuid, boolean, uuid) from public, anon;
revoke all on function public.set_unit_profile_grants(uuid, uuid, text) from public, anon;
grant execute on function public.set_profile_item_grant(uuid, uuid, boolean, uuid),
  public.set_unit_profile_grants(uuid, uuid, text) to authenticated;

-- Tenant SELECT policies use exactly the same predicate as search, Realtime,
-- attachment metadata and Storage. Owner policies remain permissive for CRUD.
drop policy if exists "profile items tenant select granted" on public.profile_items;
create policy "profile items tenant select granted" on public.profile_items for select to authenticated
using (archived_at is null and authz.can_read_profile_item(id));
drop policy if exists "attachments tenant select granted" on public.attachments;
create policy "attachments tenant select granted" on public.attachments for select to authenticated
using (archived_at is null and authz.can_read_profile_item(profile_item_id));

-- Whitelisted rental read model: never select * from properties/items here.
create or replace function public.get_my_rental(p_tenancy_id uuid default null)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_tenancy public.tenancies%rowtype;
  v_member public.tenant_members%rowtype;
  v_unit public.units%rowtype;
  v_property public.properties%rowtype;
  v_items jsonb;
begin
  select t.* into v_tenancy
  from public.tenancies t
  join public.tenant_members tm on tm.tenancy_id = t.id
  where tm.user_id = auth.uid() and tm.status = 'active' and t.status = 'active'
    and (p_tenancy_id is null or t.id = p_tenancy_id)
  order by tm.joined_at desc nulls last limit 1;
  if v_tenancy.id is null then
    raise exception 'active tenancy not found' using errcode = '42501';
  end if;
  select * into v_member from public.tenant_members
  where tenancy_id = v_tenancy.id and user_id = auth.uid() and status = 'active'
  order by joined_at desc nulls last limit 1;
  select * into v_unit from public.units where id = v_tenancy.unit_id;
  select * into v_property from public.properties where id = v_unit.property_id;

  select coalesce(jsonb_agg(item order by item->>'sort_order', item->>'created_at'), '[]'::jsonb)
  into v_items
  from (
    select jsonb_build_object(
      'id', pi.id,
      'category', pi.category,
      'title', pi.title,
      'body', pi.body,
      'sort_order', pi.sort_order,
      'created_at', pi.created_at,
      'updated_at', pi.updated_at,
      'attachments', coalesce((
        select jsonb_agg(jsonb_build_object(
          'id', a.id,
          'original_name', a.original_name,
          'mime_type', a.mime_type,
          'size_bytes', a.size_bytes,
          'created_at', a.created_at
        ) order by a.created_at)
        from public.attachments a
        where a.profile_item_id = pi.id and a.archived_at is null
          and authz.can_read_profile_item(pi.id)
      ), '[]'::jsonb)
    ) as item, pi.sort_order, pi.created_at
    from public.profile_items pi
    where pi.unit_id = v_unit.id and pi.archived_at is null
      and authz.can_read_profile_item(pi.id)
  ) visible;

  return jsonb_build_object(
    'tenancy', jsonb_build_object('id', v_tenancy.id, 'role', v_member.role, 'starts_on', v_tenancy.starts_on, 'ends_on', v_tenancy.ends_on),
    'property', jsonb_build_object(
      'id', v_property.id, 'name', v_property.name,
      'address_line1', v_property.address_line1, 'address_line2', v_property.address_line2,
      'city', v_property.city, 'state', v_property.state,
      'postal_code', v_property.postal_code, 'country', v_property.country
    ),
    'unit', jsonb_build_object(
      'id', v_unit.id, 'name', v_unit.name,
      'bedrooms', v_unit.bedrooms, 'bathrooms', v_unit.bathrooms,
      'square_feet', v_unit.square_feet
    ),
    'items', v_items
  );
end;
$$;

create or replace function public.search_my_rental_items(
  p_tenancy_id uuid,
  p_query text
)
returns table (
  id uuid, category text, title text, body text, sort_order integer,
  matched_field text, updated_at timestamptz
)
language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (
    select 1
    from public.tenancies t
    join public.tenant_members tm on tm.tenancy_id = t.id
    where t.id = p_tenancy_id and t.status = 'active'
      and tm.user_id = auth.uid() and tm.status = 'active'
  ) then
    raise exception 'active tenancy not found or access denied' using errcode = '42501';
  end if;

  return query
  select pi.id, pi.category, pi.title, pi.body, pi.sort_order,
    case when pi.title ilike '%' || trim(p_query) || '%' then 'title' else 'body' end,
    pi.updated_at
  from public.profile_items pi
  where pi.unit_id = (select t.unit_id from public.tenancies t where t.id = p_tenancy_id)
    and authz.can_read_profile_item(pi.id)
    and char_length(trim(p_query)) between 1 and 120
    and (pi.title ilike '%' || trim(p_query) || '%' or pi.body ilike '%' || trim(p_query) || '%')
  order by pi.sort_order, pi.created_at;
end;
$$;

create or replace function public.get_attachment_access(p_attachment_id uuid)
returns table (storage_path text, original_name text, mime_type text, size_bytes integer)
language plpgsql security definer set search_path = public as $$
declare
  v_attachment public.attachments%rowtype;
begin
  select * into v_attachment from public.attachments where id = p_attachment_id;
  if v_attachment.id is null then
    return;
  end if;
  if v_attachment.archived_at is null and authz.can_read_profile_item(v_attachment.profile_item_id) then
    return query select v_attachment.storage_path, v_attachment.original_name, v_attachment.mime_type, v_attachment.size_bytes;
    return;
  end if;
  -- Log only attempts by tenants who belong to the unit; do not disclose
  -- whether arbitrary foreign attachment UUIDs exist or log file contents.
  if authz.is_active_tenant_for_unit(v_attachment.unit_id) then
    insert into public.audit_events (
      actor_id, action, entity_type, entity_id, property_id, unit_id, metadata
    ) values (
      auth.uid(), 'profile_item.access_denied', 'attachment', v_attachment.id,
      v_attachment.property_id, v_attachment.unit_id,
      jsonb_build_object('reason', 'not_granted')
    );
  end if;
  return;
end;
$$;

revoke all on function public.get_my_rental(uuid) from public, anon;
revoke all on function public.search_my_rental_items(uuid, text) from public, anon;
revoke all on function public.get_attachment_access(uuid) from public, anon;
grant execute on function public.get_my_rental(uuid),
  public.search_my_rental_items(uuid, text),
  public.get_attachment_access(uuid) to authenticated;

create or replace function public.touch_unit_on_profile_item_archive()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.archived_at is distinct from old.archived_at
     or new.category is distinct from old.category then
    update public.units set updated_at = now() where id = new.unit_id;
  end if;
  return new;
end;
$$;

drop trigger if exists touch_unit_on_profile_item_archive on public.profile_items;
create trigger touch_unit_on_profile_item_archive
after update of archived_at, category on public.profile_items
for each row execute function public.touch_unit_on_profile_item_archive();

-- Attachment changes also bump the unit version so revocation/archival can
-- trigger a safe rental refresh after the attachment row becomes invisible.
create or replace function public.touch_unit_on_profile_attachment()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.units set updated_at = now()
  where id = coalesce(new.unit_id, old.unit_id);
  return coalesce(new, old);
end;
$$;

drop trigger if exists touch_unit_on_profile_attachment_changes on public.attachments;
create trigger touch_unit_on_profile_attachment_changes
after insert or update of archived_at, original_name on public.attachments
for each row execute function public.touch_unit_on_profile_attachment();

-- Authenticated object downloads are rechecked for every HTTP request. Unlike
-- a previously signed URL, closing a grant immediately ends file access.
drop policy if exists "property files select granted tenant" on storage.objects;
create policy "property files select granted tenant" on storage.objects for select to authenticated
using (
  bucket_id = 'property-files'
  and exists (
    select 1 from public.attachments a
    where a.storage_path = name and a.archived_at is null
      and authz.can_read_profile_item(a.profile_item_id)
  )
);

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'profile_items') then
      alter publication supabase_realtime add table public.profile_items;
    end if;
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'attachments') then
      alter publication supabase_realtime add table public.attachments;
    end if;
  end if;
end $$;
