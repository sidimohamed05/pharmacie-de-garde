-- =============================================================================
-- Dawaï — 057_supplier_debts_returns
--   1. Paying a supplier: all or part, one of the five payment methods; a payment on the supplier covers his invoices,
--      the earliest due date first.
--   2. Return to the supplier: lines of an approved invoice; the boxes leave the SAME batch; the value (what was really
--      paid, discount shared) lowers the debt, and what exceeds the debt is money received back.
--   3. Cash paid to a supplier leaves the till, cash received back enters it (daily closing, 050 / 053).
--   4. Invoices due within 7 days, and the purchase figures of the statistics.
--   Owner / co-owner act; the viewer reads; a worker gets none of it.
-- Run once, as a whole, after 056. Then supabase/tests/057_supplier_debts_returns_test.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Payments
-- -----------------------------------------------------------------------------
-- p_invoice_id null: the supplier's unpaid invoices, the earliest due date first. p_key: a payment sent twice is
-- recorded once. Errors: not_owner, viewer_read_only, supplier_not_found, invoice_not_found, invalid_amount,
-- invalid_payment, nothing_due, amount_too_high.
create function public.pay_supplier(
  p_pharmacy_id uuid, p_key uuid, p_supplier_id uuid, p_amount numeric, p_method text,
  p_invoice_id uuid default null, p_reference text default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_reference text := nullif(btrim(coalesce(p_reference, '')), '');
  v_due numeric;
  v_left numeric;
  v_part numeric;
  v_inv record;
  v_n integer := 0;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_key is null or p_amount is null or p_amount <= 0 or p_amount > 100000000 or p_amount <> round(p_amount, 2) then
    raise exception 'invalid_amount';
  end if;
  if not exists (select 1 from private.payment_methods m where m.code = p_method and m.active)
     or char_length(coalesce(v_reference, '')) > 60 then
    raise exception 'invalid_payment';
  end if;
  if not exists (select 1 from private.suppliers s where s.id = p_supplier_id and s.pharmacy_id = p_pharmacy_id) then
    raise exception 'supplier_not_found';
  end if;
  -- One payment (or return) at a time per supplier: two phones cannot pay the same debt twice.
  perform pg_advisory_xact_lock(hashtext('supplier:' || p_supplier_id::text));
  if exists (select 1 from private.supplier_payments p where p.group_key = p_key and p.pharmacy_id = p_pharmacy_id) then
    return jsonb_build_object('replayed', true);
  end if;
  if p_invoice_id is not null and not exists (
       select 1 from private.purchase_invoices i
       where i.id = p_invoice_id and i.supplier_id = p_supplier_id and i.status = 'approved') then
    raise exception 'invoice_not_found';
  end if;
  select coalesce(sum(private.invoice_outstanding(i.id)), 0) into v_due
  from private.purchase_invoices i
  where i.supplier_id = p_supplier_id and i.status = 'approved' and (p_invoice_id is null or i.id = p_invoice_id);
  if v_due <= 0 then
    raise exception 'nothing_due';
  end if;
  if p_amount > v_due then
    raise exception 'amount_too_high';
  end if;
  v_left := p_amount;
  for v_inv in
    select i.id, private.invoice_outstanding(i.id) as due from private.purchase_invoices i
    where i.supplier_id = p_supplier_id and i.status = 'approved' and (p_invoice_id is null or i.id = p_invoice_id)
    order by i.due_date nulls last, i.invoice_date, i.created_at, i.id
  loop
    exit when v_left <= 0;
    continue when v_inv.due <= 0;
    v_part := least(v_left, v_inv.due);
    insert into private.supplier_payments (group_key, pharmacy_id, supplier_id, invoice_id, method, amount, day, reference, created_by)
    values (p_key, p_pharmacy_id, p_supplier_id, v_inv.id, p_method, v_part, private.today_nkc(), v_reference, v_uid);
    v_left := v_left - v_part;
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('replayed', false, 'invoices', v_n, 'remaining', v_due - p_amount);
end;
$$;

-- -----------------------------------------------------------------------------
-- 2. Returns
-- -----------------------------------------------------------------------------
-- p_lines: [{line_id, quantity}]. p_refund_method: how the money comes back when the return is worth more than what is
-- still owed (ignored otherwise). Errors: not_owner, invoice_not_found, not_approved, invalid_input, invalid_quantity,
-- batch_insufficient / insufficient_stock (the boxes of that batch were sold), invalid_payment. detail = line number.
create function public.return_purchase(
  p_pharmacy_id uuid, p_key uuid, p_invoice_id uuid, p_lines jsonb, p_refund_method text default 'cash', p_note text default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_inv private.purchase_invoices;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_item record;
  v_line private.purchase_lines;
  v_qty integer;
  v_done integer;
  v_done_amount numeric;
  v_amount numeric;
  v_total numeric := 0;
  v_stock integer;
  v_dated integer;
  v_batch record;
  v_due numeric;
  v_debt numeric;
  v_refund numeric;
  v_rows jsonb := '[]';
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_key is null or p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) not between 1 and 300
     or char_length(coalesce(v_note, '')) > 300 then
    raise exception 'invalid_input';
  end if;
  select * into v_inv from private.purchase_invoices where id = p_invoice_id and pharmacy_id = p_pharmacy_id;
  if not found then
    raise exception 'invoice_not_found';
  end if;
  if v_inv.status <> 'approved' then
    raise exception 'not_approved';
  end if;
  perform pg_advisory_xact_lock(hashtext('supplier:' || v_inv.supplier_id::text));
  if exists (select 1 from private.purchase_returns r where r.id = p_key and r.pharmacy_id = p_pharmacy_id) then
    return (select jsonb_build_object('replayed', true, 'total', r.total, 'debt_reduction', r.debt_reduction,
                                      'refund_amount', r.refund_amount)
            from private.purchase_returns r where r.id = p_key);
  end if;
  if (select count(*) <> count(distinct e.value ->> 'line_id') from jsonb_array_elements(p_lines) as e) then
    raise exception 'invalid_input';
  end if;

  for v_item in select e.value ->> 'line_id' as line_id, e.value ->> 'quantity' as quantity from jsonb_array_elements(p_lines) as e loop
    if coalesce(v_item.line_id, '') !~ '^[0-9a-fA-F-]{36}$' then
      raise exception 'invalid_input';
    end if;
    select * into v_line from private.purchase_lines where id = v_item.line_id::uuid and invoice_id = v_inv.id;
    if not found then
      raise exception 'invalid_input';
    end if;
    select coalesce(sum(x.quantity), 0), coalesce(sum(x.amount), 0) into v_done, v_done_amount
    from private.purchase_return_lines x where x.line_id = v_line.id;
    if coalesce(v_item.quantity, '') !~ '^[0-9]{1,6}$' or v_item.quantity::integer < 1
       or v_item.quantity::integer > v_line.quantity - v_done then
      raise exception 'invalid_quantity' using detail = v_line.position::text;
    end if;
    v_qty := v_item.quantity::integer;

    -- The boxes leave the stock from the batch of this line.
    select i.quantity into v_stock from public.inventory i
    where i.pharmacy_id = p_pharmacy_id and i.medicine_id = v_line.medicine_id for update;
    if not found or v_stock < v_qty then
      raise exception 'insufficient_stock' using detail = v_line.position::text;
    end if;
    if v_line.expires_on is not null then
      select b.id, b.quantity into v_batch from private.stock_batches b
      where b.pharmacy_id = p_pharmacy_id and b.medicine_id = v_line.medicine_id and b.expires_on = v_line.expires_on
        and coalesce(b.batch_no, '') = coalesce(v_line.batch_no, '')
      for update;
      if not found or v_batch.quantity < v_qty then
        raise exception 'batch_insufficient' using detail = v_line.position::text;
      end if;
      if v_batch.quantity = v_qty then
        delete from private.stock_batches where id = v_batch.id;
      else
        update private.stock_batches set quantity = quantity - v_qty where id = v_batch.id;
      end if;
    else
      select coalesce(sum(b.quantity), 0) into v_dated from private.stock_batches b
      where b.pharmacy_id = p_pharmacy_id and b.medicine_id = v_line.medicine_id;
      if v_stock - v_dated < v_qty then
        raise exception 'batch_insufficient' using detail = v_line.position::text;
      end if;
    end if;
    update public.inventory set quantity = quantity - v_qty
    where pharmacy_id = p_pharmacy_id and medicine_id = v_line.medicine_id;

    -- To the cent: returning everything gives back exactly what the line cost.
    v_amount := round(v_line.net_total * (v_done + v_qty) / v_line.quantity, 2) - v_done_amount;
    v_total := v_total + v_amount;
    v_rows := v_rows || jsonb_build_array(jsonb_build_object('line_id', v_line.id, 'quantity', v_qty, 'amount', v_amount));
  end loop;

  v_due := greatest(0, private.invoice_outstanding(v_inv.id));
  v_debt := least(v_total, v_due);
  v_refund := v_total - v_debt;
  if v_refund > 0 and not exists (select 1 from private.payment_methods m where m.code = p_refund_method and m.active) then
    raise exception 'invalid_payment';
  end if;
  insert into private.purchase_returns (id, pharmacy_id, invoice_id, day, total, debt_reduction, refund_amount, refund_method, note, created_by)
  values (p_key, p_pharmacy_id, v_inv.id, private.today_nkc(), v_total, v_debt, v_refund,
          case when v_refund > 0 then p_refund_method end, v_note, v_uid);
  insert into private.purchase_return_lines (return_id, line_id, quantity, amount)
  select p_key, x.line_id, x.quantity, x.amount
  from jsonb_to_recordset(v_rows) as x(line_id uuid, quantity integer, amount numeric);
  return jsonb_build_object('replayed', false, 'total', v_total, 'debt_reduction', v_debt, 'refund_amount', v_refund);
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. The till
-- -----------------------------------------------------------------------------
-- 050's function: what the drawer and each account should hold. Cash paid to suppliers leaves the drawer, cash
-- received back enters it (other methods are not the drawer: they stay the sales only).
create or replace function private.cash_expected(p_pharmacy_id uuid, p_day date, p_seller uuid)
returns table (method text, expected numeric)
language sql stable security definer set search_path = ''
as $$
  select x.method, sum(x.amount)
  from (
    select p.method, p.amount
    from private.sale_tickets t
    join private.sale_payments p on p.ticket_id = t.id
    where t.pharmacy_id = p_pharmacy_id
      and t.sold_at >= (p_day::timestamp at time zone private.stats_time_zone())
      and t.sold_at < ((p_day + 1)::timestamp at time zone private.stats_time_zone())
      and (p_seller is null or t.sold_by = p_seller)
    union all
    select 'cash', -s.amount from private.supplier_payments s
    where s.pharmacy_id = p_pharmacy_id and s.day = p_day and s.method = 'cash' and (p_seller is null or s.created_by = p_seller)
    union all
    select 'cash', r.refund_amount from private.purchase_returns r
    where r.pharmacy_id = p_pharmacy_id and r.day = p_day and r.refund_method = 'cash' and r.refund_amount > 0
      and (p_seller is null or r.created_by = p_seller)
  ) x
  group by x.method
$$;

-- cash_day also says how much of the cash went to suppliers and came back.
do $patch$
declare
  v_def text := pg_get_functiondef('public.cash_day(uuid,date)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, '''own_only'', not v_all,',
    '''own_only'', not v_all,
    ''supplier_cash_out'', coalesce((select sum(s.amount) from private.supplier_payments s
       where s.pharmacy_id = p_pharmacy_id and s.day = p_day and s.method = ''cash'' and (v_all or s.created_by = v_uid)), 0),
    ''supplier_cash_in'', coalesce((select sum(r.refund_amount) from private.purchase_returns r
       where r.pharmacy_id = p_pharmacy_id and r.day = p_day and r.refund_method = ''cash'' and (v_all or r.created_by = v_uid)), 0),');
  if v_new = v_def then
    raise exception 'patch 057: cash_day not changed';
  end if;
  execute v_new;
end;
$patch$;

-- -----------------------------------------------------------------------------
-- 4. Due invoices and purchase figures
-- -----------------------------------------------------------------------------
-- Unpaid invoices already due or due within 7 days (owner, co-owner, viewer).
create function public.purchase_alerts(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_owner_data(p_pharmacy_id);
  return (
    with due as (
      select i.id, s.name as supplier, i.supplier_ref, i.due_date, private.invoice_outstanding(i.id) as outstanding
      from private.purchase_invoices i join private.suppliers s on s.id = i.supplier_id
      where i.pharmacy_id = p_pharmacy_id and i.status = 'approved' and i.terms = 'credit'
        and i.due_date <= private.today_nkc() + 7
    ),
    open as (select * from due where outstanding > 0)
    select jsonb_build_object(
      'count', (select count(*) from open),
      'total', coalesce((select sum(outstanding) from open), 0),
      'overdue', (select count(*) from open where due_date < private.today_nkc()),
      'items', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'supplier', x.supplier, 'ref', x.supplier_ref,
                                                             'due_date', x.due_date, 'outstanding', x.outstanding) order by x.due_date, x.id)
                         from (select * from open order by due_date, id limit 5) x), '[]'::jsonb)));
end;
$$;

-- Purchases of the period (approved invoices by their date, returns by their day), the debt and the stock value at
-- purchase price as they are now, the biggest suppliers of the period.
create function public.purchase_stats(p_pharmacy_id uuid, p_from date, p_to date)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_owner_data(p_pharmacy_id);
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from >= private.stats_max_days() then
    raise exception 'invalid_period';
  end if;
  return (
    with inv as (
      select i.supplier_id, i.total from private.purchase_invoices i
      where i.pharmacy_id = p_pharmacy_id and i.status = 'approved' and i.invoice_date between p_from and p_to
    ),
    stock as (
      select i.quantity, c.unit_cost as last_cost,
             coalesce(b.dated, 0) as dated, coalesce(b.dated_value, 0) as dated_value, coalesce(b.dated_unpriced, 0) as dated_unpriced
      from public.inventory i
      left join private.inventory_costs c on c.pharmacy_id = i.pharmacy_id and c.medicine_id = i.medicine_id
      left join lateral (
        select sum(s.quantity) as dated, sum(s.quantity * coalesce(s.unit_cost, c.unit_cost)) as dated_value,
               sum(s.quantity) filter (where coalesce(s.unit_cost, c.unit_cost) is null) as dated_unpriced
        from private.stock_batches s where s.pharmacy_id = i.pharmacy_id and s.medicine_id = i.medicine_id
      ) b on true
      where i.pharmacy_id = p_pharmacy_id and i.quantity > 0
    )
    select jsonb_build_object(
      'purchases', coalesce((select sum(total) from inv), 0),
      'invoices', (select count(*) from inv),
      'returns', coalesce((select sum(r.total) from private.purchase_returns r
                           where r.pharmacy_id = p_pharmacy_id and r.day between p_from and p_to), 0),
      'paid', coalesce((select sum(p.amount) from private.supplier_payments p
                        where p.pharmacy_id = p_pharmacy_id and p.day between p_from and p_to), 0),
      'debt', coalesce((select sum(private.invoice_outstanding(i.id)) from private.purchase_invoices i
                        where i.pharmacy_id = p_pharmacy_id and i.status = 'approved'), 0),
      'stock_value', coalesce((select round(sum(dated_value + greatest(0, quantity - dated) * coalesce(last_cost, 0)), 2) from stock), 0),
      'unpriced_boxes', coalesce((select sum(dated_unpriced + case when last_cost is null then greatest(0, quantity - dated) else 0 end)
                                  from stock), 0),
      'top_suppliers', coalesce((
        select jsonb_agg(jsonb_build_object('name', x.name, 'total', x.total, 'invoices', x.n) order by x.total desc, x.name)
        from (select s.name, sum(v.total) as total, count(*) as n from inv v join private.suppliers s on s.id = v.supplier_id
              group by s.id, s.name order by sum(v.total) desc, s.name limit 5) x), '[]'::jsonb)));
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. Privileges
-- -----------------------------------------------------------------------------
revoke all on function public.pay_supplier(uuid, uuid, uuid, numeric, text, uuid, text),
  public.return_purchase(uuid, uuid, uuid, jsonb, text, text), public.purchase_alerts(uuid), public.purchase_stats(uuid, date, date)
  from public, anon;
grant execute on function public.pay_supplier(uuid, uuid, uuid, numeric, text, uuid, text),
  public.return_purchase(uuid, uuid, uuid, jsonb, text, text), public.purchase_alerts(uuid), public.purchase_stats(uuid, date, date)
  to authenticated;

notify pgrst, 'reload schema';
