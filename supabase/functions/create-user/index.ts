// POST create-user
//
// Request   { quarryId, name, phone, password, role }   role: superuser | user
// Response  { data: { user: { id, name, phone, role, quarryId, tempPassword } } }
//
// The temporary password is echoed back so the admin screen can show it once
// and the owner can be told what it is. That is not a new exposure — the admin
// just typed it — and it beats the alternative of a password nobody knows.
// It is never logged.
//
// `role` cannot be 'admin'. Platform admins come from the bootstrap script
// only, so a stolen admin session cannot quietly mint more of them.

import { notFound, serve } from '../_shared/http.ts';
import { requireAdmin } from '../_shared/admin.ts';
import {
  requirePassword,
  requirePhone,
  requireQuarryRole,
  requireString,
  requireUuid,
} from '../_shared/validate.ts';
import { BAN_FOREVER, createQuarryUser } from '../_shared/users.ts';

serve(async (body, req) => {
  const { admin } = await requireAdmin(req);

  const quarryId = requireUuid(body, 'quarryId', 'Quarry');
  const name = requireString(body, 'name', { label: 'Name', max: 120 });
  const phone = requirePhone(body);
  const password = requirePassword(body);
  const role = requireQuarryRole(body);

  // A foreign-key violation would say the same thing less kindly, and this also
  // catches the case of adding a user to a quarry that has been switched off.
  const { data: quarry } = await admin
    .from('quarries')
    .select('id, is_active')
    .eq('id', quarryId)
    .maybeSingle();

  if (!quarry) {
    throw notFound('That quarry no longer exists');
  }

  const user = await createQuarryUser(admin, {
    quarryId,
    name,
    phone,
    password,
    role,
  });

  // Adding someone to a switched-off quarry: ban them on the way in, the same
  // as set-quarry-active did to everyone else there. Without this the newest
  // member would be the only one able to sign in.
  if (!quarry.is_active) {
    const { error: banError } = await admin.auth.admin.updateUserById(user.id, {
      ban_duration: BAN_FOREVER,
    });
    if (banError) {
      console.error('could not ban new user', user.id, banError.message);
    }
  }

  return {
    user,
    // Worth surfacing: the account is real but cannot see anything until the
    // quarry is switched back on.
    warning: quarry.is_active
      ? null
      : 'This quarry is deactivated, so the new user cannot sign in yet.',
  };
});
