-- R8: optional rental intention and a compact private asset ledger.
-- Rental intention is deliberately separate from layout_mode and usage_mode.
-- All new private columns remain behind the existing owner-only RLS; no grants
-- are added for anon, tenants, public listings or rental API views.

alter table public.properties
  add column if not exists rental_intent text;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'properties_rental_intent_check'
      and conrelid = 'public.properties'::regclass
  ) then
    alter table public.properties
      add constraint properties_rental_intent_check
      check (rental_intent is null or rental_intent in (
        'undecided', 'whole_home', 'multi_unit', 'not_renting'
      )) not valid;
  end if;
end
$$;

comment on column public.properties.rental_intent is
  'Current leasing intention only. Does not infer owner occupancy, alter layout_mode, units, tenancies or listings. NULL is a legacy/unset value.';

alter table public.property_private_details
  add column if not exists ownership_type text,
  add column if not exists ownership_entity text not null default '',
  add column if not exists parcel_apn text not null default '',
  add column if not exists insurance_provider text not null default '',
  add column if not exists insurance_policy_number text not null default '',
  add column if not exists insurance_coverage_amount numeric(14,2),
  add column if not exists insurance_renews_on date,
  add column if not exists annual_property_tax numeric(14,2),
  add column if not exists hoa_name text not null default '',
  add column if not exists hoa_amount numeric(14,2),
  add column if not exists hoa_frequency text,
  add column if not exists mortgage_lender text not null default '',
  add column if not exists mortgage_monthly_amount numeric(14,2);

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'property_private_ownership_type_check'
      and conrelid = 'public.property_private_details'::regclass
  ) then
    alter table public.property_private_details
      add constraint property_private_ownership_type_check
      check (ownership_type is null or ownership_type in (
        'individual', 'joint', 'trust', 'llc', 'other'
      )) not valid;
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'property_private_hoa_frequency_check'
      and conrelid = 'public.property_private_details'::regclass
  ) then
    alter table public.property_private_details
      add constraint property_private_hoa_frequency_check
      check (hoa_frequency is null or hoa_frequency in (
        'monthly', 'quarterly', 'annually'
      )) not valid;
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'property_private_ledger_text_length_check'
      and conrelid = 'public.property_private_details'::regclass
  ) then
    alter table public.property_private_details
      add constraint property_private_ledger_text_length_check check (
        char_length(ownership_entity) <= 200
        and char_length(parcel_apn) <= 80
        and char_length(insurance_provider) <= 160
        and char_length(insurance_policy_number) <= 120
        and char_length(hoa_name) <= 160
        and char_length(mortgage_lender) <= 160
      ) not valid;
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'property_private_ledger_amount_check'
      and conrelid = 'public.property_private_details'::regclass
  ) then
    alter table public.property_private_details
      add constraint property_private_ledger_amount_check check (
        (insurance_coverage_amount is null or (
          insurance_coverage_amount >= 0 and insurance_coverage_amount < 1000000000000
        ))
        and (annual_property_tax is null or (
          annual_property_tax >= 0 and annual_property_tax < 1000000000000
        ))
        and (hoa_amount is null or (
          hoa_amount >= 0 and hoa_amount < 1000000000000
        ))
        and (mortgage_monthly_amount is null or (
          mortgage_monthly_amount >= 0 and mortgage_monthly_amount < 1000000000000
        ))
      ) not valid;
  end if;

  -- Existing blank historical rows remain readable/deletable, but every new
  -- row and every subsequent update must contain at least one meaningful value.
  if not exists (
    select 1 from pg_constraint
    where conname = 'property_private_has_content_check'
      and conrelid = 'public.property_private_details'::regclass
  ) then
    alter table public.property_private_details
      add constraint property_private_has_content_check check (
        year_built is not null
        or renovated_year is not null
        or purchased_on is not null
        or purchase_year is not null
        or purchase_price is not null
        or lot_square_feet is not null
        or ownership_type is not null
        or insurance_coverage_amount is not null
        or insurance_renews_on is not null
        or annual_property_tax is not null
        or hoa_amount is not null
        or mortgage_monthly_amount is not null
        or nullif(btrim(insurance_note), '') is not null
        or nullif(btrim(tax_note), '') is not null
        or nullif(btrim(private_note), '') is not null
        or nullif(btrim(ownership_entity), '') is not null
        or nullif(btrim(parcel_apn), '') is not null
        or nullif(btrim(insurance_provider), '') is not null
        or nullif(btrim(insurance_policy_number), '') is not null
        or nullif(btrim(hoa_name), '') is not null
        or nullif(btrim(mortgage_lender), '') is not null
      ) not valid;
  end if;
end
$$;

comment on column public.property_private_details.insurance_policy_number is
  'Owner-managed summary only; never included in tenant or public responses.';
comment on column public.property_private_details.parcel_apn is
  'Assessor parcel identifier, not a government ID or bank account.';
