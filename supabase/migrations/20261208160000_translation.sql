-- T8: server-mediated translation.
-- Cache rows deliberately contain no source text, resource id, user id or
-- tenancy id. Access to the source is checked on every request before a cache
-- lookup, so possession of a cache key grants no resource access by itself.

create table if not exists public.translation_cache (
  source_hash char(64) not null check (source_hash ~ '^[0-9a-f]{64}$'),
  target_language text not null check (target_language in ('en', 'zh-Hans')),
  prompt_version text not null check (prompt_version in ('glm-property-v1')),
  translated_text text not null check (char_length(translated_text) between 1 and 12000),
  model text not null check (char_length(model) between 1 and 80),
  created_at timestamptz not null default now(),
  last_used_at timestamptz not null default now(),
  primary key (source_hash, target_language, prompt_version)
);

create index if not exists translation_cache_last_used_idx
  on public.translation_cache (last_used_at);

alter table public.translation_cache enable row level security;
revoke all on public.translation_cache from anon, authenticated;
grant select, insert, update, delete on public.translation_cache to service_role;

-- Resolve exactly one source field after applying the same authorization
-- predicates as the message and maintenance detail APIs. Zero rows is the
-- same result for a missing id and an inaccessible id.
create or replace function public.get_translation_source(
  p_kind text,
  p_resource_id uuid,
  p_field text
)
returns table (source_text text)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_source text;
begin
  if auth.uid() is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;

  if p_kind = 'message' and p_field = 'body' then
    select m.body into v_source
    from public.messages m
    where m.id = p_resource_id
      and m.kind = 'user'
      and nullif(btrim(m.body), '') is not null
      and authz.can_read_message(m);
  elsif p_kind = 'maintenance_event' and p_field = 'body' then
    select e.body into v_source
    from public.maintenance_events e
    join public.maintenance_requests r on r.id = e.request_id
    where e.id = p_resource_id
      and nullif(btrim(e.body), '') is not null
      and authz.can_read_maintenance_request(r.id);
  else
    raise exception 'unsupported translation source' using errcode = '22023';
  end if;

  if v_source is null then
    return;
  end if;
  source_text := v_source;
  return next;
end;
$$;

revoke all on function public.get_translation_source(text, uuid, text) from public, anon;
grant execute on function public.get_translation_source(text, uuid, text) to authenticated;

revoke all on function public.get_translation_source(text, uuid, text) from service_role;

create or replace function public.touch_translation_cache(
  p_source_hash char(64),
  p_target_language text,
  p_prompt_version text
)
returns void
language sql
volatile
security definer
set search_path = public
as $$
  update public.translation_cache
  set last_used_at = now()
  where source_hash = p_source_hash
    and target_language = p_target_language
    and prompt_version = p_prompt_version;
$$;

revoke all on function public.touch_translation_cache(char(64), text, text) from public, anon, authenticated;
grant execute on function public.touch_translation_cache(char(64), text, text) to service_role;

notify pgrst, 'reload schema';
