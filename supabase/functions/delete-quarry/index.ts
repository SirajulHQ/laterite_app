// POST delete-quarry
//
// Request   { quarryId }
// Response  { data: { quarryId, deleted: { loads, payments, expenses, ...,
//                                           audit_log, users } } }
//
// Permanently deletes a quarry with everything in it: loads (and so its
// challans), payments, expenses, customers, trucks, products, labour and
// payroll, its Activity Log, and the accounts of people who belong to no other
// quarry (members of other quarries keep their account and are re-homed,
// 0057; deleted.reassigned_users counts them). Cannot be undone; the only
// way back is a database backup (docs/restore.md).
//
// The work is one SQL function, admin_delete_quarry (0055), so it happens in a
// single transaction: a failure part-way leaves the quarry exactly as it was.

import type { SupabaseClient } from '../_shared/deps.ts';
import { ApiError, notFound, serve } from '../_shared/http.ts';
import { requireAdmin } from '../_shared/admin.ts';
import { requireUuid } from '../_shared/validate.ts';

serve(async (body, req) => {
  const { admin } = await requireAdmin(req);

  const quarryId = requireUuid(body, 'quarryId', 'Quarry');

  const { data, error } = await admin.rpc('admin_delete_quarry', {
    p_quarry_id: quarryId,
  });

  if (error) {
    if (error.code === 'P0002') throw notFound('That quarry no longer exists');
    console.error('delete-quarry failed', quarryId, error.message);
    throw new ApiError(
      'server_error',
      'Could not delete the quarry. Nothing was changed.',
    );
  }

  const photos = await removeBillImages(admin, quarryId);

  console.log('quarry deleted', quarryId, JSON.stringify(data), 'photos', photos);
  return { quarryId, deleted: { ...(data ?? {}), bill_images: photos } };
});

/**
 * Deletes the quarry's bill photos (bucket bill-images, folder <quarryId>/,
 * one sub-folder per expense). Best effort, after the database delete has
 * committed: a photo left behind is unreachable (its quarry is gone, so no
 * policy matches it) and is only wasted space, not a leak.
 */
async function removeBillImages(
  admin: SupabaseClient,
  quarryId: string,
): Promise<number> {
  const bucket = admin.storage.from('bill-images');
  let removed = 0;
  try {
    for (;;) {
      const { data: folders, error } = await bucket.list(quarryId, { limit: 100 });
      if (error) throw error;
      if (!folders || folders.length === 0) return removed;
      const paths: string[] = [];
      for (const folder of folders) {
        const prefix = `${quarryId}/${folder.name}`;
        const { data: files, error: filesError } = await bucket.list(prefix, {
          limit: 1000,
        });
        if (filesError) throw filesError;
        for (const file of files ?? []) paths.push(`${prefix}/${file.name}`);
      }
      if (paths.length === 0) return removed;
      const { error: removeError } = await bucket.remove(paths);
      if (removeError) throw removeError;
      removed += paths.length;
    }
  } catch (err) {
    console.error(
      'delete-quarry photo cleanup failed',
      quarryId,
      err instanceof Error ? err.message : err,
    );
    return removed;
  }
}
