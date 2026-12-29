-- =============================================================================
-- Dawaï — 081_shift_till (work shifts, step 3: what the till expects, closing and report per shift)
--   * private.cash_flows: every movement of money of a day with its moment. The day (cash_day, close_cash) and a
--     shift read the same list, so the shifts of a day always add up to the day.
--     A payment or a purchase return dated another day than it was typed counts in the last shift of its date.
--   * private.cash_closes gets shift_no (null = the whole day, as every closing made so far), from_at and to_at.
--   * New: shift_cash, close_shift, shift_report. cash_day and close_cash keep their arguments and their results.
--   * A shift past its planned end and not yet confirmed cannot be closed until it is confirmed or the delay is over.
--   Not yet: the guards of a closed till (returns, corrections) still look at the whole day — 082. Do not let the
--   application close a shift before 082.
-- Run once, as a whole, after 080. Then supabase/tests/081_shift_till_test.sql.
-- =============================================================================

alter table private.cash_closes
  add column shift_no smallint check (shift_no between 1 and 3),
  add column from_at timestamptz,
  add column to_at timestamptz;

-- The moment an entry that carries a date counts at.
create function private.entry_at(p_day date, p_created timestamptz)
returns timestamptz
language sql stable security definer set search_path = ''
as $$
  select case when (p_created at time zone private.stats_time_zone())::date = p_day then p_created
              else ((p_day + 1)::timestamp at time zone private.stats_time_zone()) - interval '1 microsecond' end
$$;

-- What went in (+) and out (−) on a day. p_seller: one person's own.
create function private.cash_flows(p_pharmacy_id uuid, p_day date, p_seller uuid)
returns table (at timestamptz, kind text, method text, amount numeric)
language sql stable security definer set search_path = ''
as $$
  select t.sold_at, 'sale', p.method, p.amount
  from private.sale_tickets t
  join private.sale_payments p on p.ticket_id = t.id
  where t.pharmacy_id = p_pharmacy_id
    and t.sold_at >= (p_day::timestamp at time zone private.stats_time_zone())
    and t.sold_at < ((p_day + 1)::timestamp at time zone private.stats_time_zone())
    and (p_seller is null or t.sold_by = p_seller)
  union all
  -- what was given back that day, whatever the day of the sale
  select r.created_at, 'return', f.method, -f.amount
  from private.sale_returns r
  join private.sale_return_refunds f on f.return_id = r.id
  where r.pharmacy_id = p_pharmacy_id
    and r.created_at >= (p_day::timestamp at time zone private.stats_time_zone())
    and r.created_at < ((p_day + 1)::timestamp at time zone private.stats_time_zone())
    and (p_seller is null or r.created_by = p_seller)
  union all
  select private.entry_at(k.day, k.created_at), 'customer_payment', 'cash', k.amount from private.customer_payments k
  where k.pharmacy_id = p_pharmacy_id and k.day = p_day and k.method = 'cash' and (p_seller is null or k.created_by = p_seller)
  union all
  select private.entry_at(s.day, s.created_at), 'supplier_payment', 'cash', -s.amount from private.supplier_payments s
  where s.pharmacy_id = p_pharmacy_id and s.day = p_day and s.method = 'cash' and (p_seller is null or s.created_by = p_seller)
  union all
  -- the payment of a cancelled invoice: back in the drawer at the cancellation
  select v.voided_at, 'supplier_void', 'cash', v.amount from private.supplier_payments v
  where v.pharmacy_id = p_pharmacy_id and v.method = 'cash' and v.voided_at is not null
    and (v.voided_at at time zone private.stats_time_zone())::date = p_day and (p_seller is null or v.voided_by = p_seller)
  union all
  select private.entry_at(r.day, r.created_at), 'purchase_return', 'cash', r.refund_amount from private.purchase_returns r
  where r.pharmacy_id = p_pharmacy_id and r.day = p_day and r.refund_method = 'cash' and r.refund_amount > 0
    and (p_seller is null or r.created_by = p_seller)
$$;

create or replace function private.cash_expected(p_pharmacy_id uuid, p_day date, p_seller uuid)
returns table (method text, expected numeric)
language sql stable security definer set search_path = ''
as $$
  select f.method, sum(f.amount) from private.cash_flows(p_pharmacy_id, p_day, p_seller) f group by f.method
$$;

-- True between the planned end of a shift and the end of the delay, while nobody has confirmed: the shift is still
-- open and its end not known.
create function private.shift_pending(p_pharmacy_id uuid, p_day date, p_shift integer, p_now timestamptz default now())
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_planned timestamptz;
  v_to timestamptz;
  v_count integer;
begin
  select count(*) into v_count from private.shift_bounds(p_pharmacy_id, p_day, p_now);
  if p_shift >= v_count then
    return false;   -- the last shift ends at midnight
  end if;
  v_planned := (p_day + (private.shift_setting(p_pharmacy_id, p_day)).starts[p_shift + 1]) at time zone private.stats_time_zone();
  select b.to_at into v_to from private.shift_bounds(p_pharmacy_id, p_day, p_now) b where b.shift_no = p_shift;
  return p_now >= v_planned and p_now < v_to
     and not exists (select 1 from private.shift_marks m
                     where m.pharmacy_id = p_pharmacy_id and m.day = p_day and m.shift_no = p_shift and m.ended_at is not null);
end;
$$;

-- The till of a day (p_shift null) or of one of its shifts: expected, the movements beside the sales, the closings.
create function private.till_view(p_pharmacy_id uuid, p_day date, p_shift integer)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_tz constant text := private.stats_time_zone();
  v_uid uuid := (select auth.uid());
  v_all boolean := private.can_see_profit(p_pharmacy_id);
  v_from timestamptz := p_day::timestamp at time zone v_tz;
  v_to timestamptz := (p_day + 1)::timestamp at time zone v_tz;
  v_seller uuid;
begin
  if p_shift is not null then
    select b.from_at, b.to_at into v_from, v_to from private.shift_bounds(p_pharmacy_id, p_day) b where b.shift_no = p_shift;
    if not found then
      raise exception 'invalid_shift';
    end if;
  end if;
  v_seller := case when v_all then null else v_uid end;
  return (
    with f as (
      select * from private.cash_flows(p_pharmacy_id, p_day, v_seller) x where x.at >= v_from and x.at < v_to
    )
    select jsonb_build_object(
      'own_only', not v_all,
      'customer_cash_in', coalesce((select sum(f.amount) from f where f.kind = 'customer_payment'), 0),
      'supplier_cash_out', coalesce((select -sum(f.amount) from f where f.kind = 'supplier_payment'), 0),
      'returns_total', coalesce((select sum(r.total) from private.sale_returns r
         where r.pharmacy_id = p_pharmacy_id and r.created_at >= v_from and r.created_at < v_to
           and (v_all or r.created_by = v_uid)), 0),
      'returns_cash', coalesce((select -sum(f.amount) from f where f.kind = 'return' and f.method = 'cash'), 0),
      'supplier_cash_void', coalesce((select sum(f.amount) from f where f.kind = 'supplier_void'), 0),
      'supplier_cash_in', coalesce((select sum(f.amount) from f where f.kind = 'purchase_return'), 0),
      'expected', coalesce((select jsonb_agg(jsonb_build_object('method', e.method, 'amount', e.amount) order by m.sort)
                            from (select f.method, sum(f.amount) as amount from f group by f.method) e
                            join private.payment_methods m on m.code = e.method), '[]'::jsonb),
      'closes', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'id', c.id, 'closed_at', c.closed_at, 'by', coalesce(nullif(pr.full_name, ''), pr.email),
                 'own_only', c.own_only, 'note', c.note, 'shift_no', c.shift_no,
                 'returned_ids', (select coalesce(jsonb_agg(distinct r.sale_key), '[]'::jsonb) from private.sale_returns r
                                  where r.pharmacy_id = c.pharmacy_id and r.created_at >= c.closed_at
                                    and (r.created_at at time zone v_tz)::date = c.day
                                    and (c.shift_no is null or c.shift_no =
                                         (select s.shift_no from private.shift_of(c.pharmacy_id, r.created_at) s))
                                    and (not c.own_only or c.seller_id = r.created_by)),
                 'changed_ids', (select coalesce(jsonb_agg(distinct h.ticket_id), '[]'::jsonb)
                                 from private.payment_changes h
                                 join private.sale_tickets t on t.id = h.ticket_id
                                 where t.pharmacy_id = c.pharmacy_id and h.changed_at >= c.closed_at and t.recorded_at <= c.closed_at
                                   and (t.sold_at at time zone v_tz)::date = c.day
                                   and (c.shift_no is null or c.shift_no =
                                        (select s.shift_no from private.shift_of(c.pharmacy_id, t.sold_at) s))
                                   and (not c.own_only or c.seller_id = t.sold_by)),
                 'lines', (select coalesce(jsonb_agg(jsonb_build_object('method', l.method, 'expected', l.expected,
                                    'counted', l.counted, 'difference', l.difference) order by m.sort), '[]'::jsonb)
                           from private.cash_close_lines l join private.payment_methods m on m.code = l.method
                           where l.close_id = c.id)) order by c.closed_at desc)
        from private.cash_closes c
        left join public.profiles pr on pr.id = c.closed_by
        where c.pharmacy_id = p_pharmacy_id and c.day = p_day and (p_shift is null or c.shift_no = p_shift)
          and (v_all or c.closed_by = v_uid)), '[]'::jsonb)));
end;
$$;

create or replace function public.cash_day(p_pharmacy_id uuid, p_day date)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_member(p_pharmacy_id);
  if p_day is null then
    raise exception 'invalid_period';
  end if;
  return private.till_view(p_pharmacy_id, p_day, null);
end;
$$;

create function public.shift_cash(p_pharmacy_id uuid, p_day date, p_shift integer)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_member(p_pharmacy_id);
  if p_day is null then
    raise exception 'invalid_period';
  end if;
  if p_shift is null then
    raise exception 'invalid_shift';
  end if;
  return private.till_view(p_pharmacy_id, p_day, p_shift);
end;
$$;

-- The closing of 053, for the day (p_shift null) or one shift. The caller has checked the right to write.
create function private.close_till(p_pharmacy_id uuid, p_day date, p_shift integer, p_counted jsonb, p_note text, p_key uuid)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_tz constant text := private.stats_time_zone();
  v_uid uuid := (select auth.uid());
  v_own boolean;
  v_seller uuid;
  v_id uuid := coalesce(p_key, gen_random_uuid());
  v_from timestamptz;
  v_to timestamptz;
  v_has boolean;
  v_has_cash boolean;
begin
  if exists (select 1 from private.cash_closes c where c.id = v_id and c.pharmacy_id = p_pharmacy_id and c.closed_by = v_uid) then
    return v_id;
  end if;
  if p_day is null or p_day > private.today_nkc() or p_day < private.today_nkc() - 31 then
    raise exception 'invalid_period';
  end if;
  if p_shift is not null then
    select b.from_at, b.to_at into v_from, v_to from private.shift_bounds(p_pharmacy_id, p_day) b where b.shift_no = p_shift;
    if not found then
      raise exception 'invalid_shift';
    end if;
    if v_from > now() then
      raise exception 'invalid_period';
    end if;
    if private.shift_pending(p_pharmacy_id, p_day, p_shift) then
      raise exception 'shift_not_confirmed';
    end if;
  end if;
  if p_counted is null or jsonb_typeof(p_counted) <> 'array' or jsonb_array_length(p_counted) > 20
     or exists (select 1 from jsonb_array_elements(p_counted) as e
                where coalesce(e.value ->> 'counted', '') !~ '^[0-9]{1,10}([.][0-9]{1,2})?$'
                   or not exists (select 1 from private.payment_methods m where m.code = e.value ->> 'method'))
     or (select count(*) <> count(distinct e.value ->> 'method') from jsonb_array_elements(p_counted) as e) then
    raise exception 'invalid_closing';
  end if;
  v_own := not private.is_owner(p_pharmacy_id);
  v_seller := case when v_own then v_uid end;
  -- Cash is counted by hand; and something must be closed.
  select count(*) > 0, coalesce(bool_or(x.method = 'cash'), false) into v_has, v_has_cash
  from private.cash_flows(p_pharmacy_id, p_day, v_seller) x
  where p_shift is null or (x.at >= v_from and x.at < v_to);
  if (v_has_cash and not exists (select 1 from jsonb_array_elements(p_counted) as e where e.value ->> 'method' = 'cash'))
     or (jsonb_array_length(p_counted) = 0 and not v_has) then
    raise exception 'invalid_closing';
  end if;
  insert into private.cash_closes (id, pharmacy_id, day, seller_id, closed_by, own_only, note, shift_no, from_at, to_at)
  values (v_id, p_pharmacy_id, p_day, v_seller, v_uid, v_own, left(nullif(btrim(coalesce(p_note, '')), ''), 300),
          p_shift, v_from, v_to);
  insert into private.cash_close_lines (close_id, method, expected, counted, typed)
  select v_id, coalesce(x.method, c.method), coalesce(x.expected, 0),
         case when coalesce(x.method, c.method) = 'credit' then coalesce(x.expected, 0) else coalesce(c.counted, x.expected, 0) end,
         coalesce(x.method, c.method) not in ('cash', 'credit') and c.counted is not null and c.counted <> coalesce(x.expected, 0)
  from (select y.method, sum(y.amount) as expected from private.cash_flows(p_pharmacy_id, p_day, v_seller) y
        where p_shift is null or (y.at >= v_from and y.at < v_to) group by y.method) x
  full join (select e.value ->> 'method' as method, (e.value ->> 'counted')::numeric as counted
             from jsonb_array_elements(p_counted) as e) c on c.method = x.method;
  return v_id;
end;
$$;

create or replace function public.close_cash(p_pharmacy_id uuid, p_day date, p_counted jsonb, p_note text default null, p_key uuid default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  return private.close_till(p_pharmacy_id, p_day, null, p_counted, p_note, p_key);
end;
$$;

-- Errors: those of close_cash, and invalid_shift, shift_not_confirmed.
create function public.close_shift(p_pharmacy_id uuid, p_day date, p_shift integer, p_counted jsonb,
                                   p_note text default null, p_key uuid default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if p_shift is null then
    raise exception 'invalid_shift';
  end if;
  return private.close_till(p_pharmacy_id, p_day, p_shift, p_counted, p_note, p_key);
end;
$$;

-- The financial report of a day, shift by shift. A worker: his own sales and no profit. Sales and profit are net of
-- what was given back in the shift, and counted as the statistics of the day count them (067).
create function public.shift_report(p_pharmacy_id uuid, p_day date)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_all boolean;
  v_seller uuid;
  v_shifts jsonb := '[]';
  v_b record;
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_member(p_pharmacy_id);
  if p_day is null then
    raise exception 'invalid_period';
  end if;
  v_all := private.can_see_profit(p_pharmacy_id);
  v_seller := case when v_all then null else v_uid end;
  for v_b in select * from private.shift_bounds(p_pharmacy_id, p_day) loop
    v_shifts := v_shifts || (
      with s as (
        select coalesce(x.cart_id, x.id) as k, x.amount, x.quantity, x.unit_price, x.unit_cost
        from private.sales x
        where x.pharmacy_id = p_pharmacy_id and x.sold_at >= v_b.from_at and x.sold_at < v_b.to_at
          and (v_seller is null or x.sold_by = v_seller)
      ),
      r as (
        select l.amount, l.cost
        from private.sale_returns h join private.sale_return_lines l on l.return_id = h.id
        where h.pharmacy_id = p_pharmacy_id and h.created_at >= v_b.from_at and h.created_at < v_b.to_at
          and (v_seller is null or h.created_by = v_seller)
      ),
      f as (
        select * from private.cash_flows(p_pharmacy_id, p_day, v_seller) y where y.at >= v_b.from_at and y.at < v_b.to_at
      )
      select jsonb_build_object(
        'shift_no', v_b.shift_no, 'from_at', v_b.from_at, 'to_at', v_b.to_at,
        'operations', (select count(distinct s.k) from s),
        'sales', coalesce((select sum(s.amount) from s), 0) - coalesce((select sum(r.amount) from r), 0),
        'returns', coalesce((select sum(r.amount) from r), 0),
        'methods', coalesce((select jsonb_agg(jsonb_build_object('method', e.method, 'amount', e.amount) order by m.sort)
                             from (select f.method, sum(f.amount) as amount from f where f.kind in ('sale', 'return') group by f.method) e
                             join private.payment_methods m on m.code = e.method), '[]'::jsonb),
        'cash_expected', coalesce((select sum(f.amount) from f where f.method = 'cash'), 0),
        'profit', case when v_all then
            coalesce((select sum(s.amount - round(s.quantity * s.unit_cost, 2)) from s
                      where s.unit_price is not null and s.unit_cost is not null), 0)
          - coalesce((select sum(r.amount - r.cost) from r where r.cost is not null), 0) end,
        'uncosted_sales', case when v_all then
            (select count(*) from s where s.unit_price is null or s.unit_cost is null) end,
        'closes', (select count(*) from private.cash_closes c
                   where c.pharmacy_id = p_pharmacy_id and c.day = p_day and c.shift_no = v_b.shift_no
                     and (v_all or c.closed_by = v_uid))));
  end loop;
  return jsonb_build_object('own_only', not v_all, 'shifts', v_shifts);
end;
$$;

revoke all on function private.entry_at(date, timestamptz), private.cash_flows(uuid, date, uuid),
  private.shift_pending(uuid, date, integer, timestamptz), private.till_view(uuid, date, integer),
  private.close_till(uuid, date, integer, jsonb, text, uuid) from public, anon, authenticated;
revoke all on function public.shift_cash(uuid, date, integer), public.shift_report(uuid, date),
  public.close_shift(uuid, date, integer, jsonb, text, uuid) from public, anon;
grant execute on function public.shift_cash(uuid, date, integer), public.shift_report(uuid, date),
  public.close_shift(uuid, date, integer, jsonb, text, uuid) to authenticated;

notify pgrst, 'reload schema';
