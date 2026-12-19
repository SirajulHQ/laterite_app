-- ============================================================================
-- 0042 — Harden payment receipt numbering and clean the 0041 backfill audit
-- ----------------------------------------------------------------------------
-- 0041 correctly added immutable server-assigned receipt numbers, but its
-- historical backfill ran while payments_audit was enabled. Those updates were
-- schema maintenance, not user actions, and created one synthetic System audit
-- row per payment. Remove only entries whose sole row change was assigning a
-- previously-null receipt_number; no genuine payment edit can match because
-- authenticated users have no UPDATE privilege on payments and the receipt is
-- trigger-assigned/immutable.
--
-- Also give the receipt counter the same non-negative invariant as the existing
-- challan counter. Both changes are safe on a database where 0041 already ran,
-- and on a fresh database migrating through 0041 then 0042.
-- ============================================================================

-- Clean only the migration-generated audit entries. Removing receipt_number
-- from both snapshots must make them byte-for-byte equal.
delete from public.audit_log
where table_name = 'payments'
  and action = 'update'
  and actor_id is null
  and actor_name = 'System'
  and old_data -> 'receipt_number' = 'null'::jsonb
  and jsonb_typeof(new_data -> 'receipt_number') = 'string'
  and (old_data - 'receipt_number') = (new_data - 'receipt_number');

alter table public.quarry_receipt_counters
  add constraint quarry_receipt_counters_last_number_ck
  check (last_number >= 0);

-- Regression backstop: fail the migration if the audit trigger was somehow
-- left disabled during manual repair or a partial local experiment.
do $$
begin
  if not exists (
    select 1
    from pg_trigger
    where tgrelid = 'public.payments'::regclass
      and tgname = 'payments_audit'
      and tgenabled = 'O'
      and not tgisinternal
  ) then
    raise exception 'payments_audit must be enabled';
  end if;
end;
$$;
