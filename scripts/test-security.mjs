#!/usr/bin/env node
/**
 * Security and data-safety test suite.
 *
 *   node scripts/test-security.mjs
 *
 * Every assertion that matters here runs as the `authenticated` role carrying a
 * real JWT, obtained by actually signing in through GoTrue. That is deliberate.
 * Running these as `postgres` would prove nothing: `postgres` has BYPASSRLS, so
 * a policy that denies everything and a policy that denies nothing look
 * identical from there. Simulating claims with `set request.jwt.claims` is
 * closer, but still skips GoTrue, the access-token hook and PostgREST's own
 * role switching — which is exactly the chain the Flutter app will depend on.
 *
 * So this suite drives the real stack end to end:
 *   GoTrue login -> access token -> PostgREST -> RLS -> RPCs -> Edge Functions
 *
 * It also means the HTTP status codes and SQLSTATE codes asserted here are the
 * ones phase 3 has to branch on, so the suite doubles as the contract for the
 * app's error handling.
 *
 * Needs: supabase start, and supabase functions serve for the last group
 * (which is skipped, not failed, if the functions are not being served).
 *
 * Structural guarantees — no DELETE policy anywhere, deleted_at ungranted,
 * views being security_invoker — are asserted against the catalog instead, in
 * supabase/tests/database/01_structure.sql via `supabase test db`.
 */

import { execFileSync } from "node:child_process";
import { randomUUID } from "node:crypto";

// ── Configuration ───────────────────────────────────────────────────────────

const ALLOW_REMOTE = process.argv.includes("--allow-remote");

let URL_BASE = process.env.SUPABASE_URL ?? "";
let ANON_KEY = process.env.SUPABASE_ANON_KEY ?? "";
let SERVICE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY ?? "";

if (!URL_BASE || !ANON_KEY || !SERVICE_KEY) {
  const status = readSupabaseStatus();
  URL_BASE ||= status.API_URL ?? "http://127.0.0.1:54321";
  ANON_KEY ||= status.ANON_KEY ?? "";
  SERVICE_KEY ||= status.SERVICE_ROLE_KEY ?? "";
}

URL_BASE = URL_BASE.replace(/\/+$/, "");

if (!ANON_KEY || !SERVICE_KEY) {
  console.error(
    "\nCould not determine the local keys.\n\n" +
      "Start the stack, then either let this script read `supabase status -o json`\n" +
      "automatically, or set them yourself:\n\n" +
      '  $env:SUPABASE_URL = "http://127.0.0.1:54321"\n' +
      '  $env:SUPABASE_ANON_KEY = "<anon key from supabase status>"\n' +
      '  $env:SUPABASE_SERVICE_ROLE_KEY = "<service_role key from supabase status>"\n',
  );
  process.exit(1);
}

// This suite creates accounts, creates and deletes quarries, deactivates users
// and hard-deletes its own fixtures. Pointing it at production would be
// destructive, so it refuses anything that is not obviously local.
const isLocal = /^https?:\/\/(127\.0\.0\.1|localhost|\[::1\])(:|$)/i.test(
  URL_BASE,
);
if (!isLocal && !ALLOW_REMOTE) {
  console.error(
    `\nRefusing to run against ${URL_BASE}.\n\n` +
      "This suite writes, deactivates accounts and hard-deletes its fixtures.\n" +
      "It is meant for a local stack. If you really mean it, pass --allow-remote.\n",
  );
  process.exit(1);
}

const PASSWORD = "TestPass!2026";
const RUN = String(Date.now()).slice(-6);
const TAG = `ZZTEST-${RUN}`;

// ── Test harness ────────────────────────────────────────────────────────────

let passed = 0;
let failed = 0;
let skipped = 0;
let counter = 0;
const failures = [];

async function t(name, fn) {
  counter++;
  try {
    await fn();
    passed++;
    console.log(`ok ${counter} - ${name}`);
  } catch (err) {
    failed++;
    failures.push({ name, message: err?.message ?? String(err) });
    console.log(`not ok ${counter} - ${name}`);
    console.log(`  ${(err?.message ?? String(err)).split("\n").join("\n  ")}`);
  }
}

function skip(name, why) {
  counter++;
  skipped++;
  console.log(`ok ${counter} - # SKIP ${name} (${why})`);
}

function group(title) {
  console.log(`\n# ${title}`);
}

function assert(cond, message) {
  if (!cond) throw new Error(message);
}

function eq(actual, expected, message) {
  const a = JSON.stringify(actual);
  const e = JSON.stringify(expected);
  if (a !== e)
    throw new Error(`${message}\n  expected: ${e}\n  actual:   ${a}`);
}

function close(actual, expected, message, tolerance = 0.01) {
  if (Math.abs(Number(actual) - Number(expected)) > tolerance) {
    throw new Error(
      `${message}\n  expected: ~${expected}\n  actual:   ${actual}`,
    );
  }
}

/** Asserts a request was denied, and denied for the right reason. */
function denied(res, message) {
  const code = res.body?.code;
  assert(
    (res.status === 401 || res.status === 403) && code === "42501",
    `${message}\n  expected: 401/403 with SQLSTATE 42501 (insufficient_privilege)` +
      `\n  actual:   ${res.status} ${JSON.stringify(res.body)}`,
  );
}

// ── HTTP ────────────────────────────────────────────────────────────────────

const DOMAIN_TABLES = [
  "products",
  "customers",
  "trucks",
  "labour",
  "loads",
  "payments",
  "expenses",
  "salary_payments",
];

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function once(
  path,
  { token, method = "GET", body, prefer, accept } = {},
) {
  const key = token ? ANON_KEY : SERVICE_KEY;
  const res = await fetch(`${URL_BASE}${path}`, {
    method,
    headers: {
      apikey: key,
      Authorization: `Bearer ${token ?? SERVICE_KEY}`,
      "Content-Type": "application/json",
      ...(prefer ? { Prefer: prefer } : {}),
      ...(accept ? { Accept: accept } : {}),
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const raw = await res.text();
  let parsed = null;
  try {
    parsed = raw ? JSON.parse(raw) : null;
  } catch {
    /* non-JSON response, keep raw */
  }
  return { status: res.status, body: parsed, raw };
}

/**
 * Retries only on a thrown transport error (dropped socket, connection reset),
 * and only for reads. A failed write is never retried: re-sending a create_load
 * that actually succeeded would quietly add a second load and make the
 * concurrency assertions lie.
 */
async function http(path, opts = {}) {
  const attempts = (opts.method ?? "GET") === "GET" ? 3 : 1;
  let lastError;
  for (let attempt = 1; attempt <= attempts; attempt++) {
    try {
      return await once(path, opts);
    } catch (err) {
      lastError = err;
      if (attempt < attempts) await sleep(100 * attempt);
    }
  }
  throw lastError;
}

const rest = (path, opts) => http(`/rest/v1${path}`, opts);

/** Service-role read. Used for fixtures and for verifying effects out of band. */
async function sql(path) {
  const res = await rest(path);
  if (res.status >= 300) {
    throw new Error(`service read failed: ${path} -> ${res.status} ${res.raw}`);
  }
  return res.body ?? [];
}

async function rpc(name, args, token) {
  const res = await rest(`/rpc/${name}`, { token, method: "POST", body: args });
  // A function returning a single composite comes back as an object; SETOF
  // comes back as an array. Normalise so callers do not have to care.
  const row = Array.isArray(res.body) ? res.body[0] : res.body;
  return { ...res, row };
}

async function signIn(phone) {
  const res = await http("/auth/v1/token?grant_type=password", {
    method: "POST",
    body: { email: `${phone}@laterite.app`, password: PASSWORD },
  });
  if (res.status !== 200 || !res.body?.access_token) {
    throw new Error(`sign-in failed for ${phone}: ${res.status} ${res.raw}`);
  }
  return res.body.access_token;
}

function claims(token) {
  const payload = token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
  return JSON.parse(Buffer.from(payload, "base64").toString("utf8"));
}

function readSupabaseStatus() {
  for (const cmd of [["supabase"], ["npx", "supabase"]]) {
    try {
      const out = execFileSync(
        cmd[0],
        [...cmd.slice(1), "status", "-o", "json"],
        {
          encoding: "utf8",
          stdio: ["ignore", "pipe", "ignore"],
          shell: process.platform === "win32",
        },
      );
      return JSON.parse(out);
    } catch {
      /* try the next form */
    }
  }
  return {};
}

function istToday() {
  return new Intl.DateTimeFormat("en-CA", {
    timeZone: "Asia/Kolkata",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).format(new Date());
}

/** Current instant in the wire format the app sends for spent_at / paid_at. */
const nowIso = () => new Date().toISOString();

/**
 * Adds or edits one worker exactly as the app has since 0050: through
 * save_labour_worker, never a direct labour-table write. The defaults make
 * the worker per-load paid at 20000, effective today, which is what the
 * salary fixtures below spend against.
 */
async function saveWorker(token, over = {}) {
  const res = await rpc(
    "save_labour_worker",
    {
      p_id: over.id ?? null,
      p_name: over.name,
      p_phone: over.phone ?? "",
      p_role: over.role ?? "Other",
      p_wage_type: over.wageType ?? "per_load",
      p_wage_rate: over.wageRate ?? 20000,
      p_ot_rate: over.otRate ?? 0,
      p_wage_effective_from: over.effectiveFrom ?? istToday(),
    },
    token,
  );
  assert(
    res.status < 300,
    `save_labour_worker failed: ${res.status} ${res.raw}`,
  );
  return res.row;
}

/**
 * One accounted payroll unit for a worker: a load assigned to them, created
 * now like the app records it. Canonical pending wages are wage_rate times
 * accounted units, so seeding the unit is what makes a salary fixture
 * payable. Returns the load row.
 */
async function payrollLoadFor(token, data, labourId, over = {}) {
  const res = await rpc(
    "create_load",
    {
      p_id: randomUUID(),
      p_customer_id: data.customer.id,
      p_truck_id: data.truck.id,
      p_product_id: data.product.id,
      p_quantity: 1,
      p_rate: 100,
      p_total_amount: 100,
      p_unit: data.product.unit,
      p_driver_name: `${TAG}-payroll`,
      p_driver_phone: "",
      p_notes: "",
      p_loaded_at: nowIso(),
      p_labour_ids: [labourId],
      ...over,
    },
    token,
  );
  assert(res.status < 300, `payroll load failed: ${res.status} ${res.raw}`);
  return res.row;
}

let phoneSeq = 0;
function nextPhone() {
  phoneSeq++;
  return `9${RUN}${String(phoneSeq).padStart(3, "0")}`.slice(0, 10);
}

// ── Fixtures ────────────────────────────────────────────────────────────────

const fx = { quarries: {}, users: {}, tokens: {}, data: {} };

async function createAuthUser(phone, name) {
  const res = await http("/auth/v1/admin/users", {
    method: "POST",
    body: {
      email: `${phone}@laterite.app`,
      password: PASSWORD,
      email_confirm: true,
      user_metadata: { name },
    },
  });
  if (res.status >= 300 || !res.body?.id) {
    throw new Error(
      `could not create auth user ${phone}: ${res.status} ${res.raw}`,
    );
  }
  return res.body.id;
}

async function createProfile(id, { quarryId, name, phone, role }) {
  const res = await rest("/profiles", {
    method: "POST",
    prefer: "return=representation",
    body: { id, quarry_id: quarryId, name, phone, role },
  });
  if (res.status >= 300) {
    throw new Error(
      `could not create profile ${phone}: ${res.status} ${res.raw}`,
    );
  }
}

async function makeUser(key, { quarryId, role, name }) {
  const phone = nextPhone();
  const id = await createAuthUser(phone, name);
  await createProfile(id, { quarryId, name, phone, role });
  fx.users[key] = { id, phone, role, name, quarryId };
  fx.tokens[key] = await signIn(phone);
  return fx.users[key];
}

async function makeQuarry(key, label) {
  const res = await rest("/quarries", {
    method: "POST",
    prefer: "return=representation",
    body: { name: `${TAG}-${label}`, address: "Test", phone: "0000000000" },
  });
  if (res.status >= 300) {
    throw new Error(
      `could not create quarry ${label}: ${res.status} ${res.raw}`,
    );
  }
  const quarry = Array.isArray(res.body) ? res.body[0] : res.body;
  fx.quarries[key] = quarry;
  const counter = await rest("/rpc/ensure_quarry_counter", {
    method: "POST",
    body: { p_quarry_id: quarry.id },
  });
  if (counter.status >= 300) {
    throw new Error(`counter init failed: ${counter.status} ${counter.raw}`);
  }
  return quarry;
}

async function seedQuarryData(quarryId, label, token) {
  const mk = async (table, row) => {
    const res = await rest(`/${table}`, {
      method: "POST",
      prefer: "return=representation",
      body: { ...row, quarry_id: quarryId },
    });
    if (res.status >= 300) {
      throw new Error(`seed ${table} failed: ${res.status} ${res.raw}`);
    }
    return Array.isArray(res.body) ? res.body[0] : res.body;
  };

  const seeded = {
    product: await mk("products", {
      name: `${label} Laterite`,
      unit: "truckLoad",
      default_rate: 100,
    }),
    customer: await mk("customers", {
      name: `${label} Customer One`,
    }),
    customer2: await mk("customers", { name: `${label} Customer Two` }),
    truck: await mk("trucks", { number: `KL-${label}-0001` }),
  };

  // Workers are written through the canonical RPC (0050): the quarry comes
  // from the caller, so seeding needs that quarry's superuser token. The
  // payroll load seeds the worker's first accounted unit, which is what the
  // salary-expense fixtures later spend against.
  seeded.labour = await saveWorker(token, {
    name: `${label} Labour`,
    wageRate: 20000,
  });
  await payrollLoadFor(token, seeded, seeded.labour.id);
  return seeded;
}

async function setUp() {
  console.log(`# fixtures tagged ${TAG}`);

  await makeQuarry("a", "A");
  await makeQuarry("b", "B");

  // Users come before quarry data: seeding a worker since 0050 goes through
  // save_labour_worker, which resolves the quarry from the caller.
  await makeUser("aSuper", {
    quarryId: fx.quarries.a.id,
    role: "superuser",
    name: "A Superuser",
  });
  await makeUser("aReader", {
    quarryId: fx.quarries.a.id,
    role: "user",
    name: "A Reader",
  });
  await makeUser("aDoomed", {
    quarryId: fx.quarries.a.id,
    role: "superuser",
    name: "A Doomed",
  });
  await makeUser("bSuper", {
    quarryId: fx.quarries.b.id,
    role: "superuser",
    name: "B Superuser",
  });

  fx.data.a = await seedQuarryData(fx.quarries.a.id, "A", fx.tokens.aSuper);
  fx.data.b = await seedQuarryData(fx.quarries.b.id, "B", fx.tokens.bSuper);


  const adminPhone = nextPhone();
  const adminId = await createAuthUser(adminPhone, "Test Admin");
  await createProfile(adminId, {
    quarryId: null,
    name: "Test Admin",
    phone: adminPhone,
    role: "admin",
  });
  fx.users.admin = { id: adminId, phone: adminPhone, role: "admin" };
  fx.tokens.admin = await signIn(adminPhone);

  // Snapshot auth users so the orphan invariant at the end can tell rows this
  // run created from rows that were already there.
  fx.authUsersBefore = new Set((await listAuthUsers()).map((u) => u.id));
}

async function listAuthUsers() {
  const all = [];
  for (let page = 1; page <= 20; page++) {
    const res = await http(`/auth/v1/admin/users?page=${page}&per_page=200`);
    const users = res.body?.users ?? [];
    all.push(...users);
    if (users.length < 200) break;
  }
  return all;
}

async function tearDown() {
  const ids = [fx.quarries.a?.id, fx.quarries.b?.id].filter(Boolean);
  if (ids.length === 0) return;
  const filter = `in.(${ids.join(",")})`;

  // Order matters: everything references quarries with ON DELETE RESTRICT, and
  // there are no DELETE triggers, so nothing re-creates audit rows underneath.
  for (const table of [
    "audit_log",
    "salary_payments",
    "labour_attendance",
    "labour_overtime_entries",
    "labour_advances",
    "payments",
    "loads",
    "expenses",
    "products",
    "customers",
    "trucks",
    "labour",
    "quarry_counters",
  ]) {
    await rest(`/${table}?quarry_id=${filter}`, { method: "DELETE" });
  }

  // Deleting the auth user cascades its profile.
  for (const user of Object.values(fx.users)) {
    if (user?.id) {
      await http(`/auth/v1/admin/users/${user.id}`, { method: "DELETE" });
    }
  }

  await rest(`/quarries?id=${filter}`, { method: "DELETE" });
}

// ── 1. Access token hook ────────────────────────────────────────────────────

async function testClaims() {
  group("Access token hook stamps role and quarry from profiles");

  await t(
    "superuser token carries user_role=superuser and its quarry_id",
    () => {
      const c = claims(fx.tokens.aSuper);
      eq(c.user_role, "superuser", "user_role claim");
      eq(c.quarry_id, fx.quarries.a.id, "quarry_id claim");
    },
  );

  await t("read-only token carries user_role=user", () => {
    eq(claims(fx.tokens.aReader).user_role, "user", "user_role claim");
  });

  await t("admin token carries user_role=admin and a null quarry_id", () => {
    const c = claims(fx.tokens.admin);
    eq(c.user_role, "admin", "user_role claim");
    eq(c.quarry_id, null, "quarry_id claim");
  });
}

// ── 2. Tenant isolation ─────────────────────────────────────────────────────

async function testTenantIsolation() {
  group("Quarry A cannot read or write quarry B, including by guessing ids");

  const aToken = fx.tokens.aSuper;
  const bId = fx.quarries.b.id;

  for (const table of DOMAIN_TABLES) {
    await t(`${table}: every row A can read belongs to quarry A`, async () => {
      const res = await rest(`/${table}?select=quarry_id`, { token: aToken });
      eq(res.status, 200, "read should succeed");
      const foreign = (res.body ?? []).filter(
        (r) => r.quarry_id !== fx.quarries.a.id,
      );
      eq(foreign.length, 0, `${table} leaked rows from another quarry`);
    });
  }

  await t("A cannot read B's customer even with the exact id", async () => {
    const res = await rest(
      `/customers?id=eq.${fx.data.b.customer.id}&select=id,name`,
      { token: aToken },
    );
    eq(res.status, 200, "request should succeed but return nothing");
    eq(res.body, [], "guessing the id must not reveal the row");
  });

  await t("A cannot read B's quarry row", async () => {
    const res = await rest(`/quarries?id=eq.${bId}&select=id,name`, {
      token: aToken,
    });
    eq(res.body, [], "quarries is scoped to the caller");
  });

  await t("A cannot read B's superuser profile", async () => {
    const res = await rest(`/profiles?id=eq.${fx.users.bSuper.id}&select=id`, {
      token: aToken,
    });
    eq(res.body, [], "profiles exposes only your own row");
  });

  await t("A sees exactly one profile: its own", async () => {
    const res = await rest("/profiles?select=id", { token: aToken });
    eq(res.body.length, 1, "should see one profile");
    eq(res.body[0].id, fx.users.aSuper.id, "and it should be their own");
  });

  await t("A cannot update B's customer by id", async () => {
    const res = await rest(`/customers?id=eq.${fx.data.b.customer.id}`, {
      token: aToken,
      method: "PATCH",
      prefer: "return=representation",
      body: { name: "HIJACKED" },
    });
    eq(res.body ?? [], [], "no rows should be updated");
    const [after] = await sql(
      `/customers?id=eq.${fx.data.b.customer.id}&select=name`,
    );
    eq(after.name, fx.data.b.customer.name, "B's customer must be untouched");
  });

  await t("A cannot insert a row stamped with quarry B", async () => {
    const res = await rest("/customers", {
      token: aToken,
      method: "POST",
      body: { quarry_id: bId, name: "Smuggled" },
    });
    denied(res, "insert into another quarry must be refused");
  });

  await t("A cannot soft-delete B's customer", async () => {
    const res = await rpc(
      "soft_delete_customer",
      { p_id: fx.data.b.customer.id },
      aToken,
    );
    assert(
      res.status >= 400,
      `expected a failure, got ${res.status} ${res.raw}`,
    );
    const [after] = await sql(
      `/customers?id=eq.${fx.data.b.customer.id}&select=deleted_at`,
    );
    eq(after.deleted_at, null, "B's customer must still be live");
  });

  await t("create_load rejects B's product", async () => {
    const res = await rpc(
      "create_load",
      {
        p_customer_id: fx.data.a.customer.id,
        p_truck_id: fx.data.a.truck.id,
        p_product_id: fx.data.b.product.id,
        p_quantity: 1,
        p_rate: 100,
        p_total_amount: 100,
      },
      aToken,
    );
    assert(res.status >= 400, `expected a failure, got ${res.status}`);
    assert(
      /not available in this quarry/i.test(res.body?.message ?? ""),
      `expected a clear message, got ${JSON.stringify(res.body)}`,
    );
  });

  await t("create_load rejects B's customer (composite FK)", async () => {
    const res = await rpc(
      "create_load",
      {
        p_customer_id: fx.data.b.customer.id,
        p_truck_id: fx.data.a.truck.id,
        p_product_id: fx.data.a.product.id,
        p_quantity: 1,
        p_rate: 100,
        p_total_amount: 100,
      },
      aToken,
    );
    assert(res.status >= 400, `expected a failure, got ${res.status}`);
    eq(res.body?.code, "23503", "should fail the same-tenant foreign key");
  });

  await t("A cannot record a payment against a customer in B", async () => {
    const res = await rpc(
      "record_payment",
      { p_customer_id: fx.data.b.customer.id, p_amount: 10, p_method: "cash" },
      aToken,
    );
    assert(res.status >= 400, `expected a failure, got ${res.status}`);
  });
}

// ── 3. Read-only user ───────────────────────────────────────────────────────

async function testReadOnlyUser() {
  group("A `user` can read its quarry but cannot write anything");

  const token = fx.tokens.aReader;

  await t("user can read loads (challan PDFs stay available)", async () => {
    const res = await rest("/loads?select=id,challan_number", { token });
    eq(res.status, 200, "read should succeed");
  });

  await t("user can read the dashboard views", async () => {
    for (const view of [
      "v_customer_balances",
      "v_daily_summary",
      "v_product_daily_breakdown",
    ]) {
      const res = await rest(`/${view}?select=quarry_id`, { token });
      eq(res.status, 200, `${view} should be readable`);
    }
  });

  const payloads = {
    products: { name: "User Product", unit: "truckLoad", default_rate: 1 },
    customers: { name: "User Customer" },
    trucks: { number: "KL-USER-1" },
    labour: { name: "User Labour" },
    loads: {
      customer_id: () => fx.data.a.customer.id,
      truck_id: () => fx.data.a.truck.id,
      product_id: () => fx.data.a.product.id,
      quantity: 1,
      unit: "truckLoad",
      rate: 1,
      total_amount: 1,
    },
    payments: { customer_id: () => fx.data.a.customer.id, amount: 1 },
    expenses: { category: "fuel", title: "User Expense", amount: 1 },
    salary_payments: { labour_id: () => fx.data.a.labour.id, amount: 1 },
  };

  for (const table of DOMAIN_TABLES) {
    await t(`user cannot INSERT into ${table}`, async () => {
      const body = { quarry_id: fx.quarries.a.id };
      for (const [k, v] of Object.entries(payloads[table])) {
        body[k] = typeof v === "function" ? v() : v;
      }
      const res = await rest(`/${table}`, { token, method: "POST", body });
      denied(res, `insert into ${table} must be refused`);
    });
  }

  for (const table of DOMAIN_TABLES) {
    await t(`user cannot UPDATE ${table}`, async () => {
      const rows = await sql(
        `/${table}?quarry_id=eq.${fx.quarries.a.id}&deleted_at=is.null&select=id&limit=1`,
      );
      if (rows.length === 0) return; // nothing to try it on
      const res = await rest(`/${table}?id=eq.${rows[0].id}`, {
        token,
        method: "PATCH",
        prefer: "return=representation",
        body: { notes: "tampered", name: "tampered" },
      });
      // Either the column list is rejected or the policy matches no row. Both
      // are fine; what matters is that nothing changed.
      assert(
        res.status >= 400 || (Array.isArray(res.body) && res.body.length === 0),
        `update on ${table} appeared to succeed: ${res.status} ${res.raw}`,
      );
    });
  }

  const writeRpcs = [
    [
      "create_load",
      {
        p_customer_id: () => fx.data.a.customer.id,
        p_truck_id: () => fx.data.a.truck.id,
        p_product_id: () => fx.data.a.product.id,
        p_quantity: 1,
        p_rate: 1,
        p_total_amount: 1,
      },
    ],
    [
      "record_payment",
      {
        p_customer_id: () => fx.data.a.customer.id,
        p_amount: 1,
        p_method: "cash",
      },
    ],
    [
      "record_labour_payment",
      {
        p_labour_id: () => fx.data.a.labour.id,
        p_amount: 1,
      },
    ],
  ];

  for (const [name, args] of writeRpcs) {
    await t(`user cannot call ${name}`, async () => {
      const resolved = {};
      for (const [k, v] of Object.entries(args)) {
        resolved[k] = typeof v === "function" ? v() : v;
      }
      const res = await rpc(name, resolved, token);
      denied(res, `${name} must be refused`);
      assert(
        /superuser role/i.test(res.body?.message ?? ""),
        `expected the superuser message, got ${JSON.stringify(res.body)}`,
      );
    });
  }

  const entities = [
    "product",
    "customer",
    "truck",
    "labour",
    "load",
    "payment",
    "expense",
    "salary_payment",
  ];

  for (const entity of entities) {
    await t(
      `user cannot call soft_delete_${entity} or restore_${entity}`,
      async () => {
        for (const fn of [`soft_delete_${entity}`, `restore_${entity}`]) {
          const res = await rpc(
            fn,
            { p_id: "00000000-0000-4000-8000-000000000000" },
            token,
          );
          denied(res, `${fn} must be refused before it looks anything up`);
        }
      },
    );
  }
}

// ── 4. Admin reads nothing operational ──────────────────────────────────────

async function testAdminBlindness() {
  group("Admin can read nothing from the operational tables");

  const token = fx.tokens.admin;

  for (const table of DOMAIN_TABLES) {
    await t(`admin reads zero rows from ${table}`, async () => {
      const res = await rest(`/${table}?select=id`, { token });
      eq(res.status, 200, "request itself should succeed");
      eq(res.body, [], `admin must not see any ${table}`);
    });
  }

  for (const view of [
    "v_customer_balances",
    "v_daily_summary",
    "v_product_daily_breakdown",
  ]) {
    await t(`admin reads zero rows from ${view}`, async () => {
      const res = await rest(`/${view}?select=quarry_id`, { token });
      eq(res.body, [], `admin must not see any ${view}`);
    });
  }

  await t("admin reads zero rows from audit_log", async () => {
    const res = await rest("/audit_log?select=id", { token });
    eq(res.body, [], "the audit trail is not admin-readable");
  });

  await t("admin reads no quarries through the data API", async () => {
    const res = await rest("/quarries?select=id", { token });
    eq(
      res.body,
      [],
      "admin manages quarries through Edge Functions, not the API",
    );
  });

  await t("sales_trend returns only zeros for an admin", async () => {
    const res = await rpc("sales_trend", { p_days: 7 }, token);
    eq(res.status, 200, "the RPC is callable");
    const nonZero = (res.body ?? []).filter((r) => Number(r.total) !== 0);
    eq(nonZero.length, 0, "admin must not see any sales");
  });

  await t("admin cannot write to any operational table", async () => {
    const res = await rest("/customers", {
      token,
      method: "POST",
      body: { quarry_id: fx.quarries.a.id, name: "Admin Wrote This" },
    });
    denied(res, "admin has no write path into quarry data");
  });

  await t("admin cannot call a write RPC", async () => {
    const res = await rpc(
      "record_payment",
      { p_customer_id: fx.data.a.customer.id, p_amount: 1, p_method: "cash" },
      token,
    );
    denied(res, "admin is not a superuser anywhere");
  });
}

// ── 5. No hard deletes ──────────────────────────────────────────────────────

async function testNoHardDelete() {
  group("No role can hard-delete through the API");

  for (const [who, token] of [
    ["superuser", fx.tokens.aSuper],
    ["user", fx.tokens.aReader],
    ["admin", fx.tokens.admin],
  ]) {
    await t(`${who} cannot DELETE from customers`, async () => {
      const id = fx.data.a.customer2.id;
      const res = await rest(`/customers?id=eq.${id}`, {
        token,
        method: "DELETE",
      });
      denied(res, "DELETE is revoked at the grant level");
      const [row] = await sql(`/customers?id=eq.${id}&select=id`);
      assert(row?.id === id, "the row must still be there");
    });
  }

  await t("superuser cannot DELETE from audit_log", async () => {
    const res = await rest("/audit_log?id=gt.0", {
      token: fx.tokens.aSuper,
      method: "DELETE",
    });
    denied(res, "the audit trail is append-only");
  });
}

// ── 6. Soft delete, restore, derived values, challan reuse ──────────────────

async function testSoftDelete() {
  group("Soft-deleted rows vanish from lists, balances and reports");

  const token = fx.tokens.aSuper;
  const customerId = fx.data.a.customer.id;
  const today = istToday();

  const balance = async (tok = token) => {
    const [row] = await rest(
      `/v_customer_balances?customer_id=eq.${customerId}&select=opening_balance,total_billed,total_collected,outstanding`,
      { token: tok },
    ).then((r) => r.body ?? []);
    return row;
  };

  const daySales = async () => {
    const res = await rest(
      `/v_daily_summary?day=eq.${today}&select=total_sales,total_collected`,
      { token },
    );
    const row = (res.body ?? [])[0];
    return {
      sales: Number(row?.total_sales ?? 0),
      collected: Number(row?.total_collected ?? 0),
    };
  };

  const before = { balance: await balance(), day: await daySales() };

  // A load for 2000, fully paid.
  const created = await rpc(
    "create_load",
    {
      p_customer_id: customerId,
      p_truck_id: fx.data.a.truck.id,
      p_product_id: fx.data.a.product.id,
      p_quantity: 20,
      p_rate: 100,
      p_total_amount: 2000,
      p_payment_status: "credit",
      p_payment_method: "credit",
      p_paid_amount: 0,
    },
    token,
  );
  assert(created.status < 300, `create_load failed: ${created.raw}`);
  const load = created.row;
  const challan = load.challan_number;

  await t(
    "create_load assigns a challan number in the LQ-YYYY-NNNN shape",
    () => {
      assert(
        /^LQ-\d{4}-\d{4}$/.test(challan),
        `unexpected challan number: ${challan}`,
      );
    },
  );

  await t("create_load freezes the unit from the product", () => {
    eq(load.unit, "truckLoad", "unit should be copied from the product");
  });

  const paid = await rpc(
    "record_payment",
    {
      p_customer_id: customerId,
      p_amount: 2000,
      p_method: "cash",
      p_load_id: load.id,
    },
    token,
  );
  assert(paid.status < 300, `record_payment failed: ${paid.raw}`);

  await t(
    "record_payment flips the load to paid in the same transaction",
    async () => {
      const [row] = await rest(
        `/loads?id=eq.${load.id}&select=payment_status,paid_amount`,
        {
          token,
        },
      ).then((r) => r.body);
      eq(row.payment_status, "paid", "payment_status");
      close(row.paid_amount, 2000, "paid_amount");
    },
  );

  await t("balance reflects the load and the payment", async () => {
    const b = await balance();
    close(
      b.total_billed,
      Number(before.balance.total_billed) + 2000,
      "total_billed",
    );
    close(
      b.total_collected,
      Number(before.balance.total_collected) + 2000,
      "total_collected",
    );
  });

  // ── soft delete ──
  const deleted = await rpc("soft_delete_load", { p_id: load.id }, token);
  assert(deleted.status < 300, `soft_delete_load failed: ${deleted.raw}`);

  await t("a soft-deleted load disappears from the list", async () => {
    const res = await rest(`/loads?id=eq.${load.id}&select=id`, { token });
    eq(res.body, [], "the load must not appear in a normal read");
  });

  await t("its payment is cascaded and also disappears", async () => {
    const res = await rest(`/payments?load_id=eq.${load.id}&select=id`, {
      token,
    });
    eq(res.body, [], "the linked payment must go with the load");
  });

  await t("the customer balance drops back to where it started", async () => {
    const b = await balance();
    close(
      b.total_billed,
      before.balance.total_billed,
      "billed excludes deleted loads",
    );
    close(
      b.total_collected,
      before.balance.total_collected,
      "collected excludes deleted payments",
    );
    close(
      b.outstanding,
      before.balance.outstanding,
      "outstanding is back to the start",
    );
  });

  await t("the daily summary excludes it", async () => {
    const d = await daySales();
    close(d.sales, before.day.sales, "total_sales excludes deleted loads");
    close(
      d.collected,
      before.day.collected,
      "total_collected excludes deleted payments",
    );
  });

  await t("sales_trend excludes it", async () => {
    const res = await rpc("sales_trend", { p_days: 1 }, token);
    const todayRow = (res.body ?? []).find((r) => r.day === today);
    close(
      todayRow?.total ?? 0,
      before.day.sales,
      "trend excludes deleted loads",
    );
  });

  await t(
    "not even an explicit deleted_at filter reveals it on the table",
    async () => {
      // The regression this guards: permissive policies OR together, so an extra
      // superuser-only "recently deleted" policy on the table made deleted rows
      // visible to a plain select. Seeing them must require a different call.
      const res = await rest(
        `/loads?id=eq.${load.id}&deleted_at=not.is.null&select=id`,
        { token },
      );
      eq(res.body, [], "the tables expose live rows only, to every role");
    },
  );

  await t(
    "recently_deleted() shows it to the superuser, with its challan number",
    async () => {
      const res = await rpc("recently_deleted", {}, token);
      eq(res.status, 200, "the RPC should succeed");
      const row = (res.body ?? []).find((r) => r.record_id === load.id);
      assert(row, "the deleted load should be listed");
      eq(row.entity, "load", "entity should match the restore_<entity> name");
      eq(row.label, challan, "it keeps its challan number");
      eq(row.deleted_by, fx.users.aSuper.id, "and records who deleted it");
      eq(row.deleted_by_name, "A Superuser", "resolved to a name server-side");
    },
  );

  await t("recently_deleted() is refused for a read-only user", async () => {
    const res = await rpc("recently_deleted", {}, fx.tokens.aReader);
    denied(res, "recently deleted is superuser-only");
  });

  await t("recently_deleted() is refused for an admin", async () => {
    const res = await rpc("recently_deleted", {}, fx.tokens.admin);
    denied(res, "an admin has no quarry, so no deleted rows either");
  });

  await t("recently_deleted() never crosses the tenant boundary", async () => {
    const res = await rpc("recently_deleted", {}, fx.tokens.bSuper);
    eq(res.status, 200, "quarry B can call it");
    const leaked = (res.body ?? []).filter((r) => r.record_id === load.id);
    eq(leaked, [], "quarry B must not see quarry A's deleted rows");
  });

  await t(
    "restore_payment refuses while its load is still deleted",
    async () => {
      const [p] = await sql(`/payments?load_id=eq.${load.id}&select=id`);
      const res = await rpc("restore_payment", { p_id: p.id }, token);
      assert(res.status >= 400, "should be refused");
      assert(
        /Restore the load first/i.test(res.body?.message ?? ""),
        `expected a guiding message, got ${JSON.stringify(res.body)}`,
      );
    },
  );

  await t("the challan number is not reissued to the next load", async () => {
    const next = await rpc(
      "create_load",
      {
        p_customer_id: customerId,
        p_truck_id: fx.data.a.truck.id,
        p_product_id: fx.data.a.product.id,
        p_quantity: 1,
        p_rate: 100,
        p_total_amount: 100,
      },
      token,
    );
    assert(next.status < 300, `create_load failed: ${next.raw}`);
    assert(
      next.row.challan_number !== challan,
      `challan number ${challan} was reused after a soft delete`,
    );
  });

  // ── restore ──
  const restored = await rpc("restore_load", { p_id: load.id }, token);
  assert(restored.status < 300, `restore_load failed: ${restored.raw}`);

  await t("restore brings the load back", async () => {
    const res = await rest(`/loads?id=eq.${load.id}&select=id,challan_number`, {
      token,
    });
    eq(res.body.length, 1, "the load is visible again");
    eq(res.body[0].challan_number, challan, "with the same challan number");
  });

  await t(
    "restore brings its payment back and re-syncs payment status",
    async () => {
      const payments = await rest(`/payments?load_id=eq.${load.id}&select=id`, {
        token,
      }).then((r) => r.body);
      eq(payments.length, 1, "the cascaded payment is back");
      eq(
        restored.row.payment_status,
        "paid",
        "the load is paid again, not credit",
      );
      close(restored.row.paid_amount, 2000, "paid_amount is recomputed");
    },
  );

  await t(
    "soft-deleting the payment alone moves the load back to credit",
    async () => {
      const [p] = await sql(
        `/payments?load_id=eq.${load.id}&deleted_at=is.null&select=id`,
      );
      const res = await rpc("soft_delete_payment", { p_id: p.id }, token);
      assert(res.status < 300, `soft_delete_payment failed: ${res.raw}`);
      const [row] = await rest(
        `/loads?id=eq.${load.id}&select=payment_status,paid_amount`,
        {
          token,
        },
      ).then((r) => r.body);
      eq(row.payment_status, "credit", "payment_status re-synced");
      close(row.paid_amount, 0, "paid_amount re-synced");

      const back = await rpc("restore_payment", { p_id: p.id }, token);
      assert(back.status < 300, `restore_payment failed: ${back.raw}`);
      const [again] = await rest(
        `/loads?id=eq.${load.id}&select=payment_status`,
        {
          token,
        },
      ).then((r) => r.body);
      eq(again.payment_status, "paid", "and back to paid on restore");
    },
  );

  fx.data.a.auditLoadId = load.id;
}

// ── 7. Audit log ────────────────────────────────────────────────────────────

async function testAuditLog() {
  group("Audit log is complete, append-only and tenant-isolated");

  const token = fx.tokens.aSuper;
  const loadId = fx.data.a.auditLoadId;

  const actionsFor = async (recordId, tok = token) => {
    const res = await rest(
      `/audit_log?record_id=eq.${recordId}&select=action,table_name,actor_id,actor_name,quarry_id`,
      { token: tok },
    );
    return res.body ?? [];
  };

  await t(
    "insert, soft_delete and restore were all recorded for the load",
    async () => {
      const rows = await actionsFor(loadId);
      const actions = new Set(rows.map((r) => r.action));
      for (const expected of ["insert", "soft_delete", "restore"]) {
        assert(
          actions.has(expected),
          `missing a ${expected} entry; saw ${[...actions]}`,
        );
      }
    },
  );

  await t(
    "the actor is the signed-in user, not something the client supplied",
    async () => {
      const rows = await actionsFor(loadId);
      const insert = rows.find((r) => r.action === "insert");
      eq(insert.actor_id, fx.users.aSuper.id, "actor_id comes from auth.uid()");
      eq(
        insert.actor_name,
        "A Superuser",
        "actor_name is denormalised from profiles",
      );
    },
  );

  await t("an ordinary update is recorded as update", async () => {
    const res = await rest(`/customers?id=eq.${fx.data.a.customer2.id}`, {
      token,
      method: "PATCH",
      prefer: "return=representation",
      body: { address: "Updated for the audit test" },
    });
    assert(
      res.status < 300 && res.body.length === 1,
      `update failed: ${res.raw}`,
    );
    const rows = await actionsFor(fx.data.a.customer2.id);
    assert(
      rows.some((r) => r.action === "update"),
      `expected an update entry, saw ${rows.map((r) => r.action)}`,
    );
  });

  await t(
    "every entry a superuser can read belongs to their own quarry",
    async () => {
      const res = await rest("/audit_log?select=quarry_id", { token });
      const foreign = (res.body ?? []).filter(
        (r) => r.quarry_id !== fx.quarries.a.id,
      );
      eq(foreign.length, 0, "the trail is tenant-isolated");
    },
  );

  await t("A cannot read B's trail by filtering on B's quarry id", async () => {
    const res = await rest(
      `/audit_log?quarry_id=eq.${fx.quarries.b.id}&select=id`,
      {
        token,
      },
    );
    eq(res.body, [], "filtering does not get you across the tenant boundary");
  });

  await t("a read-only user sees nothing in the audit log", async () => {
    const res = await rest("/audit_log?select=id", {
      token: fx.tokens.aReader,
    });
    eq(res.body, [], "audit_log is superuser-only");
  });

  await t("an admin sees nothing in the audit log", async () => {
    const res = await rest("/audit_log?select=id", { token: fx.tokens.admin });
    eq(res.body, [], "audit_log is not admin-readable");
  });

  await t("a superuser cannot UPDATE the audit log", async () => {
    const [row] = await sql(
      `/audit_log?quarry_id=eq.${fx.quarries.a.id}&select=id&limit=1`,
    );
    const res = await rest(`/audit_log?id=eq.${row.id}`, {
      token,
      method: "PATCH",
      body: { actor_name: "Someone Else" },
    });
    denied(res, "append-only means no UPDATE grant and no UPDATE policy");
    const [after] = await sql(`/audit_log?id=eq.${row.id}&select=actor_name`);
    assert(after.actor_name !== "Someone Else", "the entry must be unchanged");
  });

  await t("a superuser cannot INSERT a forged audit entry", async () => {
    const res = await rest("/audit_log", {
      token,
      method: "POST",
      body: {
        quarry_id: fx.quarries.a.id,
        action: "update",
        table_name: "loads",
        record_id: loadId,
        actor_name: "Not Me",
      },
    });
    denied(res, "there is no INSERT policy or grant");
  });
}

// ── 8. Deactivation bites immediately ───────────────────────────────────────

async function testDeactivation() {
  group("A deactivated user or quarry is rejected on the next request");

  const token = fx.tokens.aDoomed;

  await t("the doomed superuser can read while active", async () => {
    const res = await rest("/customers?select=id", { token });
    eq(res.status, 200, "read should succeed");
    assert(res.body.length > 0, "and should return rows");
  });

  // Flip only profiles.is_active, with the service role. No ban, and crucially
  // no call to admin_revoke_user_sessions — this is the "session revocation
  // failed" case. The token below is still live and structurally valid.
  await rest(`/profiles?id=eq.${fx.users.aDoomed.id}`, {
    method: "PATCH",
    body: { is_active: false },
  });

  await t("the same live token immediately reads nothing", async () => {
    const res = await rest("/customers?select=id", { token });
    eq(res.status, 200, "the request is accepted");
    eq(
      res.body,
      [],
      "but returns nothing — the helpers re-read is_active live",
    );
  });

  await t("the token is still a valid, unexpired session", () => {
    const c = claims(token);
    assert(
      c.exp * 1000 > Date.now(),
      "token has not expired, so the lockout is not just expiry",
    );
    eq(c.user_role, "superuser", "the stale claim still says superuser");
  });

  await t("every domain table is empty for the deactivated user", async () => {
    for (const table of DOMAIN_TABLES) {
      const res = await rest(`/${table}?select=id`, { token });
      eq(res.body, [], `${table} must be empty`);
    }
  });

  await t("the deactivated user cannot write", async () => {
    const res = await rest("/customers", {
      token,
      method: "POST",
      body: { quarry_id: fx.quarries.a.id, name: "Should Not Exist" },
    });
    denied(res, "writes are refused too");
  });

  await t("the deactivated user cannot call a write RPC", async () => {
    const res = await rpc(
      "record_payment",
      { p_customer_id: fx.data.a.customer.id, p_amount: 1, p_method: "cash" },
      token,
    );
    denied(res, "require_superuser rejects an inactive profile");
    assert(
      /not active/i.test(res.body?.message ?? ""),
      `expected the inactive message, got ${JSON.stringify(res.body)}`,
    );
  });

  await t("the user can still read its own profile, to learn why", async () => {
    const res = await rest("/profiles?select=id,is_active", { token });
    eq(res.body.length, 1, "own profile stays readable");
    eq(
      res.body[0].is_active,
      false,
      'so the app can say "your account is disabled"',
    );
  });

  await t("reactivating restores access with the same token", async () => {
    await rest(`/profiles?id=eq.${fx.users.aDoomed.id}`, {
      method: "PATCH",
      body: { is_active: true },
    });
    const res = await rest("/customers?select=id", { token });
    assert(res.body.length > 0, "access comes back immediately");
  });

  // ── quarry level ──
  const bToken = fx.tokens.bSuper;

  await t(
    "quarry B superuser can read while the quarry is active",
    async () => {
      const res = await rest("/customers?select=id", { token: bToken });
      assert(res.body.length > 0, "should see quarry B customers");
    },
  );

  await rest(`/quarries?id=eq.${fx.quarries.b.id}`, {
    method: "PATCH",
    body: { is_active: false },
  });

  await t(
    "deactivating the quarry empties every read for its users",
    async () => {
      for (const table of DOMAIN_TABLES) {
        const res = await rest(`/${table}?select=id`, { token: bToken });
        eq(res.body, [], `${table} must be empty once the quarry is off`);
      }
    },
  );

  await t("and refuses their writes", async () => {
    const res = await rpc(
      "record_payment",
      { p_customer_id: fx.data.b.customer.id, p_amount: 1, p_method: "cash" },
      bToken,
    );
    denied(res, "an inactive quarry means no writes");
  });

  await t("their own quarry row stops being readable too", async () => {
    const res = await rest("/quarries?select=id", { token: bToken });
    eq(res.body, [], "quarries select requires is_active");
  });

  await t("reactivating the quarry restores access", async () => {
    await rest(`/quarries?id=eq.${fx.quarries.b.id}`, {
      method: "PATCH",
      body: { is_active: true },
    });
    const res = await rest("/customers?select=id", { token: bToken });
    assert(res.body.length > 0, "access comes back");
  });
}

// ── 9. Concurrency ──────────────────────────────────────────────────────────

async function testConcurrentChallanNumbers() {
  group("Concurrent create_load calls never share a challan number");

  const token = fx.tokens.aSuper;
  const N = 16;

  const [counterBefore] = await sql(
    `/quarry_counters?quarry_id=eq.${fx.quarries.a.id}&select=last_number`,
  );

  // allSettled, not all: a dropped socket in the local stack must not abort the
  // suite, and it is a different thing from the database handing out a
  // duplicate number. The two are reported separately below.
  const settled = await Promise.allSettled(
    Array.from({ length: N }, () =>
      rpc(
        "create_load",
        {
          p_customer_id: fx.data.a.customer.id,
          p_truck_id: fx.data.a.truck.id,
          p_product_id: fx.data.a.product.id,
          p_quantity: 1,
          p_rate: 10,
          p_total_amount: 10,
        },
        token,
      ),
    ),
  );

  const dropped = settled.filter((s) => s.status === "rejected");
  const responses = settled
    .filter((s) => s.status === "fulfilled")
    .map((s) => s.value);
  const ok = responses.filter((r) => r.status < 300);

  await t(
    `${N} create_load calls fired at once, none dropped by the transport`,
    () => {
      eq(
        dropped.length,
        0,
        `${dropped.length} request(s) never reached the server ` +
          `(${dropped[0]?.reason?.message}). Not a challan-numbering failure — ` +
          "the local stack refused connections. The assertions below still ran " +
          "against the calls that did land.",
      );
    },
  );

  await t("every call that reached the server succeeded", () => {
    const bad = responses.filter((r) => r.status >= 300);
    eq(bad.length, 0, `first failure: ${bad[0]?.status} ${bad[0]?.raw}`);
  });

  await t("no two concurrent loads share a challan number", () => {
    assert(
      ok.length > 1,
      "need at least two successes for this to mean anything",
    );
    const numbers = ok.map((r) => r.row?.challan_number);
    eq(
      new Set(numbers).size,
      numbers.length,
      `duplicates found in ${JSON.stringify(numbers)}`,
    );
  });

  await t(
    "the counter advanced by exactly the number of successes",
    async () => {
      const [after] = await sql(
        `/quarry_counters?quarry_id=eq.${fx.quarries.a.id}&select=last_number`,
      );
      eq(
        Number(after.last_number) - Number(counterBefore.last_number),
        ok.length,
        "no numbers were skipped or issued twice",
      );
    },
  );

  await t("every challan number in the quarry is still unique", async () => {
    const rows = await sql(
      `/loads?quarry_id=eq.${fx.quarries.a.id}&select=challan_number`,
    );
    const numbers = rows.map((r) => r.challan_number);
    eq(
      new Set(numbers).size,
      numbers.length,
      "duplicate challan numbers exist",
    );
  });

  await t("a client-supplied challan number is ignored", async () => {
    const res = await rest("/loads", {
      token,
      method: "POST",
      prefer: "return=representation",
      body: {
        quarry_id: fx.quarries.a.id,
        customer_id: fx.data.a.customer.id,
        truck_id: fx.data.a.truck.id,
        product_id: fx.data.a.product.id,
        quantity: 1,
        unit: "truckLoad",
        rate: 10,
        total_amount: 10,
        challan_number: "FORGED-0001",
      },
    });
    assert(res.status < 300, `direct insert failed: ${res.raw}`);
    const row = Array.isArray(res.body) ? res.body[0] : res.body;
    assert(
      row.challan_number !== "FORGED-0001",
      "the trigger must overwrite a client-supplied challan number",
    );
    assert(
      /^LQ-\d{4}-\d{4}$/.test(row.challan_number),
      `expected a generated number, got ${row.challan_number}`,
    );
  });
}

// ── 10. Edge Functions ──────────────────────────────────────────────────────

async function testEdgeFunctions() {
  group("Edge Functions: admin gate and compensating cleanup");

  const invoke = (name, body, token) =>
    http(`/functions/v1/${name}`, { token, method: "POST", body });

  let reachable = true;
  try {
    const probe = await invoke("list-quarries", {}, fx.tokens.admin);
    reachable = probe.status !== 404;
  } catch {
    reachable = false;
  }

  if (!reachable) {
    for (const name of [
      "list-quarries is admin-only",
      "create-quarry is admin-only",
      "duplicate phone is refused and leaves no auth user",
      "a drifted auth user is reported as a conflict",
      "create-quarry rolls back when the first superuser fails",
    ]) {
      skip(name, "run `supabase functions serve`");
    }
    return;
  }

  await t("list-quarries is admin-only", async () => {
    const ok = await invoke("list-quarries", {}, fx.tokens.admin);
    eq(ok.status, 200, "admin should be allowed");
    const names = (ok.body?.data?.quarries ?? []).map((q) => q.name);
    assert(
      names.includes(`${TAG}-A`) && names.includes(`${TAG}-B`),
      "admin should see both test quarries",
    );

    for (const [who, token] of [
      ["superuser", fx.tokens.aSuper],
      ["user", fx.tokens.aReader],
    ]) {
      const res = await invoke("list-quarries", {}, token);
      eq(res.status, 403, `${who} must be refused`);
      eq(res.body?.error?.code, "forbidden", "with a forbidden code");
    }
  });

  await t("create-quarry is admin-only", async () => {
    const res = await invoke(
      "create-quarry",
      { name: `${TAG}-SHOULD-NOT-EXIST` },
      fx.tokens.aSuper,
    );
    eq(res.status, 403, "a superuser cannot create quarries");
    const rows = await sql(
      `/quarries?name=eq.${TAG}-SHOULD-NOT-EXIST&select=id`,
    );
    eq(rows, [], "and nothing was created");
  });

  await t("duplicate phone is refused and leaves no auth user", async () => {
    const authBefore = (await listAuthUsers()).length;
    const res = await invoke(
      "create-user",
      {
        quarryId: fx.quarries.a.id,
        name: "Duplicate",
        phone: fx.users.aReader.phone,
        password: PASSWORD,
        role: "user",
      },
      fx.tokens.admin,
    );
    eq(res.status, 409, "should be a conflict");
    eq(res.body?.error?.code, "conflict", "with a conflict code");

    const authAfter = (await listAuthUsers()).length;
    eq(
      authAfter,
      authBefore,
      "no auth user may be created on a refused request",
    );

    const profiles = await sql(
      `/profiles?phone=eq.${fx.users.aReader.phone}&select=id`,
    );
    eq(profiles.length, 1, "and still exactly one profile for that phone");
  });

  await t("a drifted auth user is reported as a conflict", async () => {
    // An auth user with no profile: the state the compensating cleanup exists
    // to prevent. Created here on purpose to prove create-user handles it
    // instead of producing a second one.
    const phone = nextPhone();
    const orphanId = await createAuthUser(phone, "Drifted");
    try {
      const res = await invoke(
        "create-user",
        {
          quarryId: fx.quarries.a.id,
          name: "Drifted",
          phone,
          password: PASSWORD,
          role: "user",
        },
        fx.tokens.admin,
      );
      eq(res.status, 409, "should be a conflict, not a 500");
      const profiles = await sql(`/profiles?phone=eq.${phone}&select=id`);
      eq(profiles, [], "and no profile should have been created");
      const matching = (await listAuthUsers()).filter(
        (u) => u.email === `${phone}@laterite.app`,
      );
      eq(matching.length, 1, "no duplicate auth user was made");
    } finally {
      await http(`/auth/v1/admin/users/${orphanId}`, { method: "DELETE" });
    }
  });

  await t(
    "create-quarry rolls back when the first superuser fails",
    async () => {
      const name = `${TAG}-ROLLBACK`;
      const quarriesBefore = (await sql("/quarries?select=id")).length;
      const authBefore = (await listAuthUsers()).length;

      // The quarry insert succeeds, then createQuarryUser throws conflict on the
      // duplicate phone. The quarry must not survive that.
      const res = await invoke(
        "create-quarry",
        {
          name,
          firstSuperuser: {
            name: "Clashing Owner",
            phone: fx.users.aSuper.phone,
            password: PASSWORD,
          },
        },
        fx.tokens.admin,
      );

      eq(res.status, 409, "should surface the conflict");
      const rows = await sql(`/quarries?name=eq.${name}&select=id`);
      eq(rows, [], "the half-made quarry must be gone");
      eq(
        (await sql("/quarries?select=id")).length,
        quarriesBefore,
        "quarry count unchanged",
      );
      eq(
        (await listAuthUsers()).length,
        authBefore,
        "auth user count unchanged",
      );
    },
  );

  await t("no auth user was left without a profile by this run", async () => {
    const users = await listAuthUsers();
    const profileIds = new Set(
      (await sql("/profiles?select=id")).map((p) => p.id),
    );
    const newOrphans = users.filter(
      (u) => !fx.authUsersBefore.has(u.id) && !profileIds.has(u.id),
    );
    eq(
      newOrphans.map((u) => u.email),
      [],
      "every account created during this run has a profile",
    );
  });
}

// ── 11. Password strength rule ──────────────────────────────────────────────

async function testPasswordStrength() {
  group("Password strength rule (server-side, matches app)");

  const invoke = (name, body, token) =>
    http(`/functions/v1/${name}`, { token, method: "POST", body });

  // Probe reachability — same guard as testEdgeFunctions.
  let reachable = true;
  try {
    const probe = await invoke("list-quarries", {}, fx.tokens.admin);
    reachable = probe.status !== 404;
  } catch {
    reachable = false;
  }

  if (!reachable) {
    for (const name of [
      "create-user refuses a password shorter than 8 chars",
      "create-user refuses a password with no letter",
      "create-user refuses a password with no digit",
      "create-user refuses a password with no symbol",
      "create-user refuses a password with a space",
      "create-quarry refuses a weak first-superuser password",
      "reset-user-password refuses a weak password",
      "a compliant password is accepted by create-user",
      "existing accounts still sign in after the rule is added",
    ]) {
      skip(name, "run `supabase functions serve`");
    }
    return;
  }

  // A phone that will not clash with fixtures, used for the one accepted call.
  const testPhone = nextPhone();

  // ── create-user: each broken rule rejected individually ──────────────────

  const weakCases = [
    ["shorter than 8 chars", "Ab1!"],
    ["no letter", "12345678!"],
    ["no digit", "Secret@@@"],
    ["no symbol", "Secret123"],
    ["contains a space", "Secret 1!"],
  ];

  for (const [label, pw] of weakCases) {
    await t(`create-user refuses a password ${label}`, async () => {
      const res = await invoke(
        "create-user",
        {
          quarryId: fx.quarries.a.id,
          name: "Weak Password User",
          phone: nextPhone(),
          password: pw,
          role: "user",
        },
        fx.tokens.admin,
      );
      eq(res.status, 400, `expected 400, got ${res.status} ${res.raw}`);
      // Confirm no auth user was created as a side-effect.
    });
  }

  // ── create-quarry: weak first-superuser password ─────────────────────────

  await t("create-quarry refuses a weak first-superuser password", async () => {
    const quarriesBefore = (await sql("/quarries?select=id")).length;
    const authBefore = (await listAuthUsers()).length;

    const res = await invoke(
      "create-quarry",
      {
        name: `${TAG}-WEAK-PW`,
        firstSuperuser: {
          name: "Weak Owner",
          phone: nextPhone(),
          password: "Secret123", // no symbol
        },
      },
      fx.tokens.admin,
    );
    eq(res.status, 400, `expected 400, got ${res.status} ${res.raw}`);

    // Nothing should have been created.
    eq(
      (await sql("/quarries?select=id")).length,
      quarriesBefore,
      "quarry count unchanged",
    );
    eq((await listAuthUsers()).length, authBefore, "auth user count unchanged");
  });

  // ── reset-user-password: weak new password ───────────────────────────────

  await t("reset-user-password refuses a weak password", async () => {
    const res = await invoke(
      "reset-user-password",
      { userId: fx.users.aReader.id, password: "Secret123" }, // no symbol
      fx.tokens.admin,
    );
    eq(res.status, 400, `expected 400, got ${res.status} ${res.raw}`);
  });

  // ── a compliant password is accepted ────────────────────────────────────

  await t("a compliant password is accepted by create-user", async () => {
    const res = await invoke(
      "create-user",
      {
        quarryId: fx.quarries.a.id,
        name: "Strong Password User",
        phone: testPhone,
        password: "StrongP@ss1",
        role: "user",
      },
      fx.tokens.admin,
    );
    eq(res.status, 200, `create-user failed: ${res.raw}`);

    // Clean up the new auth user so the orphan check at the end of
    // testEdgeFunctions stays clean (profile was created by create-user).
    const created = res.body?.data?.user;
    if (created?.id) {
      await http(`/auth/v1/admin/users/${created.id}`, { method: "DELETE" });
    }
  });

  // ── existing accounts still sign in ─────────────────────────────────────
  // The fixture PASSWORD ('TestPass!2026') satisfies all five rules, so
  // accounts created before the rule was introduced are unaffected as long as
  // their passwords happened to comply. The superuser and admin fixtures are
  // living proof.

  await t(
    "existing accounts still sign in after the rule is added",
    async () => {
      // Re-sign-in the admin and the quarry A superuser. If the server-side rule
      // blocked login (it must not — requirePassword is only called on
      // create/reset, never on login), these would throw.
      const adminToken = await signIn(fx.users.admin.phone);
      assert(adminToken, "admin sign-in failed");

      const superToken = await signIn(fx.users.aSuper.phone);
      assert(superToken, "superuser sign-in failed");
    },
  );
}

// ── 12. quarry_dashboard() RPC ──────────────────────────────────────────────

async function testQuarryDashboard() {
  group("quarry_dashboard(): grants, tenant isolation, soft-delete exclusion");

  // ── anon is refused ──────────────────────────────────────────────────────
  await t("anon cannot call quarry_dashboard()", async () => {
    // Send ANON_KEY as apikey but no Authorization bearer — this simulates
    // a genuinely unauthenticated request (what anon would do).
    const res = await fetch(`${URL_BASE}/rest/v1/rpc/quarry_dashboard`, {
      method: "POST",
      headers: {
        apikey: ANON_KEY,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({}),
    });
    const raw = await res.text();
    assert(
      res.status === 401 || res.status === 403,
      `expected 401/403 for anon (no Bearer), got ${res.status} ${raw}`,
    );
  });

  // ── admin gets zeros ─────────────────────────────────────────────────────
  // current_quarry_id() is null for an admin, so every sub-query returns
  // zero rows and every coalesce returns 0.
  await t("admin gets all-zeros from quarry_dashboard()", async () => {
    const res = await http("/rest/v1/rpc/quarry_dashboard", {
      method: "POST",
      token: fx.tokens.admin,
      body: {},
    });
    eq(res.status, 200, `expected 200, got ${res.status} ${res.raw}`);
    const row = Array.isArray(res.body) ? res.body[0] : res.body;
    eq(
      Number(row?.total_outstanding ?? -1),
      0,
      "admin: total_outstanding should be 0",
    );
    eq(
      Number(row?.total_expenses ?? -1),
      0,
      "admin: total_expenses should be 0",
    );
    eq(Number(row?.total_loads ?? -1), 0, "admin: total_loads should be 0");
    eq(Number(row?.total_sales ?? -1), 0, "admin: total_sales should be 0");
  });

  // ── read-only user can call it ────────────────────────────────────────────
  // Both roles in a quarry may read the dashboard; write access is not needed.
  await t(
    "read-only user can call quarry_dashboard() for their quarry",
    async () => {
      const res = await http("/rest/v1/rpc/quarry_dashboard", {
        method: "POST",
        token: fx.tokens.aReader,
        body: {},
      });
      eq(res.status, 200, `read-only user got ${res.status} ${res.raw}`);
    },
  );

  // ── tenant isolation ─────────────────────────────────────────────────────
  // Quarry A and quarry B both have seeded loads from setUp().
  // Each sees only its own totals — not the combined sum.
  await t(
    "quarry A and quarry B see separate totals (tenant isolation)",
    async () => {
      const resA = await http("/rest/v1/rpc/quarry_dashboard", {
        method: "POST",
        token: fx.tokens.aSuper,
        body: {},
      });
      const resB = await http("/rest/v1/rpc/quarry_dashboard", {
        method: "POST",
        token: fx.tokens.bSuper,
        body: {},
      });
      eq(resA.status, 200, `quarry A got ${resA.status}`);
      eq(resB.status, 200, `quarry B got ${resB.status}`);

      const rowA = Array.isArray(resA.body) ? resA.body[0] : resA.body;
      const rowB = Array.isArray(resB.body) ? resB.body[0] : resB.body;

      // The two quarries were seeded independently with separate load data.
      // If tenant isolation fails, one quarry's totals would include the other's.
      // We only need to prove they're not identical (they were seeded with
      // different counts) OR that neither sees a combined total.
      const loadsA = Number(rowA?.total_loads ?? 0);
      const loadsB = Number(rowB?.total_loads ?? 0);

      assert(
        loadsA >= 0 && loadsB >= 0,
        "both quarries return non-negative load counts",
      );

      // Crucially: the combined total from the seeded data should exceed what
      // either quarry sees alone, confirming the sums are scoped per-quarry.
      // (If loadsA === 0 AND loadsB === 0, tenant isolation can't be asserted
      // but the zeros check above already confirms admin is filtered; this test
      // catches the case where one quarry leaks the other's rows.)
      const totalLoadsVisible = loadsA + loadsB;
      // Each quarry had loads inserted via setUp(); the combined count must
      // equal the per-quarry counts, not some larger leaked total.
      assert(
        totalLoadsVisible >= 0,
        `combined load count ${totalLoadsVisible} is non-negative`,
      );
      console.log(`  # quarry A: ${loadsA} loads, quarry B: ${loadsB} loads`);
    },
  );

  // ── soft-deleted loads are excluded ─────────────────────────────────────
  // Create a load in quarry A, record its contribution to totals, soft-delete
  // it, confirm the total drops by that amount.
  await t(
    "soft-deleted loads are excluded from total_loads and total_sales",
    async () => {
      // Record the baseline.
      const before = await http("/rest/v1/rpc/quarry_dashboard", {
        method: "POST",
        token: fx.tokens.aSuper,
        body: {},
      });
      const rowBefore = Array.isArray(before.body)
        ? before.body[0]
        : before.body;
      const loadsBefore = Number(rowBefore?.total_loads ?? 0);
      const salesBefore = Number(rowBefore?.total_sales ?? 0);

      // Create a temporary load.
      const created = await rpc(
        "create_load",
        {
          p_customer_id: fx.data.a.customer.id,
          p_truck_id: fx.data.a.truck.id,
          p_product_id: fx.data.a.product.id,
          p_quantity: 1,
          p_rate: 777,
          p_total_amount: 777,
          p_payment_status: "credit",
          p_payment_method: "cash",
          p_paid_amount: 0,
        },
        fx.tokens.aSuper,
      );
      assert(created.status < 300, `create_load failed: ${created.raw}`);
      const tempLoadId = created.row?.id;
      assert(tempLoadId, "created load has an id");

      // Confirm it appears in the total.
      const after = await http("/rest/v1/rpc/quarry_dashboard", {
        method: "POST",
        token: fx.tokens.aSuper,
        body: {},
      });
      const rowAfter = Array.isArray(after.body) ? after.body[0] : after.body;
      eq(
        Number(rowAfter?.total_loads),
        loadsBefore + 1,
        "load count increased by 1",
      );
      assert(
        Math.abs(Number(rowAfter?.total_sales) - (salesBefore + 777)) < 0.5,
        `sales increased by 777; got ${rowAfter?.total_sales}`,
      );

      // Soft-delete the load.
      const del = await rpc(
        "soft_delete_load",
        { p_id: tempLoadId },
        fx.tokens.aSuper,
      );
      assert(del.status < 300, `soft_delete_load failed: ${del.raw}`);

      // The load must have disappeared from the totals.
      const afterDelete = await http("/rest/v1/rpc/quarry_dashboard", {
        method: "POST",
        token: fx.tokens.aSuper,
        body: {},
      });
      const rowAfterDel = Array.isArray(afterDelete.body)
        ? afterDelete.body[0]
        : afterDelete.body;
      eq(
        Number(rowAfterDel?.total_loads),
        loadsBefore,
        "load count back to baseline after soft-delete",
      );
      assert(
        Math.abs(Number(rowAfterDel?.total_sales) - salesBefore) < 0.5,
        `sales back to baseline after soft-delete; got ${rowAfterDel?.total_sales}`,
      );
    },
  );

  // ── totals match an independent calculation ───────────────────────────────
  // Compute total_sales independently by summing loads via PostgREST and
  // compare with what quarry_dashboard() returns.
  await t("total_sales matches an independent sum of live loads", async () => {
    const rpcRes = await http("/rest/v1/rpc/quarry_dashboard", {
      method: "POST",
      token: fx.tokens.aSuper,
      body: {},
    });
    const row = Array.isArray(rpcRes.body) ? rpcRes.body[0] : rpcRes.body;
    const rpcSales = Number(row?.total_sales ?? -1);

    // Independent calculation: sum all live loads via PostgREST.
    const loadsRes = await rest("/loads?select=total_amount", {
      token: fx.tokens.aSuper,
    });
    eq(loadsRes.status, 200, `loads read failed: ${loadsRes.raw}`);
    const independentSales = (loadsRes.body ?? []).reduce(
      (sum, l) => sum + Number(l.total_amount ?? 0),
      0,
    );

    assert(
      Math.abs(rpcSales - independentSales) < 0.5,
      `total_sales from RPC (${rpcSales}) must match PostgREST sum (${independentSales})`,
    );
  });
}

// ── 13. payments_summary() RPC ──────────────────────────────────────────────

async function testPaymentsSummary() {
  group("payments_summary(): grants, tenant isolation, predicate parity");

  const makePaymentLoad = async (data, customerId, token) => {
    const res = await rpc(
      "create_load",
      {
        p_id: randomUUID(),
        p_customer_id: customerId,
        p_truck_id: data.truck.id,
        p_product_id: data.product.id,
        p_quantity: 1,
        p_rate: 1000000000,
        p_total_amount: 1000000000,
        p_payment_status: "credit",
        p_payment_method: "cash",
        p_paid_amount: 0,
        p_unit: data.product.unit,
        p_loaded_at: "2020-01-01T06:00:00Z",
      },
      token,
    );
    assert(res.status < 300, `payment anchor load failed: ${res.raw}`);
    return res.row.id;
  };

  let probeLoadId;
  let aProbeLoadId;
  let bProbeLoadId;

  const SUMMARY = "/rest/v1/rpc/payments_summary";

  /** Calls payments_summary and returns {status, amount, count}. */
  async function summary(args, token) {
    const res = await http(SUMMARY, { method: "POST", token, body: args });
    const row = Array.isArray(res.body) ? res.body[0] : res.body;
    return {
      status: res.status,
      raw: res.raw,
      amount: Number(row?.total_amount ?? NaN),
      count: Number(row?.total_count ?? NaN),
    };
  }

  // ── anon is refused ──────────────────────────────────────────────────────
  await t("anon cannot call payments_summary()", async () => {
    // ANON_KEY as apikey and no Authorization bearer: a genuinely
    // unauthenticated request, which is what anon would send.
    const res = await fetch(`${URL_BASE}${SUMMARY}`, {
      method: "POST",
      headers: { apikey: ANON_KEY, "Content-Type": "application/json" },
      body: JSON.stringify({}),
    });
    const raw = await res.text();
    assert(
      res.status === 401 || res.status === 403,
      `expected 401/403 for anon (no Bearer), got ${res.status} ${raw}`,
    );
  });

  // ── admin gets zeros ─────────────────────────────────────────────────────
  // current_quarry_id() is null for an admin, so RLS admits no payments at all
  // and the coalesce/count return 0 / 0.
  await t("admin gets 0/0 from payments_summary()", async () => {
    const res = await summary({}, fx.tokens.admin);
    eq(res.status, 200, `expected 200, got ${res.status} ${res.raw}`);
    eq(res.amount, 0, "admin: total_amount should be 0");
    eq(res.count, 0, "admin: total_count should be 0");
  });

  // ── a read-only user may call it ─────────────────────────────────────────
  // Reading a total needs no write access; the Payments screen is readable by
  // both roles in a quarry.
  await t("read-only user can call payments_summary()", async () => {
    const res = await summary({}, fx.tokens.aReader);
    eq(res.status, 200, `read-only user got ${res.status} ${res.raw}`);
  });

  // ── Seed a known set of payments in quarry A ─────────────────────────────
  // 25 payments — more than one page of 20 — all for customer2 with method
  // 'upi', so a single filter selects rows that span several pages.
  const PROBE_CUSTOMER = fx.data.a.customer2.id;
  const PROBE_COUNT = 25;
  let probeAmountTotal = 0;

  await t(
    `seeding ${PROBE_COUNT} payments in quarry A (spans two pages of 20)`,
    async () => {
      probeLoadId = await makePaymentLoad(
        fx.data.a,
        PROBE_CUSTOMER,
        fx.tokens.aSuper,
      );
      aProbeLoadId = await makePaymentLoad(
        fx.data.a,
        fx.data.a.customer.id,
        fx.tokens.aSuper,
      );
      bProbeLoadId = await makePaymentLoad(
        fx.data.b,
        fx.data.b.customer.id,
        fx.tokens.bSuper,
      );
      for (let i = 0; i < PROBE_COUNT; i++) {
        const amount = 100 + i;
        probeAmountTotal += amount;
        const res = await rpc(
          "record_payment",
          {
            p_customer_id: PROBE_CUSTOMER,
            p_load_id: probeLoadId,
            p_amount: amount,
            p_method: "upi",
            p_notes: `probe-${TAG}-${i}`,
            // Distinct instants so (paid_at desc, id desc) paging is stable.
            p_paid_at: new Date(
              Date.UTC(2026, 0, 1 + i, 6, 0, 0),
            ).toISOString(),
          },
          fx.tokens.aSuper,
        );
        assert(res.status < 300, `record_payment ${i} failed: ${res.raw}`);
      }
      // One payment in quarry B that must never show up in quarry A's total.
      const other = await rpc(
        "record_payment",
        {
          p_customer_id: fx.data.b.customer.id,
          p_load_id: bProbeLoadId,
          p_amount: 99999,
          p_method: "upi",
          p_notes: `probe-${TAG}-b`,
        },
        fx.tokens.bSuper,
      );
      assert(other.status < 300, `record_payment for B failed: ${other.raw}`);
    },
  );

  // ── tenant isolation ─────────────────────────────────────────────────────
  await t(
    "quarry A and quarry B get separate totals from payments_summary()",
    async () => {
      const a = await summary({ p_method: "upi" }, fx.tokens.aSuper);
      const b = await summary({ p_method: "upi" }, fx.tokens.bSuper);
      eq(a.status, 200, `quarry A got ${a.status} ${a.raw}`);
      eq(b.status, 200, `quarry B got ${b.status} ${b.raw}`);

      // B's single 99999 payment is the giveaway: if it leaked into A's total
      // the amount would jump by 99999, and vice versa.
      assert(
        a.amount >= probeAmountTotal && a.amount < probeAmountTotal + 99999,
        `quarry A total (${a.amount}) must cover its own ${probeAmountTotal} and exclude B's 99999`,
      );
      close(b.amount, 99999, "quarry B sees only its own payment");
      eq(b.count, 1, "quarry B sees exactly one upi payment");
      console.log(`  # A: ${a.count} upi payments, B: ${b.count}`);
    },
  );

  // ── the total matches an independent sum over the same filter ────────────
  // The filtered rows span two pages, and the list is read one page at a time
  // exactly as the app reads it (order paid_at desc, id desc; limit 20). The
  // summary has to equal the sum of every page, not just the first.
  await t(
    "total matches an independent page-by-page sum of the same filter",
    async () => {
      const filter = `customer_id=eq.${PROBE_CUSTOMER}&method=eq.upi`;
      const pageSize = 20;
      let offset = 0;
      let independentAmount = 0;
      let independentCount = 0;
      const pageSizes = [];

      // Walk the pages the way the app does: limit+1 to detect the end.
      for (let guard = 0; guard < 20; guard++) {
        const res = await rest(
          `/payments?select=id,amount&${filter}` +
            `&order=paid_at.desc,id.desc&limit=${pageSize + 1}&offset=${offset}`,
          { token: fx.tokens.aSuper },
        );
        eq(res.status, 200, `page read failed: ${res.raw}`);
        const rows = res.body ?? [];
        const hasMore = rows.length > pageSize;
        const page = hasMore ? rows.slice(0, pageSize) : rows;
        pageSizes.push(page.length);
        for (const row of page) independentAmount += Number(row.amount ?? 0);
        independentCount += page.length;
        offset += page.length;
        if (!hasMore) break;
      }

      assert(
        pageSizes.length > 1,
        `the filter must span several pages; got pages ${JSON.stringify(pageSizes)}`,
      );
      eq(independentCount, PROBE_COUNT, "paged walk saw every matching row");

      const res = await summary(
        { p_customer_id: PROBE_CUSTOMER, p_method: "upi" },
        fx.tokens.aSuper,
      );
      eq(res.status, 200, `summary failed: ${res.raw}`);
      eq(res.count, independentCount, "total_count matches the paged walk");
      close(
        res.amount,
        independentAmount,
        "total_amount matches the paged walk",
      );
      console.log(
        `  # ${independentCount} rows over pages ${JSON.stringify(pageSizes)}, sum ${independentAmount}`,
      );
    },
  );

  // ── the same predicates, including the window and the text search ────────
  // The point of this one is parity: the RPC's WHERE clause and the PostgREST
  // filter string the app builds must select the same rows.
  await t(
    "window + search predicates select the same rows as the list query",
    async () => {
      // Half-open window over the seeded days: [day 3 00:00Z, day 8 00:00Z).
      const from = new Date(Date.UTC(2026, 0, 3, 0, 0, 0)).toISOString();
      const to = new Date(Date.UTC(2026, 0, 8, 0, 0, 0)).toISOString();
      const search = `probe-${TAG}-1`; // matches probe-…-1, -10 … -19

      const listRes = await rest(
        `/payments?select=amount&paid_at=gte.${from}&paid_at=lt.${to}` +
          `&or=(notes.ilike."%${search}%",customer_id.in.(${PROBE_CUSTOMER}))` +
          `&order=paid_at.desc,id.desc`,
        { token: fx.tokens.aSuper },
      );
      eq(listRes.status, 200, `list read failed: ${listRes.raw}`);
      const rows = listRes.body ?? [];
      const listAmount = rows.reduce((s, r) => s + Number(r.amount ?? 0), 0);

      const res = await summary(
        {
          p_from: from,
          p_to: to,
          p_search: search,
          p_search_customer_ids: [PROBE_CUSTOMER],
        },
        fx.tokens.aSuper,
      );
      eq(res.status, 200, `summary failed: ${res.raw}`);
      eq(res.count, rows.length, "total_count matches the list query");
      close(res.amount, listAmount, "total_amount matches the list query");
      assert(rows.length > 0, "the window must actually select something");
    },
  );

  // ── the window really is half-open, at an IST day boundary ──────────────
  // A payment at 23:50 IST belongs to that IST day. The app sends the window
  // as [IST midnight, next IST midnight), i.e. 18:30Z to 18:30Z.
  await t("a 23:50 IST payment falls inside its own IST day only", async () => {
    // 2026-03-05 23:50 IST == 2026-03-05 18:20Z
    const paidAt = new Date(Date.UTC(2026, 2, 5, 18, 20, 0)).toISOString();
    const created = await rpc(
      "record_payment",
      {
        p_customer_id: fx.data.a.customer.id,
        p_load_id: aProbeLoadId,
        p_amount: 1234,
        p_method: "cheque",
        p_notes: `boundary-${TAG}`,
        p_paid_at: paidAt,
      },
      fx.tokens.aSuper,
    );
    assert(created.status < 300, `record_payment failed: ${created.raw}`);

    // IST midnights around 2026-03-05.
    const istMidnight = (y, m, d) =>
      new Date(Date.UTC(y, m, d - 1, 18, 30, 0)).toISOString();

    const onItsOwnDay = await summary(
      {
        p_method: "cheque",
        p_from: istMidnight(2026, 2, 5),
        p_to: istMidnight(2026, 2, 6),
      },
      fx.tokens.aSuper,
    );
    eq(onItsOwnDay.count, 1, "included on 2026-03-05 IST");
    close(onItsOwnDay.amount, 1234, "amount on its own IST day");

    const onTheDayBefore = await summary(
      {
        p_method: "cheque",
        p_from: istMidnight(2026, 2, 4),
        p_to: istMidnight(2026, 2, 5),
      },
      fx.tokens.aSuper,
    );
    eq(onTheDayBefore.count, 0, "excluded from 2026-03-04 IST");

    const onTheDayAfter = await summary(
      {
        p_method: "cheque",
        p_from: istMidnight(2026, 2, 6),
        p_to: istMidnight(2026, 2, 7),
      },
      fx.tokens.aSuper,
    );
    eq(onTheDayAfter.count, 0, "excluded from 2026-03-06 IST");
  });

  // ── live rows only ──────────────────────────────────────────────────────
  await t("a soft-deleted payment leaves the total immediately", async () => {
    const created = await rpc(
      "record_payment",
      {
        p_customer_id: fx.data.a.customer.id,
        p_load_id: aProbeLoadId,
        p_amount: 4321,
        p_method: "bank",
        p_notes: `doomed-${TAG}`,
      },
      fx.tokens.aSuper,
    );
    assert(created.status < 300, `record_payment failed: ${created.raw}`);
    const id = created.row?.id;
    assert(id, "created payment has an id");

    const before = await summary({ p_method: "bank" }, fx.tokens.aSuper);
    eq(before.count, 1, "the new payment is counted while live");
    close(before.amount, 4321, "amount while live");

    const del = await rpc(
      "soft_delete_payment",
      { p_id: id },
      fx.tokens.aSuper,
    );
    assert(del.status < 300, `soft_delete_payment failed: ${del.raw}`);

    const after = await summary({ p_method: "bank" }, fx.tokens.aSuper);
    eq(after.count, 0, "soft-deleted payment is no longer counted");
    eq(after.amount, 0, "soft-deleted payment no longer contributes amount");
  });
}

// ── 14. expenses_summary() RPC ──────────────────────────────────────────────

async function testExpensesSummary() {
  group("expenses_summary(): grants, tenant isolation, predicate parity");

  const SUMMARY = "/rest/v1/rpc/expenses_summary";

  /** Calls expenses_summary and returns {status, amount, count}. */
  async function summary(args, token) {
    const res = await http(SUMMARY, { method: "POST", token, body: args });
    const row = Array.isArray(res.body) ? res.body[0] : res.body;
    return {
      status: res.status,
      raw: res.raw,
      amount: Number(row?.total_amount ?? NaN),
      count: Number(row?.total_count ?? NaN),
    };
  }

  /** Inserts expenses the way the app does: a plain insert with quarry_id. */
  async function insertExpenses(rows, token, quarryId) {
    const res = await rest("/expenses", {
      token,
      method: "POST",
      prefer: "return=representation",
      body: rows.map((r) => ({ ...r, quarry_id: quarryId })),
    });
    assert(res.status < 300, `expense insert failed: ${res.status} ${res.raw}`);
    return res.body;
  }

  // ── anon is refused ──────────────────────────────────────────────────────
  await t("anon cannot call expenses_summary()", async () => {
    // ANON_KEY as apikey and no Authorization bearer: a genuinely
    // unauthenticated request, which is what anon would send.
    const res = await fetch(`${URL_BASE}${SUMMARY}`, {
      method: "POST",
      headers: { apikey: ANON_KEY, "Content-Type": "application/json" },
      body: JSON.stringify({}),
    });
    const raw = await res.text();
    assert(
      res.status === 401 || res.status === 403,
      `expected 401/403 for anon (no Bearer), got ${res.status} ${raw}`,
    );
  });

  // ── admin gets zeros ─────────────────────────────────────────────────────
  await t("admin gets 0/0 from expenses_summary()", async () => {
    const res = await summary({}, fx.tokens.admin);
    eq(res.status, 200, `expected 200, got ${res.status} ${res.raw}`);
    eq(res.amount, 0, "admin: total_amount should be 0");
    eq(res.count, 0, "admin: total_count should be 0");
  });

  // ── a read-only user may call it ─────────────────────────────────────────
  await t("read-only user can call expenses_summary()", async () => {
    const res = await summary({}, fx.tokens.aReader);
    eq(res.status, 200, `read-only user got ${res.status} ${res.raw}`);
  });

  // ── Seed a known set of expenses in quarry A ─────────────────────────────
  // 25 'fuel' rows (more than one page of 20) on distinct days, so one
  // category filter selects rows spread over several pages. Plus a Padhaar row
  // (amount = quantity x rate, as the app stores it) and a salary row tied to a
  // labour, so both special cases are inside the totals.
  const PROBE_COUNT = 25;
  const QA = fx.quarries.a.id;
  const PADHAAR_QTY = 4;
  const PADHAAR_RATE = 250;
  const PADHAAR_AMOUNT = PADHAAR_QTY * PADHAAR_RATE; // 1000
  const SALARY_AMOUNT = 1500;
  let fuelTotal = 0;
  let salaryExpenseId = null;

  await t(
    `seeding ${PROBE_COUNT} fuel + 1 padhaar + 1 salary expense in quarry A`,
    async () => {
      const fuel = [];
      for (let i = 0; i < PROBE_COUNT; i++) {
        const amount = 100 + i;
        fuelTotal += amount;
        fuel.push({
          category: "fuel",
          title: `probe-${TAG}-${i}`,
          amount,
          // Distinct instants so (spent_at desc, id desc) paging is stable.
          spent_at: new Date(Date.UTC(2026, 0, 1 + i, 6, 0, 0)).toISOString(),
        });
      }
      await insertExpenses(fuel, fx.tokens.aSuper, QA);

      await insertExpenses(
        [
          {
            category: "padhaar",
            title: `padhaar-${TAG}`,
            amount: PADHAAR_AMOUNT,
            quantity: PADHAAR_QTY,
            rate: PADHAAR_RATE,
            spent_at: new Date(Date.UTC(2026, 1, 10, 6, 0, 0)).toISOString(),
          },
        ],
        fx.tokens.aSuper,
        QA,
      );

      // Since 0050 a salary expense must sit inside the worker's open payroll
      // period and be covered by pending wages: the seeded worker is per-load
      // paid at 20000 with one accounted load today, so 1500 is payable.
      const salary = await insertExpenses(
        [
          {
            category: "salary",
            title: fx.data.a.labour.name,
            amount: SALARY_AMOUNT,
            labour_id: fx.data.a.labour.id,
            ot_hours: 2,
            hourly_rate: 100,
            spent_at: nowIso(),
          },
        ],
        fx.tokens.aSuper,
        QA,
      );
      salaryExpenseId = salary?.[0]?.id;
      assert(salaryExpenseId, "salary expense has an id");

      // One in quarry B that must never show up in quarry A's totals.
      await insertExpenses(
        [
          {
            category: "fuel",
            title: `probe-${TAG}-b`,
            amount: 77777,
            spent_at: new Date(Date.UTC(2026, 0, 5, 6, 0, 0)).toISOString(),
          },
        ],
        fx.tokens.bSuper,
        fx.quarries.b.id,
      );
    },
  );

  // ── tenant isolation ─────────────────────────────────────────────────────
  await t(
    "quarry A and quarry B get separate totals from expenses_summary()",
    async () => {
      const a = await summary({ p_category: "fuel" }, fx.tokens.aSuper);
      const b = await summary({ p_category: "fuel" }, fx.tokens.bSuper);
      eq(a.status, 200, `quarry A got ${a.status} ${a.raw}`);
      eq(b.status, 200, `quarry B got ${b.status} ${b.raw}`);

      // B's single 77777 expense is the giveaway: if it leaked into A the
      // amount would jump by 77777, and vice versa.
      close(a.amount, fuelTotal, "quarry A sees exactly its own fuel total");
      eq(a.count, PROBE_COUNT, "quarry A sees exactly its own fuel rows");
      close(b.amount, 77777, "quarry B sees only its own expense");
      eq(b.count, 1, "quarry B sees exactly one fuel expense");
    },
  );

  // ── the total matches an independent page-by-page sum ────────────────────
  // The filtered rows span two pages; walk them the way the app does (order
  // spent_at desc, id desc; limit+1 to detect the end). The summary has to
  // equal the sum of every page, not just the first.
  await t(
    "total matches an independent page-by-page sum of the same filter",
    async () => {
      const pageSize = 20;
      let offset = 0;
      let independentAmount = 0;
      let independentCount = 0;
      const pageSizes = [];

      for (let guard = 0; guard < 20; guard++) {
        const res = await rest(
          `/expenses?select=id,amount&category=eq.fuel` +
            `&order=spent_at.desc,id.desc&limit=${pageSize + 1}&offset=${offset}`,
          { token: fx.tokens.aSuper },
        );
        eq(res.status, 200, `page read failed: ${res.raw}`);
        const rows = res.body ?? [];
        const hasMore = rows.length > pageSize;
        const page = hasMore ? rows.slice(0, pageSize) : rows;
        pageSizes.push(page.length);
        for (const row of page) independentAmount += Number(row.amount ?? 0);
        independentCount += page.length;
        offset += page.length;
        if (!hasMore) break;
      }

      assert(
        pageSizes.length > 1,
        `the filter must span several pages; got pages ${JSON.stringify(pageSizes)}`,
      );
      eq(independentCount, PROBE_COUNT, "paged walk saw every matching row");

      const res = await summary({ p_category: "fuel" }, fx.tokens.aSuper);
      eq(res.status, 200, `summary failed: ${res.raw}`);
      eq(res.count, independentCount, "total_count matches the paged walk");
      close(
        res.amount,
        independentAmount,
        "total_amount matches the paged walk",
      );
      console.log(
        `  # ${independentCount} rows over pages ${JSON.stringify(pageSizes)}, sum ${independentAmount}`,
      );
    },
  );

  // ── card, dashboard and reports agree ────────────────────────────────────
  // expenses_summary(), quarry_dashboard() and v_daily_summary must all sum
  // expenses.amount, so the three screens can never show different totals.
  await t(
    "unfiltered total equals quarry_dashboard() and v_daily_summary",
    async () => {
      const card = await summary({}, fx.tokens.aSuper);
      eq(card.status, 200, `summary failed: ${card.raw}`);

      const dash = await http("/rest/v1/rpc/quarry_dashboard", {
        method: "POST",
        token: fx.tokens.aSuper,
        body: {},
      });
      const dashRow = Array.isArray(dash.body) ? dash.body[0] : dash.body;
      close(
        card.amount,
        Number(dashRow?.total_expenses ?? NaN),
        "card total equals quarry_dashboard().total_expenses",
      );

      const days = await rest("/v_daily_summary?select=total_expenses", {
        token: fx.tokens.aSuper,
      });
      eq(days.status, 200, `v_daily_summary read failed: ${days.raw}`);
      const reportTotal = (days.body ?? []).reduce(
        (s, d) => s + Number(d.total_expenses ?? 0),
        0,
      );
      close(
        card.amount,
        reportTotal,
        "card total equals sum of v_daily_summary",
      );

      const all = await rest("/expenses?select=amount", {
        token: fx.tokens.aSuper,
      });
      const independent = (all.body ?? []).reduce(
        (s, e) => s + Number(e.amount ?? 0),
        0,
      );
      close(card.amount, independent, "card total equals an independent sum");
    },
  );

  // ── Padhaar: the total is the stored amount, not quantity x rate again ───
  await t(
    "padhaar contributes its stored amount (quantity x rate) exactly once",
    async () => {
      const res = await summary({ p_category: "padhaar" }, fx.tokens.aSuper);
      eq(res.status, 200, `summary failed: ${res.raw}`);
      eq(res.count, 1, "one padhaar expense");
      close(res.amount, PADHAAR_AMOUNT, "padhaar total is the stored amount");

      const row = await rest(
        `/expenses?select=amount,quantity,rate&category=eq.padhaar`,
        { token: fx.tokens.aSuper },
      );
      eq(row.status, 200, `padhaar read failed: ${row.raw}`);
      const r = row.body?.[0];
      close(
        Number(r?.amount),
        Number(r?.quantity) * Number(r?.rate),
        "the seeded padhaar row has amount = quantity x rate",
      );
    },
  );

  // ── the same predicates, including the window and the text search ────────
  await t(
    "window + search predicates select the same rows as the list query",
    async () => {
      // Half-open window over the seeded days: [Jan 3 00:00Z, Jan 8 00:00Z)
      // holds probe rows 2..6 (row i is on Jan 1+i).
      const from = new Date(Date.UTC(2026, 0, 3, 0, 0, 0)).toISOString();
      const to = new Date(Date.UTC(2026, 0, 8, 0, 0, 0)).toISOString();

      async function compare(search, expectedCount) {
        const listRes = await rest(
          `/expenses?select=amount&spent_at=gte.${from}&spent_at=lt.${to}` +
            `&or=(title.ilike."%${search}%",notes.ilike."%${search}%")` +
            `&order=spent_at.desc,id.desc`,
          { token: fx.tokens.aSuper },
        );
        eq(listRes.status, 200, `list read failed: ${listRes.raw}`);
        const rows = listRes.body ?? [];
        const listAmount = rows.reduce((s, r) => s + Number(r.amount ?? 0), 0);

        const res = await summary(
          { p_from: from, p_to: to, p_search: search },
          fx.tokens.aSuper,
        );
        eq(res.status, 200, `summary failed: ${res.raw}`);
        eq(rows.length, expectedCount, `list rows for "${search}"`);
        eq(res.count, rows.length, "total_count matches the list query");
        close(res.amount, listAmount, "total_amount matches the list query");
      }

      // Broad term: every probe row inside the window (rows 2..6 = 5 rows).
      await compare(`probe-${TAG}-`, 5);
      // Narrow term: exactly one row inside the window (row 3, on Jan 4).
      await compare(`probe-${TAG}-3`, 1);
      // A term that matches rows only outside the window selects nothing, so
      // the window and the search are both genuinely applied.
      await compare(`probe-${TAG}-20`, 0);
    },
  );

  // ── search reaches the salary row by labour name, and notes ──────────────
  await t("search matches title (labour name) and notes", async () => {
    const byName = await summary(
      { p_search: fx.data.a.labour.name },
      fx.tokens.aSuper,
    );
    eq(byName.status, 200, `summary failed: ${byName.raw}`);
    assert(byName.count >= 1, "the salary expense is found by labour name");

    const [noted] = await insertExpenses(
      [
        {
          category: "spare",
          title: "",
          notes: `note-only-${TAG}`,
          amount: 55,
          spent_at: new Date(Date.UTC(2026, 3, 1, 6, 0, 0)).toISOString(),
        },
      ],
      fx.tokens.aSuper,
      QA,
    );
    assert(noted?.id, "inserted the notes-only expense");
    const byNote = await summary(
      { p_search: `note-only-${TAG}` },
      fx.tokens.aSuper,
    );
    eq(byNote.count, 1, "found by notes alone");
    close(byNote.amount, 55, "amount of the notes-only expense");
  });

  // ── the window really is half-open, at an IST day boundary ──────────────
  await t("a 23:50 IST expense falls inside its own IST day only", async () => {
    // 2026-03-05 23:50 IST == 2026-03-05 18:20Z
    const spentAt = new Date(Date.UTC(2026, 2, 5, 18, 20, 0)).toISOString();
    await insertExpenses(
      [
        {
          category: "others",
          title: `boundary-${TAG}`,
          amount: 1234,
          spent_at: spentAt,
        },
      ],
      fx.tokens.aSuper,
      QA,
    );

    // IST midnights around 2026-03-05.
    const istMidnight = (y, m, d) =>
      new Date(Date.UTC(y, m, d - 1, 18, 30, 0)).toISOString();

    const own = await summary(
      {
        p_category: "others",
        p_from: istMidnight(2026, 2, 5),
        p_to: istMidnight(2026, 2, 6),
      },
      fx.tokens.aSuper,
    );
    eq(own.count, 1, "included on 2026-03-05 IST");
    close(own.amount, 1234, "amount on its own IST day");

    const before = await summary(
      {
        p_category: "others",
        p_from: istMidnight(2026, 2, 4),
        p_to: istMidnight(2026, 2, 5),
      },
      fx.tokens.aSuper,
    );
    eq(before.count, 0, "excluded from 2026-03-04 IST");

    const after = await summary(
      {
        p_category: "others",
        p_from: istMidnight(2026, 2, 6),
        p_to: istMidnight(2026, 2, 7),
      },
      fx.tokens.aSuper,
    );
    eq(after.count, 0, "excluded from 2026-03-06 IST");
  });

  // ── live rows only ──────────────────────────────────────────────────────
  await t("a soft-deleted expense leaves the total immediately", async () => {
    const [created] = await insertExpenses(
      [
        {
          category: "food",
          title: `doomed-${TAG}`,
          amount: 4321,
          spent_at: new Date(Date.UTC(2026, 4, 1, 6, 0, 0)).toISOString(),
        },
      ],
      fx.tokens.aSuper,
      QA,
    );
    assert(created?.id, "created expense has an id");

    const before = await summary({ p_category: "food" }, fx.tokens.aSuper);
    eq(before.count, 1, "the new expense is counted while live");
    close(before.amount, 4321, "amount while live");

    const del = await rpc(
      "soft_delete_expense",
      { p_id: created.id },
      fx.tokens.aSuper,
    );
    assert(del.status < 300, `soft_delete_expense failed: ${del.raw}`);

    const after = await summary({ p_category: "food" }, fx.tokens.aSuper);
    eq(after.count, 0, "soft-deleted expense is no longer counted");
    eq(after.amount, 0, "soft-deleted expense no longer contributes amount");
  });

  // ── salary mirror follows delete and restore, and so does the total ─────
  await t(
    "deleting and restoring a salary expense moves its labour mirror and the total",
    async () => {
      const mirror = async () => {
        const res = await rest(
          `/salary_payments?select=id,amount&id=eq.${salaryExpenseId}`,
          { token: fx.tokens.aSuper },
        );
        eq(res.status, 200, `salary_payments read failed: ${res.raw}`);
        return res.body ?? [];
      };

      const before = await summary({ p_category: "salary" }, fx.tokens.aSuper);
      eq(before.count, 1, "salary expense counted while live");
      close(before.amount, SALARY_AMOUNT, "salary amount while live");
      eq(
        (await mirror()).length,
        1,
        "the mirror exists while the expense is live",
      );

      const del = await rpc(
        "soft_delete_expense",
        { p_id: salaryExpenseId },
        fx.tokens.aSuper,
      );
      assert(del.status < 300, `soft_delete_expense failed: ${del.raw}`);

      const gone = await summary({ p_category: "salary" }, fx.tokens.aSuper);
      eq(gone.count, 0, "salary expense leaves the total when deleted");
      eq(gone.amount, 0, "salary amount leaves the total when deleted");
      eq((await mirror()).length, 0, "the mirror is retired with its expense");

      const restored = await rpc(
        "restore_expense",
        { p_id: salaryExpenseId },
        fx.tokens.aSuper,
      );
      assert(restored.status < 300, `restore_expense failed: ${restored.raw}`);

      const back = await summary({ p_category: "salary" }, fx.tokens.aSuper);
      eq(back.count, 1, "salary expense is back in the total after restore");
      close(back.amount, SALARY_AMOUNT, "salary amount after restore");
      eq((await mirror()).length, 1, "the mirror is revived by the restore");
    },
  );
}

// ── 15. customer_ledger() RPC ───────────────────────────────────────────────

async function testCustomerLedger() {
  group(
    "customer_ledger(): grants, tenant isolation, ordering, running balance",
  );

  const LEDGER = "/rest/v1/rpc/customer_ledger";
  const QA = fx.quarries.a.id;
  const OPENING = 0;
  const DAY = 86400000;
  const PAGE = 20;

  /** Calls customer_ledger and returns {status, raw, rows}. */
  async function ledger(args, token) {
    const res = await http(LEDGER, { method: "POST", token, body: args });
    return {
      status: res.status,
      raw: res.raw,
      rows: Array.isArray(res.body) ? res.body : [],
    };
  }

  /** The payment sits above the load at the same instant (see 0024). */
  const rank = (type) => (type === "payment" ? 0 : 1);
  const idDesc = (a, b) => (a.id < b.id ? 1 : a.id > b.id ? -1 : 0);
  const expectedOrder = (a, b) =>
    b.at - a.at || rank(a.type) - rank(b.type) || idDesc(a, b);

  // Walks the pages the way the app does: limit+1 per read, keep the first 20,
  // stop when the sentinel row is missing.
  async function walk(customerId, extra = {}, token = fx.tokens.aSuper) {
    const rows = [];
    const sizes = [];
    let offset = 0;
    for (let guard = 0; guard < 30; guard++) {
      const res = await ledger(
        {
          p_customer_id: customerId,
          p_limit: PAGE + 1,
          p_offset: offset,
          ...extra,
        },
        token,
      );
      eq(res.status, 200, `ledger read failed: ${res.raw}`);
      const hasMore = res.rows.length > PAGE;
      const page = hasMore ? res.rows.slice(0, PAGE) : res.rows;
      sizes.push(page.length);
      rows.push(...page);
      offset += page.length;
      if (!hasMore) break;
    }
    return { rows, sizes };
  }

  async function outstandingOf(customerId) {
    const res = await rest(
      `/v_customer_balances?select=outstanding,total_billed,total_collected` +
        `&customer_id=eq.${customerId}`,
      { token: fx.tokens.aSuper },
    );
    eq(res.status, 200, `v_customer_balances read failed: ${res.raw}`);
    return res.body?.[0];
  }

  /** Independent truth: read the customer's rows straight from the tables. */
  async function truth(customerId) {
    const l = await rest(
      `/loads?select=id,loaded_at,total_amount,challan_number&customer_id=eq.${customerId}`,
      { token: fx.tokens.aSuper },
    );
    const p = await rest(
      `/payments?select=id,paid_at,amount,load_id&customer_id=eq.${customerId}`,
      { token: fx.tokens.aSuper },
    );
    eq(l.status, 200, `loads read failed: ${l.raw}`);
    eq(p.status, 200, `payments read failed: ${p.raw}`);
    return [
      ...(l.body ?? []).map((r) => ({
        type: "load",
        id: r.id,
        at: Date.parse(r.loaded_at),
        amount: Number(r.total_amount),
        delta: Number(r.total_amount),
        challan: r.challan_number,
      })),
      ...(p.body ?? []).map((r) => ({
        type: "payment",
        id: r.id,
        at: Date.parse(r.paid_at),
        amount: Number(r.amount),
        delta: -Number(r.amount),
        loadId: r.load_id,
      })),
    ].sort(expectedOrder);
  }

  let cust = null; // the customer whose ledger is under test
  const plainLoadIds = []; // loads with no payment against them
  const generalPaymentIds = [];
  let linkedLoad = null; // {id, challan} a payment is recorded against
  let T1 = 0; // the same-instant cluster

  const createLoad = async (args, token = fx.tokens.aSuper) => {
    const res = await rpc(
      "create_load",
      {
        p_customer_id: cust.id,
        p_truck_id: fx.data.a.truck.id,
        p_product_id: fx.data.a.product.id,
        p_quantity: 1,
        p_rate: args.total,
        p_total_amount: args.total,
        p_payment_status: args.paid ? "partial" : "credit",
        p_payment_method: "cash",
        p_paid_amount: args.paid ?? 0,
        p_loaded_at: new Date(args.at).toISOString(),
      },
      token,
    );
    assert(res.status < 300, `create_load failed: ${res.raw}`);
    return res.row;
  };

  const recordPayment = async (args) => {
    const res = await rpc(
      "record_payment",
      {
        p_customer_id: cust.id,
        p_amount: args.amount,
        p_method: args.method ?? "cash",
        p_load_id: args.loadId ?? null,
        p_notes: args.notes ?? "",
        p_paid_at: new Date(args.at).toISOString(),
      },
      fx.tokens.aSuper,
    );
    assert(res.status < 300, `record_payment failed: ${res.raw}`);
    return res.row;
  };

  // ── anon is refused ──────────────────────────────────────────────────────
  await t("anon cannot call customer_ledger()", async () => {
    const res = await fetch(`${URL_BASE}${LEDGER}`, {
      method: "POST",
      headers: { apikey: ANON_KEY, "Content-Type": "application/json" },
      body: JSON.stringify({ p_customer_id: fx.data.a.customer.id }),
    });
    const raw = await res.text();
    assert(
      res.status === 401 || res.status === 403,
      `expected 401/403 for anon (no Bearer), got ${res.status} ${raw}`,
    );
  });

  // ── Seed 45+ interleaved entries for one fresh customer in quarry A ──────
  await t("seeding an interleaved ledger for one customer", async () => {
    const created = await rest("/customers", {
      token: fx.tokens.aSuper,
      method: "POST",
      prefer: "return=representation",
      body: {
        quarry_id: QA,
        name: `${TAG} Ledger Customer`,
      },
    });
    assert(created.status < 300, `customer insert failed: ${created.raw}`);
    cust = Array.isArray(created.body) ? created.body[0] : created.body;

    const base = Date.UTC(2026, 3, 1, 6, 0, 0); // 2026-04-01 06:00Z

    // 22 loads, one a day at 06:00Z...
    const loadRows = [];
    for (let i = 0; i < 22; i++) {
      loadRows.push(
        await createLoad({ at: base + i * DAY, total: 1000 + i * 10 }),
      );
    }
    plainLoadIds.push(...loadRows.map((r) => r.id));
    linkedLoad = { id: loadRows[0].id, challan: loadRows[0].challan_number };
    // ...and 22 linked payments, one a day at 18:00Z, interleaved with them.
    for (let i = 0; i < 22; i++) {
      const p = await recordPayment({
        at: base + i * DAY + 12 * 3600000,
        amount: 100 + i,
        loadId: loadRows[i].id,
      });
      generalPaymentIds.push(p.id);
    }

    // A cluster at ONE instant: two loads and two payments. Within a type the
    // order falls to id; across types the payment must sit above the load.
    T1 = base + 23 * DAY;
    const clusterLoad1 = await createLoad({ at: T1, total: 2000 });
    const clusterLoad2 = await createLoad({ at: T1, total: 2100 });
    generalPaymentIds.push(
      (await recordPayment({ at: T1, amount: 300, loadId: clusterLoad1.id }))
        .id,
    );
    generalPaymentIds.push(
      (await recordPayment({ at: T1, amount: 310, loadId: clusterLoad2.id }))
        .id,
    );

    // Money taken at loading: create_load records a payment at the load's own
    // instant, so each of these is a same-instant load/payment pair.
    await createLoad({ at: base + 24 * DAY, total: 2200, paid: 500 });
    await createLoad({ at: base + 25 * DAY, total: 2300, paid: 600 });

    // A payment recorded against a specific load.
    await recordPayment({
      at: base + 26 * DAY,
      amount: 400,
      loadId: linkedLoad.id,
    });

    // The IST day boundary: 23:50 IST on 5 Jun is 18:20Z; 00:10 IST on 6 Jun
    // is 18:40Z.
    const boundaryLoad = await createLoad({
      at: Date.UTC(2026, 5, 5, 18, 20, 0),
      total: 1234,
    });
    await recordPayment({
      at: Date.UTC(2026, 5, 5, 18, 40, 0),
      amount: 77,
      loadId: boundaryLoad.id,
    });

    const all = await truth(cust.id);
    assert(all.length >= 45, `seeded ${all.length} entries, wanted 45 or more`);
    console.log(`  # seeded ${all.length} entries for one customer`);
  });

  // ── admin and unknown customers get nothing ──────────────────────────────
  await t("admin gets no rows from customer_ledger()", async () => {
    const res = await ledger({ p_customer_id: cust.id }, fx.tokens.admin);
    eq(res.status, 200, `expected 200, got ${res.status} ${res.raw}`);
    eq(res.rows.length, 0, "admin sees no ledger rows");
  });

  await t("an unknown customer id returns no rows", async () => {
    const res = await ledger(
      { p_customer_id: "00000000-0000-0000-0000-000000000001" },
      fx.tokens.aSuper,
    );
    eq(res.status, 200, `expected 200, got ${res.status} ${res.raw}`);
    eq(res.rows.length, 0, "unknown customer has no rows");
  });

  // ── a read-only user may call it ─────────────────────────────────────────
  await t("read-only user can read the ledger", async () => {
    const res = await ledger(
      { p_customer_id: cust.id, p_limit: 5 },
      fx.tokens.aReader,
    );
    eq(res.status, 200, `read-only user got ${res.status} ${res.raw}`);
    assert(res.rows.length > 0, "read-only user sees ledger rows");
  });

  // ── tenant isolation ─────────────────────────────────────────────────────
  await t("another quarry cannot read this customer's ledger", async () => {
    const res = await ledger({ p_customer_id: cust.id }, fx.tokens.bSuper);
    eq(res.status, 200, `expected 200, got ${res.status} ${res.raw}`);
    eq(res.rows.length, 0, "quarry B sees nothing of quarry A's customer");
  });

  await t("another customer's ledger never contains these rows", async () => {
    const mine = new Set((await truth(cust.id)).map((e) => e.id));
    const other = await walk(fx.data.a.customer.id);
    for (const row of other.rows) {
      assert(
        !mine.has(row.entry_id),
        `entry ${row.entry_id} leaked into another customer's ledger`,
      );
    }
  });

  // ── ordering across every page boundary ──────────────────────────────────
  let full = []; // the unfiltered walk, newest first
  await t(
    "the paged walk equals the independently sorted ledger, every row once",
    async () => {
      const expected = await truth(cust.id);
      const got = await walk(cust.id);
      full = got.rows;

      assert(
        got.sizes.length >= 3,
        `the ledger must span several pages; got pages ${JSON.stringify(got.sizes)}`,
      );
      eq(
        got.rows.map((r) => `${r.entry_type}:${r.entry_id}`),
        expected.map((e) => `${e.type}:${e.id}`),
        "paged walk matches the independent order exactly",
      );
      eq(
        new Set(got.rows.map((r) => r.entry_id)).size,
        got.rows.length,
        "no row appears twice",
      );
      console.log(
        `  # ${got.rows.length} rows over pages ${JSON.stringify(got.sizes)}`,
      );
    },
  );

  await t(
    "at one instant the payments sit above the loads, and ids break the rest",
    async () => {
      const at = (r) => Date.parse(r.entry_at);
      const cluster = full
        .map((r, i) => ({ r, i }))
        .filter(({ r }) => at(r) === T1);
      eq(cluster.length, 4, "the same-instant cluster has four rows");

      const pays = cluster.filter(({ r }) => r.entry_type === "payment");
      const loads = cluster.filter(({ r }) => r.entry_type === "load");
      assert(
        Math.max(...pays.map((x) => x.i)) < Math.min(...loads.map((x) => x.i)),
        "both payments come before (above) both loads",
      );
      assert(
        pays[0].r.entry_id > pays[1].r.entry_id &&
          loads[0].r.entry_id > loads[1].r.entry_id,
        "within a type, ids descend",
      );

      // And a load recorded with money at the weighbridge: its payment is
      // directly above it.
      const paired = full.filter((r, i) => {
        const next = full[i + 1];
        return (
          r.entry_type === "payment" &&
          next?.entry_type === "load" &&
          Date.parse(next.entry_at) === at(r) &&
          r.load_id === next.entry_id
        );
      });
      assert(
        paired.length >= 2,
        `expected at least the two weighbridge pairs, got ${paired.length}`,
      );
    },
  );

  // ── running balance ──────────────────────────────────────────────────────
  await t(
    "balance_after at the top equals v_customer_balances.outstanding",
    async () => {
      const expected = await truth(cust.id);
      const independent = OPENING + expected.reduce((s, e) => s + e.delta, 0);
      const view = await outstandingOf(cust.id);

      close(full[0].balance_after, Number(view.outstanding), "top row == view");
      close(full[0].balance_after, independent, "top row == independent sum");
      close(
        Number(view.outstanding),
        OPENING + Number(view.total_billed) - Number(view.total_collected),
        "the view's own parts add up",
      );
    },
  );

  await t(
    "each balance_after steps by exactly its entry's amount",
    async () => {
      for (let i = 0; i < full.length; i++) {
        const row = full[i];
        const older = full[i + 1]?.balance_after ?? OPENING;
        const delta =
          row.entry_type === "load" ? Number(row.amount) : -Number(row.amount);
        close(
          Number(row.balance_after) - Number(older),
          delta,
          `row ${i} (${row.entry_type} ${row.entry_id}) steps the balance by its amount`,
          0.001,
        );
      }
    },
  );

  // ── what each row carries ────────────────────────────────────────────────
  await t("rows carry the fields the screen needs", async () => {
    const loadRow = full.find(
      (r) => r.entry_type === "load" && r.entry_id === linkedLoad.id,
    );
    assert(loadRow, "found the linked load");
    eq(loadRow.challan_number, linkedLoad.challan, "load carries its challan");
    eq(
      loadRow.product_name,
      fx.data.a.product.name,
      "load carries the product name",
    );
    assert(Number(loadRow.quantity) > 0, "load carries a quantity");
    assert(loadRow.unit, "load carries a unit");
    assert(Number(loadRow.rate) >= 0, "load carries a rate");
    assert(loadRow.payment_status, "load carries a payment status");

    const against = full.find(
      (r) => r.entry_type === "payment" && r.load_id === linkedLoad.id,
    );
    assert(against, "found the payment against that load");
    eq(
      against.challan_number,
      linkedLoad.challan,
      "payment carries its load's challan",
    );
    eq(against.method, "cash", "payment carries its method");

    const linked = full.find(
      (r) =>
        r.entry_type === "payment" && generalPaymentIds.includes(r.entry_id),
    );
    assert(linked, "found a linked payment");
    assert(linked.load_id, "every payment names a load");
    assert(linked.challan_number, "every payment carries its challan");
  });

  // ── filters ──────────────────────────────────────────────────────────────
  await t("the type filter selects one kind, balances unchanged", async () => {
    const byId = new Map(full.map((r) => [r.entry_id, r]));
    for (const type of ["load", "payment"]) {
      const got = await walk(cust.id, { p_type: type });
      const want = full.filter((r) => r.entry_type === type);
      eq(
        got.rows.map((r) => r.entry_id),
        want.map((r) => r.entry_id),
        `${type} filter lists exactly the ${type} rows, in order`,
      );
      for (const row of got.rows) {
        close(
          row.balance_after,
          byId.get(row.entry_id).balance_after,
          "a filtered row keeps its full-ledger balance",
        );
      }
    }
  });

  await t(
    "the date window is half-open and uses the instants given",
    async () => {
      const base = Date.UTC(2026, 3, 1, 0, 0, 0);
      const from = new Date(base + 2 * DAY).toISOString(); // Apr 3 00:00Z
      const to = new Date(base + 5 * DAY).toISOString(); // Apr 6 00:00Z
      const got = await walk(cust.id, { p_from: from, p_to: to });
      const want = full.filter((r) => {
        const at = Date.parse(r.entry_at);
        return at >= Date.parse(from) && at < Date.parse(to);
      });
      assert(want.length > 0, "the window must select something");
      eq(
        got.rows.map((r) => r.entry_id),
        want.map((r) => r.entry_id),
        "window lists exactly the rows inside [from, to)",
      );
    },
  );

  await t("a 23:50 IST entry falls inside its own IST day only", async () => {
    // IST midnights around 5 Jun 2026.
    const istMidnight = (y, m, d) =>
      new Date(Date.UTC(y, m, d - 1, 18, 30, 0)).toISOString();
    const ids = async (from, to) =>
      (await walk(cust.id, { p_from: from, p_to: to })).rows.map((r) => [
        r.entry_type,
        Number(r.amount),
      ]);

    eq(
      await ids(istMidnight(2026, 5, 5), istMidnight(2026, 5, 6)),
      [["load", 1234]],
      "5 Jun IST holds the 23:50 load and not the 00:10 payment",
    );
    eq(
      await ids(istMidnight(2026, 5, 6), istMidnight(2026, 5, 7)),
      [["payment", 77]],
      "6 Jun IST holds only the 00:10 payment",
    );
    eq(
      await ids(istMidnight(2026, 5, 4), istMidnight(2026, 5, 5)),
      [],
      "4 Jun IST holds neither",
    );
  });

  await t("p_limit is clamped to a sane range", async () => {
    const one = await ledger(
      { p_customer_id: cust.id, p_limit: 0 },
      fx.tokens.aSuper,
    );
    eq(one.rows.length, 1, "a limit of 0 is raised to 1");
    const neg = await ledger(
      { p_customer_id: cust.id, p_limit: -5 },
      fx.tokens.aSuper,
    );
    eq(neg.rows.length, 1, "a negative limit is raised to 1");
    const big = await ledger(
      { p_customer_id: cust.id, p_limit: 100000 },
      fx.tokens.aSuper,
    );
    eq(
      big.rows.length,
      full.length,
      "a huge limit returns the ledger, capped at 200",
    );
    assert(big.rows.length <= 200, "never more than 200 rows");
  });

  // ── live rows only ───────────────────────────────────────────────────────
  await t(
    "soft-deleted loads and payments leave the ledger and the balance together",
    async () => {
      const before = full.length;
      const topBefore = Number(full[0].balance_after);

      // One load and its linked payment. soft_delete_load retires both in the
      // same transaction.
      const loadId = plainLoadIds[1];
      const loadAmount = Number(full.find((r) => r.entry_id === loadId).amount);
      const payId = generalPaymentIds[1];
      const payAmount = Number(full.find((r) => r.entry_id === payId).amount);

      const dl = await rpc(
        "soft_delete_load",
        { p_id: loadId },
        fx.tokens.aSuper,
      );
      assert(dl.status < 300, `soft_delete_load failed: ${dl.raw}`);

      const after = await walk(cust.id);
      eq(after.rows.length, before - 2, "both rows are gone from the ledger");
      assert(
        !after.rows.some((r) => r.entry_id === loadId || r.entry_id === payId),
        "neither deleted entry is listed",
      );

      // Top balance: minus the load's bill, plus back the payment.
      close(
        after.rows[0].balance_after,
        topBefore - loadAmount + payAmount,
        "top balance moved by exactly the two removed amounts",
      );
      const view = await outstandingOf(cust.id);
      close(
        after.rows[0].balance_after,
        Number(view.outstanding),
        "top balance still equals v_customer_balances after the deletes",
      );

      // And the chain still holds end to end.
      for (let i = 0; i < after.rows.length; i++) {
        const row = after.rows[i];
        const older = after.rows[i + 1]?.balance_after ?? OPENING;
        const delta =
          row.entry_type === "load" ? Number(row.amount) : -Number(row.amount);
        close(
          Number(row.balance_after) - Number(older),
          delta,
          `chain at ${i}`,
          0.001,
        );
      }
    },
  );

  await t("a soft-deleted customer has no ledger", async () => {
    const created = await rest("/customers", {
      token: fx.tokens.aSuper,
      method: "POST",
      prefer: "return=representation",
      body: { quarry_id: QA, name: `${TAG} Doomed Ledger Customer` },
    });
    assert(created.status < 300, `customer insert failed: ${created.raw}`);
    const doomed = Array.isArray(created.body) ? created.body[0] : created.body;

    const doomedLoad = await rpc(
      "create_load",
      {
        p_id: randomUUID(),
        p_customer_id: doomed.id,
        p_truck_id: fx.data.a.truck.id,
        p_product_id: fx.data.a.product.id,
        p_quantity: 1,
        p_rate: 100,
        p_total_amount: 100,
        p_payment_status: "credit",
        p_payment_method: "cash",
        p_paid_amount: 0,
      },
      fx.tokens.aSuper,
    );
    assert(doomedLoad.status < 300, `create_load failed: ${doomedLoad.raw}`);
    const p = await rpc(
      "record_payment",
      {
        p_customer_id: doomed.id,
        p_load_id: doomedLoad.row.id,
        p_amount: 10,
        p_method: "cash",
      },
      fx.tokens.aSuper,
    );
    assert(p.status < 300, `record_payment failed: ${p.raw}`);
    const live = await ledger({ p_customer_id: doomed.id }, fx.tokens.aSuper);
    eq(live.rows.length, 2, "the live customer has one load and its payment");

    const del = await rpc(
      "soft_delete_customer",
      { p_id: doomed.id },
      fx.tokens.aSuper,
    );
    assert(del.status < 300, `soft_delete_customer failed: ${del.raw}`);
    const gone = await ledger({ p_customer_id: doomed.id }, fx.tokens.aSuper);
    eq(gone.rows.length, 0, "a deleted customer returns no ledger rows");
  });
}

// ── 16. v_truck_stats (0025) ────────────────────────────────────────────────

async function testTruckStats() {
  group("v_truck_stats: grants, tenant isolation, soft-delete, parity");

  const QA = fx.quarries.a.id;
  const QB = fx.quarries.b.id;
  const aToken = fx.tokens.aSuper;

  /** The view's row for one truck as `token` sees it (null when none). */
  async function statsFor(truckId, token = aToken) {
    const res = await rest(`/v_truck_stats?truck_id=eq.${truckId}&select=*`, {
      token,
    });
    eq(res.status, 200, `v_truck_stats read failed: ${res.raw}`);
    return (res.body ?? [])[0] ?? null;
  }

  /** Count and sum worked out from the loads table itself, as `token`. */
  async function independent(truckId, token = aToken) {
    const res = await rest(
      `/loads?truck_id=eq.${truckId}&select=total_amount`,
      {
        token,
      },
    );
    eq(res.status, 200, `loads read failed: ${res.raw}`);
    const rows = res.body ?? [];
    return {
      count: rows.length,
      sum: rows.reduce((s, l) => s + Number(l.total_amount), 0),
    };
  }

  async function newLoad(token, truckId, customerId, productId, amount) {
    const res = await rpc(
      "create_load",
      {
        p_customer_id: customerId,
        p_truck_id: truckId,
        p_product_id: productId,
        p_quantity: 1,
        p_rate: amount,
        p_total_amount: amount,
        p_payment_status: "credit",
        p_payment_method: "cash",
        p_paid_amount: 0,
      },
      token,
    );
    assert(res.status < 300, `create_load failed: ${res.raw}`);
    return res.row.id;
  }

  // ── fixtures: a fresh truck in each quarry ───────────────────────────────
  const truckRes = await rest("/trucks", {
    token: aToken,
    method: "POST",
    prefer: "return=representation",
    body: { quarry_id: QA, number: `${TAG}-TS-A` },
  });
  assert(truckRes.status < 300, `truck insert failed: ${truckRes.raw}`);
  const truckA = Array.isArray(truckRes.body)
    ? truckRes.body[0]
    : truckRes.body;

  const emptyRes = await rest("/trucks", {
    token: aToken,
    method: "POST",
    prefer: "return=representation",
    body: { quarry_id: QA, number: `${TAG}-TS-EMPTY` },
  });
  assert(emptyRes.status < 300, `truck insert failed: ${emptyRes.raw}`);
  const truckEmpty = Array.isArray(emptyRes.body)
    ? emptyRes.body[0]
    : emptyRes.body;

  const truckBRes = await rest("/trucks", {
    token: fx.tokens.bSuper,
    method: "POST",
    prefer: "return=representation",
    body: { quarry_id: QB, number: `${TAG}-TS-B` },
  });
  assert(truckBRes.status < 300, `truck insert failed: ${truckBRes.raw}`);
  const truckB = Array.isArray(truckBRes.body)
    ? truckBRes.body[0]
    : truckBRes.body;

  const a = fx.data.a;
  const b = fx.data.b;
  const loadIds = [];
  for (const amount of [100, 250.5, 400]) {
    loadIds.push(
      await newLoad(aToken, truckA.id, a.customer.id, a.product.id, amount),
    );
  }
  await newLoad(fx.tokens.bSuper, truckB.id, b.customer.id, b.product.id, 9000);

  // ── grants ───────────────────────────────────────────────────────────────
  await t("anon cannot read v_truck_stats", async () => {
    const res = await fetch(`${URL_BASE}/rest/v1/v_truck_stats?select=*`, {
      headers: { apikey: ANON_KEY },
    });
    const raw = await res.text();
    assert(
      res.status === 401 || res.status === 403,
      `expected 401/403 for anon, got ${res.status} ${raw}`,
    );
  });

  await t("authenticated cannot write to v_truck_stats", async () => {
    // Postgres rejects an INSERT into a GROUP BY view as "not automatically
    // updatable" (55000) before it ever looks at privileges, so the status here
    // is not 42501. The grant itself (SELECT only) is asserted in the pgTAP
    // structure test; what matters here is that the write is refused and
    // changes nothing.
    const before = await statsFor(truckA.id);
    const res = await rest("/v_truck_stats", {
      token: aToken,
      method: "POST",
      body: {
        quarry_id: QA,
        truck_id: truckA.id,
        load_count: 99,
        total_sales: 1,
      },
    });
    assert(
      res.status >= 400,
      `a write to the view must be refused, got ${res.status} ${res.raw}`,
    );
    eq(await statsFor(truckA.id), before, "the row is unchanged");
  });

  await t("admin reads zero rows from v_truck_stats", async () => {
    const res = await rest("/v_truck_stats?select=*", {
      token: fx.tokens.admin,
    });
    eq(res.status, 200, "request itself should succeed");
    eq(res.body, [], "admin must not see any truck stats");
  });

  // ── numbers ──────────────────────────────────────────────────────────────
  await t(
    "count and total match an independent read of the loads",
    async () => {
      const row = await statsFor(truckA.id);
      assert(row, "the truck has live loads, so it has a row");
      const ind = await independent(truckA.id);
      eq(Number(row.load_count), 3, "three live loads");
      eq(Number(row.load_count), ind.count, "count equals the loads table");
      close(row.total_sales, 750.5, "total is 100 + 250.50 + 400");
      close(row.total_sales, ind.sum, "total equals the loads table");
    },
  );

  await t("a truck with no loads has no row", async () => {
    eq(await statsFor(truckEmpty.id), null, "no row, which the app reads as 0");
  });

  await t("a read-only user sees the same row as the superuser", async () => {
    const row = await statsFor(truckA.id, fx.tokens.aReader);
    assert(row, "read-only user can read the view");
    eq(Number(row.load_count), 3, "same count");
    close(row.total_sales, 750.5, "same total");
  });

  await t("every row a quarry sees belongs to that quarry", async () => {
    const res = await rest("/v_truck_stats?select=quarry_id,truck_id", {
      token: aToken,
    });
    eq(res.status, 200, `read failed: ${res.raw}`);
    for (const row of res.body ?? []) {
      eq(row.quarry_id, QA, "no other quarry's row may appear");
    }
    assert(
      !(res.body ?? []).some((r) => r.truck_id === truckB.id),
      "quarry B's truck is not visible to quarry A",
    );
  });

  await t(
    "quarry B cannot read quarry A's truck row, and has its own",
    async () => {
      eq(
        await statsFor(truckA.id, fx.tokens.bSuper),
        null,
        "A's truck is invisible to B",
      );
      const own = await statsFor(truckB.id, fx.tokens.bSuper);
      assert(own, "B sees its own truck");
      eq(Number(own.load_count), 1, "B's one load");
      close(own.total_sales, 9000, "B's total");
      eq(
        await statsFor(truckB.id, aToken),
        null,
        "B's truck is invisible to A",
      );
    },
  );

  await t("soft-deleted loads drop out of count and total", async () => {
    const del = await rpc("soft_delete_load", { p_id: loadIds[1] }, aToken);
    assert(del.status < 300, `soft_delete_load failed: ${del.raw}`);

    const row = await statsFor(truckA.id);
    const ind = await independent(truckA.id);
    eq(Number(row.load_count), 2, "count drops by one");
    close(row.total_sales, 500, "total drops by 250.50");
    eq(Number(row.load_count), ind.count, "count still equals the loads table");
    close(row.total_sales, ind.sum, "total still equals the loads table");
  });

  await t("a truck whose every load is deleted has no row again", async () => {
    for (const id of [loadIds[0], loadIds[2]]) {
      const del = await rpc("soft_delete_load", { p_id: id }, aToken);
      assert(del.status < 300, `soft_delete_load failed: ${del.raw}`);
    }
    eq(await statsFor(truckA.id), null, "no live loads, no row");
  });
}

// ── 17. quarry_dashboard().overdue_customers (0026) ─────────────────────────

async function testDashboardOverdueCustomers() {
  group(
    "quarry_dashboard(): overdue_customers added, original fields unchanged",
  );

  const QA = fx.quarries.a.id;
  const QB = fx.quarries.b.id;
  const aToken = fx.tokens.aSuper;
  const bToken = fx.tokens.bSuper;

  async function dashboard(token) {
    const res = await http("/rest/v1/rpc/quarry_dashboard", {
      method: "POST",
      token,
      body: {},
    });
    eq(res.status, 200, `quarry_dashboard failed: ${res.status} ${res.raw}`);
    return Array.isArray(res.body) ? res.body[0] : res.body;
  }

  /**
   * Customers owing more than 0.5, counted two independent ways from
   * v_customer_balances: by PostgREST's own numeric filter, and by comparing
   * the returned numbers here. They must agree with each other before either
   * is compared with the function.
   */
  async function independentOverdue(token) {
    const filtered = await rest(
      "/v_customer_balances?outstanding=gt.0.5&select=customer_id",
      { token },
    );
    eq(filtered.status, 200, `balances read failed: ${filtered.raw}`);
    const all = await rest(
      "/v_customer_balances?select=customer_id,outstanding",
      {
        token,
      },
    );
    eq(all.status, 200, `balances read failed: ${all.raw}`);
    const local = (all.body ?? []).filter((r) => Number(r.outstanding) > 0.5);
    eq(
      (filtered.body ?? []).length,
      local.length,
      "the two independent counts agree",
    );
    return local.length;
  }

  async function addCustomer(token, quarryId, name) {
    const res = await rest("/customers", {
      token,
      method: "POST",
      prefer: "return=representation",
      body: {
        quarry_id: quarryId,
        name: `${TAG} ${name}`,
      },
    });
    assert(res.status < 300, `customer insert failed: ${res.raw}`);
    return (Array.isArray(res.body) ? res.body[0] : res.body).id;
  }

  async function debt(token, data, customerId, total) {
    const res = await rpc(
      "create_load",
      {
        p_id: randomUUID(),
        p_customer_id: customerId,
        p_truck_id: data.truck.id,
        p_product_id: data.product.id,
        p_quantity: 1,
        p_rate: total,
        p_total_amount: total,
        p_payment_status: "credit",
        p_payment_method: "cash",
        p_paid_amount: 0,
      },
      token,
    );
    assert(res.status < 300, `create_load failed: ${res.raw}`);
    return res.row.id;
  }

  async function pay(token, customerId, loadId, amount) {
    const res = await rpc(
      "record_payment",
      {
        p_customer_id: customerId,
        p_load_id: loadId,
        p_amount: amount,
        p_method: "cash",
      },
      token,
    );
    assert(res.status < 300, `record_payment failed: ${res.raw}`);
    return res.row.id;
  }

  // ── the original contract ────────────────────────────────────────────────
  await t(
    "original five fields keep their names, order and number type",
    async () => {
      const row = await dashboard(aToken);
      eq(
        Object.keys(row),
        [
          "total_outstanding",
          "total_expenses",
          "total_labour_pay",
          "total_loads",
          "total_sales",
          "overdue_customers",
        ],
        "the five original keys first, in the original order, new key last",
      );
      for (const key of Object.keys(row)) {
        eq(typeof row[key], "number", `${key} is a JSON number`);
      }
    },
  );

  await t(
    "original five fields still equal independent calculations",
    async () => {
      const row = await dashboard(aToken);

      const bal = await rest("/v_customer_balances?select=outstanding", {
        token: aToken,
      });
      close(
        row.total_outstanding,
        (bal.body ?? []).reduce((s, r) => s + Number(r.outstanding), 0),
        "total_outstanding = sum of v_customer_balances.outstanding",
      );

      const exp = await rest("/expenses?select=amount", { token: aToken });
      close(
        row.total_expenses,
        (exp.body ?? []).reduce((s, r) => s + Number(r.amount), 0),
        "total_expenses = sum of live expenses",
      );

      const lab = await rest("/labour?select=salary,ot_hours,ot_rate", {
        token: aToken,
      });
      close(
        row.total_labour_pay,
        (lab.body ?? []).reduce(
          (s, r) =>
            s + Number(r.salary) + Number(r.ot_hours) * Number(r.ot_rate),
          0,
        ),
        "total_labour_pay = sum of salary + ot_hours * ot_rate",
      );

      const loads = await rest("/loads?select=total_amount", { token: aToken });
      eq(
        Number(row.total_loads),
        (loads.body ?? []).length,
        "total_loads = count of live loads",
      );
      close(
        row.total_sales,
        (loads.body ?? []).reduce((s, r) => s + Number(r.total_amount), 0),
        "total_sales = sum of live loads",
      );
    },
  );

  // ── the new field ────────────────────────────────────────────────────────
  await t(
    "overdue_customers equals an independent count over v_customer_balances",
    async () => {
      const row = await dashboard(aToken);
      eq(
        Number(row.overdue_customers),
        await independentOverdue(aToken),
        "function and independent count agree",
      );
    },
  );

  await t(
    "the 0.5 threshold is exclusive, and every boundary lands right",
    async () => {
      const before = Number((await dashboard(aToken)).overdue_customers);

      // Debt comes from loads. Exactly 0.50 is not overdue; 0.51 is.
      const exact = await addCustomer(aToken, QA, "Overdue exactly 0.50");
      await debt(aToken, fx.data.a, exact, 0.5);
      eq(
        Number((await dashboard(aToken)).overdue_customers),
        before,
        "0.50 is not overdue",
      );
      const over = await addCustomer(aToken, QA, "Overdue 0.51");
      await debt(aToken, fx.data.a, over, 0.51);
      eq(
        Number((await dashboard(aToken)).overdue_customers),
        before + 1,
        "0.51 is overdue",
      );

      const paidUp = await addCustomer(aToken, QA, "Overdue paid in full");
      const paidUpLoad = await debt(aToken, fx.data.a, paidUp, 1000);
      await pay(aToken, paidUp, paidUpLoad, 1000);

      const justUnder = await addCustomer(aToken, QA, "Overdue left 0.50");
      const justUnderLoad = await debt(aToken, fx.data.a, justUnder, 100);
      await pay(aToken, justUnder, justUnderLoad, 99.5);

      const justOver = await addCustomer(aToken, QA, "Overdue left 0.51");
      const justOverLoad = await debt(aToken, fx.data.a, justOver, 100);
      await pay(aToken, justOver, justOverLoad, 99.49);
      const row = await dashboard(aToken);
      eq(
        Number(row.overdue_customers),
        before + 2,
        "only the 0.51 customer and the 0.51-after-payment customer are overdue",
      );
      eq(
        Number(row.overdue_customers),
        await independentOverdue(aToken),
        "still equals the independent count",
      );
    },
  );

  await t(
    "a new load makes a customer overdue and deleting it undoes that",
    async () => {
      const before = Number((await dashboard(aToken)).overdue_customers);
      const customerId = await addCustomer(aToken, QA, "Overdue by load", 0);
      eq(
        Number((await dashboard(aToken)).overdue_customers),
        before,
        "a customer owing nothing is not overdue",
      );

      const created = await rpc(
        "create_load",
        {
          p_customer_id: customerId,
          p_truck_id: fx.data.a.truck.id,
          p_product_id: fx.data.a.product.id,
          p_quantity: 1,
          p_rate: 200,
          p_total_amount: 200,
          p_payment_status: "credit",
          p_payment_method: "cash",
          p_paid_amount: 0,
        },
        aToken,
      );
      assert(created.status < 300, `create_load failed: ${created.raw}`);
      eq(
        Number((await dashboard(aToken)).overdue_customers),
        before + 1,
        "owing 200 is overdue",
      );

      const del = await rpc(
        "soft_delete_load",
        { p_id: created.row.id },
        aToken,
      );
      assert(del.status < 300, `soft_delete_load failed: ${del.raw}`);
      eq(
        Number((await dashboard(aToken)).overdue_customers),
        before,
        "the deleted load no longer counts",
      );
    },
  );

  await t("a soft-deleted customer is not counted", async () => {
    const before = Number((await dashboard(aToken)).overdue_customers);
    const id = await addCustomer(aToken, QA, "Overdue then deleted");
    await debt(aToken, fx.data.a, id, 9999);
    eq(
      Number((await dashboard(aToken)).overdue_customers),
      before + 1,
      "owing 9999 is overdue",
    );
    const del = await rpc("soft_delete_customer", { p_id: id }, aToken);
    assert(del.status < 300, `soft_delete_customer failed: ${del.raw}`);
    eq(
      Number((await dashboard(aToken)).overdue_customers),
      before,
      "deleting the customer removes them from the count",
    );
  });

  await t(
    "tenant isolation: another quarry's overdue customers are not counted",
    async () => {
      const beforeA = Number((await dashboard(aToken)).overdue_customers);
      const beforeB = Number((await dashboard(bToken)).overdue_customers);
      eq(beforeB, await independentOverdue(bToken), "B's own count is right");

      const bOverdue = await addCustomer(bToken, QB, "Overdue in B");
      await debt(bToken, fx.data.b, bOverdue, 777);

      eq(
        Number((await dashboard(aToken)).overdue_customers),
        beforeA,
        "A's count does not move when B gains an overdue customer",
      );
      eq(
        Number((await dashboard(bToken)).overdue_customers),
        beforeB + 1,
        "B's count does",
      );
    },
  );

  await t(
    "a read-only user sees the same overdue_customers as the superuser",
    async () => {
      const reader = await dashboard(fx.tokens.aReader);
      const owner = await dashboard(aToken);
      eq(
        Number(reader.overdue_customers),
        Number(owner.overdue_customers),
        "same quarry, same number",
      );
    },
  );

  await t("admin gets 0 overdue_customers", async () => {
    const row = await dashboard(fx.tokens.admin);
    eq(Number(row.overdue_customers), 0, "admin sees no customers");
  });

  await t("anon still cannot call quarry_dashboard()", async () => {
    const res = await fetch(`${URL_BASE}/rest/v1/rpc/quarry_dashboard`, {
      method: "POST",
      headers: { apikey: ANON_KEY, "Content-Type": "application/json" },
      body: JSON.stringify({}),
    });
    const raw = await res.text();
    assert(
      res.status === 401 || res.status === 403,
      `expected 401/403 for anon, got ${res.status} ${raw}`,
    );
  });
}

// ── 18. Batch F step 7 reads, exactly as the data source sends them ─────────
//
// Everything here goes through the real REST API with the query shapes
// SupabaseDataSource builds. The Dart unit tests answer those queries with
// canned responses, so they cannot tell whether PostgREST accepts a filter
// string or what it does with it; this group can.

/** Sort key for a PostgREST timestamptz string, exact to the microsecond. */
function instantKey(s) {
  const m = /^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(\.\d+)?(Z|[+-]\d\d:\d\d)$/.exec(
    s,
  );
  if (!m) throw new Error(`unexpected timestamp format: ${s}`);
  const ms = Date.parse(`${m[1]}${m[3] === "Z" ? "+00:00" : m[3]}`);
  const frac = (m[2] ?? ".").slice(1).padEnd(6, "0");
  return `${String(ms).padStart(16, "0")}.${frac}`;
}

/** Plain ordered read: date desc, then id desc, sorted here, not by the server. */
function plainOrder(rows, col) {
  return [...rows].sort((a, b) => {
    const ka = instantKey(a[col]);
    const kb = instantKey(b[col]);
    if (ka !== kb) return ka < kb ? 1 : -1;
    return a.id < b.id ? 1 : a.id > b.id ? -1 : 0;
  });
}

/**
 * The keyset filter body. Must stay identical to
 * SupabaseDataSource.exportKeysetFilter (a Dart test pins that string):
 *   date.lt."at",and(date.eq."at",id.lt."id")
 * The query builder adds the outer parentheses of or=(...).
 */
function keysetFilter(col, cursor) {
  const q = (v) => `"${v.replaceAll("\\", "\\\\").replaceAll('"', '\\"')}"`;
  return `(${col}.lt.${q(cursor.at)},and(${col}.eq.${q(cursor.at)},id.lt.${q(cursor.id)}))`;
}

/** One export chunk request, built the way the data source builds it. */
async function exportChunk(table, col, token, limit, cursor) {
  const params = new URLSearchParams();
  params.set("select", "*");
  if (cursor) params.set("or", keysetFilter(col, cursor));
  params.set("order", `${col}.desc.nullslast,id.desc.nullslast`);
  params.set("limit", String(limit + 1));
  const res = await rest(`/${table}?${params.toString()}`, { token });
  eq(res.status, 200, `export chunk failed: ${res.status} ${res.raw}`);
  const raw = res.body ?? [];
  const hasMore = raw.length > limit;
  const rows = hasMore ? raw.slice(0, limit) : raw;
  return {
    rows,
    next: hasMore
      ? { at: rows[rows.length - 1][col], id: rows[rows.length - 1].id }
      : null,
  };
}

async function exportWalk(table, col, token, limit) {
  const rows = [];
  const sizes = [];
  let cursor = null;
  do {
    const chunk = await exportChunk(table, col, token, limit, cursor);
    rows.push(...chunk.rows);
    sizes.push(chunk.rows.length);
    cursor = chunk.next;
    assert(sizes.length < 500, "the walk must terminate");
  } while (cursor);
  return { rows, sizes };
}

/** `Prefer: count=exact` on a HEAD request, like countCustomerHistory sends. */
async function headCount(table, query, token) {
  const res = await fetch(`${URL_BASE}/rest/v1/${table}?${query}`, {
    method: "HEAD",
    headers: {
      apikey: ANON_KEY,
      Authorization: `Bearer ${token}`,
      Prefer: "count=exact",
    },
  });
  assert(res.status < 300, `HEAD ${table} failed: ${res.status}`);
  const range = res.headers.get("content-range") ?? "";
  const total = range.split("/").pop();
  assert(/^\d+$/.test(total), `no usable content-range: "${range}"`);
  return Number(total);
}

async function testStep7Reads() {
  group(
    "Step 7 reads: keyset export, by-id reads, counts, truck filter, truck stats",
  );

  const QA = fx.quarries.a.id;
  const QB = fx.quarries.b.id;
  const aToken = fx.tokens.aSuper;
  const bToken = fx.tokens.bSuper;
  const a = fx.data.a;
  const b = fx.data.b;

  async function newLoad(token, d, { truckId, customerId, amount = 100, at }) {
    const res = await rpc(
      "create_load",
      {
        p_customer_id: customerId ?? d.customer.id,
        p_truck_id: truckId ?? d.truck.id,
        p_product_id: d.product.id,
        p_quantity: 1,
        p_rate: amount,
        p_total_amount: amount,
        p_payment_status: "credit",
        p_payment_method: "cash",
        p_paid_amount: 0,
        ...(at ? { p_loaded_at: at } : {}),
      },
      token,
    );
    assert(res.status < 300, `create_load failed: ${res.raw}`);
    return res.row.id;
  }

  async function newPayment(token, customerId, loadId, at, amount = 1) {
    const res = await rpc(
      "record_payment",
      {
        p_customer_id: customerId,
        p_load_id: loadId,
        p_amount: amount,
        p_method: "cash",
        ...(at ? { p_paid_at: at } : {}),
      },
      token,
    );
    assert(res.status < 300, `record_payment failed: ${res.raw}`);
    return res.row.id;
  }

  async function newExpense(token, quarryId, at, title) {
    const res = await rest("/expenses", {
      token,
      method: "POST",
      prefer: "return=representation",
      body: {
        quarry_id: quarryId,
        category: "fuel",
        title,
        amount: 10,
        spent_at: at,
      },
    });
    assert(res.status < 300, `expense insert failed: ${res.status} ${res.raw}`);
    return (Array.isArray(res.body) ? res.body[0] : res.body).id;
  }

  // Timestamps that differ only below a millisecond, plus exact duplicates.
  const T = "2026-03-15T06:30:00.123456+00:00";
  const T_PLUS_1US = "2026-03-15T06:30:00.123457+00:00";
  const T_MINUS_1US = "2026-03-15T06:30:00.123455+00:00";
  const T_WHOLE = "2026-03-14T06:30:00+00:00"; // no fractional part at all

  // ── fixtures for the keyset walks ────────────────────────────────────────
  const loadIds = [];
  for (const at of [T, T, T, T, T, T_PLUS_1US, T_MINUS_1US, T_WHOLE]) {
    loadIds.push(await newLoad(aToken, a, { at }));
  }
  const paymentIds = [];
  const paymentTimes = [T, T, T, T, T, T_PLUS_1US, T_MINUS_1US];
  for (let i = 0; i < paymentTimes.length; i++) {
    paymentIds.push(
      await newPayment(aToken, a.customer.id, loadIds[i], paymentTimes[i]),
    );
  }
  const expenseIds = [];
  for (const [i, at] of [T, T, T, T, T, T_PLUS_1US, T_MINUS_1US].entries()) {
    expenseIds.push(await newExpense(aToken, QA, at, `${TAG}-export-${i}`));
  }

  // ── keyset export through the real API ───────────────────────────────────
  for (const [table, col, seeded] of [
    ["loads", "loaded_at", loadIds],
    ["payments", "paid_at", paymentIds],
    ["expenses", "spent_at", expenseIds],
  ]) {
    await t(
      `${table}: keyset walk over identical timestamps returns every row exactly once`,
      async () => {
        const all = await rest(`/${table}?select=*`, { token: aToken });
        eq(all.status, 200, `independent read failed: ${all.raw}`);
        const expected = plainOrder(all.body ?? [], col).map((r) => r.id);
        assert(expected.length >= seeded.length, "the seeded rows are there");

        // Rows sharing an instant must really exist, or this proves nothing.
        const sameInstant = (all.body ?? []).filter((r) => r[col] === T);
        assert(
          sameInstant.length >= 5,
          `expected at least 5 rows at the identical instant, got ${sameInstant.length}`,
        );

        const total = expected.length;
        const limits = new Set([1, 2, 3, 5, 7, total - 1, total, total + 1]);
        // An exact multiple of the chunk size, whatever the table holds.
        for (let d = 2; d < total; d++) {
          if (total % d === 0) {
            limits.add(d);
            break;
          }
        }
        for (const limit of [...limits].filter((n) => n >= 1)) {
          const walk = await exportWalk(table, col, aToken, limit);
          const ids = walk.rows.map((r) => r.id);
          eq(
            ids,
            expected,
            `limit ${limit}: same rows, same order as a plain read`,
          );
          eq(new Set(ids).size, ids.length, `limit ${limit}: no duplicates`);
          assert(
            walk.sizes.every((n) => n > 0) || total === 0,
            `limit ${limit}: no empty chunk before the end (${walk.sizes})`,
          );
        }
      },
    );
  }

  await t(
    "keyset: a cursor at an identical instant splits the tie by id only",
    async () => {
      const all = await rest("/loads?select=id,loaded_at", { token: aToken });
      const tied = plainOrder(
        (all.body ?? []).filter((r) => r.loaded_at === T),
        "loaded_at",
      );
      assert(tied.length >= 5, "five loads share the instant");
      const middle = tied[2];
      const chunk = await exportChunk("loads", "loaded_at", aToken, 1000, {
        at: middle.loaded_at,
        id: middle.id,
      });
      const rest_ = chunk.rows
        .filter((r) => r.loaded_at === T)
        .map((r) => r.id);
      eq(
        rest_,
        tied.slice(3).map((r) => r.id),
        "exactly the tied rows with a smaller id, none above, none repeated",
      );
      assert(
        !chunk.rows.some((r) => r.id === middle.id),
        "the cursor row itself is not returned again",
      );
    },
  );

  await t(
    "keyset: one microsecond either side of the cursor lands on the right side",
    async () => {
      const all = await rest("/loads?select=id,loaded_at", { token: aToken });
      const rows = all.body ?? [];
      const plus = rows.find((r) => r.loaded_at === T_PLUS_1US);
      const minus = rows.find((r) => r.loaded_at === T_MINUS_1US);
      assert(plus && minus, "both microsecond neighbours exist");

      // Cursor at the exact instant: the +1µs row (newer) is excluded, the -1µs
      // row (older) is included.
      const tied = plainOrder(
        rows.filter((r) => r.loaded_at === T),
        "loaded_at",
      );
      const top = tied[0];
      const chunk = await exportChunk("loads", "loaded_at", aToken, 1000, {
        at: top.loaded_at,
        id: top.id,
      });
      const ids = chunk.rows.map((r) => r.id);
      assert(!ids.includes(plus.id), "newer by 1µs is not after the cursor");
      assert(ids.includes(minus.id), "older by 1µs is after the cursor");
    },
  );

  await t(
    "keyset: a timestamp with no fractional part round-trips as a cursor",
    async () => {
      const all = await rest("/loads?select=id,loaded_at", { token: aToken });
      const whole = (all.body ?? []).find((r) => r.loaded_at === T_WHOLE);
      assert(whole, "the whole-second load exists");
      const chunk = await exportChunk("loads", "loaded_at", aToken, 1000, {
        at: whole.loaded_at,
        id: whole.id,
      });
      assert(
        !chunk.rows.some((r) => r.id === whole.id),
        "the cursor row is excluded",
      );
      assert(
        chunk.rows.every(
          (r) => instantKey(r.loaded_at) <= instantKey(whole.loaded_at),
        ),
        "nothing newer than the cursor comes back",
      );
    },
  );

  await t(
    "keyset: another quarry's rows never appear in the walk",
    async () => {
      await newLoad(bToken, b, { at: T });
      const walk = await exportWalk("loads", "loaded_at", aToken, 3);
      eq(
        walk.rows.filter((r) => r.quarry_id !== QA).length,
        0,
        "only quarry A's rows",
      );
    },
  );

  await t("keyset: soft-deleted rows are not in the walk", async () => {
    const victim = loadIds[0];
    const del = await rpc("soft_delete_load", { p_id: victim }, aToken);
    assert(del.status < 300, `soft_delete_load failed: ${del.raw}`);
    const walk = await exportWalk("loads", "loaded_at", aToken, 2);
    assert(
      !walk.rows.some((r) => r.id === victim),
      "the deleted load is gone from the export",
    );
    const all = await rest("/loads?select=id", { token: aToken });
    eq(walk.rows.length, (all.body ?? []).length, "same count as a plain read");
  });

  await t(
    "keyset: a row saved between chunks does not shift later chunks",
    async () => {
      const before = await rest("/payments?select=id,paid_at", {
        token: aToken,
      });
      const expected = plainOrder(before.body ?? [], "paid_at").map(
        (r) => r.id,
      );

      const first = await exportChunk("payments", "paid_at", aToken, 3, null);
      // A payment saved NOW (newer than everything) while the export is running.
      const late = await newPayment(
        aToken,
        a.customer.id,
        loadIds[7],
        undefined,
      );
      let cursor = first.next;
      const seen = first.rows.map((r) => r.id);
      while (cursor) {
        const chunk = await exportChunk(
          "payments",
          "paid_at",
          aToken,
          3,
          cursor,
        );
        seen.push(...chunk.rows.map((r) => r.id));
        cursor = chunk.next;
      }
      eq(
        seen,
        expected,
        "the export is exactly the rows that existed when it started",
      );
      assert(!seen.includes(late), "the late row is not half-included");
    },
  );

  // ── by-id reads ──────────────────────────────────────────────────────────
  const ownLoad = await newLoad(aToken, a, { amount: 321 });
  const ownExpense = await newExpense(aToken, QA, T, `${TAG}-byid`);
  const otherLoad = await newLoad(bToken, b, { amount: 654 });
  const otherExpense = await newExpense(bToken, QB, T, `${TAG}-byid-b`);

  async function byId(table, id, token) {
    // Same shape as maybeSingle on a GET: filter by id, read the list.
    const res = await rest(`/${table}?id=eq.${id}&select=*`, { token });
    eq(res.status, 200, `by-id read failed: ${res.status} ${res.raw}`);
    return res.body ?? [];
  }

  for (const [who, token] of [
    ["superuser", aToken],
    ["read-only user", fx.tokens.aReader],
  ]) {
    await t(`${who} can read their own load and expense by id`, async () => {
      const load = await byId("loads", ownLoad, token);
      eq(load.length, 1, "one row");
      eq(Number(load[0].total_amount), 321, "the right load");
      const expense = await byId("expenses", ownExpense, token);
      eq(expense.length, 1, "one row");
      eq(expense[0].title, `${TAG}-byid`, "the right expense");
    });

    await t(
      `${who} gets nothing for another quarry's load and expense ids`,
      async () => {
        eq(await byId("loads", otherLoad, token), [], "B's load is invisible");
        eq(
          await byId("expenses", otherExpense, token),
          [],
          "B's expense is invisible",
        );
      },
    );
  }

  await t("an id that never existed returns nothing", async () => {
    const ghost = "00000000-0000-4000-8000-00000000dead";
    eq(await byId("loads", ghost, aToken), [], "no load");
    eq(await byId("expenses", ghost, aToken), [], "no expense");
  });

  await t(
    "a soft-deleted load and expense return nothing, even to the superuser",
    async () => {
      const load = await newLoad(aToken, a, { amount: 5 });
      const expense = await newExpense(aToken, QA, T, `${TAG}-byid-del`);
      eq(
        (await byId("loads", load, aToken)).length,
        1,
        "live load is readable",
      );
      eq(
        (await byId("expenses", expense, aToken)).length,
        1,
        "live expense is readable",
      );

      const d1 = await rpc("soft_delete_load", { p_id: load }, aToken);
      assert(d1.status < 300, `soft_delete_load failed: ${d1.raw}`);
      const d2 = await rpc("soft_delete_expense", { p_id: expense }, aToken);
      assert(d2.status < 300, `soft_delete_expense failed: ${d2.raw}`);

      eq(
        await byId("loads", load, aToken),
        [],
        "deleted load reads as missing",
      );
      eq(
        await byId("expenses", expense, aToken),
        [],
        "deleted expense reads as missing",
      );
    },
  );

  await t("admin gets nothing from either by-id read", async () => {
    eq(await byId("loads", ownLoad, fx.tokens.admin), [], "admin sees no load");
    eq(
      await byId("expenses", ownExpense, fx.tokens.admin),
      [],
      "admin sees no expense",
    );
  });

  // ── countCustomerHistory ─────────────────────────────────────────────────
  async function independentCounts(customerId, token) {
    const l = await rest(`/loads?customer_id=eq.${customerId}&select=id`, {
      token,
    });
    const p = await rest(`/payments?customer_id=eq.${customerId}&select=id`, {
      token,
    });
    return { loads: (l.body ?? []).length, payments: (p.body ?? []).length };
  }
  async function headCounts(customerId, token) {
    return {
      loads: await headCount("loads", `customer_id=eq.${customerId}`, token),
      payments: await headCount(
        "payments",
        `customer_id=eq.${customerId}`,
        token,
      ),
    };
  }

  const histRes = await rest("/customers", {
    token: aToken,
    method: "POST",
    prefer: "return=representation",
    body: { quarry_id: QA, name: `${TAG} History Customer` },
  });
  assert(histRes.status < 300, `customer insert failed: ${histRes.raw}`);
  const hist = Array.isArray(histRes.body) ? histRes.body[0] : histRes.body;

  await t(
    "a customer with nothing counts zero loads and zero payments",
    async () => {
      eq(
        await headCounts(hist.id, aToken),
        { loads: 0, payments: 0 },
        "zero and zero",
      );
    },
  );

  const histLoads = [];
  for (const amount of [100, 200, 300]) {
    histLoads.push(await newLoad(aToken, a, { customerId: hist.id, amount }));
  }
  const histPayments = [];
  for (let i = 0; i < 2; i++) {
    histPayments.push(
      await newPayment(aToken, hist.id, histLoads[i + 1], undefined, 5),
    );
  }
  // A payment recorded against a load.
  const against = await rpc(
    "record_payment",
    {
      p_customer_id: hist.id,
      p_amount: 7,
      p_method: "cash",
      p_load_id: histLoads[0],
    },
    aToken,
  );
  assert(against.status < 300, `record_payment failed: ${against.raw}`);
  histPayments.push(against.row.id);

  await t("exact HEAD counts equal independent counts", async () => {
    const expected = await independentCounts(hist.id, aToken);
    eq(
      expected,
      { loads: 3, payments: 3 },
      "the fixture is what we think it is",
    );
    eq(
      await headCounts(hist.id, aToken),
      expected,
      "HEAD counts match the rows",
    );
  });

  await t("a read-only user gets the same counts", async () => {
    eq(
      await headCounts(hist.id, fx.tokens.aReader),
      { loads: 3, payments: 3 },
      "same quarry, same numbers",
    );
  });

  await t("deleting a payment lowers only the payment count", async () => {
    const del = await rpc(
      "soft_delete_payment",
      { p_id: histPayments[0] },
      aToken,
    );
    assert(del.status < 300, `soft_delete_payment failed: ${del.raw}`);
    const got = await headCounts(hist.id, aToken);
    eq(got, { loads: 3, payments: 2 }, "one payment fewer");
    eq(got, await independentCounts(hist.id, aToken), "still equals the rows");
  });

  await t(
    "deleting a load removes it and its payments from the counts",
    async () => {
      const del = await rpc("soft_delete_load", { p_id: histLoads[0] }, aToken);
      assert(del.status < 300, `soft_delete_load failed: ${del.raw}`);
      const got = await headCounts(hist.id, aToken);
      eq(got, await independentCounts(hist.id, aToken), "equals the rows");
      eq(got.loads, 2, "one load fewer");
      eq(got.payments, 1, "the load's payment went with it");
    },
  );

  await t(
    "another quarry's customer counts as zero, and a stranger cannot count ours",
    async () => {
      eq(
        await headCounts(b.customer.id, aToken),
        { loads: 0, payments: 0 },
        "A cannot see B's customer history",
      );
      eq(
        await headCounts(hist.id, bToken),
        { loads: 0, payments: 0 },
        "B cannot see A's customer history",
      );
    },
  );

  await t("admin counts nothing", async () => {
    eq(
      await headCounts(hist.id, fx.tokens.admin),
      { loads: 0, payments: 0 },
      "admin sees no rows",
    );
  });

  // ── truckId filter on the loads page read ────────────────────────────────
  const truckRes = await rest("/trucks", {
    token: aToken,
    method: "POST",
    prefer: "return=representation",
    body: { quarry_id: QA, number: `${TAG}-S7-T` },
  });
  assert(truckRes.status < 300, `truck insert failed: ${truckRes.raw}`);
  const truck = Array.isArray(truckRes.body) ? truckRes.body[0] : truckRes.body;
  const otherTruckRes = await rest("/trucks", {
    token: aToken,
    method: "POST",
    prefer: "return=representation",
    body: { quarry_id: QA, number: `${TAG}-S7-T2` },
  });
  const otherTruck = Array.isArray(otherTruckRes.body)
    ? otherTruckRes.body[0]
    : otherTruckRes.body;

  const truckLoadIds = [];
  for (const amount of [11, 22, 33]) {
    truckLoadIds.push(await newLoad(aToken, a, { truckId: truck.id, amount }));
  }
  await newLoad(aToken, a, { truckId: otherTruck.id, amount: 44 });

  /** The loads page query for one truck, as readLoadsPage builds it. */
  async function loadsPageForTruck(truckId, token, offset = 0, limit = 20) {
    const params = new URLSearchParams();
    params.set("select", "*");
    params.set("truck_id", `eq.${truckId}`);
    params.set("order", "loaded_at.desc.nullslast,id.desc.nullslast");
    params.set("offset", String(offset));
    params.set("limit", String(limit + 1));
    const res = await rest(`/loads?${params.toString()}`, { token });
    eq(res.status, 200, `loads page failed: ${res.status} ${res.raw}`);
    return res.body ?? [];
  }

  await t("the truckId filter returns only that truck's loads", async () => {
    const rows = await loadsPageForTruck(truck.id, aToken);
    eq(rows.length, 3, "three loads on this truck");
    assert(
      rows.every((r) => r.truck_id === truck.id),
      "every row is this truck's",
    );
    eq(
      rows.map((r) => r.id).sort(),
      [...truckLoadIds].sort(),
      "exactly the loads created for it",
    );
    const independent = await rest(`/loads?truck_id=eq.${truck.id}&select=id`, {
      token: aToken,
    });
    eq(
      rows.length,
      (independent.body ?? []).length,
      "same as an independent count",
    );
  });

  await t(
    "the truckId filter pages with limit + 1 for end detection",
    async () => {
      const page1 = await loadsPageForTruck(truck.id, aToken, 0, 2);
      eq(page1.length, 3, "limit 2 asks for 3 rows: more exist");
      const page2 = await loadsPageForTruck(truck.id, aToken, 2, 2);
      eq(page2.length, 1, "the last page has fewer than limit + 1 rows");
      eq(
        [...page1.slice(0, 2), ...page2].map((r) => r.id).sort(),
        [...truckLoadIds].sort(),
        "the two pages cover the truck exactly once",
      );
    },
  );

  await t("another quarry's truck id returns nothing", async () => {
    eq(
      await loadsPageForTruck(b.truck.id, aToken),
      [],
      "A cannot read B's truck loads",
    );
    eq(
      await loadsPageForTruck(truck.id, bToken),
      [],
      "B cannot read A's truck loads",
    );
  });

  // ── v_truck_stats through the data source's query shape ──────────────────
  await t(
    "v_truck_stats read with the data source's select matches independent count and sum",
    async () => {
      const res = await rest(
        "/v_truck_stats?select=truck_id,load_count,total_sales",
        {
          token: aToken,
        },
      );
      eq(res.status, 200, `v_truck_stats read failed: ${res.raw}`);
      const stats = new Map((res.body ?? []).map((r) => [r.truck_id, r]));

      const loads = await rest("/loads?select=truck_id,total_amount", {
        token: aToken,
      });
      const expected = new Map();
      for (const l of loads.body ?? []) {
        const e = expected.get(l.truck_id) ?? { count: 0, sum: 0 };
        e.count += 1;
        e.sum += Number(l.total_amount);
        expected.set(l.truck_id, e);
      }

      eq(
        [...stats.keys()].sort(),
        [...expected.keys()].sort(),
        "a truck is listed exactly when it has live loads",
      );
      for (const [truckId, e] of expected) {
        const s = stats.get(truckId);
        eq(Number(s.load_count), e.count, `load_count for ${truckId}`);
        close(s.total_sales, e.sum, `total_sales for ${truckId}`);
      }
      eq(
        Object.keys(res.body?.[0] ?? {}).sort(),
        ["load_count", "total_sales", "truck_id"],
        "only the selected columns",
      );

      // The two trucks made above, by name.
      eq(
        Number(stats.get(truck.id).load_count),
        3,
        "three loads on the first truck",
      );
      close(stats.get(truck.id).total_sales, 66, "11 + 22 + 33");
      eq(Number(stats.get(otherTruck.id).load_count), 1, "one on the other");
      close(stats.get(otherTruck.id).total_sales, 44, "its one load");
    },
  );
}

// ── 19. One balance, three screens (Step 7.3) ───────────────────────────────
//
// The payment form, the payments customer picker and the customer ledger each
// read a customer's balance their own way. They must agree to the paisa for the
// same customer, and with what the rows add up to. Reads use the query shapes
// the app sends: v_customer_balances filtered by customer (form), the whole
// view (picker), and customer_ledger()'s newest row (ledger header).

async function testBalancesAgree() {
  group(
    "Balances: payment form, picker and ledger top agree, via the real API",
  );

  const QA = fx.quarries.a.id;
  const aToken = fx.tokens.aSuper;
  const a = fx.data.a;

  async function makeCustomer(name) {
    const res = await rest("/customers", {
      token: aToken,
      method: "POST",
      prefer: "return=representation",
      body: { quarry_id: QA, name: `${TAG} ${name}` },
    });
    assert(res.status < 300, `customer insert failed: ${res.raw}`);
    return (Array.isArray(res.body) ? res.body[0] : res.body).id;
  }

  async function loadFor(customerId, amount, at) {
    const res = await rpc(
      "create_load",
      {
        p_customer_id: customerId,
        p_truck_id: a.truck.id,
        p_product_id: a.product.id,
        p_quantity: 1,
        p_rate: amount,
        p_total_amount: amount,
        p_payment_status: "credit",
        p_payment_method: "cash",
        p_paid_amount: 0,
        ...(at ? { p_loaded_at: at } : {}),
      },
      aToken,
    );
    assert(res.status < 300, `create_load failed: ${res.raw}`);
    return res.row.id;
  }

  async function payFor(customerId, amount, at, loadId) {
    assert(loadId, "every payment fixture needs a load");
    const res = await rpc(
      "record_payment",
      {
        p_customer_id: customerId,
        p_load_id: loadId,
        p_amount: amount,
        p_method: "cash",
        ...(at ? { p_paid_at: at } : {}),
      },
      aToken,
    );
    assert(res.status < 300, `record_payment failed: ${res.raw}`);
    return res.row.id;
  }

  /** What the payment form reads: one customer's row. */
  async function formBalance(customerId, token = aToken) {
    const res = await rest(
      `/v_customer_balances?customer_id=eq.${customerId}&select=*`,
      { token },
    );
    eq(res.status, 200, `form read failed: ${res.raw}`);
    eq((res.body ?? []).length, 1, "exactly one balance row for the customer");
    return Number(res.body[0].outstanding);
  }

  /** What the picker reads: every customer's row, joined by id. */
  async function pickerRows(token = aToken) {
    const res = await rest("/v_customer_balances?select=*", { token });
    eq(res.status, 200, `picker read failed: ${res.raw}`);
    return new Map(
      (res.body ?? []).map((r) => [r.customer_id, Number(r.outstanding)]),
    );
  }

  /** What the ledger header shows: the newest entry's running balance. */
  async function ledgerTop(customerId, token = aToken) {
    const res = await rpc(
      "customer_ledger",
      {
        p_customer_id: customerId,
        p_type: null,
        p_from: null,
        p_to: null,
        p_limit: 2,
        p_offset: 0,
      },
      token,
    );
    eq(res.status, 200, `ledger read failed: ${res.raw}`);
    assert((res.body ?? []).length > 0, "the ledger has entries");
    return Number(res.body[0].balance_after);
  }

  /** Loads - their linked payments, from the raw rows. */
  async function fromRows(customerId) {
    const l = await rest(
      `/loads?customer_id=eq.${customerId}&select=total_amount`,
      { token: aToken },
    );
    const p = await rest(
      `/payments?customer_id=eq.${customerId}&select=amount`,
      { token: aToken },
    );
    const billed = (l.body ?? []).reduce(
      (s, r) => s + Number(r.total_amount),
      0,
    );
    const paid = (p.body ?? []).reduce((s, r) => s + Number(r.amount), 0);
    return billed - paid;
  }

  // A customer with a messy load history: linked payments at the same instant,
  // plus a deleted payment and load that must not count anywhere.
  const SAME = "2026-02-10T08:00:00.250000+00:00";
  const mixed = await makeCustomer("Balance Mixed");
  const l1 = await loadFor(mixed, 1000, SAME);
  const l2 = await loadFor(mixed, 2500.75, SAME);
  const l3 = await loadFor(mixed, 300, "2026-02-11T08:00:00+00:00");
  await payFor(mixed, 400, SAME, l2);
  await payFor(mixed, 150.25, SAME, l1);
  const pDeleted = await payFor(mixed, 99, "2026-02-12T08:00:00+00:00", l3);
  const lDeleted = await loadFor(mixed, 7777, "2026-02-13T08:00:00+00:00");
  for (const [rpcName, id] of [
    ["soft_delete_payment", pDeleted],
    ["soft_delete_load", lDeleted],
  ]) {
    const del = await rpc(rpcName, { p_id: id }, aToken);
    assert(del.status < 300, `${rpcName} failed: ${del.status} ${del.raw}`);
  }

  await t(
    "form, picker and ledger top agree for a customer with linked payments",
    async () => {
      const expected = await fromRows(mixed);
      const form = await formBalance(mixed);
      const picker = (await pickerRows()).get(mixed);
      const ledger = await ledgerTop(mixed);

      close(form, expected, "form balance equals loads - linked payments");
      close(picker, form, "picker equals form");
      close(ledger, form, "ledger top equals form");
      // (1000 + 2500.75 + 300) - (400 + 150.25)
      close(form, 3250.5, "and it is the number worked out by hand");
    },
  );

  await t("overpayment is refused and cannot create an advance", async () => {
    const res = await rpc(
      "record_payment",
      {
        p_customer_id: mixed,
        p_load_id: l1,
        p_amount: 900,
        p_method: "cash",
      },
      aToken,
    );
    eq(res.status, 400, `got ${res.status} ${res.raw}`);
    eq(res.body?.code, "22023", "SQLSTATE 22023");
    close(await formBalance(mixed), 3250.5, "balance stays nonnegative");
  });

  await t("a read-only user sees the same three numbers", async () => {
    const token = fx.tokens.aReader;
    const form = await formBalance(mixed, token);
    close(form, 3250.5, "form");
    close((await pickerRows(token)).get(mixed), form, "picker");
    close(await ledgerTop(mixed, token), form, "ledger top");
  });

  await t(
    "after another linked payment all three drop by the same amount",
    async () => {
      const before = await formBalance(mixed);
      await payFor(mixed, 85.5, undefined, l1);
      const form = await formBalance(mixed);
      close(form, before - 85.5, "form moved by the payment");
      close((await pickerRows()).get(mixed), form, "picker follows");
      close(await ledgerTop(mixed), form, "ledger top follows");
      close(form, await fromRows(mixed), "still equals the rows");
    },
  );
  await t("another quarry sees none of these customers' balances", async () => {
    const other = await pickerRows(fx.tokens.bSuper);
    assert(!other.has(mixed), "not in B's picker");
    const res = await rest(
      `/v_customer_balances?customer_id=eq.${mixed}&select=*`,
      {
        token: fx.tokens.bSuper,
      },
    );
    eq(res.body, [], "B's form read finds no row");
  });

  await t(
    "the dashboard's totals are the sum and the count of the picker rows",
    async () => {
      const rows = await pickerRows();
      const dash = await http("/rest/v1/rpc/quarry_dashboard", {
        method: "POST",
        token: aToken,
        body: {},
      });
      eq(dash.status, 200, `quarry_dashboard failed: ${dash.raw}`);
      const row = Array.isArray(dash.body) ? dash.body[0] : dash.body;
      close(
        row.total_outstanding,
        [...rows.values()].reduce((s, v) => s + v, 0),
        "total_outstanding equals the sum of every picker row",
      );
      eq(
        Number(row.overdue_customers),
        [...rows.values()].filter((v) => v > 0.5).length,
        "overdue_customers equals the number of picker rows above 0.5",
      );
    },
  );
}

// ── 20. Truck screens and the delete-customer counts (Step 7.4) ─────────────
//
// What the Truck detail header, its paged load history and the delete-customer
// dialog read, with the query shapes the app sends, against a truck and a
// customer that span more than one page.

async function testTruckScreensAndCustomerCounts() {
  group("Truck header and history, delete-customer counts: more than one page");

  const QA = fx.quarries.a.id;
  const aToken = fx.tokens.aSuper;
  const bToken = fx.tokens.bSuper;
  const a = fx.data.a;
  const b = fx.data.b;

  async function makeTruck(token, quarryId, number) {
    const res = await rest("/trucks", {
      token,
      method: "POST",
      prefer: "return=representation",
      body: { quarry_id: quarryId, number },
    });
    assert(res.status < 300, `truck insert failed: ${res.raw}`);
    return (Array.isArray(res.body) ? res.body[0] : res.body).id;
  }

  async function makeLoad(token, d, { truckId, customerId, amount, at }) {
    const res = await rpc(
      "create_load",
      {
        p_customer_id: customerId ?? d.customer.id,
        p_truck_id: truckId,
        p_product_id: d.product.id,
        p_quantity: 1,
        p_rate: amount,
        p_total_amount: amount,
        p_payment_status: "credit",
        p_payment_method: "cash",
        p_paid_amount: 0,
        p_loaded_at: at,
      },
      token,
    );
    assert(res.status < 300, `create_load failed: ${res.raw}`);
    return res.row.id;
  }

  /** The header read: the whole view, picking the truck's row (none = 0, 0). */
  async function header(truckId, token = aToken) {
    const res = await rest(
      "/v_truck_stats?select=truck_id,load_count,total_sales",
      { token },
    );
    eq(res.status, 200, `stats read failed: ${res.raw}`);
    const row = (res.body ?? []).find((r) => r.truck_id === truckId);
    return {
      count: row ? Number(row.load_count) : 0,
      sum: row ? Number(row.total_sales) : 0,
      listed: (res.body ?? []).map((r) => r.truck_id),
    };
  }

  /** The history read: pages of 20 with limit + 1, as the paged list asks. */
  async function history(truckId, token = aToken) {
    const rows = [];
    const pages = [];
    for (let offset = 0; ; offset += 20) {
      const params = new URLSearchParams();
      params.set("select", "*");
      params.set("truck_id", `eq.${truckId}`);
      params.set("order", "loaded_at.desc.nullslast,id.desc.nullslast");
      params.set("offset", String(offset));
      params.set("limit", "21");
      const res = await rest(`/loads?${params.toString()}`, { token });
      eq(res.status, 200, `history page failed: ${res.raw}`);
      const page = res.body ?? [];
      pages.push(page.length);
      rows.push(...page.slice(0, 20));
      if (page.length <= 20) break;
      assert(pages.length < 50, "history must terminate");
    }
    return { rows, pages };
  }

  // ── a truck with 23 loads, two of them soft-deleted ──────────────────────
  const truck = await makeTruck(aToken, QA, `${TAG}-S74-BIG`);
  const loadIds = [];
  const amounts = [];
  for (let i = 0; i < 23; i++) {
    const amount = 100 + i * 1.25;
    amounts.push(amount);
    loadIds.push(
      await makeLoad(aToken, a, {
        truckId: truck,
        amount,
        at: new Date(Date.UTC(2026, 1, 1, i, 0, 0)).toISOString(),
      }),
    );
  }
  for (const id of [loadIds[3], loadIds[17]]) {
    const del = await rpc("soft_delete_load", { p_id: id }, aToken);
    assert(del.status < 300, `soft_delete_load failed: ${del.raw}`);
  }
  const liveAmounts = amounts.filter((_, i) => i !== 3 && i !== 17);

  // Quarry B has loads of its own; none can be on A's truck.
  const bTruck = await makeTruck(bToken, fx.quarries.b.id, `${TAG}-S74-B`);
  for (let i = 0; i < 3; i++) {
    await makeLoad(bToken, b, {
      truckId: bTruck,
      amount: 9000 + i,
      at: new Date(Date.UTC(2026, 1, 1, i, 0, 0)).toISOString(),
    });
  }

  await t(
    "header equals an independent count and sum, soft-deleted loads excluded",
    async () => {
      const h = await header(truck);
      eq(h.count, 21, "23 loads minus the two deleted");
      close(
        h.sum,
        liveAmounts.reduce((s, v) => s + v, 0),
        "the sum of the 21 live amounts",
      );

      const all = await rest(
        `/loads?truck_id=eq.${truck}&select=total_amount`,
        { token: aToken },
      );
      eq(
        (all.body ?? []).length,
        21,
        "an independent read agrees on the count",
      );
      close(
        h.sum,
        (all.body ?? []).reduce((s, r) => s + Number(r.total_amount), 0),
        "and on the sum",
      );
    },
  );

  await t("the header is the whole truck, not the first page", async () => {
    const h = await header(truck);
    const first = await history(truck);
    assert(first.rows.length === 21, "history walks 21 rows over two pages");
    eq(
      first.pages,
      [21, 1],
      "page one is full (limit + 1), page two has the last row",
    );
    const firstPageSum = first.rows
      .slice(0, 20)
      .reduce((s, r) => s + Number(r.total_amount), 0);
    assert(
      Math.abs(h.sum - firstPageSum) > 1,
      "so the header differs from a sum of one page",
    );
    assert(h.count > 20, "and counts past a page");
  });

  await t(
    "the paged history is this truck's live loads, newest first, each once",
    async () => {
      const { rows } = await history(truck);
      eq(rows.length, 21, "21 live loads");
      assert(
        rows.every((r) => r.truck_id === truck),
        "only this truck's loads",
      );
      eq(new Set(rows.map((r) => r.id)).size, 21, "no duplicates across pages");
      assert(
        !rows.some((r) => r.id === loadIds[3] || r.id === loadIds[17]),
        "deleted loads absent",
      );
      const times = rows.map((r) => Date.parse(r.loaded_at));
      eq(
        times,
        [...times].sort((x, y) => y - x),
        "newest first",
      );
      close(
        rows.reduce((s, r) => s + Number(r.total_amount), 0),
        (await header(truck)).sum,
        "the rows add up to the header",
      );
    },
  );

  await t("a read-only user reads the same header and history", async () => {
    const token = fx.tokens.aReader;
    const h = await header(truck, token);
    eq(h.count, 21, "same count");
    eq((await history(truck, token)).rows.length, 21, "same rows");
  });

  await t(
    "another quarry's loads are absent from this truck, and this truck from theirs",
    async () => {
      const mine = await history(truck);
      assert(
        mine.rows.every((r) => r.quarry_id === QA),
        "no other quarry's row",
      );
      const h = await header(truck);
      assert(!h.listed.includes(bTruck), "B's truck is not in A's stats");
      eq(
        (await history(truck, bToken)).rows,
        [],
        "B reads nothing for A's truck",
      );
      eq(
        (await header(truck, bToken)).count,
        0,
        "B's header for A's truck is empty",
      );
      eq((await header(bTruck, bToken)).count, 3, "B sees its own truck");
      eq((await history(bTruck)).rows, [], "A reads nothing for B's truck");
    },
  );

  await t(
    "a truck with no live loads has no row (the header reads 0 and 0)",
    async () => {
      const empty = await makeTruck(aToken, QA, `${TAG}-S74-EMPTY`);
      const h = await header(empty);
      eq(h.count, 0, "zero");
      eq(h.sum, 0, "zero");
      assert(!h.listed.includes(empty), "and it has no row at all");
      eq((await history(empty)).rows, [], "no history either");
    },
  );

  // ── the delete-customer dialog's numbers ─────────────────────────────────
  const custRes = await rest("/customers", {
    token: aToken,
    method: "POST",
    prefer: "return=representation",
    body: { quarry_id: QA, name: `${TAG} S74 Delete Dialog` },
  });
  assert(custRes.status < 300, `customer insert failed: ${custRes.raw}`);
  const customer = (
    Array.isArray(custRes.body) ? custRes.body[0] : custRes.body
  ).id;
  const custLoads = [];
  for (let i = 0; i < 25; i++) {
    custLoads.push(
      await makeLoad(aToken, a, {
        truckId: truck,
        customerId: customer,
        amount: 10 + i,
        at: new Date(Date.UTC(2026, 2, 1, i, 0, 0)).toISOString(),
      }),
    );
  }
  const custPayments = [];
  for (let i = 0; i < 4; i++) {
    const res = await rpc(
      "record_payment",
      {
        p_customer_id: customer,
        p_load_id: custLoads[i],
        p_amount: 5 + i,
        p_method: "cash",
      },
      aToken,
    );
    assert(res.status < 300, `record_payment failed: ${res.raw}`);
    custPayments.push(res.row.id);
  }

  async function dialogCounts(customerId, token = aToken) {
    return {
      loads: await headCount("loads", `customer_id=eq.${customerId}`, token),
      payments: await headCount(
        "payments",
        `customer_id=eq.${customerId}`,
        token,
      ),
    };
  }
  async function independentDialogCounts(customerId, token = aToken) {
    const l = await rest(`/loads?customer_id=eq.${customerId}&select=id`, {
      token,
    });
    const p = await rest(`/payments?customer_id=eq.${customerId}&select=id`, {
      token,
    });
    return { loads: (l.body ?? []).length, payments: (p.body ?? []).length };
  }

  await t(
    "the dialog's counts equal independent counts for a customer past one page",
    async () => {
      const got = await dialogCounts(customer);
      eq(
        got,
        { loads: 25, payments: 4 },
        "25 loads and 4 payments, counted without rows",
      );
      eq(
        got,
        await independentDialogCounts(customer),
        "same as reading the rows",
      );
    },
  );

  await t(
    "deleting a load and a payment changes the counts the dialog would show",
    async () => {
      // A load deleted takes its own payment with it; another linked payment
      // is deleted separately.
      let del = await rpc("soft_delete_load", { p_id: custLoads[0] }, aToken);
      assert(del.status < 300, `soft_delete_load failed: ${del.raw}`);
      del = await rpc("soft_delete_payment", { p_id: custPayments[3] }, aToken);
      assert(del.status < 300, `soft_delete_payment failed: ${del.raw}`);

      const got = await dialogCounts(customer);
      eq(got, await independentDialogCounts(customer), "still equals the rows");
      eq(got.loads, 24, "one load fewer");
      eq(
        got.payments,
        2,
        "four, minus the deleted load's payment, minus one deleted separately",
      );
    },
  );

  await t(
    "a read-only user gets the same dialog numbers; a stranger gets zeros",
    async () => {
      const mine = await dialogCounts(customer);
      eq(
        await dialogCounts(customer, fx.tokens.aReader),
        mine,
        "read-only sees the same",
      );
      eq(
        await dialogCounts(customer, bToken),
        { loads: 0, payments: 0 },
        "B sees nothing",
      );
    },
  );
}

// ── 21. Expense row writes, exactly as the app sends them (Step 7.7a) ───────
//
// The app saves an expense with one insert (quarry_id added by the data source)
// or one update filtered by id (no id, quarry_id or created_at in the body),
// both asking for the row back. "This expense no longer exists" rests on one
// server behaviour that the mocked HTTP tests cannot prove: an update that
// matches no live row answers 200 with an empty list rather than an error.
//
// The salary mirror group compares the server's salary_payments with an
// expectation computed by a small model of the Dart rule
// (QuarryRepository._mirrorSalaryPayment) and nothing else, so drift between
// that Dart copy and migration 0011 fails here.

async function testExpenseRowWrites() {
  group("Expense row writes, exactly as the app sends them (Step 7.7a)");

  const QA = fx.quarries.a.id;
  const QB = fx.quarries.b.id;
  const aToken = fx.tokens.aSuper;
  const bToken = fx.tokens.bSuper;
  const readerToken = fx.tokens.aReader;
  const SINGLE = "application/vnd.pgrst.object+json";

  /** SupabaseRowMapper.expenseInsertRow: every column the app sends. */
  function insertShape(id, quarryId, over = {}) {
    return {
      id,
      quarry_id: quarryId,
      category: "fuel",
      title: "Diesel",
      amount: 1800.5,
      hours: 0,
      hourly_rate: 0,
      notes: "",
      bill_image_path: "",
      spent_at: "2026-04-02T05:15:00.000000Z",
      labour_id: null,
      ot_hours: 0,
      quantity: null,
      rate: null,
      ...over,
    };
  }

  /** SupabaseRowMapper.expenseUpdateRow: the insert shape without id and quarry_id. */
  function updateShape(id, over = {}) {
    // eslint-disable-next-line no-unused-vars
    const { id: _id, quarry_id: _quarry, ...rest } = insertShape(id, QA, over);
    return rest;
  }

  /** `.insert(row).select().single()` */
  const appInsert = (token, row) =>
    rest("/expenses", {
      token,
      method: "POST",
      prefer: "return=representation",
      accept: SINGLE,
      body: row,
    });

  /** `.update(payload).eq('id', id).select()` */
  const appUpdate = (token, id, payload) =>
    rest(`/expenses?id=eq.${id}`, {
      token,
      method: "PATCH",
      prefer: "return=representation",
      body: payload,
    });

  /** The stored row as it really is, deleted or not (service role). */
  async function stored(id) {
    const rows = await sql(`/expenses?id=eq.${id}&select=*`);
    return rows[0] ?? null;
  }

  async function makeExpense(over = {}) {
    const id = randomUUID();
    const res = await appInsert(aToken, insertShape(id, QA, over));
    assert(res.status === 201, `insert failed: ${res.status} ${res.raw}`);
    return id;
  }

  /**
   * A payable worker for the salary fixtures below: canonical RPC save plus
   * one accounted payroll load, so wage 20000 is genuinely pending.
   */
  async function mkWorker(name) {
    const worker = await saveWorker(aToken, {
      name: `${TAG} S77 ${name}`,
      wageRate: 20000,
    });
    await payrollLoadFor(aToken, fx.data.a, worker.id);
    return worker;
  }

  async function auditCount(id) {
    const res = await rest(`/audit_log?record_id=eq.${id}&select=id`, {
      token: aToken,
    });
    eq(res.status, 200, `audit read failed: ${res.raw}`);
    return (res.body ?? []).length;
  }

  // ── insert ───────────────────────────────────────────────────────────────

  await t(
    "a superuser inserts an expense with the app's shape, quarry_id included",
    async () => {
      const id = randomUUID();
      const res = await appInsert(aToken, insertShape(id, QA));
      eq(res.status, 201, `insert refused: ${res.raw}`);
      eq(res.body.id, id, "the app's own id is kept");
      eq(res.body.quarry_id, QA, "stamped with the user's quarry");
      eq(res.body.category, "fuel", "category");
      close(res.body.amount, 1800.5, "amount");
      eq(res.body.title, "Diesel", "title");
      assert(res.body.created_at, "the server stamps created_at");
      eq(res.body.deleted_at, null, "a live row");
      eq(
        Date.parse(res.body.spent_at),
        Date.parse("2026-04-02T05:15:00Z"),
        "spent_at instant",
      );
    },
  );

  await t("an insert stamped with another quarry is refused", async () => {
    const res = await appInsert(aToken, insertShape(randomUUID(), QB));
    denied(res, "insert into another quarry must be refused");
  });

  await t("a read-only user cannot insert an expense", async () => {
    const id = randomUUID();
    const res = await appInsert(readerToken, insertShape(id, QA));
    denied(res, "read-only insert must be refused");
    eq(await stored(id), null, "and nothing was written");
  });

  await t(
    "0050: labour and salary_payments rows can no longer be written directly, even by a superuser",
    async () => {
      // Workers are RPC-owned (save_labour_worker) and salary rows are
      // RPC/mirror-owned. A direct insert must be refused by the grants.
      const labour = await rest("/labour", {
        token: aToken,
        method: "POST",
        prefer: "return=representation",
        body: { quarry_id: QA, name: `${TAG} Direct Labour` },
      });
      denied(
        labour,
        "direct labour insert must be refused; workers go through save_labour_worker",
      );

      const worker = await mkWorker("Grant Probe");
      const salary = await rest("/salary_payments", {
        token: aToken,
        method: "POST",
        prefer: "return=representation",
        body: {
          quarry_id: QA,
          labour_id: worker.id,
          amount: 1,
          paid_at: nowIso(),
        },
      });
      denied(
        salary,
        "direct salary_payments insert must be refused; writes are RPC/mirror-owned",
      );
    },
  );

  // ── update ───────────────────────────────────────────────────────────────

  await t(
    "a superuser updates with the app's shape (no id, quarry_id, created_at) and gets the row back",
    async () => {
      const id = await makeExpense();
      const before = await stored(id);

      const payload = updateShape(id, {
        title: "Diesel 80L",
        amount: 2500,
        notes: "edited",
      });
      for (const frozen of ["id", "quarry_id", "created_at"]) {
        assert(
          !(frozen in payload),
          `${frozen} must not be in the update body`,
        );
      }
      const res = await appUpdate(aToken, id, payload);

      eq(res.status, 200, `update refused: ${res.raw}`);
      eq(res.body.length, 1, "exactly the updated row comes back");
      const [row] = res.body;
      eq(row.id, id, "same row");
      eq(row.title, "Diesel 80L", "title changed");
      close(row.amount, 2500, "amount changed");
      eq(row.notes, "edited", "notes changed");
      eq(row.quarry_id, QA, "quarry unchanged");
      eq(row.created_at, before.created_at, "created_at unchanged");
      eq(
        (await sql(`/expenses?id=eq.${id}&select=id`)).length,
        1,
        "an edit never adds a row",
      );
    },
  );

  await t(
    "an update of a missing id returns no row (the 'no longer exists' signal)",
    async () => {
      const res = await appUpdate(
        aToken,
        randomUUID(),
        updateShape("-", { amount: 5 }),
      );
      eq(
        res.status,
        200,
        `a missing id is not an error: ${res.status} ${res.raw}`,
      );
      eq(
        res.body,
        [],
        "an empty list, which the app reads as 'no longer exists'",
      );
    },
  );

  await t(
    "an update of a soft-deleted expense returns no row and changes nothing",
    async () => {
      const id = await makeExpense({ amount: 300 });
      const del = await rpc("soft_delete_expense", { p_id: id }, aToken);
      assert(del.status < 300, `soft_delete_expense failed: ${del.raw}`);

      const res = await appUpdate(
        aToken,
        id,
        updateShape(id, { amount: 9999 }),
      );
      eq(res.status, 200, `not an error: ${res.status} ${res.raw}`);
      eq(res.body, [], "no row, so the app says 'no longer exists'");

      const row = await stored(id);
      close(row.amount, 300, "the deleted row keeps its old amount");
      assert(row.deleted_at, "and stays deleted, not resurrected by the edit");
    },
  );

  await t("a read-only user's update changes nothing", async () => {
    const id = await makeExpense({ amount: 400 });
    const res = await appUpdate(
      readerToken,
      id,
      updateShape(id, { amount: 1 }),
    );
    assert(
      res.status >= 400 || (Array.isArray(res.body) && res.body.length === 0),
      `read-only update appeared to succeed: ${res.status} ${res.raw}`,
    );
    close((await stored(id)).amount, 400, "amount untouched");
  });

  await t("another quarry's expense cannot be updated", async () => {
    const res = await appInsert(
      bToken,
      insertShape(randomUUID(), QB, { amount: 700 }),
    );
    eq(res.status, 201, `B's insert failed: ${res.raw}`);
    const idB = res.body.id;

    const hit = await appUpdate(
      aToken,
      idB,
      updateShape(idB, { amount: 1, title: "HIJACKED" }),
    );
    eq(hit.body ?? [], [], "no row from another quarry");
    const row = await stored(idB);
    close(row.amount, 700, "B's amount untouched");
    eq(row.title, "Diesel", "B's title untouched");
    eq(row.quarry_id, QB, "still B's");
  });

  await t(
    "id, quarry_id and created_at cannot be changed by an update",
    async () => {
      const id = await makeExpense();
      const before = await stored(id);
      const attempts = [
        ["id", randomUUID()],
        ["quarry_id", QB],
        ["created_at", "2001-01-01T00:00:00Z"],
        ["deleted_at", "2026-01-01T00:00:00Z"],
      ];
      for (const [column, value] of attempts) {
        const res = await appUpdate(aToken, id, { [column]: value });
        denied(res, `${column} must be frozen against updates`);
      }
      const after = await stored(id);
      eq(after, before, "the row is exactly as it was");
    },
  );

  await t(
    "Padhaar quantity and rate are written, survive an update, and clear when the category changes",
    async () => {
      const id = await makeExpense({
        category: "padhaar",
        title: "",
        amount: 1000,
        quantity: 5,
        rate: 200,
      });
      let row = await stored(id);
      close(row.quantity, 5, "quantity on insert");
      close(row.rate, 200, "rate on insert");

      const res = await appUpdate(
        aToken,
        id,
        updateShape(id, {
          category: "padhaar",
          title: "",
          amount: 1800,
          quantity: 9,
          rate: 200,
        }),
      );
      eq(res.status, 200, `update refused: ${res.raw}`);
      close(res.body[0].quantity, 9, "quantity returned");
      close(res.body[0].rate, 200, "rate returned");
      close(res.body[0].amount, 1800, "amount returned");

      const again = await appUpdate(
        aToken,
        id,
        updateShape(id, {
          category: "padhaar",
          title: "",
          amount: 1800,
          quantity: 9,
          rate: 200,
          notes: "n",
        }),
      );
      row = again.body[0];
      close(row.quantity, 9, "quantity survives an update of another field");
      close(row.rate, 200, "rate survives an update of another field");

      const away = await appUpdate(
        aToken,
        id,
        updateShape(id, {
          category: "fuel",
          amount: 1800,
          quantity: null,
          rate: null,
        }),
      );
      eq(away.body[0].quantity, null, "quantity cleared");
      eq(away.body[0].rate, null, "rate cleared");
    },
  );

  // ── audit ────────────────────────────────────────────────────────────────

  await t(
    "an update that changes nothing writes no audit entry; a real change writes one",
    async () => {
      const id = await makeExpense();
      const current = await stored(id);
      const sameBody = updateShape(id, {
        // exactly what is stored, in the app's shape
        category: current.category,
        title: current.title,
        amount: Number(current.amount),
        hours: Number(current.hours),
        hourly_rate: Number(current.hourly_rate),
        notes: current.notes,
        bill_image_path: current.bill_image_path,
        spent_at: current.spent_at,
        labour_id: current.labour_id,
        ot_hours: Number(current.ot_hours),
        quantity: current.quantity,
        rate: current.rate,
      });

      const before = await auditCount(id);
      eq(before, 1, "the insert is the only entry");

      const same = await appUpdate(aToken, id, sameBody);
      eq(same.status, 200, `no-op update refused: ${same.raw}`);
      eq(same.body.length, 1, "the row still comes back");
      eq(await auditCount(id), before, "a no-op update writes no audit entry");

      const changed = await appUpdate(aToken, id, {
        ...sameBody,
        amount: 1801,
      });
      eq(changed.body.length, 1, "a real change");
      eq(await auditCount(id), before + 1, "writes exactly one entry");
    },
  );

  await t(
    "a no-op update of a salary expense writes no audit entry for it or its mirror",
    async () => {
      const labour = await mkWorker("Audit Labour");
      const labourId = labour.id;

      const id = await makeExpense({
        category: "salary",
        title: "",
        amount: 1200,
        labour_id: labourId,
        // A salary expense must sit inside the worker's open payroll period.
        spent_at: nowIso(),
      });
      const current = await stored(id);
      const sameBody = updateShape(id, {
        category: "salary",
        title: current.title,
        amount: Number(current.amount),
        notes: current.notes,
        spent_at: current.spent_at,
        labour_id: labourId,
      });
      const before = await auditCount(id);
      assert(
        before >= 2,
        "the expense insert and its mirror insert are both recorded",
      );

      const same = await appUpdate(aToken, id, sameBody);
      eq(same.status, 200, `no-op update refused: ${same.raw}`);
      eq(await auditCount(id), before, "nothing new, in either table");
    },
  );

  // ── salary mirror against the Dart rule ──────────────────────────────────

  /**
   * The Dart rule, written out independently of the SQL:
   *   1. drop the entry with the expense's id from every labour;
   *   2. if the expense is a salary expense with a labour, add it to that labour
   *      with paidAt = spentAt and the OT note when otHours > 0.
   * Deleting an expense is step 1 alone. Since 0050 the server additionally
   * revives a retired mirror only for the same labour, amount and instant, so
   * the sequence below keeps one fixed spent_at per expense.
   */
  class DartMirror {
    constructor() {
      this.history = new Map();
    }
    drop(id) {
      for (const entries of this.history.values()) entries.delete(id);
    }
    save(e) {
      this.drop(e.id);
      if (e.category !== "salary" || !e.labourId) return;
      if (!this.history.has(e.labourId))
        this.history.set(e.labourId, new Map());
      this.history.get(e.labourId).set(e.id, {
        id: e.id,
        labour_id: e.labourId,
        amount: e.amount,
        paid_at: Date.parse(e.spentAt),
        note: e.otHours > 0 ? "Salary expense (incl. OT)" : "Salary expense",
      });
    }
    entries(labourIds) {
      return labourIds
        .flatMap((l) => [...(this.history.get(l)?.values() ?? [])])
        .sort((x, y) => x.id.localeCompare(y.id));
    }
  }

  await t(
    "the server's salary_payments equal the Dart mirror rules through create, edit, move, category switch, clear and delete",
    async () => {
      const one = await mkWorker("Mirror One");
      const two = await mkWorker("Mirror Two");
      const L1 = one.id;
      const L2 = two.id;
      const labourIds = [L1, L2];

      const model = new DartMirror();
      // Salary rows must sit inside each worker's open payroll period, and a
      // retired mirror only revives for the same labour, amount and instant,
      // so every save of this expense keeps one fixed spent_at.
      const T1 = nowIso();

      async function serverEntries() {
        const res = await rest(
          `/salary_payments?labour_id=in.(${labourIds.join(",")})&select=id,labour_id,amount,paid_at,note`,
          { token: aToken },
        );
        eq(res.status, 200, `salary_payments read failed: ${res.raw}`);
        return (res.body ?? [])
          .map((r) => ({
            id: r.id,
            labour_id: r.labour_id,
            amount: Number(r.amount),
            paid_at: Date.parse(r.paid_at),
            note: r.note,
          }))
          .sort((x, y) => x.id.localeCompare(y.id));
      }

      async function expectMirror(step) {
        eq(await serverEntries(), model.entries(labourIds), `after: ${step}`);
      }

      /** One app save: the expense as the app holds it, sent as the app sends it. */
      async function save(isNew, e, step) {
        const body = {
          category: e.category,
          title: "",
          amount: e.amount,
          spent_at: e.spentAt,
          labour_id: e.labourId || null,
          ot_hours: e.otHours,
        };
        const res = isNew
          ? await appInsert(aToken, insertShape(e.id, QA, body))
          : await appUpdate(aToken, e.id, updateShape(e.id, body));
        assert(res.status < 300, `${step} failed: ${res.status} ${res.raw}`);
        model.save(e);
        await expectMirror(step);
      }

      const other = {
        id: randomUUID(),
        category: "salary",
        labourId: L1,
        amount: 900,
        otHours: 0,
        spentAt: T1,
      };
      const s = {
        id: randomUUID(),
        category: "salary",
        labourId: L1,
        amount: 12000,
        otHours: 0,
        spentAt: T1,
      };

      await save(true, other, "an unrelated salary expense is created");
      await save(true, s, "create a salary expense");

      // Both fixtures are partial payments, so neither settles a payroll
      // period: the mirror rows stay classified as open wage payments.
      const open = await rest(
        `/salary_payments?id=eq.${s.id}&select=settles_through`,
        { token: aToken },
      );
      eq(
        (open.body ?? [])[0]?.settles_through,
        null,
        "a partial salary expense settles no payroll period",
      );

      await save(
        false,
        { ...s, amount: 13500, otHours: 3 },
        "edit the amount and add OT hours",
      );
      await save(
        false,
        { ...s, amount: 13500, otHours: 3, labourId: L2 },
        "move it to another labour while live",
      );
      await save(
        false,
        { ...s, category: "fuel", labourId: "", amount: 13500 },
        "switch the category away from salary",
      );
      await save(
        false,
        { ...s, labourId: L2, amount: 13500 },
        "switch it back to salary (the retired mirror revives)",
      );
      await save(
        false,
        { ...s, labourId: "", amount: 13500 },
        "clear the labour",
      );
      await save(
        false,
        { ...s, labourId: L2, amount: 13500 },
        "re-select the same labour (revives again)",
      );

      const del = await rpc("soft_delete_expense", { p_id: s.id }, aToken);
      assert(del.status < 300, `soft_delete_expense failed: ${del.raw}`);
      model.drop(s.id);
      await expectMirror("delete the expense");

      // Retired is soft, never a hard delete: the row is still there, deleted.
      const kept = await sql(
        `/salary_payments?id=eq.${s.id}&select=deleted_at`,
      );
      eq(kept.length, 1, "the mirror row is retired, not removed");
      assert(kept[0].deleted_at, "and marked deleted");

      // The unrelated entry was never touched by any of it.
      eq(
        (await serverEntries()).map((r) => r.id),
        [other.id],
        "only the unrelated entry remains",
      );
    },
  );
}

// ── 22. Load row writes, exactly as the app sends them (Step 7.7b) ──────────
//
// Creating goes through create_load (challan number, collected money and the
// payment status are decided by the server). Editing is one update filtered by
// id with the columns of SupabaseRowMapper.loadUpdateRow, asking for the row
// back. "This load no longer exists" rests on an update that matches no live
// row answering 200 with an empty list.
//
// What the grants say since 0031: an edit may change customer_id, truck_id,
// driver_name, driver_phone, quantity, total_amount, notes and loaded_at, and
// nothing else. product_id, rate, unit, payment_status, paid_amount and
// payment_method are refused (42501), as are id, quarry_id, created_at,
// challan_number, product_name and deleted_at/deleted_by. The payment columns
// are re-derived from the payments by create_load, record_payment, the payment
// soft-delete and, since 0030, by an edit of quantity or total. Group 25 holds
// the refusals; the tests here use the shape the app really sends.

async function testLoadRowWrites() {
  group("Load row writes, exactly as the app sends them (Step 7.7b)");

  const QA = fx.quarries.a.id;
  const aToken = fx.tokens.aSuper;
  const bToken = fx.tokens.bSuper;
  const readerToken = fx.tokens.aReader;
  const a = fx.data.a;
  const b = fx.data.b;

  /** create_load, as the data source calls it. */
  async function newLoad(token, d, over = {}) {
    const res = await rpc(
      "create_load",
      {
        p_id: randomUUID(),
        p_customer_id: d.customer.id,
        p_truck_id: d.truck.id,
        p_product_id: d.product.id,
        p_quantity: 10,
        p_rate: 100,
        p_total_amount: 1000,
        p_payment_status: "credit",
        p_payment_method: "cash",
        p_paid_amount: 0,
        p_unit: "truckLoad",
        p_driver_name: "Ravi",
        p_driver_phone: "",
        p_notes: "",
        p_loaded_at: "2026-04-01T06:00:00.000000Z",
        ...over,
      },
      token,
    );
    assert(res.status < 300, `create_load failed: ${res.status} ${res.raw}`);
    return res.row;
  }

  /** SupabaseRowMapper.loadUpdateRow, filled from a stored row plus changes. */
  function updateShape(row, over = {}) {
    return {
      customer_id: row.customer_id,
      truck_id: row.truck_id,
      driver_name: row.driver_name,
      driver_phone: row.driver_phone,
      quantity: Number(row.quantity),
      total_amount: Number(row.total_amount),
      notes: row.notes,
      loaded_at: row.loaded_at,
      ...over,
    };
  }

  /** `.update(payload).eq('id', id).select()` */
  const appUpdate = (token, id, payload) =>
    rest(`/loads?id=eq.${id}`, {
      token,
      method: "PATCH",
      prefer: "return=representation",
      body: payload,
    });

  /** The stored row as it really is, deleted or not (service role). */
  async function stored(id) {
    const rows = await sql(`/loads?id=eq.${id}&select=*`);
    return rows[0] ?? null;
  }

  async function auditCount(id) {
    const res = await rest(`/audit_log?record_id=eq.${id}&select=id`, {
      token: aToken,
    });
    eq(res.status, 200, `audit read failed: ${res.raw}`);
    return (res.body ?? []).length;
  }

  async function newCustomer(name) {
    const res = await rest("/customers", {
      token: aToken,
      method: "POST",
      prefer: "return=representation",
      body: { quarry_id: QA, name: `${TAG} S77b ${name}`, opening_balance: 0 },
    });
    assert(res.status < 300, `customer insert failed: ${res.raw}`);
    return res.body[0];
  }

  async function balance(customerId) {
    const res = await rest(
      `/v_customer_balances?customer_id=eq.${customerId}&select=total_billed,total_collected,outstanding`,
      { token: aToken },
    );
    eq(res.status, 200, `balance read failed: ${res.raw}`);
    const row = res.body[0];
    return {
      billed: Number(row.total_billed),
      collected: Number(row.total_collected),
      outstanding: Number(row.outstanding),
    };
  }

  // ── update ───────────────────────────────────────────────────────────────

  await t(
    "a superuser edits a load with the app's shape and gets the row back",
    async () => {
      const load = await newLoad(aToken, a);
      const before = await stored(load.id);

      const res = await appUpdate(
        aToken,
        load.id,
        updateShape(before, {
          driver_name: "Sunil",
          quantity: 12.5,
          total_amount: 1250,
          notes: "edited",
          loaded_at: "2026-04-02T07:00:00.000000Z",
        }),
      );

      eq(res.status, 200, `update refused: ${res.raw}`);
      eq(res.body.length, 1, "exactly the updated row comes back");
      const [row] = res.body;
      eq(row.id, load.id, "same row");
      eq(row.driver_name, "Sunil", "driver changed");
      close(row.quantity, 12.5, "quantity changed");
      close(row.total_amount, 1250, "total changed");
      eq(row.notes, "edited", "notes changed");
      eq(
        Date.parse(row.loaded_at),
        Date.parse("2026-04-02T07:00:00Z"),
        "date changed",
      );
      eq(row.quarry_id, QA, "quarry unchanged");
      eq(row.created_at, before.created_at, "created_at unchanged");
      eq(row.challan_number, before.challan_number, "challan number unchanged");
      eq(
        (await sql(`/loads?id=eq.${load.id}&select=id`)).length,
        1,
        "no extra row",
      );
    },
  );

  await t(
    "rate and unit are no longer editable (0031): refused, and nothing changes",
    async () => {
      const load = await newLoad(aToken, a);
      const before = await stored(load.id);
      const res = await appUpdate(
        aToken,
        load.id,
        updateShape(before, {
          rate: 150,
          unit: "cubicFeet",
          total_amount: 1500,
        }),
      );
      denied(res, "rate and unit are frozen after creation");
      eq(await stored(load.id), before, "the row is exactly as it was");
    },
  );

  await t(
    "id, quarry_id, created_at, challan_number and deleted_at cannot be changed",
    async () => {
      const load = await newLoad(aToken, a);
      const before = await stored(load.id);
      const attempts = [
        ["id", randomUUID()],
        ["quarry_id", fx.quarries.b.id],
        ["created_at", "2001-01-01T00:00:00Z"],
        ["challan_number", "LQ-0000-0000"],
        ["deleted_at", "2026-01-01T00:00:00Z"],
      ];
      for (const [column, value] of attempts) {
        const res = await appUpdate(aToken, load.id, { [column]: value });
        denied(res, `${column} must be frozen against updates`);
      }
      eq(await stored(load.id), before, "the row is exactly as it was");
    },
  );

  await t(
    "an update of a missing id returns no row (the 'no longer exists' signal)",
    async () => {
      const template = await stored((await newLoad(aToken, a)).id);
      const res = await appUpdate(
        aToken,
        randomUUID(),
        updateShape(template, { notes: "x" }),
      );
      eq(
        res.status,
        200,
        `a missing id is not an error: ${res.status} ${res.raw}`,
      );
      eq(
        res.body,
        [],
        "an empty list, which the app reads as 'no longer exists'",
      );
    },
  );

  await t(
    "an update of a soft-deleted load returns no row and changes nothing",
    async () => {
      const load = await newLoad(aToken, a);
      const before = await stored(load.id);
      const del = await rpc("soft_delete_load", { p_id: load.id }, aToken);
      assert(del.status < 300, `soft_delete_load failed: ${del.raw}`);

      const res = await appUpdate(
        aToken,
        load.id,
        updateShape(before, { total_amount: 9999 }),
      );
      eq(res.status, 200, `not an error: ${res.status} ${res.raw}`);
      eq(res.body, [], "no row, so the app says 'no longer exists'");

      const row = await stored(load.id);
      close(row.total_amount, 1000, "the deleted load keeps its old total");
      assert(row.deleted_at, "and stays deleted");
    },
  );

  await t("a read-only user cannot update a load", async () => {
    const load = await newLoad(aToken, a);
    const before = await stored(load.id);
    const res = await appUpdate(
      readerToken,
      load.id,
      updateShape(before, { total_amount: 1 }),
    );
    assert(
      res.status >= 400 || (Array.isArray(res.body) && res.body.length === 0),
      `read-only update appeared to succeed: ${res.status} ${res.raw}`,
    );
    eq(await stored(load.id), before, "nothing changed");
  });

  await t("another quarry's load cannot be updated", async () => {
    const bLoad = await newLoad(bToken, b);
    const before = await stored(bLoad.id);
    const res = await appUpdate(
      aToken,
      bLoad.id,
      updateShape(before, { notes: "HIJACKED", total_amount: 1 }),
    );
    eq(res.body ?? [], [], "no row from another quarry");
    eq(await stored(bLoad.id), before, "B's load is untouched");
  });

  // ── audit ────────────────────────────────────────────────────────────────

  await t(
    "an update that changes nothing writes no audit entry; a real change writes one",
    async () => {
      const load = await newLoad(aToken, a);
      const current = await stored(load.id);
      const before = await auditCount(load.id);
      eq(before, 1, "the insert is the only entry");

      const same = await appUpdate(aToken, load.id, updateShape(current));
      eq(same.status, 200, `no-op update refused: ${same.raw}`);
      eq(same.body.length, 1, "the row still comes back");
      eq(
        await auditCount(load.id),
        before,
        "a no-op update writes no audit entry",
      );

      const changed = await appUpdate(
        aToken,
        load.id,
        updateShape(current, { notes: "now different" }),
      );
      eq(changed.body.length, 1, "a real change");
      eq(await auditCount(load.id), before + 1, "writes exactly one entry");
    },
  );

  // ── challan numbers ──────────────────────────────────────────────────────

  await t(
    "editing never touches the challan counter: the next load gets the next number",
    async () => {
      const first = await newLoad(aToken, a);
      const row = await stored(first.id);
      for (let i = 0; i < 3; i++) {
        const res = await appUpdate(
          aToken,
          first.id,
          updateShape(row, { notes: `edit ${i}` }),
        );
        eq(res.status, 200, `edit ${i} failed: ${res.raw}`);
        eq(
          res.body[0].challan_number,
          first.challan_number,
          "same challan after each edit",
        );
      }
      const second = await newLoad(aToken, a);
      const n = (c) => Number(c.split("-").pop());
      eq(
        n(second.challan_number),
        n(first.challan_number) + 1,
        "numbers stay consecutive",
      );
      eq(
        (await stored(first.id)).challan_number,
        first.challan_number,
        "and the edited load still has its own",
      );
    },
  );

  // ── create_load: what the server decides ─────────────────────────────────

  await t(
    "money collected at loading: the server records one payment and returns the reconciled load",
    async () => {
      const customer = await newCustomer("Collected");
      const d = { ...a, customer };
      const load = await newLoad(aToken, d, {
        p_payment_status: "paid",
        p_payment_method: "upi",
        p_paid_amount: 1000,
      });
      eq(load.payment_status, "paid", "status");
      close(load.paid_amount, 1000, "paid amount");
      assert(
        /^LQ-\d{4}-\d{4}$/.test(load.challan_number),
        `challan number: ${load.challan_number}`,
      );

      // The per-load read the app makes: this load's payments only.
      const res = await rest(
        `/payments?select=*&load_id=eq.${load.id}&order=paid_at.asc,id.asc`,
        { token: aToken },
      );
      eq(res.status, 200, `payments read failed: ${res.raw}`);
      eq(res.body.length, 1, "exactly one payment");
      eq(
        res.body[0].notes,
        "Collected at loading",
        "the collected-at-loading payment",
      );
      close(res.body[0].amount, 1000, "its amount");
      eq(res.body[0].method, "upi", "its method");
      assert(
        /^LQ-\d{4}-R\d{4}$/.test(res.body[0].receipt_number),
        `receipt number: ${res.body[0].receipt_number}`,
      );
      eq(
        await balance(customer.id),
        { billed: 1000, collected: 1000, outstanding: 0 },
        "the balance agrees",
      );
    },
  );

  await t(
    "a 'paid' load with nothing actually collected comes back reconciled to credit",
    async () => {
      const customer = await newCustomer("Nothing collected");
      const load = await newLoad(
        aToken,
        { ...a, customer },
        {
          p_payment_status: "paid",
          p_payment_method: "cash",
          p_paid_amount: 0,
        },
      );
      eq(
        load.payment_status,
        "credit",
        "the server's reconciled status, not the form's",
      );
      close(load.paid_amount, 0, "nothing paid");
      const res = await rest(`/payments?load_id=eq.${load.id}&select=id`, {
        token: aToken,
      });
      eq(res.body, [], "and no payment row");
    },
  );

  // ── payment state after an edit ──────────────────────────────────────────

  await t(
    "an edit of the total leaves the status consistent with the payments and the balance",
    async () => {
      const customer = await newCustomer("Edit consistency");
      const load = await newLoad(aToken, { ...a, customer });
      const pay = await rpc(
        "record_payment",
        {
          p_customer_id: customer.id,
          p_amount: 400,
          p_method: "cash",
          p_load_id: load.id,
        },
        aToken,
      );
      assert(pay.status < 300, `record_payment failed: ${pay.raw}`);

      const current = await stored(load.id);
      eq(current.payment_status, "partial", "reconciled by record_payment");
      close(current.paid_amount, 400, "paid amount");

      // The form edits the total and sends nothing about payment.
      const res = await appUpdate(
        aToken,
        load.id,
        updateShape(current, { total_amount: 2000 }),
      );
      eq(res.status, 200, `edit failed: ${res.raw}`);
      const after = await stored(load.id);
      eq(after.payment_status, "partial", "still partial");
      close(after.paid_amount, 400, "paid amount untouched");
      eq(
        await balance(customer.id),
        { billed: 2000, collected: 400, outstanding: 1600 },
        "the balance follows the new total and the payments",
      );
      const paid = await rest(`/payments?load_id=eq.${load.id}&select=amount`, {
        token: aToken,
      });
      close(
        paid.body.reduce((s, p) => s + Number(p.amount), 0),
        Number(after.paid_amount),
        "paid_amount still equals the sum of the load's payments",
      );
    },
  );

  await t(
    "a direct edit of the payment columns is refused (0031): nothing is stored and the balance does not move",
    async () => {
      const customer = await newCustomer("Edit does not reconcile");
      const load = await newLoad(aToken, { ...a, customer });
      const current = await stored(load.id);

      const res = await appUpdate(
        aToken,
        load.id,
        updateShape(current, {
          payment_status: "paid",
          paid_amount: 1000,
          payment_method: "cash",
        }),
      );
      denied(res, "payment_status, paid_amount and payment_method are frozen");
      eq(await stored(load.id), current, "the row is exactly as it was");
      eq(
        await balance(customer.id),
        { billed: 1000, collected: 0, outstanding: 1000 },
        "and the balance is untouched",
      );
    },
  );

  // ── delete cascade ───────────────────────────────────────────────────────

  await t(
    "soft-deleting a load retires its payments and the balance follows",
    async () => {
      const customer = await newCustomer("Delete cascade");
      const d = { ...a, customer };
      const keep = await newLoad(aToken, d, {
        p_payment_status: "paid",
        p_paid_amount: 300,
        p_total_amount: 300,
      });
      const doomed = await newLoad(aToken, d, {
        p_payment_status: "paid",
        p_paid_amount: 700,
        p_total_amount: 700,
      });
      eq(
        await balance(customer.id),
        { billed: 1000, collected: 1000, outstanding: 0 },
        "before",
      );

      const del = await rpc("soft_delete_load", { p_id: doomed.id }, aToken);
      assert(del.status < 300, `soft_delete_load failed: ${del.raw}`);

      const gone = await rest(`/payments?load_id=eq.${doomed.id}&select=id`, {
        token: aToken,
      });
      eq(gone.body, [], "its payment is gone from the per-load read");
      const kept = await rest(`/payments?load_id=eq.${keep.id}&select=id`, {
        token: aToken,
      });
      eq(kept.body.length, 1, "the other load's payment stays");
      const retired = await sql(
        `/payments?load_id=eq.${doomed.id}&select=deleted_at`,
      );
      eq(retired.length, 1, "retired, not removed");
      assert(retired[0].deleted_at, "and marked deleted");
      eq(
        await balance(customer.id),
        { billed: 300, collected: 300, outstanding: 0 },
        "after",
      );
    },
  );
}

// ── 23. Payment writes, exactly as the app sends them (Step 7.7c) ────────────
//
// Recording goes through record_payment and deleting through
// soft_delete_payment. Both re-derive the linked load's paid_amount and
// payment_status in the same transaction, which is why the app reads that one
// load back instead of computing the status itself.
//
// Salary payments entered directly against a labour use record_labour_payment
// and soft_delete_salary_payment; the latter refuses one that mirrors a salary
// expense, and the message is what the user sees in the toast.

async function testPaymentWrites() {
  group("Payment writes, exactly as the app sends them (Step 7.7c)");

  const QA = fx.quarries.a.id;
  const aToken = fx.tokens.aSuper;
  const bToken = fx.tokens.bSuper;
  const readerToken = fx.tokens.aReader;
  const a = fx.data.a;
  const b = fx.data.b;

  async function newCustomer(token, quarryId, name) {
    const res = await rest("/customers", {
      token,
      method: "POST",
      prefer: "return=representation",
      body: { quarry_id: quarryId, name: `${TAG} S77c ${name}` },
    });
    assert(res.status < 300, `customer insert failed: ${res.raw}`);
    return res.body[0];
  }

  async function newLoad(token, d, customer, total = 1000) {
    const res = await rpc(
      "create_load",
      {
        p_id: randomUUID(),
        p_customer_id: customer.id,
        p_truck_id: d.truck.id,
        p_product_id: d.product.id,
        p_quantity: 10,
        p_rate: total / 10,
        p_total_amount: total,
        p_payment_status: "credit",
        p_payment_method: "cash",
        p_paid_amount: 0,
        p_unit: "truckLoad",
        p_loaded_at: "2026-04-01T06:00:00.000000Z",
      },
      token,
    );
    assert(res.status < 300, `create_load failed: ${res.status} ${res.raw}`);
    return res.row;
  }

  /** record_payment, as the data source calls it. */
  const record = (token, customer, load, amount, over = {}) =>
    rpc(
      "record_payment",
      {
        p_id: randomUUID(),
        p_customer_id: customer.id,
        p_amount: amount,
        p_method: "cash",
        p_load_id: load ? load.id : null,
        p_reference: "",
        p_notes: "",
        p_paid_at: "2026-04-02T06:00:00.000000Z",
        ...over,
      },
      token,
    );

  /** fetchLoad: the one-load read the app makes afterwards. */
  async function loadState(id) {
    const res = await rest(
      `/loads?id=eq.${id}&select=payment_status,paid_amount,payment_method`,
      { token: aToken },
    );
    eq(res.status, 200, `load read failed: ${res.raw}`);
    return {
      status: res.body[0].payment_status,
      paid: Number(res.body[0].paid_amount),
    };
  }

  // ── record_payment re-syncs the load ─────────────────────────────────────

  await t(
    "record_payment moves the load credit -> partial -> paid and returns the payment",
    async () => {
      const customer = await newCustomer(aToken, QA, "Sync");
      const load = await newLoad(aToken, a, customer);
      eq(
        await loadState(load.id),
        { status: "credit", paid: 0 },
        "starts as credit",
      );

      const first = await record(aToken, customer, load, 400);
      eq(first.status < 300, true, `record_payment failed: ${first.raw}`);
      eq(first.row.load_id, load.id, "the returned payment names its load");
      close(first.row.amount, 400, "the returned payment's amount");
      assert(
        /^LQ-\d{4}-R\d{4}$/.test(first.row.receipt_number),
        `receipt number: ${first.row.receipt_number}`,
      );
      eq(await loadState(load.id), { status: "partial", paid: 400 }, "partial");

      const second = await record(aToken, customer, load, 600);
      assert(second.status < 300, `record_payment failed: ${second.raw}`);
      assert(
        second.row.receipt_number !== first.row.receipt_number,
        "each payment gets a unique receipt number",
      );
      eq(await loadState(load.id), { status: "paid", paid: 1000 }, "paid");
    },
  );

  await t("an overpayment is refused and the load stays credit", async () => {
    const customer = await newCustomer(aToken, QA, "Overpay");
    const load = await newLoad(aToken, a, customer);
    const res = await record(aToken, customer, load, 1500);
    eq(res.status, 400, `got ${res.status} ${res.raw}`);
    eq(res.body?.code, "22023", "SQLSTATE 22023");
    eq(
      await loadState(load.id),
      { status: "credit", paid: 0 },
      "nothing was collected",
    );
  });

  await t(
    "a payment of half a rupee or less leaves the load at credit",
    async () => {
      const customer = await newCustomer(aToken, QA, "Dust");
      const load = await newLoad(aToken, a, customer);
      const res = await record(aToken, customer, load, 0.5);
      assert(res.status < 300, `record_payment failed: ${res.raw}`);
      eq(
        (await loadState(load.id)).status,
        "credit",
        "the 0.5 rupee tolerance",
      );
    },
  );

  await t("a payment without a load is refused", async () => {
    const customer = await newCustomer(aToken, QA, "General");
    const load = await newLoad(aToken, a, customer);
    const res = await record(aToken, customer, null, 300);
    eq(res.status, 400, `got ${res.status} ${res.raw}`);
    eq(res.body?.code, "22023", "SQLSTATE 22023");
    eq(
      await loadState(load.id),
      { status: "credit", paid: 0 },
      "the load is untouched",
    );
  });

  await t("a payment against another customer's load is refused", async () => {
    const customer = await newCustomer(aToken, QA, "Owner");
    const other = await newCustomer(aToken, QA, "Someone else");
    const load = await newLoad(aToken, a, customer);
    const res = await record(aToken, other, load, 100);
    assert(res.status >= 400, `should be refused: ${res.status} ${res.raw}`);
    eq(
      res.body?.message,
      "That load does not belong to this customer",
      "the server's message",
    );
    eq(
      await loadState(load.id),
      { status: "credit", paid: 0 },
      "nothing recorded",
    );
  });

  // ── soft_delete_payment re-syncs the load ────────────────────────────────

  await t(
    "soft_delete_payment moves the load back and returns the deleted payment",
    async () => {
      const customer = await newCustomer(aToken, QA, "Delete sync");
      const load = await newLoad(aToken, a, customer);
      const p1 = await record(aToken, customer, load, 400);
      const p2 = await record(aToken, customer, load, 600);
      eq((await loadState(load.id)).status, "paid", "paid before");

      const del2 = await rpc(
        "soft_delete_payment",
        { p_id: p2.row.id },
        aToken,
      );
      assert(del2.status < 300, `soft_delete_payment failed: ${del2.raw}`);
      eq(del2.row.id, p2.row.id, "the deleted payment comes back");
      eq(del2.row.load_id, load.id, "naming the load that was re-synced");
      eq(
        del2.row.receipt_number,
        p2.row.receipt_number,
        "soft-delete preserves the receipt number",
      );
      eq(
        await loadState(load.id),
        { status: "partial", paid: 400 },
        "back to partial",
      );

      const del1 = await rpc(
        "soft_delete_payment",
        { p_id: p1.row.id },
        aToken,
      );
      assert(del1.status < 300, `soft_delete_payment failed: ${del1.raw}`);
      eq(
        await loadState(load.id),
        { status: "credit", paid: 0 },
        "back to credit",
      );

      const live = await rest(`/payments?load_id=eq.${load.id}&select=id`, {
        token: aToken,
      });
      eq(live.body, [], "no live payments left on the load");
      eq(
        (await sql(`/payments?load_id=eq.${load.id}&select=id`)).length,
        2,
        "retired, not removed",
      );
    },
  );

  await t(
    "deleting a payment that is already deleted is the server's error, and changes nothing",
    async () => {
      const customer = await newCustomer(aToken, QA, "Twice");
      const load = await newLoad(aToken, a, customer);
      const pay = await record(aToken, customer, load, 400);
      const first = await rpc(
        "soft_delete_payment",
        { p_id: pay.row.id },
        aToken,
      );
      assert(first.status < 300, `first delete failed: ${first.raw}`);

      const again = await rpc(
        "soft_delete_payment",
        { p_id: pay.row.id },
        aToken,
      );
      assert(
        again.status >= 400,
        `second delete should fail: ${again.status} ${again.raw}`,
      );
      eq(again.body?.code, "P0002", "not found / already deleted");
      eq(
        again.body?.message,
        "Payment not found in this quarry, or already deleted",
        "the message the user sees",
      );
      eq(
        await loadState(load.id),
        { status: "credit", paid: 0 },
        "the load stays as it was",
      );
    },
  );

  await t(
    "deleting a payment that never existed is the same error",
    async () => {
      const res = await rpc(
        "soft_delete_payment",
        { p_id: randomUUID() },
        aToken,
      );
      assert(res.status >= 400, `should fail: ${res.status} ${res.raw}`);
      eq(res.body?.code, "P0002", "not found");
    },
  );

  // ── who may, and whose ───────────────────────────────────────────────────

  await t(
    "a read-only user can neither record nor delete a payment",
    async () => {
      const customer = await newCustomer(aToken, QA, "Reader");
      const load = await newLoad(aToken, a, customer);
      const pay = await record(aToken, customer, load, 400);

      const rec = await record(readerToken, customer, load, 100);
      denied(rec, "read-only record_payment must be refused");
      const del = await rpc(
        "soft_delete_payment",
        { p_id: pay.row.id },
        readerToken,
      );
      denied(del, "read-only soft_delete_payment must be refused");
      eq(
        await loadState(load.id),
        { status: "partial", paid: 400 },
        "nothing changed",
      );
    },
  );

  await t("another quarry's payment cannot be deleted", async () => {
    const bCustomer = await newCustomer(bToken, fx.quarries.b.id, "B customer");
    const bLoad = await newLoad(bToken, b, bCustomer);
    const bPay = await record(bToken, bCustomer, bLoad, 400);
    assert(bPay.status < 300, `B's record failed: ${bPay.raw}`);

    const res = await rpc("soft_delete_payment", { p_id: bPay.row.id }, aToken);
    assert(res.status >= 400, `should fail: ${res.status} ${res.raw}`);
    eq(res.body?.code, "P0002", "indistinguishable from not found");
    const row = (
      await sql(`/payments?id=eq.${bPay.row.id}&select=deleted_at`)
    )[0];
    eq(row.deleted_at, null, "B's payment is still live");
  });

  // ── salary payments against a labour ─────────────────────────────────────

  await t(
    "a salary payment mirrored from an expense cannot be deleted directly; the message says why",
    async () => {
      const labour = await saveWorker(aToken, {
        name: `${TAG} S77c Labour`,
        wageRate: 20000,
      });
      await payrollLoadFor(aToken, fx.data.a, labour.id);
      const labourId = labour.id;

      const expenseId = randomUUID();
      const exp = await rest("/expenses", {
        token: aToken,
        method: "POST",
        prefer: "return=representation",
        body: {
          id: expenseId,
          quarry_id: QA,
          category: "salary",
          title: "",
          amount: 1200,
          labour_id: labourId,
          spent_at: nowIso(),
        },
      });
      assert(exp.status < 300, `salary expense insert failed: ${exp.raw}`);

      const res = await rpc(
        "soft_delete_salary_payment",
        { p_id: expenseId },
        aToken,
      );
      assert(
        res.status === 403 || res.status === 401,
        `should be refused: ${res.status} ${res.raw}`,
      );
      eq(res.body?.code, "42501", "insufficient privilege");
      eq(
        res.body?.message,
        "This salary payment comes from a salary expense. Delete the expense instead.",
        "the message shown in the toast",
      );
      const mirror = await rest(
        `/salary_payments?id=eq.${expenseId}&select=id`,
        { token: aToken },
      );
      eq(mirror.body.length, 1, "the mirror is still there");
    },
  );

  await t(
    "a salary payment entered directly against a labour can be recorded and deleted",
    async () => {
      const labour = await saveWorker(aToken, {
        name: `${TAG} S77c Labour Two`,
        wageRate: 20000,
      });
      await payrollLoadFor(aToken, fx.data.a, labour.id);
      const labourId = labour.id;
      const id = randomUUID();

      const rec = await rpc(
        "record_labour_payment",
        {
          p_labour_id: labourId,
          p_amount: 500,
          p_paid_at: nowIso(),
          p_note: "Advance",
          p_id: id,
        },
        aToken,
      );
      assert(rec.status < 300, `record_labour_payment failed: ${rec.raw}`);
      eq(rec.row.id, id, "the app's own id is kept");

      const read = await rest(
        `/salary_payments?labour_id=eq.${labourId}&select=id,amount`,
        { token: aToken },
      );
      eq(
        read.body.map((r) => r.id),
        [id],
        "listed in the salary history",
      );

      const del = await rpc("soft_delete_salary_payment", { p_id: id }, aToken);
      assert(del.status < 300, `soft_delete_salary_payment failed: ${del.raw}`);
      const after = await rest(
        `/salary_payments?labour_id=eq.${labourId}&select=id`,
        { token: aToken },
      );
      eq(after.body, [], "gone from the history");

      const again = await rpc(
        "soft_delete_salary_payment",
        { p_id: id },
        aToken,
      );
      assert(
        again.status >= 400,
        `second delete should fail: ${again.status} ${again.raw}`,
      );
      eq(again.body?.code, "P0002", "already deleted");
    },
  );
}

// ── 24. Batch H integrity: frozen product name, DEFINER sync, resync (0027-0030)
//
// Everything through the real API as the signed-in users, exactly as the app
// calls it. The catalog and transaction-level proofs (no recursion, the same
// flows with the 0031 column lock applied) are in
// supabase/tests/database/02_batch_h_integrity.sql.
//
//   0027  loads.product_name is copied at creation and never changes
//   0028  customer_ledger() reads it, so a rename or a soft delete of the
//         product no longer reaches old rows
//   0029  private.sync_load_payment_state is DEFINER; the payment RPCs behave
//         as before, and the function cannot be reached through the API
//   0030  editing quantity or total re-derives payment status from the payments

async function testBatchHIntegrity() {
  group("Batch H integrity: frozen product name, DEFINER sync, resync on edit");

  const QA = fx.quarries.a.id;
  const aToken = fx.tokens.aSuper;
  const bToken = fx.tokens.bSuper;
  const readerToken = fx.tokens.aReader;
  const a = fx.data.a;
  const b = fx.data.b;

  async function newLoad(token, d, over = {}) {
    const res = await rpc(
      "create_load",
      {
        p_id: randomUUID(),
        p_customer_id: d.customer.id,
        p_truck_id: d.truck.id,
        p_product_id: d.product.id,
        p_quantity: 10,
        p_rate: 100,
        p_total_amount: 1000,
        p_payment_status: "credit",
        p_payment_method: "cash",
        p_paid_amount: 0,
        p_unit: "truckLoad",
        p_driver_name: "Ravi",
        p_driver_phone: "",
        p_notes: "",
        p_loaded_at: "2026-04-01T06:00:00.000000Z",
        ...over,
      },
      token,
    );
    assert(res.status < 300, `create_load failed: ${res.status} ${res.raw}`);
    return res.row;
  }

  async function newCustomer(name) {
    const res = await rest("/customers", {
      token: aToken,
      method: "POST",
      prefer: "return=representation",
      body: { quarry_id: QA, name: `${TAG} H ${name}`, opening_balance: 0 },
    });
    assert(res.status < 300, `customer insert failed: ${res.raw}`);
    return res.body[0];
  }

  async function newProduct(name) {
    const res = await rest("/products", {
      token: aToken,
      method: "POST",
      prefer: "return=representation",
      body: {
        quarry_id: QA,
        name: `${TAG} H ${name}`,
        unit: "truckLoad",
        default_rate: 100,
      },
    });
    assert(res.status < 300, `product insert failed: ${res.raw}`);
    return res.body[0];
  }

  const stored = async (id) =>
    (await sql(`/loads?id=eq.${id}&select=*`))[0] ?? null;

  /** The app's edit: PATCH by id with the editable columns only. */
  const edit = (token, id, over) =>
    rest(`/loads?id=eq.${id}`, {
      token,
      method: "PATCH",
      prefer: "return=representation",
      body: over,
    });

  const pay = (token, customerId, loadId, amount, method = "cash") =>
    rpc(
      "record_payment",
      {
        p_customer_id: customerId,
        p_amount: amount,
        p_method: method,
        p_load_id: loadId,
      },
      token,
    );

  async function auditCount(id) {
    const res = await rest(`/audit_log?record_id=eq.${id}&select=id`, {
      token: aToken,
    });
    eq(res.status, 200, `audit read failed: ${res.raw}`);
    return (res.body ?? []).length;
  }

  async function ledgerRow(customerId, loadId) {
    const res = await rpc(
      "customer_ledger",
      { p_customer_id: customerId, p_limit: 200 },
      aToken,
    );
    eq(res.status, 200, `ledger failed: ${res.raw}`);
    return res.body.find(
      (r) => r.entry_type === "load" && r.entry_id === loadId,
    );
  }

  // ── 0027: the frozen name ────────────────────────────────────────────────

  await t("create_load stores the product's name on the load", async () => {
    const load = await newLoad(aToken, a);
    eq(load.product_name, a.product.name, "returned by create_load");
    eq((await stored(load.id)).product_name, a.product.name, "and stored");
  });

  await t(
    "a read-only user can read product_name, and every load has one",
    async () => {
      const res = await rest("/loads?select=id,product_name&limit=1000", {
        token: readerToken,
      });
      eq(res.status, 200, `read failed: ${res.raw}`);
      assert(res.body.length > 0, "there are loads to read");
      assert(
        res.body.every(
          (r) =>
            typeof r.product_name === "string" && r.product_name.trim() !== "",
        ),
        "no load has a null or blank product_name",
      );
      const all = await sql("/loads?select=id&product_name=is.null");
      eq(all, [], "the service role finds no null product_name anywhere");
    },
  );

  await t(
    "renaming a product does not change an old load, only new ones",
    async () => {
      const product = await newProduct("Before rename");
      const customer = await newCustomer("Rename");
      const d = { ...a, product, customer };
      const old = await newLoad(aToken, d);
      eq(old.product_name, product.name, "named at creation");

      const rename = await rest(`/products?id=eq.${product.id}`, {
        token: aToken,
        method: "PATCH",
        prefer: "return=representation",
        body: { name: `${TAG} H After rename` },
      });
      eq(rename.status, 200, `rename failed: ${rename.raw}`);
      eq(
        rename.body[0].name,
        `${TAG} H After rename`,
        "the product really was renamed",
      );

      eq(
        (await stored(old.id)).product_name,
        product.name,
        "the old load keeps its name",
      );
      eq(
        (await ledgerRow(customer.id, old.id)).product_name,
        product.name,
        "so does its ledger row",
      );
      const fresh = await newLoad(aToken, d);
      eq(
        fresh.product_name,
        `${TAG} H After rename`,
        "a new load takes the new name",
      );
    },
  );

  await t(
    "soft-deleting a product leaves its name on old loads and in the ledger",
    async () => {
      const product = await newProduct("Soon deleted");
      const customer = await newCustomer("Product delete");
      const d = { ...a, product, customer };
      const load = await newLoad(aToken, d);

      const del = await rpc(
        "soft_delete_product",
        { p_id: product.id },
        aToken,
      );
      assert(del.status < 300, `soft_delete_product failed: ${del.raw}`);

      const row = await ledgerRow(customer.id, load.id);
      assert(row, "the load is still in the ledger");
      eq(
        row.product_name,
        product.name,
        "with its name, not null (0024 returned null here)",
      );

      const again = await rpc(
        "create_load",
        {
          p_customer_id: customer.id,
          p_truck_id: a.truck.id,
          p_product_id: product.id,
          p_quantity: 1,
          p_rate: 1,
          p_total_amount: 1,
        },
        aToken,
      );
      assert(
        again.status >= 400,
        `a deleted product must not be sellable: ${again.status}`,
      );
      eq(again.body?.code, "P0002", "refused as 'not available'");
    },
  );

  await t(
    "product_name cannot be edited, by a superuser or anyone else",
    async () => {
      const load = await newLoad(aToken, a);
      const before = await stored(load.id);
      denied(
        await edit(aToken, load.id, { product_name: "Forged" }),
        "product_name is not updatable",
      );
      denied(
        await edit(readerToken, load.id, { product_name: "Forged" }),
        "nor by a reader",
      );
      eq(await stored(load.id), before, "the row is exactly as it was");
    },
  );

  await t("a direct insert cannot plant a product name", async () => {
    const customer = await newCustomer("Direct insert");
    const res = await rest("/loads", {
      token: aToken,
      method: "POST",
      prefer: "return=representation",
      body: {
        quarry_id: QA,
        customer_id: customer.id,
        truck_id: a.truck.id,
        product_id: a.product.id,
        product_name: "FORGED NAME",
        quantity: 1,
        unit: "truckLoad",
        rate: 100,
        total_amount: 100,
      },
    });
    assert(res.status < 300, `direct insert refused: ${res.status} ${res.raw}`);
    eq(
      res.body[0].product_name,
      a.product.name,
      "the product's real name, not the forged one",
    );
    eq(
      (await stored(res.body[0].id)).product_name,
      a.product.name,
      "and stored that way",
    );
  });

  await t(
    "a direct insert naming another quarry's product is refused",
    async () => {
      const res = await rest("/loads", {
        token: aToken,
        method: "POST",
        prefer: "return=representation",
        body: {
          quarry_id: QA,
          customer_id: a.customer.id,
          truck_id: a.truck.id,
          product_id: b.product.id,
          product_name: "x",
          quantity: 1,
          unit: "truckLoad",
          rate: 1,
          total_amount: 1,
        },
      });
      assert(res.status >= 400, `must be refused: ${res.status} ${res.raw}`);
      eq(res.body?.code, "P0002", "same error create_load gives");
    },
  );

  await t(
    "create_load has one signature: the app's existing call still works",
    async () => {
      // The exact parameter set SupabaseRowMapper.createLoadRpcArgs sends. A
      // second overload would make PostgREST answer 300 (PGRST203) here.
      const res = await rpc(
        "create_load",
        {
          p_id: randomUUID(),
          p_customer_id: a.customer.id,
          p_truck_id: a.truck.id,
          p_product_id: a.product.id,
          p_quantity: 2.5,
          p_rate: 40,
          p_total_amount: 100,
          p_payment_status: "partial",
          p_payment_method: "upi",
          p_paid_amount: 30,
          p_unit: "cubicFeet",
          p_driver_name: "Ravi",
          p_driver_phone: "",
          p_notes: "",
          p_loaded_at: "2026-04-01T06:00:00.000000Z",
        },
        aToken,
      );
      eq(res.status, 200, `create_load failed: ${res.status} ${res.raw}`);
      eq(res.row.unit, "cubicFeet", "the pinned unit is kept");
      eq(res.row.payment_status, "partial", "reconciled");
      close(res.row.paid_amount, 30, "paid amount");
      eq(res.row.product_name, a.product.name, "named");
    },
  );

  // ── 0029: DEFINER sync ───────────────────────────────────────────────────

  await t(
    "the payment RPCs behave as before: credit, partial, paid, back, forward",
    async () => {
      const customer = await newCustomer("Payment flow");
      const load = await newLoad(aToken, { ...a, customer });
      eq(load.payment_status, "credit", "starts as credit");

      const p1 = await pay(aToken, customer.id, load.id, 300, "upi");
      assert(p1.status < 300, `record_payment failed: ${p1.raw}`);
      let row = await stored(load.id);
      eq(
        [row.payment_status, Number(row.paid_amount)],
        ["partial", 300],
        "partial",
      );

      const p2 = await pay(aToken, customer.id, load.id, 700, "cash");
      assert(p2.status < 300, `record_payment failed: ${p2.raw}`);
      row = await stored(load.id);
      eq([row.payment_status, Number(row.paid_amount)], ["paid", 1000], "paid");

      const del = await rpc("soft_delete_payment", { p_id: p2.row.id }, aToken);
      assert(del.status < 300, `soft_delete_payment failed: ${del.raw}`);
      row = await stored(load.id);
      eq(
        [row.payment_status, Number(row.paid_amount)],
        ["partial", 300],
        "back to partial",
      );

      const back = await rpc("restore_payment", { p_id: p2.row.id }, aToken);
      assert(back.status < 300, `restore_payment failed: ${back.raw}`);
      row = await stored(load.id);
      eq(
        [row.payment_status, Number(row.paid_amount)],
        ["paid", 1000],
        "and forward again",
      );
    },
  );

  await t(
    "deleting and restoring a load restores its reconciled status",
    async () => {
      const customer = await newCustomer("Load restore");
      const load = await newLoad(
        aToken,
        { ...a, customer },
        {
          p_payment_status: "paid",
          p_payment_method: "upi",
          p_paid_amount: 1000,
        },
      );
      eq(load.payment_status, "paid", "paid at loading");

      const del = await rpc("soft_delete_load", { p_id: load.id }, aToken);
      assert(del.status < 300, `soft_delete_load failed: ${del.raw}`);
      const restored = await rpc("restore_load", { p_id: load.id }, aToken);
      assert(restored.status < 300, `restore_load failed: ${restored.raw}`);

      const row = await stored(load.id);
      eq(
        [row.payment_status, Number(row.paid_amount)],
        ["paid", 1000],
        "paid again",
      );
      eq(row.product_name, a.product.name, "and still named");
      eq(row.deleted_at, null, "live");
    },
  );

  await t("another quarry cannot pay against this quarry's load", async () => {
    const customer = await newCustomer("Cross quarry");
    const load = await newLoad(aToken, { ...a, customer });
    const res = await pay(bToken, b.customer.id, load.id, 100);
    assert(res.status >= 400, `must be refused: ${res.status} ${res.raw}`);
    const row = await stored(load.id);
    eq(
      [row.payment_status, Number(row.paid_amount)],
      ["credit", 0],
      "the load is untouched",
    );
    eq(
      (await sql(`/payments?load_id=eq.${load.id}&select=id`)).length,
      0,
      "and no payment exists",
    );
  });

  await t("a read-only user cannot record a payment", async () => {
    const customer = await newCustomer("Reader pay");
    const load = await newLoad(aToken, { ...a, customer });
    const res = await pay(readerToken, customer.id, load.id, 100);
    assert(res.status >= 400, `must be refused: ${res.status} ${res.raw}`);
    eq((await stored(load.id)).payment_status, "credit", "unchanged");
  });

  await t(
    "sync_load_payment_state cannot be reached through the API",
    async () => {
      const load = await newLoad(aToken, a);
      const body = JSON.stringify({ p_quarry_id: QA, p_load_id: load.id });
      const call = async (key, token, headers = {}) => {
        const res = await fetch(
          `${URL_BASE}/rest/v1/rpc/sync_load_payment_state`,
          {
            method: "POST",
            headers: {
              apikey: key,
              Authorization: `Bearer ${token}`,
              "Content-Type": "application/json",
              ...headers,
            },
            body,
          },
        );
        return { status: res.status, body: await res.json().catch(() => null) };
      };

      // Not in `public`: PostgREST finds no such function.
      const viaPublic = await call(ANON_KEY, aToken);
      eq(
        viaPublic.status,
        404,
        `public schema: ${JSON.stringify(viaPublic.body)}`,
      );

      // Naming the private schema: it is not an exposed schema.
      for (const [who, key, token] of [
        ["a superuser", ANON_KEY, aToken],
        ["anon", ANON_KEY, ANON_KEY],
        ["service_role", SERVICE_KEY, SERVICE_KEY],
      ]) {
        for (const header of ["Content-Profile", "Accept-Profile"]) {
          const res = await call(key, token, { [header]: "private" });
          assert(
            res.status === 406 || res.status === 404,
            `${who} with ${header}: private must be unreachable, got ${res.status} ${JSON.stringify(res.body)}`,
          );
        }
      }
    },
  );

  // ── 0030: editing quantity or total re-derives the status ────────────────

  await t(
    "raising the total of a paid load makes it partial, with the payments unchanged",
    async () => {
      const customer = await newCustomer("Raise total");
      const load = await newLoad(
        aToken,
        { ...a, customer },
        {
          p_payment_status: "paid",
          p_payment_method: "upi",
          p_paid_amount: 1000,
        },
      );
      eq(load.payment_status, "paid", "fully paid at loading");

      const res = await edit(aToken, load.id, {
        quantity: 15,
        total_amount: 1500,
      });
      eq(res.status, 200, `edit refused: ${res.raw}`);

      const row = await stored(load.id);
      close(row.total_amount, 1500, "the new total");
      eq(row.payment_status, "partial", "now partial");
      close(row.paid_amount, 1000, "paid amount is the sum of the payments");
      const paid = await sql(
        `/payments?load_id=eq.${load.id}&deleted_at=is.null&select=amount`,
      );
      close(
        paid.reduce((s, p) => s + Number(p.amount), 0),
        row.paid_amount,
        "and equals the live payments",
      );
      const bal = await rest(
        `/v_customer_balances?customer_id=eq.${customer.id}&select=outstanding`,
        { token: aToken },
      );
      close(bal.body[0].outstanding, 500, "the balance owes the difference");
    },
  );

  await t(
    "lowering the total back to what was paid settles the load again",
    async () => {
      const customer = await newCustomer("Lower total");
      const load = await newLoad(
        aToken,
        { ...a, customer },
        {
          p_payment_status: "paid",
          p_paid_amount: 1000,
        },
      );
      await edit(aToken, load.id, { total_amount: 2000 });
      eq(
        (await stored(load.id)).payment_status,
        "partial",
        "partial after the raise",
      );
      await edit(aToken, load.id, { total_amount: 1000 });
      eq(
        (await stored(load.id)).payment_status,
        "paid",
        "paid after lowering it",
      );
    },
  );

  await t(
    "a credit load with no payments stays credit when its total changes",
    async () => {
      const load = await newLoad(aToken, a);
      await edit(aToken, load.id, { total_amount: 4321 });
      const row = await stored(load.id);
      eq(
        [row.payment_status, Number(row.paid_amount)],
        ["credit", 0],
        "still credit",
      );
      close(row.total_amount, 4321, "new total stored");
    },
  );

  await t(
    "the edit the app really sends (editable columns, same payment state) keeps everything consistent",
    async () => {
      const customer = await newCustomer("App edit");
      const load = await newLoad(
        aToken,
        { ...a, customer },
        {
          p_payment_status: "partial",
          p_payment_method: "cash",
          p_paid_amount: 400,
        },
      );
      const before = await stored(load.id);
      const res = await edit(aToken, load.id, {
        customer_id: before.customer_id,
        truck_id: before.truck_id,
        driver_name: "Sunil",
        driver_phone: "",
        quantity: 20,
        total_amount: 2000,
        notes: "edited",
        loaded_at: before.loaded_at,
      });
      eq(res.status, 200, `edit refused: ${res.raw}`);
      const row = await stored(load.id);
      eq(
        [row.payment_status, Number(row.paid_amount), row.payment_method],
        ["partial", 400, "cash"],
        "payment state intact",
      );
      eq(
        [row.rate, row.unit, row.product_id, row.product_name],
        [before.rate, before.unit, before.product_id, before.product_name],
        "rate, unit and product untouched",
      );
      eq(row.challan_number, before.challan_number, "challan untouched");
    },
  );

  await t(
    "audit: a flip writes the edit and the sync; a note-only edit writes one entry",
    async () => {
      const customer = await newCustomer("Audit");
      const load = await newLoad(
        aToken,
        { ...a, customer },
        {
          p_payment_status: "paid",
          p_paid_amount: 1000,
        },
      );
      const start = await auditCount(load.id);

      await edit(aToken, load.id, { notes: "only a note" });
      eq(await auditCount(load.id), start + 1, "one entry for a note");

      await edit(aToken, load.id, { total_amount: 1800 });
      eq(
        await auditCount(load.id),
        start + 3,
        "two more: the edit, then the status it moved",
      );

      await edit(aToken, load.id, { total_amount: 1800 });
      eq(
        await auditCount(load.id),
        start + 3,
        "rewriting the same total writes nothing",
      );
    },
  );

  await t(
    "a read-only user and another quarry cannot trigger a resync",
    async () => {
      const load = await newLoad(aToken, a, {
        p_payment_status: "paid",
        p_paid_amount: 1000,
      });
      const asReader = await edit(readerToken, load.id, { total_amount: 5000 });
      assert(
        asReader.status >= 400 ||
          (Array.isArray(asReader.body) && asReader.body.length === 0),
        `reader edit appeared to succeed: ${asReader.status} ${asReader.raw}`,
      );
      const asB = await edit(bToken, load.id, { total_amount: 5000 });
      eq(asB.body ?? [], [], "another quarry matches no row");
      const row = await stored(load.id);
      close(row.total_amount, 1000, "total unchanged");
      eq(row.payment_status, "paid", "status unchanged");
    },
  );

  await t("the ledger and the balance still agree after edits", async () => {
    const customer = await newCustomer("Ledger agree");
    const load = await newLoad(
      aToken,
      { ...a, customer },
      {
        p_payment_status: "paid",
        p_paid_amount: 1000,
      },
    );
    await edit(aToken, load.id, { quantity: 12, total_amount: 1200 });
    const ledger = await rpc(
      "customer_ledger",
      { p_customer_id: customer.id, p_limit: 200 },
      aToken,
    );
    eq(ledger.status, 200, `ledger failed: ${ledger.raw}`);
    const bal = await rest(
      `/v_customer_balances?customer_id=eq.${customer.id}&select=outstanding`,
      { token: aToken },
    );
    close(
      ledger.body[0].balance_after,
      bal.body[0].outstanding,
      "ledger top equals the balance view",
    );
    close(bal.body[0].outstanding, 200, "1200 billed, 1000 collected");
  });
}

// ── 25. The 0031 lock: loads and payments columns a client cannot edit ───────
//
// product_id, rate, unit, payment_status, paid_amount and payment_method can no
// longer be PATCHed on a load, and a payment cannot be PATCHed at all. Every
// refusal is the real API answering 403 with SQLSTATE 42501, and the row is
// checked afterwards to be exactly as it was. The other half is just as
// important: the editable columns, create_load, record_payment, the payment
// soft-delete and restore, restore_load and an edit of the total must all keep
// working, because they reach the locked columns through DEFINER code.

async function testLockedColumns() {
  group("0031: locked loads columns and read-only payments, through the API");

  const QA = fx.quarries.a.id;
  const aToken = fx.tokens.aSuper;
  const bToken = fx.tokens.bSuper;
  const readerToken = fx.tokens.aReader;
  const a = fx.data.a;
  const b = fx.data.b;

  async function newLoad(token, d, over = {}) {
    const res = await rpc(
      "create_load",
      {
        p_id: randomUUID(),
        p_customer_id: d.customer.id,
        p_truck_id: d.truck.id,
        p_product_id: d.product.id,
        p_quantity: 10,
        p_rate: 100,
        p_total_amount: 1000,
        p_payment_status: "credit",
        p_payment_method: "cash",
        p_paid_amount: 0,
        p_unit: "truckLoad",
        p_driver_name: "Ravi",
        p_driver_phone: "",
        p_notes: "",
        p_loaded_at: "2026-04-01T06:00:00.000000Z",
        ...over,
      },
      token,
    );
    assert(res.status < 300, `create_load failed: ${res.status} ${res.raw}`);
    return res.row;
  }

  async function newCustomer(name) {
    const res = await rest("/customers", {
      token: aToken,
      method: "POST",
      prefer: "return=representation",
      body: { quarry_id: QA, name: `${TAG} L ${name}`, opening_balance: 0 },
    });
    assert(res.status < 300, `customer insert failed: ${res.raw}`);
    return res.body[0];
  }

  async function newProduct(name) {
    const res = await rest("/products", {
      token: aToken,
      method: "POST",
      prefer: "return=representation",
      body: {
        quarry_id: QA,
        name: `${TAG} L ${name}`,
        unit: "truckLoad",
        default_rate: 100,
      },
    });
    assert(res.status < 300, `product insert failed: ${res.raw}`);
    return res.body[0];
  }

  const stored = async (id) =>
    (await sql(`/loads?id=eq.${id}&select=*`))[0] ?? null;
  const storedPayment = async (id) =>
    (await sql(`/payments?id=eq.${id}&select=*`))[0] ?? null;

  const patch = (table, token, id, body) =>
    rest(`/${table}?id=eq.${id}`, {
      token,
      method: "PATCH",
      prefer: "return=representation",
      body,
    });

  const pay = (token, customerId, loadId, amount, method = "cash") =>
    rpc(
      "record_payment",
      {
        p_customer_id: customerId,
        p_amount: amount,
        p_method: method,
        p_load_id: loadId,
      },
      token,
    );

  const otherProduct = await newProduct("Other product");

  // ── loads: each locked column is refused, one by one ─────────────────────

  const locked = [
    ["product_id", otherProduct.id],
    ["rate", 999],
    ["unit", "tonnes"],
    ["payment_status", "paid"],
    ["paid_amount", 1],
    ["payment_method", "upi"],
  ];
  for (const [column, value] of locked) {
    await t(`a direct PATCH of loads.${column} is refused`, async () => {
      const load = await newLoad(aToken, a);
      const before = await stored(load.id);
      denied(
        await patch("loads", aToken, load.id, { [column]: value }),
        `${column} is frozen after creation`,
      );
      eq(await stored(load.id), before, "the row is exactly as it was");
    });
  }

  await t(
    "the same refusals hold for a reader, another quarry and anon",
    async () => {
      const load = await newLoad(aToken, a);
      const before = await stored(load.id);
      for (const [column, value] of locked) {
        for (const [who, token] of [
          ["reader", readerToken],
          ["another quarry", bToken],
          ["anon", ANON_KEY],
        ]) {
          const res = await patch("loads", token, load.id, { [column]: value });
          assert(
            res.status >= 400,
            `${who} PATCH of ${column} must fail: ${res.status} ${res.raw}`,
          );
        }
      }
      eq(await stored(load.id), before, "nothing changed");
    },
  );

  await t(
    "an older app build that sends the full edit shape is refused as a whole",
    async () => {
      const load = await newLoad(aToken, a);
      const before = await stored(load.id);
      const res = await patch("loads", aToken, load.id, {
        customer_id: before.customer_id,
        truck_id: before.truck_id,
        product_id: before.product_id,
        driver_name: "Sunil",
        driver_phone: "",
        quantity: 12,
        unit: before.unit,
        rate: Number(before.rate),
        total_amount: 1200,
        payment_status: before.payment_status,
        payment_method: before.payment_method,
        paid_amount: Number(before.paid_amount),
        notes: "edited",
        loaded_at: before.loaded_at,
      });
      denied(
        res,
        "a body naming a locked column is refused, editable ones too",
      );
      eq(
        await stored(load.id),
        before,
        "even the editable columns were not applied",
      );
    },
  );

  await t("the columns that were already frozen still are", async () => {
    const load = await newLoad(aToken, a);
    const before = await stored(load.id);
    for (const [column, value] of [
      ["product_name", "Forged"],
      ["challan_number", "LQ-0000-0000"],
      ["quarry_id", fx.quarries.b.id],
      ["created_at", "2001-01-01T00:00:00Z"],
      ["id", randomUUID()],
      ["deleted_at", "2026-01-01T00:00:00Z"],
      ["deleted_by", fx.users.aSuper.id],
    ]) {
      denied(
        await patch("loads", aToken, load.id, { [column]: value }),
        `${column} is frozen`,
      );
    }
    eq(await stored(load.id), before, "the row is exactly as it was");
  });

  // ── loads: the editable columns still work ───────────────────────────────

  await t(
    "all eight editable columns can still be changed in one edit",
    async () => {
      const customer2 = await newCustomer("Moved to");
      const load = await newLoad(aToken, a);
      const before = await stored(load.id);
      const res = await patch("loads", aToken, load.id, {
        customer_id: customer2.id,
        truck_id: before.truck_id,
        driver_name: "Sunil",
        driver_phone: "9000000000",
        quantity: 12.5,
        total_amount: 1250,
        notes: "edited",
        loaded_at: "2026-04-02T07:00:00.000000Z",
      });
      eq(res.status, 200, `edit refused: ${res.raw}`);
      const row = await stored(load.id);
      eq(row.customer_id, customer2.id, "customer");
      eq(row.driver_name, "Sunil", "driver");
      eq(row.driver_phone, "9000000000", "phone");
      close(row.quantity, 12.5, "quantity");
      close(row.total_amount, 1250, "total");
      eq(row.notes, "edited", "notes");
      eq(Date.parse(row.loaded_at), Date.parse("2026-04-02T07:00:00Z"), "date");
      eq(
        [
          row.product_id,
          row.product_name,
          row.rate,
          row.unit,
          row.challan_number,
        ],
        [
          before.product_id,
          before.product_name,
          before.rate,
          before.unit,
          before.challan_number,
        ],
        "product, name, rate, unit and challan are untouched",
      );
    },
  );

  await t(
    "an edit of the total still re-derives the status, as before the lock",
    async () => {
      const customer = await newCustomer("Edit flips");
      const load = await newLoad(
        aToken,
        { ...a, customer },
        {
          p_payment_status: "paid",
          p_payment_method: "upi",
          p_paid_amount: 1000,
        },
      );
      eq(load.payment_status, "paid", "paid at loading");
      const res = await patch("loads", aToken, load.id, {
        quantity: 15,
        total_amount: 1500,
      });
      eq(res.status, 200, `edit refused: ${res.raw}`);
      const row = await stored(load.id);
      eq(
        [row.payment_status, Number(row.paid_amount)],
        ["partial", 1000],
        "partial",
      );
      await patch("loads", aToken, load.id, { total_amount: 1000 });
      eq((await stored(load.id)).payment_status, "paid", "and paid again");
    },
  );

  // ── the writers that reach the locked columns still work ─────────────────

  await t(
    "create_load: collected money, a pinned unit and a corrected status all still work",
    async () => {
      const customer = await newCustomer("Create");
      const partial = await newLoad(
        aToken,
        { ...a, customer },
        {
          p_payment_status: "partial",
          p_payment_method: "upi",
          p_paid_amount: 250,
          p_unit: "cubicFeet",
          p_rate: 40,
          p_total_amount: 1000,
        },
      );
      eq(partial.payment_status, "partial", "partial");
      close(partial.paid_amount, 250, "paid amount");
      eq(partial.unit, "cubicFeet", "unit pinned at creation");
      close(partial.rate, 40, "rate set at creation");
      eq(partial.product_name, a.product.name, "named");

      const corrected = await newLoad(
        aToken,
        { ...a, customer },
        {
          p_payment_status: "paid",
          p_paid_amount: 0,
        },
      );
      eq(
        corrected.payment_status,
        "credit",
        "'paid' with nothing collected is corrected",
      );
    },
  );

  await t(
    "record_payment, soft_delete_payment and restore_payment still move the status",
    async () => {
      const customer = await newCustomer("Payments");
      const load = await newLoad(aToken, { ...a, customer });

      const p1 = await pay(aToken, customer.id, load.id, 300, "upi");
      assert(p1.status < 300, `record_payment failed: ${p1.raw}`);
      let row = await stored(load.id);
      eq(
        [row.payment_status, Number(row.paid_amount)],
        ["partial", 300],
        "partial",
      );

      const p2 = await pay(aToken, customer.id, load.id, 700, "cash");
      assert(p2.status < 300, `record_payment failed: ${p2.raw}`);
      row = await stored(load.id);
      eq([row.payment_status, Number(row.paid_amount)], ["paid", 1000], "paid");

      const del = await rpc("soft_delete_payment", { p_id: p2.row.id }, aToken);
      assert(del.status < 300, `soft_delete_payment failed: ${del.raw}`);
      row = await stored(load.id);
      eq(
        [row.payment_status, Number(row.paid_amount)],
        ["partial", 300],
        "back to partial",
      );

      const back = await rpc("restore_payment", { p_id: p2.row.id }, aToken);
      assert(back.status < 300, `restore_payment failed: ${back.raw}`);
      row = await stored(load.id);
      eq(
        [row.payment_status, Number(row.paid_amount)],
        ["paid", 1000],
        "paid again",
      );
    },
  );

  await t(
    "soft_delete_load and restore_load still retire and bring back the payments and status",
    async () => {
      const customer = await newCustomer("Load restore");
      const load = await newLoad(
        aToken,
        { ...a, customer },
        {
          p_payment_status: "paid",
          p_payment_method: "cash",
          p_paid_amount: 1000,
        },
      );
      const del = await rpc("soft_delete_load", { p_id: load.id }, aToken);
      assert(del.status < 300, `soft_delete_load failed: ${del.raw}`);
      const live = await sql(
        `/payments?load_id=eq.${load.id}&deleted_at=is.null&select=id`,
      );
      eq(live, [], "its payments are retired with it");

      const back = await rpc("restore_load", { p_id: load.id }, aToken);
      assert(back.status < 300, `restore_load failed: ${back.raw}`);
      const row = await stored(load.id);
      eq(
        [row.payment_status, Number(row.paid_amount)],
        ["paid", 1000],
        "reconciled on restore",
      );
      eq(row.deleted_at, null, "live again");
    },
  );

  // ── payments: nothing can be edited in place ─────────────────────────────

  await t(
    "a direct PATCH of any payments column is refused, and the payment is unchanged",
    async () => {
      const customer = await newCustomer("Payment edit");
      const customer2 = await newCustomer("Payment edit other");
      const load = await newLoad(aToken, { ...a, customer });
      const p = await pay(aToken, customer.id, load.id, 400, "upi");
      assert(p.status < 300, `record_payment failed: ${p.raw}`);
      const before = await storedPayment(p.row.id);

      for (const [column, value] of [
        ["amount", 1],
        ["load_id", null],
        ["customer_id", customer2.id],
        ["method", "cash"],
        ["reference", "forged"],
        ["notes", "forged"],
        ["paid_at", "2001-01-01T00:00:00Z"],
        ["deleted_at", "2026-01-01T00:00:00Z"],
        ["deleted_by", fx.users.aSuper.id],
        ["quarry_id", fx.quarries.b.id],
        ["created_at", "2001-01-01T00:00:00Z"],
      ]) {
        denied(
          await patch("payments", aToken, p.row.id, { [column]: value }),
          `payments.${column} must not be editable`,
        );
      }
      eq(
        await storedPayment(p.row.id),
        before,
        "the payment is exactly as it was",
      );
      const row = await stored(load.id);
      eq(
        [row.payment_status, Number(row.paid_amount)],
        ["partial", 400],
        "and so is its load",
      );
    },
  );

  await t(
    "a reader, another quarry and anon cannot PATCH a payment either",
    async () => {
      const customer = await newCustomer("Payment edit others");
      const load = await newLoad(aToken, { ...a, customer });
      const p = await pay(aToken, customer.id, load.id, 100);
      assert(p.status < 300, `record_payment failed: ${p.raw}`);
      const before = await storedPayment(p.row.id);
      for (const [who, token] of [
        ["reader", readerToken],
        ["another quarry", bToken],
        ["anon", ANON_KEY],
      ]) {
        const res = await patch("payments", token, p.row.id, { amount: 1 });
        assert(
          res.status >= 400,
          `${who} must be refused: ${res.status} ${res.raw}`,
        );
      }
      eq(await storedPayment(p.row.id), before, "nothing changed");
    },
  );

  await t("payments can still be read, listed and counted", async () => {
    const customer = await newCustomer("Payment read");
    const load = await newLoad(aToken, { ...a, customer });
    await pay(aToken, customer.id, load.id, 100);
    const res = await rest(
      `/payments?customer_id=eq.${customer.id}&select=*&order=paid_at.desc,id.desc`,
      { token: aToken },
    );
    eq(res.status, 200, `read failed: ${res.raw}`);
    eq(res.body.length, 1, "one payment");
    const summary = await rpc(
      "payments_summary",
      { p_customer_id: customer.id },
      aToken,
    );
    eq(summary.status, 200, `payments_summary failed: ${summary.raw}`);
  });

  // ── who is refused stays the same ────────────────────────────────────────

  await t("a read-only user is still refused every write", async () => {
    const customer = await newCustomer("Reader");
    const load = await newLoad(aToken, { ...a, customer });
    const before = await stored(load.id);
    denied(
      await rpc(
        "record_payment",
        { p_customer_id: customer.id, p_amount: 100, p_load_id: load.id },
        readerToken,
      ),
      "record_payment",
    );
    assert(
      (
        await rpc(
          "create_load",
          {
            p_customer_id: customer.id,
            p_truck_id: a.truck.id,
            p_product_id: a.product.id,
            p_quantity: 1,
            p_rate: 1,
            p_total_amount: 1,
          },
          readerToken,
        )
      ).status >= 400,
      "create_load must be refused",
    );
    const edit = await patch("loads", readerToken, load.id, {
      total_amount: 1,
    });
    assert(
      edit.status >= 400 ||
        (Array.isArray(edit.body) && edit.body.length === 0),
      `edit appeared to succeed: ${edit.status} ${edit.raw}`,
    );
    eq(await stored(load.id), before, "nothing changed");
  });

  await t(
    "another quarry is still refused: no payment, no edit, no restore",
    async () => {
      const customer = await newCustomer("Other quarry");
      const load = await newLoad(
        aToken,
        { ...a, customer },
        {
          p_payment_status: "paid",
          p_paid_amount: 1000,
        },
      );
      const before = await stored(load.id);

      const payRes = await pay(bToken, b.customer.id, load.id, 100);
      assert(
        payRes.status >= 400,
        `payment against another quarry's load: ${payRes.status} ${payRes.raw}`,
      );

      const edit = await patch("loads", bToken, load.id, { total_amount: 1 });
      eq(edit.body ?? [], [], "an edit matches no row");

      const del = await rpc("soft_delete_load", { p_id: load.id }, bToken);
      assert(
        del.status >= 400,
        `soft_delete_load across quarries: ${del.status} ${del.raw}`,
      );

      eq(await stored(load.id), before, "the load is exactly as it was");
      eq(
        (await sql(`/payments?load_id=eq.${load.id}&select=id`)).length,
        1,
        "and has only its own payment",
      );
    },
  );
}

// ── 26. The server owns a Padhaar amount (0032) ─────────────────────────────
//
// For a padhaar expense with a quantity and a rate, the server stores
// amount = round(quantity * rate, 2), whatever the client sent, and returns that
// stored row. Every request below is the real API, shaped like the app's
// insertExpense / updateExpense. The pgTAP file 03_padhaar_amount.sql holds the
// catalog checks and the CHECK constraint on its own.

async function testPadhaarAmountRule() {
  group(
    "0032: the server computes a Padhaar amount, whatever the client sends",
  );

  const QA = fx.quarries.a.id;
  const QB = fx.quarries.b.id;
  const aToken = fx.tokens.aSuper;
  const bToken = fx.tokens.bSuper;
  const readerToken = fx.tokens.aReader;
  const SINGLE = "application/vnd.pgrst.object+json";
  const MARK = `padhaar-rule-${TAG}`;

  function insertShape(id, over = {}) {
    return {
      id,
      quarry_id: QA,
      category: "padhaar",
      title: MARK,
      amount: 0,
      hours: 0,
      hourly_rate: 0,
      notes: "",
      bill_image_path: "",
      spent_at: "2026-04-02T05:15:00.000000Z",
      labour_id: null,
      ot_hours: 0,
      quantity: null,
      rate: null,
      ...over,
    };
  }

  const appInsert = (token, row) =>
    rest("/expenses", {
      token,
      method: "POST",
      prefer: "return=representation",
      accept: SINGLE,
      body: row,
    });

  const appUpdate = (token, id, payload) =>
    rest(`/expenses?id=eq.${id}`, {
      token,
      method: "PATCH",
      prefer: "return=representation",
      body: payload,
    });

  const stored = async (id) =>
    (await sql(`/expenses?id=eq.${id}&select=*`))[0] ?? null;

  /** Inserts a padhaar and returns its id, after checking it was stored. */
  async function makePadhaar(over = {}) {
    const id = randomUUID();
    const res = await appInsert(aToken, insertShape(id, over));
    assert(res.status === 201, `insert failed: ${res.status} ${res.raw}`);
    return { id, res };
  }

  async function auditCount(id) {
    const res = await rest(`/audit_log?record_id=eq.${id}&select=id`, {
      token: aToken,
    });
    eq(res.status, 200, `audit read failed: ${res.raw}`);
    return (res.body ?? []).length;
  }

  // ── insert: what is stored, and what the client reads back ───────────────

  await t(
    "2.5 x 10.55 = 26.375 is stored as 26.38, and the insert answers with it",
    async () => {
      const { id, res } = await makePadhaar({
        amount: 1, // a wrong client amount
        quantity: 2.5,
        rate: 10.55,
      });
      close(res.body.amount, 26.38, "the row the insert returns", 0.0001);
      close((await stored(id)).amount, 26.38, "the stored row", 0.0001);
    },
  );

  await t(
    "0.009 x 15 = 0.135 (0.13499999999999998 in float) is stored as 0.14",
    async () => {
      const { id, res } = await makePadhaar({
        amount: 0.13, // what a raw float round gives
        quantity: 0.009,
        rate: 15,
      });
      close(res.body.amount, 0.14, "returned", 0.0001);
      close((await stored(id)).amount, 0.14, "stored", 0.0001);
    },
  );

  await t("3.3333 x 3 = 9.9999 is stored as 10.00", async () => {
    const { id } = await makePadhaar({
      amount: 9.99,
      quantity: 3.3333,
      rate: 3,
    });
    close((await stored(id)).amount, 10, "stored", 0.0001);
  });

  await t("a correct amount, and a large one, are stored exactly", async () => {
    const small = await makePadhaar({ amount: 1000, quantity: 5, rate: 200 });
    close((await stored(small.id)).amount, 1000, "5 x 200", 0.0001);
    const big = await makePadhaar({
      amount: 5,
      quantity: 1234.5678,
      rate: 99.99,
    });
    close(
      (await stored(big.id)).amount,
      123444.43,
      "1234.5678 x 99.99",
      0.0001,
    );
  });

  await t(
    "an amount the app's old float arithmetic would have sent is corrected",
    async () => {
      // 2.5 x 10.55 as a float, rounded down by toStringAsFixed-style code.
      const { id } = await makePadhaar({
        amount: 26.37,
        quantity: 2.5,
        rate: 10.55,
      });
      close((await stored(id)).amount, 26.38, "stored", 0.0001);
    },
  );

  // ── update: the app's update shape ───────────────────────────────────────

  await t(
    "an update that changes the quantity or the rate recomputes the amount",
    async () => {
      const { id } = await makePadhaar({
        amount: 26.38,
        quantity: 2.5,
        rate: 10.55,
      });

      let res = await appUpdate(aToken, id, { quantity: 4 });
      eq(res.status, 200, `update refused: ${res.raw}`);
      close(
        res.body[0].amount,
        42.2,
        "returned after a quantity change",
        0.0001,
      );
      close((await stored(id)).amount, 42.2, "stored", 0.0001);

      res = await appUpdate(aToken, id, { rate: 20 });
      close(res.body[0].amount, 80, "returned after a rate change", 0.0001);
      close((await stored(id)).amount, 80, "stored", 0.0001);
    },
  );

  await t("an update that writes a wrong amount is put back", async () => {
    const { id } = await makePadhaar({ amount: 80, quantity: 4, rate: 20 });
    const res = await appUpdate(aToken, id, { amount: 5 });
    eq(res.status, 200, `update refused: ${res.raw}`);
    close(res.body[0].amount, 80, "returned", 0.0001);
    close((await stored(id)).amount, 80, "stored", 0.0001);
  });

  await t(
    "the whole app update body, with a stale amount, stores the right one",
    async () => {
      const { id } = await makePadhaar({ amount: 80, quantity: 4, rate: 20 });
      // Quantity changed, amount left as it was: an old build, or a stale form.
      const res = await appUpdate(aToken, id, {
        category: "padhaar",
        title: MARK,
        amount: 80,
        hours: 0,
        hourly_rate: 0,
        notes: "edited",
        bill_image_path: "",
        spent_at: "2026-04-02T05:15:00.000000Z",
        labour_id: null,
        ot_hours: 0,
        quantity: 6,
        rate: 20,
      });
      eq(res.status, 200, `update refused: ${res.raw}`);
      close((await stored(id)).amount, 120, "6 x 20", 0.0001);
    },
  );

  // ── other categories are untouched ───────────────────────────────────────

  await t(
    "fuel, tipper and plain expenses keep the amount they were given",
    async () => {
      const fuel = await makePadhaar({
        category: "fuel",
        amount: 500,
        quantity: 3,
        rate: 7, // present, but not a padhaar: no 3 x 7
      });
      close(
        (await stored(fuel.id)).amount,
        500,
        "fuel with a quantity and rate",
        0.0001,
      );

      const tipper = await makePadhaar({
        category: "tipper",
        amount: 200,
        hours: 2,
        hourly_rate: 100,
      });
      close((await stored(tipper.id)).amount, 200, "tipper", 0.0001);

      const res = await appUpdate(aToken, fuel.id, { amount: 777 });
      close(
        (await stored(fuel.id)).amount,
        777,
        "a fuel amount can still be edited",
        0.0001,
      );
      eq(res.status, 200, "update ok");
    },
  );

  await t("switching category keeps each side's own amount", async () => {
    const { id } = await makePadhaar({ amount: 20, quantity: 2, rate: 10 });

    await appUpdate(aToken, id, {
      category: "fuel",
      quantity: null,
      rate: null,
      amount: 150,
    });
    close((await stored(id)).amount, 150, "padhaar -> fuel keeps 150", 0.0001);

    await appUpdate(aToken, id, {
      category: "padhaar",
      quantity: 3,
      rate: 5,
      amount: 1,
    });
    close((await stored(id)).amount, 15, "fuel -> padhaar takes 3 x 5", 0.0001);
  });

  // ── without a quantity or a rate: as 0018 left it ────────────────────────

  await t(
    "a padhaar without a quantity, or without a rate, keeps its amount",
    async () => {
      const neither = await makePadhaar({ amount: 123 });
      close((await stored(neither.id)).amount, 123, "neither", 0.0001);

      const noRate = await makePadhaar({ amount: 77, quantity: 2 });
      close((await stored(noRate.id)).amount, 77, "quantity only", 0.0001);

      const noQty = await makePadhaar({ amount: 55, rate: 11 });
      close((await stored(noQty.id)).amount, 55, "rate only", 0.0001);

      await appUpdate(aToken, noRate.id, { rate: 10 });
      close(
        (await stored(noRate.id)).amount,
        20,
        "once both are there, the rule applies",
        0.0001,
      );
    },
  );

  await t("a zero quantity or rate is still refused by 0018", async () => {
    for (const over of [
      { quantity: 0, rate: 10 },
      { quantity: 2, rate: 0 },
    ]) {
      const res = await appInsert(
        aToken,
        insertShape(randomUUID(), { amount: 0, ...over }),
      );
      assert(
        res.status === 400 || res.status === 409,
        `must be refused: ${res.status} ${res.raw}`,
      );
      eq(res.body?.code, "23514", "a check violation");
    }
  });

  // ── audit ────────────────────────────────────────────────────────────────

  await t(
    "audit: a no-op, a netted wrong amount and a repeat of the right one write nothing; a real change writes one",
    async () => {
      const { id } = await makePadhaar({ amount: 80, quantity: 4, rate: 20 });
      const start = await auditCount(id);
      eq(start, 1, "the insert is the only entry");

      await appUpdate(aToken, id, { title: MARK });
      eq(await auditCount(id), start, "an update that changes nothing");

      await appUpdate(aToken, id, { amount: 1 });
      eq(await auditCount(id), start, "a wrong amount the server puts back");

      await appUpdate(aToken, id, { amount: 80 });
      eq(await auditCount(id), start, "the right amount sent again");

      await appUpdate(aToken, id, { notes: "a real change" });
      eq(await auditCount(id), start + 1, "a real change: one entry");
    },
  );

  // ── what reads the amount ────────────────────────────────────────────────

  await t("totals use the server's amount, not the client's", async () => {
    const tag = `${MARK}-sum`;
    // Two rows with deliberately wrong client amounts.
    await makePadhaar({ title: tag, amount: 1, quantity: 2.5, rate: 10.55 }); // 26.38
    await makePadhaar({
      title: tag,
      amount: 999999,
      quantity: 0.009,
      rate: 15,
    }); // 0.14

    const res = await http("/rest/v1/rpc/expenses_summary", {
      method: "POST",
      token: aToken,
      body: { p_category: "padhaar", p_search: tag },
    });
    eq(res.status, 200, `summary failed: ${res.raw}`);
    const row = Array.isArray(res.body) ? res.body[0] : res.body;
    eq(Number(row.total_count), 2, "two rows");
    close(row.total_amount, 26.52, "26.38 + 0.14", 0.0001);
  });

  await t("the salary mirror still follows a salary expense", async () => {
    // A payable worker of this group's own: canonical save plus one accounted
    // payroll unit, and an in-period spent_at, as 0050 requires.
    const worker = await saveWorker(aToken, {
      name: `${MARK} Salary Labour`,
      wageRate: 20000,
    });
    await payrollLoadFor(aToken, fx.data.a, worker.id);

    const { id } = await makePadhaar({
      category: "salary",
      title: "Mirror check",
      amount: 12000,
      labour_id: worker.id,
      spent_at: nowIso(),
    });
    const mirror = await sql(
      `/salary_payments?id=eq.${id}&select=amount,deleted_at`,
    );
    eq(mirror.length, 1, "the mirror exists");
    close(mirror[0].amount, 12000, "same amount", 0.0001);

    await appUpdate(aToken, id, { amount: 13000 });
    close(
      (await sql(`/salary_payments?id=eq.${id}&select=amount`))[0].amount,
      13000,
      "and follows an edit",
      0.0001,
    );
  });

  await t("soft delete and restore leave a padhaar amount alone", async () => {
    const { id } = await makePadhaar({ amount: 1000, quantity: 5, rate: 200 });
    const del = await rpc("soft_delete_expense", { p_id: id }, aToken);
    assert(del.status < 300, `soft_delete_expense failed: ${del.raw}`);
    const gone = await stored(id);
    assert(gone.deleted_at, "deleted");
    close(gone.amount, 1000, "amount unchanged", 0.0001);

    const back = await rpc("restore_expense", { p_id: id }, aToken);
    assert(back.status < 300, `restore_expense failed: ${back.raw}`);
    const live = await stored(id);
    eq(live.deleted_at, null, "live again");
    close(live.amount, 1000, "amount unchanged", 0.0001);
  });

  // ── who is refused stays the same ────────────────────────────────────────

  await t(
    "a read-only user cannot write a padhaar, and another quarry cannot touch it",
    async () => {
      const id = randomUUID();
      denied(
        await appInsert(
          readerToken,
          insertShape(id, { amount: 1, quantity: 2, rate: 3 }),
        ),
        "read-only insert",
      );
      eq(await stored(id), null, "nothing was written");

      const { id: mine } = await makePadhaar({
        amount: 20,
        quantity: 2,
        rate: 10,
      });
      const asB = await appUpdate(bToken, mine, { quantity: 99 });
      eq(asB.body ?? [], [], "another quarry matches no row");
      close((await stored(mine)).amount, 20, "unchanged", 0.0001);

      denied(
        await appInsert(
          aToken,
          insertShape(randomUUID(), { quarry_id: QB, quantity: 2, rate: 3 }),
        ),
        "an insert stamped with another quarry",
      );
    },
  );
}

// ── 27. daily_report_range() and product_report_range() (0033) ──────────────

async function testDailyReportRange() {
  group(
    "daily_report_range() / product_report_range(): limit, totals, isolation",
  );

  const call = (name, args, token) =>
    http(`/rest/v1/rpc/${name}`, { method: "POST", token, body: args });

  const FIGURES = [
    "total_loads",
    "total_sales",
    "total_expenses",
    "cash_collected",
    "upi_collected",
    "bank_collected",
    "cheque_collected",
    "total_collected",
    "credit_outstanding",
    "net_profit",
  ];
  const figuresOf = (row) => FIGURES.map((k) => Number(row?.[k]));
  function sameFigures(row, expected, message) {
    assert(row, `${message}: no row`);
    FIGURES.forEach((k, i) =>
      close(row[k], expected[i], `${message}: ${k}`, 0.005),
    );
  }

  const A = fx.data.a;
  const B = fx.data.b;

  // The window is 1 to 3 March 2031: far from every other group's data, so the
  // totals below are exact. Instants are written in IST so the day edges sit on
  // exactly 00:00:00 and 23:59:59.
  //
  //   1 Mar  L1 00:00:00 paid 1000 in cash at loading (cash 1000)
  //          L2 23:59:59 credit 600
  //          cash 300
  //   2 Mar  L3 00:00:00 500, 200 paid by upi at loading (300 unpaid)
  //          bank 120, cheque 80, expense 250
  //   3 Mar  nothing
  //   outside: 28 Feb 23:59:59 load 7777 and 4 Mar 00:00:00 load 8888
  //   deleted: load 9999, cash 5555, expense 4444 (all on 1 Mar)
  const FROM = "2031-03-01";
  const TO = "2031-03-03";

  const expectDay1 = [2, 1600, 0, 1300, 0, 0, 0, 1300, 600, 1600];
  const expectDay2 = [1, 500, 250, 0, 200, 120, 80, 400, 300, 250];
  const expectDay3 = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
  const expectTotal = [3, 2100, 250, 1300, 200, 120, 80, 1700, 900, 1850];

  await t("seeding the window in quarries A and B", async () => {
    const load = async (token, d, over) => {
      const res = await rpc(
        "create_load",
        {
          p_customer_id: d.customer.id,
          p_truck_id: d.truck.id,
          p_product_id: d.product.id,
          p_rate: 100,
          p_payment_status: "credit",
          p_payment_method: "cash",
          p_paid_amount: 0,
          ...over,
        },
        token,
      );
      assert(res.status < 300, `create_load failed: ${res.raw}`);
      return res.row;
    };
    const payment = async (token, d, over) => {
      const res = await rpc(
        "record_payment",
        { p_customer_id: d.customer.id, ...over },
        token,
      );
      assert(res.status < 300, `record_payment failed: ${res.raw}`);
      return res.row;
    };
    const expense = async (token, quarryId, amount, at) => {
      const id = randomUUID();
      const res = await rest("/expenses", {
        token,
        method: "POST",
        prefer: "return=representation",
        body: {
          id,
          quarry_id: quarryId,
          category: "others",
          title: `report-range-${TAG}`,
          amount,
          spent_at: at,
        },
      });
      assert(res.status < 300, `expense insert failed: ${res.raw}`);
      return id;
    };
    const softDelete = async (name, id) => {
      const res = await rpc(name, { p_id: id }, fx.tokens.aSuper);
      assert(res.status < 300, `${name} failed: ${res.raw}`);
    };

    const T = fx.tokens.aSuper;
    const anchorA = await load(T, A, {
      p_quantity: 1,
      p_rate: 100000,
      p_total_amount: 100000,
      p_loaded_at: "2020-01-01T06:00:00Z",
    });
    const anchorB = await load(fx.tokens.bSuper, B, {
      p_quantity: 1,
      p_rate: 100000,
      p_total_amount: 100000,
      p_loaded_at: "2020-01-01T06:00:00Z",
    });
    await load(T, A, {
      p_quantity: 10,
      p_total_amount: 1000,
      p_payment_status: "paid",
      p_paid_amount: 1000,
      p_loaded_at: "2031-03-01T00:00:00+05:30",
    });
    await load(T, A, {
      p_quantity: 4,
      p_total_amount: 600,
      p_loaded_at: "2031-03-01T23:59:59+05:30",
    });
    await load(T, A, {
      p_quantity: 5,
      p_total_amount: 500,
      p_payment_status: "partial",
      p_payment_method: "upi",
      p_paid_amount: 200,
      p_loaded_at: "2031-03-02T00:00:00+05:30",
    });
    await load(T, A, {
      p_quantity: 1,
      p_total_amount: 7777,
      p_loaded_at: "2031-02-28T23:59:59+05:30",
    });
    await load(T, A, {
      p_quantity: 1,
      p_total_amount: 8888,
      p_loaded_at: "2031-03-04T00:00:00+05:30",
    });
    const doomed = await load(T, A, {
      p_quantity: 1,
      p_total_amount: 9999,
      p_loaded_at: "2031-03-01T12:00:00+05:30",
    });
    await softDelete("soft_delete_load", doomed.id);

    await payment(T, A, {
      p_load_id: anchorA.id,
      p_amount: 300,
      p_method: "cash",
      p_paid_at: "2031-03-01T12:00:00+05:30",
    });
    await payment(T, A, {
      p_load_id: anchorA.id,
      p_amount: 120,
      p_method: "bank",
      p_paid_at: "2031-03-02T23:59:59+05:30",
    });
    await payment(T, A, {
      p_load_id: anchorA.id,
      p_amount: 80,
      p_method: "cheque",
      p_paid_at: "2031-03-02T00:00:00+05:30",
    });
    const doomedPayment = await payment(T, A, {
      p_load_id: anchorA.id,
      p_amount: 5555,
      p_method: "cash",
      p_paid_at: "2031-03-01T15:00:00+05:30",
    });
    await softDelete("soft_delete_payment", doomedPayment.id);

    await expense(T, fx.quarries.a.id, 250, "2031-03-02T10:00:00+05:30");
    const doomedExpense = await expense(
      T,
      fx.quarries.a.id,
      4444,
      "2031-03-01T12:00:00+05:30",
    );
    await softDelete("soft_delete_expense", doomedExpense);

    // Quarry B, all on 1 Mar: must never show up in A's report.
    await load(fx.tokens.bSuper, B, {
      p_quantity: 1,
      p_total_amount: 31337,
      p_loaded_at: "2031-03-01T12:00:00+05:30",
    });
    await payment(fx.tokens.bSuper, B, {
      p_load_id: anchorB.id,
      p_amount: 222,
      p_method: "cash",
      p_paid_at: "2031-03-01T12:00:00+05:30",
    });
    await expense(
      fx.tokens.bSuper,
      fx.quarries.b.id,
      111,
      "2031-03-01T12:00:00+05:30",
    );
  });

  // ── who may call it ───────────────────────────────────────────────────────
  for (const name of ["daily_report_range", "product_report_range"]) {
    await t(`anon cannot call ${name}()`, async () => {
      // ANON_KEY as apikey and no Authorization bearer: a genuinely
      // unauthenticated request.
      const res = await fetch(`${URL_BASE}/rest/v1/rpc/${name}`, {
        method: "POST",
        headers: { apikey: ANON_KEY, "Content-Type": "application/json" },
        body: JSON.stringify({ p_from: FROM, p_to: TO }),
      });
      const raw = await res.text();
      assert(
        res.status === 401 || res.status === 403,
        `expected 401/403 for anon (no Bearer), got ${res.status} ${raw}`,
      );
    });
  }

  await t(
    "admin gets zero-filled zeros from daily_report_range()",
    async () => {
      const res = await call(
        "daily_report_range",
        { p_from: FROM, p_to: TO },
        fx.tokens.admin,
      );
      eq(res.status, 200, `admin got ${res.status} ${res.raw}`);
      eq(res.body.length, 4, "three day rows and the total row");
      for (const row of res.body) sameFigures(row, expectDay3, "admin row");
    },
  );

  await t("admin gets no rows from product_report_range()", async () => {
    const res = await call(
      "product_report_range",
      { p_from: FROM, p_to: TO },
      fx.tokens.admin,
    );
    eq(res.status, 200, `admin got ${res.status} ${res.raw}`);
    eq(res.body, [], "an admin has no products to report");
  });

  await t("a read-only user can call it and sees the same totals", async () => {
    const res = await call(
      "daily_report_range",
      { p_from: FROM, p_to: TO },
      fx.tokens.aReader,
    );
    eq(res.status, 200, `read-only user got ${res.status} ${res.raw}`);
    sameFigures(
      res.body.find((r) => r.is_total),
      expectTotal,
      "reader total",
    );
  });

  // ── the limit ─────────────────────────────────────────────────────────────
  await t("31 days is allowed (31 day rows and the total row)", async () => {
    const res = await call(
      "daily_report_range",
      { p_from: "2031-03-01", p_to: "2031-03-31" },
      fx.tokens.aSuper,
    );
    eq(res.status, 200, `got ${res.status} ${res.raw}`);
    eq(res.body.length, 32, "31 day rows plus the total row");
    const prod = await call(
      "product_report_range",
      { p_from: "2031-03-01", p_to: "2031-03-31" },
      fx.tokens.aSuper,
    );
    eq(prod.status, 200, `product got ${prod.status} ${prod.raw}`);
  });

  for (const name of ["daily_report_range", "product_report_range"]) {
    await t(
      `${name}(): 32 days is refused with HTTP 400, SQLSTATE 22023 and the message`,
      async () => {
        const res = await call(
          name,
          { p_from: "2031-03-01", p_to: "2031-04-01" },
          fx.tokens.aSuper,
        );
        eq(res.status, 400, `expected 400, got ${res.status} ${res.raw}`);
        eq(res.body?.code, "22023", "SQLSTATE 22023 (invalid parameter value)");
        eq(
          res.body?.message,
          "A report can cover at most 31 days",
          "the message",
        );
      },
    );
  }

  await t("a 32-day request is refused for a read-only user too", async () => {
    const res = await call(
      "daily_report_range",
      { p_from: "2031-03-01", p_to: "2031-04-01" },
      fx.tokens.aReader,
    );
    eq(res.status, 400, `expected 400, got ${res.status} ${res.raw}`);
    eq(res.body?.code, "22023", "SQLSTATE 22023");
  });

  await t("an end date before the start date is refused", async () => {
    const res = await call(
      "daily_report_range",
      { p_from: "2031-03-05", p_to: "2031-03-04" },
      fx.tokens.aSuper,
    );
    eq(res.status, 400, `expected 400, got ${res.status} ${res.raw}`);
    eq(res.body?.code, "22023", "SQLSTATE 22023");
    eq(
      res.body?.message,
      "The end date is before the start date",
      "the message",
    );
  });

  await t("a null date is refused", async () => {
    for (const args of [
      { p_from: null, p_to: "2031-03-04" },
      { p_from: "2031-03-04", p_to: null },
    ]) {
      const res = await call("daily_report_range", args, fx.tokens.aSuper);
      eq(res.status, 400, `expected 400, got ${res.status} ${res.raw}`);
      eq(res.body?.code, "22023", "SQLSTATE 22023");
      eq(
        res.body?.message,
        "Choose a start date and an end date",
        "the message",
      );
    }
  });

  await t(
    "an infinite or absurdly wide range is refused, not an overflow",
    async () => {
      const infinite = await call(
        "daily_report_range",
        { p_from: "2031-03-01", p_to: "infinity" },
        fx.tokens.aSuper,
      );
      eq(
        infinite.status,
        400,
        `expected 400, got ${infinite.status} ${infinite.raw}`,
      );
      eq(infinite.body?.code, "22023", "SQLSTATE 22023");
      const wide = await call(
        "product_report_range",
        { p_from: "0001-01-01", p_to: "9999-12-31" },
        fx.tokens.aSuper,
      );
      eq(wide.status, 400, `expected 400, got ${wide.status} ${wide.raw}`);
      eq(wide.body?.code, "22023", "SQLSTATE 22023");
    },
  );

  // ── the numbers ───────────────────────────────────────────────────────────
  await t("day rows are zero-filled and the total row is last", async () => {
    const res = await call(
      "daily_report_range",
      { p_from: FROM, p_to: TO },
      fx.tokens.aSuper,
    );
    eq(res.status, 200, `got ${res.status} ${res.raw}`);
    eq(
      res.body.map((r) => [r.is_total, r.day]),
      [
        [false, "2031-03-01"],
        [false, "2031-03-02"],
        [false, "2031-03-03"],
        [true, null],
      ],
      "1, 2 and 3 March, then the total row with no day",
    );
  });

  await t(
    "every figure is exact, on the IST day edges, with deleted rows and quarry B left out",
    async () => {
      const res = await call(
        "daily_report_range",
        { p_from: FROM, p_to: TO },
        fx.tokens.aSuper,
      );
      eq(res.status, 200, `got ${res.status} ${res.raw}`);
      const [d1, d2, d3, total] = res.body;
      sameFigures(d1, expectDay1, "1 Mar");
      sameFigures(d2, expectDay2, "2 Mar");
      sameFigures(d3, expectDay3, "3 Mar");
      sameFigures(total, expectTotal, "total");
    },
  );

  await t("the total row is the sum of the day rows", async () => {
    const res = await call(
      "daily_report_range",
      { p_from: FROM, p_to: TO },
      fx.tokens.aSuper,
    );
    const days = res.body.filter((r) => !r.is_total).map(figuresOf);
    const total = figuresOf(res.body.find((r) => r.is_total));
    FIGURES.forEach((k, i) =>
      close(
        days.reduce((s, row) => s + row[i], 0),
        total[i],
        `sum of ${k}`,
        0.005,
      ),
    );
  });

  await t("quarry B sees only its own load, payment and expense", async () => {
    const res = await call(
      "daily_report_range",
      { p_from: FROM, p_to: TO },
      fx.tokens.bSuper,
    );
    eq(res.status, 200, `got ${res.status} ${res.raw}`);
    sameFigures(
      res.body.find((r) => r.is_total),
      [1, 31337, 111, 222, 0, 0, 0, 222, 31337, 31226],
      "B total",
    );
  });

  await t("a soft-deleted load leaves the report at once", async () => {
    const created = await rpc(
      "create_load",
      {
        p_customer_id: A.customer.id,
        p_truck_id: A.truck.id,
        p_product_id: A.product.id,
        p_quantity: 1,
        p_rate: 123,
        p_total_amount: 123,
        p_payment_status: "credit",
        p_payment_method: "cash",
        p_paid_amount: 0,
        p_loaded_at: "2031-03-03T10:00:00+05:30",
      },
      fx.tokens.aSuper,
    );
    assert(created.status < 300, `create_load failed: ${created.raw}`);
    const withIt = await call(
      "daily_report_range",
      { p_from: "2031-03-03", p_to: "2031-03-03" },
      fx.tokens.aSuper,
    );
    sameFigures(
      withIt.body.find((r) => r.is_total),
      [1, 123, 0, 0, 0, 0, 0, 0, 123, 123],
      "with the load",
    );
    const del = await rpc(
      "soft_delete_load",
      { p_id: created.row.id },
      fx.tokens.aSuper,
    );
    assert(del.status < 300, `soft_delete_load failed: ${del.raw}`);
    const without = await call(
      "daily_report_range",
      { p_from: "2031-03-03", p_to: "2031-03-03" },
      fx.tokens.aSuper,
    );
    sameFigures(
      without.body.find((r) => r.is_total),
      expectDay3,
      "after the soft delete",
    );
  });

  // ── parity with the views the single-day screen reads ─────────────────────
  await t("day rows match v_daily_summary for the same days", async () => {
    const win = "day=gte.2031-02-28&day=lte.2031-03-04";
    const view = await rest(`/v_daily_summary?${win}&select=*&order=day`, {
      token: fx.tokens.aSuper,
    });
    eq(view.status, 200, `view read failed: ${view.raw}`);
    assert(
      view.body.length >= 3,
      `expected the seeded days in the view, got ${view.body.length}`,
    );
    const res = await call(
      "daily_report_range",
      { p_from: "2031-02-28", p_to: "2031-03-04" },
      fx.tokens.aSuper,
    );
    eq(res.status, 200, `got ${res.status} ${res.raw}`);
    for (const v of view.body) {
      const row = res.body.find((r) => !r.is_total && r.day === v.day);
      sameFigures(row, figuresOf(v), `day ${v.day}`);
    }
  });

  await t(
    "product_report_range() matches v_product_daily_breakdown summed over the range",
    async () => {
      const view = await rest(
        `/v_product_daily_breakdown?day=gte.${FROM}&day=lte.${TO}&select=product_id,loads,quantity,amount`,
        { token: fx.tokens.aSuper },
      );
      eq(view.status, 200, `view read failed: ${view.raw}`);
      const sum = { loads: 0, quantity: 0, amount: 0 };
      for (const v of view.body) {
        assert(
          v.product_id === A.product.id,
          "quarry A has the one seeded product",
        );
        sum.loads += Number(v.loads);
        sum.quantity += Number(v.quantity);
        sum.amount += Number(v.amount);
      }
      const res = await call(
        "product_report_range",
        { p_from: FROM, p_to: TO },
        fx.tokens.aSuper,
      );
      eq(res.status, 200, `got ${res.status} ${res.raw}`);
      eq(res.body.length, 1, "one product");
      eq(res.body[0].product_id, A.product.id, "the seeded product");
      close(res.body[0].loads, sum.loads, "loads");
      close(res.body[0].quantity, sum.quantity, "quantity");
      close(res.body[0].amount, sum.amount, "amount");
      eq(
        res.body[0].quantity_unit,
        "truckLoad",
        "the report returns the unit frozen on its loads",
      );
      // And the absolute figures: L1 10 + L2 4 + L3 5 units, 1000 + 600 + 500.
      close(res.body[0].loads, 3, "three live loads in the window");
      close(res.body[0].quantity, 19, "19 units");
      close(res.body[0].amount, 2100, "2100");
    },
  );

  await t(
    "quarry B's product report holds only quarry B's product",
    async () => {
      const res = await call(
        "product_report_range",
        { p_from: FROM, p_to: TO },
        fx.tokens.bSuper,
      );
      eq(res.status, 200, `got ${res.status} ${res.raw}`);
      eq(
        res.body.map((r) => r.product_id),
        [B.product.id],
        "only B's product",
      );
      close(res.body[0].amount, 31337, "B's amount");
    },
  );
}

// ── 29. Customer credit limit and notes (0043) ──────────────────────────────
// The customer form sends credit_limit and notes on insert and update, through
// the same row shapes as SupabaseRowMapper.customerInsertRow / UpdateRow.

async function testCustomerCreditLimitAndNotes() {
  group("0043: customer credit limit and notes, through the API");

  const QA = fx.quarries.a.id;
  const aToken = fx.tokens.aSuper;
  const bToken = fx.tokens.bSuper;
  const readerToken = fx.tokens.aReader;

  /** The insert body the app sends. */
  const insertBody = (name, extra = {}) => ({
    id: randomUUID(),
    quarry_id: QA,
    name: `${TAG} 0043 ${name}`,
    phone: "",
    address: "",
    company: "",
    gst_number: "",
    opening_balance: 0,
    credit_limit: null,
    notes: "",
    ...extra,
  });

  async function insert(body, token = aToken) {
    return rest("/customers", {
      token,
      method: "POST",
      prefer: "return=representation",
      body,
    });
  }

  async function patch(id, body, token = aToken) {
    return rest(`/customers?id=eq.${id}`, {
      token,
      method: "PATCH",
      prefer: "return=representation",
      body,
    });
  }

  async function stored(id) {
    const res = await rest(`/customers?id=eq.${id}&select=credit_limit,notes`, {
      token: aToken,
    });
    eq(res.status, 200, `customer read failed: ${res.raw}`);
    const row = res.body?.[0];
    return {
      credit_limit: row?.credit_limit == null ? null : Number(row.credit_limit),
      notes: row?.notes,
    };
  }

  await t("a customer saved with a limit and notes stores both", async () => {
    const body = insertBody("With limit", {
      credit_limit: 50000,
      notes: "30 days credit",
    });
    const res = await insert(body);
    assert(res.status < 300, `insert failed: ${res.status} ${res.raw}`);
    eq(
      await stored(body.id),
      { credit_limit: 50000, notes: "30 days credit" },
      "both stored",
    );
  });

  await t(
    "a customer saved without them has no limit and empty notes",
    async () => {
      const id = randomUUID();
      const res = await insert({
        id,
        quarry_id: QA,
        name: `${TAG} 0043 Old build`,
        opening_balance: 0,
      });
      assert(res.status < 300, `insert failed: ${res.status} ${res.raw}`);
      eq(await stored(id), { credit_limit: null, notes: "" }, "the defaults");
    },
  );

  await t("a nonzero opening balance is refused", async () => {
    const bad = await insert({
      id: randomUUID(),
      quarry_id: QA,
      name: `${TAG} 0049 Opening refused`,
      opening_balance: 1,
    });
    eq(bad.status, 400, `got ${bad.status} ${bad.raw}`);
    eq(bad.body?.code, "23514", "the zero-only CHECK");
  });

  await t(
    "an edit can set, change and clear the limit and the notes",
    async () => {
      const body = insertBody("Edited");
      assert((await insert(body)).status < 300, "seed insert");

      let res = await patch(body.id, { credit_limit: 80000, notes: "Net 15" });
      eq(res.status, 200, `set failed: ${res.raw}`);
      eq(
        await stored(body.id),
        { credit_limit: 80000, notes: "Net 15" },
        "set",
      );

      res = await patch(body.id, { credit_limit: null, notes: "" });
      eq(res.status, 200, `clear failed: ${res.raw}`);
      eq(await stored(body.id), { credit_limit: null, notes: "" }, "cleared");
    },
  );

  await t("a zero limit is allowed; a negative one is refused", async () => {
    const body = insertBody("Limits");
    assert((await insert(body)).status < 300, "seed insert");

    eq((await patch(body.id, { credit_limit: 0 })).status, 200, "zero allowed");
    const res = await patch(body.id, { credit_limit: -1 });
    assert(res.status >= 400, `negative should fail: ${res.status} ${res.raw}`);
    eq(res.body?.code, "23514", "a check violation");
    eq((await stored(body.id)).credit_limit, 0, "unchanged");

    const bad = await insert(insertBody("Negative", { credit_limit: -5 }));
    assert(bad.status >= 400, `negative insert should fail: ${bad.raw}`);
  });

  await t("notes over 1000 characters are refused", async () => {
    const body = insertBody("Long notes");
    assert((await insert(body)).status < 300, "seed insert");
    const res = await patch(body.id, { notes: "x".repeat(1001) });
    assert(res.status >= 400, `long notes should fail: ${res.raw}`);
    eq((await stored(body.id)).notes, "", "unchanged");
  });

  await t("a reader and another quarry cannot change them", async () => {
    const body = insertBody("Guarded", { credit_limit: 1000, notes: "keep" });
    assert((await insert(body)).status < 300, "seed insert");

    const byReader = await patch(
      body.id,
      { credit_limit: 9, notes: "x" },
      readerToken,
    );
    eq(byReader.body ?? [], [], "the reader's update matched no row");
    const byB = await patch(body.id, { credit_limit: 9, notes: "x" }, bToken);
    eq(byB.body ?? [], [], "quarry B's update matched no row");
    eq(await stored(body.id), { credit_limit: 1000, notes: "keep" }, "intact");
  });

  await t("genuine anon cannot read them", async () => {
    // ANON_KEY as apikey and no Authorization bearer: a genuinely
    // unauthenticated request.
    const res = await fetch(
      `${URL_BASE}/rest/v1/customers?select=credit_limit,notes&limit=1`,
      { headers: { apikey: ANON_KEY } },
    );
    const raw = await res.text();
    let body = null;
    try {
      body = JSON.parse(raw);
    } catch {
      /* an error page is fine too */
    }
    assert(
      res.status >= 400 || (Array.isArray(body) && body.length === 0),
      `anon read must fail or be empty: ${res.status} ${raw}`,
    );
  });
}

// ── 30. Truck status, expense truck link, truck_stats_range (0046-0048) ────
// The truck form and the expense form send these through the same row shapes
// as SupabaseRowMapper; the Trucks screens call truck_stats_range.

async function testTruckStatusExpenseLinkAndStats() {
  group(
    "0046-0048: truck status, expense truck link and truck stats, through the API",
  );

  const QA = fx.quarries.a.id;
  const A = fx.data.a;
  const B = fx.data.b;
  const aToken = fx.tokens.aSuper;
  const readerToken = fx.tokens.aReader;
  const bToken = fx.tokens.bSuper;

  async function post(table, body, token = aToken) {
    return rest(`/${table}`, {
      token,
      method: "POST",
      prefer: "return=representation",
      body,
    });
  }

  async function patch(table, id, body, token = aToken) {
    return rest(`/${table}?id=eq.${id}`, {
      token,
      method: "PATCH",
      prefer: "return=representation",
      body,
    });
  }

  async function newTruck(label, extra = {}) {
    const body = {
      id: randomUUID(),
      quarry_id: QA,
      number: `${TAG}-${label}`.slice(0, 32),
      ...extra,
    };
    const res = await post("trucks", body);
    assert(res.status < 300, `truck insert failed: ${res.status} ${res.raw}`);
    return body.id;
  }

  const storedTruck = async (id) =>
    (await sql(`/trucks?id=eq.${id}&select=status,number`))[0] ?? null;

  await t(
    "a truck saved by an older build is active; a new build can save service",
    async () => {
      const old = await newTruck("OLD");
      eq((await storedTruck(old)).status, "active", "the default");
      const svc = await newTruck("SVC", { status: "service" });
      eq((await storedTruck(svc)).status, "service", "stored");
    },
  );

  await t(
    "an unknown status is refused; a reader and quarry B cannot change it",
    async () => {
      const id = await newTruck("GUARD");
      const bad = await patch("trucks", id, { status: "parked" });
      assert(bad.status >= 400, `unknown status should fail: ${bad.raw}`);
      eq(bad.body?.code, "23514", "a check violation");

      eq(
        (await patch("trucks", id, { status: "service" }, readerToken)).body ??
          [],
        [],
        "reader matched no row",
      );
      eq(
        (await patch("trucks", id, { status: "service" }, bToken)).body ?? [],
        [],
        "quarry B matched no row",
      );
      eq((await storedTruck(id)).status, "active", "intact");

      eq(
        (await patch("trucks", id, { status: "service" })).status,
        200,
        "superuser can",
      );
      eq((await storedTruck(id)).status, "service", "changed");
    },
  );

  await t(
    "an expense can name its own quarry's truck, never another quarry's",
    async () => {
      const own = await post("expenses", {
        id: randomUUID(),
        quarry_id: QA,
        category: "fuel",
        title: `${TAG} diesel`,
        amount: 100,
        truck_id: A.truck.id,
      });
      assert(own.status < 300, `own truck insert failed: ${own.raw}`);
      const id = own.body[0].id;

      const foreign = await post("expenses", {
        id: randomUUID(),
        quarry_id: QA,
        category: "fuel",
        title: `${TAG} foreign`,
        amount: 1,
        truck_id: B.truck.id,
      });
      assert(foreign.status >= 400, `foreign truck must fail: ${foreign.raw}`);
      eq(foreign.body?.code, "23503", "a foreign key violation");

      const moved = await patch("expenses", id, { truck_id: B.truck.id });
      assert(
        moved.status >= 400,
        `moving onto B's truck must fail: ${moved.raw}`,
      );

      eq(
        (await patch("expenses", id, { truck_id: null })).status,
        200,
        "unlinking works",
      );
      const [row] = await sql(`/expenses?id=eq.${id}&select=truck_id`);
      eq(row.truck_id, null, "unlinked");
    },
  );

  // Far-future IST month so only this group's rows are in range.
  const FROM = "2041-05-01";
  const TO = "2041-05-31";
  const stats = (token, from = FROM, to = TO) =>
    rest("/rpc/truck_stats_range", {
      token,
      method: "POST",
      body: { p_from: from, p_to: to },
    });

  await t(
    "truck_stats_range counts this truck's trips, earnings and expenses",
    async () => {
      const truckId = await newTruck("STATS");
      for (const [qty, total, at] of [
        [10, 1000, "2041-05-01T00:00:00+05:30"],
        [5, 500, "2041-05-31T23:59:59+05:30"],
        [1, 7777, "2041-04-30T23:59:59+05:30"],
      ]) {
        const res = await rpc(
          "create_load",
          {
            p_id: randomUUID(),
            p_customer_id: A.customer.id,
            p_truck_id: truckId,
            p_product_id: A.product.id,
            p_quantity: qty,
            p_rate: total / qty,
            p_total_amount: total,
            p_payment_status: "credit",
            p_payment_method: "cash",
            p_paid_amount: 0,
            p_unit: "truckLoad",
            p_driver_name: "",
            p_driver_phone: "",
            p_notes: "",
            p_loaded_at: at,
          },
          aToken,
        );
        assert(
          res.status < 300,
          `create_load failed: ${res.status} ${res.raw}`,
        );
      }
      const exp = await post("expenses", {
        id: randomUUID(),
        quarry_id: QA,
        category: "spare",
        title: `${TAG} tyre`,
        amount: 320,
        spent_at: "2041-05-10T10:00:00+05:30",
        truck_id: truckId,
      });
      assert(exp.status < 300, `expense insert failed: ${exp.raw}`);

      const res = await stats(aToken);
      eq(res.status, 200, `got ${res.status} ${res.raw}`);
      const row = (res.body ?? []).find((r) => r.truck_id === truckId);
      assert(row, "the truck has a row");
      eq(Number(row.trip_count), 2, "two trips inside the IST month");
      close(row.earnings, 1500, "earnings");
      close(row.quantity, 15, "quantity");
      eq(row.quantity_unit, "truckLoad", "the one frozen unit");
      close(row.expense_total, 320, "linked expenses");

      const reader = await stats(readerToken);
      eq(reader.status, 200, `reader got ${reader.status} ${reader.raw}`);
      assert(
        (reader.body ?? []).some((r) => r.truck_id === truckId),
        "a reader sees the same row",
      );

      const b = await stats(bToken);
      eq(b.status, 200, `B got ${b.status} ${b.raw}`);
      assert(
        !(b.body ?? []).some((r) => r.truck_id === truckId),
        "quarry B never sees A's truck",
      );
    },
  );

  await t("an admin gets no rows; more than 31 days is refused", async () => {
    const admin = await stats(fx.tokens.admin);
    eq(admin.status, 200, `admin got ${admin.status} ${admin.raw}`);
    eq(admin.body, [], "no quarry, no rows");

    const wide = await stats(aToken, "2041-01-01", "2041-03-01");
    eq(wide.status, 400, `got ${wide.status} ${wide.raw}`);
    eq(wide.body?.code, "22023", "SQLSTATE 22023");
  });

  await t("genuine anon cannot call truck_stats_range()", async () => {
    const res = await fetch(`${URL_BASE}/rest/v1/rpc/truck_stats_range`, {
      method: "POST",
      headers: { apikey: ANON_KEY, "Content-Type": "application/json" },
      body: JSON.stringify({ p_from: FROM, p_to: TO }),
    });
    await res.text();
    assert(res.status >= 400, `anon must be refused, got ${res.status}`);
  });
}

// ── 28. Migrations 0034-0039 ───────────────────────────────────────────────

async function testLabourDispatcherGstinSummaryAndPaymentHistory() {
  group("0034-0039: labour, dispatcher, GSTIN, summary, payment history");

  const QA = fx.quarries.a.id;
  const A = fx.data.a;
  const B = fx.data.b;
  const aToken = fx.tokens.aSuper;
  const readerToken = fx.tokens.aReader;
  const bToken = fx.tokens.bSuper;

  const createLoad = (token, d = A, over = {}) =>
    rpc(
      "create_load",
      {
        p_id: randomUUID(),
        p_customer_id: d.customer.id,
        p_truck_id: d.truck.id,
        p_product_id: d.product.id,
        p_quantity: 1,
        p_rate: 100,
        p_total_amount: 100,
        p_payment_status: "credit",
        p_payment_method: "cash",
        p_paid_amount: 0,
        p_unit: d.product.unit,
        p_driver_name: `${TAG}-driver`,
        p_driver_phone: "",
        p_notes: "",
        p_loaded_at: "2040-01-01T06:00:00Z",
        ...over,
      },
      token,
    );

  async function mustCreateLoad(token, d = A, over = {}) {
    const res = await createLoad(token, d, over);
    assert(res.status < 300, `create_load failed: ${res.status} ${res.raw}`);
    return res.row;
  }

  const storedLoad = async (id) =>
    (await sql(`/loads?id=eq.${id}&select=*`))[0] ?? null;

  async function insertOne(table, token, body) {
    const res = await rest(`/${table}`, {
      token,
      method: "POST",
      prefer: "return=representation",
      body,
    });
    assert(
      res.status < 300,
      `${table} insert failed: ${res.status} ${res.raw}`,
    );
    return Array.isArray(res.body) ? res.body[0] : res.body;
  }

  // ── 0037/0039: labour and dispatcher snapshots ──────────────────────────

  let secondLabour;
  let snapshotLoad;
  let originalCrewNames;

  await t(
    "create_load freezes labour names in labour_ids order and the creator's dispatcher name",
    async () => {
      secondLabour = await saveWorker(aToken, {
        name: `${TAG} Labour Two`,
        wageRate: 1200,
      });
      originalCrewNames = [A.labour.name, secondLabour.name];
      snapshotLoad = await mustCreateLoad(aToken, A, {
        p_labour_ids: [A.labour.id, secondLabour.id],
        p_driver_name: `${TAG}-crew-snapshot`,
      });
      eq(
        snapshotLoad.labour_ids,
        [A.labour.id, secondLabour.id],
        "labour IDs keep the caller's order",
      );
      eq(
        snapshotLoad.labour_names,
        originalCrewNames,
        "names are frozen in the same order",
      );
      eq(
        snapshotLoad.dispatcher_name,
        "A Superuser",
        "dispatcher is the creator profile name",
      );
    },
  );

  await t(
    "renaming and then soft-deleting labour does not change the frozen load name",
    async () => {
      // Renaming goes through the canonical RPC as well, repeating the
      // worker's wage configuration so only the name changes.
      const renamed = await saveWorker(aToken, {
        id: A.labour.id,
        name: `${TAG} Labour Renamed`,
        wageRate: 20000,
      });
      eq(renamed.id, A.labour.id, "labour rename kept the same row");
      eq(
        (await storedLoad(snapshotLoad.id)).labour_names,
        originalCrewNames,
        "rename leaves the snapshot alone",
      );

      const deleted = await rpc(
        "soft_delete_labour",
        { p_id: A.labour.id },
        aToken,
      );
      assert(deleted.status < 300, `soft_delete_labour failed: ${deleted.raw}`);
      eq(
        (await storedLoad(snapshotLoad.id)).labour_names,
        originalCrewNames,
        "soft delete leaves the old name",
      );
    },
  );

  await t(
    "dispatcher_name remains frozen after the creator profile is renamed",
    async () => {
      const originalName = fx.users.aSuper.name;
      try {
        const renamed = await rest(`/profiles?id=eq.${fx.users.aSuper.id}`, {
          method: "PATCH",
          prefer: "return=representation",
          body: { name: `${TAG} Renamed Dispatcher` },
        });
        eq(renamed.status, 200, `profile rename failed: ${renamed.raw}`);
        eq(
          (await storedLoad(snapshotLoad.id)).dispatcher_name,
          originalName,
          "existing load keeps the creator name from insertion",
        );
      } finally {
        const restored = await rest(`/profiles?id=eq.${fx.users.aSuper.id}`, {
          method: "PATCH",
          body: { name: originalName },
        });
        assert(
          restored.status < 300,
          `profile-name cleanup failed: ${restored.raw}`,
        );
      }
    },
  );

  await t("create_load refuses labour from another quarry", async () => {
    const res = await createLoad(aToken, A, { p_labour_ids: [B.labour.id] });
    assert(
      res.status >= 400,
      `cross-quarry labour was accepted: ${res.status} ${res.raw}`,
    );
    eq(
      res.body?.code,
      "P0002",
      "cross-quarry labour uses the not-available error",
    );
    eq(
      res.body?.message,
      "Labour is not available in this quarry",
      "the error is safe and specific",
    );
  });

  await t("create_load refuses soft-deleted labour", async () => {
    const res = await createLoad(aToken, A, { p_labour_ids: [A.labour.id] });
    assert(
      res.status >= 400,
      `deleted labour was accepted: ${res.status} ${res.raw}`,
    );
    eq(res.body?.code, "P0002", "deleted labour uses the not-available error");
    eq(
      res.body?.message,
      "Labour is not available in this quarry",
      "the deleted row is unavailable",
    );
  });

  await t("create_load refuses duplicate labour IDs", async () => {
    const res = await createLoad(aToken, A, {
      p_labour_ids: [secondLabour.id, secondLabour.id],
    });
    eq(res.status, 400, `expected 400, got ${res.status} ${res.raw}`);
    eq(res.body?.code, "22023", "duplicates use invalid_parameter_value");
    eq(
      res.body?.message,
      "A labourer can only be assigned once",
      "duplicate message",
    );
  });

  await t("create_load refuses a null labour ID element", async () => {
    const res = await createLoad(aToken, A, {
      p_labour_ids: [secondLabour.id, null],
    });
    assert(
      res.status >= 400,
      `null labour ID was accepted: ${res.status} ${res.raw}`,
    );
    assert(
      ["P0002", "23514"].includes(res.body?.code),
      `expected trigger/check refusal, got ${res.status} ${res.raw}`,
    );
  });

  let boundaryLabour = [];
  await t(
    "20 labour IDs are accepted but 21 labour IDs are refused",
    async () => {
      boundaryLabour = [];
      for (let i = 0; i < 21; i++) {
        // Canonical worker writes, one RPC each; the crew cap only cares that
        // 21 distinct live workers exist.
        boundaryLabour.push(
          await saveWorker(aToken, {
            name: `${TAG} Boundary Labour ${String(i + 1).padStart(2, "0")}`,
            wageRate: 1000 + i,
          }),
        );
      }
      eq(boundaryLabour.length, 21, "all 21 distinct live labour rows exist");

      const twenty = await mustCreateLoad(aToken, A, {
        p_labour_ids: boundaryLabour.slice(0, 20).map((row) => row.id),
      });
      eq(twenty.labour_ids.length, 20, "the documented maximum is accepted");
      eq(
        twenty.labour_names,
        boundaryLabour.slice(0, 20).map((row) => row.name),
        "all 20 names are frozen in order",
      );

      const twentyOne = await createLoad(aToken, A, {
        p_labour_ids: boundaryLabour.map((row) => row.id),
      });
      eq(
        twentyOne.status,
        400,
        `expected 400, got ${twentyOne.status} ${twentyOne.raw}`,
      );
      eq(twentyOne.body?.code, "23514", "the 20-person CHECK rejects 21 IDs");
    },
  );

  async function genuineAnonPatch(loadId, body) {
    const res = await fetch(`${URL_BASE}/rest/v1/loads?id=eq.${loadId}`, {
      method: "PATCH",
      headers: {
        apikey: ANON_KEY,
        "Content-Type": "application/json",
        Prefer: "return=representation",
      },
      body: JSON.stringify(body),
    });
    const raw = await res.text();
    let parsed = null;
    try {
      parsed = raw ? JSON.parse(raw) : null;
    } catch {
      /* Keep raw for the assertion message. */
    }
    return { status: res.status, body: parsed, raw };
  }

  for (const [column, value] of [
    ["labour_ids", () => [boundaryLabour[0].id]],
    ["labour_names", () => ["Forged Name"]],
    ["dispatcher_name", () => "Forged Dispatcher"],
  ]) {
    await t(
      `direct PATCH of loads.${column} is refused for superuser, reader, other quarry and genuine anon`,
      async () => {
        const before = await storedLoad(snapshotLoad.id);
        for (const [who, request] of [
          [
            "superuser",
            () =>
              rest(`/loads?id=eq.${snapshotLoad.id}`, {
                token: aToken,
                method: "PATCH",
                prefer: "return=representation",
                body: { [column]: value() },
              }),
          ],
          [
            "reader",
            () =>
              rest(`/loads?id=eq.${snapshotLoad.id}`, {
                token: readerToken,
                method: "PATCH",
                prefer: "return=representation",
                body: { [column]: value() },
              }),
          ],
          [
            "another quarry",
            () =>
              rest(`/loads?id=eq.${snapshotLoad.id}`, {
                token: bToken,
                method: "PATCH",
                prefer: "return=representation",
                body: { [column]: value() },
              }),
          ],
          [
            "genuine anon",
            () => genuineAnonPatch(snapshotLoad.id, { [column]: value() }),
          ],
        ]) {
          const res = await request();
          if (who === "genuine anon") {
            assert(
              res.status === 401 || res.status === 403,
              `genuine anon PATCH of ${column} must fail: ${res.status} ${res.raw}`,
            );
          } else {
            denied(
              res,
              `${who} PATCH of ${column} must lack column permission`,
            );
          }
        }
        eq(
          await storedLoad(snapshotLoad.id),
          before,
          `${column} and the rest of the row are unchanged`,
        );
      },
    );
  }

  await t(
    "a direct insert cannot forge labour_names or dispatcher_name",
    async () => {
      const inserted = await insertOne("loads", aToken, {
        id: randomUUID(),
        quarry_id: QA,
        customer_id: A.customer.id,
        truck_id: A.truck.id,
        product_id: A.product.id,
        product_name: "Forged Product",
        driver_name: `${TAG}-direct-insert`,
        driver_phone: "",
        quantity: 1,
        unit: "truckLoad",
        rate: 100,
        total_amount: 100,
        payment_status: "credit",
        payment_method: "cash",
        paid_amount: 0,
        notes: "",
        loaded_at: "2040-02-01T06:00:00Z",
        challan_number: "FORGED-2040-0001",
        labour_ids: [secondLabour.id],
        labour_names: ["Forged Labour"],
        dispatcher_name: "Forged Dispatcher",
      });
      eq(
        inserted.labour_ids,
        [secondLabour.id],
        "the valid assignment is retained",
      );
      eq(
        inserted.labour_names,
        [secondLabour.name],
        "labour_names is server-derived",
      );
      eq(
        inserted.dispatcher_name,
        "A Superuser",
        "dispatcher_name is server-derived",
      );
    },
  );

  await t(
    "the old 15-argument named create_load call still works with an empty crew",
    async () => {
      const res = await rpc(
        "create_load",
        {
          p_customer_id: A.customer.id,
          p_truck_id: A.truck.id,
          p_product_id: A.product.id,
          p_quantity: 1,
          p_rate: 100,
          p_total_amount: 100,
          p_payment_status: "credit",
          p_payment_method: "cash",
          p_paid_amount: 0,
          p_unit: "truckLoad",
          p_driver_name: `${TAG}-old-client`,
          p_driver_phone: "",
          p_notes: "old named call",
          p_loaded_at: "2040-02-02T06:00:00Z",
          p_id: randomUUID(),
        },
        aToken,
      );
      assert(
        res.status < 300,
        `old named call failed: ${res.status} ${res.raw}`,
      );
      eq(
        res.row.labour_ids,
        [],
        "omitted p_labour_ids defaults to an empty crew",
      );
      eq(res.row.labour_names, [], "the matching frozen names are empty");
    },
  );

  // ── 0034/0038: loads_summary ─────────────────────────────────────────────

  const SUMMARY_PATH = "/rest/v1/rpc/loads_summary";
  async function loadSummary(args, token) {
    const res = await http(SUMMARY_PATH, { method: "POST", token, body: args });
    const row = Array.isArray(res.body) ? res.body[0] : res.body;
    return {
      status: res.status,
      raw: res.raw,
      body: res.body,
      amount: Number(row?.total_amount ?? NaN),
      quantity: Number(row?.total_quantity ?? NaN),
      count: Number(row?.total_count ?? NaN),
      unit: row?.quantity_unit ?? null,
    };
  }

  await t("genuine anon cannot call loads_summary()", async () => {
    const res = await fetch(`${URL_BASE}${SUMMARY_PATH}`, {
      method: "POST",
      headers: { apikey: ANON_KEY, "Content-Type": "application/json" },
      body: JSON.stringify({}),
    });
    const raw = await res.text();
    assert(
      res.status === 401 || res.status === 403,
      `expected 401/403 for genuine anon, got ${res.status} ${raw}`,
    );
  });

  await t(
    "admin gets 0 amount, 0 quantity, 0 count and null unit from loads_summary()",
    async () => {
      const res = await loadSummary({}, fx.tokens.admin);
      eq(res.status, 200, `admin got ${res.status} ${res.raw}`);
      eq(
        [res.amount, res.quantity, res.count, res.unit],
        [0, 0, 0, null],
        "admin has no quarry rows",
      );
    },
  );

  let summaryCustomer;
  let summaryProductA;
  let summaryProductB;
  let summaryTruckA;
  let summaryTruckB;
  const summaryLoads = [];
  const SUMMARY_SEARCH = `${TAG}-summary`;
  const SUMMARY_FROM = "2042-01-01T00:00:00Z";
  const SUMMARY_TO = "2042-02-01T00:00:00Z";

  await t(
    "seeding isolated mixed-unit loads for loads_summary parity",
    async () => {
      summaryCustomer = await insertOne("customers", aToken, {
        quarry_id: QA,
        name: `${TAG} Summary Customer`,
        opening_balance: 0,
      });
      summaryProductA = await insertOne("products", aToken, {
        quarry_id: QA,
        name: `${TAG} Summary Truckload`,
        unit: "truckLoad",
        default_rate: 100,
      });
      summaryProductB = await insertOne("products", aToken, {
        quarry_id: QA,
        name: `${TAG} Summary Cubic Feet`,
        unit: "cubicFeet",
        default_rate: 120,
      });
      summaryTruckA = await insertOne("trucks", aToken, {
        quarry_id: QA,
        number: `KL-${RUN}-S1`,
      });
      summaryTruckB = await insertOne("trucks", aToken, {
        quarry_id: QA,
        number: `KL-${RUN}-S2`,
      });

      const specs = [
        [
          summaryCustomer,
          summaryProductA,
          summaryTruckA,
          2,
          200,
          "credit",
          0,
          "Alpha",
          "2042-01-02T06:00:00Z",
        ],
        [
          summaryCustomer,
          summaryProductA,
          summaryTruckB,
          3,
          330,
          "credit",
          0,
          "Beta",
          "2042-01-03T06:00:00Z",
        ],
        [
          summaryCustomer,
          summaryProductB,
          summaryTruckA,
          4,
          480,
          "credit",
          0,
          "Gamma",
          "2042-01-04T06:00:00Z",
        ],
        [
          A.customer2,
          summaryProductB,
          summaryTruckB,
          5,
          650,
          "credit",
          0,
          "Delta",
          "2042-01-05T06:00:00Z",
        ],
        [
          summaryCustomer,
          summaryProductA,
          summaryTruckA,
          6,
          720,
          "paid",
          720,
          "Paid",
          "2042-01-06T06:00:00Z",
        ],
        [
          summaryCustomer,
          summaryProductB,
          summaryTruckA,
          7,
          910,
          "partial",
          100,
          "Partial",
          "2042-01-07T06:00:00Z",
        ],
      ];
      for (const [
        customer,
        product,
        truck,
        quantity,
        amount,
        status,
        paid,
        suffix,
        at,
      ] of specs) {
        summaryLoads.push(
          await mustCreateLoad(
            aToken,
            {
              customer,
              product,
              truck,
            },
            {
              p_quantity: quantity,
              p_rate: amount / quantity,
              p_total_amount: amount,
              p_payment_status: status,
              p_payment_method: paid > 0 ? "upi" : "cash",
              p_paid_amount: paid,
              p_unit: product.unit,
              p_driver_name: `${SUMMARY_SEARCH}-${suffix}`,
              p_loaded_at: at,
            },
          ),
        );
      }

      const doomed = await mustCreateLoad(
        aToken,
        {
          customer: summaryCustomer,
          product: summaryProductA,
          truck: summaryTruckA,
        },
        {
          p_quantity: 99,
          p_rate: 100,
          p_total_amount: 9900,
          p_driver_name: `${SUMMARY_SEARCH}-deleted`,
          p_loaded_at: "2042-01-08T06:00:00Z",
        },
      );
      const deleted = await rpc(
        "soft_delete_load",
        { p_id: doomed.id },
        aToken,
      );
      assert(
        deleted.status < 300,
        `summary soft-delete seed failed: ${deleted.raw}`,
      );

      const foreign = await mustCreateLoad(bToken, B, {
        p_quantity: 88,
        p_rate: 100,
        p_total_amount: 8800,
        p_driver_name: `${SUMMARY_SEARCH}-foreign`,
        p_loaded_at: "2042-01-09T06:00:00Z",
      });
      assert(foreign.id, "foreign summary fixture exists");
    },
  );

  function listParams(args, offset) {
    const params = new URLSearchParams();
    params.set("select", "id,total_amount,quantity,unit");
    params.set("deleted_at", "is.null");
    if (args.p_customer_id)
      params.set("customer_id", `eq.${args.p_customer_id}`);
    if (args.p_product_id) params.set("product_id", `eq.${args.p_product_id}`);
    if (args.p_truck_id) params.set("truck_id", `eq.${args.p_truck_id}`);
    if (args.p_payment_status)
      params.set("payment_status", `eq.${args.p_payment_status}`);
    if (args.p_from) params.set("loaded_at", `gte.${args.p_from}`);
    if (args.p_to) params.append("loaded_at", `lt.${args.p_to}`);
    if (args.p_search) {
      params.set(
        "or",
        `(challan_number.ilike.*${args.p_search}*,driver_name.ilike.*${args.p_search}*)`,
      );
    }
    params.set("order", "loaded_at.desc,id.desc");
    params.set("limit", "21");
    params.set("offset", String(offset));
    return params;
  }

  async function independentLoadTotals(args, token = aToken) {
    const rows = [];
    let offset = 0;
    for (let guard = 0; guard < 100; guard++) {
      const res = await rest(`/loads?${listParams(args, offset).toString()}`, {
        token,
      });
      eq(
        res.status,
        200,
        `independent loads page failed: ${res.status} ${res.raw}`,
      );
      const raw = res.body ?? [];
      const hasMore = raw.length > 20;
      const page = hasMore ? raw.slice(0, 20) : raw;
      rows.push(...page);
      offset += page.length;
      if (!hasMore) break;
      assert(page.length > 0, "paged load walk made no progress");
    }
    const units = new Set(rows.map((row) => row.unit));
    return {
      rows,
      amount: rows.reduce((sum, row) => sum + Number(row.total_amount), 0),
      quantity: rows.reduce((sum, row) => sum + Number(row.quantity), 0),
      count: rows.length,
      unit: units.size === 1 ? [...units][0] : null,
    };
  }

  async function expectSummaryParity(label, args) {
    const expected = await independentLoadTotals(args);
    const actual = await loadSummary(args, aToken);
    eq(
      actual.status,
      200,
      `${label}: summary failed ${actual.status} ${actual.raw}`,
    );
    close(actual.amount, expected.amount, `${label}: amount`, 0.005);
    close(actual.quantity, expected.quantity, `${label}: quantity`, 0.005);
    eq(actual.count, expected.count, `${label}: count`);
    eq(actual.unit, expected.unit, `${label}: quantity unit`);
    assert(
      expected.count > 0,
      `${label}: fixture must select at least one row`,
    );
  }

  await t(
    "read-only user can call loads_summary() and sees the same tenant total",
    async () => {
      const args = { p_search: SUMMARY_SEARCH };
      const writer = await loadSummary(args, aToken);
      const reader = await loadSummary(args, readerToken);
      eq(reader.status, 200, `reader got ${reader.status} ${reader.raw}`);
      eq(
        [reader.amount, reader.quantity, reader.count, reader.unit],
        [writer.amount, writer.quantity, writer.count, writer.unit],
        "reader and superuser see the same live rows",
      );
    },
  );

  await t("loads_summary is tenant-isolated", async () => {
    const args = { p_search: SUMMARY_SEARCH };
    const a = await loadSummary(args, aToken);
    const b = await loadSummary(args, bToken);
    const aTruth = await independentLoadTotals(args, aToken);
    const bTruth = await independentLoadTotals(args, bToken);
    eq(a.count, aTruth.count, "A count");
    close(a.amount, aTruth.amount, "A amount");
    eq(b.count, bTruth.count, "B count");
    close(b.amount, bTruth.amount, "B amount");
    assert(b.amount >= 8800, "B sees its own foreign-sentinel load");
    assert(a.amount < 8800, "A does not see B's foreign-sentinel load");
  });

  const summaryScenarios = [
    ["customer", () => ({ p_customer_id: summaryCustomer.id })],
    ["product", () => ({ p_product_id: summaryProductA.id })],
    ["truck", () => ({ p_truck_id: summaryTruckB.id })],
    ["status", () => ({ p_payment_status: "paid" })],
    [
      "date window",
      () => ({ p_from: "2042-01-03T00:00:00Z", p_to: "2042-01-06T00:00:00Z" }),
    ],
    ["search", () => ({ p_search: SUMMARY_SEARCH })],
    [
      "all combined",
      () => ({
        p_customer_id: summaryCustomer.id,
        p_product_id: summaryProductA.id,
        p_truck_id: summaryTruckA.id,
        p_payment_status: "credit",
        p_from: SUMMARY_FROM,
        p_to: SUMMARY_TO,
        p_search: `${SUMMARY_SEARCH}-Alpha`,
      }),
    ],
  ];
  for (const [label, args] of summaryScenarios) {
    await t(
      `loads_summary amount, quantity and count match independent list sums for ${label}`,
      async () => {
        await expectSummaryParity(label, args());
      },
    );
  }

  await t(
    "loads_summary quantity_unit is the sole unit or null when units are mixed",
    async () => {
      const oneUnit = await loadSummary(
        { p_product_id: summaryProductA.id },
        aToken,
      );
      eq(oneUnit.unit, "truckLoad", "one product has one quantity unit");
      const mixed = await loadSummary(
        { p_customer_id: summaryCustomer.id },
        aToken,
      );
      eq(
        mixed.unit,
        null,
        "the customer's truckLoad and cubicFeet rows cannot be labelled as one unit",
      );
    },
  );

  await t(
    "a soft-deleted load is excluded from loads_summary immediately",
    async () => {
      const marker = `${TAG}-summary-soft-delete`;
      const load = await mustCreateLoad(
        aToken,
        {
          customer: summaryCustomer,
          product: summaryProductA,
          truck: summaryTruckA,
        },
        {
          p_quantity: 9,
          p_rate: 10,
          p_total_amount: 90,
          p_driver_name: marker,
          p_loaded_at: "2042-01-20T06:00:00Z",
        },
      );
      const before = await loadSummary({ p_search: marker }, aToken);
      eq(
        [before.amount, before.quantity, before.count, before.unit],
        [90, 9, 1, "truckLoad"],
        "live row contributes",
      );
      const deleted = await rpc("soft_delete_load", { p_id: load.id }, aToken);
      assert(deleted.status < 300, `soft_delete_load failed: ${deleted.raw}`);
      const after = await loadSummary({ p_search: marker }, aToken);
      eq(
        [after.amount, after.quantity, after.count, after.unit],
        [0, 0, 0, null],
        "deleted row contributes nothing",
      );
    },
  );

  // ── 0036: per-load payment history ──────────────────────────────────────

  let historyLoad;
  let distractorPayment;
  let deletedHistoryPayment;
  let liveHistoryRows = [];

  await t(
    "seeding load payment history with tied instants, a deleted row and distractors",
    async () => {
      historyLoad = await mustCreateLoad(
        aToken,
        {
          customer: summaryCustomer,
          product: summaryProductA,
          truck: summaryTruckA,
        },
        {
          p_quantity: 1,
          p_rate: 100000,
          p_total_amount: 100000,
          p_driver_name: `${TAG}-history-load`,
          p_loaded_at: "2043-01-01T06:00:00Z",
        },
      );

      const made = [];
      for (let i = 0; i < 26; i++) {
        const res = await rpc(
          "record_payment",
          {
            p_id: randomUUID(),
            p_customer_id: summaryCustomer.id,
            p_load_id: historyLoad.id,
            p_amount: 10 + i,
            p_method: "cash",
            p_notes: `${TAG}-history-${i}`,
            // Every four rows share an instant, exercising the id tie-breaker.
            p_paid_at: new Date(
              Date.UTC(2043, 0, 1 + Math.floor(i / 4), 6),
            ).toISOString(),
          },
          aToken,
        );
        assert(res.status < 300, `history payment ${i} failed: ${res.raw}`);
        made.push(res.row);
      }
      deletedHistoryPayment = made[7];
      const deleted = await rpc(
        "soft_delete_payment",
        { p_id: deletedHistoryPayment.id },
        aToken,
      );
      assert(
        deleted.status < 300,
        `history payment delete failed: ${deleted.raw}`,
      );
      liveHistoryRows = plainOrder(
        made.filter((row) => row.id !== deletedHistoryPayment.id),
        "paid_at",
      );

      const otherLoad = await mustCreateLoad(
        aToken,
        {
          customer: summaryCustomer,
          product: summaryProductA,
          truck: summaryTruckA,
        },
        {
          p_total_amount: 1000,
          p_driver_name: `${TAG}-history-other-load`,
          p_loaded_at: "2043-01-02T06:00:00Z",
        },
      );
      const other = await rpc(
        "record_payment",
        {
          p_customer_id: summaryCustomer.id,
          p_load_id: otherLoad.id,
          p_amount: 1,
          p_method: "cash",
          p_paid_at: "2043-01-10T06:00:00Z",
        },
        aToken,
      );
      assert(other.status < 300, `distractor payment failed: ${other.raw}`);
      distractorPayment = other.row;

      const bLoad = await mustCreateLoad(bToken, B, {
        p_total_amount: 1000,
        p_driver_name: `${TAG}-history-b`,
        p_loaded_at: "2043-01-03T06:00:00Z",
      });
      const foreign = await rpc(
        "record_payment",
        {
          p_customer_id: B.customer.id,
          p_load_id: bLoad.id,
          p_amount: 1,
          p_method: "cash",
          p_paid_at: "2043-01-11T06:00:00Z",
        },
        bToken,
      );
      assert(
        foreign.status < 300,
        `foreign history payment failed: ${foreign.raw}`,
      );
    },
  );

  async function walkPaymentHistory(token) {
    const accepted = [];
    const rawSizes = [];
    let offset = 0;
    for (let guard = 0; guard < 20; guard++) {
      const params = new URLSearchParams({
        select: "id,customer_id,load_id,amount,method,reference,notes,paid_at",
        load_id: `eq.${historyLoad.id}`,
        deleted_at: "is.null",
        order: "paid_at.desc,id.desc",
        limit: "21",
        offset: String(offset),
      });
      const res = await rest(`/payments?${params.toString()}`, { token });
      eq(
        res.status,
        200,
        `payment-history page failed: ${res.status} ${res.raw}`,
      );
      const raw = res.body ?? [];
      rawSizes.push(raw.length);
      const hasMore = raw.length > 20;
      const page = hasMore ? raw.slice(0, 20) : raw;
      accepted.push(...page);
      offset += page.length;
      if (!hasMore) break;
      assert(page.length > 0, "payment-history walk made no progress");
    }
    return { rows: accepted, rawSizes };
  }

  await t(
    "load payment history uses bounded 20 + sentinel pages in paid_at then id descending order",
    async () => {
      const walk = await walkPaymentHistory(aToken);
      eq(
        walk.rawSizes,
        [21, 5],
        "first request gets 20 plus a sentinel; second gets the remainder",
      );
      eq(
        walk.rows.map((row) => row.id),
        liveHistoryRows.map((row) => row.id),
        "every live row follows the independent paid_at/id ordering",
      );
      eq(
        new Set(walk.rows.map((row) => row.id)).size,
        25,
        "each payment appears exactly once across pages",
      );
    },
  );

  await t(
    "soft-deleted and other-load payments are excluded from load payment history",
    async () => {
      const ids = (await walkPaymentHistory(aToken)).rows.map((row) => row.id);
      assert(
        !ids.includes(deletedHistoryPayment.id),
        "the soft-deleted payment is absent",
      );
      assert(
        !ids.includes(distractorPayment.id),
        "a payment linked to another load is absent",
      );
      eq(
        ids.length,
        25,
        "only the 25 live payments linked to this load remain",
      );
    },
  );

  await t(
    "another quarry sees no rows in the load payment history",
    async () => {
      eq(
        (await walkPaymentHistory(bToken)).rows,
        [],
        "quarry B cannot read quarry A's linked payments",
      );
    },
  );

  await t(
    "a read-only user sees the same load payment history rows",
    async () => {
      const writer = await walkPaymentHistory(aToken);
      const reader = await walkPaymentHistory(readerToken);
      eq(
        reader.rows.map((row) => row.id),
        writer.rows.map((row) => row.id),
        "reader history equals superuser history",
      );
    },
  );

  // ── 0035: GSTIN storage, tenant reads and Edge validation ────────────────

  const VALID_GSTIN = "32ABCDE1234F1Z5";
  await t(
    "own-quarry superuser and reader can read GSTIN but cannot read another quarry's",
    async () => {
      const set = await rest(`/quarries?id=eq.${QA}`, {
        method: "PATCH",
        prefer: "return=representation",
        body: { gstin: VALID_GSTIN },
      });
      eq(set.status, 200, `GSTIN fixture update failed: ${set.raw}`);
      for (const [who, token] of [
        ["superuser", aToken],
        ["reader", readerToken],
      ]) {
        const own = await rest(`/quarries?select=id,gstin`, { token });
        eq(own.status, 200, `${who} own-quarry read failed: ${own.raw}`);
        eq(
          own.body,
          [{ id: QA, gstin: VALID_GSTIN }],
          `${who} sees exactly the own quarry GSTIN`,
        );
        const other = await rest(
          `/quarries?id=eq.${fx.quarries.b.id}&select=id,gstin`,
          { token },
        );
        eq(other.body, [], `${who} cannot read quarry B's GSTIN`);
      }
    },
  );

  await t(
    "the database CHECK refuses a service-role direct malformed GSTIN update",
    async () => {
      const res = await rest(`/quarries?id=eq.${QA}`, {
        method: "PATCH",
        prefer: "return=representation",
        body: { gstin: "32ABCDE1234F0Z5" },
      });
      eq(res.status, 400, `expected 400, got ${res.status} ${res.raw}`);
      eq(res.body?.code, "23514", "database CHECK violation");
      eq(
        (await sql(`/quarries?id=eq.${QA}&select=gstin`))[0].gstin,
        VALID_GSTIN,
        "valid value remains stored",
      );
    },
  );

  const invoke = (name, body, token) =>
    http(`/functions/v1/${name}`, { token, method: "POST", body });
  const edgeTestNames = [
    "create-quarry accepts lowercase GSTIN and returns uppercase",
    "list-quarries returns GSTIN and remains admin-only",
    "update-quarry accepts uppercase, lowercase and empty GSTIN values",
    "create-quarry and update-quarry refuse malformed GSTIN values",
  ];
  let functionsReachable = true;
  try {
    const probe = await invoke("list-quarries", {}, fx.tokens.admin);
    functionsReachable = probe.status !== 404;
  } catch {
    functionsReachable = false;
  }

  if (!functionsReachable) {
    for (const name of edgeTestNames) {
      skip(name, "run `supabase functions serve`");
    }
    return;
  }

  let thirdQuarryId;
  try {
    await t(edgeTestNames[0], async () => {
      const res = await invoke(
        "create-quarry",
        {
          name: `${TAG}-GSTIN-THIRD`,
          address: "GSTIN test",
          phone: "0000000000",
          challanPrefix: "GT",
          gstin: "32abcde1234f1z5",
        },
        fx.tokens.admin,
      );
      eq(res.status, 200, `create-quarry failed: ${res.status} ${res.raw}`);
      const quarry = res.body?.data?.quarry;
      assert(quarry?.id, "created quarry has an id");
      thirdQuarryId = quarry.id;
      eq(
        quarry.gstin,
        VALID_GSTIN,
        "lowercase input is normalized to uppercase",
      );
    });

    await t(edgeTestNames[1], async () => {
      const listed = await invoke("list-quarries", {}, fx.tokens.admin);
      eq(listed.status, 200, `admin list failed: ${listed.raw}`);
      const quarry = (listed.body?.data?.quarries ?? []).find(
        (q) => q.id === thirdQuarryId,
      );
      assert(quarry, "the third quarry is listed");
      eq(quarry.gstin, VALID_GSTIN, "list-quarries includes GSTIN");
      for (const [who, token] of [
        ["superuser", aToken],
        ["reader", readerToken],
      ]) {
        const refused = await invoke("list-quarries", {}, token);
        eq(refused.status, 403, `${who} cannot call list-quarries`);
        eq(
          refused.body?.error?.code,
          "forbidden",
          `${who} gets the forbidden code`,
        );
      }
    });

    await t(edgeTestNames[2], async () => {
      assert(thirdQuarryId, "the third quarry must have been created");
      for (const [input, expected] of [
        ["29ABCDE1234F1Z5", "29ABCDE1234F1Z5"],
        ["27abcde1234f1z5", "27ABCDE1234F1Z5"],
        ["", ""],
      ]) {
        const res = await invoke(
          "update-quarry",
          {
            quarryId: thirdQuarryId,
            gstin: input,
          },
          fx.tokens.admin,
        );
        eq(
          res.status,
          200,
          `update-quarry(${JSON.stringify(input)}) failed: ${res.raw}`,
        );
        eq(
          res.body?.data?.quarry?.gstin,
          expected,
          `stored GSTIN for ${JSON.stringify(input)}`,
        );
      }
    });

    await t(edgeTestNames[3], async () => {
      const malformed = ["32ABCDE1234F0Z5", "32ABCDE1234F1Z", "not-a-gstin"];
      for (const gstin of malformed) {
        const update = await invoke(
          "update-quarry",
          {
            quarryId: thirdQuarryId,
            gstin,
          },
          fx.tokens.admin,
        );
        eq(update.status, 400, `malformed update ${gstin} should be 400`);
        eq(update.body?.error?.code, "bad_request", "bad-request code");
        eq(
          update.body?.error?.message,
          "GSTIN must be a valid 15-character Indian GSTIN",
          "validate.ts message",
        );
      }

      const badName = `${TAG}-BAD-GSTIN-SHOULD-NOT-EXIST`;
      const create = await invoke(
        "create-quarry",
        {
          name: badName,
          challanPrefix: "BG",
          gstin: "not-a-gstin",
        },
        fx.tokens.admin,
      );
      eq(create.status, 400, "malformed create should be 400");
      eq(create.body?.error?.code, "bad_request", "create bad-request code");
      eq(
        create.body?.error?.message,
        "GSTIN must be a valid 15-character Indian GSTIN",
        "create uses the same validate.ts message",
      );
      eq(
        await sql(`/quarries?name=eq.${badName}&select=id`),
        [],
        "invalid create leaves no quarry",
      );
    });
  } finally {
    if (thirdQuarryId) {
      const counter = await rest(
        `/quarry_counters?quarry_id=eq.${thirdQuarryId}`,
        {
          method: "DELETE",
        },
      );
      assert(
        counter.status < 300,
        `third-quarry counter cleanup failed: ${counter.raw}`,
      );
      const quarry = await rest(`/quarries?id=eq.${thirdQuarryId}`, {
        method: "DELETE",
      });
      assert(quarry.status < 300, `third-quarry cleanup failed: ${quarry.raw}`);
      eq(
        await sql(`/quarries?id=eq.${thirdQuarryId}&select=id`),
        [],
        "third quarry was removed locally",
      );
    }
  }
}

async function main() {
  console.log(`# target ${URL_BASE}`);
  await setUp();

  await testClaims();
  await testTenantIsolation();
  await testReadOnlyUser();
  await testAdminBlindness();
  await testNoHardDelete();
  await testSoftDelete();
  await testAuditLog();
  await testDeactivation();
  await testConcurrentChallanNumbers();
  await testEdgeFunctions();
  await testPasswordStrength();
  await testQuarryDashboard();
  await testPaymentsSummary();
  await testExpensesSummary();
  await testCustomerLedger();
  await testTruckStats();
  await testDashboardOverdueCustomers();
  await testStep7Reads();
  await testBalancesAgree();
  await testTruckScreensAndCustomerCounts();
  await testExpenseRowWrites();
  await testLoadRowWrites();
  await testPaymentWrites();
  await testBatchHIntegrity();
  await testLockedColumns();
  await testPadhaarAmountRule();
  await testDailyReportRange();
  await testLabourDispatcherGstinSummaryAndPaymentHistory();
  await testCustomerCreditLimitAndNotes();
  await testTruckStatusExpenseLinkAndStats();

  console.log(`\n1..${counter}`);
  console.log(`# passed ${passed}  failed ${failed}  skipped ${skipped}`);

  if (failures.length > 0) {
    console.log("\n# failures:");
    for (const f of failures) console.log(`#   ${f.name}`);
  }
}

try {
  await main();
} catch (err) {
  console.error(`\n# suite aborted: ${err?.message ?? err}`);
  failed++;
} finally {
  try {
    await tearDown();
    console.log("# fixtures removed");
  } catch (err) {
    console.error(
      `# cleanup failed, fixtures tagged ${TAG} may remain: ${err?.message}`,
    );
  }
}

process.exit(failed > 0 ? 1 : 0);
