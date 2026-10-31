import type { SupabaseClient } from './deps.ts';
import { ApiError, conflict } from './http.ts';
import { syntheticEmail, type QuarryRole } from './validate.ts';

// Shared by create-user and by create-quarry (which can make the first
// superuser in the same step), so account creation behaves identically either
// way and there is one place where the compensating cleanup lives.

export interface NewUserInput {
  quarryId: string;
  name: string;
  phone: string;
  password: string;
  role: QuarryRole;
}

export interface CreatedUser {
  id: string;
  name: string;
  phone: string;
  role: QuarryRole;
  quarryId: string;
  /** Echoed back so the admin screen can show it once, to pass to the owner. */
  tempPassword: string;
}

/** 100 years. GoTrue takes a duration, not a flag. */
export const BAN_FOREVER = '876000h';
export const BAN_NONE = 'none';

export async function createQuarryUser(
  admin: SupabaseClient,
  input: NewUserInput,
): Promise<CreatedUser> {
  // Check first so a duplicate phone gets a sentence the owner understands
  // rather than a unique-constraint violation.
  const { data: existing, error: lookupError } = await admin
    .from('profiles')
    .select('id')
    .eq('phone', input.phone)
    .maybeSingle();

  if (lookupError) {
    throw new ApiError('server_error', 'Could not check that phone number');
  }
  if (existing) {
    throw conflict('That phone number already has an account');
  }

  const { data: created, error: createError } = await admin.auth.admin
    .createUser({
      email: syntheticEmail(input.phone),
      // email_confirm: the synthetic address receives no mail, so waiting for a
      // confirmation click would mean the account could never be used.
      email_confirm: true,
      password: input.password,
      // Display only. Role and quarry are never put here: user_metadata is
      // editable by the user themselves, so anything in it is untrusted input.
      user_metadata: { name: input.name },
    });

  if (createError || !created?.user) {
    const message = createError?.message ?? '';
    if (/already|registered|exists/i.test(message)) {
      // profiles and auth.users have drifted apart — the phone is free in one
      // and taken in the other.
      throw conflict('That phone number already has an account');
    }
    console.error('createUser failed', message);
    throw new ApiError('server_error', 'Could not create the account');
  }

  const userId = created.user.id;

  const { error: profileError } = await admin.from('profiles').insert({
    id: userId,
    quarry_id: input.quarryId,
    name: input.name,
    phone: input.phone,
    role: input.role,
  });

  if (profileError) {
    // Creating an auth user and creating its profile are two services, so they
    // cannot share a transaction. An auth user with no profile is the worst of
    // the two failure shapes: it can sign in, gets null claims, sees nothing,
    // and does not appear in any admin list — invisible and unmanageable. So
    // undo it. (profiles cascades from auth.users, so this cleans up both.)
    const { error: cleanupError } = await admin.auth.admin.deleteUser(userId);
    if (cleanupError) {
      console.error('orphaned auth user', userId, cleanupError.message);
    }

    if (profileError.code === '23505') {
      throw conflict('That phone number already has an account');
    }
    if (profileError.code === '23503') {
      throw new ApiError('not_found', 'That quarry no longer exists');
    }
    console.error('profile insert failed', profileError.message);
    throw new ApiError('server_error', 'Could not create the account');
  }

  return {
    id: userId,
    name: input.name,
    phone: input.phone,
    role: input.role,
    quarryId: input.quarryId,
    tempPassword: input.password,
  };
}
