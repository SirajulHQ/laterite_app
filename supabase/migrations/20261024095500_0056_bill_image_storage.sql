-- 0056 — Expense bill photos in Supabase Storage
--
-- Until now expenses.bill_image_path held a file path on the phone that took
-- the photo, so nobody else could see it and a reset phone lost it. Photos now
-- live in the private `bill-images` bucket and the column holds the object
-- path instead:
--
--   <quarry_id>/<expense_id>/<random>.<ext>
--
-- Older rows keep their device path; the app tells those apart (a device path
-- starts with "/" or "file:"), uploads the photo if that phone still has it,
-- and otherwise says the photo is only on the phone that took it.
--
-- Access mirrors the expenses table (0007):
--   * read:   any active member of the quarry, Manager or Observer;
--   * insert / delete: a Manager of that quarry.
-- The first folder of the object name is the quarry, so a member of one quarry
-- can never read or write another's photos. Admins have no quarry and see none.
-- Photos are never public: the app shows them through short-lived signed URLs.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'bill-images',
  'bill-images',
  false,
  5242880, -- 5 MiB; the app sends about 0.2–0.5 MB (1600 px, JPEG quality 70)
  array['image/jpeg', 'image/png', 'image/webp', 'image/heic', 'image/heif']
)
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

create policy "bill_images_select_member"
  on storage.objects
  for select
  to authenticated
  using (
    bucket_id = 'bill-images'
    and (storage.foldername(name))[1] = (select private.current_quarry_id())::text
  );

create policy "bill_images_insert_superuser"
  on storage.objects
  for insert
  to authenticated
  with check (
    bucket_id = 'bill-images'
    and (storage.foldername(name))[1] = (select private.current_quarry_id())::text
    and (select private.is_superuser())
  );

create policy "bill_images_delete_superuser"
  on storage.objects
  for delete
  to authenticated
  using (
    bucket_id = 'bill-images'
    and (storage.foldername(name))[1] = (select private.current_quarry_id())::text
    and (select private.is_superuser())
  );

-- No UPDATE policy: every upload gets a fresh name, so objects are never
-- overwritten in place; replacing a photo is an insert plus a delete.

comment on column public.expenses.bill_image_path is
  'Storage object path in the bill-images bucket (<quarry_id>/<expense_id>/<file>), '
  'or, for rows from before 0056, a file path on the phone that took the photo.';
