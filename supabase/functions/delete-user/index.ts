// POST delete-user
//
// Request   { userId }
// Response  { data: { userId } }
//
// Permanently removes a quarry member's account. Deleting the auth user
// cascades to profiles; everything they recorded stays, because every
// reference to a user is `on delete set null` and the audit trail keeps the
// actor's name as text.
//
// Safeguards, enforced here rather than trusted to the app: never your own
// account and never an admin account. Deleting the auth user also ends every
// session it had, so access stops at once.

import { ApiError, forbidden, notFound, serve } from '../_shared/http.ts';
import { requireAdmin } from '../_shared/admin.ts';
import { requireUuid } from '../_shared/validate.ts';

serve(async (body, req) => {
  const { admin, caller } = await requireAdmin(req);

  const userId = requireUuid(body, 'userId', 'User');
  if (userId === caller.id) {
    throw forbidden('You cannot delete your own account');
  }

  const { data: target, error: lookupError } = await admin
    .from('profiles')
    .select('id, role')
    .eq('id', userId)
    .maybeSingle();

  if (lookupError) {
    console.error('delete-user lookup failed', lookupError.message);
    throw new ApiError('server_error', 'Could not load that user');
  }
  if (!target) throw notFound('That user no longer exists');
  if (target.role === 'admin') {
    throw forbidden('Admin accounts cannot be deleted here');
  }

  const { error } = await admin.auth.admin.deleteUser(userId);
  if (error) {
    console.error('delete-user failed', userId, error.message);
    throw new ApiError('server_error', 'Could not delete that user');
  }

  return { userId };
});
