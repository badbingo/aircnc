-- R2: owner-only household service contacts. These are descriptive service
-- rhythms, not maintenance plans, due dates, reminders or tenant-facing data.

create table if not exists public.household_service_providers (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id) on delete cascade,
  unit_id uuid null,
  display_name text not null,
  category text not null default 'other',
  contact_name text,
  contact_phone text,
  contact_email text,
  weekdays integer[] not null default '{}'::integer[],
  monthly_count integer null,
  service_details text not null default '',
  notes text not null default '',
  archived_at timestamptz null,
  created_by uuid not null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint household_service_providers_name_valid check (
    char_length(btrim(display_name)) between 1 and 160
  ),
  constraint household_service_providers_category_valid check (
    char_length(btrim(category)) between 1 and 60
  ),
  constraint household_service_providers_contact_length check (
    (contact_name is null or char_length(contact_name) <= 120)
    and (contact_phone is null or char_length(contact_phone) <= 40)
    and (contact_email is null or char_length(contact_email) <= 254)
  ),
  constraint household_service_providers_details_length check (
    char_length(service_details) <= 4000
    and char_length(notes) <= 4000
  ),
  constraint household_service_providers_weekdays_valid check (
    cardinality(weekdays) <= 7
    and weekdays <@ array[1, 2, 3, 4, 5, 6, 7]::integer[]
    and array_position(weekdays, null) is null
  ),
  constraint household_service_providers_monthly_count_valid check (
    monthly_count is null or monthly_count between 1 and 31
  ),
  constraint household_service_providers_frequency_required check (
    cardinality(weekdays) > 0 or monthly_count is not null
  ),
  constraint household_service_providers_unit_property_fk
    foreign key (unit_id, property_id)
    references public.units(id, property_id)
    on delete set null (unit_id)
);

comment on column public.household_service_providers.weekdays is
  'Descriptive ISO weekdays: 1=Monday through 7=Sunday; not a generated schedule.';
comment on column public.household_service_providers.monthly_count is
  'Descriptive monthly service count (1-31), not a next-due date or recurrence rule.';

create index if not exists household_service_providers_property_idx
  on public.household_service_providers(property_id, archived_at, display_name);
create index if not exists household_service_providers_unit_idx
  on public.household_service_providers(unit_id, archived_at);

drop trigger if exists set_household_service_providers_updated_at
  on public.household_service_providers;
create trigger set_household_service_providers_updated_at
before update on public.household_service_providers
for each row execute function public.set_updated_at();

alter table public.household_service_providers enable row level security;

revoke all on public.household_service_providers from public, anon, authenticated;
grant select, insert, update on public.household_service_providers to authenticated;

drop policy if exists "household service providers owner select"
  on public.household_service_providers;
create policy "household service providers owner select"
on public.household_service_providers for select to authenticated
using (authz.is_property_owner(property_id));

drop policy if exists "household service providers owner insert"
  on public.household_service_providers;
create policy "household service providers owner insert"
on public.household_service_providers for insert to authenticated
with check (authz.is_property_owner(property_id));

drop policy if exists "household service providers owner update"
  on public.household_service_providers;
create policy "household service providers owner update"
on public.household_service_providers for update to authenticated
using (authz.is_property_owner(property_id))
with check (authz.is_property_owner(property_id));
