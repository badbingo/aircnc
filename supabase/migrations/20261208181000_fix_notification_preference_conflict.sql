-- Avoid PL/pgSQL output-variable/column ambiguity in ON CONFLICT.
create or replace function public.set_notification_preference(
  p_category text,
  p_channel text,
  p_enabled boolean
)
returns table (category text, channel text, enabled boolean)
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  if p_category not in ('message', 'maintenance', 'invitation', 'system')
     or p_channel not in ('push', 'email') or p_enabled is null then
    raise exception 'invalid notification preference';
  end if;
  insert into public.notification_preferences as p (user_id, category, channel, enabled, updated_at)
  values (auth.uid(), p_category, p_channel, p_enabled, now())
  on conflict on constraint notification_preferences_pkey do update
    set enabled = excluded.enabled, updated_at = now();
  return query select pref.category, pref.channel, pref.enabled
  from public.notification_preferences pref
  where pref.user_id = auth.uid()
    and pref.category = set_notification_preference.p_category
    and pref.channel = set_notification_preference.p_channel;
end;
$$;

notify pgrst, 'reload schema';
