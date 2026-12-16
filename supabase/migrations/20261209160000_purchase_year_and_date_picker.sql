-- Purchase year is intentionally separate from the optional exact date.
-- Existing exact dates are backfilled once; no purchase records are deleted.

alter table public.property_private_details
  add column if not exists purchase_year integer;

update public.property_private_details
set purchase_year = extract(year from purchased_on)::integer
where purchase_year is null and purchased_on is not null;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'property_private_purchase_year'
      and conrelid = 'public.property_private_details'::regclass
  ) then
    alter table public.property_private_details
      add constraint property_private_purchase_year
      check (purchase_year is null or purchase_year between 1800 and 2200);
  end if;
end $$;
