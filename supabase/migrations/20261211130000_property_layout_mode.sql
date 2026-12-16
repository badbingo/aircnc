-- R3: explicit information architecture for whole-home vs multi-unit properties.
-- Nullable for backwards compatibility with properties created before this change.
-- This does not delete or merge any underlying units.

alter table public.properties
  add column if not exists layout_mode text;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'properties_layout_mode_check'
      and conrelid = 'public.properties'::regclass
  ) then
    alter table public.properties
      add constraint properties_layout_mode_check
      check (layout_mode is null or layout_mode in ('whole_home', 'multi_unit'))
      not valid;
  end if;
end
$$;

comment on column public.properties.layout_mode is
  'whole_home hides unit-management IA; multi_unit preserves it. NULL uses conservative app-side legacy inference.';
