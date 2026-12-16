-- T3: structured property/unit data, private profile items and attachment metadata.
-- Tenant visibility grants arrive in T5. Until then profile_items and attachments
-- are owner-only at the database layer; this is deliberately default private.

alter table public.properties
  add column if not exists address_line1 text,
  add column if not exists address_line2 text,
  add column if not exists city text,
  add column if not exists state text,
  add column if not exists postal_code text,
  add column if not exists country text not null default 'US',
  add column if not exists property_type text not null default 'single_family',
  add column if not exists archived_at timestamptz;

alter table public.properties
  drop constraint if exists properties_address_lengths;
alter table public.properties
  add constraint properties_address_lengths check (
    char_length(address_line1) <= 160
    and char_length(address_line2) <= 160
    and char_length(city) <= 100
    and char_length(state) <= 60
    and char_length(postal_code) <= 20
    and char_length(country) = 2
  );

alter table public.properties
  drop constraint if exists properties_type_valid;
alter table public.properties
  add constraint properties_type_valid check (
    property_type in ('single_family', 'multi_family', 'condo', 'townhouse', 'adu', 'other')
  );

alter table public.units
  add column if not exists bedrooms numeric(3,1),
  add column if not exists bathrooms numeric(3,1),
  add column if not exists square_feet integer,
  add column if not exists status text not null default 'available';

alter table public.units
  drop constraint if exists units_layout_valid;
alter table public.units
  add constraint units_layout_valid check (
    bedrooms is null or (bedrooms >= 0 and bedrooms <= 50)
  );
alter table public.units
  drop constraint if exists units_bathrooms_valid;
alter table public.units
  add constraint units_bathrooms_valid check (
    bathrooms is null or (bathrooms >= 0 and bathrooms <= 50)
  );
alter table public.units
  drop constraint if exists units_square_feet_valid;
alter table public.units
  add constraint units_square_feet_valid check (
    square_feet is null or (square_feet > 0 and square_feet <= 1000000)
  );
alter table public.units
  drop constraint if exists units_status_valid;
alter table public.units
  add constraint units_status_valid check (status in ('available', 'occupied', 'unavailable'));

create table if not exists public.profile_items (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id) on delete cascade,
  unit_id uuid not null references public.units(id) on delete cascade,
  category text not null,
  title text not null,
  body text not null default '',
  sort_order integer not null default 0,
  archived_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint profile_item_title_length check (char_length(btrim(title)) between 1 and 120),
  constraint profile_item_body_length check (char_length(body) <= 50000),
  constraint profile_item_category_valid check (category in (
    'check_in', 'check_out', 'parking_access', 'utilities', 'internet',
    'appliances', 'instructions', 'warranty', 'maintenance',
    'financial', 'private_note', 'other'
  ))
);
create index if not exists profile_items_unit_order_idx
  on public.profile_items(unit_id, sort_order, created_at);
create index if not exists profile_items_property_idx
  on public.profile_items(property_id);

create table if not exists public.attachments (
  id uuid primary key default gen_random_uuid(),
  profile_item_id uuid not null references public.profile_items(id) on delete cascade,
  property_id uuid not null references public.properties(id) on delete cascade,
  unit_id uuid not null references public.units(id) on delete cascade,
  storage_path text not null unique,
  original_name text not null,
  mime_type text not null,
  size_bytes integer not null,
  ready_at timestamptz,
  archived_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint attachment_original_name_length check (char_length(original_name) between 1 and 240),
  constraint attachment_size_valid check (size_bytes > 0 and size_bytes <= 10485760),
  constraint attachment_mime_valid check (mime_type in (
    'image/jpeg', 'image/png', 'image/webp', 'application/pdf'
  )),
  constraint attachment_storage_path_length check (char_length(storage_path) between 1 and 500)
);
create index if not exists attachments_item_idx on public.attachments(profile_item_id, created_at);
create index if not exists attachments_unit_idx on public.attachments(unit_id);

-- Keep denormalized property/unit authorization anchors internally consistent.
create or replace function public.validate_profile_item_scope()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  actual_property uuid;
begin
  select u.property_id into actual_property from public.units u where u.id = new.unit_id;
  if actual_property is null or actual_property <> new.property_id then
    raise exception 'profile item property/unit mismatch';
  end if;
  return new;
end;
$$;

drop trigger if exists validate_profile_item_scope on public.profile_items;
create trigger validate_profile_item_scope
before insert or update of property_id, unit_id on public.profile_items
for each row execute function public.validate_profile_item_scope();

create or replace function public.validate_attachment_scope()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  item public.profile_items%rowtype;
  expected_prefix text;
begin
  select * into item from public.profile_items where id = new.profile_item_id;
  if item.id is null or item.unit_id <> new.unit_id or item.property_id <> new.property_id then
    raise exception 'attachment/profile item scope mismatch';
  end if;
  expected_prefix := new.unit_id::text || '/' || new.profile_item_id::text || '/' || new.id::text || '-';
  if left(new.storage_path, char_length(expected_prefix)) <> expected_prefix then
    raise exception 'attachment storage path does not match its private scope';
  end if;
  return new;
end;
$$;

drop trigger if exists validate_attachment_scope on public.attachments;
create trigger validate_attachment_scope
before insert or update of profile_item_id, property_id, unit_id, storage_path on public.attachments
for each row execute function public.validate_attachment_scope();

drop trigger if exists set_profile_items_updated_at on public.profile_items;
create trigger set_profile_items_updated_at before update on public.profile_items
for each row execute function public.set_updated_at();
drop trigger if exists set_attachments_updated_at on public.attachments;
create trigger set_attachments_updated_at before update on public.attachments
for each row execute function public.set_updated_at();

-- Audit only action/category/changed field names: never profile body, address,
-- original filenames, signed URLs or attachment contents.
create or replace function public.audit_property_content_change()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_action text;
  v_entity uuid;
  v_property uuid;
  v_unit uuid;
  v_changed jsonb;
begin
  v_entity := coalesce(new.id, old.id);
  if tg_table_name = 'profile_items' then
    v_property := coalesce(new.property_id, old.property_id);
    v_unit := coalesce(new.unit_id, old.unit_id);
  else
    v_property := coalesce(new.property_id, old.property_id);
    v_unit := coalesce(new.unit_id, old.unit_id);
  end if;

  if tg_op = 'INSERT' then
    v_action := case tg_table_name when 'profile_items' then 'profile_item.created' else 'attachment.created' end;
  elsif tg_op = 'UPDATE' then
    if new.archived_at is distinct from null and old.archived_at is null then
      v_action := case tg_table_name when 'profile_items' then 'profile_item.archived' else 'attachment.archived' end;
    else
      v_action := case tg_table_name when 'profile_items' then 'profile_item.updated' else 'attachment.updated' end;
    end if;
    v_changed := (
      select jsonb_agg(key order by key)
      from jsonb_each(to_jsonb(new)) n
      where n.key in ('title', 'body', 'category', 'sort_order', 'archived_at', 'original_name', 'mime_type', 'size_bytes', 'ready_at')
        and n.value is distinct from (to_jsonb(old) -> n.key)
    );
  else
    v_action := case tg_table_name when 'profile_items' then 'profile_item.deleted' else 'attachment.deleted' end;
  end if;

  insert into public.audit_events (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (
    auth.uid(), v_action,
    case tg_table_name when 'profile_items' then 'profile_item' else 'attachment' end,
    v_entity, v_property, v_unit,
    jsonb_strip_nulls(jsonb_build_object(
      'category', case when tg_table_name = 'profile_items'
        then coalesce(to_jsonb(new) ->> 'category', to_jsonb(old) ->> 'category') end,
      'changed_fields', coalesce(v_changed, '[]'::jsonb)
    ))
  );
  return coalesce(new, old);
end;
$$;

drop trigger if exists audit_profile_item_changes on public.profile_items;
create trigger audit_profile_item_changes
after insert or update or delete on public.profile_items
for each row execute function public.audit_property_content_change();
drop trigger if exists audit_attachment_changes on public.attachments;
create trigger audit_attachment_changes
after insert or update or delete on public.attachments
for each row execute function public.audit_property_content_change();

alter table public.profile_items enable row level security;
alter table public.attachments enable row level security;

revoke all on public.profile_items, public.attachments from anon;
grant select, insert, update on public.profile_items, public.attachments to authenticated;
revoke delete on public.profile_items, public.attachments from authenticated, anon;

create policy "profile items owner select" on public.profile_items for select to authenticated
using (authz.can_manage_unit(unit_id));
create policy "profile items owner insert" on public.profile_items for insert to authenticated
with check (authz.can_manage_unit(unit_id));
create policy "profile items owner update" on public.profile_items for update to authenticated
using (authz.can_manage_unit(unit_id))
with check (authz.can_manage_unit(unit_id));

create policy "attachments owner select" on public.attachments for select to authenticated
using (authz.can_manage_unit(unit_id));
create policy "attachments owner insert" on public.attachments for insert to authenticated
with check (authz.can_manage_unit(unit_id));
create policy "attachments owner update" on public.attachments for update to authenticated
using (authz.can_manage_unit(unit_id))
with check (authz.can_manage_unit(unit_id));

-- Keep archived properties out of new landlord membership selection. Tenant
-- access to an active lease remains governed by the unchanged relationship.
create or replace view public.memberships
with (security_invoker = true) as
select
  p.id as membership_id,
  p.id as property_id,
  p.name as property_name,
  u.id as unit_id,
  u.name as unit_name,
  null::uuid as tenancy_id,
  'landlord'::text as role,
  'active'::text as status,
  p.created_at as joined_at
from public.properties p
join public.units u on u.property_id = p.id
where p.owner_id = auth.uid() and u.archived_at is null and p.archived_at is null
union all
select
  tm.id as membership_id,
  p.id as property_id,
  p.name as property_name,
  u.id as unit_id,
  u.name as unit_name,
  t.id as tenancy_id,
  tm.role as role,
  tm.status,
  tm.joined_at
from public.tenant_members tm
join public.tenancies t on t.id = tm.tenancy_id
join public.units u on u.id = t.unit_id
join public.properties p on p.id = u.property_id
where tm.user_id = auth.uid() and t.status = 'active' and tm.status = 'active';

grant select on public.memberships to authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'property-files', 'property-files', false, 10485760,
  array['image/jpeg', 'image/png', 'image/webp', 'application/pdf']
)
on conflict (id) do update set
  public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- Replace T2's unit-only path policy with a stricter three-segment layout:
-- <unit>/<profile_item>/<attachment-id>-<safe-name>. Authorization checks the
-- unit and verifies that the item belongs to it; attachment metadata/path
-- consistency is enforced by validate_attachment_scope when registered.
drop policy if exists "property files select owner" on storage.objects;
drop policy if exists "property files insert owner" on storage.objects;
drop policy if exists "property files update owner" on storage.objects;
drop policy if exists "property files delete owner" on storage.objects;

create or replace function authz.property_file_path_valid(path text)
returns boolean language sql stable security definer set search_path = public as $$
  select array_length(storage.foldername(path), 1) = 2
    and (storage.foldername(path))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    and (storage.foldername(path))[2] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    and exists (
      select 1 from public.profile_items pi
      where pi.id = ((storage.foldername(path))[2])::uuid
        and pi.unit_id = ((storage.foldername(path))[1])::uuid
    );
$$;

revoke execute on function authz.property_file_path_valid(text) from public, anon;
grant execute on function authz.property_file_path_valid(text) to authenticated;

create policy "property files select owner" on storage.objects for select to authenticated
using (bucket_id = 'property-files' and authz.property_file_path_valid(name)
  and authz.can_manage_unit((storage.foldername(name))[1]::uuid));
create policy "property files insert owner" on storage.objects for insert to authenticated
with check (bucket_id = 'property-files' and authz.property_file_path_valid(name)
  and authz.can_manage_unit((storage.foldername(name))[1]::uuid));
create policy "property files update owner" on storage.objects for update to authenticated
using (bucket_id = 'property-files' and authz.property_file_path_valid(name)
  and authz.can_manage_unit((storage.foldername(name))[1]::uuid))
with check (bucket_id = 'property-files' and authz.property_file_path_valid(name)
  and authz.can_manage_unit((storage.foldername(name))[1]::uuid));
create policy "property files delete owner" on storage.objects for delete to authenticated
using (bucket_id = 'property-files' and authz.property_file_path_valid(name)
  and authz.can_manage_unit((storage.foldername(name))[1]::uuid));
