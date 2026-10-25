-- ============================================================================
-- 0011 — Salary expense <-> labour salary history mirror
-- ----------------------------------------------------------------------------
-- A salary expense shows up twice in the app: once in Expenses, and once in the
-- labour's salary history. Offline, _syncSalaryPaymentForExpense in
-- quarry_controller.dart kept the two in step and linked them by sharing the
-- id. Same contract here: a mirrored salary_payments row carries the *same id*
-- as its expenses row, so `salary_payments.id = expenses.id` identifies a
-- mirror, and a row whose id matches no expense was entered straight against
-- the labour.
--
-- Implemented as a trigger rather than inside an RPC, deliberately. A trigger
-- catches every path into the table — the create/update RPCs, a direct
-- PostgREST insert from the app, a soft delete, a restore, even a fix applied
-- by hand in the SQL editor. An RPC only catches the path that remembers to
-- call it.
--
-- Because the trigger also sees the soft-delete and restore UPDATEs,
-- soft_delete_expense and restore_expense in 0012 need no mirror-specific code
-- at all: they move expenses.deleted_at, and the mirror follows.
--
-- Unlike the offline version, which dropped the stale mirror outright, this
-- soft-deletes it. "No hard deletes" applies to the salary history too: it is
-- data the owner sees, so retiring a row has to be visible, auditable and
-- reversible rather than silent.
-- ============================================================================

create or replace function private.sync_salary_payment()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- The expense is deleted, or just became deleted: take the mirror with it,
  -- stamped identically so restore can tell which child it is responsible for.
  if new.deleted_at is not null then
    update public.salary_payments sp
       set deleted_at = new.deleted_at,
           deleted_by = new.deleted_by
     where sp.id = new.id
       and sp.deleted_at is null;
    return null;
  end if;

  if new.category = 'salary' and new.labour_id is not null then
    insert into public.salary_payments (
      id, quarry_id, labour_id, amount, paid_at, note, created_at
    )
    values (
      new.id,
      new.quarry_id,
      new.labour_id,
      new.amount,
      new.spent_at,
      case when new.ot_hours > 0 then 'Salary expense (incl. OT)' else 'Salary expense' end,
      new.created_at
    )
    on conflict (id) do update
      set labour_id  = excluded.labour_id,
          amount     = excluded.amount,
          paid_at    = excluded.paid_at,
          note       = excluded.note,
          -- Re-saving a salary expense revives a previously retired mirror
          -- instead of stranding it, and is what makes restore work.
          deleted_at = null,
          deleted_by = null;
  else
    -- No longer a salary expense, or no labour chosen: retire any mirror. This
    -- is the "switched category" and "cleared the labour" case.
    update public.salary_payments sp
       set deleted_at = now(),
           deleted_by = (select auth.uid())
     where sp.id = new.id
       and sp.deleted_at is null;
  end if;

  return null;
end;
$$;

comment on function private.sync_salary_payment() is
  'Mirrors a salary expense into salary_payments 1:1 by id, including its soft-delete and restore transitions.';

-- AFTER, so the mirror is only written for changes that stuck. Ordering against
-- the audit trigger does not matter: both are AFTER ROW, and the mirror write
-- fires the audit trigger on salary_payments in turn, so the trail shows both
-- sides of the change.
create trigger expenses_sync_salary_payment
  after insert or update on public.expenses
  for each row execute function private.sync_salary_payment();


-- ── Recording a salary payment directly against a labour ────────────────────
-- The app can also add to the salary history without an expense
-- (recordLabourPayment). Exposed as an RPC rather than a bare insert so the
-- superuser check and the labour check happen in one place.
create or replace function public.record_labour_payment(
  p_labour_id uuid,
  p_amount    numeric,
  p_paid_at   timestamptz default now(),
  p_note      text default '',
  p_id        uuid default null
)
returns public.salary_payments
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_quarry  uuid := private.require_superuser();
  v_payment public.salary_payments;
begin
  if p_amount is null or p_amount < 0 then
    raise exception 'Salary amount cannot be negative'
      using errcode = '22023';
  end if;

  if not exists (
    select 1
    from public.labour l
    where l.id = p_labour_id
      and l.quarry_id = v_quarry
      and l.deleted_at is null
  ) then
    raise exception 'Labour is not available in this quarry'
      using errcode = 'P0002';
  end if;

  -- A caller-supplied id that collides with an expense id would hijack that
  -- expense's mirror, so refuse it.
  if p_id is not null and exists (
    select 1 from public.expenses e where e.id = p_id
  ) then
    raise exception 'That id already belongs to an expense'
      using errcode = '23505';
  end if;

  insert into public.salary_payments (
    id, quarry_id, labour_id, amount, paid_at, note
  )
  values (
    coalesce(p_id, gen_random_uuid()), v_quarry, p_labour_id,
    p_amount, coalesce(p_paid_at, now()), coalesce(p_note, '')
  )
  returning * into v_payment;

  return v_payment;
end;
$$;

revoke all on function public.record_labour_payment(uuid, numeric, timestamptz, text, uuid) from public;
grant execute on function public.record_labour_payment(uuid, numeric, timestamptz, text, uuid) to authenticated;
