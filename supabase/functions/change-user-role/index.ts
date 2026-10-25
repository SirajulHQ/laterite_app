// POST change-user-role
//
// Request   { userId, role }    role: superuser | user
// Response  { data: { user: {...}, sessionsRevoked } }
//
// Two things are refused outright:
//   * changing your own role — an admin cannot demote themselves into a state
//     where nobody can administer the platform;
//   * touching another admin, or assigning 'admin'. Platform admins exist only
//     through the bootstrap script, so an admin session cannot create or
//     dissolve other admins.
//
// Sessions are revoked after the change. The new role reaches RLS immediately
// (the helpers read profiles live), but the `user_role` claim in an already
// issued token is stale for up to 30 minutes, and that claim drives which
// screens the app shows. Ending the session means the person signs in again
// and gets a token that matches their new role, rather than seeing write
// buttons that now fail.

import { ApiError, forbidden, notFound, serve } from '../_shared/http.ts';
import { requireAdmin, revokeSessions } from '../_shared/admin.ts';
import { requireQuarryRole, requireUuid } from '../_shared/validate.ts';

serve(async (body, req) => {
  const { admin, caller } = await requireAdmin(req);

  const userId = requireUuid(body, 'userId', 'User');
  const role = requireQuarryRole(body);

  if (userId === caller.id) {
    throw forbidden('You cannot change your own role');
  }

  const { data: target, error: lookupError } = await admin
    .from('profiles')
    .select('id, name, phone, role, quarry_id, is_active')
    .eq('id', userId)
    .maybeSingle();

  if (lookupError) {
    console.error('role lookup failed', lookupError.message);
    throw new ApiError('server_error', 'Could not load that user');
  }
  if (!target) {
    throw notFound('That user no longer exists');
  }
  if (target.role === 'admin') {
    throw forbidden('Admin accounts cannot be changed here');
  }
  if (target.role === role) {
    return { user: mapUser(target), sessionsRevoked: 0 };
  }

  const { data: updated, error } = await admin
    .from('profiles')
    .update({ role })
    .eq('id', userId)
    .select('id, name, phone, role, quarry_id, is_active, created_at')
    .maybeSingle();

  if (error || !updated) {
    console.error('role update failed', error?.message);
    throw new ApiError('server_error', 'Could not change the role');
  }

  const sessionsRevoked = await revokeSessions(admin, userId);

  return { user: mapUser(updated), sessionsRevoked };
});

function mapUser(u: Record<string, unknown>) {
  return {
    id: u.id,
    name: u.name,
    phone: u.phone,
    role: u.role,
    quarryId: u.quarry_id,
    isActive: u.is_active,
  };
}
