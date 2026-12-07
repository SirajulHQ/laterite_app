-- ============================================================================
-- 0030 — A load's payment status follows an edit of its quantity or total
-- ----------------------------------------------------------------------------
-- Editing a load can change its total (quantity is editable and the form
-- recomputes the total from it, or the owner types a new load price). Until now
-- nothing re-derived payment_status after such an edit: a fully paid load whose
-- total went up stayed "paid" until some later payment event happened to touch
-- it, and v_daily_summary (which reads loads.paid_amount and payment_status)
-- disagreed with v_customer_balances (which reads the payments themselves).
--
-- This trigger closes that gap on the server, so it does not depend on which
-- app build made the edit: after a load's quantity or total_amount actually
-- changes, private.sync_load_payment_state recomputes paid_amount,
-- payment_status and payment_method from the load's live payments. The same
-- function the payment RPCs use, so there is still exactly one set of rules.
--
-- NO RECURSION, for three independent reasons:
--   1. `AFTER UPDATE OF quantity, total_amount` fires only for an UPDATE whose
--      SET list names one of those columns. The only statement sync issues
--      sets paid_amount, payment_status and payment_method, so it cannot
--      re-fire this trigger.
--   2. The WHEN clause additionally requires one of the two values to differ
--      from before, so an UPDATE that rewrites them to the same value does
--      nothing.
--   3. Sync skips its UPDATE when nothing needs to change, so a load whose
--      status is already right is not even written.
-- The pgTAP suite counts the UPDATEs one edit produces (exactly two: the edit
-- and, when the status really moves, the sync) so a regression shows up there.
--
-- The trigger function is SECURITY INVOKER: it calls sync, and sync (0029) is
-- the one that decides whether the caller may touch the load. An edit made by a
-- superuser of the load's own quarry passes; the UPDATE policy has already
-- confined them to their own quarry's live loads.
--
-- A trigger fires per row, so a bulk update of N loads syncs N loads, each one
-- indexed lookup plus a sum over that load's payments (payments_load_idx).
-- ============================================================================

create or replace function private.loads_resync_after_total_change()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  perform private.sync_load_payment_state(new.quarry_id, new.id);
  return null;
end;
$$;

revoke all on function private.loads_resync_after_total_change() from public;

create trigger loads_resync_payment_state
  after update of quantity, total_amount on public.loads
  for each row
  when (
    old.quantity     is distinct from new.quantity
    or old.total_amount is distinct from new.total_amount
  )
  execute function private.loads_resync_after_total_change();

comment on trigger loads_resync_payment_state on public.loads is
  'Recomputes payment_status / paid_amount from the live payments after quantity or total_amount changes.';
