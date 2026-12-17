import { badRequest } from "./http.ts";

// Every field an admin function accepts goes through here. Nothing is passed
// to the database on trust, and no error message ever contains a password.

const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export function requireString(
  body: Record<string, unknown>,
  key: string,
  opts: { min?: number; max?: number; label?: string } = {},
): string {
  const { min = 1, max = 200, label = key } = opts;
  const raw = body[key];
  if (typeof raw !== "string") throw badRequest(`${label} is required`);
  const value = raw.trim();
  if (value.length < min) throw badRequest(`${label} is required`);
  if (value.length > max) {
    throw badRequest(`${label} must be ${max} characters or fewer`);
  }
  return value;
}

export function optionalString(
  body: Record<string, unknown>,
  key: string,
  max = 200,
): string {
  const raw = body[key];
  if (raw === undefined || raw === null) return "";
  if (typeof raw !== "string") throw badRequest(`${key} must be text`);
  const value = raw.trim();
  if (value.length > max) {
    throw badRequest(`${key} must be ${max} characters or fewer`);
  }
  return value;
}

export function requireUuid(
  body: Record<string, unknown>,
  key: string,
  label = key,
): string {
  const value = requireString(body, key, { label, max: 36 });
  if (!UUID_RE.test(value)) throw badRequest(`${label} is not valid`);
  return value;
}

export function requireBoolean(
  body: Record<string, unknown>,
  key: string,
): boolean {
  const raw = body[key];
  if (typeof raw !== "boolean")
    throw badRequest(`${key} must be true or false`);
  return raw;
}

/**
 * Reduces whatever the admin typed to the ten digits the database stores.
 * Accepts `+91 98470 12345`, `098470 12345`, `9847012345`.
 *
 * The phone is the login identifier, so one person must not be able to end up
 * with two accounts that differ only in formatting.
 */
export function requirePhone(
  body: Record<string, unknown>,
  key = "phone",
): string {
  const raw = requireString(body, key, { label: "Phone number", max: 20 });
  let digits = raw.replace(/\D/g, "");

  if (digits.length === 12 && digits.startsWith("91")) digits = digits.slice(2);
  if (digits.length === 11 && digits.startsWith("0")) digits = digits.slice(1);

  if (!/^[0-9]{10}$/.test(digits)) {
    throw badRequest("Enter a 10-digit mobile number");
  }
  return digits;
}

/** Supabase Auth needs an email; the user only ever sees their phone. */
export function syntheticEmail(phone: string): string {
  return `${phone}@laterite.app`;
}

export function requirePassword(
  body: Record<string, unknown>,
  key = "password",
): string {
  const raw = body[key];
  if (typeof raw !== "string") throw badRequest("Password is required");
  // Not trimmed: a leading or trailing space is a legitimate character and
  // silently removing it would lock the owner out of an account they were told
  // the password for.
  if (raw.length < 8) {
    throw badRequest("At least 8 characters");
  }
  if (raw.length > 72) {
    // bcrypt ignores anything past 72 bytes, so a longer password would be
    // silently truncated and the extra characters would not actually protect
    // anything.
    throw badRequest("Password must be 72 characters or fewer");
  }
  // These rules match the app-side validateNewPassword in
  // lib/features/admin/utils/admin_validators.dart exactly, so the two
  // surfaces agree and a password the app accepts is always one the server
  // will store. Applied to passwords set by an admin (create-quarry,
  // create-user, reset-user-password) — not to login, which never calls this.
  if (/\s/.test(raw)) throw badRequest("No spaces");
  if (!/[a-zA-Z]/.test(raw)) throw badRequest("At least one letter");
  if (!/[0-9]/.test(raw)) throw badRequest("At least one digit");
  if (!/[^a-zA-Z0-9\s]/.test(raw)) throw badRequest("At least one symbol");
  return raw;
}

export type QuarryRole = "superuser" | "user";

/**
 * Only the two quarry roles are assignable. `admin` is deliberately not
 * accepted: the platform owner account is created once by the bootstrap script
 * and cannot be minted through the API, so a compromised admin session cannot
 * quietly manufacture more admins.
 */
export function requireQuarryRole(
  body: Record<string, unknown>,
  key = "role",
): QuarryRole {
  const value = requireString(body, key, { label: "Role", max: 20 });
  if (value !== "superuser" && value !== "user") {
    throw badRequest("Role must be superuser or user");
  }
  return value;
}

export function requireChallanPrefix(body: Record<string, unknown>): string {
  const raw = optionalString(body, "challanPrefix", 6);
  if (raw === "") return "LQ";
  const value = raw.toUpperCase();
  if (!/^[A-Z][A-Z0-9]{1,5}$/.test(value)) {
    throw badRequest("Challan prefix must be 2 to 6 letters or digits");
  }
  return value;
}
export function optionalGstin(
  body: Record<string, unknown>,
  key = "gstin",
): string {
  const value = optionalString(body, key, 15).toUpperCase();
  if (value !== "" && !/^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$/.test(value)) {
    throw badRequest("GSTIN must be a valid 15-character Indian GSTIN");
  }
  return value;
}