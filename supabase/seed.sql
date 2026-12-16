-- LOCAL DEVELOPMENT ONLY.
--
-- Deterministic synthetic fixtures for `supabase db reset` on a local stack.
-- Do not apply this file to a shared, staging or production project: it creates
-- known-password users and fixed property IDs. All names and records are fake.
--
-- Accounts (password is intentionally public for local UI automation):
--   aircnc-web-preview@example.invalid / AircncDev2026!
--   aircnc-tenant-a@example.invalid     / AircncDev2026!
--   aircnc-tenant-b@example.invalid     / AircncDev2026!

begin;

insert into auth.users (
  id, instance_id, aud, role, email, encrypted_password,
  email_confirmed_at, confirmation_token, recovery_token,
  email_change_token_new, email_change,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) values
  (
    '00000000-0000-0000-0000-000000000401',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated',
    'aircnc-web-preview@example.invalid',
    extensions.crypt('AircncDev2026!', extensions.gen_salt('bf')),
    now(), '', '', '', '',
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{"email_verified":true}'::jsonb, now(), now()
  ),
  (
    '00000000-0000-0000-0000-000000000402',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated',
    'aircnc-tenant-a@example.invalid',
    extensions.crypt('AircncDev2026!', extensions.gen_salt('bf')),
    now(), '', '', '', '',
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{"email_verified":true}'::jsonb, now(), now()
  ),
  (
    '00000000-0000-0000-0000-000000000403',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated',
    'aircnc-tenant-b@example.invalid',
    extensions.crypt('AircncDev2026!', extensions.gen_salt('bf')),
    now(), '', '', '', '',
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{"email_verified":true}'::jsonb, now(), now()
  )
on conflict (id) do update set
  email = excluded.email,
  encrypted_password = excluded.encrypted_password,
  email_confirmed_at = coalesce(auth.users.email_confirmed_at, excluded.email_confirmed_at),
  updated_at = now();

insert into auth.identities (
  id, provider_id, user_id, identity_data, provider,
  last_sign_in_at, created_at, updated_at
)
select
  gen_random_uuid(),
  u.id::text,
  u.id,
  jsonb_build_object(
    'sub', u.id::text,
    'email', u.email,
    'email_verified', true
  ),
  'email',
  now(), now(), now()
from auth.users u
where u.id in (
  '00000000-0000-0000-0000-000000000401',
  '00000000-0000-0000-0000-000000000402',
  '00000000-0000-0000-0000-000000000403'
)
on conflict (provider_id, provider) do update set
  identity_data = excluded.identity_data,
  updated_at = now();

insert into public.profiles (id, display_name, preferred_language)
values
  ('00000000-0000-0000-0000-000000000401', 'Local Landlord', 'zh-Hans'),
  ('00000000-0000-0000-0000-000000000402', 'Tenant A', 'en'),
  ('00000000-0000-0000-0000-000000000403', 'Tenant B', 'en')
on conflict (id) do update set
  display_name = excluded.display_name,
  preferred_language = excluded.preferred_language;

insert into public.properties (
  id, owner_id, name, city, state, country,
  property_type, layout_mode, rental_intent
) values
  (
    '10000000-0000-0000-0000-000000000101',
    '00000000-0000-0000-0000-000000000401',
    'Dev Whole Home', 'Example City', 'TS', 'US',
    'single_family', 'whole_home', 'not_renting'
  ),
  (
    '10000000-0000-0000-0000-000000000202',
    '00000000-0000-0000-0000-000000000401',
    'Dev Multi Unit', 'Example City', 'TS', 'US',
    'multi_family', 'multi_unit', 'multi_unit'
  )
on conflict (id) do update set
  owner_id = excluded.owner_id,
  name = excluded.name,
  city = excluded.city,
  state = excluded.state,
  country = excluded.country,
  property_type = excluded.property_type,
  layout_mode = excluded.layout_mode,
  rental_intent = excluded.rental_intent;

insert into public.units (
  id, property_id, name, bedrooms, bathrooms,
  square_feet, status, usage_mode
) values
  (
    '20000000-0000-0000-0000-000000000201',
    '10000000-0000-0000-0000-000000000202',
    'Unit A', 1, 1, 650, 'occupied', 'rental_ready'
  ),
  (
    '20000000-0000-0000-0000-000000000202',
    '10000000-0000-0000-0000-000000000202',
    'Unit B', 2, 1, 850, 'occupied', 'rental_ready'
  )
on conflict (id) do update set
  property_id = excluded.property_id,
  name = excluded.name,
  bedrooms = excluded.bedrooms,
  bathrooms = excluded.bathrooms,
  square_feet = excluded.square_feet,
  status = excluded.status,
  usage_mode = excluded.usage_mode;

insert into public.property_assets (
  id, property_id, unit_id, category, brand, model,
  notes, created_by
) values
  (
    '30000000-0000-0000-0000-000000000301',
    '10000000-0000-0000-0000-000000000202', null,
    'hvac', 'Example Appliance', 'DEV-COMMON-HVAC',
    'Synthetic local common-area asset.',
    '00000000-0000-0000-0000-000000000401'
  ),
  (
    '30000000-0000-0000-0000-000000000302',
    '10000000-0000-0000-0000-000000000202',
    '20000000-0000-0000-0000-000000000201',
    'appliance', 'Example Appliance', 'DEV-A-FRIDGE',
    'Synthetic local Unit A asset.',
    '00000000-0000-0000-0000-000000000401'
  ),
  (
    '30000000-0000-0000-0000-000000000303',
    '10000000-0000-0000-0000-000000000202',
    '20000000-0000-0000-0000-000000000202',
    'appliance', 'Example Appliance', 'DEV-B-FRIDGE',
    'Synthetic local Unit B asset.',
    '00000000-0000-0000-0000-000000000401'
  )
on conflict (id) do update set
  property_id = excluded.property_id,
  unit_id = excluded.unit_id,
  category = excluded.category,
  brand = excluded.brand,
  model = excluded.model,
  notes = excluded.notes;

insert into public.tenancies (
  id, property_id, unit_id, status, starts_on
) values
  (
    '40000000-0000-0000-0000-000000000201',
    '10000000-0000-0000-0000-000000000202',
    '20000000-0000-0000-0000-000000000201',
    'active', current_date - 90
  ),
  (
    '40000000-0000-0000-0000-000000000202',
    '10000000-0000-0000-0000-000000000202',
    '20000000-0000-0000-0000-000000000202',
    'active', current_date - 60
  )
on conflict (id) do update set
  property_id = excluded.property_id,
  unit_id = excluded.unit_id,
  status = excluded.status,
  starts_on = excluded.starts_on;

insert into public.tenant_members (
  tenancy_id, user_id, role, status, joined_at
) values
  (
    '40000000-0000-0000-0000-000000000201',
    '00000000-0000-0000-0000-000000000402',
    'tenant', 'active', current_date - 90
  ),
  (
    '40000000-0000-0000-0000-000000000202',
    '00000000-0000-0000-0000-000000000403',
    'tenant', 'active', current_date - 60
  )
on conflict (tenancy_id, user_id) where status in ('invited', 'active')
do update set
  role = excluded.role,
  status = excluded.status,
  joined_at = excluded.joined_at;

commit;
