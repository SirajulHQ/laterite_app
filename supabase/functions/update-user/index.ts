// POST update-user
//
// Request   { userId, name?, quarryId? }
// Response  { data: { user: {...}, sessionsRevoked } }
//
// Renames an account and/or moves a quarry member to another quarry. Role,
// password and active state have their own functions; this one changes
// nothing else.
//
// Refused:
//   * another admin's account (admins exist only through the bootstrap script);
//   * giving an admin a quarry (profiles_quarry_scope_ck would refuse it too).
// An admin may rename themselves.
//
// Moving quarries revokes the person's sessions: their token carries the old
// quarry, so they sign in again and see the new one. Their sign-in ban then
// follows the new quarry: banned if it, or the account, is switched off.

import { ApiError, badRequest, forbidden, notFound, serve } from '../_shared/http.ts';
import { requireAdmin, revokeSessions } from '../_shared/admin.ts';
import { requireString, requireUuid } from '../_shared/validate.ts';
import { BAN_FOREVER, BAN_NONE } from '../_shared/users.ts';

serve(async (body, req) => {
  const { admin, caller } = await requireAdmin(req);

  const userId = requireUuid(body, 'userId', 'User');
  const name =
    body.name === undefined
      ? null
      : requireString(body, 'name', { label: 'Name', max: 120 });
  const quarryId =
    body.quarryId === undefined
      ? null
      : requireUuid(body, 'quarryId', 'Quarry');

  if (name === null && quarryId === null) {
    throw badRequest('Nothing to change');
  }

  const { data: target, error: lookupError } = await admin
    .from('profiles')
    .select('id, name, phone, role, quarry_id, is_active')
    .eq('id', userId)
    .maybeSingle();

  if (lookupError) {
    console.error('update-user lookup failed', lookupError.message);
    throw new ApiError('server_error', 'Could not load that user');
  }
  if (!target) throw notFound('That user no longer exists');
  if (target.role === 'admin') {
    if (target.id !== caller.id) {
      throw forbidden('Admin accounts cannot be changed here');
    }
    if (quarryId !== null) {
      throw badRequest('An admin account is not assigned to a quarry');
    }
  }

  let newQuarryActive: boolean | null = null;
  const moving = quarryId !== null && quarryId !== target.quarry_id;
  if (moving) {
    const { data: quarry } = await admin
      .from('quarries')
      .select('id, is_active')
      .eq('id', quarryId)
      .maybeSingle();
    if (!quarry) throw notFound('That quarry no longer exists');
    newQuarryActive = quarry.is_active;
  }

  const patch: Record<string, unknown> = {};
  if (name !== null && name !== target.name) patch.name = name;
  if (moving) patch.quarry_id = quarryId;

  let updated = target as Record<string, unknown>;
  if (Object.keys(patch).length > 0) {
    const { data, error } = await admin
      .from('profiles')
      .update(patch)
      .eq('id', userId)
      .select('id, name, phone, role, quarry_id, is_active, created_at')
      .maybeSingle();
    if (error || !data) {
      console.error('update-user failed', error?.message);
      throw new ApiError('server_error', 'Could not update that user');
    }
    updated = data;
  }

  let sessionsRevoked = 0;
  let warning: string | null = null;
  if (moving) {
    const canSignIn = target.is_active && newQuarryActive === true;
    const { error: banError } = await admin.auth.admin.updateUserById(userId, {
      ban_duration: canSignIn ? BAN_NONE : BAN_FOREVER,
    });
    if (banError) {
      console.error('update-user ban toggle failed', userId, banError.message);
    }
    sessionsRevoked = await revokeSessions(admin, userId);
    if (target.is_active && newQuarryActive === false) {
      warning = 'The new quarry is deactivated, so this user cannot sign in yet.';
    }
  }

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
    warning,
  };
});
