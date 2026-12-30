// POST set-user-active
//
// Request   { userId, isActive }
// Response  { data: { user: {...}, sessionsRevoked } }
//
// Deactivating works on three fronts, each closing a different window:
//   profiles.is_active = false  every query returns empty on their next
//                               request, because the RLS helpers read this
//                               column live rather than trusting the JWT
//   ban the auth user           no new sign-in, and refresh stops working
//   delete their sessions       existing refresh tokens die now instead of
//                               surviving until the access token expires
//
// Safeguard: an admin cannot deactivate their own account. Locking the only
// admin out of the platform would need direct database access to undo.

import { ApiError, forbidden, notFound, serve } from '../_shared/http.ts';
import { requireAdmin, revokeSessions } from '../_shared/admin.ts';
import { requireBoolean, requireUuid } from '../_shared/validate.ts';
import { BAN_FOREVER, BAN_NONE } from '../_shared/users.ts';

serve(async (body, req) => {
  const { admin, caller } = await requireAdmin(req);

  const userId = requireUuid(body, 'userId', 'User');
  const isActive = requireBoolean(body, 'isActive');

  if (userId === caller.id && !isActive) {
    throw forbidden('You cannot deactivate your own account');
  }

  const { data: target, error: lookupError } = await admin
    .from('profiles')
    .select('id, name, phone, role, quarry_id')
    .eq('id', userId)
    .maybeSingle();

  if (lookupError) {
    console.error('set-user-active lookup failed', lookupError.message);
    throw new ApiError('server_error', 'Could not load that user');
  }
  if (!target) {
    throw notFound('That user no longer exists');
  }
  if (target.role === 'admin' && target.id !== caller.id) {
    throw forbidden('Admin accounts cannot be changed here');
  }

  const { data: updated, error } = await admin
    .from('profiles')
    .update({ is_active: isActive })
    .eq('id', userId)
    .select('id, name, phone, role, quarry_id, is_active, created_at')
    .maybeSingle();

  if (error || !updated) {
    console.error('set-user-active update failed', error?.message);
    throw new ApiError('server_error', 'Could not update that user');
  }

  // Reactivating someone whose quarries are all switched off would leave the
  // account able to sign in and see nothing, so leave the ban in place and say
  // why. Any one active quarry (0057, quarry_members) is enough.
  let quarryInactive = false;
  if (isActive && target.role !== 'admin') {
    const { data: activeRows, error: activeError } = await admin
      .from('quarry_members')
      .select('quarry_id, quarries!inner(is_active)')
      .eq('user_id', userId)
      .eq('quarries.is_active', true)
      .limit(1);
    if (activeError) {
      console.error('set-user-active quarry check failed', activeError.message);
    }
    quarryInactive = !activeError && (activeRows ?? []).length === 0;
  }

  const unban = isActive && !quarryInactive;
  const { error: banError } = await admin.auth.admin.updateUserById(userId, {
    ban_duration: unban ? BAN_NONE : BAN_FOREVER,
  });
  if (banError) {
    console.error('ban toggle failed', userId, banError.message);
    throw new ApiError(
      'server_error',
      isActive
        ? 'Account re-enabled, but sign-in could not be restored. Try again.'
        : 'Account disabled for data access, but sign-in could not be blocked. Try again.',
    );
  }

  const sessionsRevoked = isActive ? 0 : await revokeSessions(admin, userId);

  return {
    user: {
      id: updated.id,
      name: updated.name,
      phone: updated.phone,
      role: updated.role,
      quarryId: updated.quarry_id,
      isActive: updated.is_active,
    },
    sessionsRevoked,
    warning: quarryInactive
      ? 'Their quarry is deactivated, so this user still cannot sign in.'
      : null,
  };
});
