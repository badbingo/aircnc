-- Notification template parameters are not free-form content. At present the
-- only permitted non-empty value is a maintenance reference number.
alter table public.notifications
  drop constraint if exists notifications_body_params_check;

alter table public.notifications
  add constraint notifications_body_params_check check (
    jsonb_typeof(body_params) = 'object'
    and pg_column_size(body_params) <= 1000
    and (
      body_params = '{}'::jsonb
      or (
        body_params = jsonb_build_object('reference', body_params->'reference')
        and jsonb_typeof(body_params->'reference') = 'string'
        and char_length(body_params->>'reference') between 1 and 40
        and body_params->>'reference' ~ '^MR-[0-9]{6,12}$'
      )
    )
  );

notify pgrst, 'reload schema';
