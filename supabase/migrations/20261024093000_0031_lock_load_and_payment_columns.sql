-- ============================================================================
-- 0031 — Lock the columns a client must never edit directly
-- ----------------------------------------------------------------------------
-- 0006 granted UPDATE column by column and was generous: a signed-in
-- superuser could PATCH a load's rate, unit, product, payment status, paid
-- amount or payment method, and any column of a payment. The app never needs to
-- (since H.1 the edit form sends only the editable columns), and every one of
-- those writes can leave the books inconsistent:
--
--   * loads.product_id, rate, unit: the identity and the frozen price of the
--     sale. A load that was sold at 100 a tonne must not be quietly repriced or
--     moved to another product; the answer to a wrong product or rate is to
--     delete the load and enter it again (soft delete, restorable, audited).
--   * loads.payment_status, paid_amount, payment_method: a snapshot that must
--     always equal what the payments table says. The only writer is
--     private.sync_load_payment_state (SECURITY DEFINER since 0029), reached
--     from create_load, record_payment, the payment soft-delete and restore,
--     restore_load and, since 0030, from an edit of quantity or total.
--   * payments, every column: money received is recorded by record_payment and
--     retired by soft_delete_payment / restore_payment (DEFINER). Editing an
--     amount, a load link or a date in place would change the customer's
--     balance without moving the load's status, and 0006 gave payments no
--     trigger to catch it.
--
-- WHAT STAYS EDITABLE on loads, exactly the columns the edit form sends:
-- customer_id, truck_id, driver_name, driver_phone, quantity, total_amount,
-- notes, loaded_at. (product_name, challan_number, quarry_id, created_at, id,
-- deleted_at and deleted_by were never granted.)
--
-- NOTHING THAT WORKS TODAY DEPENDS ON THE REVOKED GRANTS. Every writer of these
-- columns, checked:
--   create_load            INSERT only (table-level INSERT is untouched); it
--                          reaches the payment columns through sync (DEFINER).
--   record_payment         INSERT into payments, then sync (DEFINER).
--   sync_load_payment_state  DEFINER (0029): runs as the owner, grants and RLS
--                          do not apply. The only UPDATE of the three payment
--                          columns anywhere in the schema.
--   soft_delete_load, restore_load, soft_delete_payment, restore_payment
--                          all DEFINER; they set deleted_at / deleted_by.
--   loads_resync_payment_state (0030)  invoker trigger, but it only calls sync.
--   loads_freeze_product_name (0027)   BEFORE INSERT, reads products.
--   audit_row_change       DEFINER, writes audit_log only.
--   sync_salary_payment    DEFINER, touches expenses' mirror in salary_payments,
--                          a different table.
--   Edge Functions         service_role; none of them touches loads/payments,
--                          and service_role keeps its full grants (0006).
--   The app                SupabaseDataSource never updates payments, and its
--                          load update (loadUpdateRow) sends only the editable
--                          columns. loads and payments are never written in
--                          bulk (writeLoads / writePayments are refused).
--
-- An older app build that still sends a locked column in a load edit now gets
-- 42501 "permission denied for table loads". H.1 builds do not.
--
-- The UPDATE RLS policy on payments (payments_update_superuser, 0007) is left
-- in place: with no grant it can never be reached, and keeping it means a
-- future grant by mistake still meets a policy.
-- ============================================================================

revoke update (
  product_id,
  rate,
  unit,
  payment_status,
  paid_amount,
  payment_method
) on table public.loads from authenticated;

-- Table-level revoke also removes the column-level grants from 0006.
revoke update on table public.payments from authenticated;


-- ── Verify, so a wrong grant fails the migration instead of shipping ────────
do $$
declare
  v_col text;
begin
  -- None of the locked loads columns is updatable by authenticated.
  foreach v_col in array array[
    'product_id', 'rate', 'unit', 'payment_status', 'paid_amount',
    'payment_method', 'product_name', 'challan_number', 'quarry_id',
    'created_at', 'id', 'deleted_at', 'deleted_by'
  ] loop
    if has_column_privilege('authenticated', 'public.loads', v_col, 'UPDATE') then
      raise exception '0031: authenticated can still UPDATE loads.%', v_col;
    end if;
  end loop;

  -- The editable columns still are.
  foreach v_col in array array[
    'customer_id', 'truck_id', 'driver_name', 'driver_phone', 'quantity',
    'total_amount', 'notes', 'loaded_at'
  ] loop
    if not has_column_privilege('authenticated', 'public.loads', v_col, 'UPDATE') then
      raise exception '0031: authenticated lost UPDATE on loads.%', v_col;
    end if;
  end loop;

  -- payments cannot be updated at all.
  if has_any_column_privilege('authenticated', 'public.payments', 'UPDATE') then
    raise exception '0031: authenticated can still UPDATE payments';
  end if;
end;
$$;
