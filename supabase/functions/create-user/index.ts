// POST create-user
//
// Request   { name, phone, password, quarries: [{ quarryId, role }] }
//           (legacy: { quarryId, name, phone, password, role })
//           role: superuser | user, per quarry
// Response  { data: { user: { id, name, phone, role, quarryId, tempPassword,
//                             memberships }, warning } }
//
// The first quarry in the list is the user's home quarry (profiles.quarry_id);
// the rest are added through admin_set_user_quarries (0057). If that second
// step fails the account is deleted again, so a half-assigned user never
// exists.
//
// The temporary password is echoed back so the admin screen can show it once
// and the owner can be told what it is. That is not a new exposure — the admin
// just typed it — and it beats the alternative of a password nobody knows.
// It is never logged.
//
// `role` cannot be 'admin'. Platform admins come from the bootstrap script
// only, so a stolen admin session cannot quietly mint more of them.

import { serve } from '../_shared/http.ts';
import { requireAdmin } from '../_shared/admin.ts';
import {
  requirePassword,
  requirePhone,
  requireQuarryRole,
  requireString,
  requireUuid,
} from '../_shared/validate.ts';
import { BAN_FOREVER, createQuarryUser } from '../_shared/users.ts';
import {
  membershipsByUser,
  optionalMemberships,
  requireQuarries,
  setMemberships,
} from '../_shared/memberships.ts';

serve(async (body, req) => {
  const { admin } = await requireAdmin(req);

  const memberships = optionalMemberships(body) ?? [
    {
      quarryId: requireUuid(body, 'quarryId', 'Quarry'),
      role: requireQuarryRole(body),
    },
  ];
  const name = requireString(body, 'name', { label: 'Name', max: 120 });
  const phone = requirePhone(body);
  const password = requirePassword(body);

  // A foreign-key violation would say the same thing less kindly, and this also
  // catches the case of adding a user to quarries that have been switched off.
  const active = await requireQuarries(
    admin,
    memberships.map((m) => m.quarryId),
  );
  const anyActive = [...active.values()].some((a) => a);

  const home = memberships[0];
  const user = await createQuarryUser(admin, {
    quarryId: home.quarryId,
    name,
    phone,
    password,
    role: home.role,
  });

  if (memberships.length > 1) {
    try {
      await setMemberships(admin, user.id, memberships);
    } catch (err) {
      const { error: cleanupError } = await admin.auth.admin.deleteUser(user.id);
      if (cleanupError) {
        console.error('orphaned auth user', user.id, cleanupError.message);
      }
      throw err;
    }
  }

  // Every quarry switched off: ban them on the way in, the same as
  // set-quarry-active did to everyone else there. Without this the newest
  // member would be the only one able to sign in.
  if (!anyActive) {
    const { error: banError } = await admin.auth.admin.updateUserById(user.id, {
      ban_duration: BAN_FOREVER,
    });
    if (banError) {
      console.error('could not ban new user', user.id, banError.message);
    }
  }

  const saved = await membershipsByUser(admin, [user.id]).catch(() => null);

  return {
    user: {
      ...user,
      memberships: saved?.get(user.id) ?? [],
    },
    // Worth surfacing: the account is real but cannot see anything until a
    // quarry is switched back on.
    warning: anyActive
      ? null
      : memberships.length > 1
        ? 'These quarries are deactivated, so the new user cannot sign in yet.'
        : 'This quarry is deactivated, so the new user cannot sign in yet.',
  };
});
