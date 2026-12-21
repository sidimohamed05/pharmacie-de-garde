-- =============================================================================
-- Dawaï — 029_sales_partitions
-- The sales record (027) made ready for years of sales in thousands of pharmacies.
--
--   1. private.sales becomes a table split by month (declarative partitioning, RANGE on sold_at,
--      months in Nouakchott time = UTC). Every existing row is copied; the migration stops (and
--      nothing changes) if the count, the totals or the fingerprint of the rows differ.
--      The numbers are kept in private.migration_checks for the test.
--      Partitions: from the month of the first sale to 36 months ahead, + a DEFAULT partition
--      (a sale outside every month is never lost).
--      What changes: the primary key is (id, sold_at) (a split table needs the date in it), and
--      reservation_id is no longer unique (same reason): mark_reservation_collected now changes
--      the reservation only if it is still « accepted », so a reservation is sold once.
--   2. Two summaries, written by a trigger on every sale (insert, update, delete):
--        private.sales_daily  (pharmacy, day, medicine): sales, boxes, revenue, and the sales
--                             without a price counted apart.
--        private.sales_hourly (pharmacy, day, hour, seller): for « by hour » and « by member ».
--      private.rebuild_sales_summary(from, to) recomputes them from the sales (filled here).
--   3. pharmacy_stats reads the summaries only (same result as 027, checked by the test).
--      pharmacy_sales (CSV) still reads every sale.
--   4. Supervisor: sales_partitions() (until when the months exist; the panel warns under 6 months
--      left) and add_sales_partitions(months). No cron.
--      From the SQL Editor: select private.add_sales_partitions(12);
--
-- No client reads a sale, a summary or a partition (RLS on, every privilege revoked).
-- Run once, as a whole, after 028. Then supabase/tests/029_sales_partitions_test.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0. Checks kept by migrations for their tests
-- -----------------------------------------------------------------------------
create table if not exists private.migration_checks (
  name text primary key,
  before jsonb not null,
  after jsonb not null,
  checked_at timestamptz not null default now()
);
alter table private.migration_checks enable row level security;
revoke all on private.migration_checks from public, anon, authenticated;

-- Count, totals and an md5 of every row of a sales table (old or new): equal = nothing lost or changed.
create function private.sales_fingerprint(p_table regclass)
returns jsonb
language plpgsql stable set search_path = ''
as $$
declare
  v_result jsonb;
begin
  execute format($q$
    select jsonb_build_object(
      'rows', count(*),
      'boxes', coalesce(sum(quantity), 0),
      'revenue', coalesce(sum(amount), 0),
      'unpriced', count(*) filter (where unit_price is null),
      'pharmacies', count(distinct pharmacy_id),
      'first', min(sold_at),
      'last', max(sold_at),
      'md5', md5(coalesce(string_agg(row(id, pharmacy_id, medicine_id, quantity, unit_price, amount,
                                         sold_by, source, reservation_id, sold_at)::text, ',' order by id, sold_at), '')))
    from %s $q$, p_table) into v_result;
  return v_result;
end;
$$;

-- -----------------------------------------------------------------------------
-- 1. Sales split by month
-- -----------------------------------------------------------------------------
-- The 027 table keeps its rows until they are copied (section 3), under another name, so the new
-- table is created with its final name: no table of this file is ever renamed. (The SQL Editor
-- offers to add « enable row level security » for each new table at the end of the script: with a
-- renamed table, that added line failed. Every table here has RLS on, under its final name.)
lock table private.sales in exclusive mode;  -- no sale until the copy is done
alter table private.sales rename to sales_027;

create table private.sales (
  id uuid not null default gen_random_uuid(),
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  -- No cascade (027): a medicine with sales is never deleted.
  medicine_id uuid not null references public.medicines (id),
  quantity integer not null check (quantity between 1 and 100000),
  unit_price numeric(12, 2) check (unit_price is null or unit_price > 0),  -- null: no price at that moment
  amount numeric(14, 2) generated always as (quantity * unit_price) stored,
  sold_by uuid references public.profiles (id) on delete set null,
  source text not null check (source in ('sale', 'reservation')),
  reservation_id uuid references public.reservations (id) on delete set null,
  sold_at timestamptz not null default now(),
  constraint sales_id_sold_at_pkey primary key (id, sold_at)
) partition by range (sold_at);
alter table private.sales enable row level security;
revoke all on private.sales from public, anon, authenticated;

-- Name of the partition of a month: private.sales_2026_12.
create function private.sales_partition_name(p_month date)
returns text
language sql immutable set search_path = ''
as $$ select 'sales_' || to_char(date_trunc('month', p_month), 'YYYY_MM') $$;

-- First instant of a month in Nouakchott (UTC+0, no summer time).
create function private.month_start(p_month date)
returns timestamptz
language sql stable set search_path = ''
as $$ select date_trunc('month', p_month)::timestamp at time zone private.stats_time_zone() $$;

-- Closes a partition to every client (RLS on, no privilege). The parent's checks still apply.
create function private.close_sales_partition(p_name text)
returns void
language plpgsql set search_path = ''
as $$
begin
  execute format('alter table private.%I enable row level security', p_name);
  execute format('revoke all on private.%I from public, anon, authenticated', p_name);
end;
$$;

-- -----------------------------------------------------------------------------
-- 2. Summaries
-- -----------------------------------------------------------------------------
create table private.sales_daily (
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  day date not null,                     -- Nouakchott day of the sale
  medicine_id uuid not null references public.medicines (id),
  sales_count integer not null check (sales_count > 0),
  units integer not null check (units > 0),
  revenue numeric(16, 2) not null default 0,       -- sales with a price only
  unpriced_count integer not null default 0 check (unpriced_count between 0 and sales_count),
  unpriced_units integer not null default 0 check (unpriced_units between 0 and units),
  primary key (pharmacy_id, day, medicine_id)
);
create index sales_daily_medicine_idx on private.sales_daily (medicine_id);

create table private.sales_hourly (
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  day date not null,
  hour smallint not null check (hour between 0 and 23),
  -- No foreign key: when an account is deleted, the sales' trigger moves its rows to « nobody » (null).
  sold_by uuid,
  sales_count integer not null check (sales_count > 0),
  units integer not null check (units > 0),
  revenue numeric(16, 2) not null default 0,
  unpriced_count integer not null default 0 check (unpriced_count between 0 and sales_count),
  constraint sales_hourly_key unique nulls not distinct (pharmacy_id, day, hour, sold_by)
);

alter table private.sales_daily enable row level security;
alter table private.sales_hourly enable row level security;
revoke all on private.sales_daily, private.sales_hourly from public, anon, authenticated;

-- Adds (p_sign = 1) or takes away (-1) one sale in both summaries.
-- (The fields one by one: in a trigger, OLD / NEW are rows of the partition, not of private.sales.)
create function private.sales_summary_add(
  p_sign integer, p_pharmacy_id uuid, p_medicine_id uuid, p_sold_by uuid, p_sold_at timestamptz,
  p_quantity integer, p_unit_price numeric, p_amount numeric
)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_local timestamp := p_sold_at at time zone private.stats_time_zone();
  v_day date := v_local::date;
  v_hour smallint := extract(hour from v_local)::smallint;
  v_revenue numeric := coalesce(p_amount, 0);
  v_unpriced integer := (p_unit_price is null)::integer;
begin
  if p_sign = 1 then
    insert into private.sales_daily as d (pharmacy_id, day, medicine_id, sales_count, units, revenue, unpriced_count, unpriced_units)
    values (p_pharmacy_id, v_day, p_medicine_id, 1, p_quantity, v_revenue, v_unpriced, v_unpriced * p_quantity)
    on conflict (pharmacy_id, day, medicine_id) do update
    set sales_count = d.sales_count + 1, units = d.units + excluded.units, revenue = d.revenue + excluded.revenue,
        unpriced_count = d.unpriced_count + excluded.unpriced_count, unpriced_units = d.unpriced_units + excluded.unpriced_units;

    insert into private.sales_hourly as h (pharmacy_id, day, hour, sold_by, sales_count, units, revenue, unpriced_count)
    values (p_pharmacy_id, v_day, v_hour, p_sold_by, 1, p_quantity, v_revenue, v_unpriced)
    on conflict (pharmacy_id, day, hour, sold_by) do update
    set sales_count = h.sales_count + 1, units = h.units + excluded.units, revenue = h.revenue + excluded.revenue,
        unpriced_count = h.unpriced_count + excluded.unpriced_count;
  else
    -- The row may already be gone (pharmacy deleted: both cascade). Last sale of a row: the row goes.
    delete from private.sales_daily
    where pharmacy_id = p_pharmacy_id and day = v_day and medicine_id = p_medicine_id and sales_count = 1;
    if not found then
      update private.sales_daily
      set sales_count = sales_count - 1, units = units - p_quantity, revenue = revenue - v_revenue,
          unpriced_count = unpriced_count - v_unpriced, unpriced_units = unpriced_units - v_unpriced * p_quantity
      where pharmacy_id = p_pharmacy_id and day = v_day and medicine_id = p_medicine_id;
    end if;

    delete from private.sales_hourly
    where pharmacy_id = p_pharmacy_id and day = v_day and hour = v_hour and sold_by is not distinct from p_sold_by
      and sales_count = 1;
    if not found then
      update private.sales_hourly
      set sales_count = sales_count - 1, units = units - p_quantity, revenue = revenue - v_revenue,
          unpriced_count = unpriced_count - v_unpriced
      where pharmacy_id = p_pharmacy_id and day = v_day and hour = v_hour and sold_by is not distinct from p_sold_by;
    end if;
  end if;
end;
$$;

-- Every sale, and every change or removal of one (merge of a medicine, deleted account, ...).
create function private.sales_to_summary()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'UPDATE'
     and (old.pharmacy_id, old.medicine_id, old.sold_by, old.sold_at, old.quantity, old.unit_price)
         is not distinct from (new.pharmacy_id, new.medicine_id, new.sold_by, new.sold_at, new.quantity, new.unit_price) then
    return null;  -- e.g. reservation_id set to null: nothing counted changes
  end if;
  if tg_op in ('UPDATE', 'DELETE') then
    perform private.sales_summary_add(-1, old.pharmacy_id, old.medicine_id, old.sold_by, old.sold_at,
                                      old.quantity, old.unit_price, old.amount);
  end if;
  if tg_op in ('UPDATE', 'INSERT') then
    perform private.sales_summary_add(1, new.pharmacy_id, new.medicine_id, new.sold_by, new.sold_at,
                                      new.quantity, new.unit_price, new.amount);
  end if;
  return null;
end;
$$;

-- Recomputes both summaries from the sales, for the Nouakchott days from .. to (null: all).
-- Sales are locked for writing meanwhile, so no sale is counted twice or missed.
create function private.rebuild_sales_summary(p_from date default null, p_to date default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_tz constant text := private.stats_time_zone();
  v_start timestamptz := case when p_from is not null then p_from::timestamp at time zone v_tz end;
  v_end timestamptz := case when p_to is not null then (p_to + 1)::timestamp at time zone v_tz end;
  v_daily bigint;
  v_hourly bigint;
begin
  lock table private.sales in share row exclusive mode;
  delete from private.sales_daily where (p_from is null or day >= p_from) and (p_to is null or day <= p_to);
  delete from private.sales_hourly where (p_from is null or day >= p_from) and (p_to is null or day <= p_to);

  insert into private.sales_daily (pharmacy_id, day, medicine_id, sales_count, units, revenue, unpriced_count, unpriced_units)
  select s.pharmacy_id, (s.sold_at at time zone v_tz)::date, s.medicine_id, count(*), sum(s.quantity), coalesce(sum(s.amount), 0),
         count(*) filter (where s.unit_price is null), coalesce(sum(s.quantity) filter (where s.unit_price is null), 0)
  from private.sales s
  where (v_start is null or s.sold_at >= v_start) and (v_end is null or s.sold_at < v_end)
  group by 1, 2, 3;
  get diagnostics v_daily = row_count;

  insert into private.sales_hourly (pharmacy_id, day, hour, sold_by, sales_count, units, revenue, unpriced_count)
  select s.pharmacy_id, (s.sold_at at time zone v_tz)::date, extract(hour from s.sold_at at time zone v_tz)::smallint, s.sold_by,
         count(*), sum(s.quantity), coalesce(sum(s.amount), 0), count(*) filter (where s.unit_price is null)
  from private.sales s
  where (v_start is null or s.sold_at >= v_start) and (v_end is null or s.sold_at < v_end)
  group by 1, 2, 3, 4;
  get diagnostics v_hourly = row_count;

  return jsonb_build_object('daily_rows', v_daily, 'hourly_rows', v_hourly);
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. Copy of the 027 sales into the split table, then the old table goes
-- -----------------------------------------------------------------------------
do $$
declare
  v_first date := date_trunc('month', coalesce((select min(sold_at) at time zone private.stats_time_zone() from private.sales_027),
                                               now() at time zone private.stats_time_zone()))::date;
  v_last date := (date_trunc('month', now() at time zone private.stats_time_zone()) + interval '36 months')::date;
  v_month date;
  v_name text;
  v_before jsonb;
  v_after jsonb;
begin
  v_month := v_first;
  while v_month <= v_last loop
    v_name := private.sales_partition_name(v_month);
    execute format('create table private.%I partition of private.sales for values from (%L) to (%L)',
                   v_name, private.month_start(v_month), private.month_start((v_month + interval '1 month')::date));
    perform private.close_sales_partition(v_name);
    v_month := (v_month + interval '1 month')::date;
  end loop;
  create table private.sales_default partition of private.sales default;
  perform private.close_sales_partition('sales_default');

  insert into private.sales (id, pharmacy_id, medicine_id, quantity, unit_price, sold_by, source, reservation_id, sold_at)
  select id, pharmacy_id, medicine_id, quantity, unit_price, sold_by, source, reservation_id, sold_at from private.sales_027;

  v_before := private.sales_fingerprint('private.sales_027');
  v_after := private.sales_fingerprint('private.sales');
  if v_before is distinct from v_after then
    raise exception 'sales_copy_mismatch' using detail = format('before %s / after %s', v_before, v_after);
  end if;
  insert into private.migration_checks (name, before, after) values ('029_sales_partitions', v_before, v_after)
  on conflict (name) do update set before = excluded.before, after = excluded.after, checked_at = now();
end;
$$;

drop table private.sales_027;

-- Indexes (created on every partition, present and future).
create index sales_pharmacy_sold_at_idx on private.sales (pharmacy_id, sold_at);
create index sales_medicine_idx on private.sales (medicine_id);                                    -- merge, medicine deletion
create index sales_sold_by_idx on private.sales (sold_by) where sold_by is not null;              -- account deletion
create index sales_reservation_idx on private.sales (reservation_id) where reservation_id is not null;

select private.rebuild_sales_summary();

create trigger sales_to_summary
after insert or update or delete on private.sales
for each row execute function private.sales_to_summary();

-- -----------------------------------------------------------------------------
-- 4. A reservation is sold once (reservation_id is no longer unique)
-- -----------------------------------------------------------------------------
create or replace function private.mark_reservation_collected(p_reservation_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_res public.reservations := private.member_reservation(p_reservation_id);
  v_left integer;
  v_price numeric;
begin
  if private.reservation_status(v_res.status, v_res.expires_at) = 'expired' then
    raise exception 'reservation_expired';
  end if;
  if v_res.status <> 'accepted' then
    raise exception 'not_accepted';
  end if;

  -- Still « accepted » at this moment (the row is locked by member_reservation; checked again here).
  update public.reservations
  set status = 'collected', collected_at = now(), handled_by = (select auth.uid())
  where id = v_res.id and status = 'accepted';
  if not found then
    raise exception 'not_accepted';
  end if;

  update public.inventory
  set quantity = quantity - v_res.quantity
  where pharmacy_id = v_res.pharmacy_id and medicine_id = v_res.medicine_id and quantity >= v_res.quantity
  returning quantity, sale_price into v_left, v_price;
  if not found then
    if exists (select 1 from public.inventory where pharmacy_id = v_res.pharmacy_id and medicine_id = v_res.medicine_id) then
      raise exception 'insufficient_stock';
    end if;
    raise exception 'not_in_stock_list';
  end if;

  insert into private.sales (pharmacy_id, medicine_id, quantity, unit_price, sold_by, source, reservation_id)
  values (v_res.pharmacy_id, v_res.medicine_id, v_res.quantity, v_price, (select auth.uid()), 'reservation', v_res.id);

  return jsonb_build_object('medicine_id', v_res.medicine_id, 'quantity', v_left);
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. Months ahead (supervisor)
-- -----------------------------------------------------------------------------
-- Below this many months left, the supervisor panel warns.
create function private.sales_partitions_warn_months()
returns integer
language sql immutable set search_path = ''
as $$ select 6 $$;

-- Months that have their partition, oldest first.
create function private.sales_partition_months()
returns setof date
language sql stable set search_path = ''
as $$
  select to_date(substr(c.relname, 7), 'YYYY_MM')
  from pg_inherits i
  join pg_class c on c.oid = i.inhrelid
  where i.inhparent = 'private.sales'::regclass and c.relname ~ '^sales_[0-9]{4}_[0-9]{2}$'
  order by 1
$$;

-- First month, from this one on, that has no partition: the months are covered without a gap until it.
create function private.sales_first_missing_month()
returns date
language plpgsql stable set search_path = ''
as $$
declare
  v_month date := date_trunc('month', now() at time zone private.stats_time_zone())::date;
begin
  while exists (select 1 from private.sales_partition_months() m where m = v_month) loop
    v_month := (v_month + interval '1 month')::date;
  end loop;
  return v_month;
end;
$$;

create function private.sales_partitions()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_this_month date := date_trunc('month', now() at time zone private.stats_time_zone())::date;
  v_missing date := private.sales_first_missing_month();
  v_left integer;
begin
  -- Whole months after this one covered without a gap (a lone far month does not count).
  v_left := greatest(0, (extract(year from age(v_missing, v_this_month)) * 12 + extract(month from age(v_missing, v_this_month)))::integer - 1);
  return jsonb_build_object(
    'first_month', (select min(m) from private.sales_partition_months() m),
    'last_month', case when v_missing > v_this_month then (v_missing - interval '1 month')::date end,
    'covered_until', private.month_start(v_missing),
    'partitions', (select count(*) from private.sales_partition_months()),
    'months_left', v_left,
    'warn_below_months', private.sales_partitions_warn_months(),
    'warning', v_left < private.sales_partitions_warn_months(),
    'default_rows', (select count(*) from private.sales_default));
end;
$$;

-- The partition of one month. Sales already waiting in the DEFAULT partition for that month are
-- moved into it, and the summaries of that month recomputed. Returns true if it was created.
create function private.create_sales_partition(p_month date)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_month date := date_trunc('month', p_month)::date;
  v_name text := private.sales_partition_name(p_month);
  v_from timestamptz := private.month_start(v_month);
  v_to timestamptz := private.month_start((v_month + interval '1 month')::date);
  v_waiting boolean;
begin
  if exists (select 1 from private.sales_partition_months() m where m = v_month) then
    return false;
  end if;
  lock table private.sales in share row exclusive mode;
  select exists (select 1 from private.sales_default where sold_at >= v_from and sold_at < v_to) into v_waiting;
  if not v_waiting then
    execute format('create table private.%I partition of private.sales for values from (%L) to (%L)', v_name, v_from, v_to);
  else
    alter table private.sales detach partition private.sales_default;
    execute format('create table private.%I partition of private.sales for values from (%L) to (%L)', v_name, v_from, v_to);
    with moved as (
      delete from private.sales_default where sold_at >= v_from and sold_at < v_to
      returning id, pharmacy_id, medicine_id, quantity, unit_price, sold_by, source, reservation_id, sold_at
    )
    insert into private.sales (id, pharmacy_id, medicine_id, quantity, unit_price, sold_by, source, reservation_id, sold_at)
    select * from moved;
    alter table private.sales attach partition private.sales_default default;
    -- The insert above counted them a second time: that month is recomputed from the sales.
    perform private.rebuild_sales_summary(v_month, (v_month + interval '1 month')::date - 1);
  end if;
  perform private.close_sales_partition(v_name);
  return true;
end;
$$;

-- p_months more months from the first one missing after this month (1–120).
create function private.add_sales_partitions(p_months integer default 12)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_next date;
  v_created integer := 0;
begin
  if p_months is null or p_months < 1 or p_months > 120 then
    raise exception 'invalid_months';
  end if;
  perform pg_advisory_xact_lock(hashtext('add_sales_partitions'));
  v_next := private.sales_first_missing_month();
  for i in 1 .. p_months loop
    if private.create_sales_partition(v_next) then
      v_created := v_created + 1;
    end if;
    v_next := (v_next + interval '1 month')::date;
  end loop;
  return private.sales_partitions() || jsonb_build_object('created', v_created);
end;
$$;

create function public.sales_partitions()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  return private.sales_partitions();
end;
$$;
comment on function public.sales_partitions() is 'Refuses anonymous users (015) and non-supervisors, then runs private.sales_partitions.';

create function public.add_sales_partitions(p_months integer default 12)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_result jsonb;
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  v_result := private.add_sales_partitions(p_months);
  perform private.log_admin('sales_partitions_added', null, (v_result ->> 'last_month'),
                            jsonb_build_object('months', p_months, 'created', v_result -> 'created'));
  return v_result;
end;
$$;
comment on function public.add_sales_partitions(integer) is 'Refuses anonymous users (015) and non-supervisors, then runs private.add_sales_partitions.';

-- -----------------------------------------------------------------------------
-- 6. Statistics (027) from the summaries. Same result; « by member » ties ordered by user_id.
-- -----------------------------------------------------------------------------
create or replace function private.pharmacy_stats(p_pharmacy_id uuid, p_from date, p_to date)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_tz constant text := private.stats_time_zone();
  v_low constant integer := private.pro_low_stock();
  v_days integer;
  v_start timestamptz;
  v_end timestamptz;
  v_result jsonb;
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from >= private.stats_max_days() then
    raise exception 'invalid_period';
  end if;
  v_days := p_to - p_from + 1;
  v_start := p_from::timestamp at time zone v_tz;
  v_end := (p_to + 1)::timestamp at time zone v_tz;

  -- A row's revenue counts only if the row has a priced sale (027: no priced sale = revenue 0, not 0.00).
  with d as (
    select x.*, x.sales_count > x.unpriced_count as priced
    from private.sales_daily x
    where x.pharmacy_id = p_pharmacy_id and x.day between p_from and p_to
  ),
  h as (
    select x.*, x.sales_count > x.unpriced_count as priced
    from private.sales_hourly x
    where x.pharmacy_id = p_pharmacy_id and x.day between p_from and p_to
  ),
  per_medicine as (
    select d.medicine_id, m.name, m.form,
           sum(d.units)::integer as boxes, sum(d.sales_count)::integer as sales,
           coalesce(sum(d.revenue) filter (where d.priced), 0) as revenue,
           sum(d.unpriced_count)::integer as unpriced_sales
    from d join public.medicines m on m.id = d.medicine_id
    group by d.medicine_id, m.name, m.form
  ),
  r as (
    select private.reservation_status(x.status, x.expires_at) as status
    from public.reservations x
    where x.pharmacy_id = p_pharmacy_id and x.created_at >= v_start and x.created_at < v_end
  )
  select jsonb_build_object(
    'period', jsonb_build_object('from', p_from, 'to', p_to, 'days', v_days, 'time_zone', v_tz),
    'recorded_since', private.sales_recorded_since(),
    'totals', (select jsonb_build_object(
                 'revenue', coalesce(sum(d.revenue) filter (where d.priced), 0),
                 'sales', coalesce(sum(d.sales_count), 0),
                 'boxes', coalesce(sum(d.units), 0),
                 'unpriced_sales', coalesce(sum(d.unpriced_count), 0),
                 'unpriced_boxes', coalesce(sum(d.unpriced_units), 0))
               from d),
    'previous', (select jsonb_build_object(
                   'from', p_from - v_days, 'to', p_from - 1,
                   'revenue', coalesce(sum(x.revenue) filter (where x.sales_count > x.unpriced_count), 0),
                   'sales', coalesce(sum(x.sales_count), 0), 'boxes', coalesce(sum(x.units), 0))
                 from private.sales_daily x
                 where x.pharmacy_id = p_pharmacy_id and x.day between p_from - v_days and p_from - 1),
    'top_by_boxes', coalesce((select jsonb_agg(to_jsonb(t) order by t.rank) from (
                       select p.*, row_number() over (order by p.boxes desc, p.revenue desc, p.name, p.medicine_id) as rank
                       from per_medicine p order by rank limit 10) t), '[]'::jsonb),
    'top_by_revenue', coalesce((select jsonb_agg(to_jsonb(t) order by t.rank) from (
                         select p.*, row_number() over (order by p.revenue desc, p.boxes desc, p.name, p.medicine_id) as rank
                         from per_medicine p where p.revenue > 0 order by rank limit 10) t), '[]'::jsonb),
    'by_day', (select jsonb_agg(jsonb_build_object('day', g.day, 'sales', coalesce(a.sales, 0), 'boxes', coalesce(a.boxes, 0),
                                                   'revenue', coalesce(a.revenue, 0)) order by g.day)
               from (select x::date as day from generate_series(p_from::timestamp, p_to::timestamp, interval '1 day') x) g
               left join (select d.day, sum(d.sales_count) as sales, sum(d.units) as boxes,
                                 coalesce(sum(d.revenue) filter (where d.priced), 0) as revenue
                          from d group by d.day) a on a.day = g.day),
    'by_hour', (select jsonb_agg(jsonb_build_object('hour', hh.hour, 'sales', coalesce(a.sales, 0), 'boxes', coalesce(a.boxes, 0),
                                                    'revenue', coalesce(a.revenue, 0)) order by hh.hour)
                from generate_series(0, 23) as hh(hour)
                left join (select h.hour, sum(h.sales_count) as sales, sum(h.units) as boxes,
                                  coalesce(sum(h.revenue) filter (where h.priced), 0) as revenue
                           from h group by h.hour) a on a.hour = hh.hour),
    'reservations', (select jsonb_build_object(
                       'total', count(*),
                       'collected', count(*) filter (where r.status = 'collected'),
                       'cancelled', count(*) filter (where r.status = 'cancelled'),
                       'expired', count(*) filter (where r.status = 'expired'),
                       'rejected', count(*) filter (where r.status = 'rejected'),
                       'open', count(*) filter (where r.status in ('pending', 'accepted')))
                     from r),
    'by_member', coalesce((select jsonb_agg(to_jsonb(t) order by t.revenue desc, t.sales desc, t.name, t.user_id) from (
                    select h.sold_by as user_id, coalesce(nullif(pr.full_name, ''), pr.email) as name,
                           sum(h.sales_count)::integer as sales, sum(h.units)::integer as boxes,
                           coalesce(sum(h.revenue) filter (where h.priced), 0) as revenue
                    from h left join public.profiles pr on pr.id = h.sold_by
                    group by h.sold_by, pr.full_name, pr.email) t), '[]'::jsonb),
    -- Now, whatever the period.
    'stock', (select jsonb_build_object(
                'low_threshold', v_low,
                'out', count(*) filter (where i.quantity = 0),
                'low', count(*) filter (where i.quantity between 1 and v_low),
                'unpriced', count(*) filter (where i.sale_price is null),
                'items', coalesce((select jsonb_agg(to_jsonb(t) order by t.quantity, t.name, t.medicine_id) from (
                           select i2.medicine_id, m.name, m.form, i2.quantity
                           from public.inventory i2 join public.medicines m on m.id = i2.medicine_id
                           where i2.pharmacy_id = p_pharmacy_id and i2.quantity <= v_low
                           order by i2.quantity, m.name, i2.medicine_id limit 20) t), '[]'::jsonb))
              from public.inventory i where i.pharmacy_id = p_pharmacy_id)
  ) into v_result;
  return v_result;
end;
$$;

-- -----------------------------------------------------------------------------
-- 7. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.sales_fingerprint(regclass), private.sales_partition_name(date), private.month_start(date),
  private.close_sales_partition(text), private.sales_summary_add(integer, uuid, uuid, uuid, timestamptz, integer, numeric, numeric), private.sales_to_summary(),
  private.rebuild_sales_summary(date, date), private.sales_partitions_warn_months(), private.sales_partition_months(), private.sales_first_missing_month(),
  private.sales_partitions(), private.create_sales_partition(date), private.add_sales_partitions(integer)
  from public, anon, authenticated;

revoke all on function public.sales_partitions(), public.add_sales_partitions(integer) from public, anon, authenticated;
grant execute on function public.sales_partitions(), public.add_sales_partitions(integer) to authenticated;

notify pgrst, 'reload schema';
