-- Recurring owner maintenance plans and immutable completion history.
-- This is separate from tenant maintenance_requests: a plan is preventive
-- upkeep; a request reports a current problem. No cron/remote push is deployed.

create table if not exists public.maintenance_plans (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id) on delete cascade,
  unit_id uuid not null references public.units(id) on delete cascade,
  asset_id uuid references public.property_assets(id) on delete set null,
  title text not null,
  description text not null default '',
  category text not null default 'other',
  interval_value integer not null default 6,
  interval_unit text not null default 'month',
  last_completed_on date,
  next_due_on date not null,
  remind_days_before integer not null default 14,
  is_active boolean not null default true,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint maintenance_plans_title_length check (char_length(title) between 1 and 160),
  constraint maintenance_plans_description_length check (char_length(description) <= 4000),
  constraint maintenance_plans_interval_valid check (interval_value between 1 and 120),
  constraint maintenance_plans_interval_unit check (interval_unit in ('day','week','month','year')),
  constraint maintenance_plans_remind_valid check (remind_days_before between 0 and 365),
  constraint maintenance_plans_category_valid check (category in (
    'paint', 'roof', 'water_heater', 'hvac', 'smoke_detector', 'plumbing',
    'electrical', 'appliance', 'pest', 'landscaping', 'other'
  ))
);
create index if not exists maintenance_plans_due_idx
  on public.maintenance_plans(unit_id, is_active, next_due_on);
create index if not exists maintenance_plans_property_idx
  on public.maintenance_plans(property_id, is_active);

create table if not exists public.maintenance_plan_completions (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.maintenance_plans(id) on delete cascade,
  property_id uuid not null references public.properties(id) on delete cascade,
  unit_id uuid not null references public.units(id) on delete cascade,
  completed_on date not null default current_date,
  note text not null default '',
  linked_request_id uuid references public.maintenance_requests(id) on delete set null,
  completed_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  constraint maintenance_completions_note_length check (char_length(note) <= 4000),
  constraint maintenance_completions_unique_day unique (plan_id, completed_on)
);
create index if not exists maintenance_completions_plan_idx
  on public.maintenance_plan_completions(plan_id, completed_on desc);

create or replace function public.maintenance_next_due(
  from_date date,
  interval_value integer,
  interval_unit text
) returns date
language plpgsql immutable set search_path = public as $$
declare
  target date;
  day integer;
  last_day integer;
begin
  if from_date is null or interval_value is null or interval_value < 1 then
    raise exception 'invalid maintenance recurrence' using errcode = '22023';
  end if;
  case interval_unit
    when 'day' then return from_date + interval_value;
    when 'week' then return from_date + (interval_value * 7);
    when 'month' then
      target := from_date + (interval_value || ' month')::interval;
      -- Postgres clamps Jan 31 + 1 month to Feb 28. Preserve the intended
      -- last-day-of-month semantics for subsequent recurrence calculations.
      day := extract(day from from_date);
      last_day := extract(day from (date_trunc('month', target::date) + interval '1 month - 1 day')::date);
      if day > last_day then
        target := (date_trunc('month', target::date) + interval '1 month - 1 day')::date;
      end if;
      return target::date;
    when 'year' then
      target := from_date + (interval_value || ' year')::interval;
      if extract(month from from_date) = 2 and extract(day from from_date) = 29
         and extract(month from target) = 2 and extract(day from target) = 28 then
        target := make_date(extract(year from target)::int, 2, 28);
      end if;
      return target::date;
    else raise exception 'invalid maintenance interval unit' using errcode = '22023';
  end case;
end;
$$;
revoke all on function public.maintenance_next_due(date,integer,text) from public, anon;
grant execute on function public.maintenance_next_due(date,integer,text) to authenticated;

create or replace function public.validate_maintenance_plan_scope()
returns trigger language plpgsql security definer set search_path = public as $$
declare actual_property uuid;
begin
  select u.property_id into actual_property from public.units u where u.id = new.unit_id;
  if actual_property is null or actual_property <> new.property_id then
    raise exception 'maintenance plan property/unit mismatch' using errcode = '23514';
  end if;
  if new.asset_id is not null and not exists (
    select 1 from public.property_assets a
    where a.id = new.asset_id and a.unit_id = new.unit_id and a.property_id = new.property_id
  ) then
    raise exception 'maintenance plan asset scope mismatch' using errcode = '23514';
  end if;
  return new;
end;
$$;

drop trigger if exists validate_maintenance_plan_scope on public.maintenance_plans;
create trigger validate_maintenance_plan_scope
before insert or update of property_id, unit_id, asset_id on public.maintenance_plans
for each row execute function public.validate_maintenance_plan_scope();

create or replace function public.validate_maintenance_completion_scope()
returns trigger language plpgsql security definer set search_path = public as $$
declare plan public.maintenance_plans%rowtype;
begin
  select * into plan from public.maintenance_plans where id = new.plan_id;
  if plan.id is null or plan.unit_id <> new.unit_id or plan.property_id <> new.property_id then
    raise exception 'maintenance completion scope mismatch' using errcode = '23514';
  end if;
  if new.linked_request_id is not null and not exists (
    select 1 from public.maintenance_requests mr
    where mr.id = new.linked_request_id and mr.unit_id = new.unit_id
  ) then
    raise exception 'linked maintenance request scope mismatch' using errcode = '23514';
  end if;
  return new;
end;
$$;

drop trigger if exists validate_maintenance_completion_scope on public.maintenance_plan_completions;
create trigger validate_maintenance_completion_scope
before insert on public.maintenance_plan_completions
for each row execute function public.validate_maintenance_completion_scope();

drop trigger if exists set_maintenance_plans_updated_at on public.maintenance_plans;
create trigger set_maintenance_plans_updated_at before update on public.maintenance_plans
for each row execute function public.set_updated_at();

alter table public.maintenance_plans enable row level security;
alter table public.maintenance_plan_completions enable row level security;
revoke all on public.maintenance_plans, public.maintenance_plan_completions from anon;
revoke delete on public.maintenance_plans, public.maintenance_plan_completions from authenticated, anon;
grant select, insert, update on public.maintenance_plans to authenticated;
grant select, insert on public.maintenance_plan_completions to authenticated;

drop policy if exists "maintenance plans owner select" on public.maintenance_plans;
create policy "maintenance plans owner select" on public.maintenance_plans for select to authenticated
using (authz.can_manage_unit(unit_id));
drop policy if exists "maintenance plans owner insert" on public.maintenance_plans;
create policy "maintenance plans owner insert" on public.maintenance_plans for insert to authenticated
with check (authz.can_manage_unit(unit_id));
drop policy if exists "maintenance plans owner update" on public.maintenance_plans;
create policy "maintenance plans owner update" on public.maintenance_plans for update to authenticated
using (authz.can_manage_unit(unit_id)) with check (authz.can_manage_unit(unit_id));

drop policy if exists "maintenance completions owner select" on public.maintenance_plan_completions;
create policy "maintenance completions owner select" on public.maintenance_plan_completions for select to authenticated
using (authz.can_manage_unit(unit_id));
drop policy if exists "maintenance completions owner insert" on public.maintenance_plan_completions;
create policy "maintenance completions owner insert" on public.maintenance_plan_completions for insert to authenticated
with check (authz.can_manage_unit(unit_id));

create or replace function public.complete_maintenance_plan(
  p_plan_id uuid,
  p_completed_on date default current_date,
  p_note text default '',
  p_linked_request_id uuid default null
) returns jsonb
language plpgsql security invoker set search_path = public as $$
declare
  plan public.maintenance_plans%rowtype;
  completion public.maintenance_plan_completions%rowtype;
  v_next date;
begin
  if p_completed_on is null or char_length(p_note) > 4000 then
    raise exception 'invalid maintenance completion' using errcode = '22023';
  end if;
  select * into plan from public.maintenance_plans where id = p_plan_id for update;
  if plan.id is null or not authz.can_manage_unit(plan.unit_id) then
    raise exception 'maintenance plan not found' using errcode = 'P0002';
  end if;
  if plan.last_completed_on is not null and p_completed_on < plan.last_completed_on then
    raise exception 'completion predates the latest completion' using errcode = '22023';
  end if;
  insert into public.maintenance_plan_completions (
    plan_id, property_id, unit_id, completed_on, note, linked_request_id, completed_by
  ) values (
    plan.id, plan.property_id, plan.unit_id, p_completed_on, p_note, p_linked_request_id, auth.uid()
  )
  on conflict (plan_id, completed_on) do nothing
  returning * into completion;

  if completion.id is null then
    select * into completion from public.maintenance_plan_completions
    where plan_id = plan.id and completed_on = p_completed_on;
    return jsonb_build_object('completion_id', completion.id, 'next_due_on', plan.next_due_on, 'duplicate', true);
  end if;

  v_next := public.maintenance_next_due(p_completed_on, plan.interval_value, plan.interval_unit);
  update public.maintenance_plans
  set last_completed_on = p_completed_on, next_due_on = v_next, is_active = true
  where id = plan.id;
  return jsonb_build_object('completion_id', completion.id, 'next_due_on', v_next, 'duplicate', false);
end;
$$;
revoke all on function public.complete_maintenance_plan(uuid,date,text,uuid) from public, anon;
grant execute on function public.complete_maintenance_plan(uuid,date,text,uuid) to authenticated;
