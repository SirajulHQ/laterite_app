// POST list-users
//
// Request   {}                every account on the platform, admins included
//           { quarryId }      one quarry's members (the quarry detail screen)
// Response  { data: { quarry?: { id, name, isActive },
//                     users: [{ id, name, phone, role, isActive, createdAt,
//                               quarryId, quarryName, lastSignInAt,
//                               monthEntries }] } }
//
// lastSignInAt comes from Supabase Auth and monthEntries (loads + expenses
// entered since the start of this IST month) from admin_user_activity (0052).
// Both are best effort: if either read fails the list still loads and the
// field is null, because the list itself is what the admin needs.

import type { SupabaseClient } from '../_shared/deps.ts';
import { ApiError, notFound, serve } from '../_shared/http.ts';
import { requireAdmin } from '../_shared/admin.ts';
import { requireUuid } from '../_shared/validate.ts';

const IST_OFFSET_MS = (5 * 60 + 30) * 60 * 1000;

/** [start of this IST month, start of next IST month) as ISO instants. */
function istMonthWindow(now = new Date()): { from: string; to: string } {
  const ist = new Date(now.getTime() + IST_OFFSET_MS);
  const y = ist.getUTCFullYear();
  const m = ist.getUTCMonth();
  const from = new Date(Date.UTC(y, m, 1) - IST_OFFSET_MS);
  const to = new Date(Date.UTC(y, m + 1, 1) - IST_OFFSET_MS);
  return { from: from.toISOString(), to: to.toISOString() };
}

async function lastSignIns(
  admin: SupabaseClient,
  wanted: Set<string>,
): Promise<Map<string, string | null> | null> {
  const result = new Map<string, string | null>();
  try {
    // Paged; a quarry platform has hundreds of accounts at most, so this is a
    // page or two. Stops as soon as every wanted id is found.
    for (let page = 1; page <= 20; page++) {
      const { data, error } = await admin.auth.admin.listUsers({
        page,
        perPage: 1000,
      });
      if (error) throw error;
      const users = data?.users ?? [];
      for (const u of users) {
        if (wanted.has(u.id)) result.set(u.id, u.last_sign_in_at ?? null);
      }
      if (users.length < 1000 || result.size >= wanted.size) break;
    }
    return result;
  } catch (err) {
    console.error(
      'list-users last sign-in read failed',
      err instanceof Error ? err.message : err,
    );
    return null;
  }
}

async function monthEntries(
  admin: SupabaseClient,
): Promise<Map<string, number> | null> {
  const { from, to } = istMonthWindow();
  const { data, error } = await admin.rpc('admin_user_activity', {
    p_from: from,
    p_to: to,
  });
  if (error) {
    console.error('list-users activity read failed', error.message);
    return null;
  }
  const counts = new Map<string, number>();
  for (const row of (data ?? []) as { actor_id: string; entry_count: number }[]) {
    counts.set(row.actor_id, Number(row.entry_count ?? 0));
  }
  return counts;
}

serve(async (body, req) => {
  const { admin } = await requireAdmin(req);

  const quarryId =
    body.quarryId === undefined || body.quarryId === null
      ? null
      : requireUuid(body, 'quarryId', 'Quarry');

  let quarry: { id: string; name: string; is_active: boolean } | null = null;
  if (quarryId) {
    const { data, error } = await admin
      .from('quarries')
      .select('id, name, is_active')
      .eq('id', quarryId)
      .maybeSingle();
    if (error) {
      console.error('list-users quarry lookup failed', error.message);
      throw new ApiError('server_error', 'Could not load the quarry');
    }
    if (!data) throw notFound('That quarry no longer exists');
    quarry = data;
  }

  let query = admin
    .from('profiles')
    .select('id, name, phone, role, is_active, created_at, quarry_id')
    .order('name', { ascending: true });
  if (quarryId) query = query.eq('quarry_id', quarryId);

  const { data, error } = await query;
  if (error) {
    console.error('list-users failed', error.message);
    throw new ApiError('server_error', 'Could not load users');
  }
  const profiles = data ?? [];

  // Quarry names for the "assigned quarry" line on every card.
  const names = new Map<string, string>();
  if (quarry) {
    names.set(quarry.id, quarry.name);
  } else {
    const { data: quarries } = await admin.from('quarries').select('id, name');
    for (const q of quarries ?? []) names.set(q.id, q.name);
  }

  const [signIns, entries] = await Promise.all([
    lastSignIns(admin, new Set(profiles.map((p) => p.id))),
    monthEntries(admin),
  ]);

  return {
    ...(quarry
      ? { quarry: { id: quarry.id, name: quarry.name, isActive: quarry.is_active } }
      : {}),
    users: profiles.map((u) => ({
      id: u.id,
      name: u.name,
      phone: u.phone,
      role: u.role,
      isActive: u.is_active,
      createdAt: u.created_at,
      quarryId: u.quarry_id,
      quarryName: u.quarry_id ? (names.get(u.quarry_id) ?? null) : null,
      lastSignInAt: signIns ? (signIns.get(u.id) ?? null) : null,
      monthEntries: entries ? (entries.get(u.id) ?? 0) : null,
    })),
  };
});
