/**
 * Seeds enough payments to exercise the paged Payments screen on a phone.
 *
 *   $env:SUPABASE_URL = "https://<ref>.supabase.co"      # or the local stack
 *   $env:SUPABASE_ANON_KEY = "<publishable / anon key>"
 *   node scripts/seed-payments-zztest.mjs
 *
 * To remove everything it created:
 *   node scripts/seed-payments-zztest.mjs --cleanup
 *
 * ── The three guard rails ──────────────────────────────────────────────────
 *
 * 1. It refuses to touch anything but a test quarry. After signing in it reads
 *    back the caller's own quarry and stops unless the quarry *name* starts
 *    with ZZTEST. The check is on the signed-in user's quarry, so there is no
 *    id to mistype and no way to aim it somewhere else: a real quarry is not
 *    called ZZTEST-anything, and RLS means this token cannot reach a second
 *    quarry even if it wanted to.
 *
 * 2. It uses the app's own calls, with the app's own key. Customers go in as a
 *    plain insert (what SupabaseDataSource does) and every payment goes through
 *    the record_payment RPC (the only way the app ever creates one), over the
 *    anon key plus a normal user session. It therefore proves the same grants,
 *    RLS policies and triggers the phone will hit. The service-role key is
 *    never read, never sent, and would not help: nothing here is allowed to
 *    bypass RLS.
 *
 * 3. The password is never a command-line argument and never an environment
 *    variable: it is typed into a masked prompt, so it stays out of your shell
 *    history, out of `ps`, and out of any log.
 *
 * Cleanup goes through soft_delete_payment — the app's own delete — so the
 * rows land in Recently Deleted exactly as a swipe-delete would.
 */

const URL_BASE = (process.env.SUPABASE_URL ?? '').replace(/\/+$/, '');
const ANON_KEY = process.env.SUPABASE_ANON_KEY ?? '';
const CLEANUP = process.argv.includes('--cleanup');

/** Every row this script writes carries this in its note, so it can find them again. */
const TAG = 'ZZTEST-SEED';

/** Only a quarry whose name starts with this may be seeded. */
const QUARRY_PREFIX = 'ZZTEST';

if (!URL_BASE || !ANON_KEY) {
  console.error(
    '\nSet SUPABASE_URL and SUPABASE_ANON_KEY first.\n\n' +
      '  $env:SUPABASE_URL = "https://<ref>.supabase.co"\n' +
      '  $env:SUPABASE_ANON_KEY = "<publishable / anon key>"\n\n' +
      'Do NOT set the service-role key. This script does not use it.\n',
  );
  process.exit(1);
}

if (process.env.SUPABASE_SERVICE_ROLE_KEY) {
  console.log(
    '# note: SUPABASE_SERVICE_ROLE_KEY is set in this shell and will be ignored.',
  );
}

// ── Prompts ─────────────────────────────────────────────────────────────────

/**
 * A one-at-a-time line reader over stdin that can mask what it echoes, so the
 * password shows as asterisks and is never written to the terminal, an
 * argument list or an environment variable.
 *
 * On a terminal it takes stdin raw and does its own echoing (that is the only
 * way to decide per-question whether to print the character or a `*`). With
 * stdin piped — how the script gets exercised in a test — it simply queues the
 * lines it is given.
 */
function makeReader() {
  const stdin = process.stdin;
  const isTTY = Boolean(stdin.isTTY);
  if (isTTY) stdin.setRawMode(true);
  stdin.setEncoding('utf8');
  stdin.resume();

  let partial = '';
  const lines = [];
  let waiting = null;
  let masking = false;

  function close() {
    if (isTTY) stdin.setRawMode(false);
    stdin.pause();
  }

  function deliver() {
    if (waiting && lines.length > 0) {
      const resolve = waiting;
      waiting = null;
      resolve(lines.shift());
    }
  }

  stdin.on('data', (chunk) => {
    for (const ch of chunk) {
      if (ch === '\u0003') {
        // Ctrl-C
        close();
        process.stdout.write('\n');
        process.exit(130);
      }
      if (ch === '\r' || ch === '\n') {
        lines.push(partial);
        partial = '';
        if (isTTY) process.stdout.write('\n');
        continue;
      }
      if (ch === '\u007f' || ch === '\b') {
        if (partial.length > 0) {
          partial = partial.slice(0, -1);
          if (isTTY) process.stdout.write('\b \b');
        }
        continue;
      }
      partial += ch;
      if (isTTY) process.stdout.write(masking ? '*' : ch);
    }
    deliver();
  });

  function ask(question, { mask = false } = {}) {
    process.stdout.write(question);
    masking = mask;
    return new Promise((resolve) => {
      waiting = resolve;
      deliver();
    }).then((line) => {
      masking = false;
      return line;
    });
  }

  return { ask, close };
}

async function promptCredentials() {
  const reader = makeReader();
  try {
    const phone = (await reader.ask('Superuser phone (10 digits): ')).trim();
    const password = await reader.ask('Password (masked): ', { mask: true });
    return { phone, password };
  } finally {
    reader.close();
  }
}

// ── HTTP, with the app's key only ───────────────────────────────────────────

async function call(path, { token, method = 'GET', body, prefer } = {}) {
  const res = await fetch(`${URL_BASE}${path}`, {
    method,
    headers: {
      apikey: ANON_KEY,
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
      'Content-Type': 'application/json',
      ...(prefer ? { Prefer: prefer } : {}),
    },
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

const rest = (path, opts) => call(`/rest/v1${path}`, opts);

function must(res, what) {
  if (res.status >= 300) {
    throw new Error(`${what} failed: ${res.status} ${res.raw}`);
  }
  return res.body;
}

// ── IST helpers ─────────────────────────────────────────────────────────────
// The app treats a date filter as an IST day, so the interesting instants are
// written in IST and converted here rather than hoping the machine running
// this script is in the same timezone as the phone.

const IST_OFFSET_MINUTES = 5 * 60 + 30;

function istInstant(year, month, day, hour = 12, minute = 0) {
  return new Date(
    Date.UTC(year, month - 1, day, hour, minute) -
      IST_OFFSET_MINUTES * 60 * 1000,
  );
}

const money = (n) =>
  `₹${n.toLocaleString('en-IN', { maximumFractionDigits: 2 })}`;

// ── Sign in and prove we are pointed at a test quarry ───────────────────────

async function signIn() {
  const { phone, password } = await promptCredentials();
  if (!/^\d{10}$/.test(phone)) throw new Error('that is not a 10-digit phone');
  if (!password) throw new Error('no password given');

  const res = await call('/auth/v1/token?grant_type=password', {
    method: 'POST',
    // Same synthetic address the app derives from the phone
    // (lib/features/auth/utils/phone_normalizer.dart).
    body: { email: `${phone}@laterite.app`, password },
  });
  if (res.status !== 200 || !res.body?.access_token) {
    throw new Error(`sign-in failed: ${res.status} ${res.raw}`);
  }
  return res.body.access_token;
}

async function resolveQuarry(token) {
  // RLS lets a user read their own profile and their own quarry, and nothing
  // else — so whatever comes back here is the only quarry this token can write.
  const profiles = must(
    await rest('/profiles?select=id,name,role,quarry_id', { token }),
    'reading your profile',
  );
  const profile = profiles?.[0];
  if (!profile) throw new Error('no profile is readable for this account');
  if (profile.role !== 'superuser') {
    throw new Error(
      `this account is "${profile.role}"; seeding needs a superuser (payments are written by record_payment)`,
    );
  }

  const quarries = must(
    await rest('/quarries?select=id,name', { token }),
    'reading your quarry',
  );
  const quarry = quarries?.[0];
  if (!quarry) throw new Error('no quarry is readable for this account');

  if (!String(quarry.name).toLowerCase().startsWith(QUARRY_PREFIX.toLowerCase())) {
    throw new Error(
      `refusing to touch "${quarry.name}".\n` +
        `  This script only seeds a quarry whose name starts with ${QUARRY_PREFIX}.\n` +
        '  Sign in as a superuser of your test quarry instead.',
    );
  }

  console.log(`# quarry: ${quarry.name} (${quarry.id})`);
  console.log(`# signed in as: ${profile.name} [${profile.role}]`);
  return quarry;
}

// ── Seed ────────────────────────────────────────────────────────────────────

const CUSTOMERS = [
  { name: `${TAG} Alpha Traders`, phone: '9000000001' },
  { name: `${TAG} Beta Movers`, phone: '9000000002' },
  { name: `${TAG} Gamma Builders`, phone: '9000000003' },
];

const METHODS = ['cash', 'upi', 'bank', 'cheque'];

async function ensureCustomers(token, quarryId) {
  const existing = must(
    await rest(
      `/customers?select=id,name&name=like.${encodeURIComponent(`${TAG}%`)}`,
      { token },
    ),
    'listing seeded customers',
  );
  const byName = new Map(existing.map((c) => [c.name, c]));
  const out = [];

  for (const wanted of CUSTOMERS) {
    const found = byName.get(wanted.name);
    if (found) {
      out.push(found);
      continue;
    }
    // A plain insert with quarry_id, exactly what SupabaseDataSource sends for
    // a new customer.
    const created = must(
      await rest('/customers', {
        token,
        method: 'POST',
        prefer: 'return=representation',
        body: { ...wanted, quarry_id: quarryId, opening_balance: 0 },
      }),
      `creating ${wanted.name}`,
    );
    out.push(Array.isArray(created) ? created[0] : created);
  }

  console.log(`# customers ready: ${out.map((c) => c.name).join(', ')}`);
  return out;
}

async function recordPayment(token, args) {
  const res = await call('/rest/v1/rpc/record_payment', {
    token,
    method: 'POST',
    body: args,
  });
  must(res, 'record_payment');
  return Array.isArray(res.body) ? res.body[0] : res.body;
}

async function seed(token, quarry) {
  const customers = await ensureCustomers(token, quarry.id);

  const planned = [];

  // 54 everyday payments over 18 days, three a day, cycling customer and
  // method. 54 > 2 x 20, so the list needs three pages.
  let i = 0;
  for (let day = 1; day <= 18; day++) {
    for (let slot = 0; slot < 3; slot++) {
      planned.push({
        customer: customers[i % customers.length],
        amount: 500 + i * 25,
        method: METHODS[i % METHODS.length],
        at: istInstant(2026, 11, day, 9 + slot * 4, 15),
        note: `${TAG} routine ${String(i).padStart(3, '0')}`,
      });
      i++;
    }
  }

  // Two payments on the same instant: on the phone they must keep a stable
  // order and must not swap or vanish when the next page loads.
  const tie = istInstant(2026, 11, 7, 16, 0);
  planned.push({
    customer: customers[0],
    amount: 1111,
    method: 'cash',
    at: tie,
    note: `${TAG} same-instant A`,
  });
  planned.push({
    customer: customers[0],
    amount: 2222,
    method: 'cash',
    at: tie,
    note: `${TAG} same-instant B`,
  });

  // The date-boundary case: 23:50 IST belongs to the 19th, not the 20th.
  planned.push({
    customer: customers[1],
    amount: 3333,
    method: 'upi',
    at: istInstant(2026, 11, 19, 23, 50),
    note: `${TAG} late night 23:50 IST`,
  });
  // ...and one just after midnight, which must fall on the 20th.
  planned.push({
    customer: customers[1],
    amount: 4444,
    method: 'upi',
    at: istInstant(2026, 11, 20, 0, 10),
    note: `${TAG} just after midnight`,
  });

  // Two notes worth searching for.
  planned.push({
    customer: customers[2],
    amount: 5555,
    method: 'bank',
    at: istInstant(2026, 11, 12, 11, 0),
    note: `${TAG} diesel advance settled`,
  });
  planned.push({
    customer: customers[2],
    amount: 6666,
    method: 'cheque',
    at: istInstant(2026, 11, 13, 11, 0),
    note: `${TAG} cheque no 4412 cleared`,
  });

  console.log(`# recording ${planned.length} payments...`);
  let done = 0;
  for (const p of planned) {
    await recordPayment(token, {
      p_customer_id: p.customer.id,
      p_amount: p.amount,
      p_method: p.method,
      p_notes: p.note,
      p_paid_at: p.at.toISOString(),
    });
    done++;
    if (done % 10 === 0) console.log(`#   ${done}/${planned.length}`);
  }

  const total = planned.reduce((s, p) => s + p.amount, 0);
  console.log(`\n# seeded ${done} payments, ${money(total)} in total`);
  console.log(
    '# the Payments screen should show that count and that total, unfiltered',
  );
}

// ── Cleanup ─────────────────────────────────────────────────────────────────

async function cleanup(token) {
  const rows = must(
    await rest(
      `/payments?select=id,amount&notes=like.${encodeURIComponent(`${TAG}%`)}`,
      { token },
    ),
    'listing seeded payments',
  );
  if (rows.length === 0) {
    console.log('# nothing to clean up');
    return;
  }
  console.log(`# soft-deleting ${rows.length} seeded payments...`);
  for (const row of rows) {
    const res = await call('/rest/v1/rpc/soft_delete_payment', {
      token,
      method: 'POST',
      body: { p_id: row.id },
    });
    must(res, `soft_delete_payment ${row.id}`);
  }
  console.log(
    '# done — they are in Recently Deleted, as a swipe-delete would leave them.',
  );
  console.log(
    `# the seeded customers were left in place; they are named "${TAG} ..." if you want them gone.`,
  );
}

// ── Main ────────────────────────────────────────────────────────────────────

try {
  console.log(`# target ${URL_BASE}`);
  const token = await signIn();
  const quarry = await resolveQuarry(token);
  if (CLEANUP) {
    await cleanup(token);
  } else {
    await seed(token, quarry);
  }
  // Leave no session behind.
  await call('/auth/v1/logout', { token, method: 'POST' });
} catch (err) {
  console.error(`\n! ${err?.message ?? err}`);
  process.exit(1);
}
