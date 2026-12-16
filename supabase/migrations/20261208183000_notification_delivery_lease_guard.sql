-- Completion must refer to an active processing lease. A delayed worker from
-- an expired lease cannot overwrite a retry claimed by another worker.
drop function if exists public.complete_notification_delivery(bigint, text, text);

create or replace function public.complete_notification_delivery(
  p_delivery_id bigint,
  p_outcome text,
  p_error_code text default null,
  p_attempt integer default null
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_attempts integer;
  v_max integer;
  v_updated integer;
begin
  if current_user not in ('postgres', 'service_role') then
    raise exception 'service role required' using errcode = '42501';
  end if;
  if p_outcome not in ('sent', 'retry', 'suppressed', 'failed') then
    raise exception 'invalid delivery outcome';
  end if;

  update public.notification_deliveries d set
    status = case
      when p_outcome = 'sent' then 'sent'
      when p_outcome = 'suppressed' then 'suppressed'
      when p_outcome = 'failed' or d.attempts >= d.max_attempts then 'failed'
      else 'retry'
    end,
    last_error_code = left(coalesce(p_error_code, d.last_error_code), 80),
    next_attempt_at = case when p_outcome = 'retry' and d.attempts < d.max_attempts
      then now() + make_interval(secs => least(3600, 30 * power(2, greatest(0, d.attempts - 1))::integer))
      else d.next_attempt_at end,
    locked_at = null,
    lock_expires_at = null,
    sent_at = case when p_outcome = 'sent' then now() else d.sent_at end
  where d.id = p_delivery_id
    and d.status = 'processing'
    and d.lock_expires_at > now()
    and (p_attempt is null or d.attempts = p_attempt);
  get diagnostics v_updated = row_count;
  return v_updated = 1;
end;
$$;
revoke all on function public.complete_notification_delivery(bigint, text, text, integer) from public, anon, authenticated;
grant execute on function public.complete_notification_delivery(bigint, text, text, integer) to service_role;

notify pgrst, 'reload schema';
