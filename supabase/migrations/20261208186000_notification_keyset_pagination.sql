-- Composite keyset cursor prevents same-timestamp notifications at a page
-- boundary from being skipped. Existing two-argument callers are replaced by
-- the defaulted third argument; clients always pass the last row's id when
-- p_before is present.
drop function if exists public.get_notification_inbox(integer, timestamptz);

create or replace function public.get_notification_inbox(
  p_limit integer default 30,
  p_before timestamptz default null,
  p_before_id uuid default null
)
returns setof public.notification_view
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  if p_limit < 1 or p_limit > 100 then raise exception 'invalid notification limit'; end if;
  return query
  select v.*
  from public.notifications n
  cross join lateral authz.notification_view(n, auth.uid()) v
  where n.recipient_id = auth.uid()
    and (
      p_before is null
      or n.created_at < p_before
      or (n.created_at = p_before and (p_before_id is null or n.id < p_before_id))
    )
  order by n.created_at desc, n.id desc
  limit p_limit;
end;
$$;
revoke all on function public.get_notification_inbox(integer, timestamptz, uuid) from public, anon;
grant execute on function public.get_notification_inbox(integer, timestamptz, uuid) to authenticated;

notify pgrst, 'reload schema';
