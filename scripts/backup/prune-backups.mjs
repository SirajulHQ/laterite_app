#!/usr/bin/env node
/**
 * Prunes old encrypted backups from the S3-compatible bucket, keeping:
 *   - the 30 most recent daily files
 *   - the 12 most recent "first of month" files (one per calendar month)
 * Everything else is deleted — except the single newest file, which is
 * never deleted under any circumstance, and except when there are fewer
 * than 3 files total (not enough to safely reason about retention, so
 * nothing is touched).
 *
 * Shells out to the `aws` CLI rather than pulling in the AWS SDK as a
 * dependency — this repo has no package.json and every other script here
 * is dependency-free; `aws` is already what the backup workflow uses to
 * upload, and it already understands any S3-compatible endpoint via
 * `--endpoint-url`.
 *
 * Usage:
 *   node scripts/backup/prune-backups.mjs             # dry run (default)
 *   node scripts/backup/prune-backups.mjs --dry-run    # same, explicit
 *   node scripts/backup/prune-backups.mjs --apply      # actually delete
 *
 * Reads from the environment (same variables the backup workflow sets):
 *   S3_ENDPOINT_URL, S3_BUCKET, AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY,
 *   AWS_DEFAULT_REGION
 *
 * Dry-run is the default on purpose: this script is safe to run by hand,
 * at any time, with no flags, to see what it *would* do. Only an explicit
 * `--apply` — which is what the CI workflow passes — ever deletes anything.
 */

import { execFileSync } from 'node:child_process';

const DAILY_KEEP = 30;
const MONTHLY_KEEP = 12;
const MIN_FILES_TO_PRUNE = 3;
const NAME_RE = /^laterite-(\d{4})-(\d{2})-(\d{2})T(\d{2})(\d{2})Z\.sql\.gz\.age$/;

const apply = process.argv.includes('--apply');
const dryRun = !apply;

function requireEnv(name) {
  const value = process.env[name];
  if (!value) {
    console.error(`Missing required environment variable: ${name}`);
    process.exit(1);
  }
  return value;
}

const bucket = requireEnv('S3_BUCKET');
const endpoint = requireEnv('S3_ENDPOINT_URL');
// AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY / AWS_DEFAULT_REGION are read by
// the `aws` CLI itself straight out of the environment — nothing here ever
// touches or logs them.

function aws(args) {
  return execFileSync('aws', args, { encoding: 'utf8' });
}

/** Lists every object in the bucket, paginating past the 1000-key page size. */
function listAllObjects() {
  const objects = [];
  let continuationToken;
  do {
    const args = [
      's3api',
      'list-objects-v2',
      '--bucket',
      bucket,
      '--endpoint-url',
      endpoint,
      '--output',
      'json',
    ];
    if (continuationToken) {
      args.push('--starting-token', continuationToken);
    }
    const raw = aws(args);
    const parsed = JSON.parse(raw || '{}');
    for (const obj of parsed.Contents ?? []) {
      objects.push(obj);
    }
    continuationToken = parsed.NextContinuationToken;
  } while (continuationToken);
  return objects;
}

function parseBackupName(key) {
  const match = NAME_RE.exec(key);
  if (!match) return null;
  const [, year, month, day, hour, minute] = match;
  const date = new Date(
    Date.UTC(Number(year), Number(month) - 1, Number(day), Number(hour), Number(minute)),
  );
  return { key, date, day: Number(day) };
}

function main() {
  console.log(`Mode: ${dryRun ? 'DRY RUN (no files will be deleted)' : 'APPLY (will delete files)'}`);
  console.log(`Bucket: ${bucket}`);

  const objects = listAllObjects();
  const backups = objects
    .map((o) => {
      const parsed = parseBackupName(o.Key);
      return parsed ? { ...parsed, size: o.Size } : null;
    })
    .filter((b) => b !== null)
    .sort((a, b) => b.date.getTime() - a.date.getTime()); // newest first

  const ignored = objects.length - backups.length;
  if (ignored > 0) {
    console.log(
      `Ignoring ${ignored} object(s) in the bucket that don't match the ` +
        `"laterite-YYYY-MM-DDTHHMMZ.sql.gz.age" naming pattern.`,
    );
  }

  console.log(`Found ${backups.length} backup file(s).`);

  if (backups.length < MIN_FILES_TO_PRUNE) {
    console.log(
      `Fewer than ${MIN_FILES_TO_PRUNE} backups exist — nothing will be pruned, ` +
        `regardless of mode. (Safety floor: an empty or near-empty listing is ` +
        `far more likely to mean something is wrong upstream than that it's ` +
        `genuinely time to delete anything.)`,
    );
    return;
  }

  const newest = backups[0];

  const keep = new Set();
  keep.add(newest.key); // never deleted, no matter what else happens below

  for (const b of backups.slice(0, DAILY_KEEP)) {
    keep.add(b.key);
  }

  const monthlySeen = new Set();
  let monthlyKept = 0;
  for (const b of backups) {
    if (b.day !== 1) continue;
    const monthKey = `${b.date.getUTCFullYear()}-${b.date.getUTCMonth()}`;
    if (monthlySeen.has(monthKey)) continue; // only one per calendar month
    monthlySeen.add(monthKey);
    if (monthlyKept >= MONTHLY_KEEP) continue;
    keep.add(b.key);
    monthlyKept++;
  }

  const toDelete = backups.filter((b) => b.key !== newest.key && !keep.has(b.key));

  console.log(`\nKeeping ${keep.size} file(s):`);
  for (const b of backups) {
    if (keep.has(b.key)) {
      console.log(`  KEEP   ${b.key}`);
    }
  }

  if (toDelete.length === 0) {
    console.log('\nNothing to remove.');
    return;
  }

  console.log(`\n${dryRun ? 'Would remove' : 'Removing'} ${toDelete.length} file(s):`);
  for (const b of toDelete) {
    console.log(`  ${dryRun ? 'WOULD DELETE' : 'DELETING'}  ${b.key}`);
    if (apply) {
      // Re-asserted here, not just trusted from the filter above — this is
      // the one line that can actually destroy data, so it re-checks the
      // one invariant that must never be violated before doing so.
      if (b.key === newest.key) {
        throw new Error('Refusing to delete the newest backup file.');
      }
      aws(['s3', 'rm', `s3://${bucket}/${b.key}`, '--endpoint-url', endpoint]);
    }
  }

  if (dryRun) {
    console.log('\nDry run only — re-run with --apply to actually delete these.');
  }
}

main();
