-- The request description is displayed independently from the submitted
-- event. Resolve it by request id instead of overloading the event id.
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
  elsif p_kind = 'maintenance_request' and p_field = 'description' then
    select r.description into v_source
    from public.maintenance_requests r
    where r.id = p_resource_id
      and nullif(btrim(r.description), '') is not null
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
