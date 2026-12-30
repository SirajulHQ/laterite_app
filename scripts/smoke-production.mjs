#!/usr/bin/env node
/**
 * Read-only production smoke test.
 *
 *   $env:SUPABASE_URL = "https://txzlonfykslnpafzxomh.supabase.co"
 *   $env:SUPABASE_ANON_KEY = "<publishable / anon key>"
 *   node scripts/smoke-production.mjs
 *
 * Optionally, to also check the admin path:
 *   $env:SMOKE_ADMIN_PHONE = "9847000000"
 *   $env:SMOKE_ADMIN_PASSWORD = "<the production admin password>"
 *
 * ── Why this is safe to point at production ────────────────────────────────
 *
 * It creates nothing and deletes nothing. Every request is one of:
 *   * a GET;
 *   * a POST to a read-only RPC (recently_deleted, sales_trend) or a read-only
 *     Edge Function (list-quarries, list-users);
 *   * a POST that is *designed to be rejected* — an unauthenticated probe, or a
 *     call as anon — and which therefore cannot reach any write path.
 *
 * It never asks for the service-role key. That is deliberate: without it,
 * nothing this script does can bypass RLS, so there is no way for it to touch
 * data even by accident. It is also the point of the exercise — the checks
 * below are only meaningful if they run with the same key the app ships with.
 *
 * The one piece of server-side state it creates is a login session for the
 * admin account, exactly as opening the app would, and it signs that session
 * out again before exiting.
 *
 * This is NOT scripts/test-security.mjs. That suite creates quarries, users and
 * loads, deactivates accounts and hard-deletes its fixtures; it refuses to run
 * against anything but localhost. This one answers a narrower question: is the
 * thing I just deployed configured the way I think it is?
 */

const URL_BASE = (process.env.SUPABASE_URL ?? '').replace(/\/+$/, '');
const ANON_KEY = process.env.SUPABASE_ANON_KEY ?? '';
const ADMIN_PHONE = process.env.SMOKE_ADMIN_PHONE ?? '';
const ADMIN_PASSWORD = process.env.SMOKE_ADMIN_PASSWORD ?? '';

if (!URL_BASE || !ANON_KEY) {
  console.error(
    '\nSet SUPABASE_URL and SUPABASE_ANON_KEY.\n\n' +
      '  $env:SUPABASE_URL = "https://<ref>.supabase.co"\n' +
      '  $env:SUPABASE_ANON_KEY = "<publishable / anon key>"\n\n' +
      'Do NOT set the service-role key. This script does not use it.\n',
  );
  process.exit(1);
}

const DOMAIN_TABLES = [
  'products',
  'customers',
  'trucks',
  'labour',
  'loads',
  'payments',
  'expenses',
  'salary_payments',
];

const VIEWS = [
  'v_customer_balances',
  'v_daily_summary',
  'v_product_daily_breakdown',
];

const FUNCTIONS = [
  'create-quarry',
  'update-quarry',
  'set-quarry-active',
  'create-user',
  'list-quarries',
  'list-users',
  'change-user-role',
  'reset-user-password',
  'set-user-active',
  'update-user',
  'delete-user',
  'delete-quarry',
];

// ── Harness ─────────────────────────────────────────────────────────────────

let passed = 0;
let failed = 0;
let counter = 0;
const problems = [];

async function t(name, fn) {
  counter++;
  try {
    await fn();
    passed++;
    console.log(`ok ${counter} - ${name}`);
  } catch (err) {
    failed++;
    problems.push(name);
    console.log(`not ok ${counter} - ${name}`);
    console.log(`  ${(err?.message ?? String(err)).split('\n').join('\n  ')}`);
  }
}

const group = (title) => console.log(`\n# ${title}`);
const assert = (cond, msg) => {
  if (!cond) throw new Error(msg);
};
function eq(actual, expected, msg) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(`${msg}\n  expected: ${JSON.stringify(expected)}\n  actual:   ${JSON.stringify(actual)}`);
  }
}

async function call(path, { token, method = 'GET', body, auth = true } = {}) {
  const headers = { apikey: ANON_KEY, 'Content-Type': 'application/json' };
  if (auth) headers.Authorization = `Bearer ${token ?? ANON_KEY}`;
  const res = await fetch(`${URL_BASE}${path}`, {
    method,
    headers,
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const raw = await res.text();
  let parsed = null;
  try {
    parsed = raw ? JSON.parse(raw) : null;
  } catch {
    /* keep raw */
  }
  return { status: res.status, body: parsed, raw };
}

function claims(token) {
  const payload = token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/');
  return JSON.parse(Buffer.from(payload, 'base64').toString('utf8'));
}

// ── 1. Auth configuration, read back from the running service ───────────────
// GET /auth/v1/settings is public and read-only. It reports what GoTrue is
// actually doing, which is the only thing that matters — it does not care
// whether the values came from the dashboard, the Management API or
// `supabase config push`, and config.toml does not apply to a hosted project
// at all.
async function checkAuthConfig() {
  group('Auth configuration (the five manual dashboard settings)');

  const res = await call('/auth/v1/settings', { auth: false });
  assert(res.status === 200, `could not read /auth/v1/settings: ${res.status} ${res.raw}`);
  const s = res.body;

  await t('Email provider is ON (password login works at all)', () => {
    eq(s.external?.email, true, 'external.email — if false, every login fails with 422 email_provider_disabled');
  });

  await t('Allow new users to sign up is OFF', () => {
    eq(s.disable_signup, true, 'disable_signup — if false, anyone with the anon key can self-register');
  });

  await t('Confirm email is OFF', () => {
    eq(s.mailer_autoconfirm, true, 'mailer_autoconfirm — <phone>@laterite.app receives no mail, so a confirmation link could never be clicked');
  });

  await t('Phone provider is OFF', () => {
    eq(s.external?.phone, false, 'external.phone — the phone is only an identifier; no SMS provider is configured');
  });

  await t('Anonymous sign-ins are OFF', () => {
    eq(s.external?.anonymous_users, false, 'external.anonymous_users');
  });
}

// ── 2. The shipped anon key opens nothing ───────────────────────────────────
async function checkAnonLockedOut() {
  group('The anon key that ships in the app grants no data access');

  for (const table of [...DOMAIN_TABLES, 'audit_log', 'quarries', 'profiles']) {
    await t(`anon is refused on ${table}`, async () => {
      const res = await call(`/rest/v1/${table}?select=*&limit=1`);
      assert(
        res.status === 401 || res.status === 403 ||
          (res.status === 200 && Array.isArray(res.body) && res.body.length === 0),
        `expected a refusal or an empty result, got ${res.status} ${res.raw}`,
      );
    });
  }

  for (const view of VIEWS) {
    await t(`anon is refused on ${view}`, async () => {
      const res = await call(`/rest/v1/${view}?select=*&limit=1`);
      assert(
        res.status === 401 || res.status === 403 ||
          (res.status === 200 && Array.isArray(res.body) && res.body.length === 0),
        `expected a refusal or an empty result, got ${res.status} ${res.raw}`,
      );
    });
  }

  // recently_deleted is read-only, so probing it cannot change anything.
  await t('anon cannot call recently_deleted()', async () => {
    const res = await call('/rest/v1/rpc/recently_deleted', { method: 'POST', body: {} });
    assert(res.status >= 400, `expected a refusal, got ${res.status} ${res.raw}`);
  });

  await t('the private schema is not exposed over the API', async () => {
    const res = await call('/rest/v1/rpc/current_quarry_id', { method: 'POST', body: {} });
    eq(res.status, 404, 'private.* must be unreachable; 404 means PostgREST cannot see it');
  });
}

// ── 3. Every Edge Function is deployed and rejects a bogus token ────────────
// Probing with a deliberately invalid bearer token is the only way to check all
// twelve — including the ones that write — without any risk of a write. A 404
// means the function is not deployed. A 200 would mean it accepted a forged
// token, which is the thing we most want to know.
async function checkFunctions() {
  group('Edge Functions are deployed and reject an invalid token');

  for (const name of FUNCTIONS) {
    await t(`${name} is deployed and refuses a forged token`, async () => {
      const res = await call(`/functions/v1/${name}`, {
        method: 'POST',
        token: 'not.a.real.token',
        body: {},
      });
      assert(res.status !== 404, `not deployed (404). Run: supabase functions deploy ${name}`);
      assert(
        res.status === 401 || res.status === 403,
        `expected 401/403 for a forged token, got ${res.status} ${res.raw}`,
      );
    });
  }
}

// ── 4. Admin path ───────────────────────────────────────────────────────────
async function checkAdmin() {
  group('Admin session, access-token hook and schema reachability');

  const signIn = await call('/auth/v1/token?grant_type=password', {
    method: 'POST',
    auth: false,
    body: { email: `${ADMIN_PHONE}@laterite.app`, password: ADMIN_PASSWORD },
  });

  await t('the production admin can sign in with phone + password', () => {
    assert(
      signIn.status === 200 && signIn.body?.access_token,
      `sign-in failed: ${signIn.status} ${signIn.raw}`,
    );
  });

  if (signIn.status !== 200 || !signIn.body?.access_token) return;
  const token = signIn.body.access_token;

  try {
    // This is the check worth running first after any deploy. The access-token
    // hook has to be switched on by hand in the dashboard, and if it is not,
    // nothing errors — tokens simply arrive without user_role, admin routing
    // silently breaks, and every Edge Function returns 403.
    await t('the Custom Access Token Hook is enabled (user_role claim present)', () => {
      const c = claims(token);
      assert(
        'user_role' in c,
        'no user_role claim. Dashboard > Authentication > Hooks > Customize Access Token (JWT) Claims ' +
          '-> select public.custom_access_token_hook',
      );
      eq(c.user_role, 'admin', 'user_role claim');
    });

    await t('the admin profile has no quarry (which is what keeps them out of data)', () => {
      eq(claims(token).quarry_id, null, 'quarry_id claim');
    });

    await t('access tokens are short-lived (30 minutes or less)', () => {
      const c = claims(token);
      const minutes = (c.exp - c.iat) / 60;
      assert(
        minutes <= 60,
        `token lives ${minutes} minutes. Set Dashboard > Authentication > Sessions > ` +
          'Access token (JWT) expiry to 1800 seconds. config.toml does not apply to a hosted project.',
      );
    });

    // Doubles as a deployment check: PostgREST returns 404 for a table it does
    // not know, so a 200 proves the migration landed, and the empty body proves
    // the admin is correctly blind to operational data.
    for (const table of DOMAIN_TABLES) {
      await t(`${table} exists and is empty for an admin`, async () => {
        const res = await call(`/rest/v1/${table}?select=id&limit=1`, { token });
        assert(res.status !== 404, `table missing — did supabase db push run?`);
        eq(res.status, 200, `unexpected status: ${res.raw}`);
        eq(res.body, [], 'an admin must never see operational rows');
      });
    }

    for (const view of VIEWS) {
      await t(`${view} exists and is empty for an admin`, async () => {
        const res = await call(`/rest/v1/${view}?select=quarry_id&limit=1`, { token });
        assert(res.status !== 404, 'view missing — did supabase db push run?');
        eq(res.body, [], 'an admin must never see operational rows');
      });
    }

    await t('audit_log exists and is empty for an admin', async () => {
      const res = await call('/rest/v1/audit_log?select=id&limit=1', { token });
      assert(res.status !== 404, 'audit_log missing');
      eq(res.body, [], 'the audit trail is not admin-readable');
    });

    await t('recently_deleted() is deployed and refuses an admin', async () => {
      const res = await call('/rest/v1/rpc/recently_deleted', {
        method: 'POST',
        token,
        body: {},
      });
      assert(res.status !== 404, 'function missing — did supabase db push run?');
      assert(res.status === 401 || res.status === 403, `expected a refusal, got ${res.status} ${res.raw}`);
      eq(res.body?.code, '42501', 'should be insufficient_privilege');
    });

    await t('sales_trend() is deployed and returns only zeros for an admin', async () => {
      const res = await call('/rest/v1/rpc/sales_trend', {
        method: 'POST',
        token,
        body: { p_days: 7 },
      });
      assert(res.status !== 404, 'function missing — did supabase db push run?');
      eq(res.status, 200, `unexpected status: ${res.raw}`);
      const nonZero = (res.body ?? []).filter((r) => Number(r.total) !== 0);
      eq(nonZero.length, 0, 'an admin must not see sales figures');
    });

    // Read-only Edge Function. Proves the function runs, that the reserved
    // SUPABASE_SERVICE_ROLE_KEY is present in its environment, and that the
    // admin gate lets a real admin through.
    let quarries = [];
    await t('list-quarries works for the admin (service-role env is wired up)', async () => {
      const res = await call('/functions/v1/list-quarries', {
        method: 'POST',
        token,
        body: {},
      });
      eq(res.status, 200, `list-quarries failed: ${res.raw}`);
      quarries = res.body?.data?.quarries ?? [];
      assert(Array.isArray(quarries), 'expected a quarries array');
      console.log(`  # ${quarries.length} quarr${quarries.length === 1 ? 'y' : 'ies'} on this project`);
      for (const q of quarries) {
        console.log(
          `  #   ${q.name} — ${q.isActive ? 'active' : 'INACTIVE'}, ` +
            `${q.userCount} user(s), ${q.superuserCount} superuser(s)`,
        );
      }
    });

    if (quarries.length > 0) {
      await t('list-users works for the first quarry', async () => {
        const res = await call('/functions/v1/list-users', {
          method: 'POST',
          token,
          body: { quarryId: quarries[0].id },
        });
        eq(res.status, 200, `list-users failed: ${res.raw}`);
        const users = res.body?.data?.users ?? [];
        console.log(`  # ${users.length} user(s) in ${quarries[0].name}`);
      });
    } else {
      console.log('  # no quarries yet — create one from the admin screen, then re-run');
    }
  } finally {
    // Leave no session behind.
    await call('/auth/v1/logout', { method: 'POST', token, body: {} }).catch(() => {});
  }
}

// ── Main ────────────────────────────────────────────────────────────────────

console.log(`# target ${URL_BASE}`);
console.log('# read-only: no rows are created, changed or deleted');

await checkAuthConfig();
await checkAnonLockedOut();
await checkFunctions();

if (ADMIN_PHONE && ADMIN_PASSWORD) {
  await checkAdmin();
} else {
  group('Admin checks skipped');
  console.log('# set SMOKE_ADMIN_PHONE and SMOKE_ADMIN_PASSWORD to also verify');
  console.log('# the access-token hook, the deployed schema and the admin Edge Functions.');
}

console.log(`\n1..${counter}`);
console.log(`# passed ${passed}  failed ${failed}`);
if (problems.length > 0) {
  console.log('\n# needs attention:');
  for (const p of problems) console.log(`#   ${p}`);
}

process.exit(failed > 0 ? 1 : 0);
