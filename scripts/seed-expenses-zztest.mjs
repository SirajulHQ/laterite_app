/**
 * Seeds enough expenses to exercise the paged Expenses screen on a phone,
 * including Padhaar and salary-category rows.
 *
 *   $env:SUPABASE_URL = "https://<ref>.supabase.co"      # or the local stack
 *   $env:SUPABASE_ANON_KEY = "<publishable / anon key>"
 *   node scripts/seed-expenses-zztest.mjs
 *
 * To remove everything it created:
 *   node scripts/seed-expenses-zztest.mjs --cleanup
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
 * 2. It uses the app's own calls, with the app's own key. The labour and every
 *    expense go in as a plain insert with quarry_id (what SupabaseDataSource
 *    does for a new row), over the anon key plus a normal user session. It
 *    therefore proves the same grants, RLS policies and triggers the phone will
 *    hit — including the trigger that mirrors a salary expense into the
 *    labour's salary history. The service-role key is never read, never sent,
 *    and would not help: nothing here is allowed to bypass RLS.
 *
 * 3. The password is never a command-line argument and never an environment
 *    variable: it is typed into a masked prompt, so it stays out of your shell
 *    history, out of `ps`, and out of any log.
 *
 * Cleanup goes through soft_delete_expense — the app's own delete — so the
 * rows land in Recently Deleted exactly as a delete from the detail page would,
 * and each salary expense's mirrored salary-history entry is retired with it.
 */

import { randomUUID } from 'node:crypto';

const URL_BASE = (process.env.SUPABASE_URL ?? '').replace(/\/+$/, '');
const ANON_KEY = process.env.SUPABASE_ANON_KEY ?? '';
const CLEANUP = process.argv.includes('--cleanup');

/** Every row this script writes carries this in its notes, so it can find them again. */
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

/** Rounds to paise, the way numeric(14,2) will store it. */
const round2 = (n) => Math.round(n * 100) / 100;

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
      `this account is "${profile.role}"; seeding needs a superuser (expenses are written by superusers only)`,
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

const LABOUR_NAME = `${TAG} Ramesh`;
const OT_RATE = 100;
const BASE_SALARY = 1000;

/** A labour for the salary-category rows, created as the app creates one. */
async function ensureLabour(token, quarryId) {
  const existing = must(
    await rest(
      `/labour?select=id,name&name=eq.${encodeURIComponent(LABOUR_NAME)}`,
      { token },
    ),
    'looking for the seeded labour',
  );
  if (existing.length > 0) {
    console.log(`# labour ready: ${LABOUR_NAME} (existing)`);
    return existing[0];
  }
  const created = must(
    await rest('/labour', {
      token,
      method: 'POST',
      prefer: 'return=representation',
      body: {
        id: randomUUID(),
        quarry_id: quarryId,
        name: LABOUR_NAME,
        phone: '9000000009',
        salary: BASE_SALARY,
        ot_hours: 0,
        ot_rate: OT_RATE,
      },
    }),
    `creating ${LABOUR_NAME}`,
  );
  console.log(`# labour ready: ${LABOUR_NAME} (created)`);
  return Array.isArray(created) ? created[0] : created;
}

function buildPlan(labour) {
  const plan = [];
  const add = (row) => plan.push(row);

  // 54 everyday expenses over 18 days, three a day, cycling through the plain
  // and hourly categories. 54 > 2 x 20, so the list needs three pages.
  const cycle = ['fuel', 'spare', 'food', 'tipper', 'jcb', 'others'];
  let i = 0;
  for (let day = 1; day <= 18; day++) {
    for (let slot = 0; slot < 3; slot++) {
      const category = cycle[i % cycle.length];
      const at = istInstant(2026, 11, day, 9 + slot * 4, 15);
      const hourly = category === 'tipper' || category === 'jcb';
      const hours = hourly ? 2 + (i % 4) : 0;
      const hourlyRate = hourly ? 400 : 0;
      add({
        category,
        title: `routine ${String(i).padStart(3, '0')}`,
        // Hourly categories: amount = hours x hourly_rate, as the app resolves it.
        amount: hourly ? hours * hourlyRate : 150 + i * 10,
        hours,
        hourly_rate: hourlyRate,
        spent_at: at,
        notes: `${TAG} routine`,
      });
      i++;
    }
  }

  // Two expenses on the same instant: on the phone they must keep a stable
  // order and must not swap or vanish when the next page loads.
  const tie = istInstant(2026, 11, 7, 16, 0);
  add({
    category: 'fuel',
    title: 'same-instant A',
    amount: 1111,
    spent_at: tie,
    notes: `${TAG} tie`,
  });
  add({
    category: 'fuel',
    title: 'same-instant B',
    amount: 2222,
    spent_at: tie,
    notes: `${TAG} tie`,
  });

  // The date-boundary case: 23:50 IST belongs to the 19th, not the 20th...
  add({
    category: 'others',
    title: 'late night 23:50 IST',
    amount: 3333,
    spent_at: istInstant(2026, 11, 19, 23, 50),
    notes: `${TAG} boundary`,
  });
  // ...and one just after midnight, which must fall on the 20th.
  add({
    category: 'others',
    title: 'just after midnight',
    amount: 4444,
    spent_at: istInstant(2026, 11, 20, 0, 10),
    notes: `${TAG} boundary`,
  });

  // Padhaar: goods on credit, amount = quantity x rate, exactly as the form
  // resolves it (Expense.computeAmount). The server stores amount as given and
  // the totals sum amount, so these must stay consistent.
  for (const [qty, rate, day, what] of [
    [4, 250, 12, 'cement bags'],
    [2.5, 120, 13, 'steel rods'],
    [10, 75.5, 14, 'sand loads'],
  ]) {
    add({
      category: 'padhaar',
      title: '',
      amount: round2(qty * rate),
      quantity: qty,
      rate,
      spent_at: istInstant(2026, 11, day, 11, 0),
      notes: `${TAG} padhaar ${what}`,
    });
  }

  // Salary: one with overtime (base + 2h x OT rate), one plain. Each is mirrored
  // into the labour's salary history by the server trigger.
  add({
    category: 'salary',
    title: labour.name,
    amount: BASE_SALARY + 2 * OT_RATE,
    hours: 0,
    hourly_rate: OT_RATE,
    ot_hours: 2,
    labour_id: labour.id,
    spent_at: istInstant(2026, 11, 15, 10, 0),
    notes: `${TAG} salary with OT`,
  });
  add({
    category: 'salary',
    title: labour.name,
    amount: BASE_SALARY,
    hourly_rate: OT_RATE,
    ot_hours: 0,
    labour_id: labour.id,
    spent_at: istInstant(2026, 11, 16, 10, 0),
    notes: `${TAG} salary plain`,
  });

  // Two things worth searching for.
  add({
    category: 'fuel',
    title: 'Diesel advance',
    amount: 5555,
    spent_at: istInstant(2026, 11, 10, 11, 0),
    notes: `${TAG} search target`,
  });
  add({
    category: 'spare',
    title: '',
    amount: 6666,
    spent_at: istInstant(2026, 11, 11, 11, 0),
    notes: `${TAG} tyre puncture repair`,
  });

  return plan;
}

async function seed(token, quarry) {
  const labour = await ensureLabour(token, quarry.id);
  const plan = buildPlan(labour);

  console.log(`# recording ${plan.length} expenses...`);
  let done = 0;
  // Batches of 10, each a plain insert exactly like SupabaseDataSource sends.
  for (let start = 0; start < plan.length; start += 10) {
    const batch = plan.slice(start, start + 10).map((row) => ({
      id: randomUUID(),
      quarry_id: quarry.id,
      category: row.category,
      title: row.title ?? '',
      amount: row.amount,
      hours: row.hours ?? 0,
      hourly_rate: row.hourly_rate ?? 0,
      notes: row.notes,
      spent_at: row.spent_at.toISOString(),
      labour_id: row.labour_id ?? null,
      ot_hours: row.ot_hours ?? 0,
      quantity: row.quantity ?? null,
      rate: row.rate ?? null,
    }));
    must(
      await rest('/expenses', { token, method: 'POST', body: batch }),
      `inserting expenses ${start + 1}-${start + batch.length}`,
    );
    done += batch.length;
    console.log(`#   ${done}/${plan.length}`);
  }

  const total = plan.reduce((s, p) => s + p.amount, 0);
  const byCategory = new Map();
  for (const p of plan) {
    const c = byCategory.get(p.category) ?? { n: 0, sum: 0 };
    c.n += 1;
    c.sum += p.amount;
    byCategory.set(p.category, c);
  }

  console.log(`\n# seeded ${done} expenses, ${money(total)} in total`);
  console.log('# by category (count / total):');
  for (const [category, c] of [...byCategory.entries()].sort()) {
    console.log(`#   ${category.padEnd(8)} ${String(c.n).padStart(3)}  ${money(c.sum)}`);
  }
  console.log(
    '# the Expenses screen should show that count and that total, unfiltered',
  );
  console.log(
    '# (assuming the quarry had no other expenses; otherwise compare the difference)',
  );
}

// ── Cleanup ─────────────────────────────────────────────────────────────────

async function cleanup(token) {
  const rows = must(
    await rest(
      `/expenses?select=id,amount&notes=like.${encodeURIComponent(`${TAG}%`)}`,
      { token },
    ),
    'listing seeded expenses',
  );
  if (rows.length === 0) {
    console.log('# nothing to clean up');
    return;
  }
  console.log(`# soft-deleting ${rows.length} seeded expenses...`);
  for (const row of rows) {
    const res = await call('/rest/v1/rpc/soft_delete_expense', {
      token,
      method: 'POST',
      body: { p_id: row.id },
    });
    must(res, `soft_delete_expense ${row.id}`);
  }
  console.log(
    '# done — they are in Recently Deleted, as a delete from the detail page would leave them.',
  );
  console.log(
    `# the seeded labour "${LABOUR_NAME}" was left in place if you want to remove it by hand.`,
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
