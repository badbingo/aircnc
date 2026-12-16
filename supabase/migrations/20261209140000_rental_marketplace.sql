-- Aircnc v2 Task7/9/10: rental marketplace, applications and invitation links.
-- Additive only. Existing invitation token hashing/acceptance functions are not
-- replaced. Private property data, applicant answers and storage paths never
-- enter the public marketplace payload.

-- ---------------------------------------------------------------------------
-- Listings and explicitly selected marketing photos
-- ---------------------------------------------------------------------------

create table if not exists public.listings (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id) on delete restrict,
  unit_id uuid not null references public.units(id) on delete restrict,
  status text not null default 'draft'
    check (status in ('draft', 'published', 'paused', 'rented', 'closed')),
  title text not null default '',
  description text not null default '',
  -- Derived only from property city/state. Address lines and postal code are
  -- deliberately not copied here.
  area_summary text not null default '',
  rent_amount numeric(12,2),
  rent_currency char(3) not null default 'USD',
  rental_type text check (rental_type in ('entire_unit', 'private_room', 'shared_room')),
  property_type text check (property_type in (
    'single_family', 'multi_family', 'condo', 'townhouse', 'adu', 'other'
  )),
  bedrooms numeric(3,1),
  bathrooms numeric(3,1),
  square_feet integer,
  available_from date,
  highlights jsonb not null default '[]'::jsonb
    check (jsonb_typeof(highlights) = 'array'),
  pets_allowed boolean not null default false,
  revision integer not null default 1 check (revision > 0),
  published_version integer not null default 0 check (published_version >= 0),
  published_at timestamptz,
  last_published_at timestamptz,
  paused_at timestamptz,
  rented_at timestamptz,
  closed_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint listings_title_length check (char_length(title) <= 120),
  constraint listings_description_length check (char_length(description) <= 5000),
  constraint listings_area_length check (char_length(area_summary) <= 160),
  constraint listings_rent_valid check (rent_amount is null or (rent_amount >= 0 and rent_amount <= 9999999999.99)),
  constraint listings_currency_valid check (rent_currency ~ '^[A-Z]{3}$'),
  constraint listings_bedrooms_valid check (bedrooms is null or (bedrooms >= 0 and bedrooms <= 50)),
  constraint listings_bathrooms_valid check (bathrooms is null or (bathrooms >= 0 and bathrooms <= 50)),
  constraint listings_area_valid check (square_feet is null or (square_feet > 0 and square_feet <= 1000000)),
  constraint listings_published_shape check (
    status not in ('published', 'paused', 'rented')
    or (published_at is not null and published_version > 0)
  )
);

create index if not exists listings_public_search_idx
  on public.listings(status, last_published_at desc nulls last)
  where status = 'published' and closed_at is null;
create index if not exists listings_unit_idx on public.listings(unit_id, created_at desc);
create index if not exists listings_property_idx on public.listings(property_id);

-- A rented listing still blocks a duplicate active draft until it is closed.
-- closed is the only state that frees the unit for a new listing.
create unique index if not exists listings_one_live_per_unit_idx
  on public.listings(unit_id)
  where status in ('draft', 'published', 'paused', 'rented');

create table if not exists public.listing_photos (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings(id) on delete cascade,
  unit_photo_id uuid not null references public.unit_photos(id) on delete restrict,
  public_storage_path text,
  caption_snapshot text not null default '',
  sort_order integer not null default 0 check (sort_order >= 0),
  is_cover boolean not null default false,
  created_at timestamptz not null default now(),
  unique (listing_id, unit_photo_id),
  constraint listing_photo_public_path_shape check (
    public_storage_path is null
    or public_storage_path ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp)$'
  )
);
alter table public.listing_photos
  add column if not exists public_storage_path text;
alter table public.listing_photos
  drop constraint if exists listing_photo_public_path_shape;
alter table public.listing_photos
  add constraint listing_photo_public_path_shape check (
    public_storage_path is null
    or public_storage_path ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp)$'
  );
create index if not exists listing_photos_order_idx
  on public.listing_photos(listing_id, sort_order, created_at);
create unique index if not exists listing_photos_one_cover_idx
  on public.listing_photos(listing_id) where is_cover;

create table if not exists public.listing_status_events (
  id bigint generated always as identity primary key,
  listing_id uuid not null references public.listings(id) on delete restrict,
  actor_id uuid references public.profiles(id) on delete set null,
  from_status text check (from_status is null or from_status in ('draft', 'published', 'paused', 'rented', 'closed')),
  to_status text not null check (to_status in ('draft', 'published', 'paused', 'rented', 'closed')),
  created_at timestamptz not null default now(),
  constraint listing_status_event_shape check (
    (from_status is null and to_status = 'draft') or from_status is not null
  )
);
create index if not exists listing_status_events_listing_idx
  on public.listing_status_events(listing_id, created_at, id);

-- First-party, pseudonymous viewer keys generated by the client. No IP, user
-- agent, fingerprint or third-party identifier is stored. Impressions are
-- deduplicated per listing/viewer/UTC day; detail opens remain append-only.
create table if not exists public.listing_analytics_events (
  id bigint generated always as identity primary key,
  listing_id uuid not null references public.listings(id) on delete cascade,
  event_type text not null check (event_type in ('impression', 'detail')),
  viewer_key uuid not null,
  event_date date not null default (now() at time zone 'UTC')::date,
  created_at timestamptz not null default now()
);
create unique index if not exists listing_analytics_daily_impression_idx
  on public.listing_analytics_events(listing_id, viewer_key, event_date)
  where event_type = 'impression';
create index if not exists listing_analytics_detail_idx
  on public.listing_analytics_events(listing_id, event_type, created_at);

-- ---------------------------------------------------------------------------
-- Application form templates/versions and submitted applications
-- ---------------------------------------------------------------------------

create table if not exists public.application_forms (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id) on delete restrict,
  unit_id uuid not null references public.units(id) on delete restrict,
  name text not null default 'Rental application'
    check (char_length(btrim(name)) between 1 and 120),
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists application_forms_unit_idx on public.application_forms(unit_id, created_at desc);

create table if not exists public.application_form_versions (
  id uuid primary key default gen_random_uuid(),
  form_id uuid not null references public.application_forms(id) on delete cascade,
  version integer not null check (version > 0),
  status text not null default 'draft' check (status in ('draft', 'published', 'archived')),
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  published_at timestamptz,
  created_at timestamptz not null default now(),
  unique (form_id, version)
);
create index if not exists application_form_versions_current_idx
  on public.application_form_versions(form_id, status, version desc);
create unique index if not exists application_form_versions_one_published_idx
  on public.application_form_versions(form_id) where status = 'published';

create table if not exists public.application_form_fields (
  id uuid primary key default gen_random_uuid(),
  version_id uuid not null references public.application_form_versions(id) on delete cascade,
  field_key text not null check (field_key ~ '^[a-z][a-z0-9_]{0,63}$'),
  label text not null check (char_length(btrim(label)) between 1 and 120),
  field_type text not null check (field_type in ('text', 'number', 'date', 'select', 'multiselect', 'textarea')),
  required boolean not null default false,
  options jsonb not null default '[]'::jsonb
    check (jsonb_typeof(options) = 'array'),
  sort_order integer not null default 0 check (sort_order >= 0),
  created_at timestamptz not null default now(),
  unique (version_id, field_key)
);
create index if not exists application_form_fields_order_idx
  on public.application_form_fields(version_id, sort_order, id);

alter table public.listings
  add column if not exists application_form_id uuid references public.application_forms(id) on delete set null;

create table if not exists public.applications (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings(id) on delete restrict,
  applicant_id uuid not null references public.profiles(id) on delete restrict,
  form_version_id uuid not null references public.application_form_versions(id) on delete restrict,
  -- Immutable snapshot of labels/types/options/order and the exact answers.
  form_snapshot jsonb not null check (jsonb_typeof(form_snapshot) = 'object'),
  answers jsonb not null default '{}'::jsonb check (jsonb_typeof(answers) = 'object'),
  client_submission_id uuid not null,
  status text not null default 'new'
    check (status in ('new', 'reviewing', 'shortlisted', 'rejected', 'withdrawn')),
  submitted_at timestamptz not null default now(),
  last_status_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (listing_id, applicant_id),
  unique (applicant_id, client_submission_id)
);
create index if not exists applications_listing_status_idx
  on public.applications(listing_id, status, submitted_at desc);
create index if not exists applications_applicant_idx
  on public.applications(applicant_id, submitted_at desc);

create table if not exists public.application_status_events (
  id bigint generated always as identity primary key,
  application_id uuid not null references public.applications(id) on delete restrict,
  actor_id uuid references public.profiles(id) on delete set null,
  from_status text check (from_status is null or from_status in ('new', 'reviewing', 'shortlisted', 'rejected', 'withdrawn')),
  to_status text not null check (to_status in ('new', 'reviewing', 'shortlisted', 'rejected', 'withdrawn')),
  created_at timestamptz not null default now(),
  constraint application_status_event_shape check (
    (from_status is null and to_status = 'new') or from_status is not null
  )
);
create index if not exists application_status_events_app_idx
  on public.application_status_events(application_id, created_at, id);

create table if not exists public.application_messages (
  id uuid primary key default gen_random_uuid(),
  application_id uuid not null references public.applications(id) on delete restrict,
  sender_id uuid references public.profiles(id) on delete set null,
  client_message_id uuid not null,
  body text not null check (char_length(btrim(body)) between 1 and 4000),
  created_at timestamptz not null default now(),
  unique (sender_id, client_message_id)
);
create index if not exists application_messages_app_created_idx
  on public.application_messages(application_id, created_at, id);

-- Current disclosure only. Withdrawal clears values and hides the row from the
-- landlord immediately. Historical events retain field names, never values.
create table if not exists public.application_disclosures (
  application_id uuid primary key references public.applications(id) on delete restrict,
  applicant_id uuid not null references public.profiles(id) on delete restrict,
  disclosed_fields text[] not null default '{}',
  address_line1 text,
  address_line2 text,
  city text,
  state text,
  postal_code text,
  country char(2),
  phone text,
  email text,
  disclosed_at timestamptz,
  withdrawn_at timestamptz,
  updated_at timestamptz not null default now(),
  constraint application_disclosure_fields_valid check (
    cardinality(disclosed_fields) = 0
    or (
      disclosed_fields <@ array['address', 'phone', 'email']::text[]
      and cardinality(disclosed_fields) between 1 and 3
    )
  ),
  constraint application_disclosure_address_shape check (
    not ('address' = any(disclosed_fields))
    or (address_line1 is not null and city is not null and state is not null
        and postal_code is not null and country is not null)
  ),
  constraint application_disclosure_phone_shape check (
    not ('phone' = any(disclosed_fields)) or phone is not null
  ),
  constraint application_disclosure_email_shape check (
    not ('email' = any(disclosed_fields)) or email is not null
  ),
  constraint application_disclosure_values_length check (
    char_length(address_line1) <= 160 and char_length(address_line2) <= 160
    and char_length(city) <= 100 and char_length(state) <= 60
    and char_length(postal_code) <= 20 and char_length(phone) <= 40
    and char_length(email) <= 254
  )
);

create table if not exists public.application_disclosure_events (
  id bigint generated always as identity primary key,
  application_id uuid not null references public.applications(id) on delete restrict,
  actor_id uuid references public.profiles(id) on delete set null,
  action text not null check (action in ('granted', 'updated', 'withdrawn')),
  disclosed_fields text[] not null default '{}',
  created_at timestamptz not null default now()
);
create index if not exists application_disclosure_events_app_idx
  on public.application_disclosure_events(application_id, created_at, id);

create table if not exists public.application_landlord_reviews (
  application_id uuid primary key references public.applications(id) on delete restrict,
  landlord_id uuid references public.profiles(id) on delete set null,
  note text not null default '' check (char_length(note) <= 4000),
  rating integer check (rating is null or rating between 1 and 5),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Additive invitation linkage. Existing create/revoke/preview/accept functions
-- and their token_hash, expiry and email-binding behavior remain untouched.
alter table public.invitations
  add column if not exists application_id uuid references public.applications(id) on delete set null,
  add column if not exists listing_id uuid references public.listings(id) on delete set null;
create index if not exists invitations_application_idx on public.invitations(application_id);
create index if not exists invitations_listing_idx on public.invitations(listing_id);

-- ---------------------------------------------------------------------------
-- Relationship helpers (definer functions avoid recursive RLS)
-- ---------------------------------------------------------------------------

create or replace function authz.can_manage_listing(
  target_listing uuid,
  target_user uuid default auth.uid()
)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select target_user is not null and exists (
    select 1
    from public.listings l
    join public.properties p on p.id = l.property_id
    where l.id = target_listing and p.owner_id = target_user
  );
$$;

create or replace function authz.can_manage_application(
  target_application uuid,
  target_user uuid default auth.uid()
)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select target_user is not null and exists (
    select 1 from public.applications a
    where a.id = target_application
      and authz.can_manage_listing(a.listing_id, target_user)
  );
$$;

create or replace function authz.can_read_application(
  target_application uuid,
  target_user uuid default auth.uid()
)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select target_user is not null and exists (
    select 1 from public.applications a
    where a.id = target_application
      and (a.applicant_id = target_user or authz.can_manage_listing(a.listing_id, target_user))
  );
$$;

create or replace function authz.can_manage_form(
  target_form uuid,
  target_user uuid default auth.uid()
)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select target_user is not null and exists (
    select 1
    from public.application_forms f
    join public.properties p on p.id = f.property_id
    where f.id = target_form and p.owner_id = target_user
  );
$$;

revoke all on function authz.can_manage_listing(uuid, uuid),
  authz.can_manage_application(uuid, uuid),
  authz.can_read_application(uuid, uuid),
  authz.can_manage_form(uuid, uuid) from public, anon;
grant execute on function authz.can_manage_listing(uuid, uuid),
  authz.can_manage_application(uuid, uuid),
  authz.can_read_application(uuid, uuid),
  authz.can_manage_form(uuid, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Internal validation and row guards
-- ---------------------------------------------------------------------------

create or replace function authz.validate_listing_values(p_values jsonb)
returns void language plpgsql immutable set search_path = public, pg_temp as $$
declare
  v_key text;
  v_value jsonb;
  v_allowed text[] := array[
    'title', 'description', 'rent_amount', 'rent_currency', 'rental_type',
    'property_type', 'bedrooms', 'bathrooms', 'square_feet', 'available_from',
    'highlights', 'pets_allowed'
  ];
begin
  if p_values is null then return; end if;
  if jsonb_typeof(p_values) <> 'object' then
    raise exception 'listing values must be an object' using errcode = '22023';
  end if;
  for v_key in select k from jsonb_object_keys(p_values) k loop
    if not (v_key = any(v_allowed)) then
      raise exception 'listing field is not writable: %', v_key using errcode = '42501';
    end if;
  end loop;

  if p_values ? 'title' then
    v_value := p_values->'title';
    if jsonb_typeof(v_value) <> 'string' or char_length(v_value #>> '{}') > 120 then
      raise exception 'invalid listing title' using errcode = '22023';
    end if;
  end if;
  if p_values ? 'description' then
    v_value := p_values->'description';
    if jsonb_typeof(v_value) <> 'string' or char_length(v_value #>> '{}') > 5000 then
      raise exception 'invalid listing description' using errcode = '22023';
    end if;
  end if;
  if p_values ? 'rent_amount' then
    v_value := p_values->'rent_amount';
    if v_value <> 'null'::jsonb then
      if jsonb_typeof(v_value) <> 'number' or (v_value #>> '{}')::numeric < 0
         or (v_value #>> '{}')::numeric > 9999999999.99 then
        raise exception 'invalid rent amount' using errcode = '22023';
      end if;
    end if;
  end if;
  if p_values ? 'rent_currency' then
    v_value := p_values->'rent_currency';
    if jsonb_typeof(v_value) <> 'string' or v_value #>> '{}' !~ '^[A-Z]{3}$' then
      raise exception 'invalid rent currency' using errcode = '22023';
    end if;
  end if;
  if p_values ? 'rental_type' then
    v_value := p_values->'rental_type';
    if v_value <> 'null'::jsonb and (
      jsonb_typeof(v_value) <> 'string'
      or not (v_value #>> '{}' in ('entire_unit', 'private_room', 'shared_room'))
    ) then raise exception 'invalid rental type' using errcode = '22023'; end if;
  end if;
  if p_values ? 'property_type' then
    v_value := p_values->'property_type';
    if v_value <> 'null'::jsonb and (
      jsonb_typeof(v_value) <> 'string'
      or not (v_value #>> '{}' in ('single_family', 'multi_family', 'condo', 'townhouse', 'adu', 'other'))
    ) then raise exception 'invalid property type' using errcode = '22023'; end if;
  end if;
  if p_values ? 'bedrooms' then
    v_value := p_values->'bedrooms';
    if v_value <> 'null'::jsonb and (
      jsonb_typeof(v_value) <> 'number'
      or (v_value #>> '{}')::numeric < 0
      or (v_value #>> '{}')::numeric > 50
    ) then raise exception 'invalid bedrooms' using errcode = '22023'; end if;
  end if;
  if p_values ? 'bathrooms' then
    v_value := p_values->'bathrooms';
    if v_value <> 'null'::jsonb and (
      jsonb_typeof(v_value) <> 'number'
      or (v_value #>> '{}')::numeric < 0
      or (v_value #>> '{}')::numeric > 50
    ) then raise exception 'invalid bathrooms' using errcode = '22023'; end if;
  end if;
  if p_values ? 'square_feet' then
    v_value := p_values->'square_feet';
    if v_value <> 'null'::jsonb and (
      jsonb_typeof(v_value) <> 'number'
      or (v_value #>> '{}')::int < 1
      or (v_value #>> '{}')::int > 1000000
    ) then raise exception 'invalid area' using errcode = '22023'; end if;
  end if;
  if p_values ? 'available_from' then
    v_value := p_values->'available_from';
    if v_value <> 'null'::jsonb then
      if jsonb_typeof(v_value) <> 'string' or v_value #>> '{}' !~ '^\d{4}-\d{2}-\d{2}$' then
        raise exception 'invalid available date' using errcode = '22023';
      end if;
      perform (v_value #>> '{}')::date;
    end if;
  end if;
  if p_values ? 'pets_allowed' and jsonb_typeof(p_values->'pets_allowed') <> 'boolean' then
    raise exception 'invalid pets flag' using errcode = '22023';
  end if;
  if p_values ? 'highlights' then
    v_value := p_values->'highlights';
    if jsonb_typeof(v_value) <> 'array' or jsonb_array_length(v_value) > 20 then
      raise exception 'invalid highlights' using errcode = '22023';
    end if;
    if exists (
      select 1 from jsonb_array_elements(v_value) h
      where jsonb_typeof(h) <> 'string'
        or char_length(btrim(h #>> '{}')) not between 1 and 80
    ) then raise exception 'invalid highlight entry' using errcode = '22023'; end if;
  end if;
end;
$$;
revoke all on function authz.validate_listing_values(jsonb) from public, anon, authenticated;

create or replace function authz.apply_listing_values(
  p_listing public.listings,
  p_values jsonb,
  p_revision integer
)
returns public.listings
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_next public.listings;
  v_result public.listings;
begin
  perform authz.validate_listing_values(p_values);
  v_next := jsonb_populate_record(p_listing, to_jsonb(p_listing) || coalesce(p_values, '{}'::jsonb));
  update public.listings l set
    title = v_next.title,
    description = v_next.description,
    rent_amount = v_next.rent_amount,
    rent_currency = v_next.rent_currency,
    rental_type = v_next.rental_type,
    property_type = v_next.property_type,
    bedrooms = v_next.bedrooms,
    bathrooms = v_next.bathrooms,
    square_feet = v_next.square_feet,
    available_from = v_next.available_from,
    highlights = v_next.highlights,
    pets_allowed = v_next.pets_allowed,
    revision = p_revision,
    updated_at = now()
  where l.id = p_listing.id
  returning * into v_result;
  return v_result;
end;
$$;
revoke all on function authz.apply_listing_values(public.listings, jsonb, integer) from public, anon, authenticated;

create or replace function public.validate_listing_scope()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_property uuid;
  v_city text;
  v_state text;
begin
  select u.property_id into v_property from public.units u where u.id = new.unit_id;
  if v_property is null or v_property <> new.property_id then
    raise exception 'listing property/unit mismatch' using errcode = '23514';
  end if;
  select p.city, p.state into v_city, v_state from public.properties p where p.id = new.property_id;
  new.area_summary := concat_ws(', ', nullif(btrim(coalesce(v_city, '')), ''), nullif(btrim(coalesce(v_state, '')), ''));
  if tg_op = 'INSERT' then
    if new.bedrooms is null then select u.bedrooms into new.bedrooms from public.units u where u.id = new.unit_id; end if;
    if new.bathrooms is null then select u.bathrooms into new.bathrooms from public.units u where u.id = new.unit_id; end if;
    if new.square_feet is null then select u.square_feet into new.square_feet from public.units u where u.id = new.unit_id; end if;
    if new.property_type is null then select p.property_type into new.property_type from public.properties p where p.id = new.property_id; end if;
  end if;
  return new;
end;
$$;
revoke all on function public.validate_listing_scope() from public, anon, authenticated;
drop trigger if exists validate_listing_scope on public.listings;
create trigger validate_listing_scope
before insert or update of property_id, unit_id on public.listings
for each row execute function public.validate_listing_scope();

create or replace function public.sync_listing_area_summary()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  update public.listings l
  set area_summary = concat_ws(', ', nullif(btrim(coalesce(new.city, '')), ''), nullif(btrim(coalesce(new.state, '')), ''))
  where l.property_id = new.id
    and l.area_summary is distinct from concat_ws(', ', nullif(btrim(coalesce(new.city, '')), ''), nullif(btrim(coalesce(new.state, '')), ''));
  return new;
end;
$$;
revoke all on function public.sync_listing_area_summary() from public, anon, authenticated;
drop trigger if exists sync_listing_area_summary on public.properties;
create trigger sync_listing_area_summary
after update of city, state on public.properties
for each row execute function public.sync_listing_area_summary();

create or replace function public.validate_listing_photo_scope()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_listing public.listings%rowtype;
  v_photo public.unit_photos%rowtype;
begin
  select * into v_listing from public.listings l where l.id = new.listing_id;
  select * into v_photo from public.unit_photos p where p.id = new.unit_photo_id;
  if v_listing.id is null or v_photo.id is null
     or v_listing.unit_id <> v_photo.unit_id or v_photo.archived_at is not null then
    raise exception 'listing/photo scope mismatch' using errcode = '23514';
  end if;
  new.caption_snapshot := v_photo.caption;
  return new;
end;
$$;
revoke all on function public.validate_listing_photo_scope() from public, anon, authenticated;
drop trigger if exists validate_listing_photo_scope on public.listing_photos;
create trigger validate_listing_photo_scope
before insert or update of listing_id, unit_photo_id on public.listing_photos
for each row execute function public.validate_listing_photo_scope();

create or replace function public.marketplace_event_immutable()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_actor_column text := tg_argv[0];
begin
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
drop trigger if exists listing_status_events_immutable on public.listing_status_events;
create trigger listing_status_events_immutable before update or delete on public.listing_status_events
for each row execute function public.marketplace_event_immutable('actor_id');
drop trigger if exists application_status_events_immutable on public.application_status_events;
create trigger application_status_events_immutable before update or delete on public.application_status_events
for each row execute function public.marketplace_event_immutable('actor_id');
drop trigger if exists application_disclosure_events_immutable on public.application_disclosure_events;
create trigger application_disclosure_events_immutable before update or delete on public.application_disclosure_events
for each row execute function public.marketplace_event_immutable('actor_id');
drop trigger if exists application_messages_immutable on public.application_messages;
create trigger application_messages_immutable before update or delete on public.application_messages
for each row execute function public.marketplace_event_immutable('sender_id');

create or replace function public.freeze_application_submission()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'applications cannot be deleted' using errcode = '42501';
  end if;
  if old.listing_id is distinct from new.listing_id
     or old.applicant_id is distinct from new.applicant_id
     or old.form_version_id is distinct from new.form_version_id
     or old.form_snapshot is distinct from new.form_snapshot
     or old.answers is distinct from new.answers
     or old.client_submission_id is distinct from new.client_submission_id
     or old.submitted_at is distinct from new.submitted_at then
    raise exception 'application submission is frozen' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function public.freeze_application_submission() from public, anon, authenticated;
drop trigger if exists freeze_application_submission on public.applications;
create trigger freeze_application_submission before update or delete on public.applications
for each row execute function public.freeze_application_submission();

create or replace function authz.application_transition_allowed(from_status text, to_status text)
returns boolean language sql immutable set search_path = public, pg_temp as $$
  select (from_status = 'new' and to_status in ('reviewing', 'shortlisted', 'rejected', 'withdrawn'))
      or (from_status = 'reviewing' and to_status in ('shortlisted', 'rejected', 'withdrawn'))
      or (from_status = 'shortlisted' and to_status in ('rejected', 'withdrawn'));
$$;
revoke all on function authz.application_transition_allowed(text, text) from public, anon, authenticated;

create or replace function public.validate_application_status_transition()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if old.status is distinct from new.status then
    if not authz.application_transition_allowed(old.status, new.status) then
      raise exception 'invalid application status transition: % -> %', old.status, new.status
        using errcode = '23514';
    end if;
    new.last_status_at := now();
  end if;
  return new;
end;
$$;
revoke all on function public.validate_application_status_transition() from public, anon, authenticated;
drop trigger if exists validate_application_status_transition on public.applications;
create trigger validate_application_status_transition before update of status on public.applications
for each row execute function public.validate_application_status_transition();

create or replace function public.validate_invitation_marketplace_link()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_application public.applications%rowtype;
  v_listing public.listings%rowtype;
begin
  if new.application_id is null and new.listing_id is null then return new; end if;
  if new.application_id is null or new.listing_id is null then
    raise exception 'invitation application/listing link must be complete' using errcode = '23514';
  end if;
  select * into v_application from public.applications a where a.id = new.application_id;
  select * into v_listing from public.listings l where l.id = new.listing_id;
  if v_application.id is null or v_listing.id is null
     or v_application.listing_id <> new.listing_id
     or v_listing.unit_id <> new.unit_id then
    raise exception 'invitation marketplace link scope mismatch' using errcode = '23514';
  end if;
  return new;
end;
$$;
revoke all on function public.validate_invitation_marketplace_link() from public, anon, authenticated;
drop trigger if exists validate_invitation_marketplace_link on public.invitations;
create trigger validate_invitation_marketplace_link
before insert or update of application_id, listing_id, unit_id on public.invitations
for each row execute function public.validate_invitation_marketplace_link();

drop trigger if exists set_listings_updated_at on public.listings;
create trigger set_listings_updated_at before update on public.listings
for each row execute function public.set_updated_at();
drop trigger if exists set_application_forms_updated_at on public.application_forms;
create trigger set_application_forms_updated_at before update on public.application_forms
for each row execute function public.set_updated_at();
drop trigger if exists set_applications_updated_at on public.applications;
create trigger set_applications_updated_at before update on public.applications
for each row execute function public.set_updated_at();
drop trigger if exists set_application_disclosures_updated_at on public.application_disclosures;
create trigger set_application_disclosures_updated_at before update on public.application_disclosures
for each row execute function public.set_updated_at();
drop trigger if exists set_application_landlord_reviews_updated_at on public.application_landlord_reviews;
create trigger set_application_landlord_reviews_updated_at before update on public.application_landlord_reviews
for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- Listing commands
-- ---------------------------------------------------------------------------

create or replace function public.create_listing(
  p_unit_id uuid,
  p_values jsonb default '{}'::jsonb
)
returns public.listings
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare
  v_property uuid;
  v_listing public.listings%rowtype;
begin
  if auth.uid() is null or not authz.can_manage_unit(p_unit_id, auth.uid()) then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  select u.property_id into v_property from public.units u where u.id = p_unit_id;
  if v_property is null then raise exception 'unit not found' using errcode = '22023'; end if;

  begin
    insert into public.listings (property_id, unit_id, created_by)
    values (v_property, p_unit_id, auth.uid())
    returning * into v_listing;
  exception when unique_violation then
    raise exception 'active_listing_exists_for_unit' using errcode = '23505', constraint = 'listings_one_live_per_unit_idx';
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

create or replace function public.save_listing(
  p_listing_id uuid,
  p_values jsonb,
  p_expected_revision integer default null
)
returns public.listings
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_listing public.listings%rowtype;
begin
  if auth.uid() is null then raise exception 'not authorized' using errcode = '42501'; end if;
  select * into v_listing from public.listings l where l.id = p_listing_id for update;
  if v_listing.id is null or not authz.can_manage_listing(v_listing.id, auth.uid()) then
    raise exception 'listing not found or access denied' using errcode = '42501';
  end if;
  if v_listing.status not in ('draft', 'paused') then
    raise exception 'only draft or paused listings can be edited' using errcode = '23514';
  end if;
  if p_expected_revision is not null and p_expected_revision <> v_listing.revision then
    raise exception 'listing_revision_conflict' using errcode = '40001';
  end if;
  perform authz.validate_listing_values(p_values);
  if p_values = '{}'::jsonb then return v_listing; end if;
  return authz.apply_listing_values(v_listing, p_values, v_listing.revision + 1);
end;
$$;

create or replace function public.transition_listing(
  p_listing_id uuid,
  p_to_status text
)
returns public.listings
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_listing public.listings%rowtype;
  v_old_status text;
  v_form public.application_forms%rowtype;
  v_version public.application_form_versions%rowtype;
  v_property uuid;
begin
  if auth.uid() is null then raise exception 'not authorized' using errcode = '42501'; end if;
  select * into v_listing from public.listings l where l.id = p_listing_id for update;
  if v_listing.id is null or not authz.can_manage_listing(v_listing.id, auth.uid()) then
    raise exception 'listing not found or access denied' using errcode = '42501';
  end if;
  v_old_status := v_listing.status;
  if p_to_status = v_old_status then return v_listing; end if;

  if p_to_status is null or not (
    (v_old_status = 'draft' and p_to_status in ('published', 'closed'))
    or (v_old_status = 'published' and p_to_status in ('paused', 'rented', 'closed'))
    or (v_old_status = 'paused' and p_to_status in ('published', 'rented', 'closed'))
    or (v_old_status = 'rented' and p_to_status = 'closed')
  ) then raise exception 'invalid listing status transition' using errcode = '23514'; end if;

  if p_to_status = 'published' then
    if char_length(btrim(v_listing.title)) = 0 or v_listing.rent_amount is null then
      raise exception 'title_and_rent_required_before_publish' using errcode = '23514';
    end if;

    if v_listing.application_form_id is null then
      insert into public.application_forms (property_id, unit_id, created_by)
      values (v_listing.property_id, v_listing.unit_id, auth.uid())
      returning * into v_form;
      insert into public.application_form_versions (form_id, version, status, created_by, published_at)
      values (v_form.id, 1, 'published', auth.uid(), now())
      returning * into v_version;
      update public.listings set application_form_id = v_form.id where id = v_listing.id;
    else
      select * into v_version from public.application_form_versions v
      where v.form_id = v_listing.application_form_id and v.status = 'published'
      order by v.version desc limit 1;
      if v_version.id is null then
        raise exception 'published_application_form_required' using errcode = '23514';
      end if;
    end if;

    update public.listings l set
      status = 'published',
      published_version = l.revision,
      published_at = coalesce(l.published_at, now()),
      last_published_at = now(),
      paused_at = null,
      closed_at = null
    where l.id = p_listing_id returning * into v_listing;
  elsif p_to_status = 'paused' then
    update public.listings set status = p_to_status, paused_at = now()
    where id = p_listing_id returning * into v_listing;
  elsif p_to_status = 'rented' then
    update public.listings set status = p_to_status, rented_at = now()
    where id = p_listing_id returning * into v_listing;
  else
    update public.listings set status = p_to_status, closed_at = now()
    where id = p_listing_id returning * into v_listing;
  end if;

  insert into public.listing_status_events (listing_id, actor_id, from_status, to_status)
  values (p_listing_id, auth.uid(), v_old_status, p_to_status);
  select u.property_id into v_property from public.units u where u.id = v_listing.unit_id;
  insert into public.audit_events (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (auth.uid(), 'listing.status_changed', 'listing', p_listing_id, v_property, v_listing.unit_id,
          jsonb_build_object('from_status', v_old_status, 'to_status', p_to_status));
  return v_listing;
end;
$$;

create or replace function public.set_listing_photos(
  p_listing_id uuid,
  p_unit_photo_ids uuid[],
  p_cover_unit_photo_id uuid default null
)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_listing public.listings%rowtype;
  v_photo_id uuid;
  v_cover uuid;
  v_result jsonb;
  v_existing_paths jsonb := '{}'::jsonb;
begin
  if auth.uid() is null then raise exception 'not authorized' using errcode = '42501'; end if;
  select * into v_listing from public.listings l where l.id = p_listing_id for update;
  if v_listing.id is null or not authz.can_manage_listing(v_listing.id, auth.uid()) then
    raise exception 'listing not found or access denied' using errcode = '42501';
  end if;
  if v_listing.status not in ('draft', 'paused') then
    raise exception 'pause listing before changing photos' using errcode = '23514';
  end if;
  if coalesce(cardinality(p_unit_photo_ids), 0) > 30 then
    raise exception 'too many listing photos' using errcode = '22023';
  end if;
  if exists (
    select 1 from unnest(coalesce(p_unit_photo_ids, '{}'::uuid[])) id
    group by id having count(*) > 1
  ) then raise exception 'duplicate listing photo' using errcode = '23505'; end if;

  select coalesce(jsonb_object_agg(unit_photo_id, public_storage_path), '{}'::jsonb)
    into v_existing_paths
  from public.listing_photos
  where listing_id = p_listing_id and public_storage_path is not null;

  delete from public.listing_photos where listing_id = p_listing_id;
  v_cover := p_cover_unit_photo_id;
  if v_cover is null and cardinality(coalesce(p_unit_photo_ids, '{}'::uuid[])) > 0 then
    v_cover := p_unit_photo_ids[1];
  end if;
  if v_cover is not null and not (v_cover = any(coalesce(p_unit_photo_ids, '{}'::uuid[]))) then
    raise exception 'cover photo is not in the marketing set' using errcode = '23514';
  end if;

  for v_photo_id in select u.value from unnest(coalesce(p_unit_photo_ids, '{}'::uuid[])) with ordinality as u(value, ord) order by u.ord loop
    insert into public.listing_photos (listing_id, unit_photo_id, sort_order, is_cover, public_storage_path)
    values (p_listing_id, v_photo_id, 0, v_photo_id = v_cover,
            nullif(v_existing_paths ->> v_photo_id::text, ''));
  end loop;

  -- array position is retained through a second ordered pass.
  update public.listing_photos lp set sort_order = source.ord - 1
  from (
    select u.value, u.ord
    from unnest(coalesce(p_unit_photo_ids, '{}'::uuid[])) with ordinality as u(value, ord)
  ) source
  where lp.listing_id = p_listing_id and lp.unit_photo_id = source.value;

  update public.listings set revision = revision + 1 where id = p_listing_id;
  select coalesce(jsonb_agg(jsonb_build_object(
    'photo_id', lp.id, 'unit_photo_id', lp.unit_photo_id,
    'caption', lp.caption_snapshot, 'sort_order', lp.sort_order, 'is_cover', lp.is_cover
  ) order by lp.sort_order, lp.created_at), '[]'::jsonb) into v_result
  from public.listing_photos lp where lp.listing_id = p_listing_id;
  return v_result;
end;
$$;

-- ---------------------------------------------------------------------------
-- Application form commands and answer validation
-- ---------------------------------------------------------------------------

create or replace function public.create_application_form(
  p_listing_id uuid,
  p_name text default 'Rental application'
)
returns public.application_forms
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_listing public.listings%rowtype;
  v_form public.application_forms%rowtype;
begin
  if auth.uid() is null then raise exception 'not authorized' using errcode = '42501'; end if;
  select * into v_listing from public.listings l where l.id = p_listing_id for update;
  if v_listing.id is null or not authz.can_manage_listing(v_listing.id, auth.uid()) then
    raise exception 'listing not found or access denied' using errcode = '42501';
  end if;
  insert into public.application_forms (property_id, unit_id, name, created_by)
  values (v_listing.property_id, v_listing.unit_id, p_name, auth.uid())
  returning * into v_form;
  update public.listings set application_form_id = v_form.id where id = p_listing_id;
  return v_form;
end;
$$;

create or replace function public.set_listing_application_form(
  p_listing_id uuid,
  p_form_id uuid
)
returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_listing public.listings%rowtype;
  v_form public.application_forms%rowtype;
begin
  select * into v_listing from public.listings where id = p_listing_id for update;
  if v_listing.id is null or not authz.can_manage_listing(v_listing.id) then
    raise exception 'listing not found or access denied' using errcode = '42501';
  end if;
  select * into v_form from public.application_forms where id = p_form_id;
  if v_form.id is null or v_form.unit_id <> v_listing.unit_id then
    raise exception 'form/listing scope mismatch' using errcode = '23514';
  end if;
  update public.listings set application_form_id = p_form_id where id = p_listing_id;
end;
$$;

create or replace function public.save_application_form_version(
  p_form_id uuid,
  p_fields jsonb,
  p_version_id uuid default null
)
returns table (version_id uuid, version integer, status text)
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_form public.application_forms%rowtype;
  v_version public.application_form_versions%rowtype;
  v_field jsonb;
  v_key text;
  v_label text;
  v_type text;
  v_required boolean;
  v_options jsonb;
  v_next_version integer;
  v_order integer := 0;
begin
  if auth.uid() is null or not authz.can_manage_form(p_form_id, auth.uid()) then
    raise exception 'form not found or access denied' using errcode = '42501';
  end if;
  select * into v_form from public.application_forms f where f.id = p_form_id for update;
  if p_fields is null or jsonb_typeof(p_fields) <> 'array' or jsonb_array_length(p_fields) > 50 then
    raise exception 'fields must be an array of at most 50 items' using errcode = '22023';
  end if;

  if p_version_id is not null then
    select * into v_version from public.application_form_versions v
    where v.id = p_version_id and v.form_id = p_form_id for update;
    if v_version.id is null or v_version.status <> 'draft' then
      raise exception 'only a draft version can be edited' using errcode = '23514';
    end if;
    delete from public.application_form_fields f where f.version_id = v_version.id;
  else
    select coalesce(max(v.version), 0) + 1 into v_next_version
    from public.application_form_versions v where v.form_id = p_form_id;
    insert into public.application_form_versions (form_id, version, created_by)
    values (p_form_id, v_next_version, auth.uid())
    returning * into v_version;
  end if;

  for v_field in select value from jsonb_array_elements(p_fields) loop
    if jsonb_typeof(v_field) <> 'object' then raise exception 'invalid field configuration' using errcode = '22023'; end if;
    v_key := v_field->>'key';
    v_label := v_field->>'label';
    v_type := v_field->>'type';
    v_required := coalesce((v_field->>'required')::boolean, false);
    v_options := coalesce(v_field->'options', '[]'::jsonb);
    if v_key is null or v_key !~ '^[a-z][a-z0-9_]{0,63}$'
       or char_length(btrim(coalesce(v_label, ''))) not between 1 and 120
       or v_type is null
       or v_type not in ('text', 'number', 'date', 'select', 'multiselect', 'textarea')
       or jsonb_typeof(v_options) <> 'array'
       or jsonb_array_length(v_options) > 50 then
      raise exception 'invalid application field' using errcode = '22023';
    end if;
    if exists (
      select 1 from jsonb_array_elements(v_options) o
      where jsonb_typeof(o) <> 'string' or char_length(o #>> '{}') not between 1 and 120
    ) then raise exception 'invalid field option' using errcode = '22023'; end if;
    if v_type in ('select', 'multiselect') and jsonb_array_length(v_options) = 0 then
      raise exception 'choice fields require options' using errcode = '22023';
    end if;
    if v_type not in ('select', 'multiselect') and jsonb_array_length(v_options) > 0 then
      raise exception 'non-choice fields cannot have options' using errcode = '22023';
    end if;

    insert into public.application_form_fields (
      version_id, field_key, label, field_type, required, options, sort_order
    ) values (v_version.id, v_key, v_label, v_type, v_required, v_options, v_order);
    v_order := v_order + 1;
  end loop;

  return query select v_version.id, v_version.version, v_version.status;
end;
$$;

create or replace function public.publish_application_form_version(p_version_id uuid)
returns public.application_form_versions
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_version public.application_form_versions%rowtype;
begin
  if auth.uid() is null then raise exception 'not authorized' using errcode = '42501'; end if;
  select * into v_version from public.application_form_versions v where v.id = p_version_id for update;
  if v_version.id is null or not authz.can_manage_form(v_version.form_id, auth.uid()) then
    raise exception 'form version not found or access denied' using errcode = '42501';
  end if;
  if v_version.status <> 'draft' then raise exception 'only draft versions can be published' using errcode = '23514'; end if;

  update public.application_form_versions set status = 'archived'
  where form_id = v_version.form_id and status = 'published';
  update public.application_form_versions
  set status = 'published', published_at = now()
  where id = p_version_id
  returning * into v_version;
  return v_version;
end;
$$;

create or replace function public.get_application_form_for_listing(p_listing_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  v_listing public.listings%rowtype;
  v_version public.application_form_versions%rowtype;
  v_result jsonb;
begin
  select * into v_listing from public.listings l where l.id = p_listing_id;
  if v_listing.id is null then return null; end if;
  if not authz.can_manage_listing(p_listing_id)
     and not (v_listing.status = 'published' and v_listing.closed_at is null) then
    return null;
  end if;
  if v_listing.application_form_id is null then return null; end if;
  select * into v_version from public.application_form_versions v
  where v.form_id = v_listing.application_form_id and v.status = 'published'
  order by v.version desc limit 1;
  if v_version.id is null then return null; end if;

  select jsonb_build_object(
    'form_id', v_listing.application_form_id,
    'version_id', v_version.id,
    'version', v_version.version,
    'fields', coalesce(jsonb_agg(jsonb_build_object(
      'key', f.field_key,
      'label', f.label,
      'type', f.field_type,
      'required', f.required,
      'options', f.options,
      'order', f.sort_order
    ) order by f.sort_order, f.id), '[]'::jsonb)
  ) into v_result
  from public.application_form_fields f where f.version_id = v_version.id;
  return v_result;
end;
$$;

create or replace function authz.validate_application_answers(p_version_id uuid, p_answers jsonb)
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  v_field record;
  v_value jsonb;
  v_empty boolean;
begin
  if p_answers is null or jsonb_typeof(p_answers) <> 'object' then
    raise exception 'answers must be an object' using errcode = '22023';
  end if;
  if exists (
    select 1 from jsonb_object_keys(p_answers) k
    where not exists (
      select 1 from public.application_form_fields f
      where f.version_id = p_version_id and f.field_key = k
    )
  ) then raise exception 'answer contains an unknown field' using errcode = '22023'; end if;

  for v_field in select * from public.application_form_fields f where f.version_id = p_version_id order by sort_order, id loop
    v_value := p_answers -> v_field.field_key;
    v_empty := v_value is null or v_value = 'null'::jsonb
      or (jsonb_typeof(v_value) = 'string' and char_length(btrim(v_value #>> '{}')) = 0)
      or (jsonb_typeof(v_value) = 'array' and jsonb_array_length(v_value) = 0);
    if v_field.required and v_empty then
      raise exception 'required field missing: %', v_field.field_key using errcode = '23502';
    end if;
    if v_empty then continue; end if;

    if v_field.field_type in ('text', 'textarea') then
      if jsonb_typeof(v_value) <> 'string'
         or char_length(v_value #>> '{}') > (case when v_field.field_type = 'text' then 2000 else 10000 end) then
        raise exception 'invalid text answer: %', v_field.field_key using errcode = '22023';
      end if;
    elsif v_field.field_type = 'number' then
      if jsonb_typeof(v_value) <> 'number'
         or not ((v_value #>> '{}')::numeric between -1000000000000 and 1000000000000) then
        raise exception 'invalid number answer: %', v_field.field_key using errcode = '22023';
      end if;
    elsif v_field.field_type = 'date' then
      if jsonb_typeof(v_value) <> 'string' or v_value #>> '{}' !~ '^\d{4}-\d{2}-\d{2}$' then
        raise exception 'invalid date answer: %', v_field.field_key using errcode = '22023';
      end if;
      perform (v_value #>> '{}')::date;
    elsif v_field.field_type = 'select' then
      if jsonb_typeof(v_value) <> 'string'
         or not exists (select 1 from jsonb_array_elements_text(v_field.options) o where o = v_value #>> '{}') then
        raise exception 'invalid select answer: %', v_field.field_key using errcode = '22023';
      end if;
    elsif v_field.field_type = 'multiselect' then
      if jsonb_typeof(v_value) <> 'array' or jsonb_array_length(v_value) > 50
         or exists (
           select 1 from jsonb_array_elements(v_value) a
           where jsonb_typeof(a) <> 'string'
              or not exists (select 1 from jsonb_array_elements_text(v_field.options) o where o = a #>> '{}')
         )
         or (select count(distinct a #>> '{}') from jsonb_array_elements(v_value) a)
            <> jsonb_array_length(v_value) then
        raise exception 'invalid multiselect answer: %', v_field.field_key using errcode = '22023';
      end if;
    end if;
  end loop;
  return p_answers;
end;
$$;
revoke all on function authz.validate_application_answers(uuid, jsonb) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Applicant and landlord commands
-- ---------------------------------------------------------------------------

create or replace function public.submit_application(
  p_listing_id uuid,
  p_answers jsonb,
  p_client_submission_id uuid,
  p_form_version_id uuid default null
)
returns public.applications
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_listing public.listings%rowtype;
  v_version public.application_form_versions%rowtype;
  v_snapshot jsonb;
  v_application public.applications%rowtype;
  v_property uuid;
begin
  if auth.uid() is null then raise exception 'authentication_required' using errcode = '42501'; end if;
  if p_client_submission_id is null then raise exception 'client_submission_id_required' using errcode = '22023'; end if;

  -- Idempotent replay remains available even after the listing closes.
  select * into v_application from public.applications a
  where a.listing_id = p_listing_id and a.applicant_id = auth.uid();
  if v_application.id is not null then return v_application; end if;

  select * into v_listing from public.listings l where l.id = p_listing_id for share;
  if v_listing.id is null or v_listing.status <> 'published' or v_listing.closed_at is not null then
    raise exception 'listing_not_available' using errcode = '42501';
  end if;
  if authz.can_manage_listing(v_listing.id, auth.uid()) then
    raise exception 'landlord_cannot_apply_to_own_listing' using errcode = '42501';
  end if;
  if v_listing.application_form_id is null then
    raise exception 'application_form_not_available' using errcode = '23514';
  end if;

  if p_form_version_id is not null then
    select * into v_version from public.application_form_versions v
    where v.id = p_form_version_id and v.form_id = v_listing.application_form_id and v.status = 'published';
  else
    select * into v_version from public.application_form_versions v
    where v.form_id = v_listing.application_form_id and v.status = 'published'
    order by v.version desc limit 1;
  end if;
  if v_version.id is null then raise exception 'published_form_version_not_found' using errcode = '23514'; end if;

  perform authz.validate_application_answers(v_version.id, p_answers);
  select jsonb_build_object(
    'form_id', v_version.form_id,
    'version_id', v_version.id,
    'version', v_version.version,
    'fields', coalesce(jsonb_agg(jsonb_build_object(
      'key', f.field_key, 'label', f.label, 'type', f.field_type,
      'required', f.required, 'options', f.options, 'order', f.sort_order
    ) order by f.sort_order, f.id), '[]'::jsonb)
  ) into v_snapshot
  from public.application_form_fields f where f.version_id = v_version.id;

  begin
    insert into public.applications (
      listing_id, applicant_id, form_version_id, form_snapshot, answers, client_submission_id
    ) values (
      p_listing_id, auth.uid(), v_version.id, v_snapshot, p_answers, p_client_submission_id
    ) returning * into v_application;
  exception when unique_violation then
    select * into v_application from public.applications a
    where a.listing_id = p_listing_id and a.applicant_id = auth.uid();
    if v_application.id is not null then return v_application; end if;
    raise exception 'client_submission_id_reused_for_another_application' using errcode = '23505';
  end;

  insert into public.application_status_events (application_id, actor_id, from_status, to_status)
  values (v_application.id, auth.uid(), null, 'new');
  select u.property_id into v_property from public.units u where u.id = v_listing.unit_id;
  insert into public.audit_events (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (auth.uid(), 'application.submitted', 'application', v_application.id,
          v_property, v_listing.unit_id,
          jsonb_build_object('listing_id', p_listing_id, 'form_version', v_version.version));
  return v_application;
end;
$$;

create or replace function public.transition_application(
  p_application_id uuid,
  p_to_status text
)
returns public.applications
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_application public.applications%rowtype;
  v_old_status text;
  v_is_owner boolean;
  v_property uuid;
  v_unit uuid;
  v_disclosure_fields text[];
begin
  if auth.uid() is null then raise exception 'not authorized' using errcode = '42501'; end if;
  select * into v_application from public.applications a where a.id = p_application_id for update;
  if v_application.id is null then raise exception 'application not found' using errcode = '42501'; end if;
  v_is_owner := authz.can_manage_listing(v_application.listing_id, auth.uid());

  if p_to_status = 'withdrawn' then
    if v_application.applicant_id <> auth.uid() then raise exception 'not authorized' using errcode = '42501'; end if;
  else
    if not v_is_owner then raise exception 'not authorized' using errcode = '42501'; end if;
  end if;
  v_old_status := v_application.status;
  if p_to_status = v_old_status then return v_application; end if;
  if not authz.application_transition_allowed(v_old_status, p_to_status) then
    raise exception 'invalid_application_status_transition' using errcode = '23514';
  end if;

  update public.applications set status = p_to_status
  where id = p_application_id returning * into v_application;

  -- Terminal decisions end the disclosure purpose. Clear contact details in
  -- the same transaction; a rejected/withdrawn applicant must not remain
  -- readable merely because the UI no longer offers an edit action.
  if p_to_status in ('rejected', 'withdrawn') then
    select d.disclosed_fields into v_disclosure_fields
    from public.application_disclosures d
    where d.application_id = p_application_id and d.withdrawn_at is null
    for update;
    if found then
      update public.application_disclosures d set
        disclosed_fields = '{}', address_line1 = null, address_line2 = null,
        city = null, state = null, postal_code = null, country = null,
        phone = null, email = null, withdrawn_at = now()
      where d.application_id = p_application_id and d.withdrawn_at is null;
      insert into public.application_disclosure_events
        (application_id, actor_id, action, disclosed_fields)
      values (p_application_id, auth.uid(), 'withdrawn', coalesce(v_disclosure_fields, '{}'));
    end if;

    -- A rejected/withdrawn application must not leave an unused linked invite
    -- usable. Accepted invites and existing tenancies are not destroyed here.
    update public.invitations i set
      status = 'revoked', revoked_by = auth.uid(), revoked_at = now()
    where i.application_id = p_application_id and i.status = 'pending';
  end if;

  insert into public.application_status_events (application_id, actor_id, from_status, to_status)
  values (p_application_id, auth.uid(), v_old_status, p_to_status);

  select l.property_id, l.unit_id into v_property, v_unit
  from public.listings l where l.id = v_application.listing_id;
  insert into public.audit_events (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (auth.uid(), 'application.status_changed', 'application', p_application_id,
          v_property, v_unit, jsonb_build_object('from_status', v_old_status, 'to_status', p_to_status));
  return v_application;
end;
$$;

create or replace function public.send_application_message(
  p_application_id uuid,
  p_body text,
  p_client_message_id uuid
)
returns public.application_messages
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_application public.applications%rowtype;
  v_message public.application_messages%rowtype;
begin
  if auth.uid() is null or p_client_message_id is null then
    raise exception 'authentication_and_client_message_id_required' using errcode = '42501';
  end if;

  -- Retrying an already accepted message is idempotent even after closure.
  select * into v_message from public.application_messages m
  where m.sender_id = auth.uid() and m.client_message_id = p_client_message_id;
  if v_message.id is not null then
    if v_message.application_id <> p_application_id or v_message.body <> p_body then
      raise exception 'client_message_id_reused_with_different_content' using errcode = '23505';
    end if;
    return v_message;
  end if;

  select * into v_application from public.applications a where a.id = p_application_id for update;
  if v_application.id is null or not authz.can_read_application(p_application_id, auth.uid()) then
    raise exception 'application not found or access denied' using errcode = '42501';
  end if;
  if v_application.status in ('rejected', 'withdrawn') then
    raise exception 'application_closed_for_messages' using errcode = '23514';
  end if;
  if char_length(btrim(coalesce(p_body, ''))) not between 1 and 4000 then
    raise exception 'invalid message body' using errcode = '22023';
  end if;

  insert into public.application_messages (application_id, sender_id, client_message_id, body)
  values (p_application_id, auth.uid(), p_client_message_id, p_body)
  returning * into v_message;
  return v_message;
end;
$$;

create or replace function public.share_application_disclosure(
  p_application_id uuid,
  p_fields text[],
  p_address_line1 text default null,
  p_address_line2 text default null,
  p_city text default null,
  p_state text default null,
  p_postal_code text default null,
  p_country text default 'US',
  p_phone text default null,
  p_email text default null
)
returns public.application_disclosures
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_application public.applications%rowtype;
  v_disclosure public.application_disclosures%rowtype;
  v_fields text[];
  v_action text;
begin
  if auth.uid() is null then raise exception 'not authorized' using errcode = '42501'; end if;
  select * into v_application from public.applications a where a.id = p_application_id for update;
  if v_application.id is null or v_application.applicant_id <> auth.uid() then
    raise exception 'application not found or access denied' using errcode = '42501';
  end if;
  if v_application.status in ('rejected', 'withdrawn') then
    raise exception 'application_closed_for_disclosure' using errcode = '23514';
  end if;

  select array_agg(distinct f order by f) into v_fields
  from unnest(coalesce(p_fields, '{}'::text[])) f;
  if cardinality(coalesce(v_fields, '{}')) = 0
     or not (v_fields <@ array['address', 'phone', 'email']::text[]) then
    raise exception 'invalid disclosure fields' using errcode = '22023';
  end if;
  if 'address' = any(v_fields) and (
    char_length(btrim(coalesce(p_address_line1, ''))) = 0
    or char_length(btrim(coalesce(p_city, ''))) = 0
    or char_length(btrim(coalesce(p_state, ''))) = 0
    or char_length(btrim(coalesce(p_postal_code, ''))) = 0
    or coalesce(p_country, '') !~ '^[A-Za-z]{2}$'
  ) then raise exception 'complete address required for address disclosure' using errcode = '22023'; end if;
  if 'phone' = any(v_fields) and char_length(btrim(coalesce(p_phone, ''))) = 0 then
    raise exception 'phone required for phone disclosure' using errcode = '22023';
  end if;
  if 'email' = any(v_fields) and coalesce(p_email, '') !~* '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
    raise exception 'valid email required for email disclosure' using errcode = '22023';
  end if;

  select * into v_disclosure from public.application_disclosures d where d.application_id = p_application_id for update;
  v_action := case when v_disclosure.application_id is null or v_disclosure.withdrawn_at is not null
    then 'granted' else 'updated' end;

  insert into public.application_disclosures (
    application_id, applicant_id, disclosed_fields,
    address_line1, address_line2, city, state, postal_code, country, phone, email,
    disclosed_at, withdrawn_at
  ) values (
    p_application_id, auth.uid(), v_fields,
    case when 'address' = any(v_fields) then p_address_line1 end,
    case when 'address' = any(v_fields) then p_address_line2 end,
    case when 'address' = any(v_fields) then p_city end,
    case when 'address' = any(v_fields) then p_state end,
    case when 'address' = any(v_fields) then p_postal_code end,
    case when 'address' = any(v_fields) then upper(p_country)::char(2) end,
    case when 'phone' = any(v_fields) then p_phone end,
    case when 'email' = any(v_fields) then p_email end,
    now(), null
  )
  on conflict (application_id) do update set
    disclosed_fields = excluded.disclosed_fields,
    address_line1 = excluded.address_line1,
    address_line2 = excluded.address_line2,
    city = excluded.city,
    state = excluded.state,
    postal_code = excluded.postal_code,
    country = excluded.country,
    phone = excluded.phone,
    email = excluded.email,
    disclosed_at = excluded.disclosed_at,
    withdrawn_at = null
  returning * into v_disclosure;

  insert into public.application_disclosure_events (application_id, actor_id, action, disclosed_fields)
  values (p_application_id, auth.uid(), v_action, v_fields);
  insert into public.audit_events (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  select auth.uid(), 'application.disclosure_shared', 'application', p_application_id,
         l.property_id, l.unit_id, jsonb_build_object('fields', to_jsonb(v_fields))
  from public.listings l where l.id = v_application.listing_id;
  return v_disclosure;
end;
$$;

create or replace function public.withdraw_application_disclosure(p_application_id uuid)
returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_disclosure public.application_disclosures%rowtype;
begin
  if auth.uid() is null then raise exception 'not authorized' using errcode = '42501'; end if;
  select * into v_disclosure from public.application_disclosures d
  where d.application_id = p_application_id for update;
  if v_disclosure.application_id is null then return; end if;
  if v_disclosure.applicant_id <> auth.uid() then raise exception 'not authorized' using errcode = '42501'; end if;
  if v_disclosure.withdrawn_at is not null then return; end if;

  update public.application_disclosures set
    disclosed_fields = '{}', address_line1 = null, address_line2 = null,
    city = null, state = null, postal_code = null, country = null,
    phone = null, email = null, withdrawn_at = now()
  where application_id = p_application_id;
  insert into public.application_disclosure_events (application_id, actor_id, action, disclosed_fields)
  values (p_application_id, auth.uid(), 'withdrawn', coalesce(v_disclosure.disclosed_fields, '{}'));
end;
$$;

create or replace function public.upsert_application_review(
  p_application_id uuid,
  p_note text default '',
  p_rating integer default null
)
returns public.application_landlord_reviews
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_application public.applications%rowtype;
  v_review public.application_landlord_reviews%rowtype;
begin
  if auth.uid() is null then raise exception 'not authorized' using errcode = '42501'; end if;
  select * into v_application from public.applications a where a.id = p_application_id for update;
  if v_application.id is null or not authz.can_manage_application(p_application_id, auth.uid()) then
    raise exception 'application not found or access denied' using errcode = '42501';
  end if;
  if char_length(coalesce(p_note, '')) > 4000 or (p_rating is not null and p_rating not between 1 and 5) then
    raise exception 'invalid review' using errcode = '22023';
  end if;

  insert into public.application_landlord_reviews (application_id, landlord_id, note, rating)
  values (p_application_id, auth.uid(), coalesce(p_note, ''), p_rating)
  on conflict (application_id) do update set
    note = excluded.note, rating = excluded.rating, updated_at = now()
  returning * into v_review;
  return v_review;
end;
$$;

create or replace function public.create_invitation_for_application(
  p_application_id uuid,
  p_email text,
  p_role text default 'tenant',
  p_expires_in_seconds integer default 604800
)
returns table (
  id uuid,
  unit_id uuid,
  tenancy_id uuid,
  application_id uuid,
  listing_id uuid,
  email text,
  role text,
  status text,
  expires_at timestamptz,
  created_at timestamptz,
  token text
)
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare
  v_application public.applications%rowtype;
  v_listing public.listings%rowtype;
  v_invitation record;
begin
  if auth.uid() is null then raise exception 'not authorized' using errcode = '42501'; end if;
  select * into v_application from public.applications a where a.id = p_application_id for update;
  if v_application.id is null or not authz.can_manage_application(p_application_id, auth.uid()) then
    raise exception 'application not found or access denied' using errcode = '42501';
  end if;
  if v_application.status in ('rejected', 'withdrawn') then
    raise exception 'application_closed_for_invitation' using errcode = '23514';
  end if;
  if exists (
    select 1 from public.invitations i
    where i.application_id = p_application_id and i.status = 'accepted'
  ) then
    raise exception 'application_invitation_already_accepted' using errcode = '23514';
  end if;
  select * into v_listing from public.listings l where l.id = v_application.listing_id;

  -- The application row lock serializes repeated/concurrent clicks. A newly
  -- issued link supersedes earlier unused links for this application, so a
  -- retry cannot leave several valid acceptance tokens in circulation.
  update public.invitations i set
    status = 'revoked', revoked_by = auth.uid(), revoked_at = now()
  where i.application_id = p_application_id and i.status = 'pending';

  select * into v_invitation from public.create_unit_invitation(
    v_listing.unit_id, p_email, p_expires_in_seconds, null, p_role
  ) i;

  update public.invitations i set
    application_id = p_application_id,
    listing_id = v_application.listing_id
  where i.id = v_invitation.id;

  insert into public.audit_events (actor_id, action, entity_type, entity_id, property_id, unit_id, metadata)
  values (auth.uid(), 'application.invitation_created', 'application', p_application_id,
          v_listing.property_id, v_listing.unit_id,
          jsonb_build_object('invitation_id', v_invitation.id, 'listing_id', v_application.listing_id));

  return query select v_invitation.id, v_invitation.unit_id, v_invitation.tenancy_id,
    p_application_id, v_application.listing_id, v_invitation.email, v_invitation.role,
    v_invitation.status, v_invitation.expires_at, v_invitation.created_at, v_invitation.token;
end;
$$;

-- ---------------------------------------------------------------------------
-- Public read model, privacy-safe events and landlord metrics
-- ---------------------------------------------------------------------------

create or replace function authz.marketplace_listing_payload(p_listing_id uuid, p_detail boolean)
returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object(
    'id', l.id,
    'title', l.title,
    'description', l.description,
    'area_summary', nullif(concat_ws(', ',
      nullif(btrim(coalesce(p.city, '')), ''),
      nullif(btrim(coalesce(p.state, '')), '')
    ), ''),
    'rent_amount', l.rent_amount,
    'rent_currency', l.rent_currency,
    'rental_type', l.rental_type,
    'property_type', l.property_type,
    'bedrooms', l.bedrooms,
    'bathrooms', l.bathrooms,
    'square_feet', l.square_feet,
    'available_from', l.available_from,
    'highlights', l.highlights,
    'pets_allowed', l.pets_allowed,
    'published_version', l.published_version,
    'published_at', l.published_at,
    'last_published_at', l.last_published_at,
    'updated_at', l.updated_at,
    'cover_photo', (
      select jsonb_build_object(
        'photo_id', lp.id, 'caption', lp.caption_snapshot,
        'public_path', lp.public_storage_path,
        'width', up.width, 'height', up.height
      )
      from public.listing_photos lp
      join public.unit_photos up on up.id = lp.unit_photo_id
      where lp.listing_id = l.id and lp.is_cover
        and lp.public_storage_path is not null
      limit 1
    ),
    'photos', case when p_detail then coalesce((
      select jsonb_agg(jsonb_build_object(
        'photo_id', lp.id, 'caption', lp.caption_snapshot,
        'public_path', lp.public_storage_path,
        'sort_order', lp.sort_order, 'is_cover', lp.is_cover,
        'width', up.width, 'height', up.height
      ) order by lp.sort_order, lp.created_at, lp.id)
      from public.listing_photos lp
      join public.unit_photos up on up.id = lp.unit_photo_id
      where lp.listing_id = l.id and lp.public_storage_path is not null
    ), '[]'::jsonb) else '[]'::jsonb end
  )
  from public.listings l
  join public.properties p on p.id = l.property_id
  where l.id = p_listing_id
    and l.status = 'published'
    and l.closed_at is null
    and l.published_at is not null;
$$;
revoke all on function authz.marketplace_listing_payload(uuid, boolean) from public, anon, authenticated;

create or replace function public.search_marketplace(
  p_query text default null,
  p_city text default null,
  p_state text default null,
  p_min_rent numeric default null,
  p_max_rent numeric default null,
  p_bedrooms numeric default null,
  p_bathrooms numeric default null,
  p_property_type text default null,
  p_pets_only boolean default false,
  p_limit integer default 24,
  p_offset integer default 0
)
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  v_limit integer := greatest(1, least(coalesce(p_limit, 24), 50));
  v_offset integer := greatest(0, coalesce(p_offset, 0));
  v_query text := nullif(btrim(coalesce(p_query, '')), '');
  v_result jsonb;
begin
  if v_query is not null and char_length(v_query) > 120 then
    raise exception 'query too long' using errcode = '22023';
  end if;
  if (p_min_rent is not null and p_min_rent < 0)
     or (p_max_rent is not null and p_max_rent < 0)
     or (p_min_rent is not null and p_max_rent is not null and p_min_rent > p_max_rent) then
    raise exception 'invalid rent range' using errcode = '22023';
  end if;

  select coalesce(jsonb_agg(authz.marketplace_listing_payload(page.id, false)
    order by page.last_published_at desc nulls last, page.id), '[]'::jsonb)
  into v_result
  from (
    select l.id, l.last_published_at
    from public.listings l
    join public.properties p on p.id = l.property_id
    where l.status = 'published' and l.closed_at is null and l.published_at is not null
      and (v_query is null or position(lower(v_query) in lower(concat_ws(' ', l.title, l.description, l.area_summary))) > 0)
      and (nullif(btrim(coalesce(p_city, '')), '') is null or lower(p.city) = lower(btrim(p_city)))
      and (nullif(btrim(coalesce(p_state, '')), '') is null or lower(p.state) = lower(btrim(p_state)))
      and (p_min_rent is null or l.rent_amount >= p_min_rent)
      and (p_max_rent is null or l.rent_amount <= p_max_rent)
      and (p_bedrooms is null or l.bedrooms >= p_bedrooms)
      and (p_bathrooms is null or l.bathrooms >= p_bathrooms)
      and (p_property_type is null or l.property_type = p_property_type)
      and (not coalesce(p_pets_only, false) or l.pets_allowed)
    order by l.last_published_at desc nulls last, l.id
    limit v_limit offset v_offset
  ) page;

  return v_result;
end;
$$;

create or replace function public.get_marketplace_listing(p_listing_id uuid)
returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select authz.marketplace_listing_payload(p_listing_id, true);
$$;

create or replace function public.record_marketplace_event(
  p_listing_id uuid,
  p_event_type text,
  p_viewer_key uuid
)
returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if p_viewer_key is null or p_event_type not in ('impression', 'detail') then
    raise exception 'invalid marketplace event' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.listings l
    where l.id = p_listing_id and l.status = 'published'
      and l.closed_at is null and l.published_at is not null
  ) then return; end if;

  if p_event_type = 'impression' then
    insert into public.listing_analytics_events (listing_id, event_type, viewer_key, event_date)
    values (p_listing_id, p_event_type, p_viewer_key, (now() at time zone 'UTC')::date)
    on conflict (listing_id, viewer_key, event_date) where event_type = 'impression' do nothing;
  else
    insert into public.listing_analytics_events (listing_id, event_type, viewer_key, event_date)
    values (p_listing_id, p_event_type, p_viewer_key, (now() at time zone 'UTC')::date);
  end if;
end;
$$;

create or replace function public.get_listing_metrics(p_listing_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  v_result jsonb;
begin
  if auth.uid() is null or not authz.can_manage_listing(p_listing_id, auth.uid()) then
    raise exception 'listing not found or access denied' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'impressions', (select count(*) from public.listing_analytics_events e
      where e.listing_id = p_listing_id and e.event_type = 'impression'),
    'detail_views', (select count(*) from public.listing_analytics_events e
      where e.listing_id = p_listing_id and e.event_type = 'detail'),
    'applications', (select count(*) from public.applications a where a.listing_id = p_listing_id),
    'shortlisted', (select count(distinct s.application_id)
      from public.application_status_events s
      join public.applications a on a.id = s.application_id
      where a.listing_id = p_listing_id and s.to_status = 'shortlisted'),
    'invitations', (select count(distinct i.application_id) from public.invitations i
      where i.listing_id = p_listing_id and i.application_id is not null)
  ) into v_result;
  return v_result;
end;
$$;

-- Restrict every RPC explicitly: PostgreSQL functions otherwise inherit PUBLIC
-- EXECUTE. Public read/event endpoints are the only ones granted to anon.
revoke all on function public.create_listing(uuid, jsonb),
  public.save_listing(uuid, jsonb, integer),
  public.transition_listing(uuid, text),
  public.set_listing_photos(uuid, uuid[], uuid),
  public.create_application_form(uuid, text),
  public.set_listing_application_form(uuid, uuid),
  public.save_application_form_version(uuid, jsonb, uuid),
  public.publish_application_form_version(uuid),
  public.get_application_form_for_listing(uuid),
  public.submit_application(uuid, jsonb, uuid, uuid),
  public.transition_application(uuid, text),
  public.send_application_message(uuid, text, uuid),
  public.share_application_disclosure(uuid, text[], text, text, text, text, text, text, text, text),
  public.withdraw_application_disclosure(uuid),
  public.upsert_application_review(uuid, text, integer),
  public.create_invitation_for_application(uuid, text, text, integer),
  public.get_listing_metrics(uuid) from public, anon;
grant execute on function public.create_listing(uuid, jsonb),
  public.save_listing(uuid, jsonb, integer),
  public.transition_listing(uuid, text),
  public.set_listing_photos(uuid, uuid[], uuid),
  public.create_application_form(uuid, text),
  public.set_listing_application_form(uuid, uuid),
  public.save_application_form_version(uuid, jsonb, uuid),
  public.publish_application_form_version(uuid),
  public.get_application_form_for_listing(uuid),
  public.submit_application(uuid, jsonb, uuid, uuid),
  public.transition_application(uuid, text),
  public.send_application_message(uuid, text, uuid),
  public.share_application_disclosure(uuid, text[], text, text, text, text, text, text, text, text),
  public.withdraw_application_disclosure(uuid),
  public.upsert_application_review(uuid, text, integer),
  public.create_invitation_for_application(uuid, text, text, integer),
  public.get_listing_metrics(uuid) to authenticated;

-- Published form fields are intentionally public before sign-in; answers are
-- never returned by this function. Only submission requires an applicant.
grant execute on function public.get_application_form_for_listing(uuid) to anon;

revoke all on function public.search_marketplace(text, text, text, numeric, numeric, numeric, numeric, text, boolean, integer, integer),
  public.get_marketplace_listing(uuid),
  public.record_marketplace_event(uuid, text, uuid) from public, authenticated;
grant execute on function public.search_marketplace(text, text, text, numeric, numeric, numeric, numeric, text, boolean, integer, integer),
  public.get_marketplace_listing(uuid),
  public.record_marketplace_event(uuid, text, uuid) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- RLS and minimum table grants. Writes are RPC-only; private tables are never
-- directly readable by anon. Authenticated reads are further narrowed by RLS.
-- ---------------------------------------------------------------------------

alter table public.listings enable row level security;
alter table public.listing_photos enable row level security;
alter table public.listing_status_events enable row level security;
alter table public.listing_analytics_events enable row level security;
alter table public.application_forms enable row level security;
alter table public.application_form_versions enable row level security;
alter table public.application_form_fields enable row level security;
alter table public.applications enable row level security;
alter table public.application_status_events enable row level security;
alter table public.application_messages enable row level security;
alter table public.application_disclosures enable row level security;
alter table public.application_disclosure_events enable row level security;
alter table public.application_landlord_reviews enable row level security;

revoke all on public.listings, public.listing_photos, public.listing_status_events,
  public.listing_analytics_events, public.application_forms,
  public.application_form_versions, public.application_form_fields,
  public.applications, public.application_status_events, public.application_messages,
  public.application_disclosures, public.application_disclosure_events,
  public.application_landlord_reviews from public, anon, authenticated;

grant select on public.listings, public.listing_photos, public.listing_status_events,
  public.application_forms, public.application_form_versions, public.application_form_fields,
  public.applications, public.application_status_events, public.application_messages,
  public.application_disclosures, public.application_disclosure_events,
  public.application_landlord_reviews to authenticated;

-- The two new invitation columns contain only relationship IDs, never tokens.
grant select (application_id, listing_id) on public.invitations to authenticated;

drop policy if exists "listings owner select" on public.listings;
create policy "listings owner select" on public.listings for select to authenticated
using (authz.can_manage_listing(id));
drop policy if exists "listing photos owner select" on public.listing_photos;
create policy "listing photos owner select" on public.listing_photos for select to authenticated
using (authz.can_manage_listing(listing_id));
drop policy if exists "listing status owner select" on public.listing_status_events;
create policy "listing status owner select" on public.listing_status_events for select to authenticated
using (authz.can_manage_listing(listing_id));

drop policy if exists "application forms owner select" on public.application_forms;
create policy "application forms owner select" on public.application_forms for select to authenticated
using (authz.can_manage_form(id));
drop policy if exists "application form versions owner select" on public.application_form_versions;
create policy "application form versions owner select" on public.application_form_versions for select to authenticated
using (authz.can_manage_form(form_id));
drop policy if exists "application form fields owner select" on public.application_form_fields;
create policy "application form fields owner select" on public.application_form_fields for select to authenticated
using (exists (
  select 1 from public.application_form_versions v
  where v.id = version_id and authz.can_manage_form(v.form_id)
));

drop policy if exists "applications applicant or landlord select" on public.applications;
create policy "applications applicant or landlord select" on public.applications for select to authenticated
using (applicant_id = auth.uid() or authz.can_manage_listing(listing_id));
drop policy if exists "application status participants select" on public.application_status_events;
create policy "application status participants select" on public.application_status_events for select to authenticated
using (authz.can_read_application(application_id));
drop policy if exists "application messages participants select" on public.application_messages;
create policy "application messages participants select" on public.application_messages for select to authenticated
using (authz.can_read_application(application_id));

drop policy if exists "application disclosures applicant or active landlord select" on public.application_disclosures;
create policy "application disclosures applicant or active landlord select" on public.application_disclosures for select to authenticated
using (
  applicant_id = auth.uid()
  or (withdrawn_at is null and authz.can_manage_application(application_id))
);
drop policy if exists "application disclosure events participants select" on public.application_disclosure_events;
create policy "application disclosure events participants select" on public.application_disclosure_events for select to authenticated
using (authz.can_read_application(application_id));
drop policy if exists "application private review landlord select" on public.application_landlord_reviews;
create policy "application private review landlord select" on public.application_landlord_reviews for select to authenticated
using (authz.can_manage_application(application_id));

-- Defense in depth: direct writes are absent from the grant list above. Revoke
-- the new invitation columns from anon explicitly (the table was already
-- inaccessible to anon) and leave all existing token column grants unchanged.
revoke all on public.listing_analytics_events from anon, authenticated;

-- ---------------------------------------------------------------------------
-- Marketing image access. The bucket is private even for anonymous browsing:
-- every download rechecks the current listing status, so pausing/closing is
-- immediate without waiting for physical object deletion. Clients fetch via
-- the Storage authenticated endpoint with the public anon key and optional
-- user JWT; no original home-photos path is exposed by marketplace DTOs.
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('market-photos', 'market-photos', false, 10485760,
        array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update set
  public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

create or replace function authz.market_photo_path_visible(path text)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select array_length(storage.foldername(path), 1) = 1
    and (storage.foldername(path))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    and exists (
      select 1
      from public.listing_photos lp
      join public.listings l on l.id = lp.listing_id
      where lp.public_storage_path = path
        and lp.listing_id = ((storage.foldername(path))[1])::uuid
        and l.status = 'published' and l.closed_at is null
        and l.published_at is not null
    );
$$;
-- The schema is otherwise private; this only permits resolving this one helper
-- (EXECUTE is still required and granted solely for the marketing-path check).
grant usage on schema authz to anon;
revoke all on function authz.market_photo_path_visible(text) from public;
grant execute on function authz.market_photo_path_visible(text) to anon, authenticated;

drop policy if exists "market photos public published select" on storage.objects;
create policy "market photos public published select" on storage.objects
for select to anon, authenticated
using (bucket_id = 'market-photos' and authz.market_photo_path_visible(name));

drop policy if exists "market photos owner insert" on storage.objects;
create policy "market photos owner insert" on storage.objects for insert to authenticated
with check (
  bucket_id = 'market-photos'
  and (storage.foldername(name))[1] ~* '^[0-9a-f-]{36}$'
  and authz.can_manage_listing(((storage.foldername(name))[1])::uuid)
);
drop policy if exists "market photos owner update" on storage.objects;
create policy "market photos owner update" on storage.objects for update to authenticated
using (
  bucket_id = 'market-photos'
  and (storage.foldername(name))[1] ~* '^[0-9a-f-]{36}$'
  and authz.can_manage_listing(((storage.foldername(name))[1])::uuid)
)
with check (
  bucket_id = 'market-photos'
  and (storage.foldername(name))[1] ~* '^[0-9a-f-]{36}$'
  and authz.can_manage_listing(((storage.foldername(name))[1])::uuid)
);
drop policy if exists "market photos owner delete" on storage.objects;
create policy "market photos owner delete" on storage.objects for delete to authenticated
using (
  bucket_id = 'market-photos'
  and (storage.foldername(name))[1] ~* '^[0-9a-f-]{36}$'
  and authz.can_manage_listing(((storage.foldername(name))[1])::uuid)
);

create or replace function public.register_listing_photo_public_path(
  p_listing_photo_id uuid,
  p_public_storage_path text
) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare lp public.listing_photos%rowtype;
begin
  if auth.uid() is null then raise exception 'not authorized' using errcode='42501'; end if;
  select * into lp from public.listing_photos where id=p_listing_photo_id for update;
  if lp.id is null or not authz.can_manage_listing(lp.listing_id, auth.uid()) then
    raise exception 'listing photo not found' using errcode='P0002';
  end if;
  if p_public_storage_path !~ ('^' || lp.listing_id::text || '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp)$') then
    raise exception 'invalid marketing photo path' using errcode='23514';
  end if;
  update public.listing_photos set public_storage_path=p_public_storage_path where id=lp.id;
  return jsonb_build_object('id',lp.id,'public_path',p_public_storage_path);
end;
$$;
revoke all on function public.register_listing_photo_public_path(uuid,text) from public, anon;
grant execute on function public.register_listing_photo_public_path(uuid,text) to authenticated;
