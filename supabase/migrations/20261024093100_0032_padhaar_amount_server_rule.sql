-- ============================================================================
-- 0032 — The server owns a Padhaar total
-- ----------------------------------------------------------------------------
-- A Padhaar expense (goods taken on credit) is quantity x rate. Until now the
-- app worked the total out and sent it as `amount`, and nothing on the server
-- checked it: an old build, a rounding slip or a direct API call could store a
-- total that is not quantity x rate, and every sum that reads expenses.amount
-- (the dashboard, the daily report, the Expenses total) would carry it.
--
-- RULE. For category 'padhaar', when both quantity and rate are present,
--
--     amount = round(quantity * rate, 2)
--
-- computed in numeric, never float: quantity is numeric(14,4), rate is
-- numeric(14,2), so the product is exact (up to 6 decimals) and round() of a
-- numeric rounds half away from zero, which for these positive values is
-- half-up: 2.5 x 10.55 = 26.375 -> 26.38 and 0.009 x 15 = 0.135 -> 0.14. This
-- is the same rule the app's decimal arithmetic follows (H.1), so the two agree
-- to the paisa and the trigger normally changes nothing.
--
-- HOW. A BEFORE INSERT OR UPDATE trigger overwrites NEW.amount, whatever the
-- client sent, so the answer a client reads back (PostgREST returns the row
-- after BEFORE triggers) is the stored one. It deliberately has NO column list:
-- see "legacy rows" below.
--
-- A CHECK constraint states the same rule as a second layer, so the rule still
-- holds if the trigger is ever disabled (a restore runs with
-- session_replication_role = replica, which skips triggers but not checks) or
-- dropped by mistake. It is added NOT VALID and is NOT validated here:
--   * NOT VALID means existing rows are not scanned, so a legacy row with an
--     inconsistent amount cannot make this migration fail;
--   * it is enforced from now on for every INSERT and for every UPDATE of a row
--     (Postgres checks a NOT VALID constraint on any row that is written);
--   * validate it by hand, after looking at production, with
--       alter table public.expenses
--         validate constraint expenses_padhaar_amount_ck;
--
-- PADHAAR ROWS WITHOUT QUANTITY OR RATE are exactly what 0018 left them. 0018
-- made both columns nullable with "positive when present" checks and
-- deliberately no category-conditional rule, so a padhaar row may have a null
-- quantity and/or a null rate, and then its amount is whatever was entered. The
-- trigger and the CHECK both step aside in that case, so nothing about those
-- rows changes: they can still be created, edited and soft-deleted. (Requiring
-- quantity and rate for padhaar would be a separate decision: the check below
-- would read `quantity is not null and rate is not null and amount = ...`, and
-- it would block any edit of such a legacy row, including soft-deleting it.
-- The app's form already requires both, so new rows always have them.) The
-- 0018 checks themselves (quantity > 0, rate > 0 when present) are untouched.
--
-- LEGACY ROWS. Because a NOT VALID constraint is checked on every UPDATE of a
-- row, an old padhaar row whose amount is not quantity x rate would be refused
-- on its next write, for example when it is soft-deleted (soft_delete_expense
-- updates deleted_at). The trigger runs first, on every UPDATE, and corrects the
-- amount, so such a row is repaired the first time anything writes to it
-- instead of becoming un-deletable. That write is a real change, so the audit
-- trigger records it, which is the right trail for a correction.
--
-- NOTHING ELSE MOVES. Other categories are returned untouched. The audit
-- trigger (AFTER, 0008) still skips an UPDATE that changes nothing, because
-- the stored row is identical before and after: a client that re-sends the
-- correct amount, or a wrong one the trigger puts back, nets out to no change.
-- The salary mirror (AFTER, 0011) only concerns category 'salary'.
-- ============================================================================

create or replace function private.padhaar_amount_rule()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.category = 'padhaar'
     and new.quantity is not null
     and new.rate is not null
  then
    new.amount := round(new.quantity * new.rate, 2);
  end if;

  return new;
end;
$$;

comment on function private.padhaar_amount_rule() is
  'Sets expenses.amount = round(quantity * rate, 2) for padhaar rows that have both. numeric arithmetic.';

revoke all on function private.padhaar_amount_rule() from public;

-- Named so it sorts before the AFTER triggers by nature (BEFORE always runs
-- first); the name only matters for readability.
create trigger expenses_padhaar_amount
  before insert or update on public.expenses
  for each row execute function private.padhaar_amount_rule();


alter table public.expenses
  add constraint expenses_padhaar_amount_ck
  check (
    category <> 'padhaar'
    or quantity is null
    or rate is null
    or amount = round(quantity * rate, 2)
  )
  not valid;

comment on constraint expenses_padhaar_amount_ck on public.expenses is
  'padhaar with quantity and rate: amount = round(quantity * rate, 2). NOT VALID until validated by hand after a production pre-flight check.';
