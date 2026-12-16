-- Whole-home tenancies have unit_id = NULL by design. Tenant request creation
-- must authorize the active tenancy membership, not require a Unit row.
-- Rewrite only that guard; all idempotency, attachment, rate-limit, event and
-- notification behavior remains the existing function definition.

do $$
declare
  v_oid oid := 'public.submit_maintenance_request(uuid,uuid,text,text,text,text,jsonb)'::regprocedure;
  v_def text := pg_get_functiondef(v_oid);
  v_old text := E'if v_context.unit_id is null or not v_context.active or v_context.is_owner\n     or v_context.member_id is null then';
  v_new text := E'if not v_context.active or v_context.is_owner\n     or v_context.member_id is null then';
begin
  if position(v_old in v_def) = 0 then
    raise exception 'expected whole-home maintenance guard not found';
  end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end;
$$;

revoke all on function public.submit_maintenance_request(uuid, uuid, text, text, text, text, jsonb)
  from public, anon;
grant execute on function public.submit_maintenance_request(uuid, uuid, text, text, text, text, jsonb)
  to authenticated;

-- Rule publication serialization also cannot lock a NULL Unit. Lock the
-- property row for property-wide rules and retain the Unit lock otherwise.
do $$
declare
  v_oid oid := 'public.confirm_house_rules(uuid,uuid)'::regprocedure;
  v_def text := pg_get_functiondef(v_oid);
  v_old text := E'  -- Serialize confirmation against publication of a newer revision.\n  perform 1 from public.units u where u.id = v_rule.unit_id for update;';
  v_new text := E'  -- Serialize confirmation against publication of a newer revision.\n  if v_rule.unit_id is null then\n    perform 1 from public.properties p where p.id = v_rule.property_id for update;\n  else\n    perform 1 from public.units u where u.id = v_rule.unit_id for update;\n  end if;';
begin
  if position(v_old in v_def) = 0 then
    raise exception 'expected house-rule confirmation lock not found';
  end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end;
$$;

revoke all on function public.confirm_house_rules(uuid, uuid) from public, anon;
grant execute on function public.confirm_house_rules(uuid, uuid) to authenticated;
