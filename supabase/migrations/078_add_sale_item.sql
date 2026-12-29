-- =============================================================================
-- Dawaï — 078_add_sale_item
--   Adding one line to a completed sale. The boxes leave the stock as in a sale; the line, the ticket's totals, the
--   money of the sale, the customer's debt and the closings that counted the sale follow. Same rights as changing a
--   price (077). Every addition is written in private.sale_item_additions and shown under the sale.
-- Run once, as a whole, after 077. Then supabase/tests/078_add_sale_item_test.sql.
-- =============================================================================
create table private.sale_item_additions (
  id uuid primary key,                                   -- chosen by the app: sent twice, added once
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  ticket_id uuid not null references private.sale_tickets (id) on delete cascade,
  sale_id uuid not null,
  medicine_id uuid not null references public.medicines (id),
  quantity integer not null check (quantity > 0),
  unit_price numeric(12, 2) not null,
  old_total numeric(14, 2) not null,
  new_total numeric(14, 2) not null,
  old_payments jsonb not null,
  new_payments jsonb not null,
  closed_day boolean not null,
  added_by uuid references public.profiles (id) on delete set null,
  added_at timestamptz not null default clock_timestamp()
);
alter table private.sale_item_additions enable row level security;
revoke all on private.sale_item_additions from public, anon, authenticated;
create index sale_item_additions_ticket_idx on private.sale_item_additions (ticket_id);
create index sale_item_additions_pharmacy_idx on private.sale_item_additions (pharmacy_id);
create index sale_item_additions_medicine_idx on private.sale_item_additions (medicine_id);
create index sale_item_additions_by_idx on private.sale_item_additions (added_by) where added_by is not null;

-- p_unit_price null: the registered price. p_location / p_device: the rule of 059, the boxes are being sold now.
-- Errors: not_member, viewer_read_only, subscription_inactive, invalid_input, invalid_quantity, invalid_price,
--   price_required, sale_not_found, not_your_sale, sale_invoiced, day_closed, day_closed_confirm, sale_cancelled,
--   too_many_lines, not_in_stock_list, insufficient_stock, credit_not_allowed, customer_not_found, debt_not_counted,
--   cart_conflict, and the location errors of a sale.
create function public.add_sale_item(
  p_pharmacy_id uuid, p_key uuid, p_ticket_id uuid, p_medicine_id uuid, p_quantity integer,
  p_unit_price numeric default null, p_confirm_closed boolean default false,
  p_location jsonb default null, p_device text default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_ticket private.sale_tickets;
  v_done private.sale_item_additions;
  v_refusal text;
  v_check jsonb;
  v_left integer;
  v_list numeric;
  v_cost numeric;
  v_unit numeric := p_unit_price;
  v_expiry date;
  v_amount numeric;
  v_sale uuid;
  v_old jsonb;
  v_new jsonb;
  v_pay record;
  v_method text;
  v_customer uuid;
  v_balance numeric;
  v_closed boolean;
  v_close uuid;
  v_closes integer := 0;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if p_key is null or p_ticket_id is null or p_medicine_id is null then
    raise exception 'invalid_input';
  end if;
  if p_quantity is null or p_quantity not between 1 and 100 then
    raise exception 'invalid_quantity';
  end if;
  if p_unit_price is not null and not private.valid_sale_price(p_unit_price) then
    raise exception 'invalid_price';
  end if;
  -- The same locks, in the same order, as a return and a price change.
  lock table private.cash_closes in share row exclusive mode;
  perform pg_advisory_xact_lock(hashtext('return:' || p_ticket_id::text));

  select * into v_done from private.sale_item_additions where id = p_key;
  if found then
    if v_done.pharmacy_id <> p_pharmacy_id or v_done.ticket_id <> p_ticket_id or v_done.added_by is distinct from v_uid then
      raise exception 'cart_conflict';
    end if;
    return jsonb_build_object('added', false, 'total', v_done.new_total, 'closes', 0);
  end if;

  select * into v_ticket from private.sale_tickets where id = p_ticket_id and pharmacy_id = p_pharmacy_id for update;
  v_refusal := private.price_change_refusal(p_pharmacy_id, p_ticket_id);
  if v_refusal is not null then
    raise exception '%', v_refusal;
  end if;
  -- Cancelled: no box of the sale is left with the customer.
  if not exists (
       select 1 from private.sales s where s.pharmacy_id = p_pharmacy_id and s.cart_id = p_ticket_id
       and s.quantity > (select coalesce(sum(l.quantity), 0) from private.sale_return_lines l where l.sale_id = s.id)) then
    raise exception 'sale_cancelled';
  end if;
  -- A return names 50 lines at most.
  if (select count(*) from private.sales s where s.pharmacy_id = p_pharmacy_id and s.cart_id = p_ticket_id) >= 50 then
    raise exception 'too_many_lines';
  end if;
  v_closed := exists (select 1 from private.ticket_closes(p_ticket_id));
  if v_closed and not coalesce(p_confirm_closed, false) then
    raise exception 'day_closed_confirm';
  end if;
  v_check := private.sale_location_check(p_pharmacy_id, p_location, p_device, false);

  select coalesce(jsonb_agg(jsonb_build_object('method', y.method, 'amount', y.amount) order by y.id), '[]'::jsonb)
  into v_old from private.sale_payments y where y.ticket_id = p_ticket_id;
  if v_old = '[]'::jsonb and v_ticket.total > 0 then
    raise exception 'sale_not_found';
  end if;
  select y.customer_id into v_customer from private.sale_payments y
  where y.ticket_id = p_ticket_id and y.method = 'credit' order by y.id limit 1;
  if v_customer is not null then
    if not private.can_credit(p_pharmacy_id) then
      raise exception 'credit_not_allowed';
    end if;
    perform pg_advisory_xact_lock(hashtext('customer:' || v_customer::text));
    if not exists (select 1 from private.customers c where c.id = v_customer and c.archived_at is null) then
      raise exception 'customer_not_found';
    end if;
    v_balance := private.customer_balance(v_customer);
  end if;

  -- The stock, exactly as a sale takes it: expired boxes never, the earliest date first.
  select min(b.expires_on) into v_expiry from private.stock_batches b
  where b.pharmacy_id = p_pharmacy_id and b.medicine_id = p_medicine_id and b.expires_on >= private.today_nkc();
  select t.quantity_left, t.unit_price, t.unit_cost into v_left, v_list, v_cost
  from private.take_stock(p_pharmacy_id, p_medicine_id, p_quantity) t;
  if v_list is null then
    if v_unit is null then
      raise exception 'price_required';
    end if;
    update public.inventory set sale_price = v_unit
    where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id;
    v_list := v_unit;
  end if;
  v_unit := coalesce(v_unit, v_list);
  v_amount := p_quantity * v_unit;

  -- The line carries the moment of the sale: it counts in that day's figures.
  perform set_config('dawai.sale_expiry', coalesce(v_expiry::text, ''), true);
  insert into private.sales (pharmacy_id, medicine_id, quantity, unit_price, unit_cost, sold_by, source, sold_at,
                             cart_id, list_price, price_by)
  values (p_pharmacy_id, p_medicine_id, p_quantity, v_unit, v_cost, v_ticket.sold_by, 'sale', v_ticket.sold_at,
          p_ticket_id, v_list, case when v_unit <> v_list then v_uid end)
  returning id into v_sale;
  update private.sale_tickets set total = total + v_amount, list_total = list_total + p_quantity * v_list
  where id = p_ticket_id;

  -- The money joins the debt of a credit sale, else its cash, else its first method.
  select y.id, y.method into v_pay from private.sale_payments y
  where y.ticket_id = p_ticket_id
  order by (y.method = 'credit') desc, (y.method = 'cash') desc, y.id limit 1;
  if found then
    v_method := v_pay.method;
    update private.sale_payments set amount = amount + v_amount where id = v_pay.id;
  else
    v_method := 'cash';
    insert into private.sale_payments (ticket_id, method, amount) values (p_ticket_id, v_method, v_amount);
  end if;
  -- The money handed over belonged to the old cash part.
  if v_method = 'cash' then
    update private.sale_tickets set cash_received = null where id = p_ticket_id;
  end if;
  -- A sale older than the customer's opening balance would not count: the debt must really rise.
  if v_customer is not null and private.customer_balance(v_customer) - v_balance <> v_amount then
    raise exception 'debt_not_counted';
  end if;

  -- Each closing that counted the sale: what it expected follows; cash keeps what was counted.
  for v_close in select c.close_id from private.ticket_closes(p_ticket_id) c where c.closed_at >= v_ticket.recorded_at loop
    insert into private.cash_close_lines as l (close_id, method, expected, counted)
    values (v_close, v_method, v_amount, case when v_method = 'cash' then 0 else v_amount end)
    on conflict (close_id, method) do update
      set expected = l.expected + excluded.expected,
          counted = case when l.method <> 'cash' and not l.typed then l.expected + excluded.expected else l.counted end;
    v_closes := v_closes + 1;
  end loop;

  if v_check is not null then
    perform private.record_sale_location(p_pharmacy_id, v_check, p_ticket_id, null, now(), false);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('method', y.method, 'amount', y.amount) order by y.id), '[]'::jsonb)
  into v_new from private.sale_payments y where y.ticket_id = p_ticket_id;
  insert into private.sale_item_additions (id, pharmacy_id, ticket_id, sale_id, medicine_id, quantity, unit_price,
                                           old_total, new_total, old_payments, new_payments, closed_day, added_by)
  values (p_key, p_pharmacy_id, p_ticket_id, v_sale, p_medicine_id, p_quantity, v_unit, v_ticket.total,
          v_ticket.total + v_amount, v_old, v_new, v_closed, v_uid);
  return jsonb_build_object('added', true, 'total', v_ticket.total + v_amount, 'closes', v_closes,
                            'stock', jsonb_build_object('medicine_id', p_medicine_id, 'quantity', v_left));
end;
$$;
revoke all on function public.add_sale_item(uuid, uuid, uuid, uuid, integer, numeric, boolean, jsonb, text) from public, anon;
grant execute on function public.add_sale_item(uuid, uuid, uuid, uuid, integer, numeric, boolean, jsonb, text) to authenticated;

-- The log of sales also says what was added.
do $patch$
declare
  v_def text := pg_get_functiondef('public.sale_tickets(uuid,date,date,uuid,text,integer,integer)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, '''price_changes'', ',
    '''additions'', coalesce((select jsonb_agg(jsonb_build_object(
                             ''at'', h.added_at, ''by'', coalesce(nullif(ap.full_name, ''''), ap.email),
                             ''sale_id'', h.sale_id, ''name'', am.name, ''quantity'', h.quantity, ''price'', h.unit_price,
                             ''old_total'', h.old_total, ''new_total'', h.new_total, ''closed_day'', h.closed_day)
                             order by h.added_at desc)
                           from private.sale_item_additions h
                           join public.medicines am on am.id = h.medicine_id
                           left join public.profiles ap on ap.id = h.added_by
                           where h.ticket_id = p.k and h.pharmacy_id = p_pharmacy_id), ''[]''::jsonb),
          ''price_changes'', ');
  if v_new = v_def then raise exception 'patch 078: sale_tickets'; end if;
  execute v_new;
end;
$patch$;

notify pgrst, 'reload schema';
