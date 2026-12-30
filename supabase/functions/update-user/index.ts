// POST update-user
//
// Request   { userId, name?, quarries?: [{ quarryId, role }] }
//           (legacy: quarryId? moves the home quarry, keeping the role)
// Response  { data: { user: {...}, sessionsRevoked, warning } }
//
// Renames an account and/or replaces the quarries it belongs to, with a role
// in each (admin_set_user_quarries, 0057). Password and active state have
// their own functions; this one changes nothing else.
//
// Refused:
//   * another admin's account (admins exist only through the bootstrap script);
//   * giving an admin a quarry (profiles_quarry_scope_ck would refuse it too).
// An admin may rename themselves.
//
// Changing quarries or roles revokes the person's sessions, so the app signs
// in again and picks up the new set. Their sign-in ban then follows the
// result: banned if the account is switched off or none of their quarries is
// active.

import { ApiError, badRequest, forbidden, notFound, serve } from '../_shared/http.ts';
import { requireAdmin, revokeSessions } from '../_shared/admin.ts';
import { requireString, requireUuid } from '../_shared/validate.ts';
import { BAN_FOREVER, BAN_NONE } from '../_shared/users.ts';
import {
  type MembershipInput,
  membershipsByUser,
  optionalMemberships,
  requireQuarries,
  setMemberships,
} from '../_shared/memberships.ts';

serve(async (body, req) => {
  const { admin, caller } = await requireAdmin(req);

  const userId = requireUuid(body, 'userId', 'User');
  const name =
    body.name === undefined
      ? null
      : requireString(body, 'name', { label: 'Name', max: 120 });
  const quarries = optionalMemberships(body);
  const legacyQuarryId =
    quarries !== null || body.quarryId === undefined
      ? null
      : requireUuid(body, 'quarryId', 'Quarry');

  if (name === null && quarries === null && legacyQuarryId === null) {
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
    if (quarries !== null || legacyQuarryId !== null) {
      throw badRequest('An admin account is not assigned to a quarry');
    }
  }

  const before = (await membershipsByUser(admin, [userId])).get(userId) ?? [];

  // The legacy single-quarry move becomes "this one quarry, same role".
  let wanted: MembershipInput[] | null = quarries;
  if (legacyQuarryId !== null && legacyQuarryId !== target.quarry_id) {
    wanted = [{ quarryId: legacyQuarryId, role: target.role }];
  }

  const changed =
    wanted !== null &&
    (wanted.length !== before.length ||
      wanted.some(
        (w) =>
          !before.some((b) => b.quarryId === w.quarryId && b.role === w.role),
      ));

  let active = new Map<string, boolean>();
  if (wanted !== null && changed) {
    active = await requireQuarries(admin, wanted.map((w) => w.quarryId));
  }

  if (name !== null && name !== target.name) {
    const { error } = await admin
      .from('profiles')
      .update({ name })
      .eq('id', userId);
    if (error) {
      console.error('update-user rename failed', error.message);
      throw new ApiError('server_error', 'Could not update that user');
    }
  }

  if (wanted !== null && changed) {
    await setMemberships(admin, userId, wanted);
  }

  const { data: updated, error: reloadError } = await admin
    .from('profiles')
    .select('id, name, phone, role, quarry_id, is_active, created_at')
    .eq('id', userId)
    .maybeSingle();
  if (reloadError || !updated) {
    console.error('update-user reload failed', reloadError?.message);
    throw new ApiError('server_error', 'Could not update that user');
  }

  let sessionsRevoked = 0;
  let warning: string | null = null;
  if (changed) {
    const anyActive = [...active.values()].some((a) => a);
    const canSignIn = target.is_active && anyActive;
    const { error: banError } = await admin.auth.admin.updateUserById(userId, {
      ban_duration: canSignIn ? BAN_NONE : BAN_FOREVER,
    });
    if (banError) {
      console.error('update-user ban toggle failed', userId, banError.message);
    }
    sessionsRevoked = await revokeSessions(admin, userId);
    if (target.is_active && !anyActive) {
      warning = active.size > 1
        ? 'Those quarries are deactivated, so this user cannot sign in yet.'
        : 'The new quarry is deactivated, so this user cannot sign in yet.';
    }
  }

  const after = changed
    ? ((await membershipsByUser(admin, [userId])).get(userId) ?? [])
    : before;

  return {
    user: {
      id: updated.id,
      name: updated.name,
      phone: updated.phone,
      role: updated.role,
      quarryId: updated.quarry_id,
      isActive: updated.is_active,
      memberships: after,
    },
    sessionsRevoked,
    warning,
  };
});
