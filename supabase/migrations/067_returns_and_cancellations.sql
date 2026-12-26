-- =============================================================================
-- Dawaï — 067_returns_and_cancellations
--   1. Cancelling a sale or returning some of it: a recorded operation, never a deletion. The boxes go back to the
--      batches they left, what the customer paid for them is given back (a debt is lowered instead), and everything
--      (statistics, till, log, exports) takes it off on the day of the return.
--   2. Cancelling a purchase invoice approved by mistake: the boxes leave, the debt goes, the previous prices come back.
-- Run once, as a whole, after 066. Then supabase/tests/067_returns_and_cancellations_test.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Tables
-- -----------------------------------------------------------------------------
-- The batches a sale took its boxes from (the boxes of no batch are the rest of the line). A sale made before 067 has
-- no row: its boxes go back to the date kept on the line.
create table private.sale_batches (
  sale_id uuid primary key,
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  batches jsonb not null
);
alter table private.sale_batches enable row level security;
revoke all on private.sale_batches from public, anon, authenticated;
create index sale_batches_pharmacy_idx on private.sale_batches (pharmacy_id);

create table private.sale_returns (
  id uuid primary key,                                   -- chosen by the app: sent twice, recorded once
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  sale_key uuid not null,                                -- the ticket (or the line of a sale without one)
  seller_id uuid references public.profiles (id) on delete set null,   -- who had sold it
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default clock_timestamp(),
  kind text not null check (kind in ('cancel', 'return')),
  reason text check (reason is null or reason in ('changed_mind', 'wrong_medicine', 'wrong_quantity', 'other')),
  total numeric(14, 2) not null check (total >= 0)
);
alter table private.sale_returns enable row level security;
revoke all on private.sale_returns from public, anon, authenticated;
create index sale_returns_time_idx on private.sale_returns (pharmacy_id, created_at);
create index sale_returns_key_idx on private.sale_returns (sale_key);
create index sale_returns_seller_idx on private.sale_returns (seller_id) where seller_id is not null;
create index sale_returns_by_idx on private.sale_returns (created_by) where created_by is not null;

create table private.sale_return_lines (
  return_id uuid not null references private.sale_returns (id) on delete cascade,
  sale_id uuid not null,
  medicine_id uuid not null references public.medicines (id),
  quantity integer not null check (quantity > 0),
  amount numeric(14, 2) not null check (amount >= 0),    -- what had been paid for these boxes
  discount numeric(14, 2) not null default 0,
  cost numeric(14, 2),                                   -- their purchase price, when the sale had one
  primary key (return_id, sale_id)
);
alter table private.sale_return_lines enable row level security;
revoke all on private.sale_return_lines from public, anon, authenticated;
create index sale_return_lines_sale_idx on private.sale_return_lines (sale_id);
create index sale_return_lines_medicine_idx on private.sale_return_lines (medicine_id);

-- How the money went back: « credit » lowers what the customer owes, no money moves.
create table private.sale_return_refunds (
  id bigint generated always as identity primary key,
  return_id uuid not null references private.sale_returns (id) on delete cascade,
  method text not null references private.payment_methods (code),
  amount numeric(14, 2) not null check (amount > 0),
  customer_id uuid references private.customers (id),
  check ((method = 'credit') = (customer_id is not null))
);
alter table private.sale_return_refunds enable row level security;
revoke all on private.sale_return_refunds from public, anon, authenticated;
create index sale_return_refunds_return_idx on private.sale_return_refunds (return_id);
create index sale_return_refunds_customer_idx on private.sale_return_refunds (customer_id) where customer_id is not null;

alter table private.sale_settings
  add column worker_can_return boolean not null default false,
  add column worker_return_hours integer not null default 24 check (worker_return_hours between 1 and 720);

alter table public.reservations add column returned_at timestamptz;

alter table private.purchase_invoices
  add column cancelled_at timestamptz,
  add column cancelled_by uuid references public.profiles (id) on delete set null,
  add column cancel_reason text check (cancel_reason is null or char_length(cancel_reason) between 3 and 300);
alter table private.purchase_invoices drop constraint purchase_invoices_status_check;
alter table private.purchase_invoices
  add constraint purchase_invoices_status_check check (status in ('draft', 'approved', 'cancelled'));
create index purchase_invoices_cancelled_by_idx on private.purchase_invoices (cancelled_by) where cancelled_by is not null;

alter table private.supplier_payments
  add column voided_at timestamptz,
  add column voided_by uuid references public.profiles (id) on delete set null;
create index supplier_payments_voided_idx on private.supplier_payments (pharmacy_id, voided_at) where voided_at is not null;

-- The prices an approval replaced (an invoice approved before 067 has none: its cancellation leaves the prices).
create table private.purchase_price_changes (
  invoice_id uuid not null references private.purchase_invoices (id) on delete cascade,
  medicine_id uuid not null references public.medicines (id) on delete cascade,
  in_stock boolean not null,                             -- the pharmacy had the item before
  prev_sale numeric(12, 2),
  prev_cost numeric,
  new_sale numeric(12, 2),
  new_cost numeric,
  primary key (invoice_id, medicine_id)
);
alter table private.purchase_price_changes enable row level security;
revoke all on private.purchase_price_changes from public, anon, authenticated;
create index purchase_price_changes_medicine_idx on private.purchase_price_changes (medicine_id);

-- A closing now counts the electronic methods less what was given back: it may be below zero. Cash stays counted by hand.
alter table private.cash_close_lines drop constraint cash_close_lines_counted_check;
alter table private.cash_close_lines
  add constraint cash_close_lines_counted_check check (method <> 'cash' or counted >= 0);

-- -----------------------------------------------------------------------------
-- 2. Remembering the batches of a sale
-- -----------------------------------------------------------------------------
create function private.sales_keep_batches()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_text text := current_setting('dawai.sale_batches', true);
begin
  if coalesce(v_text, '') <> '' and coalesce(current_setting('dawai.moving_sales', true), '') <> '1' then
    insert into private.sale_batches (sale_id, pharmacy_id, batches)
    values (new.id, new.pharmacy_id, v_text::jsonb)
    on conflict (sale_id) do nothing;
    perform set_config('dawai.sale_batches', '', true);
  end if;
  return null;
end;
$$;
revoke all on function private.sales_keep_batches() from public, anon, authenticated;
create trigger sales_keep_batches after insert on private.sales for each row execute function private.sales_keep_batches();

do $patch$
declare
  v_def text := pg_get_functiondef('private.take_stock(uuid,uuid,integer)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, 'v_pump numeric;', 'v_pump numeric;
  v_taken jsonb := ''[]'';');
  v_new := replace(v_new, 'select b.id, b.quantity, b.unit_cost from private.stock_batches b',
    'select b.id, b.quantity, b.unit_cost, b.expires_on, b.batch_no from private.stock_batches b');
  v_new := replace(v_new, 'v_need := v_need - v_take;
  end loop;', 'v_need := v_need - v_take;
    v_taken := v_taken || jsonb_build_array(jsonb_build_object(
      ''quantity'', v_take, ''expires_on'', v_row.expires_on, ''batch_no'', v_row.batch_no, ''unit_cost'', v_row.unit_cost));
  end loop;
  perform set_config(''dawai.sale_batches'', v_taken::text, true);');
  if v_new = v_def or position('v_taken jsonb' in v_new) = 0 or position('b.expires_on, b.batch_no' in v_new) = 0
     or position('dawai.sale_batches' in v_new) = 0 then
    raise exception 'patch 067: take_stock';
  end if;
  execute v_new;

  -- The cart takes every line's boxes first and writes the sales afterwards.
  v_def := pg_get_functiondef('private.sell_cart(uuid,uuid,jsonb,numeric,jsonb,numeric,timestamptz)'::regprocedure);
  v_new := replace(v_def, '''cost'', v_cost, ''expires'', v_expiry));',
    '''cost'', v_cost, ''expires'', v_expiry,
      ''batches'', coalesce(nullif(current_setting(''dawai.sale_batches'', true), ''''), ''[]'')::jsonb));');
  v_new := replace(v_new, 'select x.medicine_id, x.quantity, x.list, x.unit, x.cost, x.expires',
    'select x.medicine_id, x.quantity, x.list, x.unit, x.cost, x.expires, x.batches');
  v_new := replace(v_new, 'cost numeric, expires date)', 'cost numeric, expires date, batches jsonb)');
  v_new := replace(v_new, 'perform set_config(''dawai.sale_expiry'', coalesce(v_line.expires::text, ''''), true);',
    'perform set_config(''dawai.sale_expiry'', coalesce(v_line.expires::text, ''''), true);
    perform set_config(''dawai.sale_batches'', v_line.batches::text, true);');
  if v_new = v_def or position('''batches'', coalesce' in v_new) = 0 or position('expires date, batches jsonb' in v_new) = 0
     or position('v_line.batches::text' in v_new) = 0 or position('x.expires, x.batches' in v_new) = 0 then
    raise exception 'patch 067: sell_cart';
  end if;
  execute v_new;

  v_def := pg_get_functiondef('private.merge_medicine_core(uuid,uuid)'::regprocedure);
  v_new := replace(v_def, 'update private.purchase_lines set medicine_id = p_into_id where medicine_id = p_medicine_id;',
    'update private.purchase_lines set medicine_id = p_into_id where medicine_id = p_medicine_id;
  update private.sale_return_lines set medicine_id = p_into_id where medicine_id = p_medicine_id;');
  if v_new = v_def then raise exception 'patch 067: merge_medicine_core'; end if;
  execute v_new;
end;
$patch$;

-- -----------------------------------------------------------------------------
-- 3. Who may return
-- -----------------------------------------------------------------------------
-- The closings the money of a sale or of a return falls in: the whole pharmacy's, or the person's own.
create function private.day_is_closed(p_pharmacy_id uuid, p_day date, p_user uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from private.cash_closes c
                 where c.pharmacy_id = p_pharmacy_id and c.day = p_day and (not c.own_only or c.seller_id = p_user));
$$;

create function private.sale_day_closed(p_pharmacy_id uuid, p_sale_key uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from private.sales s
    where s.pharmacy_id = p_pharmacy_id and (s.cart_id = p_sale_key or (s.cart_id is null and s.id = p_sale_key))
      and private.day_is_closed(p_pharmacy_id, (s.sold_at at time zone private.stats_time_zone())::date, s.sold_by))
    or private.day_is_closed(p_pharmacy_id, private.today_nkc(), (select auth.uid()));
$$;

-- Why the signed-in member may not return anything of this sale (null = he may).
create function private.return_refusal(p_pharmacy_id uuid, p_sale_key uuid)
returns text
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_seller uuid;
  v_at timestamptz;
  v_allowed boolean;
  v_hours integer;
begin
  select s.sold_by, s.sold_at into v_seller, v_at from private.sales s
  where s.pharmacy_id = p_pharmacy_id and (s.cart_id = p_sale_key or (s.cart_id is null and s.id = p_sale_key))
  limit 1;
  if not found then
    return 'sale_not_found';
  end if;
  if private.is_viewer(p_pharmacy_id) then
    return 'viewer_read_only';
  end if;
  if private.is_owner(p_pharmacy_id) then
    return null;
  end if;
  select s.worker_can_return, s.worker_return_hours into v_allowed, v_hours
  from private.sale_settings s where s.pharmacy_id = p_pharmacy_id;
  if not coalesce(v_allowed, false) or not private.is_team_member(p_pharmacy_id) then
    return 'return_not_allowed';
  end if;
  if v_seller is distinct from (select auth.uid()) then
    return 'not_your_sale';
  end if;
  if v_at < now() - make_interval(hours => coalesce(v_hours, 24)) then
    return 'return_too_late';
  end if;
  if private.sale_day_closed(p_pharmacy_id, p_sale_key) then
    return 'day_closed';
  end if;
  return null;
end;
$$;

create function public.set_return_settings(p_pharmacy_id uuid, p_worker_can_return boolean, p_hours integer)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_worker_can_return is null or p_hours is null or p_hours not between 1 and 720 then
    raise exception 'invalid_input';
  end if;
  insert into private.sale_settings (pharmacy_id, worker_can_return, worker_return_hours, updated_by)
  values (p_pharmacy_id, p_worker_can_return, p_hours, (select auth.uid()))
  on conflict (pharmacy_id) do update
    set worker_can_return = excluded.worker_can_return, worker_return_hours = excluded.worker_return_hours,
        updated_at = now(), updated_by = excluded.updated_by;
end;
$$;

do $patch$
declare
  v_def text := pg_get_functiondef('public.get_sale_settings(uuid)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, '''can_edit_price'', r.can_edit,',
    '''can_edit_price'', r.can_edit,
      ''worker_can_return'', coalesce(s.worker_can_return, false),
      ''worker_return_hours'', coalesce(s.worker_return_hours, 24),');
  if v_new = v_def then raise exception 'patch 067: get_sale_settings'; end if;
  execute v_new;

  -- The split of a sale that was partly given back is history: it is not rewritten.
  v_def := pg_get_functiondef('private.payment_change_refusal(uuid)'::regprocedure);
  v_new := replace(v_def, 'if private.is_viewer(v_ticket.pharmacy_id) then',
    'if exists (select 1 from private.sale_returns r where r.sale_key = p_ticket_id) then
    return ''sale_returned'';
  end if;
  if private.is_viewer(v_ticket.pharmacy_id) then');
  if v_new = v_def then raise exception 'patch 067: payment_change_refusal'; end if;
  execute v_new;
end;
$patch$;

-- -----------------------------------------------------------------------------
-- 4. The return
-- -----------------------------------------------------------------------------
-- Moves what a closing expected. Cash keeps what was counted; an electronic amount nobody typed follows.
create function private.move_closes(p_pharmacy_id uuid, p_day date, p_user uuid, p_method text, p_delta numeric)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_close uuid;
  v_n integer := 0;
begin
  for v_close in
    select c.id from private.cash_closes c
    where c.pharmacy_id = p_pharmacy_id and c.day = p_day and (not c.own_only or c.seller_id = p_user)
  loop
    insert into private.cash_close_lines as l (close_id, method, expected, counted)
    values (v_close, p_method, p_delta, case when p_method = 'cash' then 0 else p_delta end)
    on conflict (close_id, method) do update
      set expected = l.expected + excluded.expected,
          counted = case when l.method <> 'cash' and not l.typed then l.expected + excluded.expected else l.counted end;
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;

-- p_done boxes of the line are already back; p_qty more come back: the last taken first (the boxes of no batch, then
-- the latest date), so that what stays sold is what first-expiry-first-out would have sold.
create function private.restore_stock(p_pharmacy_id uuid, p_sale_id uuid, p_sold_at timestamptz, p_done integer, p_qty integer)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_sale private.sales;
  v_batches jsonb;
  v_dated integer;
  v_skip integer := p_done;
  v_left integer := p_qty;
  v_take integer;
  v_row record;
  v_back jsonb := '[]';
begin
  select * into v_sale from private.sales where pharmacy_id = p_pharmacy_id and id = p_sale_id and sold_at = p_sold_at;
  select b.batches into v_batches from private.sale_batches b where b.sale_id = p_sale_id;
  if v_batches is null then
    v_batches := case when v_sale.expires_on is null then '[]'::jsonb else jsonb_build_array(jsonb_build_object(
      'quantity', v_sale.quantity, 'expires_on', v_sale.expires_on, 'batch_no', null, 'unit_cost', v_sale.unit_cost)) end;
  end if;
  select coalesce(sum(x.quantity), 0) into v_dated from jsonb_to_recordset(v_batches) as x(quantity integer);
  for v_row in
    select * from (
      select greatest(0, v_sale.quantity - v_dated) as quantity, null::date as expires_on, null::text as batch_no,
             null::numeric as unit_cost
      union all
      select x.quantity, x.expires_on, x.batch_no, x.unit_cost
      from jsonb_to_recordset(v_batches) as x(quantity integer, expires_on date, batch_no text, unit_cost numeric)
    ) p
    order by p.expires_on desc nulls first, p.batch_no desc nulls first
  loop
    exit when v_left <= 0;
    v_take := least(v_skip, v_row.quantity);
    v_skip := v_skip - v_take;
    v_take := least(v_left, v_row.quantity - v_take);
    continue when v_take <= 0;
    v_left := v_left - v_take;
    if v_row.expires_on is not null then
      v_back := v_back || jsonb_build_array(jsonb_build_object(
        'quantity', v_take, 'expires_on', v_row.expires_on, 'batch_no', v_row.batch_no, 'unit_cost', v_row.unit_cost));
    end if;
  end loop;

  -- An item removed from the stock since the sale comes back.
  insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price)
  values (p_pharmacy_id, v_sale.medicine_id, 0, coalesce(v_sale.list_price, v_sale.unit_price))
  on conflict (pharmacy_id, medicine_id) do nothing;
  if (select i.quantity + p_qty from public.inventory i
      where i.pharmacy_id = p_pharmacy_id and i.medicine_id = v_sale.medicine_id for update) > 100000 then
    raise exception 'invalid_quantity';
  end if;
  update public.inventory set quantity = quantity + p_qty
  where pharmacy_id = p_pharmacy_id and medicine_id = v_sale.medicine_id;
  insert into private.stock_batches as b (pharmacy_id, medicine_id, quantity, expires_on, batch_no, unit_cost)
  select p_pharmacy_id, v_sale.medicine_id, x.quantity, x.expires_on, x.batch_no, x.unit_cost
  from jsonb_to_recordset(v_back) as x(quantity integer, expires_on date, batch_no text, unit_cost numeric)
  on conflict (pharmacy_id, medicine_id, expires_on, (coalesce(batch_no, '')))
  do update set quantity = b.quantity + excluded.quantity,
    unit_cost = private.merge_cost(b.quantity, b.unit_cost, excluded.quantity, excluded.unit_cost);
  -- Availability counts expired boxes out: computed again with the batches back.
  update public.inventory set quantity = quantity where pharmacy_id = p_pharmacy_id and medicine_id = v_sale.medicine_id;
end;
$$;

-- p_ticket_id: the sale in the log. p_items: [{sale_id, quantity}]; null = everything not yet returned (cancellation).
-- p_refund_method: null = as it was paid (cash first). A sale on credit lowers the customer's debt before any money.
-- Errors: not_member, viewer_read_only, subscription_inactive, sale_not_found, return_not_allowed, not_your_sale,
--   return_too_late, day_closed, day_closed_confirm, already_returned, invalid_input, invalid_quantity (detail = sale id),
--   invalid_payment, method_not_enabled.
create function public.return_sale(
  p_pharmacy_id uuid, p_key uuid, p_ticket_id uuid, p_items jsonb default null, p_reason text default null,
  p_refund_method text default null, p_confirm_closed boolean default false
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_refusal text;
  v_text text;
  v_closed boolean;
  v_today date := private.today_nkc();
  v_seller uuid;
  v_line record;
  v_done integer;
  v_done_amount numeric;
  v_done_discount numeric;
  v_done_cost numeric;
  v_qty integer;
  v_rows jsonb := '[]';
  v_total numeric := 0;
  v_credit record;
  v_debt numeric := 0;
  v_rest numeric;
  v_part numeric;
  v_refunds jsonb := '[]';
  v_pay record;
  v_closes integer := 0;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if p_key is null or p_ticket_id is null
     or (p_items is not null and (jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) not between 1 and 50))
     or (p_reason is not null and p_reason not in ('changed_mind', 'wrong_medicine', 'wrong_quantity', 'other')) then
    raise exception 'invalid_input';
  end if;
  -- A closing being recorded right now waits, then counts the return.
  lock table private.cash_closes in share row exclusive mode;
  perform pg_advisory_xact_lock(hashtext('return:' || p_ticket_id::text));
  if exists (select 1 from private.sale_returns r where r.id = p_key and r.pharmacy_id = p_pharmacy_id) then
    return (select jsonb_build_object('replayed', true, 'total', r.total,
              'refunds', coalesce((select jsonb_agg(jsonb_build_object('method', f.method, 'amount', f.amount) order by f.id)
                                   from private.sale_return_refunds f where f.return_id = r.id), '[]'::jsonb))
            from private.sale_returns r where r.id = p_key);
  end if;
  v_refusal := private.return_refusal(p_pharmacy_id, p_ticket_id);
  if v_refusal is not null then
    raise exception '%', v_refusal;
  end if;
  v_closed := private.sale_day_closed(p_pharmacy_id, p_ticket_id);
  if v_closed and not coalesce(p_confirm_closed, false) then
    raise exception 'day_closed_confirm';
  end if;
  if p_items is not null then
    if (select count(*) <> count(distinct e.value ->> 'sale_id') from jsonb_array_elements(p_items) as e) then
      raise exception 'invalid_input';
    end if;
    if exists (select 1 from jsonb_array_elements(p_items) as e
               where not exists (select 1 from private.sales s where s.pharmacy_id = p_pharmacy_id
                                 and (s.cart_id = p_ticket_id or (s.cart_id is null and s.id = p_ticket_id))
                                 and s.id::text = e.value ->> 'sale_id')) then
      raise exception 'invalid_input';
    end if;
  end if;

  for v_line in
    select s.* from private.sales s
    where s.pharmacy_id = p_pharmacy_id and (s.cart_id = p_ticket_id or (s.cart_id is null and s.id = p_ticket_id))
    order by s.medicine_id, s.id
  loop
    v_seller := v_line.sold_by;
    select coalesce(sum(l.quantity), 0), coalesce(sum(l.amount), 0), coalesce(sum(l.discount), 0), coalesce(sum(l.cost), 0)
    into v_done, v_done_amount, v_done_discount, v_done_cost
    from private.sale_return_lines l where l.sale_id = v_line.id;
    if p_items is null then
      v_qty := v_line.quantity - v_done;
      continue when v_qty <= 0;
    else
      select e.value ->> 'quantity' into v_text from jsonb_array_elements(p_items) as e where e.value ->> 'sale_id' = v_line.id::text;
      continue when not found;
      if coalesce(v_text, '') !~ '^[0-9]{1,3}$' or v_text::integer < 1 or v_text::integer > v_line.quantity - v_done then
        raise exception 'invalid_quantity' using detail = v_line.id::text;
      end if;
      v_qty := v_text::integer;
    end if;
    perform private.restore_stock(p_pharmacy_id, v_line.id, v_line.sold_at, v_done, v_qty);
    -- To the cent: returning everything gives back exactly what was paid for the line.
    v_part := greatest(0, round(coalesce(v_line.amount, 0) * (v_done + v_qty) / v_line.quantity, 2) - v_done_amount);
    v_total := v_total + v_part;
    v_rows := v_rows || jsonb_build_array(jsonb_build_object(
      'sale_id', v_line.id, 'medicine_id', v_line.medicine_id, 'quantity', v_qty, 'amount', v_part,
      'discount', round(coalesce(v_line.discount, 0) * (v_done + v_qty) / v_line.quantity, 2) - v_done_discount,
      'cost', case when v_line.unit_cost is not null and v_line.unit_price is not null
                   then round(v_line.unit_cost * (v_done + v_qty), 2) - v_done_cost end));
  end loop;
  if jsonb_array_length(v_rows) = 0 then
    raise exception 'already_returned';
  end if;

  -- The debt first: at most what this sale put on it, and never below what the customer still owes.
  v_rest := v_total;
  select p.customer_id, sum(p.amount) as amount into v_credit
  from private.sale_payments p where p.ticket_id = p_ticket_id and p.method = 'credit'
  group by p.customer_id limit 1;
  if found and v_rest > 0 then
    perform pg_advisory_xact_lock(hashtext('customer:' || v_credit.customer_id::text));
    v_debt := greatest(0, least(v_rest,
      v_credit.amount - coalesce((select sum(f.amount) from private.sale_return_refunds f
                                  join private.sale_returns r on r.id = f.return_id
                                  where r.sale_key = p_ticket_id and f.method = 'credit'), 0),
      private.customer_balance(v_credit.customer_id)));
    if v_debt > 0 then
      v_refunds := jsonb_build_array(jsonb_build_object('method', 'credit', 'amount', v_debt, 'customer_id', v_credit.customer_id));
      v_rest := v_rest - v_debt;
    end if;
  end if;

  if v_rest > 0 and p_refund_method is not null then
    if not exists (select 1 from private.payment_methods m where m.code = p_refund_method and m.active and m.code <> 'credit') then
      raise exception 'invalid_payment';
    end if;
    if p_refund_method <> 'cash'
       and not exists (select 1 from private.pharmacy_payment_methods pm
                       where pm.pharmacy_id = p_pharmacy_id and pm.method = p_refund_method and pm.enabled)
       and not exists (select 1 from private.sale_payments y where y.ticket_id = p_ticket_id and y.method = p_refund_method) then
      raise exception 'method_not_enabled';
    end if;
    v_refunds := v_refunds || jsonb_build_array(jsonb_build_object('method', p_refund_method, 'amount', v_rest));
    v_rest := 0;
  end if;
  -- As it was paid: cash first, each method up to what it brought in and has not given back.
  if v_rest > 0 then
    for v_pay in
      select y.method, y.amount - coalesce((select sum(f.amount) from private.sale_return_refunds f
                                            join private.sale_returns r on r.id = f.return_id
                                            where r.sale_key = p_ticket_id and f.method = y.method), 0) as left_amount
      from private.sale_payments y where y.ticket_id = p_ticket_id and y.method <> 'credit'
      order by (y.method = 'cash') desc, y.id
    loop
      exit when v_rest <= 0;
      v_part := least(v_rest, v_pay.left_amount);
      continue when v_part <= 0;
      v_refunds := v_refunds || jsonb_build_array(jsonb_build_object('method', v_pay.method, 'amount', v_part));
      v_rest := v_rest - v_part;
    end loop;
    -- What no method accounts for (a debt already settled, a sale without a recorded payment): cash.
    if v_rest > 0 then
      if exists (select 1 from jsonb_array_elements(v_refunds) e where e.value ->> 'method' = 'cash') then
        select jsonb_agg(case when e.value ->> 'method' = 'cash'
                              then jsonb_set(e.value, '{amount}', to_jsonb((e.value ->> 'amount')::numeric + v_rest))
                              else e.value end order by e.n)
        into v_refunds from jsonb_array_elements(v_refunds) with ordinality as e(value, n);
      else
        v_refunds := v_refunds || jsonb_build_array(jsonb_build_object('method', 'cash', 'amount', v_rest));
      end if;
    end if;
  end if;

  insert into private.sale_returns (id, pharmacy_id, sale_key, seller_id, created_by, kind, reason, total)
  values (p_key, p_pharmacy_id, p_ticket_id, v_seller, v_uid, case when p_items is null then 'cancel' else 'return' end,
          p_reason, v_total);
  insert into private.sale_return_lines (return_id, sale_id, medicine_id, quantity, amount, discount, cost)
  select p_key, x.sale_id, x.medicine_id, x.quantity, x.amount, x.discount, x.cost
  from jsonb_to_recordset(v_rows) as x(sale_id uuid, medicine_id uuid, quantity integer, amount numeric, discount numeric, cost numeric);
  insert into private.sale_return_refunds (return_id, method, amount, customer_id)
  select p_key, x.method, x.amount, x.customer_id
  from jsonb_to_recordset(v_refunds) as x(method text, amount numeric, customer_id uuid);

  -- A citizen's reservation stays « collected », marked as returned.
  update public.reservations set returned_at = now()
  where pharmacy_id = p_pharmacy_id and returned_at is null and id in (
    select s.reservation_id from private.sales s
    join jsonb_to_recordset(v_rows) as x(sale_id uuid) on x.sale_id = s.id
    where s.pharmacy_id = p_pharmacy_id and s.reservation_id is not null);

  -- Today's closings made before this return.
  for v_pay in select x.method, x.amount from jsonb_to_recordset(v_refunds) as x(method text, amount numeric) loop
    v_closes := greatest(v_closes, private.move_closes(p_pharmacy_id, v_today, v_uid, v_pay.method, -v_pay.amount));
  end loop;

  return jsonb_build_object('replayed', false, 'total', v_total, 'closes', v_closes,
    'refunds', coalesce((select jsonb_agg(jsonb_build_object('method', x.method, 'amount', x.amount))
                         from jsonb_to_recordset(v_refunds) as x(method text, amount numeric)), '[]'::jsonb));
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. The till and the debts
-- -----------------------------------------------------------------------------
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
    -- what was given back that day, whatever the day of the sale
    select f.method, -f.amount
    from private.sale_returns r
    join private.sale_return_refunds f on f.return_id = r.id
    where r.pharmacy_id = p_pharmacy_id
      and r.created_at >= (p_day::timestamp at time zone private.stats_time_zone())
      and r.created_at < ((p_day + 1)::timestamp at time zone private.stats_time_zone())
      and (p_seller is null or r.created_by = p_seller)
    union all
    select 'cash', k.amount from private.customer_payments k
    where k.pharmacy_id = p_pharmacy_id and k.day = p_day and k.method = 'cash' and (p_seller is null or k.created_by = p_seller)
    union all
    select 'cash', -s.amount from private.supplier_payments s
    where s.pharmacy_id = p_pharmacy_id and s.day = p_day and s.method = 'cash' and (p_seller is null or s.created_by = p_seller)
    union all
    -- the payment of a cancelled invoice: back in the drawer the day of the cancellation
    select 'cash', v.amount from private.supplier_payments v
    where v.pharmacy_id = p_pharmacy_id and v.method = 'cash' and v.voided_at is not null
      and (v.voided_at at time zone private.stats_time_zone())::date = p_day and (p_seller is null or v.voided_by = p_seller)
    union all
    select 'cash', r.refund_amount from private.purchase_returns r
    where r.pharmacy_id = p_pharmacy_id and r.day = p_day and r.refund_method = 'cash' and r.refund_amount > 0
      and (p_seller is null or r.created_by = p_seller)
  ) x
  group by x.method
$$;

do $patch$
declare
  v_def text;
  v_new text;
begin
  v_def := pg_get_functiondef('public.cash_day(uuid,date)'::regprocedure);
  v_new := replace(v_def, '''supplier_cash_in'', coalesce((select sum(r.refund_amount) from private.purchase_returns r',
    '''returns_total'', coalesce((select sum(r.total) from private.sale_returns r
       where r.pharmacy_id = p_pharmacy_id and (r.created_at at time zone private.stats_time_zone())::date = p_day
         and (v_all or r.created_by = v_uid)), 0),
    ''returns_cash'', coalesce((select sum(f.amount) from private.sale_returns r
       join private.sale_return_refunds f on f.return_id = r.id and f.method = ''cash''
       where r.pharmacy_id = p_pharmacy_id and (r.created_at at time zone private.stats_time_zone())::date = p_day
         and (v_all or r.created_by = v_uid)), 0),
    ''supplier_cash_void'', coalesce((select sum(v.amount) from private.supplier_payments v
       where v.pharmacy_id = p_pharmacy_id and v.method = ''cash'' and (v.voided_at at time zone private.stats_time_zone())::date = p_day
         and (v_all or v.voided_by = v_uid)), 0),
    ''supplier_cash_in'', coalesce((select sum(r.refund_amount) from private.purchase_returns r');
  if v_new = v_def then raise exception 'patch 067: cash_day'; end if;
  v_def := v_new;
  -- a closing also counts the sales given back after it
  v_new := replace(v_def, '''changed_ids'', (select coalesce(jsonb_agg(distinct h.ticket_id), ''[]''::jsonb)',
    '''returned_ids'', (select coalesce(jsonb_agg(distinct r.sale_key), ''[]''::jsonb) from private.sale_returns r
                                where r.pharmacy_id = c.pharmacy_id and r.created_at >= c.closed_at
                                  and (r.created_at at time zone private.stats_time_zone())::date = c.day
                                  and (not c.own_only or c.seller_id = r.created_by)),
               ''changed_ids'', (select coalesce(jsonb_agg(distinct h.ticket_id), ''[]''::jsonb)');
  if v_new = v_def then raise exception 'patch 067: cash_day closes'; end if;
  execute v_new;

  -- the closing of a day with more given back than sold by an electronic method
  v_def := pg_get_functiondef('public.change_sale_payments(uuid,uuid,jsonb,boolean)'::regprocedure);
  v_new := replace(v_def, 'greatest(0, l.expected + excluded.expected)', 'l.expected + excluded.expected');
  v_new := replace(v_new, 'else greatest(0, v_delta.amount) end', 'else v_delta.amount end');
  if v_new = v_def then raise exception 'patch 067: change_sale_payments'; end if;
  execute v_new;

  -- a return of a sale on credit lowers what the customer owes
  v_def := pg_get_functiondef('private.customer_balance(uuid)'::regprocedure);
  v_new := replace(v_def, '- coalesce((select sum(k.amount) from private.customer_payments k',
    '- coalesce((select sum(f.amount) from private.sale_return_refunds f join private.sale_returns r on r.id = f.return_id
                   where f.customer_id = c.id and private.entry_counted(
                     (r.created_at at time zone private.stats_time_zone())::date, r.created_at, c.opening_date, c.opening_set_at)), 0)
       - coalesce((select sum(k.amount) from private.customer_payments k');
  if v_new = v_def then raise exception 'patch 067: customer_balance'; end if;
  execute v_new;

  v_def := pg_get_functiondef('public.customer_statement(uuid,uuid)'::regprocedure);
  v_new := replace(v_def, 'union all
      select ''payment'', 2, k.day,',
    'union all
      select ''return'', 2, (r.created_at at time zone v_tz)::date, r.created_at, 0, f.amount, null, null, null,
             (select string_agg(m.name || '' × '' || l.quantity, ''، '' order by m.name)
              from private.sale_return_lines l join public.medicines m on m.id = l.medicine_id where l.return_id = r.id),
             r.created_by, f.id,
             private.entry_counted((r.created_at at time zone v_tz)::date, r.created_at, v_c.opening_date, v_c.opening_set_at)
      from private.sale_return_refunds f join private.sale_returns r on r.id = f.return_id
      where f.customer_id = v_c.id
      union all
      select ''payment'', 2, k.day,');
  if v_new = v_def then raise exception 'patch 067: customer_statement'; end if;
  execute v_new;

  v_def := pg_get_functiondef('private.party_moves(uuid)'::regprocedure);
  v_new := replace(v_def, 'where p.pharmacy_id = p_pharmacy_id
  group by p.group_key', 'where p.pharmacy_id = p_pharmacy_id and p.voided_at is null
  group by p.group_key');
  v_new := replace(v_new, 'union all
  select ''c:'' || k.id,',
    'union all
  select ''x:'' || f.id, ''customer'', c.id, c.name, ''return'', ''dawai'', (r.created_at at time zone private.stats_time_zone())::date,
         r.created_at, f.amount, null, r.created_by, null, null, null,
         (select string_agg(m.name || '' × '' || l.quantity, ''، '' order by m.name)
          from private.sale_return_lines l join public.medicines m on m.id = l.medicine_id where l.return_id = r.id),
         null, null,
         private.entry_counted((r.created_at at time zone private.stats_time_zone())::date, r.created_at, c.opening_date, c.opening_set_at)
  from private.sale_return_refunds f
  join private.sale_returns r on r.id = f.return_id
  join private.customers c on c.id = f.customer_id
  where r.pharmacy_id = p_pharmacy_id
  union all
  select ''c:'' || k.id,');
  if position('p.voided_at is null' in v_new) = 0 or position('sale_return_refunds' in v_new) = 0 then
    raise exception 'patch 067: party_moves';
  end if;
  execute v_new;

  v_def := pg_get_functiondef('public.supplier_statement(uuid,uuid)'::regprocedure);
  v_new := replace(v_def, 'where p.supplier_id = v_s.id
      group by p.group_key', 'where p.supplier_id = v_s.id and p.voided_at is null
      group by p.group_key');
  if v_new = v_def then raise exception 'patch 067: supplier_statement'; end if;
  execute v_new;

  -- a payment typed by hand on an invoice cancelled since stays paid: it covers the supplier's other debts
  v_def := pg_get_functiondef('private.opening_outstanding(uuid)'::regprocedure);
  v_new := replace(v_def, '(i.id is null or private.invoice_in_opening(i)) and private.payment_counted(p)',
    '(i.id is null or i.status = ''cancelled'' or private.invoice_in_opening(i)) and p.voided_at is null and private.payment_counted(p)');
  if v_new = v_def then raise exception 'patch 067: opening_outstanding'; end if;
  execute v_new;

  v_def := pg_get_functiondef('public.purchase_stats(uuid,date,date)'::regprocedure);
  v_new := replace(v_def, 'where p.pharmacy_id = p_pharmacy_id and p.day between p_from and p_to',
    'where p.pharmacy_id = p_pharmacy_id and p.voided_at is null and p.day between p_from and p_to');
  if v_new = v_def then raise exception 'patch 067: purchase_stats'; end if;
  execute v_new;
end;
$patch$;

-- -----------------------------------------------------------------------------
-- 6. Statistics: the summaries less what was given back, on the day of the return
-- -----------------------------------------------------------------------------
create view private.sales_daily_net as
select x.pharmacy_id, x.day, x.medicine_id,
       sum(x.sales_count)::integer as sales_count, sum(x.units)::integer as units, sum(x.revenue) as revenue,
       sum(x.unpriced_count)::integer as unpriced_count, sum(x.unpriced_units)::integer as unpriced_units,
       sum(x.cost) as cost, sum(x.costed_revenue) as costed_revenue, sum(x.costed_count)::integer as costed_count
from (
  select d.pharmacy_id, d.day, d.medicine_id, d.sales_count, d.units, d.revenue, d.unpriced_count, d.unpriced_units,
         d.cost, d.costed_revenue, d.costed_count
  from private.sales_daily d
  union all
  select r.pharmacy_id, (r.created_at at time zone private.stats_time_zone())::date, l.medicine_id, 0, -l.quantity, -l.amount, 0, 0,
         -coalesce(l.cost, 0), case when l.cost is null then 0 else -l.amount end, 0
  from private.sale_returns r join private.sale_return_lines l on l.return_id = r.id
) x
group by x.pharmacy_id, x.day, x.medicine_id;

create view private.sales_hourly_net as
select h.pharmacy_id, h.day, h.hour, h.sold_by, h.sales_count, h.units, h.revenue, h.unpriced_count
from private.sales_hourly h
union all
select r.pharmacy_id, (r.created_at at time zone private.stats_time_zone())::date,
       extract(hour from r.created_at at time zone private.stats_time_zone())::smallint, r.seller_id,
       0, -sum(l.quantity)::integer, -sum(l.amount), 0
from private.sale_returns r join private.sale_return_lines l on l.return_id = r.id
group by r.id, r.pharmacy_id, r.created_at, r.seller_id;

revoke all on private.sales_daily_net, private.sales_hourly_net from public, anon, authenticated;

-- « returns » of a period, for the statistics screens.
create function private.returns_summary(p_pharmacy_id uuid, p_from date, p_to date)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object('count', count(distinct r.id), 'boxes', coalesce(sum(l.quantity), 0), 'amount', coalesce(sum(l.amount), 0))
  from private.sale_returns r join private.sale_return_lines l on l.return_id = r.id
  where r.pharmacy_id = p_pharmacy_id
    and r.created_at >= (p_from::timestamp at time zone private.stats_time_zone())
    and r.created_at < ((p_to + 1)::timestamp at time zone private.stats_time_zone());
$$;

do $patch$
declare
  v_def text;
  v_new text;
begin
  v_def := pg_get_functiondef('private.pharmacy_stats(uuid,date,date)'::regprocedure);
  v_new := replace(v_def, 'private.sales_daily x', 'private.sales_daily_net x');
  v_new := replace(v_new, 'private.sales_hourly x', 'private.sales_hourly_net x');
  v_new := replace(v_new, 'x.sales_count > x.unpriced_count as priced', '(x.sales_count > x.unpriced_count or x.sales_count = 0) as priced');
  v_new := replace(v_new, 'filter (where x.sales_count > x.unpriced_count)', 'filter (where x.sales_count > x.unpriced_count or x.sales_count = 0)');
  v_new := replace(v_new, 'from per_medicine p order by rank', 'from per_medicine p where p.boxes > 0 order by rank');
  v_new := replace(v_new, '''recorded_since'', private.sales_recorded_since(),',
    '''recorded_since'', private.sales_recorded_since(),
    ''returns'', private.returns_summary(p_pharmacy_id, p_from, p_to),');
  if position('sales_daily_net' in v_new) = 0 or position('sales_hourly_net' in v_new) = 0 or position('returns_summary' in v_new) = 0
     or position('private.sales_daily x' in v_new) > 0 or position('p.boxes > 0' in v_new) = 0 then
    raise exception 'patch 067: pharmacy_stats';
  end if;
  execute v_new;

  v_def := pg_get_functiondef('private.pharmacies_group_summary(date,date)'::regprocedure);
  v_new := replace(v_def, 'from private.sales_daily d', 'from private.sales_daily_net d');
  v_new := replace(v_new, 'filter (where d.sales_count > d.unpriced_count)', 'filter (where d.sales_count > d.unpriced_count or d.sales_count = 0)');
  v_new := replace(v_new, '''reservations'', case when st.has_access then coalesce(r.total, 0) end,',
    '''returns'', case when st.has_access and st.money then private.returns_summary(p.id, p_from, p_to) -> ''amount'' end,
          ''reservations'', case when st.has_access then coalesce(r.total, 0) end,');
  if position('sales_daily_net' in v_new) = 0 or position('returns_summary' in v_new) = 0 then
    raise exception 'patch 067: pharmacies_group_summary';
  end if;
  execute v_new;

  v_def := pg_get_functiondef('private.my_pharmacies_summary()'::regprocedure);
  v_new := replace(v_def, 'from private.sales_daily x', 'from private.sales_daily_net x');
  if v_new = v_def then raise exception 'patch 067: my_pharmacies_summary'; end if;
  execute v_new;
end;
$patch$;

-- CSV export and backup: a return is a line of its own, negative, on its day.
create or replace function private.pharmacy_sales(p_pharmacy_id uuid, p_from date, p_to date)
returns table (sale_id uuid, sold_at timestamptz, medicine_id uuid, name text, form text, quantity integer,
               unit_price numeric, amount numeric, source text, seller text, unit_cost numeric, cost numeric, profit numeric)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_tz constant text := private.stats_time_zone();
  v_profit boolean;
begin
  perform private.assert_export_owner_data(p_pharmacy_id);
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from >= private.stats_max_days() then
    raise exception 'invalid_period';
  end if;
  v_profit := private.can_see_profit(p_pharmacy_id);
  return query
    select u.* from (
      select s.id, s.sold_at, s.medicine_id, m.name, m.form, s.quantity, s.unit_price, s.amount, s.source,
             coalesce(nullif(pr.full_name, ''), pr.email),
             case when v_profit then s.unit_cost end,
             case when v_profit and s.unit_cost is not null then round(s.quantity * s.unit_cost, 2) end,
             case when v_profit and s.unit_cost is not null and s.unit_price is not null
                  then round(s.amount - s.quantity * s.unit_cost, 2) end
      from private.sales s
      join public.medicines m on m.id = s.medicine_id
      left join public.profiles pr on pr.id = s.sold_by
      where s.pharmacy_id = p_pharmacy_id
        and s.sold_at >= (p_from::timestamp at time zone v_tz) and s.sold_at < ((p_to + 1)::timestamp at time zone v_tz)
      union all
      select l.sale_id, r.created_at, l.medicine_id, m.name, m.form, -l.quantity, round(l.amount / l.quantity, 2), -l.amount, 'return'::text,
             coalesce(nullif(pr.full_name, ''), pr.email),
             case when v_profit and l.cost is not null then round(l.cost / l.quantity, 4) end,
             case when v_profit then -l.cost end,
             case when v_profit and l.cost is not null then l.cost - l.amount end
      from private.sale_returns r
      join private.sale_return_lines l on l.return_id = r.id
      join public.medicines m on m.id = l.medicine_id
      left join public.profiles pr on pr.id = r.created_by
      where r.pharmacy_id = p_pharmacy_id
        and r.created_at >= (p_from::timestamp at time zone v_tz) and r.created_at < ((p_to + 1)::timestamp at time zone v_tz)
    ) u
    order by 2, 1;
end;
$$;

-- -----------------------------------------------------------------------------
-- 7. The log of sales
-- -----------------------------------------------------------------------------
-- A sale of the period, or given back during it (then listed at the hour of the return). Each sale carries its returns.
-- A worker reads only the sales he made.
create or replace function public.sale_tickets(
  p_pharmacy_id uuid, p_from date, p_to date, p_seller uuid default null, p_query text default null,
  p_limit integer default 50, p_offset integer default 0
)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_tz constant text := private.stats_time_zone();
  v_profit boolean;
  v_seller uuid := p_seller;
  v_like text;
  v_start timestamptz;
  v_end timestamptz;
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_member(p_pharmacy_id);
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from >= private.stats_max_days() then
    raise exception 'invalid_period';
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 500 or p_offset is null or p_offset < 0 then
    raise exception 'invalid_limit';
  end if;
  v_profit := private.can_see_profit(p_pharmacy_id);
  if not v_profit then
    v_seller := (select auth.uid());
  end if;
  v_like := case when nullif(btrim(coalesce(p_query, '')), '') is null then null
                 else '%' || replace(replace(replace(btrim(p_query), '\', '\\'), '%', '\%'), '_', '\_') || '%' end;
  v_start := p_from::timestamp at time zone v_tz;
  v_end := (p_to + 1)::timestamp at time zone v_tz;
  return (
    with sold as (
      select coalesce(s.cart_id, s.id) as k, max(s.sold_at) as at
      from private.sales s
      join public.medicines m on m.id = s.medicine_id
      where s.pharmacy_id = p_pharmacy_id and s.sold_at >= v_start and s.sold_at < v_end
        and (v_seller is null or s.sold_by = v_seller)
        and (v_like is null or m.name ilike v_like escape '\')
      group by coalesce(s.cart_id, s.id)
    ),
    back as (
      select r.sale_key as k, max(r.created_at) as at
      from private.sale_returns r
      join private.sale_return_lines l on l.return_id = r.id
      join public.medicines m on m.id = l.medicine_id
      where r.pharmacy_id = p_pharmacy_id and r.created_at >= v_start and r.created_at < v_end
        and (v_seller is null or r.seller_id = v_seller)
        and (v_like is null or m.name ilike v_like escape '\')
      group by r.sale_key
    ),
    keys as (
      select coalesce(a.k, b.k) as k, coalesce(a.at, b.at) as at
      from sold a full join back b on b.k = a.k
    ),
    page as (select * from keys order by at desc, k limit p_limit offset p_offset),
    lines as (
      select coalesce(s.cart_id, s.id) as k, s.*, m.name, m.form,
             (select coalesce(sum(x.quantity), 0) from private.sale_return_lines x where x.sale_id = s.id) as returned
      from private.sales s
      join public.medicines m on m.id = s.medicine_id
      where s.pharmacy_id = p_pharmacy_id
        and (s.cart_id in (select page.k from page) or (s.cart_id is null and s.id in (select page.k from page)))
    ),
    tickets as (
      select p.k, p.at,
        jsonb_build_object(
          'id', p.k, 'sold_at', max(l.sold_at), 'at', p.at,
          'seller_id', (array_agg(l.sold_by))[1],
          'seller', max(coalesce(nullif(pr.full_name, ''), pr.email)),
          'source', max(l.source),
          'total', coalesce(sum(l.amount), 0),
          'discount', coalesce(sum(l.discount), 0),
          'cash_received', max(t.cash_received),
          'can_change_payment', private.payment_change_refusal(p.k) is null and private.pharmacy_has_paid_access(p_pharmacy_id),
          'day_closed', exists (select 1 from private.ticket_closes(p.k)),
          'returned', case when sum(l.returned) = 0 then null when sum(l.returned) >= sum(l.quantity) then 'full' else 'partial' end,
          'can_return', sum(l.returned) < sum(l.quantity) and private.return_refusal(p_pharmacy_id, p.k) is null
                        and private.pharmacy_has_paid_access(p_pharmacy_id),
          'return_needs_confirm', private.sale_day_closed(p_pharmacy_id, p.k),
          'returns', coalesce((select jsonb_agg(jsonb_build_object(
                        'id', r.id, 'at', r.created_at, 'kind', r.kind, 'reason', r.reason, 'total', r.total,
                        'by', coalesce(nullif(rp.full_name, ''), rp.email),
                        'in_period', r.created_at >= v_start and r.created_at < v_end,
                        'lines', (select jsonb_agg(jsonb_build_object('sale_id', x.sale_id, 'name', m.name, 'form', m.form,
                                          'quantity', x.quantity, 'amount', x.amount,
                                          'cost', case when v_profit then x.cost end,
                                          'profit', case when v_profit and x.cost is not null then x.cost - x.amount end)
                                          order by m.name, x.sale_id)
                                  from private.sale_return_lines x join public.medicines m on m.id = x.medicine_id
                                  where x.return_id = r.id),
                        'refunds', (select coalesce(jsonb_agg(jsonb_build_object('method', f.method, 'amount', f.amount,
                                             'customer', (select c.name from private.customers c where c.id = f.customer_id))
                                             order by f.id), '[]'::jsonb)
                                    from private.sale_return_refunds f where f.return_id = r.id)
                      ) order by r.created_at)
                      from private.sale_returns r left join public.profiles rp on rp.id = r.created_by
                      where r.sale_key = p.k and r.pharmacy_id = p_pharmacy_id), '[]'::jsonb),
          'payment_changes', coalesce((select jsonb_agg(jsonb_build_object(
                                   'at', h.changed_at, 'by', coalesce(nullif(hp.full_name, ''), hp.email),
                                   'old', h.old_payments, 'new', h.new_payments, 'closed_day', h.closed_day) order by h.id desc)
                                 from private.payment_changes h
                                 left join public.profiles hp on hp.id = h.changed_by
                                 where h.ticket_id = p.k), '[]'::jsonb),
          'lines', jsonb_agg(jsonb_build_object(
             'sale_id', l.id, 'medicine_id', l.medicine_id, 'name', l.name, 'form', l.form, 'quantity', l.quantity,
             'returned_quantity', l.returned,
             'list_price', l.list_price, 'unit_price', l.unit_price, 'amount', l.amount, 'discount', l.discount,
             'price_by', coalesce(nullif(e.full_name, ''), e.email), 'expires_on', l.expires_on,
             'unit_cost', case when v_profit then l.unit_cost end,
             'cost', case when v_profit and l.unit_cost is not null then round(l.quantity * l.unit_cost, 2) end,
             'profit', case when v_profit and l.unit_cost is not null and l.unit_price is not null
                            then round(l.amount - l.quantity * l.unit_cost, 2) end
           ) order by l.name, l.id),
          'payments', coalesce((select jsonb_agg(jsonb_build_object('method', y.method, 'amount', y.amount, 'reference', y.reference,
                                        'customer_id', y.customer_id,
                                        'customer', (select c.name from private.customers c where c.id = y.customer_id))
                                                 order by y.id)
                                from private.sale_payments y where y.ticket_id = p.k), '[]'::jsonb)
        ) as ticket
      from page p
      join lines l on l.k = p.k
      left join private.sale_tickets t on t.id = p.k
      left join public.profiles pr on pr.id = l.sold_by
      left join public.profiles e on e.id = l.price_by
      group by p.k, p.at
    )
    select jsonb_build_object(
      'total_count', (select count(*) from keys),
      'tickets', coalesce((select jsonb_agg(x.ticket order by x.at desc, x.k) from tickets x), '[]'::jsonb)));
end;
$$;

-- Totals of the log: what was sold in the period less what was given back in it, on their own lines.
create or replace function public.sales_log_totals(
  p_pharmacy_id uuid, p_from date, p_to date, p_seller uuid default null, p_query text default null,
  p_ids uuid[] default null
)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_tz constant text := private.stats_time_zone();
  v_profit boolean;
  v_seller uuid := p_seller;
  v_like text;
  v_start timestamptz;
  v_end timestamptz;
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_member(p_pharmacy_id);
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from >= private.stats_max_days() then
    raise exception 'invalid_period';
  end if;
  v_profit := private.can_see_profit(p_pharmacy_id);
  if not v_profit then
    v_seller := (select auth.uid());
  end if;
  v_like := case when nullif(btrim(coalesce(p_query, '')), '') is null then null
                 else '%' || replace(replace(replace(btrim(p_query), '\', '\\'), '%', '\%'), '_', '\_') || '%' end;
  v_start := p_from::timestamp at time zone v_tz;
  v_end := (p_to + 1)::timestamp at time zone v_tz;
  return (
    with keys as (
      select coalesce(s.cart_id, s.id) as k, max(s.sold_at) as at
      from private.sales s
      join public.medicines m on m.id = s.medicine_id
      where s.pharmacy_id = p_pharmacy_id and s.sold_at >= v_start and s.sold_at < v_end
        and (v_seller is null or s.sold_by = v_seller)
        and (v_like is null or m.name ilike v_like escape '\')
        and (p_ids is null or coalesce(s.cart_id, s.id) = any (p_ids))
      group by coalesce(s.cart_id, s.id)
    ),
    -- The returns of the period, chosen the same way.
    back as (
      select r.id, (r.created_at at time zone v_tz)::date as day,
             sum(l.quantity) as boxes, sum(l.amount) as amount, sum(l.discount) as discount,
             sum(l.amount - l.cost) filter (where l.cost is not null) as profit
      from private.sale_returns r
      join private.sale_return_lines l on l.return_id = r.id
      join public.medicines m on m.id = l.medicine_id
      where r.pharmacy_id = p_pharmacy_id and r.created_at >= v_start and r.created_at < v_end
        and (v_seller is null or r.seller_id = v_seller)
        and (p_ids is null or r.sale_key = any (p_ids))
        and (v_like is null or exists (
              select 1 from private.sales s join public.medicines x on x.id = s.medicine_id
              where s.pharmacy_id = p_pharmacy_id and (s.cart_id = r.sale_key or (s.cart_id is null and s.id = r.sale_key))
                and x.name ilike v_like escape '\'))
      group by r.id, r.created_at
    ),
    tickets as (
      select k.k, (k.at at time zone v_tz)::date as day,
             max(s.source) as source,
             coalesce(sum(s.amount), 0) as total,
             coalesce(sum(s.discount), 0) as discount,
             coalesce(sum(s.amount) filter (where s.cart_id is null), 0) as unrecorded,
             sum(round(s.amount - s.quantity * s.unit_cost, 2))
               filter (where s.unit_cost is not null and s.unit_price is not null) as profit
      from keys k
      join private.sales s on s.pharmacy_id = p_pharmacy_id
        and (s.cart_id = k.k or (s.cart_id is null and s.id = k.k))
      group by k.k, k.at
    ),
    methods as (
      select u.method, sum(u.amount) as amount
      from (
        select p.method, p.amount from tickets t join private.sale_payments p on p.ticket_id = t.k
        union all
        select f.method, -f.amount from back b join private.sale_return_refunds f on f.return_id = b.id
      ) u
      group by u.method
    ),
    days as (
      select u.day, sum(u.operations)::integer as operations, sum(u.total) as total, sum(u.returns) as returns
      from (
        select t.day, 1 as operations, t.total, 0::numeric as returns from tickets t
        union all
        select b.day, 0, -b.amount, b.amount from back b
      ) u
      group by u.day
    ),
    -- The lines of those sales that carry the searched name: what was sold of it alone.
    matched as (
      select count(distinct s.medicine_id) as medicines,
             coalesce(sum(s.quantity), 0) as boxes,
             coalesce(sum(s.amount), 0) as amount,
             sum(round(s.amount - s.quantity * s.unit_cost, 2))
               filter (where s.unit_cost is not null and s.unit_price is not null) as profit
      from keys k
      join private.sales s on s.pharmacy_id = p_pharmacy_id
        and (s.cart_id = k.k or (s.cart_id is null and s.id = k.k))
      join public.medicines m on m.id = s.medicine_id
      where m.name ilike v_like escape '\'
    ),
    matched_back as (
      select coalesce(sum(l.quantity), 0) as boxes, coalesce(sum(l.amount), 0) as amount,
             sum(l.amount - l.cost) filter (where l.cost is not null) as profit
      from back b join private.sale_return_lines l on l.return_id = b.id
      join public.medicines m on m.id = l.medicine_id
      where m.name ilike v_like escape '\'
    ),
    gone as (
      select count(*) as n, coalesce(sum(b.amount), 0) as amount, coalesce(sum(b.discount), 0) as discount,
             sum(b.profit) as profit
      from back b
    )
    select jsonb_build_object(
      'operations', count(t.k),
      'sales', count(t.k) filter (where t.source <> 'reservation'),
      'reservations', count(t.k) filter (where t.source = 'reservation'),
      'total', coalesce(sum(t.total), 0) - (select g.amount from gone g),
      'returns', (select jsonb_build_object('count', g.n, 'amount', g.amount) from gone g),
      'discounts', coalesce(sum(t.discount), 0) - (select g.discount from gone g),
      'unrecorded', coalesce(sum(t.unrecorded), 0),
      -- unknown (null) when neither a sale nor a return of the period has a purchase price
      'profit', case when v_profit and (sum(t.profit) is not null or (select g.profit from gone g) is not null)
                     then coalesce(sum(t.profit), 0) - coalesce((select g.profit from gone g), 0) end,
      -- null without a medicine name.
      'matched', case when v_like is not null then (
        select jsonb_build_object('medicines', x.medicines, 'boxes', x.boxes - y.boxes, 'amount', x.amount - y.amount,
                                  'profit', case when v_profit and (x.profit is not null or y.profit is not null)
                                                 then coalesce(x.profit, 0) - coalesce(y.profit, 0) end)
        from matched x, matched_back y) end,
      'methods', coalesce((select jsonb_agg(jsonb_build_object('method', m.method, 'amount', m.amount) order by m.method)
                           from methods m), '[]'::jsonb),
      'days', coalesce((select jsonb_agg(jsonb_build_object('day', d.day, 'operations', d.operations, 'total', d.total,
                                                            'returns', d.returns) order by d.day desc) from days d), '[]'::jsonb))
    from tickets t);
end;
$$;

do $patch$
declare
  v_def text := pg_get_functiondef('public.payment_summary(uuid,date,date,text)'::regprocedure);
  v_new text;
begin
  -- what was given back, on the day of the return, with its own line
  v_new := replace(v_def, 'and (v_seller is null or x.sold_by = v_seller)
    ),',
    'and (v_seller is null or x.sold_by = v_seller)
      union all
      select null::uuid, r.sale_key, -l.amount, -l.discount, date_trunc(p_by, r.created_at at time zone v_tz)::date
      from private.sale_returns r join private.sale_return_lines l on l.return_id = r.id
      where r.pharmacy_id = p_pharmacy_id and r.created_at >= v_start and r.created_at < v_end
        and (v_seller is null or r.seller_id = v_seller)
    ),');
  v_new := replace(v_new, 'and (v_seller is null or t.sold_by = v_seller)
    ),',
    'and (v_seller is null or t.sold_by = v_seller)
      union all
      select date_trunc(p_by, r.created_at at time zone v_tz)::date, f.method, -f.amount
      from private.sale_returns r join private.sale_return_refunds f on f.return_id = r.id
      where r.pharmacy_id = p_pharmacy_id and r.created_at >= v_start and r.created_at < v_end
        and (v_seller is null or r.seller_id = v_seller)
    ),');
  v_new := replace(v_new, 'count(distinct s.k) as operations', 'count(distinct s.k) as operations,
             coalesce(-sum(s.amount) filter (where s.k is null), 0) as returns');
  v_new := replace(v_new, 'coalesce(sum(s.discount) filter (where s.discount > 0), 0) as discounts',
    'coalesce(sum(s.discount), 0) as discounts');
  v_new := replace(v_new, '''unrecorded'', coalesce((select sum(unrecorded) from per), 0),',
    '''unrecorded'', coalesce((select sum(unrecorded) from per), 0),
      ''returns'', coalesce((select sum(returns) from per), 0),');
  v_new := replace(v_new, '''total'', per.total, ''discounts'', per.discounts,',
    '''total'', per.total, ''discounts'', per.discounts, ''returns'', per.returns,');
  if position('as returns' in v_new) = 0 or position('sale_return_refunds' in v_new) = 0 or position('sale_return_lines' in v_new) = 0
     or position('per.returns' in v_new) = 0 then
    raise exception 'patch 067: payment_summary';
  end if;
  execute v_new;
end;
$patch$;

-- The pharmacy's history of reservations and the citizen's page say « returned ».
create or replace view public.reservation_details
with (security_invoker = true) as
select
  r.id, r.code, r.status,
  case when r.status in ('pending', 'accepted') and r.expires_at <= now() then 'expired' else r.status end as effective_status,
  r.pharmacy_id, p.name as pharmacy_name, p.phone as pharmacy_phone, p.quartier as pharmacy_quartier,
  p.lat as pharmacy_lat, p.lng as pharmacy_lng, p.maps_url as pharmacy_maps_url,
  r.medicine_id, m.name as medicine_name, m.dci as medicine_dci, m.form as medicine_form,
  r.quantity, r.customer_name, r.customer_phone, r.note, r.reject_reason,
  r.created_at, r.accepted_at, r.expires_at, r.rejected_at, r.cancelled_at, r.collected_at, r.updated_at,
  r.user_id,
  m.holder as medicine_holder,
  r.returned_at
from public.reservations r
join public.pharmacies p on p.id = r.pharmacy_id
join public.medicines m on m.id = r.medicine_id;

-- -----------------------------------------------------------------------------
-- 8. Cancelling a purchase invoice approved by mistake
-- -----------------------------------------------------------------------------
do $patch$
declare
  v_def text := pg_get_functiondef('public.approve_purchase(uuid,uuid,integer,text)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, 'begin
      perform private.receive_batch(',
    'insert into private.purchase_price_changes (invoice_id, medicine_id, in_stock, prev_sale, prev_cost)
    values (v_inv.id, v_medicine,
      exists (select 1 from public.inventory i where i.pharmacy_id = p_pharmacy_id and i.medicine_id = v_medicine),
      (select i.sale_price from public.inventory i where i.pharmacy_id = p_pharmacy_id and i.medicine_id = v_medicine),
      (select c.unit_cost from private.inventory_costs c where c.pharmacy_id = p_pharmacy_id and c.medicine_id = v_medicine))
    on conflict (invoice_id, medicine_id) do nothing;
    begin
      perform private.receive_batch(');
  v_new := replace(v_new, 'update private.purchase_lines set medicine_id = v_medicine, net_total = v_net',
    'update private.purchase_price_changes c set
      new_sale = (select i.sale_price from public.inventory i where i.pharmacy_id = p_pharmacy_id and i.medicine_id = v_medicine),
      new_cost = (select x.unit_cost from private.inventory_costs x where x.pharmacy_id = p_pharmacy_id and x.medicine_id = v_medicine)
    where c.invoice_id = v_inv.id and c.medicine_id = v_medicine;
    update private.purchase_lines set medicine_id = v_medicine, net_total = v_net');
  if position('purchase_price_changes (invoice_id' in v_new) = 0 or position('purchase_price_changes c set' in v_new) = 0 then
    raise exception 'patch 067: approve_purchase';
  end if;
  execute v_new;

  v_def := pg_get_functiondef('public.get_purchase(uuid,uuid)'::regprocedure);
  v_new := replace(v_def, '''sees_costs'', v_costs,',
    '''sees_costs'', v_costs, ''cancelled_at'', v_inv.cancelled_at, ''cancel_reason'', v_inv.cancel_reason,
    ''cancelled_by'', (select coalesce(nullif(full_name, ''''), email) from public.profiles where id = v_inv.cancelled_by),');
  v_new := replace(v_new, '''reference'', p.reference,', '''reference'', p.reference, ''voided'', p.voided_at is not null,');
  if position('cancel_reason' in v_new) = 0 or position('p.voided_at' in v_new) = 0 then
    raise exception 'patch 067: get_purchase';
  end if;
  execute v_new;

  v_def := pg_get_functiondef('public.list_purchases(uuid,uuid,text,integer,integer)'::regprocedure);
  v_new := replace(v_def, 'p_status not in (''draft'', ''approved'')', 'p_status not in (''draft'', ''approved'', ''cancelled'')');
  if v_new = v_def then raise exception 'patch 067: list_purchases'; end if;
  execute v_new;
end;
$patch$;

-- Owner / co-owner, with a reason. All or nothing. The invoice stays, marked cancelled, and its number is not reused.
-- Errors: not_owner, viewer_read_only, invoice_not_found, not_approved, already_cancelled, reason_required,
--   has_returns, boxes_sold (detail = [{name, boxes, missing}]).
create function public.cancel_purchase(p_pharmacy_id uuid, p_invoice_id uuid, p_reason text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_reason text := btrim(coalesce(p_reason, ''));
  v_inv private.purchase_invoices;
  v_missing jsonb;
  v_group record;
  v_batch record;
  v_price record;
  v_boxes integer := 0;
  v_cash numeric;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if char_length(v_reason) not between 3 and 300 then
    raise exception 'reason_required';
  end if;
  lock table private.cash_closes in share row exclusive mode;
  select * into v_inv from private.purchase_invoices where id = p_invoice_id and pharmacy_id = p_pharmacy_id;
  if not found then
    raise exception 'invoice_not_found';
  end if;
  -- As a payment or a return to this supplier: one at a time.
  perform pg_advisory_xact_lock(hashtext('supplier:' || v_inv.supplier_id::text));
  select * into v_inv from private.purchase_invoices where id = p_invoice_id for update;
  if v_inv.status = 'cancelled' then
    raise exception 'already_cancelled';
  end if;
  if v_inv.status <> 'approved' then
    raise exception 'not_approved';
  end if;
  if exists (select 1 from private.purchase_returns r where r.invoice_id = v_inv.id) then
    raise exception 'has_returns';
  end if;
  -- Nothing may sell while the boxes are counted.
  perform 1 from public.inventory i
  where i.pharmacy_id = p_pharmacy_id and i.medicine_id in (select l.medicine_id from private.purchase_lines l where l.invoice_id = v_inv.id)
  order by i.medicine_id for update;

  -- What each batch of the invoice still holds (the boxes without a date: what the item has beyond its batches).
  with grouped as (
    select l.medicine_id, l.expires_on, case when l.expires_on is null then '' else coalesce(l.batch_no, '') end as batch_no,
           sum(l.quantity)::integer as quantity
    from private.purchase_lines l where l.invoice_id = v_inv.id
    group by 1, 2, 3
  ),
  have as (
    select g.*, case when g.expires_on is null then
             coalesce((select i.quantity from public.inventory i where i.pharmacy_id = p_pharmacy_id and i.medicine_id = g.medicine_id), 0)
             - coalesce((select sum(b.quantity) from private.stock_batches b
                         where b.pharmacy_id = p_pharmacy_id and b.medicine_id = g.medicine_id), 0)
           else coalesce((select b.quantity from private.stock_batches b
                          where b.pharmacy_id = p_pharmacy_id and b.medicine_id = g.medicine_id and b.expires_on = g.expires_on
                            and coalesce(b.batch_no, '') = g.batch_no), 0) end as have
    from grouped g
  )
  select jsonb_agg(jsonb_build_object('name', m.name, 'boxes', h.quantity, 'missing', h.quantity - greatest(0, h.have)) order by m.name)
  into v_missing
  from have h join public.medicines m on m.id = h.medicine_id where h.have < h.quantity;
  if v_missing is not null then
    raise exception 'boxes_sold' using detail = v_missing::text;
  end if;

  for v_group in
    select l.medicine_id, l.expires_on, case when l.expires_on is null then '' else coalesce(l.batch_no, '') end as batch_no,
           sum(l.quantity)::integer as quantity, sum(l.net_total) as net
    from private.purchase_lines l where l.invoice_id = v_inv.id
    group by 1, 2, 3
    order by 1, 2 nulls last, 3
  loop
    if v_group.expires_on is not null then
      select b.id, b.quantity, b.unit_cost into v_batch from private.stock_batches b
      where b.pharmacy_id = p_pharmacy_id and b.medicine_id = v_group.medicine_id and b.expires_on = v_group.expires_on
        and coalesce(b.batch_no, '') = v_group.batch_no
      for update;
      if v_batch.quantity = v_group.quantity then
        delete from private.stock_batches where id = v_batch.id;
      else
        -- A batch shared with another reception gets back the price of the boxes that stay.
        update private.stock_batches set quantity = quantity - v_group.quantity,
          unit_cost = case when unit_cost is null or coalesce(v_group.net, 0) = 0 then unit_cost
                           else nullif(greatest(0, round((v_batch.quantity * v_batch.unit_cost - v_group.net)
                                                  / (v_batch.quantity - v_group.quantity), 2)), 0) end
        where id = v_batch.id;
      end if;
    end if;
    update public.inventory set quantity = quantity - v_group.quantity
    where pharmacy_id = p_pharmacy_id and medicine_id = v_group.medicine_id;
    v_boxes := v_boxes + v_group.quantity;
  end loop;

  -- The prices the approval replaced, unless changed again since.
  for v_price in select * from private.purchase_price_changes c where c.invoice_id = v_inv.id loop
    if v_price.in_stock and v_price.new_sale is distinct from v_price.prev_sale then
      update public.inventory set sale_price = v_price.prev_sale
      where pharmacy_id = p_pharmacy_id and medicine_id = v_price.medicine_id and sale_price is not distinct from v_price.new_sale;
    end if;
    if v_price.new_cost is distinct from v_price.prev_cost then
      if v_price.prev_cost is null then
        delete from private.inventory_costs
        where pharmacy_id = p_pharmacy_id and medicine_id = v_price.medicine_id and unit_cost = v_price.new_cost;
      else
        update private.inventory_costs set unit_cost = v_price.prev_cost, updated_at = now()
        where pharmacy_id = p_pharmacy_id and medicine_id = v_price.medicine_id and unit_cost is not distinct from v_price.new_cost;
      end if;
    end if;
  end loop;

  -- The payment the approval wrote (a cash invoice) is void; one typed by hand afterwards stays.
  select coalesce(sum(p.amount) filter (where p.method = 'cash'), 0) into v_cash
  from private.supplier_payments p where p.invoice_id = v_inv.id and p.group_key = v_inv.id and p.voided_at is null;
  update private.supplier_payments set voided_at = now(), voided_by = v_uid
  where invoice_id = v_inv.id and group_key = v_inv.id and voided_at is null;
  if v_cash > 0 then
    perform private.move_closes(p_pharmacy_id, private.today_nkc(), v_uid, 'cash', v_cash);
  end if;

  -- A GTI line linked to this invoice stands on its own again.
  update private.gti_invoices set purchase_invoice_id = null, updated_at = now() where purchase_invoice_id = v_inv.id;

  update private.purchase_invoices
  set status = 'cancelled', cancelled_at = now(), cancelled_by = v_uid, cancel_reason = v_reason, version = version + 1,
      updated_at = now()
  where id = v_inv.id;
  return jsonb_build_object('boxes', v_boxes, 'cash_back', v_cash);
end;
$$;

-- -----------------------------------------------------------------------------
-- 9. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.day_is_closed(uuid, date, uuid), private.sale_day_closed(uuid, uuid),
  private.return_refusal(uuid, uuid), private.move_closes(uuid, date, uuid, text, numeric),
  private.restore_stock(uuid, uuid, timestamptz, integer, integer), private.returns_summary(uuid, date, date)
  from public, anon, authenticated;
revoke all on function public.set_return_settings(uuid, boolean, integer),
  public.return_sale(uuid, uuid, uuid, jsonb, text, text, boolean), public.cancel_purchase(uuid, uuid, text)
  from public, anon;
grant execute on function public.set_return_settings(uuid, boolean, integer),
  public.return_sale(uuid, uuid, uuid, jsonb, text, text, boolean), public.cancel_purchase(uuid, uuid, text)
  to authenticated;

notify pgrst, 'reload schema';
