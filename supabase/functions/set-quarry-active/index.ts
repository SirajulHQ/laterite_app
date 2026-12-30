// POST set-quarry-active
//
// Request   { quarryId, isActive }
// Response  { data: { quarry: {...}, usersAffected, sessionsRevoked } }
//
// Deactivating a quarry disables its users too, as required. How that is done
// is worth being explicit about, because the obvious implementation has a bug.
//
// What happens on deactivate:
//   1. quarries.is_active = false. private.current_quarry_id() joins profiles
//      to quarries and checks is_active on both, so *every* query by *every*
//      user of this quarry returns empty on their very next request. This is
//      the part that actually cuts off access, and it is immediate.
//   2. Each of the quarry's auth users with no other active quarry (0057) is
//      banned, so they cannot sign in again.
//   3. Every member's sessions are deleted, so existing refresh tokens die now
//      rather than when the access token runs out.
//
// What deliberately does NOT happen: profiles.is_active is left alone. Setting
// it to false would be redundant (step 1 already locks everyone out) and it
// would destroy information — reactivating the quarry would then have no way to
// tell someone who was individually disabled last month from someone who was
// only caught by the quarry going offline, and would quietly let a dismissed
// employee back in. Leaving profiles.is_active to mean strictly "this one
// person is disabled" keeps reactivation safe.
//
// So on reactivate: the quarry flag flips back, and only users whose own
// profiles.is_active is still true are unbanned.

import { ApiError, notFound, serve } from '../_shared/http.ts';
import { requireAdmin, revokeSessions } from '../_shared/admin.ts';
import { requireBoolean, requireUuid } from '../_shared/validate.ts';
import { BAN_FOREVER, BAN_NONE } from '../_shared/users.ts';

serve(async (body, req) => {
  const { admin } = await requireAdmin(req);

  const quarryId = requireUuid(body, 'quarryId', 'Quarry');
  const isActive = requireBoolean(body, 'isActive');

  const { data: quarry, error } = await admin
    .from('quarries')
    .update({ is_active: isActive })
    .eq('id', quarryId)
    .select('id, name, address, phone, gstin, challan_prefix, is_active, created_at, owner_name')
    .maybeSingle();

  if (error) {
    console.error('quarry active update failed', error.message);
    throw new ApiError('server_error', 'Could not update the quarry');
  }
  if (!quarry) {
    throw notFound('That quarry no longer exists');
  }

  // Members (0057), with every quarry each of them belongs to, so someone who
  // also works at another active quarry keeps signing in.
  const { data: memberRows, error: memberRowsError } = await admin
    .from('quarry_members')
    .select('user_id')
    .eq('quarry_id', quarryId);

  let members: { id: string; is_active: boolean; otherActive: boolean }[] = [];
  let membersError = memberRowsError;
  const ids = (memberRows ?? []).map((r) => r.user_id as string);
  if (!membersError && ids.length > 0) {
    const [{ data: profiles, error: profilesError }, { data: others, error: othersError }] =
      await Promise.all([
        admin.from('profiles').select('id, is_active').in('id', ids),
        admin
          .from('quarry_members')
          .select('user_id, quarries!inner(is_active)')
          .in('user_id', ids)
          .neq('quarry_id', quarryId)
          .eq('quarries.is_active', true),
      ]);
    membersError = profilesError ?? othersError;
    const withOther = new Set((others ?? []).map((o) => o.user_id as string));
    members = (profiles ?? []).map((p) => ({
      id: p.id,
      is_active: p.is_active,
      otherActive: withOther.has(p.id),
    }));
  }

  if (membersError) {
    // The quarry flag is already set, which is the part that matters for data
    // access. Say so rather than pretending the whole thing failed.
    console.error('could not list quarry users', membersError.message);
    throw new ApiError(
      'server_error',
      isActive
        ? 'Quarry reactivated, but its users could not be re-enabled. Try again.'
        : 'Quarry deactivated and locked, but sign-in could not be blocked for every user. Try again.',
    );
  }

  // Reactivation skips anyone who is individually disabled. Deactivation bans
  // only people with no other active quarry, but signs everyone out, so the
  // app of someone who still has another quarry signs in again and switches
  // to it.
  const targets = members.filter((m) =>
    isActive ? m.is_active === true : true
  );

  let sessionsRevoked = 0;
  for (const member of targets) {
    if (isActive || !member.otherActive) {
      const { error: banError } = await admin.auth.admin.updateUserById(
        member.id,
        { ban_duration: isActive ? BAN_NONE : BAN_FOREVER },
      );
      if (banError) {
        console.error('ban toggle failed', member.id, banError.message);
      }
    }
    if (!isActive) {
      sessionsRevoked += await revokeSessions(admin, member.id);
    }
  }

  return { quarry, usersAffected: targets.length, sessionsRevoked };
});
