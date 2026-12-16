-- R7: allow managers to permanently remove profile entries, their attachments,
-- and asset documents. Existing audit triggers preserve deletion metadata.
-- Storage objects are deleted best-effort by the client; this migration only
-- removes database authorization and rows.

revoke delete on public.profile_items, public.attachments, public.asset_documents
  from public, anon;
grant delete on public.profile_items, public.attachments, public.asset_documents
  to authenticated;

drop policy if exists "profile items owner delete" on public.profile_items;
create policy "profile items owner delete" on public.profile_items
  for delete to authenticated
  using (authz.can_manage_unit(unit_id));

drop policy if exists "attachments owner delete" on public.attachments;
create policy "attachments owner delete" on public.attachments
  for delete to authenticated
  using (authz.can_manage_unit(unit_id));

drop policy if exists "asset documents owner delete" on public.asset_documents;
create policy "asset documents owner delete" on public.asset_documents
  for delete to authenticated
  using (authz.can_manage_unit(unit_id));

comment on policy "profile items owner delete" on public.profile_items is
  'Managers may permanently delete a profile entry; its delete audit event remains.';
comment on policy "attachments owner delete" on public.attachments is
  'Managers may permanently delete attachment metadata; Storage cleanup is separate.';
comment on policy "asset documents owner delete" on public.asset_documents is
  'Managers may permanently delete asset document metadata; Storage cleanup is separate.';
