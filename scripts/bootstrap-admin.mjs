#!/usr/bin/env node
/**
 * One-time bootstrap: creates the first platform admin.
 *
 * This is deliberately a script and not a feature. Sign-ups are disabled, the
 * app never calls signUp, and create-user refuses to assign the `admin` role —
 * so there is no path through the running system that can produce an admin.
 * That is the point: the only way to get one is to hold the service-role key,
 * which means standing where you are standing now.
 *
 * Run it once per project. Running it again for a phone that already exists is
 * safe: it stops without changing anything.
 *
 * Uses plain fetch against the Auth Admin API and PostgREST, so there is
 * nothing to install.
 *
 * Usage (PowerShell):
 *   $env:SUPABASE_URL = "https://YOUR-REF.supabase.co"
 *   $env:SUPABASE_SERVICE_ROLE_KEY = "<service role key>"
 *   node scripts/bootstrap-admin.mjs --phone 9847000000 --name "Siraj" --password "..."
 *
 * Afterwards:
 *   1. Clear SUPABASE_SERVICE_ROLE_KEY out of your shell history and session.
 *   2. Sign in to the app with the phone and password. You land on the admin
 *      shell.
 *   3. Turn on MFA for this account (Dashboard > Authentication > Multi-Factor,
 *      then enrol from the app). It can create quarries, create users and reset
 *      passwords for the whole platform; a password alone is thin protection
 *      for that.
 */

const args = parseArgs(process.argv.slice(2));

const SUPABASE_URL = (process.env.SUPABASE_URL ?? '').replace(/\/+$/, '');
const SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY ?? '';

if (!SUPABASE_URL || !SERVICE_ROLE_KEY) {
  fail(
    'Set SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY in the environment.\n' +
      'The service-role key must never be committed or put in the app.',
  );
}

const name = (args.name ?? '').trim();
const password = args.password ?? '';
const phone = normalisePhone(args.phone ?? '');

if (!name) fail('--name is required');
if (!phone) fail('--phone must be a 10-digit mobile number');
if (password.length < 8) fail('--password must be at least 8 characters');
if (password.length > 72) fail('--password must be 72 characters or fewer');

const email = `${phone}@laterite.app`;

const headers = {
  apikey: SERVICE_ROLE_KEY,
  Authorization: `Bearer ${SERVICE_ROLE_KEY}`,
  'Content-Type': 'application/json',
};

// ── 1. Refuse to run twice ──────────────────────────────────────────────────
const existing = await rest(
  `/rest/v1/profiles?phone=eq.${phone}&select=id,name,role`,
);
if (existing.length > 0) {
  console.log(
    `A profile already exists for ${phone} ` +
      `(${existing[0].name}, role ${existing[0].role}). Nothing to do.`,
  );
  console.log(
    'To reset its password, use the reset-user-password Edge Function or the ' +
      'Supabase dashboard.',
  );
  process.exit(0);
}

// ── 2. Create the auth user ─────────────────────────────────────────────────
// email_confirm: the synthetic address receives no mail, so an unconfirmed
// account could never be used.
console.log(`Creating auth user for ${phone} ...`);
const user = await api('/auth/v1/admin/users', 'POST', {
  email,
  password,
  email_confirm: true,
  user_metadata: { name },
});

if (!user?.id) fail('Auth user was created but no id came back. Check the dashboard.');
console.log(`  auth user ${user.id}`);

// ── 3. Create the profile ───────────────────────────────────────────────────
// quarry_id stays null: an admin belongs to no quarry, which is exactly what
// keeps them out of every quarry's operational data. The check constraint on
// profiles enforces that pairing.
console.log('Creating admin profile ...');
try {
  await api('/rest/v1/profiles', 'POST', {
    id: user.id,
    quarry_id: null,
    name,
    phone,
    role: 'admin',
    is_active: true,
  });
} catch (err) {
  // Leave nothing half-made behind: an auth user with no profile can sign in,
  // gets null claims, sees nothing, and appears in no admin list.
  console.error('Profile creation failed, removing the auth user again ...');
  await api(`/auth/v1/admin/users/${user.id}`, 'DELETE').catch(() => {});
  fail(err.message);
}

console.log('');
console.log('Done. Sign in to the app with:');
console.log(`  phone    ${phone}`);
console.log('  password the one you passed to this script');
console.log('');
console.log('Next: clear the service-role key from your shell, and enable MFA');
console.log('on this account.');

// ── helpers ─────────────────────────────────────────────────────────────────

function parseArgs(argv) {
  const out = {};
  for (let i = 0; i < argv.length; i++) {
    const token = argv[i];
    if (!token.startsWith('--')) continue;
    const key = token.slice(2);
    const next = argv[i + 1];
    if (next === undefined || next.startsWith('--')) {
      out[key] = 'true';
    } else {
      out[key] = next;
      i++;
    }
  }
  return out;
}

function normalisePhone(raw) {
  let digits = String(raw).replace(/\D/g, '');
  if (digits.length === 12 && digits.startsWith('91')) digits = digits.slice(2);
  if (digits.length === 11 && digits.startsWith('0')) digits = digits.slice(1);
  return /^[0-9]{10}$/.test(digits) ? digits : '';
}

async function api(path, method, body) {
  const res = await fetch(`${SUPABASE_URL}${path}`, {
    method,
    headers: method === 'POST' ? { ...headers, Prefer: 'return=representation' } : headers,
    body: body === undefined ? undefined : JSON.stringify(body),
  });

  const text = await res.text();

  if (!res.ok) {
    // Never echo the request body — it holds the password.
    throw new Error(`${method} ${path} -> ${res.status}: ${text.slice(0, 400)}`);
  }

  if (!text) return null;
  try {
    const parsed = JSON.parse(text);
    return Array.isArray(parsed) ? parsed[0] : parsed;
  } catch {
    return null;
  }
}

async function rest(path) {
  const res = await fetch(`${SUPABASE_URL}${path}`, { headers });
  const text = await res.text();
  if (!res.ok) {
    throw new Error(`GET ${path} -> ${res.status}: ${text.slice(0, 400)}`);
  }
  return text ? JSON.parse(text) : [];
}

function fail(message) {
  console.error(`\nError: ${message}\n`);
  process.exit(1);
}
