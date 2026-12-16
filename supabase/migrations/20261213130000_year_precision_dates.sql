-- Optional year precision for owner-managed dates.
-- A year-only value must never be fabricated as January 1 or December 31 in
-- the legacy DATE columns. Exact dates keep populating those columns, and the
-- corresponding year column is populated for both exact and year-only input.

alter table public.property_private_details
  add column if not exists insurance_renews_year integer;

alter table public.property_assets
  add column if not exists installed_year integer,
  add column if not exists purchased_year integer,
  add column if not exists warranty_starts_year integer,
  add column if not exists warranty_ends_year integer;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'property_private_insurance_renews_year_check'
      and conrelid = 'public.property_private_details'::regclass
  ) then
    alter table public.property_private_details
      add constraint property_private_insurance_renews_year_check
      check (insurance_renews_year is null or insurance_renews_year between 1800 and 2200) not valid;
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'property_assets_year_precision_check'
      and conrelid = 'public.property_assets'::regclass
  ) then
    alter table public.property_assets
      add constraint property_assets_year_precision_check check (
        (installed_year is null or installed_year between 1800 and 2200)
        and (purchased_year is null or purchased_year between 1800 and 2200)
        and (warranty_starts_year is null or warranty_starts_year between 1800 and 2200)
        and (warranty_ends_year is null or warranty_ends_year between 1800 and 2200)
      ) not valid;
  end if;
end
$$;

notify pgrst, 'reload schema';
