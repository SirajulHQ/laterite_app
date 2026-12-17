-- 0037 — Frozen labour assignments and dispatcher identity on loads
alter table public.loads
  add column labour_ids uuid[] not null default '{}',
  add column labour_names text[] not null default '{}',
  add column dispatcher_name text not null default '';

alter table public.loads
  add constraint loads_labour_cardinality_ck
    check (cardinality(labour_ids) = cardinality(labour_names)),
  add constraint loads_labour_no_null_ids_ck
    check (array_position(labour_ids, null) is null),
  add constraint loads_labour_no_null_names_ck
    check (array_position(labour_names, null) is null);

comment on column public.loads.labour_ids is
  'Labour master IDs assigned to this load. Editable by a quarry superuser.';
comment on column public.loads.labour_names is
  'Frozen names matching labour_ids in order. Server-derived and immutable directly.';
comment on column public.loads.dispatcher_name is
  'Profile name of the user who created the load, frozen at creation.';

create or replace function private.freeze_load_labour()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_id uuid;
  v_name text;
  v_index integer;
  v_names text[] := '{}';
begin
  new.labour_ids := coalesce(new.labour_ids, '{}');

  if cardinality(new.labour_ids) <>
     cardinality(array(select distinct x from unnest(new.labour_ids) x)) then
    raise exception 'A labourer can only be assigned once' using errcode = '22023';
  end if;

  foreach v_id in array new.labour_ids loop
    v_name := null;
    if tg_op = 'UPDATE' then
      v_index := array_position(old.labour_ids, v_id);
      if v_index is not null then
        v_name := old.labour_names[v_index];
      end if;
    end if;

    if v_name is null then
      select l.name into v_name
      from public.labour l
      where l.quarry_id = new.quarry_id
        and l.id = v_id
        and l.deleted_at is null;
    end if;

    if v_name is null then
      raise exception 'Labour is not available in this quarry'
        using errcode = 'P0002';
    end if;
    v_names := array_append(v_names, v_name);
  end loop;

  new.labour_names := v_names;
  return new;
end;
$$;

revoke all on function private.freeze_load_labour() from public;

create trigger loads_freeze_labour
  before insert or update of labour_ids on public.loads
  for each row execute function private.freeze_load_labour();

create or replace function private.freeze_load_dispatcher()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  select p.name into new.dispatcher_name
  from public.profiles p
  where p.id = auth.uid();
  new.dispatcher_name := coalesce(new.dispatcher_name, '');
  return new;
end;
$$;

revoke all on function private.freeze_load_dispatcher() from public;

create trigger loads_freeze_dispatcher
  before insert on public.loads
  for each row execute function private.freeze_load_dispatcher();

grant update (labour_ids) on table public.loads to authenticated;

-- Remove the previous overload before introducing the final defaulted array.
drop function public.create_load(
  uuid, uuid, uuid, numeric, numeric, numeric,
  public.payment_status, public.payment_method, numeric,
  public.measurement_unit, text, text, text, timestamptz, uuid
);

create function public.create_load(
  p_customer_id    uuid,
  p_truck_id       uuid,
  p_product_id     uuid,
  p_quantity       numeric,
  p_rate           numeric,
  p_total_amount   numeric,
  p_payment_status public.payment_status default 'credit',
  p_payment_method public.payment_method default 'cash',
  p_paid_amount    numeric default 0,
  p_unit           public.measurement_unit default null,
  p_driver_name    text default '',
  p_driver_phone   text default '',
  p_notes          text default '',
  p_loaded_at      timestamptz default now(),
  p_id             uuid default null,
  p_labour_ids     uuid[] default '{}'
)
returns public.loads
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_unit public.measurement_unit;
  v_name text;
  v_dispatcher text;
  v_load public.loads;
begin
  if p_quantity is null or p_quantity <= 0 then
    raise exception 'Quantity must be greater than zero' using errcode = '22023';
  end if;

  select coalesce(p_unit, pr.unit), pr.name
    into v_unit, v_name
  from public.products pr
  where pr.id = p_product_id
    and pr.quarry_id = v_quarry
    and pr.deleted_at is null;

  if v_unit is null then
    raise exception 'Product is not available in this quarry' using errcode = 'P0002';
  end if;

  select p.name into v_dispatcher
  from public.profiles p
  where p.id = auth.uid();

  insert into public.loads (
    id, quarry_id, customer_id, truck_id, product_id, product_name,
    driver_name, driver_phone, quantity, unit, rate, total_amount,
    payment_status, payment_method, paid_amount, notes, loaded_at,
    labour_ids, dispatcher_name
  ) values (
    coalesce(p_id, gen_random_uuid()), v_quarry,
    p_customer_id, p_truck_id, p_product_id, v_name,
    coalesce(p_driver_name, ''), coalesce(p_driver_phone, ''),
    p_quantity, v_unit, p_rate, p_total_amount,
    p_payment_status, p_payment_method, coalesce(p_paid_amount, 0),
    coalesce(p_notes, ''), coalesce(p_loaded_at, now()),
    coalesce(p_labour_ids, '{}'), coalesce(v_dispatcher, '')
  ) returning * into v_load;

  if coalesce(p_paid_amount, 0) > 0 and p_payment_method <> 'credit' then
    insert into public.payments (
      id, quarry_id, customer_id, load_id, amount, method, notes, paid_at
    ) values (
      gen_random_uuid(), v_quarry, p_customer_id, v_load.id,
      p_paid_amount, p_payment_method, 'Collected at loading', v_load.loaded_at
    );
  end if;

  perform private.sync_load_payment_state(v_quarry, v_load.id);
  select l.* into v_load from public.loads l where l.id = v_load.id;
  return v_load;
end;
$$;

comment on function public.create_load is
  'Creates a load transactionally, freezing product, labour names, dispatcher and payment state.';

revoke all on function public.create_load(
  uuid, uuid, uuid, numeric, numeric, numeric,
  public.payment_status, public.payment_method, numeric,
  public.measurement_unit, text, text, text, timestamptz, uuid, uuid[]
) from public;
revoke all on function public.create_load(
  uuid, uuid, uuid, numeric, numeric, numeric,
  public.payment_status, public.payment_method, numeric,
  public.measurement_unit, text, text, text, timestamptz, uuid, uuid[]
) from anon;
grant execute on function public.create_load(
  uuid, uuid, uuid, numeric, numeric, numeric,
  public.payment_status, public.payment_method, numeric,
  public.measurement_unit, text, text, text, timestamptz, uuid, uuid[]
) to authenticated;
