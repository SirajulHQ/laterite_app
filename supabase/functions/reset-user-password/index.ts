// POST reset-user-password
//
// Request   { userId, password }
// Response  { data: { userId, phone, tempPassword, sessionsRevoked } }
//
// There is no "forgot password" flow in the app, by design: the login
// identifier is a phone number mapped to a synthetic email that receives no
// mail, so a reset link has nowhere to go. The owner contacts the admin, the
// admin sets a new password here, and reads it out. The app's login screen says
// "Contact your admin" instead of offering a link that could never work.
//
// The password is echoed back so the admin screen can show it once. It is never
// logged — note that the shared error handler logs error messages only, never
// the request body.
//
// Sessions are revoked, because changing a password in GoTrue does not by
// itself invalidate refresh tokens that were already issued. For a password
// reset prompted by a suspected compromise, that distinction is the whole
// point.

import { ApiError, forbidden, notFound, serve } from '../_shared/http.ts';
import { requireAdmin, revokeSessions } from '../_shared/admin.ts';
import { requirePassword, requireUuid } from '../_shared/validate.ts';

serve(async (body, req) => {
  const { admin, caller } = await requireAdmin(req);

  const userId = requireUuid(body, 'userId', 'User');
  const password = requirePassword(body);

  const { data: target, error: lookupError } = await admin
    .from('profiles')
    .select('id, name, phone, role')
    .eq('id', userId)
    .maybeSingle();

  if (lookupError) {
    console.error('reset lookup failed', lookupError.message);
    throw new ApiError('server_error', 'Could not load that user');
  }
  if (!target) {
    throw notFound('That user no longer exists');
  }
  if (target.role === 'admin' && target.id !== caller.id) {
    // An admin resets their own password through "Change my password" in the
    // app; resetting a *different* admin's password would be a takeover.
    throw forbidden('Admin accounts cannot be reset here');
  }

  const { error } = await admin.auth.admin.updateUserById(userId, { password });

  if (error) {
    console.error('password update failed', error.message);
    throw new ApiError('server_error', 'Could not reset the password');
  }

  const sessionsRevoked = await revokeSessions(admin, userId);

  return {
    userId,
    phone: target.phone,
    tempPassword: password,
    sessionsRevoked,
  };
});
