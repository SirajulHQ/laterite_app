import type { SupabaseClient } from './deps.ts';
import { ApiError, badRequest, notFound } from './http.ts';
import type { QuarryRole } from './validate.ts';

// A user can belong to several quarries with a role in each (0057,
// public.quarry_members). profiles.quarry_id/role is the "home" membership and
// is mirrored into quarry_members by a trigger; admin_set_user_quarries
// replaces the whole set in one transaction.

export interface MembershipInput {
  quarryId: string;
  role: QuarryRole;
}

export interface Membership {
  quarryId: string;
  quarryName: string | null;
  role: QuarryRole;
  quarryActive: boolean;
}

const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

/** More than any real owner needs; stops an oversized request early. */
const MAX_QUARRIES = 100;

/**
 * Reads `quarries: [{ quarryId, role }]` from the body, or returns null when
 * the key is absent (callers then fall back to the single-quarry fields).
 */
export function optionalMemberships(
  body: Record<string, unknown>,
  key = 'quarries',
): MembershipInput[] | null {
  const raw = body[key];
  if (raw === undefined || raw === null) return null;
  if (!Array.isArray(raw)) throw badRequest('Quarries must be a list');
  if (raw.length === 0) throw badRequest('Choose at least one quarry');
  if (raw.length > MAX_QUARRIES) throw badRequest('Too many quarries');

  const seen = new Set<string>();
  return raw.map((item) => {
    if (typeof item !== 'object' || item === null || Array.isArray(item)) {
      throw badRequest('Each quarry needs an id and a role');
    }
    const entry = item as Record<string, unknown>;
    const quarryId =
      typeof entry.quarryId === 'string' ? entry.quarryId.trim() : '';
    if (!UUID_RE.test(quarryId)) throw badRequest('Quarry is not valid');
    const role = entry.role;
    if (role !== 'superuser' && role !== 'user') {
      throw badRequest('Role must be superuser or user');
    }
    const id = quarryId.toLowerCase();
    if (seen.has(id)) throw badRequest('A quarry is listed twice');
    seen.add(id);
    return { quarryId: id, role };
  });
}

/**
 * Looks up the named quarries. Throws not_found when any of them is gone.
 * Returns id -> is_active.
 */
export async function requireQuarries(
  admin: SupabaseClient,
  ids: string[],
): Promise<Map<string, boolean>> {
  const { data, error } = await admin
    .from('quarries')
    .select('id, is_active')
    .in('id', ids);
  if (error) {
    console.error('quarry lookup failed', error.message);
    throw new ApiError('server_error', 'Could not check those quarries');
  }
  const found = new Map<string, boolean>();
  for (const q of data ?? []) found.set(q.id, q.is_active === true);
  if (ids.some((id) => !found.has(id))) {
    throw notFound('That quarry no longer exists');
  }
  return found;
}

/** Replaces a user's memberships (admin_set_user_quarries, 0057). */
export async function setMemberships(
  admin: SupabaseClient,
  userId: string,
  memberships: MembershipInput[],
): Promise<void> {
  const { error } = await admin.rpc('admin_set_user_quarries', {
    p_user_id: userId,
    p_memberships: memberships.map((m) => ({
      quarry_id: m.quarryId,
      role: m.role,
    })),
  });
  if (error) {
    if (error.code === 'P0002') {
      throw notFound(
        /user/i.test(error.message)
          ? 'That user no longer exists'
          : 'That quarry no longer exists',
      );
    }
    if (error.code === '22023') throw badRequest(error.message);
    console.error('admin_set_user_quarries failed', userId, error.message);
    throw new ApiError('server_error', 'Could not save the quarries');
  }
}

/** Memberships per user, with quarry names, for the given users (or all). */
export async function membershipsByUser(
  admin: SupabaseClient,
  userIds?: string[],
): Promise<Map<string, Membership[]>> {
  const result = new Map<string, Membership[]>();
  if (userIds && userIds.length === 0) return result;

  let query = admin
    .from('quarry_members')
    .select('user_id, quarry_id, role, created_at, quarries(name, is_active)')
    .order('created_at', { ascending: true });
  if (userIds) query = query.in('user_id', userIds);

  const { data, error } = await query;
  if (error) {
    console.error('membership read failed', error.message);
    throw new ApiError('server_error', 'Could not load quarry assignments');
  }
  for (const row of (data ?? []) as unknown as {
    user_id: string;
    quarry_id: string;
    role: QuarryRole;
    quarries: { name: string; is_active: boolean } | null;
  }[]) {
    const list = result.get(row.user_id) ?? [];
    list.push({
      quarryId: row.quarry_id,
      quarryName: row.quarries?.name ?? null,
      role: row.role,
      quarryActive: row.quarries?.is_active === true,
    });
    result.set(row.user_id, list);
  }
  return result;
}

/** Sorts memberships so the home quarry comes first, then by name. */
export function homeFirst(
  memberships: Membership[],
  homeQuarryId: string | null,
): Membership[] {
  return [...memberships].sort((a, b) => {
    if (a.quarryId === homeQuarryId) return -1;
    if (b.quarryId === homeQuarryId) return 1;
    return (a.quarryName ?? '').localeCompare(b.quarryName ?? '');
  });
}
