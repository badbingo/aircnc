-- Whole-home physical facts belong to the property itself. Multi-unit records
-- continue to use Unit rows; these columns stay NULL there and are never
-- backfilled into synthetic Units.

alter table public.properties
  add column if not exists bedrooms numeric(3,1),
  add column if not exists bathrooms numeric(3,1),
  add column if not exists square_feet integer;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.properties'::regclass
      and conname = 'properties_layout_facts_valid'
  ) then
    alter table public.properties
      add constraint properties_layout_facts_valid check (
        (bedrooms is null or (bedrooms >= 0 and bedrooms <= 50))
        and (bathrooms is null or (bathrooms >= 0 and bathrooms <= 50))
        and (square_feet is null or (square_feet > 0 and square_feet <= 1000000))
      );
  end if;
end $$;
