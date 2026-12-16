-- Defence in depth for photo ownership. The trigger validates new writes;
-- this foreign key also protects the relationship for every database client.
-- Never guess a corrective property_id for historical mismatches: stop and
-- report them so ownership can be audited before any data repair.

do $$
declare
  invalid_count integer;
begin
  select count(*)
    into invalid_count
  from public.unit_photos p
  left join public.units u on u.id = p.unit_id
  where u.id is null or u.property_id <> p.property_id;

  if invalid_count > 0 then
    raise exception
      'unit_photos contains % row(s) whose property_id does not match their unit; audit before adding the scope foreign key',
      invalid_count
      using errcode = '23514';
  end if;
end;
$$;

-- Drop the dependent foreign key before replacing its referenced unique key.
-- Some environments already received an earlier manual version of this FK.
alter table public.unit_photos
  drop constraint if exists unit_photos_unit_property_fk;

alter table public.units
  drop constraint if exists units_id_property_id_key;

alter table public.units
  add constraint units_id_property_id_key unique (id, property_id);

alter table public.unit_photos
  add constraint unit_photos_unit_property_fk
  foreign key (unit_id, property_id)
  references public.units (id, property_id)
  on delete cascade;
