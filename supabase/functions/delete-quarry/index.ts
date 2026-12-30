// POST delete-quarry
//
// Request   { quarryId }
// Response  { data: { quarryId, deleted: { loads, payments, expenses, ...,
//                                           audit_log, users } } }
//
// Permanently deletes a quarry with everything in it: loads (and so its
// challans), payments, expenses, customers, trucks, products, labour and
// payroll, its Activity Log, and its user accounts. Cannot be undone; the only
// way back is a database backup (docs/restore.md).
//
// The work is one SQL function, admin_delete_quarry (0055), so it happens in a
// single transaction: a failure part-way leaves the quarry exactly as it was.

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

  console.log('quarry deleted', quarryId, JSON.stringify(data));
  return { quarryId, deleted: data ?? {} };
});
