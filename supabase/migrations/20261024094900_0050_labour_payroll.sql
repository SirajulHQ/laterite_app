-- ============================================================================
-- 0050 — Labour payroll, attendance, overtime and advances
-- ----------------------------------------------------------------------------
-- Payroll periods are derived, never stored: the open period starts on the day
-- after the latest live salary payment settled through the calculation date, or
-- at the worker's wage effective/creation date when no such settlement exists.
-- All payroll dates are interpreted in private.app_timezone() (Asia/Kolkata).
--
-- SQL regression tests intentionally land in Phase 2. This implementation
-- checkpoint changes only the migration; it must not be applied by this change.
-- ============================================================================

-- ── Payroll enums and labour configuration ──────────────────────────────────
create type public.labour_wage_type as enum ('daily', 'per_load');
create type public.labour_attendance_status as enum ('present', 'absent', 'off');

alter table public.labour
  add column role text not null default 'Other',
  add column wage_rate numeric(12, 2) not null default 0,
  add column wage_type public.labour_wage_type not null default 'daily',
  add column wage_effective_from date,
  add column legacy_ot_opening_hours numeric(10, 2) not null default 0,
  add column legacy_ot_opening_rate numeric(12, 2) not null default 0,
  add constraint labour_role_nonempty_ck
    check (length(btrim(role)) between 1 and 120),
  add constraint labour_wage_rate_ck
    check (wage_rate >= 0),
  add constraint labour_legacy_ot_opening_hours_ck
    check (legacy_ot_opening_hours >= 0),
  add constraint labour_legacy_ot_opening_rate_ck
    check (legacy_ot_opening_rate >= 0);

-- Snapshot compatibility OT before any settlement backfill resets ot_hours.
update public.labour
   set legacy_ot_opening_hours = coalesce(ot_hours, 0),
       legacy_ot_opening_rate = coalesce(ot_rate, 0);

create function private.freeze_labour_legacy_ot_opening()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.legacy_ot_opening_hours := coalesce(new.ot_hours, 0);
    new.legacy_ot_opening_rate := coalesce(new.ot_rate, 0);
  elsif new.legacy_ot_opening_hours is distinct from old.legacy_ot_opening_hours
     or new.legacy_ot_opening_rate is distinct from old.legacy_ot_opening_rate then
    raise exception 'Legacy overtime opening snapshot is immutable'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

revoke all on function private.freeze_labour_legacy_ot_opening() from public;
revoke all on function private.freeze_labour_legacy_ot_opening() from anon;
revoke all on function private.freeze_labour_legacy_ot_opening() from authenticated;

create trigger labour_freeze_legacy_ot_opening
  before insert or update of legacy_ot_opening_hours, legacy_ot_opening_rate
  on public.labour
  for each row execute function private.freeze_labour_legacy_ot_opening();

comment on column public.labour.salary is
  'Legacy compatibility salary. Payroll uses wage_rate, wage_type and wage_effective_from; this column is intentionally unchanged.';
comment on column public.labour.ot_hours is
  'Legacy compatibility overtime hours. Full settlement resets this mirror; payroll reopens from the immutable opening snapshot.';
comment on column public.labour.legacy_ot_opening_hours is
  'Immutable migration-time opening overtime hours, included only while no live settlement exists through the calculation date.';
comment on column public.labour.legacy_ot_opening_rate is
  'Immutable migration-time opening overtime rate paired with legacy_ot_opening_hours.';
comment on column public.labour.role is
  'Worker role label. Existing rows default to Other.';
comment on column public.labour.wage_rate is
  'Canonical daily or per-load wage rate. Existing rows default to 0 and require review.';
comment on column public.labour.wage_type is
  'How wage_rate accrues: once per present attendance day or once per assigned live load.';
comment on column public.labour.wage_effective_from is
  'First IST date on which the canonical wage configuration accrues. Null means all payroll amounts remain zero pending review.';

-- Existing UPDATE privileges are column grants. Keep direct edits for the
-- non-payroll identity/default fields, but route every canonical wage change
-- and every new worker through save_labour_worker().
revoke insert on table public.labour from authenticated;
revoke update (
  salary,
  ot_hours,
  wage_rate,
  wage_type,
  wage_effective_from
) on table public.labour from authenticated;
grant update (role) on table public.labour to authenticated;

alter table public.salary_payments
  add column settles_through date,
  add constraint salary_payments_settlement_date_ck
    check (
      settles_through is null
      or settles_through <= (paid_at at time zone 'Asia/Kolkata')::date
    );

comment on column public.salary_payments.settles_through is
  'Non-null only for a full settlement and never later than the payment IST calendar date; the next open payroll period starts on the following IST date.';

-- Fail before changing historical settlement state if legacy data contains a
-- live payment dated after the migration transaction's IST date.
do $do$
declare
  v_today date := timezone(private.app_timezone(), now())::date;
begin
  if exists (
    select 1
    from public.salary_payments sp
    where sp.deleted_at is null
      and timezone(private.app_timezone(), sp.paid_at)::date > v_today
  ) then
    raise exception 'Live future-dated salary payments must be corrected before payroll migration'
      using errcode = '22023';
  end if;
end;
$do$;

-- The latest live nonfuture legacy payment per worker becomes the historical
-- settlement. Older payments remain ordinary deductions. If the first/only
-- settlement is later deleted or reclassified, the immutable OT snapshot
-- reopens for dates that no longer have an effective live settlement.
with ranked as (
  select sp.id,
         row_number() over (
           partition by sp.quarry_id, sp.labour_id
           order by sp.paid_at desc, sp.id desc
         ) as rn
  from public.salary_payments sp
  where sp.deleted_at is null
    and timezone(private.app_timezone(), sp.paid_at)::date
        <= timezone(private.app_timezone(), now())::date
), backfilled as (
  update public.salary_payments sp
     set settles_through = timezone(private.app_timezone(), sp.paid_at)::date
    from ranked r
   where r.id = sp.id
     and r.rn = 1
  returning sp.quarry_id, sp.labour_id
)
update public.labour l
   set ot_hours = 0
 where exists (
   select 1
   from backfilled b
   where b.quarry_id = l.quarry_id
     and b.labour_id = l.id
 );

create index salary_payments_labour_paging_idx
  on public.salary_payments (quarry_id, labour_id, paid_at desc, id desc)
  where deleted_at is null;

create index salary_payments_settlement_idx
  on public.salary_payments (
    quarry_id, labour_id, settles_through desc, paid_at desc, id desc
  )
  where deleted_at is null and settles_through is not null;

create index loads_labour_ids_live_gin_idx
  on public.loads using gin (labour_ids)
  where deleted_at is null;

-- Loads are payroll inputs for per-load workers. The worker-row mutex makes
-- live inserts, restores, soft-deletes and live date moves serialize with wage
-- settlement. A mutation cannot add or remove a reviewed worker's earning unit
-- on a date before that worker's current open period.
create function private.lock_load_payroll_workers()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_worker record;
  v_calc record;
  v_load_date date;
  v_adds_new boolean;
begin
  -- This DEFINER trigger may be reached from direct authenticated table writes.
  -- Trusted backend callers have no auth.uid(); authenticated callers must be
  -- allowed to write every quarry named by the row transition.
  if (select auth.uid()) is not null then
    if not private.can_write_quarry(new.quarry_id) then
      raise exception 'Not allowed to change payroll loads in this quarry'
        using errcode = '42501';
    end if;
    if tg_op = 'UPDATE'
       and not private.can_write_quarry(old.quarry_id) then
      raise exception 'Not allowed to change payroll loads in this quarry'
        using errcode = '42501';
    end if;
  end if;

  if tg_op = 'INSERT' then
    perform 1
    from public.labour l
    join unnest(new.labour_ids) as assigned(worker_id)
      on assigned.worker_id = l.id
    where l.quarry_id = new.quarry_id
    order by l.id
    for update of l;
  else
    perform 1
    from public.labour l
    join (
      select unnest(old.labour_ids) as worker_id
      union
      select unnest(new.labour_ids) as worker_id
    ) affected on affected.worker_id = l.id
    where l.quarry_id in (old.quarry_id, new.quarry_id)
    order by l.id
    for update of l;
  end if;

  -- A deleted assigned worker has deleted payroll children as well. Do not let
  -- that temporary absence hide a closed period while removing or redating the
  -- load; the worker must be restored before this validation can be complete.
  if tg_op = 'UPDATE'
     and old.deleted_at is null
     and (
       new.deleted_at is not null
       or new.loaded_at is distinct from old.loaded_at
     )
     and exists (
       select 1
       from public.labour l
       join unnest(old.labour_ids) worker_id on worker_id = l.id
       where l.quarry_id = old.quarry_id
         and l.deleted_at is not null
     ) then
    raise exception 'Restore deleted assigned labour workers before removing or changing this load'
      using errcode = '22023';
  end if;

  -- The pre-existing assignment trigger runs first by name. Revalidate every
  -- resulting live assignment after taking the mutex so a concurrent labour
  -- deletion cannot slip between its live check and this lock.
  if new.deleted_at is null and exists (
    select 1
    from unnest(new.labour_ids) as assigned(worker_id)
    left join public.labour l
      on l.id = assigned.worker_id
     and l.quarry_id = new.quarry_id
     and l.deleted_at is null
    where l.id is null
  ) then
    raise exception 'Assigned labour is not available in this quarry'
      using errcode = 'P0002';
  end if;

  -- Removing a live load or moving its live date removes the old earning unit.
  -- Reject that removal when the old date is already in a closed period.
  if tg_op = 'UPDATE'
     and old.deleted_at is null
     and (
       new.deleted_at is not null
       or new.loaded_at is distinct from old.loaded_at
     ) then
    v_load_date := timezone(private.app_timezone(), old.loaded_at)::date;

    for v_worker in
      select l.id
      from public.labour l
      join unnest(old.labour_ids) worker_id on worker_id = l.id
      where l.quarry_id = old.quarry_id
        and l.deleted_at is null
        and l.wage_type = 'per_load'
        and l.wage_effective_from is not null
        and l.wage_rate > 0
      order by l.id
    loop
      select * into v_calc
      from private.calculate_labour_payroll(
        old.quarry_id,
        v_worker.id,
        timezone(private.app_timezone(), now())::date,
        null
      );

      if v_load_date < v_calc.period_start then
        raise exception 'Load date is before the current payroll period for assigned labour %',
          v_worker.id
          using errcode = '22023';
      end if;
    end loop;
  end if;

  -- A live insert, restore or date move adds the new earning unit. Reject that
  -- addition when its date is already in a closed period. Keep OLD references
  -- in the UPDATE branch because OLD is not assigned for an INSERT trigger.
  if tg_op = 'INSERT' then
    v_adds_new := new.deleted_at is null;
  else
    v_adds_new := new.deleted_at is null
      and (
        old.deleted_at is not null
        or new.loaded_at is distinct from old.loaded_at
      );
  end if;

  if v_adds_new then
    v_load_date := timezone(private.app_timezone(), new.loaded_at)::date;

    for v_worker in
      select l.id
      from public.labour l
      join unnest(new.labour_ids) worker_id on worker_id = l.id
      where l.quarry_id = new.quarry_id
        and l.deleted_at is null
        and l.wage_type = 'per_load'
        and l.wage_effective_from is not null
        and l.wage_rate > 0
      order by l.id
    loop
      select * into v_calc
      from private.calculate_labour_payroll(
        new.quarry_id,
        v_worker.id,
        timezone(private.app_timezone(), now())::date,
        null
      );

      if v_load_date < v_calc.period_start then
        raise exception 'Load date is before the current payroll period for assigned labour %',
          v_worker.id
          using errcode = '22023';
      end if;
    end loop;
  end if;

  return new;
end;
$$;

revoke all on function private.lock_load_payroll_workers() from public;
revoke all on function private.lock_load_payroll_workers() from anon;
revoke all on function private.lock_load_payroll_workers() from authenticated;

create trigger loads_lock_payroll_workers
  before insert or update of deleted_at, loaded_at on public.loads
  for each row execute function private.lock_load_payroll_workers();

-- Salary rows must now be written through the guarded payroll RPCs or the
-- salary-expense mirror. SELECT and the existing lifecycle RPCs remain intact.
revoke insert on table public.salary_payments from authenticated;
revoke update (amount, paid_at, note) on table public.salary_payments from authenticated;

-- ── Tenant-scoped payroll event tables ──────────────────────────────────────
create table public.labour_attendance (
  id              uuid primary key default gen_random_uuid(),
  quarry_id       uuid not null references public.quarries (id) on delete restrict,
  labour_id       uuid not null,
  attendance_date date not null,
  status          public.labour_attendance_status not null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  deleted_at      timestamptz,
  deleted_by      uuid references auth.users (id) on delete set null,

  constraint labour_attendance_tenant_uq unique (quarry_id, id),
  constraint labour_attendance_soft_delete_ck
    check ((deleted_at is null) = (deleted_by is null)),
  constraint labour_attendance_labour_fk
    foreign key (quarry_id, labour_id)
    references public.labour (quarry_id, id) on delete restrict
);

create unique index labour_attendance_worker_date_live_uq
  on public.labour_attendance (quarry_id, labour_id, attendance_date)
  where deleted_at is null;
create index labour_attendance_worker_date_idx
  on public.labour_attendance (quarry_id, labour_id, attendance_date desc)
  where deleted_at is null;
create index labour_attendance_quarry_deleted_idx
  on public.labour_attendance (quarry_id, deleted_at desc)
  where deleted_at is not null;

create table public.labour_overtime_entries (
  id         uuid primary key default gen_random_uuid(),
  quarry_id  uuid not null references public.quarries (id) on delete restrict,
  labour_id  uuid not null,
  work_date  date not null,
  hours      numeric(5, 2) not null,
  rate       numeric(12, 2) not null,
  note       text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  deleted_by uuid references auth.users (id) on delete set null,

  constraint labour_overtime_entries_tenant_uq unique (quarry_id, id),
  constraint labour_overtime_entries_hours_ck check (
    hours not in ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
    and hours >= 0.5
    and hours <= 16
    and mod(hours, 0.5) = 0
  ),
  constraint labour_overtime_entries_rate_ck check (
    rate not in ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
    and rate >= 0
    and rate <= 9999999999.99
  ),
  constraint labour_overtime_entries_soft_delete_ck
    check ((deleted_at is null) = (deleted_by is null)),
  constraint labour_overtime_entries_labour_fk
    foreign key (quarry_id, labour_id)
    references public.labour (quarry_id, id) on delete restrict
);

create unique index labour_overtime_worker_date_live_uq
  on public.labour_overtime_entries (quarry_id, labour_id, work_date)
  where deleted_at is null;
create index labour_overtime_worker_date_idx
  on public.labour_overtime_entries (quarry_id, labour_id, work_date desc)
  where deleted_at is null;
create index labour_overtime_quarry_deleted_idx
  on public.labour_overtime_entries (quarry_id, deleted_at desc)
  where deleted_at is not null;

create table public.labour_advances (
  id           uuid primary key default gen_random_uuid(),
  quarry_id    uuid not null references public.quarries (id) on delete restrict,
  labour_id    uuid not null,
  advance_date date not null,
  amount       numeric(14, 2) not null,
  method       public.payment_method not null default 'cash',
  note         text not null default '',
  created_at   timestamptz not null default now(),
  deleted_at   timestamptz,
  deleted_by   uuid references auth.users (id) on delete set null,

  constraint labour_advances_tenant_uq unique (quarry_id, id),
  constraint labour_advances_amount_ck check (
    amount not in ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
    and amount > 0
    and amount <= 999999999999.99
  ),
  constraint labour_advances_method_ck check (method in ('cash', 'upi')),
  constraint labour_advances_soft_delete_ck
    check ((deleted_at is null) = (deleted_by is null)),
  constraint labour_advances_labour_fk
    foreign key (quarry_id, labour_id)
    references public.labour (quarry_id, id) on delete restrict
);

create index labour_advances_worker_date_idx
  on public.labour_advances (
    quarry_id, labour_id, advance_date desc, created_at desc, id desc
  )
  where deleted_at is null;
create index labour_advances_quarry_deleted_idx
  on public.labour_advances (quarry_id, deleted_at desc)
  where deleted_at is not null;

comment on table public.labour_attendance is
  'Soft-deletable IST-date attendance. At most one live row exists per quarry, worker and date.';
comment on table public.labour_overtime_entries is
  'Soft-deletable dated overtime with the rate snapshotted when logged.';
comment on table public.labour_advances is
  'Soft-deletable cash/UPI wage advances deducted from the worker open payroll period.';

-- ── RLS, grants, auditing and no-hard-delete posture ────────────────────────
do $do$
declare
  t text;
  tables text[] := array[
    'labour_attendance',
    'labour_overtime_entries',
    'labour_advances'
  ];
begin
  foreach t in array tables loop
    execute format('alter table public.%I enable row level security', t);

    execute format($policy$
      create policy %I on public.%I
        for select to authenticated
        using (
          deleted_at is null
          and quarry_id = (select private.current_quarry_id())
        )
    $policy$, t || '_select_live', t);

    execute format($policy$
      create policy %I on public.%I
        for select to authenticated
        using (
          deleted_at is not null
          and deleted_at > now() - make_interval(days => private.deleted_retention_days())
          and quarry_id = (select private.current_quarry_id())
          and (select private.is_superuser())
        )
    $policy$, t || '_select_recently_deleted', t);

    execute format('revoke all on table public.%I from public', t);
    execute format('revoke all on table public.%I from anon', t);
    execute format('revoke all on table public.%I from authenticated', t);
    execute format('grant select on table public.%I to authenticated', t);

    execute format(
      'create trigger %I after insert or update on public.%I
         for each row execute function private.audit_row_change()',
      t || '_audit', t
    );
  end loop;
end;
$do$;

-- No INSERT/UPDATE/DELETE policy or grant exists on these tables. Definer RPCs
-- below are the only app write path. Child rows intentionally remain absent
-- from recently_deleted(); parent cascade/restore owns their lifecycle.

-- ── Shared payroll calculation and read guard ───────────────────────────────
create function private.require_active_quarry_member()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.current_quarry_id();
begin
  if v_quarry is null then
    raise exception 'Account or quarry is not active'
      using errcode = '42501';
  end if;
  return v_quarry;
end;
$$;

comment on function private.require_active_quarry_member() is
  'Returns the active quarry for a superuser or read-only quarry user; admins and inactive accounts are denied.';

revoke all on function private.require_active_quarry_member() from public;
revoke all on function private.require_active_quarry_member() from anon;
revoke all on function private.require_active_quarry_member() from authenticated;

create function private.calculate_labour_payroll(
  p_quarry_id uuid,
  p_labour_id uuid,
  p_as_of date,
  p_exclude_payment_id uuid default null
)
returns table (
  period_start date,
  period_end date,
  needs_wage_review boolean,
  earned_units numeric(14, 3),
  base_earned numeric(14, 2),
  legacy_overtime_hours numeric(10, 2),
  dated_overtime_hours numeric(10, 2),
  overtime_hours numeric(10, 2),
  overtime_pay numeric(14, 2),
  advances_total numeric(14, 2),
  partial_payments_total numeric(14, 2),
  pending numeric(14, 2)
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_labour public.labour;
  v_last_settled date;
  v_has_live_settlement boolean := false;
  v_needs_wage_review boolean;
  v_period_start date;
  v_start_ts timestamptz;
  v_end_ts timestamptz;
  v_units numeric := 0;
  v_base numeric := 0;
  v_legacy_hours numeric := 0;
  v_legacy_pay numeric := 0;
  v_dated_hours numeric := 0;
  v_dated_pay numeric := 0;
  v_advances numeric := 0;
  v_payments numeric := 0;
begin
  if p_as_of is null then
    raise exception 'Payroll as-of date is required' using errcode = '22023';
  end if;

  select l.*
    into v_labour
  from public.labour l
  where l.id = p_labour_id
    and l.quarry_id = p_quarry_id
    and l.deleted_at is null;

  if not found then
    raise exception 'Labour is not available in this quarry'
      using errcode = 'P0002';
  end if;

  select max(sp.settles_through),
         coalesce(bool_or(true), false)
    into v_last_settled, v_has_live_settlement
  from public.salary_payments sp
  where sp.quarry_id = p_quarry_id
    and sp.labour_id = p_labour_id
    and sp.deleted_at is null
    and sp.settles_through is not null
    and (p_exclude_payment_id is null or sp.id <> p_exclude_payment_id)
    and sp.settles_through <= p_as_of;

  -- Opening OT is a compatibility snapshot, not a dated work event. It is
  -- consumed only by a non-excluded live settlement effective on or before the
  -- requested as-of date. Excluding the only such settlement reopens it.

  v_period_start := coalesce(
    v_last_settled + 1,
    v_labour.wage_effective_from,
    timezone(private.app_timezone(), v_labour.created_at)::date
  );

  if v_labour.wage_effective_from is not null then
    v_period_start := greatest(v_period_start, v_labour.wage_effective_from);
  end if;

  v_needs_wage_review := (
    v_labour.wage_effective_from is null or v_labour.wage_rate <= 0
  );

  -- Unreviewed workers are deliberately non-payable. In particular, opening
  -- OT, deductions and pending must not leak into the payroll header.
  if v_needs_wage_review then
    return query select
      v_period_start,
      p_as_of,
      true,
      0::numeric(14, 3),
      0::numeric(14, 2),
      0::numeric(10, 2),
      0::numeric(10, 2),
      0::numeric(10, 2),
      0::numeric(14, 2),
      0::numeric(14, 2),
      0::numeric(14, 2),
      0::numeric(14, 2);
    return;
  end if;

  v_start_ts := v_period_start::timestamp at time zone private.app_timezone();
  v_end_ts := (p_as_of + 1)::timestamp at time zone private.app_timezone();

  if v_period_start <= p_as_of then
    if v_labour.wage_effective_from is not null then
      if v_labour.wage_type = 'daily' then
        select count(*)::numeric
          into v_units
        from public.labour_attendance a
        where a.quarry_id = p_quarry_id
          and a.labour_id = p_labour_id
          and a.deleted_at is null
          and a.status = 'present'
          and a.attendance_date between v_period_start and p_as_of;
      else
        select count(*)::numeric
          into v_units
        from public.loads lo
        where lo.quarry_id = p_quarry_id
          and lo.deleted_at is null
          and lo.labour_ids @> array[p_labour_id]
          and lo.loaded_at >= v_start_ts
          and lo.loaded_at < v_end_ts;
      end if;
      v_base := v_units * v_labour.wage_rate;
    end if;

    select coalesce(sum(o.hours), 0),
           coalesce(sum(o.hours * o.rate), 0)
      into v_dated_hours, v_dated_pay
    from public.labour_overtime_entries o
    where o.quarry_id = p_quarry_id
      and o.labour_id = p_labour_id
      and o.deleted_at is null
      and o.work_date between v_period_start and p_as_of;

    select coalesce(sum(a.amount), 0)
      into v_advances
    from public.labour_advances a
    where a.quarry_id = p_quarry_id
      and a.labour_id = p_labour_id
      and a.deleted_at is null
      and a.advance_date between v_period_start and p_as_of;

    select coalesce(sum(sp.amount), 0)
      into v_payments
    from public.salary_payments sp
    where sp.quarry_id = p_quarry_id
      and sp.labour_id = p_labour_id
      and sp.deleted_at is null
      and sp.settles_through is null
      and timezone(private.app_timezone(), sp.paid_at)::date
          between v_period_start and p_as_of
      and (p_exclude_payment_id is null or sp.id <> p_exclude_payment_id);

    if not v_has_live_settlement then
      v_legacy_hours := v_labour.legacy_ot_opening_hours;
      v_legacy_pay := v_labour.legacy_ot_opening_hours
        * v_labour.legacy_ot_opening_rate;
    end if;
  end if;

  return query select
    v_period_start,
    p_as_of,
    false,
    v_units::numeric(14, 3),
    round(v_base, 2)::numeric(14, 2),
    v_legacy_hours::numeric(10, 2),
    v_dated_hours::numeric(10, 2),
    (v_legacy_hours + v_dated_hours)::numeric(10, 2),
    round(v_legacy_pay + v_dated_pay, 2)::numeric(14, 2),
    round(v_advances, 2)::numeric(14, 2),
    round(v_payments, 2)::numeric(14, 2),
    round(greatest(
      v_base + v_legacy_pay + v_dated_pay - v_advances - v_payments,
      0
    ), 2)::numeric(14, 2);
end;
$$;

comment on function private.calculate_labour_payroll(uuid, uuid, date, uuid) is
  'Computes one open payroll period with explicit tenant/live predicates; optionally excludes one payment for atomic mirror recalculation.';

revoke all on function private.calculate_labour_payroll(uuid, uuid, date, uuid) from public;
revoke all on function private.calculate_labour_payroll(uuid, uuid, date, uuid) from anon;
revoke all on function private.calculate_labour_payroll(uuid, uuid, date, uuid) from authenticated;

-- ── Guarded labour worker writes ────────────────────────────────────────────
-- Canonical wage configuration is server-owned. The worker-row mutex shared
-- with every payroll fact prevents a configuration change from racing a load,
-- attendance, overtime, advance or payment write.
create function public.save_labour_worker(
  p_id uuid,
  p_name text,
  p_phone text,
  p_role text,
  p_wage_type public.labour_wage_type,
  p_wage_rate numeric,
  p_ot_rate numeric,
  p_wage_effective_from date
)
returns public.labour
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_today date := timezone(private.app_timezone(), now())::date;
  v_row public.labour;
  v_calc record;
  v_is_existing boolean := false;
  v_wage_changed boolean := false;
begin
  if p_name is null or length(btrim(p_name)) not between 1 and 120 then
    raise exception 'Labour name must be 1 to 120 characters'
      using errcode = '22023';
  end if;
  if p_phone is null or length(btrim(p_phone)) > 120 then
    raise exception 'Labour phone must be at most 120 characters'
      using errcode = '22023';
  end if;
  if p_role is null or length(btrim(p_role)) not between 1 and 120 then
    raise exception 'Labour role must be 1 to 120 characters'
      using errcode = '22023';
  end if;
  if p_wage_type is null then
    raise exception 'Labour wage type is required' using errcode = '22023';
  end if;
  if p_wage_rate is null
     or p_wage_rate::text in ('NaN', 'Infinity', '-Infinity')
     or p_wage_rate <= 0
     or p_wage_rate > 9999999999.99 then
    raise exception 'Labour wage rate must be greater than zero and fit numeric(12,2)'
      using errcode = '22023';
  end if;
  if p_ot_rate is null
     or p_ot_rate::text in ('NaN', 'Infinity', '-Infinity')
     or p_ot_rate < 0
     or p_ot_rate > 9999999999.99 then
    raise exception 'Labour overtime rate must be non-negative and fit numeric(12,2)'
      using errcode = '22023';
  end if;
  if p_wage_effective_from is null then
    raise exception 'Labour wage effective date is required'
      using errcode = '22023';
  end if;

  if p_id is not null then
    select l.* into v_row
    from public.labour l
    where l.id = p_id
      and l.quarry_id = v_quarry
      and l.deleted_at is null
    for update;
    v_is_existing := found;

    if not v_is_existing and exists (
      select 1 from public.labour l where l.id = p_id
    ) then
      raise exception 'Labour id is not available for a live worker in this quarry'
        using errcode = 'P0002';
    end if;
  end if;

  if not v_is_existing then
    if p_wage_effective_from <> v_today then
      raise exception 'A new worker wage effective date must be the current IST date'
        using errcode = '22023';
    end if;

    insert into public.labour (
      id,
      quarry_id,
      name,
      phone,
      salary,
      ot_hours,
      ot_rate,
      role,
      wage_type,
      wage_rate,
      wage_effective_from
    ) values (
      coalesce(p_id, gen_random_uuid()),
      v_quarry,
      btrim(p_name),
      btrim(p_phone),
      0,
      0,
      p_ot_rate,
      btrim(p_role),
      p_wage_type,
      p_wage_rate,
      p_wage_effective_from
    )
    returning * into v_row;

    return v_row;
  end if;

  -- Existing migration rows are unreviewed until both canonical fields are
  -- populated. Their first review starts today so historical loads do not
  -- become newly payable.
  if v_row.wage_effective_from is null or v_row.wage_rate <= 0 then
    if p_wage_effective_from <> v_today then
      raise exception 'A worker first wage review must use the current IST date'
        using errcode = '22023';
    end if;
  else
    v_wage_changed :=
      v_row.wage_type is distinct from p_wage_type
      or v_row.wage_rate is distinct from p_wage_rate
      or v_row.wage_effective_from is distinct from p_wage_effective_from;

    if v_wage_changed then
      select * into v_calc
      from private.calculate_labour_payroll(
        v_quarry, v_row.id, v_today, null
      );

      if p_wage_effective_from < v_calc.period_start
         or p_wage_effective_from > v_today then
        raise exception 'Wage effective date must be within the current open payroll period'
          using errcode = '22023';
      end if;

      if exists (
        select 1
        from public.labour_attendance a
        where a.quarry_id = v_quarry
          and a.labour_id = v_row.id
          and a.deleted_at is null
          and a.attendance_date between v_calc.period_start and v_today
      ) or exists (
        select 1
        from public.loads lo
        where lo.quarry_id = v_quarry
          and lo.deleted_at is null
          and lo.labour_ids @> array[v_row.id]
          and lo.loaded_at >= (
            v_calc.period_start::timestamp
              at time zone private.app_timezone()
          )
          and lo.loaded_at < (
            (v_today + 1)::timestamp
              at time zone private.app_timezone()
          )
      ) or exists (
        select 1
        from public.labour_overtime_entries o
        where o.quarry_id = v_quarry
          and o.labour_id = v_row.id
          and o.deleted_at is null
          and o.work_date between v_calc.period_start and v_today
      ) or exists (
        select 1
        from public.labour_advances a
        where a.quarry_id = v_quarry
          and a.labour_id = v_row.id
          and a.deleted_at is null
          and a.advance_date between v_calc.period_start and v_today
      ) or exists (
        select 1
        from public.salary_payments sp
        where sp.quarry_id = v_quarry
          and sp.labour_id = v_row.id
          and sp.deleted_at is null
          and sp.settles_through is null
          and timezone(private.app_timezone(), sp.paid_at)::date
            between v_calc.period_start and v_today
      ) then
        raise exception 'Wage configuration cannot change after the current open period has payroll activity'
          using errcode = '22023';
      end if;
    end if;
  end if;

  -- Deliberately leave created_at, salary, ot_hours, immutable opening
  -- snapshots, soft-delete metadata and every payment untouched.
  update public.labour l
     set name = btrim(p_name),
         phone = btrim(p_phone),
         role = btrim(p_role),
         wage_type = p_wage_type,
         wage_rate = p_wage_rate,
         ot_rate = p_ot_rate,
         wage_effective_from = p_wage_effective_from
   where l.id = v_row.id
     and l.quarry_id = v_quarry
     and l.deleted_at is null
  returning l.* into v_row;

  return v_row;
end;
$$;

comment on function public.save_labour_worker(
  uuid, text, text, text, public.labour_wage_type, numeric, numeric, date
) is
  'Adds or edits one live worker in the exact active quarry; canonical wage changes are blocked once the current open payroll period contains accounted facts.';

-- ── Bounded payroll reads ───────────────────────────────────────────────────
create function public.labour_payroll_summary(
  p_as_of date default (timezone(private.app_timezone(), now()))::date
)
returns table (
  labour_id uuid,
  labour_name text,
  labour_role text,
  wage_type public.labour_wage_type,
  wage_rate numeric(12, 2),
  period_start date,
  period_end date,
  needs_wage_review boolean,
  earned_units numeric(14, 3),
  base_earned numeric(14, 2),
  overtime_hours numeric(10, 2),
  overtime_pay numeric(14, 2),
  advances_total numeric(14, 2),
  partial_payments_total numeric(14, 2),
  pending numeric(14, 2)
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_active_quarry_member();
  v_today date := timezone(private.app_timezone(), now())::date;
begin
  if p_as_of is null then
    raise exception 'Payroll as-of date is required' using errcode = '22023';
  end if;
  if p_as_of > v_today then
    raise exception 'Payroll as-of date cannot be in the future'
      using errcode = '22023';
  end if;

  return query
  select l.id,
         l.name,
         l.role,
         l.wage_type,
         l.wage_rate::numeric(12, 2),
         c.period_start,
         c.period_end,
         c.needs_wage_review,
         c.earned_units,
         c.base_earned,
         c.overtime_hours,
         c.overtime_pay,
         c.advances_total,
         c.partial_payments_total,
         c.pending
  from public.labour l
  cross join lateral private.calculate_labour_payroll(
    v_quarry, l.id, p_as_of, null
  ) c
  where l.quarry_id = v_quarry
    and l.deleted_at is null
  order by lower(l.name), l.id;
end;
$$;

create function public.labour_attendance_month(
  p_labour_id uuid,
  p_month date
)
returns table (
  attendance_date date,
  attendance_id uuid,
  status public.labour_attendance_status,
  overtime_id uuid,
  overtime_hours numeric(5, 2),
  overtime_rate numeric(12, 2),
  overtime_note text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_active_quarry_member();
  v_today date := timezone(private.app_timezone(), now())::date;
  v_month_start date;
  v_month_end date;
begin
  if p_month is null then
    raise exception 'Attendance month is required' using errcode = '22023';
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

  v_month_start := date_trunc('month', p_month::timestamp)::date;
  v_month_end := least(
    (v_month_start + interval '1 month - 1 day')::date,
    v_today
  );

  if v_month_start > v_today then
    return;
  end if;

  return query
  with attendance as (
    select a.id, a.attendance_date, a.status
    from public.labour_attendance a
    where a.quarry_id = v_quarry
      and a.labour_id = p_labour_id
      and a.deleted_at is null
      and a.attendance_date between v_month_start and v_month_end
  ), overtime as (
    select o.id, o.work_date, o.hours, o.rate, o.note
    from public.labour_overtime_entries o
    where o.quarry_id = v_quarry
      and o.labour_id = p_labour_id
      and o.deleted_at is null
      and o.work_date between v_month_start and v_month_end
  )
  select coalesce(a.attendance_date, o.work_date),
         a.id,
         a.status,
         o.id,
         o.hours,
         o.rate,
         o.note
  from attendance a
  full outer join overtime o on o.work_date = a.attendance_date
  order by coalesce(a.attendance_date, o.work_date), a.id, o.id;
end;
$$;

create function public.labour_wage_ledger(
  p_labour_id uuid,
  p_as_of date default (timezone(private.app_timezone(), now()))::date,
  p_limit integer default 21,
  p_offset integer default 0
)
returns table (
  entry_type text,
  entry_id uuid,
  entry_date date,
  title text,
  subtitle text,
  amount numeric(14, 2),
  sort_date date,
  sort_at timestamptz,
  sort_priority integer
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_active_quarry_member();
  v_today date := timezone(private.app_timezone(), now())::date;
  v_calc record;
begin
  if p_as_of is null then
    raise exception 'Payroll as-of date is required' using errcode = '22023';
  end if;
  if p_as_of > v_today then
    raise exception 'Payroll as-of date cannot be in the future'
      using errcode = '22023';
  end if;
  if p_limit is null or p_limit <= 0 then
    raise exception 'Ledger limit must be greater than zero'
      using errcode = '22023';
  end if;
  if p_offset is null or p_offset < 0 then
    raise exception 'Ledger offset cannot be negative'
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

  select * into v_calc
  from private.calculate_labour_payroll(v_quarry, p_labour_id, p_as_of, null);

  return query
  with entries as (
    select 'earned'::text as entry_type,
           null::uuid as entry_id,
           v_calc.period_end::date as entry_date,
           'Base wages'::text as title,
           (v_calc.earned_units::text || ' earned units')::text as subtitle,
           v_calc.base_earned::numeric(14, 2) as amount,
           v_calc.period_end::date as sort_date,
           (v_calc.period_end::timestamp at time zone private.app_timezone()) as sort_at,
           30::integer as sort_priority
    union all
    select 'overtime'::text,
           null::uuid,
           v_calc.period_end::date,
           'Overtime'::text,
           (v_calc.overtime_hours::text || ' hours')::text,
           v_calc.overtime_pay::numeric(14, 2),
           v_calc.period_end::date,
           (v_calc.period_end::timestamp at time zone private.app_timezone()),
           20::integer
    union all
    select 'advance'::text,
           a.id,
           a.advance_date,
           'Advance'::text,
           (upper(a.method::text) ||
             case when a.note = '' then '' else ' · ' || a.note end)::text,
           (-a.amount)::numeric(14, 2),
           a.advance_date,
           a.created_at,
           10::integer
    from public.labour_advances a
    where a.quarry_id = v_quarry
      and a.labour_id = p_labour_id
      and a.deleted_at is null
      and a.advance_date between v_calc.period_start and v_calc.period_end
    union all
    select 'payment'::text,
           sp.id,
           timezone(private.app_timezone(), sp.paid_at)::date,
           'Partial wage payment'::text,
           sp.note,
           (-sp.amount)::numeric(14, 2),
           timezone(private.app_timezone(), sp.paid_at)::date,
           sp.paid_at,
           0::integer
    from public.salary_payments sp
    where sp.quarry_id = v_quarry
      and sp.labour_id = p_labour_id
      and sp.deleted_at is null
      and sp.settles_through is null
      and timezone(private.app_timezone(), sp.paid_at)::date
          between v_calc.period_start and v_calc.period_end
  )
  select e.entry_type, e.entry_id, e.entry_date, e.title, e.subtitle,
         e.amount, e.sort_date, e.sort_at, e.sort_priority
  from entries e
  order by e.sort_date desc,
           e.sort_at desc,
           e.sort_priority desc,
           e.entry_type,
           e.entry_id
  limit least(p_limit, 200)
  offset p_offset;
end;
$$;

create function public.labour_history_counts(p_labour_id uuid)
returns table (
  attendance_count bigint,
  overtime_count bigint,
  advances_count bigint,
  salary_payments_count bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_active_quarry_member();
begin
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

  return query
  select
    (select count(*) from public.labour_attendance a
      where a.quarry_id = v_quarry and a.labour_id = p_labour_id
        and a.deleted_at is null),
    (select count(*) from public.labour_overtime_entries o
      where o.quarry_id = v_quarry and o.labour_id = p_labour_id
        and o.deleted_at is null),
    (select count(*) from public.labour_advances a
      where a.quarry_id = v_quarry and a.labour_id = p_labour_id
        and a.deleted_at is null),
    (select count(*) from public.salary_payments sp
      where sp.quarry_id = v_quarry and sp.labour_id = p_labour_id
        and sp.deleted_at is null);
end;
$$;

comment on function public.labour_payroll_summary(date) is
  'Bounded payroll summary for every live worker in the active quarry. Read-only quarry users may call it.';
comment on function public.labour_attendance_month(uuid, date) is
  'Live attendance and overtime preload for one validated worker and one calendar month, including OT-only dates and never beyond the current IST date.';
comment on function public.labour_wage_ledger(uuid, date, integer, integer) is
  'Open-period wage ledger with aggregate base/OT in the ordered stream; offset paging defaults to 21 rows and has a hard 200-row cap.';
comment on function public.labour_history_counts(uuid) is
  'Live child-row counts for the labour delete warning.';

-- ── Attendance, overtime and advance writes ─────────────────────────────────
create function public.set_labour_attendance(
  p_labour_id uuid,
  p_date date,
  p_status public.labour_attendance_status
)
returns public.labour_attendance
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_actor uuid := (select auth.uid());
  v_today date := timezone(private.app_timezone(), now())::date;
  v_calc record;
  v_row public.labour_attendance;
begin
  if p_date is null then
    raise exception 'Attendance date is required' using errcode = '22023';
  end if;
  if p_date > v_today then
    raise exception 'Attendance cannot be set for a future date'
      using errcode = '22023';
  end if;

  perform 1
  from public.labour l
  where l.id = p_labour_id
    and l.quarry_id = v_quarry
    and l.deleted_at is null
  for update;

  if not found then
    raise exception 'Labour is not available in this quarry'
      using errcode = 'P0002';
  end if;

  select * into v_calc
  from private.calculate_labour_payroll(v_quarry, p_labour_id, v_today, null);

  if p_date < v_calc.period_start then
    raise exception 'Attendance date is before the current payroll period'
      using errcode = '22023';
  end if;

  select a.* into v_row
  from public.labour_attendance a
  where a.quarry_id = v_quarry
    and a.labour_id = p_labour_id
    and a.attendance_date = p_date
    and a.deleted_at is null
  limit 1
  for update;

  if p_status is null then
    if found then
      update public.labour_attendance a
         set deleted_at = now(),
             deleted_by = v_actor,
             updated_at = now()
       where a.id = v_row.id
         and a.quarry_id = v_quarry
      returning a.* into v_row;
    end if;
    return null;
  end if;

  if found then
    update public.labour_attendance a
       set status = p_status,
           updated_at = now()
     where a.id = v_row.id
       and a.quarry_id = v_quarry
    returning a.* into v_row;
    return v_row;
  end if;

  select a.* into v_row
  from public.labour_attendance a
  where a.quarry_id = v_quarry
    and a.labour_id = p_labour_id
    and a.attendance_date = p_date
    and a.deleted_at > now()
      - make_interval(days => private.deleted_retention_days())
  order by a.deleted_at desc, a.id desc
  limit 1
  for update;

  if found then
    update public.labour_attendance a
       set status = p_status,
           updated_at = now(),
           deleted_at = null,
           deleted_by = null
     where a.id = v_row.id
       and a.quarry_id = v_quarry
    returning a.* into v_row;
  else
    insert into public.labour_attendance (
      quarry_id, labour_id, attendance_date, status
    ) values (
      v_quarry, p_labour_id, p_date, p_status
    ) returning * into v_row;
  end if;

  return v_row;
end;
$$;

create function public.log_labour_overtime(
  p_labour_id uuid,
  p_date date,
  p_hours numeric,
  p_rate numeric,
  p_note text default '',
  p_id uuid default null
)
returns public.labour_overtime_entries
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_today date := timezone(private.app_timezone(), now())::date;
  v_rate numeric;
  v_calc record;
  v_row public.labour_overtime_entries;
begin
  if p_date is null then
    raise exception 'Overtime date is required' using errcode = '22023';
  end if;
  if p_date > v_today then
    raise exception 'Overtime cannot be logged for a future date'
      using errcode = '22023';
  end if;
  if p_hours is null
     or p_hours in ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
     or p_hours < 0.5 or p_hours > 16
     or mod(p_hours, 0.5) <> 0 then
    raise exception 'Overtime hours must be finite and 0.5 to 16 in 0.5 hour increments'
      using errcode = '22023';
  end if;
  if p_rate is null
     or p_rate in ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric) then
    raise exception 'Overtime rate must be finite'
      using errcode = '22023';
  end if;

  v_rate := round(p_rate, 2);
  if v_rate < 0 or v_rate > 9999999999.99 then
    raise exception 'Overtime rate must be between zero and 9999999999.99'
      using errcode = '22023';
  end if;

  perform 1
  from public.labour l
  where l.id = p_labour_id
    and l.quarry_id = v_quarry
    and l.deleted_at is null
  for update;

  if not found then
    raise exception 'Labour is not available in this quarry'
      using errcode = 'P0002';
  end if;

  select * into v_calc
  from private.calculate_labour_payroll(v_quarry, p_labour_id, v_today, null);

  if p_date < v_calc.period_start then
    raise exception 'Overtime date is before the current payroll period'
      using errcode = '22023';
  end if;

  if p_id is not null then
    select o.* into v_row
    from public.labour_overtime_entries o
    where o.id = p_id
      and o.quarry_id = v_quarry
    for update;

    if found then
      if v_row.labour_id <> p_labour_id or v_row.work_date <> p_date then
        raise exception 'That id already belongs to another overtime entry'
          using errcode = '23505';
      end if;
      if v_row.deleted_at is not null
         and v_row.deleted_at <= now()
           - make_interval(days => private.deleted_retention_days()) then
        raise exception 'That overtime entry is outside the % day restore window',
          private.deleted_retention_days()
          using errcode = '22023';
      end if;
      if v_row.deleted_at is not null and exists (
        select 1
        from public.labour_overtime_entries live
        where live.quarry_id = v_quarry
          and live.labour_id = p_labour_id
          and live.work_date = p_date
          and live.deleted_at is null
          and live.id <> p_id
      ) then
        raise exception 'A live overtime entry already exists for that date'
          using errcode = '23505';
      end if;

      update public.labour_overtime_entries o
         set hours = p_hours,
             rate = v_rate,
             note = coalesce(p_note, ''),
             updated_at = now(),
             deleted_at = null,
             deleted_by = null
       where o.id = p_id
         and o.quarry_id = v_quarry
      returning o.* into v_row;
      return v_row;
    end if;
  end if;

  select o.* into v_row
  from public.labour_overtime_entries o
  where o.quarry_id = v_quarry
    and o.labour_id = p_labour_id
    and o.work_date = p_date
    and o.deleted_at is null
  limit 1
  for update;

  if found then
    if p_id is not null then
      raise exception 'A live overtime entry already exists for that date'
        using errcode = '23505';
    end if;
    update public.labour_overtime_entries o
       set hours = p_hours,
           rate = v_rate,
           note = coalesce(p_note, ''),
           updated_at = now()
     where o.id = v_row.id
       and o.quarry_id = v_quarry
    returning o.* into v_row;
    return v_row;
  end if;

  if p_id is null then
    select o.* into v_row
    from public.labour_overtime_entries o
    where o.quarry_id = v_quarry
      and o.labour_id = p_labour_id
      and o.work_date = p_date
      and o.deleted_at > now()
        - make_interval(days => private.deleted_retention_days())
    order by o.deleted_at desc, o.id desc
    limit 1
    for update;

    if found then
      update public.labour_overtime_entries o
         set hours = p_hours,
             rate = v_rate,
             note = coalesce(p_note, ''),
             updated_at = now(),
             deleted_at = null,
             deleted_by = null
       where o.id = v_row.id
         and o.quarry_id = v_quarry
      returning o.* into v_row;
      return v_row;
    end if;
  end if;

  insert into public.labour_overtime_entries (
    id, quarry_id, labour_id, work_date, hours, rate, note
  ) values (
    coalesce(p_id, gen_random_uuid()), v_quarry, p_labour_id, p_date,
    p_hours, v_rate, coalesce(p_note, '')
  ) returning * into v_row;

  return v_row;
end;
$$;

create function public.record_labour_advance(
  p_labour_id uuid,
  p_date date,
  p_amount numeric,
  p_method public.payment_method,
  p_note text default '',
  p_id uuid default null
)
returns public.labour_advances
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_today date := timezone(private.app_timezone(), now())::date;
  v_amount numeric;
  v_calc record;
  v_row public.labour_advances;
begin
  if p_date is null then
    raise exception 'Advance date is required' using errcode = '22023';
  end if;
  if p_date > v_today then
    raise exception 'Advance cannot be recorded for a future date'
      using errcode = '22023';
  end if;
  if p_amount is null
     or p_amount in ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric) then
    raise exception 'Advance amount must be finite'
      using errcode = '22023';
  end if;

  v_amount := round(p_amount, 2);
  if v_amount <= 0 or v_amount > 999999999999.99 then
    raise exception 'Advance amount must be between 0.01 and 999999999999.99'
      using errcode = '22023';
  end if;
  if p_method is null or p_method not in ('cash', 'upi') then
    raise exception 'Advance method must be cash or UPI'
      using errcode = '22023';
  end if;

  perform 1
  from public.labour l
  where l.id = p_labour_id
    and l.quarry_id = v_quarry
    and l.deleted_at is null
  for update;

  if not found then
    raise exception 'Labour is not available in this quarry'
      using errcode = 'P0002';
  end if;

  if p_id is not null then
    select a.* into v_row
    from public.labour_advances a
    where a.id = p_id
      and a.quarry_id = v_quarry
    for update;

    if found then
      if v_row.quarry_id = v_quarry
         and v_row.labour_id = p_labour_id
         and v_row.advance_date = p_date
         and v_row.amount = v_amount
         and v_row.method = p_method
         and v_row.note = coalesce(p_note, '')
         and v_row.deleted_at is null then
        return v_row;
      end if;
      raise exception 'That id already belongs to another advance'
        using errcode = '23505';
    end if;
  end if;

  -- Advances always consume the current open-period balance, even when the
  -- user records an earlier nonfuture date. A date from a closed period would
  -- otherwise disappear from every current summary and ledger.
  select * into v_calc
  from private.calculate_labour_payroll(v_quarry, p_labour_id, v_today, null);

  if p_date < v_calc.period_start then
    raise exception 'Advance date is before the current payroll period'
      using errcode = '22023';
  end if;

  if v_amount > v_calc.pending then
    raise exception 'Advance exceeds pending wages'
      using errcode = '22023';
  end if;

  insert into public.labour_advances (
    id, quarry_id, labour_id, advance_date, amount, method, note
  ) values (
    coalesce(p_id, gen_random_uuid()), v_quarry, p_labour_id, p_date,
    v_amount, p_method, coalesce(p_note, '')
  ) returning * into v_row;

  return v_row;
end;
$$;

-- Individual event lifecycle follows the same worker mutex, tenant guard,
-- retention window and closed-period boundary as event creation.
create function public.soft_delete_labour_overtime(p_id uuid)
returns public.labour_overtime_entries
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_today date := timezone(private.app_timezone(), now())::date;
  v_calc record;
  v_row public.labour_overtime_entries;
begin
  select o.* into v_row
  from public.labour_overtime_entries o
  where o.id = p_id and o.quarry_id = v_quarry and o.deleted_at is null;
  if not found then
    raise exception 'Overtime entry not found in this quarry, or already deleted'
      using errcode = 'P0002';
  end if;

  perform 1 from public.labour l
  where l.id = v_row.labour_id and l.quarry_id = v_quarry
    and l.deleted_at is null
  for update;
  if not found then
    raise exception 'Labour is not available in this quarry' using errcode = 'P0002';
  end if;

  select o.* into v_row
  from public.labour_overtime_entries o
  where o.id = p_id and o.quarry_id = v_quarry and o.deleted_at is null
  for update;
  if not found then
    raise exception 'Overtime entry not found in this quarry, or already deleted'
      using errcode = 'P0002';
  end if;

  select * into v_calc from private.calculate_labour_payroll(
    v_quarry, v_row.labour_id, v_today, null
  );
  if v_row.work_date < v_calc.period_start then
    raise exception 'Overtime date is before the current payroll period'
      using errcode = '22023';
  end if;
  if v_row.work_date > v_today then
    raise exception 'Future overtime cannot be deleted' using errcode = '22023';
  end if;

  update public.labour_overtime_entries o
     set deleted_at = now(), deleted_by = (select auth.uid()), updated_at = now()
   where o.id = p_id and o.quarry_id = v_quarry
  returning o.* into v_row;
  return v_row;
end;
$$;

create function public.restore_labour_overtime(p_id uuid)
returns public.labour_overtime_entries
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_today date := timezone(private.app_timezone(), now())::date;
  v_calc record;
  v_row public.labour_overtime_entries;
begin
  select o.* into v_row from public.labour_overtime_entries o
  where o.id = p_id and o.quarry_id = v_quarry and o.deleted_at is not null;
  if not found then
    raise exception 'Overtime entry not found in this quarry, or is not deleted'
      using errcode = 'P0002';
  end if;

  perform 1 from public.labour l
  where l.id = v_row.labour_id and l.quarry_id = v_quarry
    and l.deleted_at is null
  for update;
  if not found then
    raise exception 'Restore the labour first — this overtime belongs to a deleted labour'
      using errcode = '22023';
  end if;

  select o.* into v_row from public.labour_overtime_entries o
  where o.id = p_id and o.quarry_id = v_quarry and o.deleted_at is not null
  for update;
  if not found then
    raise exception 'Overtime entry not found in this quarry, or is not deleted'
      using errcode = 'P0002';
  end if;
  if v_row.deleted_at <= now()
       - make_interval(days => private.deleted_retention_days()) then
    raise exception 'That record is outside the % day restore window',
      private.deleted_retention_days() using errcode = '22023';
  end if;

  select * into v_calc from private.calculate_labour_payroll(
    v_quarry, v_row.labour_id, v_today, null
  );
  if v_row.work_date < v_calc.period_start then
    raise exception 'Overtime date is before the current payroll period'
      using errcode = '22023';
  end if;
  if v_row.work_date > v_today then
    raise exception 'Overtime cannot be restored for a future date'
      using errcode = '22023';
  end if;
  if exists (
    select 1 from public.labour_overtime_entries live
    where live.quarry_id = v_quarry
      and live.labour_id = v_row.labour_id
      and live.work_date = v_row.work_date
      and live.deleted_at is null
  ) then
    raise exception 'A live overtime entry already exists for that date'
      using errcode = '23505';
  end if;

  update public.labour_overtime_entries o
     set deleted_at = null, deleted_by = null, updated_at = now()
   where o.id = p_id and o.quarry_id = v_quarry
  returning o.* into v_row;
  return v_row;
end;
$$;

create function public.soft_delete_labour_advance(p_id uuid)
returns public.labour_advances
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_today date := timezone(private.app_timezone(), now())::date;
  v_calc record;
  v_row public.labour_advances;
begin
  select a.* into v_row from public.labour_advances a
  where a.id = p_id and a.quarry_id = v_quarry and a.deleted_at is null;
  if not found then
    raise exception 'Advance not found in this quarry, or already deleted'
      using errcode = 'P0002';
  end if;

  perform 1 from public.labour l
  where l.id = v_row.labour_id and l.quarry_id = v_quarry
    and l.deleted_at is null
  for update;
  if not found then
    raise exception 'Labour is not available in this quarry' using errcode = 'P0002';
  end if;

  select a.* into v_row from public.labour_advances a
  where a.id = p_id and a.quarry_id = v_quarry and a.deleted_at is null
  for update;
  if not found then
    raise exception 'Advance not found in this quarry, or already deleted'
      using errcode = 'P0002';
  end if;

  select * into v_calc from private.calculate_labour_payroll(
    v_quarry, v_row.labour_id, v_today, null
  );
  if v_row.advance_date < v_calc.period_start then
    raise exception 'Advance date is before the current payroll period'
      using errcode = '22023';
  end if;
  if v_row.advance_date > v_today then
    raise exception 'Future advance cannot be deleted' using errcode = '22023';
  end if;

  update public.labour_advances a
     set deleted_at = now(), deleted_by = (select auth.uid())
   where a.id = p_id and a.quarry_id = v_quarry
  returning a.* into v_row;
  return v_row;
end;
$$;

create function public.restore_labour_advance(p_id uuid)
returns public.labour_advances
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_today date := timezone(private.app_timezone(), now())::date;
  v_calc record;
  v_row public.labour_advances;
begin
  select a.* into v_row from public.labour_advances a
  where a.id = p_id and a.quarry_id = v_quarry and a.deleted_at is not null;
  if not found then
    raise exception 'Advance not found in this quarry, or is not deleted'
      using errcode = 'P0002';
  end if;

  perform 1 from public.labour l
  where l.id = v_row.labour_id and l.quarry_id = v_quarry
    and l.deleted_at is null
  for update;
  if not found then
    raise exception 'Restore the labour first — this advance belongs to a deleted labour'
      using errcode = '22023';
  end if;

  select a.* into v_row from public.labour_advances a
  where a.id = p_id and a.quarry_id = v_quarry and a.deleted_at is not null
  for update;
  if not found then
    raise exception 'Advance not found in this quarry, or is not deleted'
      using errcode = 'P0002';
  end if;
  if v_row.deleted_at <= now()
       - make_interval(days => private.deleted_retention_days()) then
    raise exception 'That record is outside the % day restore window',
      private.deleted_retention_days() using errcode = '22023';
  end if;

  select * into v_calc from private.calculate_labour_payroll(
    v_quarry, v_row.labour_id, v_today, null
  );
  if v_row.advance_date < v_calc.period_start then
    raise exception 'Advance date is before the current payroll period'
      using errcode = '22023';
  end if;
  if v_row.advance_date > v_today then
    raise exception 'Advance cannot be restored for a future date'
      using errcode = '22023';
  end if;
  if v_row.amount > v_calc.pending then
    raise exception 'Advance exceeds pending wages' using errcode = '22023';
  end if;

  update public.labour_advances a
     set deleted_at = null, deleted_by = null
   where a.id = p_id and a.quarry_id = v_quarry
  returning a.* into v_row;
  return v_row;
end;
$$;

-- ── Wage payment and salary-expense mirror ──────────────────────────────────
create function public.pay_labour_wages(
  p_labour_id uuid,
  p_amount numeric,
  p_paid_at timestamptz default now(),
  p_note text default '',
  p_id uuid default null
)
returns public.salary_payments
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_paid_at timestamptz := coalesce(p_paid_at, now());
  v_paid_date date;
  v_amount numeric;
  v_current record;
  v_calc record;
  v_full boolean;
  v_row public.salary_payments;
begin
  if p_amount is null
     or p_amount in ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric) then
    raise exception 'Salary amount must be finite'
      using errcode = '22023';
  end if;

  v_amount := round(p_amount, 2);
  if v_amount <= 0 or v_amount > 999999999999.99 then
    raise exception 'Salary amount must be between 0.01 and 999999999999.99'
      using errcode = '22023';
  end if;

  v_paid_date := timezone(private.app_timezone(), v_paid_at)::date;
  if v_paid_date > timezone(private.app_timezone(), now())::date then
    raise exception 'Salary payment cannot be recorded in the future'
      using errcode = '22023';
  end if;

  perform 1
  from public.labour l
  where l.id = p_labour_id
    and l.quarry_id = v_quarry
    and l.deleted_at is null
  for update;

  if not found then
    raise exception 'Labour is not available in this quarry'
      using errcode = 'P0002';
  end if;

  if p_id is not null and exists (
    select 1
    from public.expenses e
    where e.id = p_id
      and e.quarry_id = v_quarry
  ) then
    raise exception 'That id already belongs to an expense'
      using errcode = '23505';
  end if;

  if p_id is not null then
    select sp.* into v_row
    from public.salary_payments sp
    where sp.id = p_id
      and sp.quarry_id = v_quarry
    for update;

    if found then
      -- A caller-supplied id is the retry key. Its committed timestamp is
      -- authoritative because an omitted p_paid_at defaults to a fresh now()
      -- on every attempt.
      if v_row.quarry_id = v_quarry
         and v_row.labour_id = p_labour_id
         and v_row.amount = v_amount
         and v_row.note = coalesce(p_note, '')
         and v_row.deleted_at is null then
        return v_row;
      end if;
      raise exception 'That id already belongs to another salary payment'
        using errcode = '23505';
    end if;
  end if;

  select * into v_current
  from private.calculate_labour_payroll(
    v_quarry,
    p_labour_id,
    timezone(private.app_timezone(), now())::date,
    null
  );

  if v_paid_date < v_current.period_start then
    raise exception 'Salary payment date is before the current payroll period'
      using errcode = '22023';
  end if;

  if v_amount > v_current.pending then
    raise exception 'Salary payment exceeds current pending wages'
      using errcode = '22023';
  end if;

  select * into v_calc
  from private.calculate_labour_payroll(v_quarry, p_labour_id, v_paid_date, null);

  if v_amount > v_calc.pending then
    raise exception 'Salary payment exceeds pending wages'
      using errcode = '22023';
  end if;

  v_full := v_calc.pending > 0 and v_amount = v_calc.pending;

  insert into public.salary_payments (
    id, quarry_id, labour_id, amount, paid_at, note, settles_through
  ) values (
    coalesce(p_id, gen_random_uuid()), v_quarry, p_labour_id, v_amount,
    v_paid_at, coalesce(p_note, ''),
    case when v_full then v_paid_date else null end
  ) returning * into v_row;

  if v_full then
    update public.labour l
       set ot_hours = 0
     where l.id = p_labour_id
       and l.quarry_id = v_quarry
       and l.deleted_at is null;
  end if;

  return v_row;
end;
$$;

-- Keep the exact old signature so existing named and positional callers remain
-- valid, while moving validation and settlement behavior to the canonical RPC.
create or replace function public.record_labour_payment(
  p_labour_id uuid,
  p_amount numeric,
  p_paid_at timestamptz default now(),
  p_note text default '',
  p_id uuid default null
)
returns public.salary_payments
language plpgsql
security definer
set search_path = ''
as $$
begin
  return public.pay_labour_wages(
    p_labour_id, p_amount, p_paid_at, p_note, p_id
  );
end;
$$;

create or replace function private.sync_salary_payment()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_current record;
  v_calc record;
  v_spent_date date;
  v_today date := timezone(private.app_timezone(), now())::date;
  v_full boolean := false;
  v_old_labour_id uuid;
  v_existing public.salary_payments;
begin
  -- An unrelated expense edit must not re-evaluate an already settled mirror.
  if tg_op = 'UPDATE' then
    v_old_labour_id := old.labour_id;
    if old.category is not distinct from new.category
       and old.labour_id is not distinct from new.labour_id
       and old.amount is not distinct from new.amount
       and old.spent_at is not distinct from new.spent_at
       and old.ot_hours is not distinct from new.ot_hours
       and old.deleted_at is not distinct from new.deleted_at
       and old.deleted_by is not distinct from new.deleted_by then
      return null;
    end if;
  end if;

  -- Lock every affected worker in UUID order. This serializes mirror changes
  -- with advances and direct wage payments without introducing lock cycles.
  perform 1
  from public.labour l
  where l.quarry_id = new.quarry_id
    and (l.id = v_old_labour_id or l.id = new.labour_id)
  order by l.id
  for update;

  if new.deleted_at is not null then
    update public.salary_payments sp
       set deleted_at = new.deleted_at,
           deleted_by = new.deleted_by
     where sp.id = new.id
       and sp.quarry_id = new.quarry_id;
    return null;
  end if;

  if new.category = 'salary' and new.labour_id is not null then
    if not exists (
      select 1
      from public.labour l
      where l.id = new.labour_id
        and l.quarry_id = new.quarry_id
        and l.deleted_at is null
    ) then
      raise exception 'Labour is not available in this quarry'
        using errcode = 'P0002';
    end if;

    v_spent_date := timezone(private.app_timezone(), new.spent_at)::date;

    if v_spent_date > v_today then
      raise exception 'Salary expense cannot be recorded in the future'
        using errcode = '22023';
    end if;

    select * into v_current
    from private.calculate_labour_payroll(
      new.quarry_id, new.labour_id, v_today, new.id
    );

    -- An unchanged deleted mirror can return through any supported expense
    -- lifecycle path: whole-expense restore, category back to salary, or a
    -- cleared labour being re-selected. If a later settlement already controls
    -- the open period, revive the historical row without reclassifying it.
    select sp.* into v_existing
    from public.salary_payments sp
    where sp.id = new.id
      and sp.deleted_at is not null
    for update;

    if found then
      if v_existing.quarry_id is distinct from new.quarry_id
         or v_existing.labour_id is distinct from new.labour_id
         or v_existing.amount is distinct from new.amount
         or v_existing.paid_at is distinct from new.spent_at
         or v_existing.created_at is distinct from new.created_at then
        raise exception 'That id does not belong to this deleted salary expense mirror'
          using errcode = '23505';
      end if;

      if timezone(private.app_timezone(), v_existing.paid_at)::date
           < v_current.period_start then
        update public.salary_payments sp
           set deleted_at = null,
               deleted_by = null
         where sp.id = new.id
           and sp.quarry_id = new.quarry_id
           and sp.labour_id = new.labour_id
           and sp.amount = new.amount
           and sp.paid_at = new.spent_at
           and sp.deleted_at is not null;
        return null;
      end if;
    end if;

    if v_spent_date < v_current.period_start then
      raise exception 'Salary expense date is before the current payroll period'
        using errcode = '22023';
    end if;

    if new.amount > v_current.pending then
      raise exception 'Salary expense exceeds current pending wages'
        using errcode = '22023';
    end if;

    select * into v_calc
    from private.calculate_labour_payroll(
      new.quarry_id, new.labour_id, v_spent_date, new.id
    );

    if new.amount > v_calc.pending then
      raise exception 'Salary expense exceeds pending wages'
        using errcode = '22023';
    end if;

    v_full := v_calc.pending > 0 and new.amount = v_calc.pending;

    insert into public.salary_payments (
      id, quarry_id, labour_id, amount, paid_at, note, created_at,
      settles_through, deleted_at, deleted_by
    ) values (
      new.id, new.quarry_id, new.labour_id, new.amount, new.spent_at,
      case when new.ot_hours > 0
        then 'Salary expense (incl. OT)'
        else 'Salary expense'
      end,
      new.created_at,
      case when v_full then v_spent_date else null end,
      null, null
    )
    on conflict (id) do update
      set labour_id = excluded.labour_id,
          amount = excluded.amount,
          paid_at = excluded.paid_at,
          note = excluded.note,
          settles_through = excluded.settles_through,
          deleted_at = null,
          deleted_by = null;

    if v_full then
      update public.labour l
         set ot_hours = 0
       where l.id = new.labour_id
         and l.quarry_id = new.quarry_id
         and l.deleted_at is null;
    end if;
  else
    update public.salary_payments sp
       set deleted_at = now(),
           deleted_by = (select auth.uid())
     where sp.id = new.id
       and sp.quarry_id = new.quarry_id
       and sp.deleted_at is null;
  end if;

  return null;
end;
$$;

comment on function private.sync_salary_payment() is
  'Mirrors salary expenses by id, atomically classifies partial/full payroll settlement, and preserves mirror-owned delete/restore behavior.';

revoke all on function private.sync_salary_payment() from public;
revoke all on function private.sync_salary_payment() from anon;
revoke all on function private.sync_salary_payment() from authenticated;

-- Direct salary-payment lifecycle changes participate in the same worker-row
-- lock protocol as advances, payments and the expense mirror. This prevents a
-- settlement from disappearing or reappearing while another transaction is
-- calculating the worker's pending balance.
create or replace function public.soft_delete_salary_payment(p_id uuid)
returns public.salary_payments
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_row public.salary_payments;
begin
  if exists (
    select 1
    from public.expenses e
    where e.id = p_id
      and e.quarry_id = v_quarry
  ) then
    raise exception 'This salary payment comes from a salary expense. Delete the expense instead.'
      using errcode = '42501';
  end if;

  select sp.* into v_row
  from public.salary_payments sp
  where sp.id = p_id
    and sp.quarry_id = v_quarry
    and sp.deleted_at is null;

  if not found then
    raise exception 'Salary payment not found in this quarry, or already deleted'
      using errcode = 'P0002';
  end if;

  perform 1
  from public.labour l
  where l.id = v_row.labour_id
    and l.quarry_id = v_quarry
  for update;

  update public.salary_payments sp
     set deleted_at = now(),
         deleted_by = (select auth.uid())
   where sp.id = p_id
     and sp.quarry_id = v_quarry
     and sp.labour_id = v_row.labour_id
     and sp.deleted_at is null
  returning sp.* into v_row;

  if not found then
    raise exception 'Salary payment not found in this quarry, or already deleted'
      using errcode = 'P0002';
  end if;

  return v_row;
end;
$$;

create or replace function public.restore_salary_payment(p_id uuid)
returns public.salary_payments
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_today date := timezone(private.app_timezone(), now())::date;
  v_paid_date date;
  v_current record;
  v_calc record;
  v_labour_id uuid;
  v_full boolean;
  v_row public.salary_payments;
begin
  if exists (
    select 1
    from public.expenses e
    where e.id = p_id
      and e.quarry_id = v_quarry
  ) then
    raise exception 'This salary payment comes from a salary expense. Restore the expense instead.'
      using errcode = '42501';
  end if;

  select sp.* into v_row
  from public.salary_payments sp
  where sp.id = p_id
    and sp.quarry_id = v_quarry;

  if not found or v_row.deleted_at is null then
    raise exception 'Salary payment not found in this quarry, or is not deleted'
      using errcode = 'P0002';
  end if;

  v_labour_id := v_row.labour_id;

  perform 1
  from public.labour l
  where l.id = v_labour_id
    and l.quarry_id = v_quarry
    and l.deleted_at is null
  for update;

  if not found then
    raise exception 'Restore the labour first — this salary payment belongs to a deleted labour'
      using errcode = '22023';
  end if;

  -- Re-read after acquiring the worker mutex. The row may have changed while
  -- this transaction waited for an in-flight payroll write.
  select sp.* into v_row
  from public.salary_payments sp
  where sp.id = p_id
    and sp.quarry_id = v_quarry
    and sp.labour_id = v_labour_id
  for update;

  if not found or v_row.deleted_at is null then
    raise exception 'Salary payment not found in this quarry, or is not deleted'
      using errcode = 'P0002';
  end if;

  if v_row.deleted_at <= now() - make_interval(days => private.deleted_retention_days()) then
    raise exception 'That record is outside the % day restore window',
      private.deleted_retention_days()
      using errcode = '22023';
  end if;

  v_paid_date := timezone(private.app_timezone(), v_row.paid_at)::date;
  if v_paid_date > v_today then
    raise exception 'Salary payment cannot be restored with a future date'
      using errcode = '22023';
  end if;

  select * into v_current
  from private.calculate_labour_payroll(v_quarry, v_labour_id, v_today, v_row.id);

  -- A later live full settlement still controls the open period. Reviving this
  -- historical row unchanged must not alter that settlement or current pending.
  if v_paid_date < v_current.period_start then
    update public.salary_payments sp
       set deleted_at = null,
           deleted_by = null
     where sp.id = p_id
       and sp.quarry_id = v_quarry
       and sp.labour_id = v_labour_id
       and sp.deleted_at is not null
    returning sp.* into v_row;
    return v_row;
  end if;

  if v_row.amount > v_current.pending then
    raise exception 'Salary payment exceeds current pending wages'
      using errcode = '22023';
  end if;

  select * into v_calc
  from private.calculate_labour_payroll(
    v_quarry, v_labour_id, v_paid_date, v_row.id
  );

  if v_row.amount > v_calc.pending then
    raise exception 'Salary payment exceeds pending wages on its payment date'
      using errcode = '22023';
  end if;

  v_full := v_calc.pending > 0 and v_row.amount = v_calc.pending;

  update public.salary_payments sp
     set deleted_at = null,
         deleted_by = null,
         settles_through = case when v_full then v_paid_date else null end
   where sp.id = p_id
     and sp.quarry_id = v_quarry
     and sp.labour_id = v_labour_id
  returning sp.* into v_row;

  if v_full then
    update public.labour l
       set ot_hours = 0
     where l.id = v_labour_id
       and l.quarry_id = v_quarry
       and l.deleted_at is null;
  end if;

  return v_row;
end;
$$;

-- ── Labour parent cascade and exact-timestamp restore ownership ─────────────
create or replace function public.soft_delete_labour(p_id uuid)
returns public.labour
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_actor uuid := (select auth.uid());
  v_now timestamptz := now();
  v_row public.labour;
begin
  update public.labour l
     set deleted_at = v_now,
         deleted_by = v_actor
   where l.id = p_id
     and l.quarry_id = v_quarry
     and l.deleted_at is null
  returning l.* into v_row;

  if not found then
    raise exception 'Labour not found in this quarry, or already deleted'
      using errcode = 'P0002';
  end if;

  update public.labour_attendance a
     set deleted_at = v_now, deleted_by = v_actor, updated_at = v_now
   where a.quarry_id = v_quarry and a.labour_id = p_id
     and a.deleted_at is null;

  update public.labour_overtime_entries o
     set deleted_at = v_now, deleted_by = v_actor, updated_at = v_now
   where o.quarry_id = v_quarry and o.labour_id = p_id
     and o.deleted_at is null;

  update public.labour_advances a
     set deleted_at = v_now, deleted_by = v_actor
   where a.quarry_id = v_quarry and a.labour_id = p_id
     and a.deleted_at is null;

  update public.salary_payments sp
     set deleted_at = v_now, deleted_by = v_actor
   where sp.quarry_id = v_quarry and sp.labour_id = p_id
     and sp.deleted_at is null;

  return v_row;
end;
$$;

create or replace function public.restore_labour(p_id uuid)
returns public.labour
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_deleted_at timestamptz;
  v_row public.labour;
begin
  select l.* into v_row
  from public.labour l
  where l.id = p_id
    and l.quarry_id = v_quarry;

  if not found or v_row.deleted_at is null then
    raise exception 'Labour not found in this quarry, or is not deleted'
      using errcode = 'P0002';
  end if;

  if v_row.deleted_at <= now() - make_interval(days => private.deleted_retention_days()) then
    raise exception 'That record is outside the % day restore window',
      private.deleted_retention_days()
      using errcode = '22023';
  end if;

  v_deleted_at := v_row.deleted_at;

  update public.labour l
     set deleted_at = null,
         deleted_by = null
   where l.id = p_id
     and l.quarry_id = v_quarry
  returning l.* into v_row;

  update public.labour_attendance a
     set deleted_at = null, deleted_by = null, updated_at = now()
   where a.quarry_id = v_quarry and a.labour_id = p_id
     and a.deleted_at = v_deleted_at;

  update public.labour_overtime_entries o
     set deleted_at = null, deleted_by = null, updated_at = now()
   where o.quarry_id = v_quarry and o.labour_id = p_id
     and o.deleted_at = v_deleted_at;

  update public.labour_advances a
     set deleted_at = null, deleted_by = null
   where a.quarry_id = v_quarry and a.labour_id = p_id
     and a.deleted_at = v_deleted_at;

  update public.salary_payments sp
     set deleted_at = null, deleted_by = null
   where sp.quarry_id = v_quarry and sp.labour_id = p_id
     and sp.deleted_at = v_deleted_at
     and (
       not exists (
         select 1
         from public.expenses e
         where e.id = sp.id
           and e.quarry_id = v_quarry
       )
       or exists (
         select 1
         from public.expenses e
         where e.id = sp.id
           and e.quarry_id = v_quarry
           and e.labour_id = p_id
           and e.category = 'salary'
           and e.deleted_at is null
       )
     );

  return v_row;
end;
$$;

-- ── Function privileges ─────────────────────────────────────────────────────
revoke all on function public.save_labour_worker(
  uuid, text, text, text, public.labour_wage_type, numeric, numeric, date
) from public;
revoke all on function public.save_labour_worker(
  uuid, text, text, text, public.labour_wage_type, numeric, numeric, date
) from anon;
grant execute on function public.save_labour_worker(
  uuid, text, text, text, public.labour_wage_type, numeric, numeric, date
) to authenticated;

revoke all on function public.labour_payroll_summary(date) from public;
revoke all on function public.labour_payroll_summary(date) from anon;
grant execute on function public.labour_payroll_summary(date) to authenticated;

revoke all on function public.labour_attendance_month(uuid, date) from public;
revoke all on function public.labour_attendance_month(uuid, date) from anon;
grant execute on function public.labour_attendance_month(uuid, date) to authenticated;

revoke all on function public.labour_wage_ledger(uuid, date, integer, integer) from public;
revoke all on function public.labour_wage_ledger(uuid, date, integer, integer) from anon;
grant execute on function public.labour_wage_ledger(uuid, date, integer, integer) to authenticated;

revoke all on function public.labour_history_counts(uuid) from public;
revoke all on function public.labour_history_counts(uuid) from anon;
grant execute on function public.labour_history_counts(uuid) to authenticated;

revoke all on function public.set_labour_attendance(uuid, date, public.labour_attendance_status) from public;
revoke all on function public.set_labour_attendance(uuid, date, public.labour_attendance_status) from anon;
grant execute on function public.set_labour_attendance(uuid, date, public.labour_attendance_status) to authenticated;

revoke all on function public.log_labour_overtime(uuid, date, numeric, numeric, text, uuid) from public;
revoke all on function public.log_labour_overtime(uuid, date, numeric, numeric, text, uuid) from anon;
grant execute on function public.log_labour_overtime(uuid, date, numeric, numeric, text, uuid) to authenticated;

revoke all on function public.record_labour_advance(uuid, date, numeric, public.payment_method, text, uuid) from public;
revoke all on function public.record_labour_advance(uuid, date, numeric, public.payment_method, text, uuid) from anon;
grant execute on function public.record_labour_advance(uuid, date, numeric, public.payment_method, text, uuid) to authenticated;

revoke all on function public.soft_delete_labour_overtime(uuid) from public;
revoke all on function public.soft_delete_labour_overtime(uuid) from anon;
grant execute on function public.soft_delete_labour_overtime(uuid) to authenticated;

revoke all on function public.restore_labour_overtime(uuid) from public;
revoke all on function public.restore_labour_overtime(uuid) from anon;
grant execute on function public.restore_labour_overtime(uuid) to authenticated;

revoke all on function public.soft_delete_labour_advance(uuid) from public;
revoke all on function public.soft_delete_labour_advance(uuid) from anon;
grant execute on function public.soft_delete_labour_advance(uuid) to authenticated;

revoke all on function public.restore_labour_advance(uuid) from public;
revoke all on function public.restore_labour_advance(uuid) from anon;
grant execute on function public.restore_labour_advance(uuid) to authenticated;

revoke all on function public.pay_labour_wages(uuid, numeric, timestamptz, text, uuid) from public;
revoke all on function public.pay_labour_wages(uuid, numeric, timestamptz, text, uuid) from anon;
grant execute on function public.pay_labour_wages(uuid, numeric, timestamptz, text, uuid) to authenticated;

revoke all on function public.record_labour_payment(uuid, numeric, timestamptz, text, uuid) from public;
revoke all on function public.record_labour_payment(uuid, numeric, timestamptz, text, uuid) from anon;
grant execute on function public.record_labour_payment(uuid, numeric, timestamptz, text, uuid) to authenticated;

revoke all on function public.soft_delete_salary_payment(uuid) from public;
revoke all on function public.soft_delete_salary_payment(uuid) from anon;
grant execute on function public.soft_delete_salary_payment(uuid) to authenticated;

revoke all on function public.restore_salary_payment(uuid) from public;
revoke all on function public.restore_salary_payment(uuid) from anon;
grant execute on function public.restore_salary_payment(uuid) to authenticated;

-- Replacements keep their established signatures and authenticated reachability.
revoke all on function public.soft_delete_labour(uuid) from public;
revoke all on function public.soft_delete_labour(uuid) from anon;
grant execute on function public.soft_delete_labour(uuid) to authenticated;

revoke all on function public.restore_labour(uuid) from public;
revoke all on function public.restore_labour(uuid) from anon;
grant execute on function public.restore_labour(uuid) to authenticated;
