-- Allow landlords who can manage a unit to permanently remove its photo rows.
-- Storage object deletion remains best-effort in the client after the row is
-- gone. listing_photos.unit_photo_id stays ON DELETE RESTRICT, so photos used
-- by marketplace listings cannot disappear from a published listing.

revoke delete on public.unit_photos from anon;
grant delete on public.unit_photos to authenticated;

drop policy if exists "unit photos owner delete" on public.unit_photos;
create policy "unit photos owner delete" on public.unit_photos
for delete to authenticated
using (authz.can_manage_unit(unit_id));
