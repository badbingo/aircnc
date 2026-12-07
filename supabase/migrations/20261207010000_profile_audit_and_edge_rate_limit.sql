-- Profile changes are audited with field names only, never display values.
create or replace function public.audit_profile_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  changed_fields text[] := array[]::text[];
begin
  if new.display_name is distinct from old.display_name then
    changed_fields := array_append(changed_fields, 'display_name');
  end if;
  if new.preferred_language is distinct from old.preferred_language then
    changed_fields := array_append(changed_fields, 'preferred_language');
  end if;
  if cardinality(changed_fields) > 0 then
    insert into public.audit_events (actor_id, action, entity_type, entity_id, metadata)
    values (
      auth.uid(), 'profile.updated', 'user', new.id,
      jsonb_build_object('changed_fields', to_jsonb(changed_fields))
    );
  end if;
  return new;
end;
$$;

drop trigger if exists audit_profile_changes on public.profiles;
create trigger audit_profile_changes
after update of display_name, preferred_language on public.profiles
for each row execute function public.audit_profile_change();

-- Atomic fixed-window counters for Edge Functions. This table is deliberately
-- not exposed to clients; only the trusted server role may consume counters.
create table if not exists public.edge_rate_limit_windows (
  bucket text not null check (char_length(bucket) between 1 and 80),
  subject text not null check (char_length(subject) between 1 and 160),
  window_start timestamptz not null,
  request_count integer not null default 0 check (request_count >= 0),
  expires_at timestamptz not null,
  primary key (bucket, subject, window_start)
);
create index if not exists edge_rate_limit_expiry_idx
  on public.edge_rate_limit_windows (expires_at);

alter table public.edge_rate_limit_windows enable row level security;
revoke all on public.edge_rate_limit_windows from anon, authenticated;
grant select, insert, update, delete on public.edge_rate_limit_windows to service_role;

create or replace function public.edge_consume_rate_limit(
  p_bucket text,
  p_subject text,
  p_limit integer,
  p_window_seconds integer
)
returns table (
  allowed boolean,
  remaining integer,
  retry_after_seconds integer
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_start timestamptz;
  v_end timestamptz;
  v_count integer;
begin
  if p_limit < 1 or p_limit > 10000 then
    raise exception 'invalid rate limit';
  end if;
  if p_window_seconds < 1 or p_window_seconds > 86400 then
    raise exception 'invalid rate-limit window';
  end if;
  if char_length(p_bucket) > 80 or char_length(p_subject) > 160 then
    raise exception 'invalid rate-limit key';
  end if;

  v_start := to_timestamp(floor(extract(epoch from now()) / p_window_seconds) * p_window_seconds);
  v_end := v_start + make_interval(secs => p_window_seconds);

  insert into public.edge_rate_limit_windows as w
    (bucket, subject, window_start, request_count, expires_at)
  values (p_bucket, p_subject, v_start, 1, v_end)
  on conflict (bucket, subject, window_start) do update
    set request_count = w.request_count + 1
  returning w.request_count into v_count;

  -- Best-effort cleanup; no request depends on deletion succeeding.
  if v_count = 1 and random() < 0.01 then
    delete from public.edge_rate_limit_windows where expires_at < now();
  end if;

  allowed := v_count <= p_limit;
  remaining := greatest(0, p_limit - v_count);
  retry_after_seconds := greatest(1, ceil(extract(epoch from (v_end - now())))::integer);
  return next;
end;
$$;

revoke all on function public.edge_consume_rate_limit(text, text, integer, integer) from public, anon, authenticated;
grant execute on function public.edge_consume_rate_limit(text, text, integer, integer) to service_role;
