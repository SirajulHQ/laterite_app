-- 0053 — A soft-deleted row may outlive the account that deleted it
--
-- Every soft-deletable table had
--   check ((deleted_at is null) = (deleted_by is null))
-- while deleted_by references auth.users ON DELETE SET NULL. Those two rules
-- contradict each other: deleting an account (the delete-user Edge Function)
-- sets deleted_by to null on every row that person soft-deleted, which the
-- check refuses, so the whole account deletion failed for anyone who had ever
-- deleted a record.
--
-- The check becomes one-directional: deleted_by may only be set on a deleted
-- row, but a deleted row may have no deleted_by once that person's account is
-- gone. Who deleted it stays in audit_log, which keeps actor_name as text.
-- recently_deleted() already left-joins the deleter, so it shows no name.

do $$
declare
  t text;
begin
  foreach t in array array[
    'products',
    'customers',
    'trucks',
    'labour',
    'loads',
    'payments',
    'expenses',
    'salary_payments',
    'labour_attendance',
    'labour_overtime_entries',
    'labour_advances'
  ] loop
    execute format(
      'alter table public.%I drop constraint %I',
      t, t || '_soft_delete_ck'
    );
    execute format(
      'alter table public.%I add constraint %I
         check (deleted_by is null or deleted_at is not null)',
      t, t || '_soft_delete_ck'
    );
  end loop;
end;
$$;
