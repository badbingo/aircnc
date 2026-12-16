-- Aircnc v2: owner-only acquisition/asset ledger and explicitly shared photos.
-- Private acquisition fields live in separate tables because properties/units
-- are also readable through tenant membership policies. No data is backfilled
-- or deleted; existing properties remain valid with no private detail row.

create table if not exists public.property_private_details (
  property_id uuid primary key references public.properties(id) on delete cascade,
  year_built integer,
  renovated_year integer,
  purchased_on date,
  purchase_year integer,
  purchase_price numeric(14,2),
  purchase_currency char(3) not null default 'USD',
  lot_square_feet integer,
  insurance_note text not null default '',
  tax_note text not null default '',
  private_note text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint property_private_year_built check (year_built is null or year_built between 1800 and 2200),
  constraint property_private_renovated_year check (renovated_year is null or renovated_year between 1800 and 2200),
  constraint property_private_purchase_year check (purchase_year is null or purchase_year between 1800 and 2200),
  constraint property_private_purchase_price check (purchase_price is null or purchase_price >= 0),
  constraint property_private_lot_area check (lot_square_feet is null or lot_square_feet > 0),
  constraint property_private_currency check (purchase_currency ~ '^[A-Z]{3}$'),
  constraint property_private_notes_length check (
    char_length(insurance_note) <= 4000
    and char_length(tax_note) <= 4000
    and char_length(private_note) <= 8000
  )
);

create table if not exists public.property_assets (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id) on delete cascade,
  unit_id uuid not null references public.units(id) on delete cascade,
  category text not null default 'appliance',
  brand text not null default '',
  model text not null default '',
  serial_number text not null default '',
  installed_on date,
  purchased_on date,
  purchase_price numeric(14,2),
  purchase_currency char(3) not null default 'USD',
  supplier_name text not null default '',
  supplier_phone text not null default '',
  supplier_website text not null default '',
  warranty_starts_on date,
  warranty_ends_on date,
  support_phone text not null default '',
  support_website text not null default '',
  notes text not null default '',
  archived_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint property_assets_category_valid check (category in (
    'appliance', 'hvac', 'water_heater', 'roof', 'electrical', 'plumbing',
    'smoke_detector', 'security', 'furniture', 'other'
  )),
  constraint property_assets_text_length check (
    char_length(brand) <= 120 and char_length(model) <= 160
    and char_length(serial_number) <= 160 and char_length(supplier_name) <= 160
    and char_length(supplier_phone) <= 40 and char_length(supplier_website) <= 500
    and char_length(support_phone) <= 40 and char_length(support_website) <= 500
    and char_length(notes) <= 8000
  ),
  constraint property_assets_price_valid check (purchase_price is null or purchase_price >= 0),
  constraint property_assets_currency_valid check (purchase_currency ~ '^[A-Z]{3}$'),
  constraint property_assets_warranty_dates check (
    warranty_starts_on is null or warranty_ends_on is null
    or warranty_ends_on >= warranty_starts_on
  )
);
create index if not exists property_assets_unit_idx
  on public.property_assets(unit_id, archived_at, category);
create index if not exists property_assets_property_idx
  on public.property_assets(property_id, archived_at);
create index if not exists property_assets_warranty_idx
  on public.property_assets(warranty_ends_on)
  where archived_at is null and warranty_ends_on is not null;

create table if not exists public.asset_documents (
  id uuid primary key default gen_random_uuid(),
  asset_id uuid not null references public.property_assets(id) on delete cascade,
  property_id uuid not null references public.properties(id) on delete cascade,
  unit_id uuid not null references public.units(id) on delete cascade,
  storage_path text not null unique,
  original_name text not null,
  mime_type text not null,
  size_bytes integer not null,
  archived_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  constraint asset_documents_mime_valid check (mime_type in (
    'image/jpeg', 'image/png', 'image/webp', 'application/pdf'
  )),
  constraint asset_documents_size_valid check (size_bytes > 0 and size_bytes <= 10485760),
  constraint asset_documents_name_length check (char_length(original_name) between 1 and 240),
  constraint asset_documents_path_length check (char_length(storage_path) between 1 and 500)
);
create index if not exists asset_documents_asset_idx on public.asset_documents(asset_id, created_at);

create table if not exists public.unit_photos (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id) on delete cascade,
  unit_id uuid not null references public.units(id) on delete cascade,
  storage_path text not null unique,
  caption text not null default '',
  sort_order integer not null default 0,
  is_cover boolean not null default false,
  shared_with_tenants boolean not null default false,
  width integer,
  height integer,
  size_bytes integer,
  archived_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint unit_photos_caption_length check (char_length(caption) <= 240),
  constraint unit_photos_path_length check (char_length(storage_path) between 1 and 500),
  constraint unit_photos_dimensions_valid check (
    (width is null or width between 1 and 20000)
    and (height is null or height between 1 and 20000)
    and (size_bytes is null or size_bytes between 1 and 10485760)
  )
);
create index if not exists unit_photos_unit_order_idx
  on public.unit_photos(unit_id, archived_at, sort_order, created_at);
create unique index if not exists unit_photos_one_cover_idx
  on public.unit_photos(unit_id)
  where is_cover and archived_at is null;

create or replace function public.validate_property_child_scope()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  actual_property uuid;
begin
  select u.property_id into actual_property from public.units u where u.id = new.unit_id;
  if actual_property is null or actual_property <> new.property_id then
    raise exception 'property/unit mismatch' using errcode = '23514';
  end if;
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
  if asset.id is null or asset.unit_id <> new.unit_id or asset.property_id <> new.property_id then
    raise exception 'asset document scope mismatch' using errcode = '23514';
  end if;
  expected_prefix := new.unit_id::text || '/' || new.asset_id::text || '/' || new.id::text || '-';
  if left(new.storage_path, char_length(expected_prefix)) <> expected_prefix then
    raise exception 'asset storage path does not match its private scope' using errcode = '23514';
  end if;
  return new;
end;
$$;

create or replace function public.validate_unit_photo_scope()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  actual_property uuid;
  expected_prefix text;
begin
  select u.property_id into actual_property from public.units u where u.id = new.unit_id;
  if actual_property is null or actual_property <> new.property_id then
    raise exception 'photo property/unit mismatch' using errcode = '23514';
  end if;
  expected_prefix := new.unit_id::text || '/' || new.id::text;
  if left(new.storage_path, char_length(expected_prefix)) <> expected_prefix then
    raise exception 'photo storage path does not match its private scope' using errcode = '23514';
  end if;
  return new;
end;
$$;

drop trigger if exists validate_property_assets_scope on public.property_assets;
create trigger validate_property_assets_scope
before insert or update of property_id, unit_id on public.property_assets
for each row execute function public.validate_property_child_scope();
drop trigger if exists validate_asset_documents_scope on public.asset_documents;
create trigger validate_asset_documents_scope
before insert or update of asset_id, property_id, unit_id, storage_path on public.asset_documents
for each row execute function public.validate_asset_document_scope();
drop trigger if exists validate_unit_photos_scope on public.unit_photos;
create trigger validate_unit_photos_scope
before insert or update of property_id, unit_id, storage_path on public.unit_photos
for each row execute function public.validate_unit_photo_scope();

drop trigger if exists set_property_private_details_updated_at on public.property_private_details;
create trigger set_property_private_details_updated_at before update on public.property_private_details
for each row execute function public.set_updated_at();
drop trigger if exists set_property_assets_updated_at on public.property_assets;
create trigger set_property_assets_updated_at before update on public.property_assets
for each row execute function public.set_updated_at();
drop trigger if exists set_unit_photos_updated_at on public.unit_photos;
create trigger set_unit_photos_updated_at before update on public.unit_photos
for each row execute function public.set_updated_at();

alter table public.property_private_details enable row level security;
alter table public.property_assets enable row level security;
alter table public.asset_documents enable row level security;
alter table public.unit_photos enable row level security;

revoke all on public.property_private_details, public.property_assets,
  public.asset_documents, public.unit_photos from anon;
revoke delete on public.property_private_details, public.property_assets,
  public.asset_documents, public.unit_photos from authenticated, anon;
grant select, insert, update on public.property_private_details, public.property_assets,
  public.asset_documents, public.unit_photos to authenticated;

drop policy if exists "property private details owner" on public.property_private_details;
create policy "property private details owner" on public.property_private_details
for all to authenticated
using (authz.is_property_owner(property_id))
with check (authz.is_property_owner(property_id));

drop policy if exists "property assets owner select" on public.property_assets;
create policy "property assets owner select" on public.property_assets for select to authenticated
using (authz.can_manage_unit(unit_id));
drop policy if exists "property assets owner insert" on public.property_assets;
create policy "property assets owner insert" on public.property_assets for insert to authenticated
with check (authz.can_manage_unit(unit_id));
drop policy if exists "property assets owner update" on public.property_assets;
create policy "property assets owner update" on public.property_assets for update to authenticated
using (authz.can_manage_unit(unit_id)) with check (authz.can_manage_unit(unit_id));

drop policy if exists "asset documents owner select" on public.asset_documents;
create policy "asset documents owner select" on public.asset_documents for select to authenticated
using (authz.can_manage_unit(unit_id));
drop policy if exists "asset documents owner insert" on public.asset_documents;
create policy "asset documents owner insert" on public.asset_documents for insert to authenticated
with check (authz.can_manage_unit(unit_id));
drop policy if exists "asset documents owner update" on public.asset_documents;
create policy "asset documents owner update" on public.asset_documents for update to authenticated
using (authz.can_manage_unit(unit_id)) with check (authz.can_manage_unit(unit_id));

drop policy if exists "unit photos owner select" on public.unit_photos;
create policy "unit photos owner select" on public.unit_photos for select to authenticated
using (authz.can_manage_unit(unit_id));
drop policy if exists "unit photos tenant shared select" on public.unit_photos;
create policy "unit photos tenant shared select" on public.unit_photos for select to authenticated
using (archived_at is null and shared_with_tenants and authz.can_access_unit(unit_id));
drop policy if exists "unit photos owner insert" on public.unit_photos;
create policy "unit photos owner insert" on public.unit_photos for insert to authenticated
with check (authz.can_manage_unit(unit_id));
drop policy if exists "unit photos owner update" on public.unit_photos;
create policy "unit photos owner update" on public.unit_photos for update to authenticated
using (authz.can_manage_unit(unit_id)) with check (authz.can_manage_unit(unit_id));

create or replace function public.set_unit_photo_cover(p_photo_id uuid)
returns jsonb
language plpgsql security invoker set search_path = public as $$
declare
  photo public.unit_photos%rowtype;
begin
  select * into photo from public.unit_photos
  where id = p_photo_id and archived_at is null
  for update;
  if photo.id is null or not authz.can_manage_unit(photo.unit_id) then
    raise exception 'photo not found' using errcode = 'P0002';
  end if;
  update public.unit_photos set is_cover = false
  where unit_id = photo.unit_id and is_cover and id <> photo.id;
  update public.unit_photos set is_cover = true where id = photo.id;
  return jsonb_build_object('id', photo.id, 'unit_id', photo.unit_id, 'is_cover', true);
end;
$$;
revoke all on function public.set_unit_photo_cover(uuid) from public, anon;
grant execute on function public.set_unit_photo_cover(uuid) to authenticated;

-- Return only shared photo metadata/path inside the existing tenant rental
-- model. Acquisition and asset tables never enter this JSON.
create or replace function public.rental_photos(p_tenancy_id uuid)
returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', p.id,
    'caption', p.caption,
    'storage_path', p.storage_path,
    'sort_order', p.sort_order,
    'is_cover', p.is_cover,
    'width', p.width,
    'height', p.height
  ) order by p.is_cover desc, p.sort_order, p.created_at) filter (where p.id is not null), '[]'::jsonb)
  from public.unit_photos p
  where p.unit_id = (select t.unit_id from public.tenancies t where t.id = p_tenancy_id)
    and exists (
      select 1 from public.tenancies t
      join public.tenant_members tm on tm.tenancy_id = t.id
      where t.id = p_tenancy_id and t.status = 'active'
        and tm.user_id = auth.uid() and tm.status = 'active'
        and t.unit_id = p.unit_id
    )
    and p.archived_at is null and p.shared_with_tenants;
$$;
revoke all on function public.rental_photos(uuid) from public, anon;
grant execute on function public.rental_photos(uuid) to authenticated;

-- Add photos to the existing whitelisted rental response without selecting *
-- from properties or units and without changing any prior item behavior.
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
    'photos', public.rental_photos(v_tenancy.id),
    'items', v_items
  );
end;
$$;

-- Private photo and asset-document storage. Paths include immutable metadata
-- IDs; every object request rechecks ownership or current tenant sharing.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values
  ('home-photos', 'home-photos', false, 10485760,
   array['image/jpeg', 'image/png', 'image/webp']),
  ('asset-files', 'asset-files', false, 10485760,
   array['image/jpeg', 'image/png', 'image/webp', 'application/pdf'])
on conflict (id) do update set
  public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

create or replace function authz.unit_photo_path_valid(path text)
returns boolean language sql stable security definer set search_path = public as $$
  select array_length(storage.foldername(path), 1) = 1
    and (storage.foldername(path))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    and exists (
      select 1 from public.unit_photos p
      where p.storage_path = path
        and p.unit_id = ((storage.foldername(path))[1])::uuid
    );
$$;
revoke execute on function authz.unit_photo_path_valid(text) from public, anon;
grant execute on function authz.unit_photo_path_valid(text) to authenticated;

drop policy if exists "home photos owner select" on storage.objects;
create policy "home photos owner select" on storage.objects for select to authenticated
using (bucket_id = 'home-photos' and authz.unit_photo_path_valid(name)
  and authz.can_manage_unit((storage.foldername(name))[1]::uuid));
drop policy if exists "home photos tenant select shared" on storage.objects;
create policy "home photos tenant select shared" on storage.objects for select to authenticated
using (bucket_id = 'home-photos' and exists (
  select 1 from public.unit_photos p
  where p.storage_path = name and p.archived_at is null and p.shared_with_tenants
    and authz.can_access_unit(p.unit_id)
));
drop policy if exists "home photos owner insert" on storage.objects;
create policy "home photos owner insert" on storage.objects for insert to authenticated
with check (bucket_id = 'home-photos' and authz.can_manage_unit((storage.foldername(name))[1]::uuid));
drop policy if exists "home photos owner update" on storage.objects;
create policy "home photos owner update" on storage.objects for update to authenticated
using (bucket_id = 'home-photos' and authz.can_manage_unit((storage.foldername(name))[1]::uuid))
with check (bucket_id = 'home-photos' and authz.can_manage_unit((storage.foldername(name))[1]::uuid));
drop policy if exists "home photos owner delete" on storage.objects;
create policy "home photos owner delete" on storage.objects for delete to authenticated
using (bucket_id = 'home-photos' and authz.can_manage_unit((storage.foldername(name))[1]::uuid));

drop policy if exists "asset files owner select" on storage.objects;
create policy "asset files owner select" on storage.objects for select to authenticated
using (bucket_id = 'asset-files' and authz.can_manage_unit((storage.foldername(name))[1]::uuid));
drop policy if exists "asset files owner insert" on storage.objects;
create policy "asset files owner insert" on storage.objects for insert to authenticated
with check (bucket_id = 'asset-files' and authz.can_manage_unit((storage.foldername(name))[1]::uuid));
drop policy if exists "asset files owner update" on storage.objects;
create policy "asset files owner update" on storage.objects for update to authenticated
using (bucket_id = 'asset-files' and authz.can_manage_unit((storage.foldername(name))[1]::uuid))
with check (bucket_id = 'asset-files' and authz.can_manage_unit((storage.foldername(name))[1]::uuid));
drop policy if exists "asset files owner delete" on storage.objects;
create policy "asset files owner delete" on storage.objects for delete to authenticated
using (bucket_id = 'asset-files' and authz.can_manage_unit((storage.foldername(name))[1]::uuid));
