import { createClient, type SupabaseClient } from './deps.ts';
import { ApiError, forbidden } from './http.ts';

// Injected into every Edge Function by the platform. SUPABASE_SERVICE_ROLE_KEY
// bypasses RLS entirely, which is why it exists only here, in a process the
// client cannot read, and never in the Flutter app.
const SUPABASE_URL = Deno.env.get('SUPABASE_URL') ?? '';
const SERVICE_ROLE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';

export function serviceClient(): SupabaseClient {
  if (!SUPABASE_URL || !SERVICE_ROLE_KEY) {
    throw new ApiError('server_error', 'Function is not configured');
  }
  return createClient(SUPABASE_URL, SERVICE_ROLE_KEY, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
}

export interface Caller {
  id: string;
  name: string;
  phone: string;
}

/**
 * Verifies the caller is a signed-in, active admin, and hands back a
 * service-role client.
 *
 * The role is read from the `profiles` table, not from the `user_role` claim in
 * the JWT. The claim is correct when it is issued, but it is a snapshot: an
 * admin demoted two minutes ago still carries `user_role: admin` until their
 * token expires. Since these functions can create accounts and reset
 * passwords, they check the live row instead. Same reason the RLS helpers do.
 *
 * `verify_jwt` is also on for every function (see config.toml), so a request
 * with a bad signature never reaches this code. This is the second gate, not
 * the only one.
 */
export async function requireAdmin(
  req: Request,
): Promise<{ admin: SupabaseClient; caller: Caller }> {
  const header = req.headers.get('Authorization') ?? '';
  const token = header.toLowerCase().startsWith('bearer ')
    ? header.slice(7).trim()
    : '';

  if (!token) {
    throw new ApiError('unauthorized', 'Please sign in again');
  }

  const admin = serviceClient();

  const { data: userData, error: userError } = await admin.auth.getUser(token);
  if (userError || !userData?.user) {
    throw new ApiError('unauthorized', 'Your session has expired');
  }

  const { data: profile, error } = await admin
    .from('profiles')
    .select('id, name, phone, role, is_active')
    .eq('id', userData.user.id)
    .maybeSingle();

  if (error) {
    throw new ApiError('server_error', 'Could not verify your account');
  }
  if (!profile || profile.role !== 'admin' || !profile.is_active) {
    // Same message either way. Telling a non-admin "you are not an admin"
    // rather than "no" confirms the function exists and what it guards.
    throw forbidden('You do not have access to this');
  }

  return {
    admin,
    caller: { id: profile.id, name: profile.name, phone: profile.phone },
  };
}

/** Best-effort session termination. Never fails the surrounding operation. */
export async function revokeSessions(
  admin: SupabaseClient,
  userId: string,
): Promise<number> {
  const { data, error } = await admin.rpc('admin_revoke_user_sessions', {
    p_user_id: userId,
  });
  if (error) {
    console.error('could not revoke sessions', error.message);
    return 0;
  }
  return typeof data === 'number' ? data : 0;
}
