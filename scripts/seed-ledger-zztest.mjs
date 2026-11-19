/**
 * Seeds ONE customer with 50+ interleaved loads and payments, to exercise the
 * paged customer ledger on a phone: same-instant rows, loads with money taken
 * at the weighbridge, a payment against a specific load, and a 23:50 IST row.
 *
 *   $env:SUPABASE_URL = "https://<ref>.supabase.co"      # or the local stack
 *   $env:SUPABASE_ANON_KEY = "<publishable / anon key>"
 *   node scripts/seed-ledger-zztest.mjs
 *
 * To remove everything it created:
 *   node scripts/seed-ledger-zztest.mjs --cleanup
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
 * 2. It uses the app's own calls, with the app's own key. The customer,
 *    product and truck go in as plain inserts with quarry_id (what
 *    SupabaseDataSource does for a new row); every load goes through the
 *    create_load RPC and every payment through record_payment, the only ways
 *    the app ever creates them. It therefore proves the same grants, RLS
 *    policies, challan numbering and load-status sync the phone will hit. The
 *    service-role key is never read, never sent, and would not help: nothing
 *    here is allowed to bypass RLS.
 *
 * 3. The password is never a command-line argument and never an environment
 *    variable: it is typed into a masked prompt, so it stays out of your shell
 *    history, out of `ps`, and out of any log.
 *
 * Cleanup uses the app's own deletes (soft_delete_payment, soft_delete_load,
 * soft_delete_customer), so everything lands in Recently Deleted exactly as a
 * delete from the app would leave it.
 */

import { randomUUID } from 'node:crypto';

const URL_BASE = (process.env.SUPABASE_URL ?? '').replace(/\/+$/, '');
const ANON_KEY = process.env.SUPABASE_ANON_KEY ?? '';
const CLEANUP = process.argv.includes('--cleanup');

/** Every row this script makes carries this in its name or notes. */
const TAG = 'ZZTEST-SEED';
const CUSTOMER_NAME = `${TAG} Ledger Customer`;
const OPENING_BALANCE = 500;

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
 * argument list or an environment variable. On a terminal it takes stdin raw
 * and does its own echoing; with stdin piped (how the script is exercised in a
 * test) it simply queues the lines it is given.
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
const rpc = (name, body, token) =>
  call(`/rest/v1/rpc/${name}`, { token, method: 'POST', body });

function must(res, what) {
  if (res.status >= 300) {
    throw new Error(`${what} failed: ${res.status} ${res.raw}`);
  }
  return res.body;
}

const first = (body) => (Array.isArray(body) ? body[0] : body);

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
  // else, so whatever comes back here is the only quarry this token can write.
  const profiles = must(
    await rest('/profiles?select=id,name,role,quarry_id', { token }),
    'reading your profile',
  );
  const profile = profiles?.[0];
  if (!profile) throw new Error('no profile is readable for this account');
  if (profile.role !== 'superuser') {
    throw new Error(
      `this account is "${profile.role}"; seeding needs a superuser (loads and payments are written by superusers only)`,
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

// ── Master data: customer, product, truck (plain inserts, as the app does) ──

async function ensureRow(token, table, nameColumn, name, body) {
  const existing = must(
    await rest(
      `/${table}?select=id&${nameColumn}=eq.${encodeURIComponent(name)}`,
      { token },
    ),
    `looking for ${name}`,
  );
  if (existing.length > 0) return existing[0];
  const created = must(
    await rest(`/${table}`, {
      token,
      method: 'POST',
      prefer: 'return=representation',
      body: { id: randomUUID(), ...body },
    }),
    `creating ${name}`,
  );
  return first(created);
}

// ── Seed ────────────────────────────────────────────────────────────────────

async function seed(token, quarry) {
  const already = must(
    await rest(
      `/customers?select=id&name=eq.${encodeURIComponent(CUSTOMER_NAME)}`,
      { token },
    ),
    'checking for an earlier seed',
  );
  if (already.length > 0) {
    throw new Error(
      `"${CUSTOMER_NAME}" already exists in this quarry.\n` +
        '  Run with --cleanup first, so the totals this script prints match the screen.',
    );
  }

  const customer = first(
    must(
      await rest('/customers', {
        token,
        method: 'POST',
        prefer: 'return=representation',
        body: {
          id: randomUUID(),
          quarry_id: quarry.id,
          name: CUSTOMER_NAME,
          phone: '9000000008',
          opening_balance: OPENING_BALANCE,
        },
      }),
      'creating the customer',
    ),
  );
  const product = await ensureRow(token, 'products', 'name', `${TAG} Laterite`, {
    quarry_id: quarry.id,
    name: `${TAG} Laterite`,
    unit: 'truckLoad',
    default_rate: 1000,
  });
  const truck = await ensureRow(token, 'trucks', 'number', `${TAG}-TRK-1`, {
    quarry_id: quarry.id,
    number: `${TAG}-TRK-1`,
  });
  console.log(`# customer: ${CUSTOMER_NAME} (opening ${money(OPENING_BALANCE)})`);

  let billed = 0;
  let collected = 0;
  let loads = 0;
  let payments = 0;

  const createLoad = async (at, total, { paid = 0, method = 'cash' } = {}) => {
    const res = await rpc(
      'create_load',
      {
        p_customer_id: customer.id,
        p_truck_id: truck.id,
        p_product_id: product.id,
        p_quantity: 1,
        p_rate: total,
        p_total_amount: total,
        p_payment_status: paid > 0 ? 'partial' : 'credit',
        p_payment_method: method,
        p_paid_amount: paid,
        p_notes: `${TAG} load`,
        p_loaded_at: at.toISOString(),
      },
      token,
    );
    const row = first(must(res, 'create_load'));
    billed += total;
    loads++;
    if (paid > 0) {
      // create_load records the money taken at loading as a payment at the
      // load's own instant.
      collected += paid;
      payments++;
    }
    return row;
  };

  const recordPayment = async (at, amount, { loadId = null, method = 'cash' } = {}) => {
    must(
      await rpc(
        'record_payment',
        {
          p_customer_id: customer.id,
          p_amount: amount,
          p_method: method,
          p_load_id: loadId,
          p_notes: `${TAG} payment`,
          p_paid_at: at.toISOString(),
        },
        token,
      ),
      'record_payment',
    );
    collected += amount;
    payments++;
  };

  console.log('# recording loads and payments...');

  // 20 loads, one a day, with 18 general payments interleaved between them.
  const firstLoad = [];
  for (let day = 1; day <= 20; day++) {
    const load = await createLoad(istInstant(2026, 10, day, 6, 0), 1000 + day * 25);
    firstLoad.push(load);
    if (day <= 18) {
      await recordPayment(istInstant(2026, 10, day, 15, 0), 100 + day * 5);
    }
  }

  // A cluster at ONE instant: two loads and two payments. Within a type the
  // order falls to id; across types the payment is listed above the load.
  const cluster = istInstant(2026, 10, 22, 10, 0);
  await createLoad(cluster, 2000);
  await createLoad(cluster, 2100);
  await recordPayment(cluster, 300);
  await recordPayment(cluster, 310);

  // Money taken at the weighbridge: each is a same-instant load/payment pair.
  await createLoad(istInstant(2026, 10, 23, 7, 0), 2200, { paid: 500 });
  await createLoad(istInstant(2026, 10, 24, 7, 0), 2300, { paid: 600, method: 'upi' });
  await createLoad(istInstant(2026, 10, 25, 7, 0), 2400, { paid: 700 });

  // A payment recorded against one specific, earlier load.
  await recordPayment(istInstant(2026, 10, 26, 11, 0), 400, {
    loadId: firstLoad[0].id,
    method: 'upi',
  });

  // The IST day boundary: 23:50 on the 28th is the 28th; 00:10 is the 29th.
  await createLoad(istInstant(2026, 10, 28, 23, 50), 1234);
  await recordPayment(istInstant(2026, 10, 29, 0, 10), 77);

  const balance = OPENING_BALANCE + billed - collected;
  console.log(`\n# seeded ${loads + payments} entries: ${loads} loads, ${payments} payments`);
  console.log(`# billed     ${money(billed)}`);
  console.log(`# collected  ${money(collected)}`);
  console.log(`# opening    ${money(OPENING_BALANCE)}`);
  console.log(`# BALANCE    ${money(balance)}   (opening + billed - collected)`);
  console.log(
    '# the customer screen header should show exactly these figures, and the',
  );
  console.log('# newest ledger row should read "Bal ' + money(balance) + '"');
}

// ── Cleanup ─────────────────────────────────────────────────────────────────

async function cleanup(token) {
  const customers = must(
    await rest(
      `/customers?select=id&name=eq.${encodeURIComponent(CUSTOMER_NAME)}`,
      { token },
    ),
    'looking for the seeded customer',
  );
  if (customers.length === 0) {
    console.log('# nothing to clean up');
    return;
  }
  const customerId = customers[0].id;

  // Payments first, then loads (a load's delete would cascade to any payment
  // still live), then the customer.
  const payments = must(
    await rest(`/payments?select=id&customer_id=eq.${customerId}`, { token }),
    'listing seeded payments',
  );
  console.log(`# soft-deleting ${payments.length} payments...`);
  for (const row of payments) {
    must(await rpc('soft_delete_payment', { p_id: row.id }, token), 'soft_delete_payment');
  }

  const loads = must(
    await rest(`/loads?select=id&customer_id=eq.${customerId}`, { token }),
    'listing seeded loads',
  );
  console.log(`# soft-deleting ${loads.length} loads...`);
  for (const row of loads) {
    must(await rpc('soft_delete_load', { p_id: row.id }, token), 'soft_delete_load');
  }

  must(
    await rpc('soft_delete_customer', { p_id: customerId }, token),
    'soft_delete_customer',
  );
  console.log(
    '# done: the customer, loads and payments are in Recently Deleted, as a delete from the app would leave them.',
  );
  console.log(
    `# the seeded product and truck ("${TAG} ...") were left in place if you want to remove them by hand.`,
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
