-- =============================================================================
-- Dawaï — 050_cart_payments_cash
--   1. A sale of several medicines at once (« ticket »): one line per medicine in private.sales, with the registered
--      price, the price agreed, the discount and who changed it. Revenue, profit and statistics use the price paid.
--   2. Payment methods (a list that can grow), the pharmacy's merchant codes, mixed payments, cash and change.
--   3. What a worker may do with prices (nothing by default), set by the owner / co-owner.
--   4. Log by ticket, totals per method (day / month), the daily cash closing.
--   5. Undo of the last stock import, during 24 hours.
-- A sale written without a ticket (collected reservation, the older app's sell_medicine) gets one, paid in cash.
-- Run once, as a whole, after 049. Then supabase/tests/050_cart_payments_cash_test.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Tables
-- -----------------------------------------------------------------------------
-- A new method later = one insert here (the app shows the names of this table).
create table private.payment_methods (
  code text primary key check (code ~ '^[a-z][a-z0-9_]{1,30}$'),
  name_ar text not null,
  name_fr text not null,
  name_en text not null,
  sort integer not null default 100,
  active boolean not null default true
);
alter table private.payment_methods enable row level security;
revoke all on private.payment_methods from public, anon, authenticated;
insert into private.payment_methods (code, name_ar, name_fr, name_en, sort) values
  ('cash', 'كاش', 'Espèces', 'Cash', 1),
  ('bankily', 'بنكيلي', 'Bankily', 'Bankily', 2),
  ('masrvi', 'مصرفي', 'Masrvi', 'Masrvi', 3),
  ('sedad', 'السداد', 'Sedad', 'Sedad', 4),
  ('bimbank', 'بيم بانك', 'BimBank', 'BimBank', 5);

create table private.sale_settings (
  pharmacy_id uuid primary key references public.pharmacies (id) on delete cascade,
  worker_can_edit_price boolean not null default false,
  worker_max_discount numeric(5, 2) not null default 0 check (worker_max_discount between 0 and 100),
  updated_at timestamptz not null default now(),
  updated_by uuid references public.profiles (id) on delete set null
);
alter table private.sale_settings enable row level security;
revoke all on private.sale_settings from public, anon, authenticated;
create index sale_settings_updated_by_idx on private.sale_settings (updated_by) where updated_by is not null;

create table private.pharmacy_payment_methods (
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  method text not null references private.payment_methods (code),
  enabled boolean not null default false,
  merchant_code text check (merchant_code is null or char_length(merchant_code) between 1 and 40),
  primary key (pharmacy_id, method)
);
alter table private.pharmacy_payment_methods enable row level security;
revoke all on private.pharmacy_payment_methods from public, anon, authenticated;

create table private.sale_tickets (
  id uuid primary key default gen_random_uuid(),   -- chosen by the phone: a ticket sent twice is recorded once
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  sold_by uuid references public.profiles (id) on delete set null,
  sold_at timestamptz not null default now(),
  list_total numeric(14, 2) not null check (list_total >= 0),
  total numeric(14, 2) not null check (total >= 0),
  discount numeric(14, 2) generated always as (list_total - total) stored,
  cash_received numeric(14, 2) check (cash_received is null or cash_received >= 0),
  source text not null default 'sale' check (source in ('sale', 'reservation'))
);
alter table private.sale_tickets enable row level security;
revoke all on private.sale_tickets from public, anon, authenticated;
create index sale_tickets_pharmacy_time_idx on private.sale_tickets (pharmacy_id, sold_at);
create index sale_tickets_sold_by_idx on private.sale_tickets (sold_by) where sold_by is not null;

create table private.sale_payments (
  id bigint generated always as identity primary key,
  ticket_id uuid not null references private.sale_tickets (id) on delete cascade,
  method text not null references private.payment_methods (code),
  amount numeric(14, 2) not null check (amount > 0),
  reference text check (reference is null or char_length(reference) between 1 and 60)
);
alter table private.sale_payments enable row level security;
revoke all on private.sale_payments from public, anon, authenticated;
create index sale_payments_ticket_idx on private.sale_payments (ticket_id);

-- seller_id null = the whole pharmacy (closed by a manager); a worker closes his own sales only.
create table private.cash_closes (
  id uuid primary key,
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  day date not null,
  seller_id uuid references public.profiles (id) on delete set null,
  closed_by uuid references public.profiles (id) on delete set null,
  closed_at timestamptz not null default now(),
  own_only boolean not null,
  note text check (note is null or char_length(note) <= 300)
);
alter table private.cash_closes enable row level security;
revoke all on private.cash_closes from public, anon, authenticated;
create index cash_closes_pharmacy_day_idx on private.cash_closes (pharmacy_id, day, closed_at);
create index cash_closes_closed_by_idx on private.cash_closes (closed_by) where closed_by is not null;
create index cash_closes_seller_idx on private.cash_closes (seller_id) where seller_id is not null;

create table private.cash_close_lines (
  close_id uuid not null references private.cash_closes (id) on delete cascade,
  method text not null references private.payment_methods (code),
  expected numeric(14, 2) not null,
  counted numeric(14, 2) not null check (counted >= 0),
  difference numeric(14, 2) generated always as (counted - expected) stored,
  primary key (close_id, method)
);
alter table private.cash_close_lines enable row level security;
revoke all on private.cash_close_lines from public, anon, authenticated;

-- The lines of a sale: unit_price stays the price agreed per box; cart_discount is this line's share of a discount
-- on the whole ticket; amount (what was paid) is what every statistic reads.
alter table private.sales
  add column cart_id uuid,
  add column list_price numeric(12, 2),
  add column cart_discount numeric(14, 2) not null default 0 check (cart_discount >= 0),
  add column price_by uuid references public.profiles (id) on delete set null;
alter table private.sales alter column amount set expression as (quantity * unit_price - cart_discount);
alter table private.sales
  add column discount numeric(14, 2) generated always as
    (coalesce(quantity * list_price - (quantity * unit_price - cart_discount), 0)) stored;
create index sales_cart_idx on private.sales (cart_id) where cart_id is not null;
create index sales_price_by_idx on private.sales (price_by) where price_by is not null;

-- A sale written without a ticket (collected reservation, sell_medicine): its own ticket, paid in cash.
create function private.sales_fill_ticket()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_total numeric;
begin
  if new.cart_id is null and new.unit_price is not null
     and coalesce(current_setting('dawai.moving_sales', true), '') <> '1' then
    v_total := new.quantity * new.unit_price - coalesce(new.cart_discount, 0);
    new.list_price := coalesce(new.list_price, new.unit_price);
    insert into private.sale_tickets (pharmacy_id, sold_by, sold_at, list_total, total, source)
    values (new.pharmacy_id, new.sold_by, new.sold_at, new.quantity * new.list_price, v_total, new.source)
    returning id into new.cart_id;
    if v_total > 0 then
      insert into private.sale_payments (ticket_id, method, amount) values (new.cart_id, 'cash', v_total);
    end if;
  end if;
  return new;
end;
$$;
revoke all on function private.sales_fill_ticket() from public, anon, authenticated;
create trigger sales_fill_ticket before insert on private.sales for each row execute function private.sales_fill_ticket();

-- 029's creation of a late month copied only the columns of 029 (purchase price and expiry were lost): all of them now.
do $patch$
declare
  v_def text := pg_get_functiondef('private.create_sales_partition(date)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def,
    'returning id, pharmacy_id, medicine_id, quantity, unit_price, sold_by, source, reservation_id, sold_at',
    'returning id, pharmacy_id, medicine_id, quantity, unit_price, sold_by, source, reservation_id, sold_at,
                unit_cost, expires_on, cart_id, list_price, cart_discount, price_by');
  v_new := replace(v_new,
    'insert into private.sales (id, pharmacy_id, medicine_id, quantity, unit_price, sold_by, source, reservation_id, sold_at)
    select * from moved;',
    'insert into private.sales (id, pharmacy_id, medicine_id, quantity, unit_price, sold_by, source, reservation_id, sold_at,
                               unit_cost, expires_on, cart_id, list_price, cart_discount, price_by)
    select * from moved;');
  v_new := replace(v_new, 'alter table private.sales detach partition private.sales_default;',
    'perform set_config(''dawai.moving_sales'', ''1'', true);
    alter table private.sales detach partition private.sales_default;');
  if v_new = v_def or position('price_by' in v_new) = 0 or position('dawai.moving_sales' in v_new) = 0 then
    raise exception 'patch 050: create_sales_partition not changed';
  end if;
  execute v_new;
end;
$patch$;

-- -----------------------------------------------------------------------------
-- 2. Settings
-- -----------------------------------------------------------------------------
-- What the signed-in member may do with a price.
create function private.price_rights(p_pharmacy_id uuid)
returns table (can_edit boolean, max_discount numeric)
language sql stable security definer set search_path = ''
as $$
  select case when private.is_owner(p_pharmacy_id) then true else coalesce(s.worker_can_edit_price, false) end,
         case when private.is_owner(p_pharmacy_id) then 100::numeric
              when s.worker_can_edit_price then s.worker_max_discount else 0::numeric end
  from (select 1) one
  left join private.sale_settings s on s.pharmacy_id = p_pharmacy_id;
$$;

create function public.get_sale_settings(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  return (
    select jsonb_build_object(
      'can_edit_price', r.can_edit,
      'max_discount', r.max_discount,
      'worker_can_edit_price', coalesce(s.worker_can_edit_price, false),
      'worker_max_discount', coalesce(s.worker_max_discount, 0),
      'methods', (select jsonb_agg(jsonb_build_object(
                    'code', m.code, 'name_ar', m.name_ar, 'name_fr', m.name_fr, 'name_en', m.name_en,
                    'enabled', m.code = 'cash' or coalesce(pm.enabled, false),
                    'merchant_code', pm.merchant_code) order by m.sort, m.code)
                  from private.payment_methods m
                  left join private.pharmacy_payment_methods pm on pm.pharmacy_id = p_pharmacy_id and pm.method = m.code
                  where m.active))
    from private.price_rights(p_pharmacy_id) r
    left join private.sale_settings s on s.pharmacy_id = p_pharmacy_id);
end;
$$;

-- p_methods: [{code, enabled, merchant_code}] (cash is always accepted). Owner / co-owner.
create function public.set_sale_settings(p_pharmacy_id uuid, p_worker_can_edit boolean, p_worker_max numeric, p_methods jsonb)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_item jsonb;
  v_code text;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_worker_can_edit is null or p_worker_max is null or p_worker_max < 0 or p_worker_max > 100 then
    raise exception 'invalid_discount';
  end if;
  insert into private.sale_settings (pharmacy_id, worker_can_edit_price, worker_max_discount, updated_by)
  values (p_pharmacy_id, p_worker_can_edit, round(p_worker_max, 2), (select auth.uid()))
  on conflict (pharmacy_id) do update
    set worker_can_edit_price = excluded.worker_can_edit_price, worker_max_discount = excluded.worker_max_discount,
        updated_at = now(), updated_by = excluded.updated_by;
  if p_methods is not null then
    if jsonb_typeof(p_methods) <> 'array' or jsonb_array_length(p_methods) > 50 then
      raise exception 'invalid_payment';
    end if;
    for v_item in select e.value from jsonb_array_elements(p_methods) as e loop
      v_code := nullif(btrim(coalesce(v_item ->> 'merchant_code', '')), '');
      if not exists (select 1 from private.payment_methods m where m.code = v_item ->> 'code' and m.active)
         or char_length(coalesce(v_code, '')) > 40 then
        raise exception 'invalid_payment';
      end if;
      insert into private.pharmacy_payment_methods (pharmacy_id, method, enabled, merchant_code)
      values (p_pharmacy_id, v_item ->> 'code', coalesce((v_item ->> 'enabled')::boolean, false), v_code)
      on conflict (pharmacy_id, method) do update set enabled = excluded.enabled, merchant_code = excluded.merchant_code;
    end loop;
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. The sale of a cart
-- -----------------------------------------------------------------------------
-- p_items: [{medicine_id, quantity, unit_price?}] — unit_price only when it differs from the registered price, or
--   when the medicine has none (it then becomes the pharmacy's price).
-- p_discount: MRU off the whole ticket. p_payments: [{method, amount, reference?}], their sum = the total.
-- p_key: the ticket's id, chosen by the phone. p_sold_at: a sale made without a connection (7 days at most).
-- Errors: invalid_cart, invalid_quantity, not_in_stock_list, insufficient_stock (detail = medicine id), price_required,
--   invalid_price, price_not_allowed, discount_too_high, invalid_discount, method_not_enabled, invalid_payment,
--   payment_mismatch, invalid_cash, cart_conflict, viewer_read_only, subscription_inactive, not_member.
create function private.sell_cart(
  p_pharmacy_id uuid, p_key uuid, p_items jsonb, p_discount numeric, p_payments jsonb, p_cash_received numeric,
  p_sold_at timestamptz
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_ticket private.sale_tickets;
  v_item record;
  v_left integer;
  v_list numeric;
  v_cost numeric;
  v_unit numeric;
  v_can_edit boolean;
  v_max numeric;
  v_manager boolean;
  v_lines jsonb := '[]';
  v_stock jsonb := '[]';
  v_subtotal numeric := 0;
  v_list_total numeric := 0;
  v_discount numeric := coalesce(p_discount, 0);
  v_total numeric;
  v_at timestamptz := now();
  v_pay jsonb;
  v_amount numeric;
  v_paid numeric := 0;
  v_cash numeric := 0;
  v_methods text[] := '{}';
  v_cum numeric := 0;
  v_given numeric := 0;
  v_share numeric;
  v_line record;
  v_expiry date;
begin
  perform private.assert_can_write(p_pharmacy_id);
  if p_key is null or p_items is null or jsonb_typeof(p_items) <> 'array'
     or jsonb_array_length(p_items) not between 1 and 50 then
    raise exception 'invalid_cart';
  end if;
  -- Sent twice (lost answer, two tabs): the first answer again.
  perform pg_advisory_xact_lock(hashtext(p_key::text));
  select * into v_ticket from private.sale_tickets where id = p_key;
  if found then
    if v_ticket.pharmacy_id <> p_pharmacy_id or v_ticket.sold_by is distinct from v_uid then
      raise exception 'cart_conflict';
    end if;
    return jsonb_build_object('ticket_id', v_ticket.id, 'total', v_ticket.total,
      'change', greatest(0, coalesce(v_ticket.cash_received, 0)
                  - coalesce((select sum(amount) from private.sale_payments where ticket_id = p_key and method = 'cash'), 0)),
      'replayed', true, 'stock', '[]'::jsonb);
  end if;
  if (select count(*) <> count(distinct e.value ->> 'medicine_id') from jsonb_array_elements(p_items) as e) then
    raise exception 'invalid_cart';
  end if;
  if p_sold_at is not null and p_sold_at > now() - interval '7 days' and p_sold_at <= now() then
    v_at := p_sold_at;
  end if;
  select r.can_edit, r.max_discount into v_can_edit, v_max from private.price_rights(p_pharmacy_id) r;
  v_manager := private.is_owner(p_pharmacy_id);

  -- Always in the same order: two carts cannot block each other.
  for v_item in
    select (e.value ->> 'medicine_id') as medicine_id, (e.value ->> 'quantity') as quantity, e.value ->> 'unit_price' as unit_price
    from jsonb_array_elements(p_items) as e order by e.value ->> 'medicine_id'
  loop
    if coalesce(v_item.medicine_id, '') !~ '^[0-9a-fA-F-]{36}$' then
      raise exception 'invalid_cart';
    end if;
    if coalesce(v_item.quantity, '') !~ '^[0-9]{1,3}$' or v_item.quantity::integer not between 1 and 100 then
      raise exception 'invalid_quantity' using detail = v_item.medicine_id;
    end if;
    v_unit := null;
    if v_item.unit_price is not null then
      begin
        v_unit := v_item.unit_price::numeric;
      exception when others then
        raise exception 'invalid_price' using detail = v_item.medicine_id;
      end;
      if not private.valid_sale_price(v_unit) then
        raise exception 'invalid_price' using detail = v_item.medicine_id;
      end if;
    end if;
    -- The earliest date of the boxes this line takes (read before they leave the batches).
    select min(sb.expires_on) into v_expiry from private.stock_batches sb
    where sb.pharmacy_id = p_pharmacy_id and sb.medicine_id = v_item.medicine_id::uuid and sb.expires_on >= private.today_nkc();
    begin
      select t.quantity_left, t.unit_price, t.unit_cost into v_left, v_list, v_cost
      from private.take_stock(p_pharmacy_id, v_item.medicine_id::uuid, v_item.quantity::integer) t;
    exception when raise_exception then
      raise exception '%', sqlerrm using detail = v_item.medicine_id;
    end;
    if v_list is null then
      if v_unit is null then
        raise exception 'price_required' using detail = v_item.medicine_id;
      end if;
      -- No registered price yet: the one typed becomes the pharmacy's (as on receiving a batch, 043).
      update public.inventory set sale_price = v_unit
      where pharmacy_id = p_pharmacy_id and medicine_id = v_item.medicine_id::uuid;
      v_list := v_unit;
    end if;
    v_unit := coalesce(v_unit, v_list);
    if v_unit <> v_list and not v_manager and (not v_can_edit or v_unit > v_list) then
      raise exception 'price_not_allowed' using detail = v_item.medicine_id;
    end if;
    v_subtotal := v_subtotal + v_item.quantity::integer * v_unit;
    v_list_total := v_list_total + v_item.quantity::integer * v_list;
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'medicine_id', v_item.medicine_id, 'quantity', v_item.quantity::integer, 'list', v_list, 'unit', v_unit, 'cost', v_cost, 'expires', v_expiry));
    v_stock := v_stock || jsonb_build_array(jsonb_build_object('medicine_id', v_item.medicine_id, 'quantity', v_left));
  end loop;

  if v_discount < 0 or v_discount <> round(v_discount, 2) or v_discount >= v_subtotal then
    raise exception 'invalid_discount';
  end if;
  v_total := v_subtotal - v_discount;
  if not v_manager then
    if v_discount > 0 and not v_can_edit then
      raise exception 'price_not_allowed';
    end if;
    if v_list_total - v_total > round(v_list_total * v_max / 100, 2) then
      raise exception 'discount_too_high';
    end if;
  end if;

  -- Payments.
  if p_payments is null or jsonb_typeof(p_payments) <> 'array' or jsonb_array_length(p_payments) not between 1 and 10 then
    raise exception 'invalid_payment';
  end if;
  insert into private.sale_tickets (id, pharmacy_id, sold_by, sold_at, list_total, total)
  values (p_key, p_pharmacy_id, v_uid, v_at, v_list_total, v_total);
  for v_pay in select e.value from jsonb_array_elements(p_payments) as e loop
    begin
      v_amount := (v_pay ->> 'amount')::numeric;
    exception when others then
      raise exception 'invalid_payment';
    end;
    if v_amount is null or v_amount <= 0 or v_amount <> round(v_amount, 2) or v_amount > v_total
       or (v_pay ->> 'method') is null or (v_pay ->> 'method') = any (v_methods)
       or char_length(btrim(coalesce(v_pay ->> 'reference', ''))) > 60 then
      raise exception 'invalid_payment';
    end if;
    if not exists (
         select 1 from private.payment_methods m
         left join private.pharmacy_payment_methods pm on pm.pharmacy_id = p_pharmacy_id and pm.method = m.code
         where m.code = v_pay ->> 'method' and m.active and (m.code = 'cash' or pm.enabled)) then
      raise exception 'method_not_enabled';
    end if;
    v_methods := array_append(v_methods, v_pay ->> 'method');
    v_paid := v_paid + v_amount;
    if v_pay ->> 'method' = 'cash' then
      v_cash := v_amount;
    end if;
    insert into private.sale_payments (ticket_id, method, amount, reference)
    values (p_key, v_pay ->> 'method', v_amount, nullif(btrim(coalesce(v_pay ->> 'reference', '')), ''));
  end loop;
  if v_paid <> v_total then
    raise exception 'payment_mismatch';
  end if;
  if p_cash_received is not null then
    if v_cash = 0 or p_cash_received < v_cash or p_cash_received > 100000000 then
      raise exception 'invalid_cash';
    end if;
    update private.sale_tickets set cash_received = round(p_cash_received, 2) where id = p_key;
  end if;

  -- The lines: the ticket's discount is shared in proportion, to the cent.
  for v_line in
    select x.medicine_id, x.quantity, x.list, x.unit, x.cost, x.expires
    from jsonb_to_recordset(v_lines) as x(medicine_id uuid, quantity integer, list numeric, unit numeric, cost numeric, expires date)
    order by x.medicine_id
  loop
    v_cum := v_cum + v_line.quantity * v_line.unit;
    v_share := round(v_discount * v_cum / v_subtotal, 2) - v_given;
    v_given := v_given + v_share;
    -- The trigger of 049 reads the date from this setting.
    perform set_config('dawai.sale_expiry', coalesce(v_line.expires::text, ''), true);
    insert into private.sales (pharmacy_id, medicine_id, quantity, unit_price, unit_cost, sold_by, source, sold_at,
                               cart_id, list_price, cart_discount, price_by)
    values (p_pharmacy_id, v_line.medicine_id, v_line.quantity, v_line.unit, v_line.cost, v_uid, 'sale', v_at,
            p_key, v_line.list, v_share,
            case when v_line.unit <> v_line.list or v_share > 0 then v_uid end);
  end loop;

  return jsonb_build_object('ticket_id', p_key, 'total', v_total,
    'change', case when p_cash_received is null then 0 else p_cash_received - v_cash end,
    'replayed', false, 'stock', v_stock);
end;
$$;

create function public.sell_cart(
  p_pharmacy_id uuid, p_key uuid, p_items jsonb, p_discount numeric default 0, p_payments jsonb default null,
  p_cash_received numeric default null, p_sold_at timestamptz default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.sell_cart(p_pharmacy_id, p_key, p_items, p_discount, p_payments, p_cash_received, p_sold_at);
end;
$$;

-- What the selling screen needs, in one list (kept on the phone for sales without a connection): the price, the boxes
-- that can be sold (expired ones out) and every barcode that finds the medicine in this pharmacy. Members who sell.
create function public.sell_catalog(p_pharmacy_id uuid)
returns table (medicine_id uuid, name text, dci text, form text, sale_price numeric, quantity integer, expired integer, barcodes text[])
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  return query
    with expired_boxes as (
      select b.medicine_id as id, sum(b.quantity)::integer as n from private.stock_batches b
      where b.pharmacy_id = p_pharmacy_id and b.expires_on < private.today_nkc()
      group by b.medicine_id
    ),
    codes as (
      select c.id, array_agg(distinct c.code) as list from (
        select m.id, private.normalize_barcode(m.barcode) as code from public.medicines m
          join public.inventory i on i.medicine_id = m.id and i.pharmacy_id = p_pharmacy_id
        union all
        select b.medicine_id, b.barcode from public.pharmacy_barcodes b where b.pharmacy_id = p_pharmacy_id
        union all
        select d.medicine_id, d.code from private.barcode_codes d
          join public.inventory i on i.medicine_id = d.medicine_id and i.pharmacy_id = p_pharmacy_id
          where d.status in ('official', 'confirmed')
        union all
        select v.medicine_id, v.code from private.barcode_votes v where v.pharmacy_id = p_pharmacy_id
      ) c
      where c.code is not null
      group by c.id
    )
    select i.medicine_id, m.name, m.dci, m.form, i.sale_price,
           greatest(0, i.quantity - coalesce(e.n, 0)), coalesce(e.n, 0), coalesce(c.list, '{}')
    from public.inventory i
    join public.medicines m on m.id = i.medicine_id
    left join expired_boxes e on e.id = i.medicine_id
    left join codes c on c.id = i.medicine_id
    where i.pharmacy_id = p_pharmacy_id
    order by m.name, i.medicine_id;
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. Log, totals, closing
-- -----------------------------------------------------------------------------
-- One entry per ticket (a sale made before 050 = one entry per line, without payment). Newest first.
-- A worker reads only his own sales (041), never purchase price or profit.
create function public.sale_tickets(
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
  return (
    with keys as (
      select coalesce(s.cart_id, s.id) as k, max(s.sold_at) as at
      from private.sales s
      join public.medicines m on m.id = s.medicine_id
      where s.pharmacy_id = p_pharmacy_id
        and s.sold_at >= (p_from::timestamp at time zone v_tz) and s.sold_at < ((p_to + 1)::timestamp at time zone v_tz)
        and (v_seller is null or s.sold_by = v_seller)
        and (v_like is null or m.name ilike v_like escape '\')
      group by coalesce(s.cart_id, s.id)
    ),
    page as (select * from keys order by at desc, k limit p_limit offset p_offset),
    lines as (
      select coalesce(s.cart_id, s.id) as k, s.*, m.name, m.form
      from private.sales s
      join public.medicines m on m.id = s.medicine_id
      where s.pharmacy_id = p_pharmacy_id
        and (s.cart_id in (select page.k from page) or (s.cart_id is null and s.id in (select page.k from page)))
    ),
    tickets as (
      select p.k, p.at,
        jsonb_build_object(
          'id', p.k, 'sold_at', p.at,
          'seller_id', (array_agg(l.sold_by))[1],
          'seller', max(coalesce(nullif(pr.full_name, ''), pr.email)),
          'source', max(l.source),
          'total', coalesce(sum(l.amount), 0),
          'discount', coalesce(sum(l.discount), 0),
          'cash_received', max(t.cash_received),
          'lines', jsonb_agg(jsonb_build_object(
             'sale_id', l.id, 'medicine_id', l.medicine_id, 'name', l.name, 'form', l.form, 'quantity', l.quantity,
             'list_price', l.list_price, 'unit_price', l.unit_price, 'amount', l.amount, 'discount', l.discount,
             'price_by', coalesce(nullif(e.full_name, ''), e.email), 'expires_on', l.expires_on,
             'unit_cost', case when v_profit then l.unit_cost end,
             'cost', case when v_profit and l.unit_cost is not null then round(l.quantity * l.unit_cost, 2) end,
             'profit', case when v_profit and l.unit_cost is not null and l.unit_price is not null
                            then round(l.amount - l.quantity * l.unit_cost, 2) end
           ) order by l.name, l.id),
          'payments', coalesce((select jsonb_agg(jsonb_build_object('method', y.method, 'amount', y.amount, 'reference', y.reference)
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

-- Totals per payment method, operations and discounts, by day or by month. A worker: his own sales.
create function public.payment_summary(p_pharmacy_id uuid, p_from date, p_to date, p_by text default 'day')
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_tz constant text := private.stats_time_zone();
  v_seller uuid;
  v_start timestamptz;
  v_end timestamptz;
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_member(p_pharmacy_id);
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from >= private.stats_max_days()
     or p_by is null or p_by not in ('day', 'month') then
    raise exception 'invalid_period';
  end if;
  if not private.can_see_profit(p_pharmacy_id) then
    v_seller := (select auth.uid());
  end if;
  v_start := p_from::timestamp at time zone v_tz;
  v_end := (p_to + 1)::timestamp at time zone v_tz;
  return (
    with s as (
      select coalesce(x.cart_id, x.id) as k, x.cart_id, x.amount, x.discount,
             date_trunc(p_by, x.sold_at at time zone v_tz)::date as period
      from private.sales x
      where x.pharmacy_id = p_pharmacy_id and x.sold_at >= v_start and x.sold_at < v_end
        and (v_seller is null or x.sold_by = v_seller)
    ),
    y as (
      select date_trunc(p_by, t.sold_at at time zone v_tz)::date as period, p.method, p.amount
      from private.sale_tickets t
      join private.sale_payments p on p.ticket_id = t.id
      where t.pharmacy_id = p_pharmacy_id and t.sold_at >= v_start and t.sold_at < v_end
        and (v_seller is null or t.sold_by = v_seller)
    ),
    per as (
      select s.period, count(distinct s.k) as operations, coalesce(sum(s.amount), 0) as total,
             coalesce(sum(s.discount) filter (where s.discount > 0), 0) as discounts,
             coalesce(sum(s.amount) filter (where s.cart_id is null), 0) as unrecorded
      from s group by s.period
    )
    select jsonb_build_object(
      'by', p_by,
      'operations', coalesce((select sum(operations) from per), 0),
      'total', coalesce((select sum(total) from per), 0),
      'discounts', coalesce((select sum(discounts) from per), 0),
      'unrecorded', coalesce((select sum(unrecorded) from per), 0),
      'methods', coalesce((select jsonb_agg(jsonb_build_object('method', m.method, 'amount', m.amount, 'payments', m.n) order by m.method)
                           from (select y.method, sum(y.amount) as amount, count(*) as n from y group by y.method) m), '[]'::jsonb),
      'periods', coalesce((select jsonb_agg(jsonb_build_object(
                    'period', per.period, 'operations', per.operations, 'total', per.total, 'discounts', per.discounts,
                    'methods', coalesce((select jsonb_object_agg(z.method, z.amount)
                                         from (select y.method, sum(y.amount) as amount from y
                                               where y.period = per.period group by y.method) z), '{}'::jsonb))
                  order by per.period desc) from per), '[]'::jsonb)));
end;
$$;

-- What the drawer and each account should hold for a day: the pharmacy (manager, viewer) or one's own sales (worker).
create function private.cash_expected(p_pharmacy_id uuid, p_day date, p_seller uuid)
returns table (method text, expected numeric)
language sql stable security definer set search_path = ''
as $$
  select p.method, sum(p.amount)
  from private.sale_tickets t
  join private.sale_payments p on p.ticket_id = t.id
  where t.pharmacy_id = p_pharmacy_id
    and t.sold_at >= (p_day::timestamp at time zone private.stats_time_zone())
    and t.sold_at < ((p_day + 1)::timestamp at time zone private.stats_time_zone())
    and (p_seller is null or t.sold_by = p_seller)
  group by p.method
$$;

create function public.cash_day(p_pharmacy_id uuid, p_day date)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_all boolean;
  v_uid uuid := (select auth.uid());
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_member(p_pharmacy_id);
  if p_day is null then
    raise exception 'invalid_period';
  end if;
  v_all := private.can_see_profit(p_pharmacy_id);
  return jsonb_build_object(
    'own_only', not v_all,
    'expected', coalesce((select jsonb_agg(jsonb_build_object('method', e.method, 'amount', e.expected) order by m.sort)
                          from private.cash_expected(p_pharmacy_id, p_day, case when v_all then null else v_uid end) e
                          join private.payment_methods m on m.code = e.method), '[]'::jsonb),
    'closes', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', c.id, 'closed_at', c.closed_at, 'by', coalesce(nullif(pr.full_name, ''), pr.email),
               'own_only', c.own_only, 'note', c.note,
               'lines', (select coalesce(jsonb_agg(jsonb_build_object('method', l.method, 'expected', l.expected,
                                  'counted', l.counted, 'difference', l.difference) order by m.sort), '[]'::jsonb)
                         from private.cash_close_lines l join private.payment_methods m on m.code = l.method
                         where l.close_id = c.id)) order by c.closed_at desc)
      from private.cash_closes c
      left join public.profiles pr on pr.id = c.closed_by
      where c.pharmacy_id = p_pharmacy_id and c.day = p_day and (v_all or c.closed_by = v_uid)), '[]'::jsonb));
end;
$$;

-- p_counted: [{method, counted}], every method with something expected at least. The expected side is computed here.
create function public.close_cash(p_pharmacy_id uuid, p_day date, p_counted jsonb, p_note text default null, p_key uuid default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_own boolean;
  v_id uuid := coalesce(p_key, gen_random_uuid());
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if exists (select 1 from private.cash_closes c where c.id = v_id and c.pharmacy_id = p_pharmacy_id and c.closed_by = v_uid) then
    return v_id;
  end if;
  if p_day is null or p_day > private.today_nkc() or p_day < private.today_nkc() - 31 then
    raise exception 'invalid_period';
  end if;
  if p_counted is null or jsonb_typeof(p_counted) <> 'array' or jsonb_array_length(p_counted) not between 1 and 20
     or exists (select 1 from jsonb_array_elements(p_counted) as e
                where coalesce(e.value ->> 'counted', '') !~ '^[0-9]{1,10}([.][0-9]{1,2})?$'
                   or not exists (select 1 from private.payment_methods m where m.code = e.value ->> 'method'))
     or (select count(*) <> count(distinct e.value ->> 'method') from jsonb_array_elements(p_counted) as e) then
    raise exception 'invalid_closing';
  end if;
  v_own := not private.is_owner(p_pharmacy_id);
  if exists (select 1 from private.cash_expected(p_pharmacy_id, p_day, case when v_own then v_uid end) x
             where not exists (select 1 from jsonb_array_elements(p_counted) as e where e.value ->> 'method' = x.method)) then
    raise exception 'invalid_closing';
  end if;
  insert into private.cash_closes (id, pharmacy_id, day, seller_id, closed_by, own_only, note)
  values (v_id, p_pharmacy_id, p_day, case when v_own then v_uid end, v_uid, v_own, left(nullif(btrim(coalesce(p_note, '')), ''), 300));
  insert into private.cash_close_lines (close_id, method, expected, counted)
  select v_id, e.value ->> 'method', coalesce(x.expected, 0), (e.value ->> 'counted')::numeric
  from jsonb_array_elements(p_counted) as e
  left join private.cash_expected(p_pharmacy_id, p_day, case when v_own then v_uid end) x on x.method = e.value ->> 'method';
  return v_id;
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. Undo of the last import
-- -----------------------------------------------------------------------------
alter table private.bgte_syncs add column undone_at timestamptz;

-- The dated batches an upload replaced.
create table private.import_undo_batches (
  sync_id uuid not null references private.bgte_syncs (id) on delete cascade,
  medicine_id uuid not null references public.medicines (id) on delete cascade,
  batches jsonb not null,
  primary key (sync_id, medicine_id)
);
alter table private.import_undo_batches enable row level security;
revoke all on private.import_undo_batches from public, anon, authenticated;
create index import_undo_batches_medicine_idx on private.import_undo_batches (medicine_id);

-- p_write: the rows of a chunk (bgte_sync_chunk), before it replaces the batches of those that carry dates.
create function private.import_snapshot_batches(p_sync_id uuid, p_pharmacy_id uuid, p_write jsonb)
returns void
language sql security definer set search_path = ''
as $$
  insert into private.import_undo_batches (sync_id, medicine_id, batches)
  select p_sync_id, w.medicine_id,
         coalesce((select jsonb_agg(jsonb_build_object('quantity', b.quantity, 'expires_on', b.expires_on,
                                                       'batch_no', b.batch_no, 'unit_cost', b.unit_cost))
                   from private.stock_batches b where b.pharmacy_id = p_pharmacy_id and b.medicine_id = w.medicine_id), '[]'::jsonb)
  from jsonb_to_recordset(p_write) as w(medicine_id uuid, kind text, batches jsonb)
  where w.kind <> 'skipped' and w.medicine_id is not null and jsonb_array_length(w.batches) > 0
  on conflict (sync_id, medicine_id) do nothing;
$$;
revoke all on function private.import_snapshot_batches(uuid, uuid, jsonb) from public, anon, authenticated;

do $patch$
declare
  v_def text := pg_get_functiondef('private.bgte_sync_chunk(uuid,jsonb,integer)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, 'delete from private.stock_batches b
    using jsonb_to_recordset(v_write)', 'perform private.import_snapshot_batches(p_sync_id, v_sync.pharmacy_id, v_write);
    delete from private.stock_batches b
    using jsonb_to_recordset(v_write)');
  if v_new = v_def then
    raise exception 'patch 050: bgte_sync_chunk not changed';
  end if;
  execute v_new;
end;
$patch$;

-- The last upload of a pharmacy (null when none): what « undo » would act on.
create function public.last_import(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_sync private.bgte_syncs;
begin
  perform private.assert_not_anonymous();
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  select * into v_sync from private.bgte_syncs
  where pharmacy_id = p_pharmacy_id and status <> 'preview'
  order by started_at desc, id limit 1;
  if not found then
    return null;
  end if;
  return jsonb_build_object('sync_id', v_sync.id, 'file_name', v_sync.file_name, 'started_at', v_sync.started_at,
    'created', v_sync.created_n, 'changed', v_sync.changed_n, 'zeroed', v_sync.zeroed_n,
    'undone_at', v_sync.undone_at,
    'until', v_sync.started_at + interval '24 hours',
    'can_undo', v_sync.undone_at is null and v_sync.started_at > now() - interval '24 hours');
end;
$$;

-- Takes back what the last upload changed: the quantity it added or removed (sales and receptions since are kept),
-- the prices it set (unless changed again since), the dates it replaced; the items it created are removed unless
-- sold or reserved since. Owner / co-owner, 24 hours. Errors: not_owner, not_last_import, already_undone, undo_expired.
create function public.undo_last_import(p_pharmacy_id uuid, p_sync_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_sync private.bgte_syncs;
  v_item record;
  v_batch record;
  v_over integer;
  v_removed integer := 0;
  v_restored integer := 0;
  v_kept integer := 0;
  v_gone uuid[] := '{}';
  v_new_ids uuid[] := '{}';
  v_end timestamptz;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  select * into v_sync from private.bgte_syncs
  where pharmacy_id = p_pharmacy_id and status <> 'preview'
  order by started_at desc, id limit 1 for update;
  if not found or v_sync.id is distinct from p_sync_id then
    raise exception 'not_last_import';
  end if;
  if v_sync.undone_at is not null then
    raise exception 'already_undone';
  end if;
  if v_sync.started_at <= now() - interval '24 hours' then
    raise exception 'undo_expired';
  end if;
  v_end := coalesce(v_sync.finished_at, clock_timestamp());

  for v_item in
    select i.medicine_id, i.kind, i.prev_quantity, i.new_quantity, i.prev_price, i.new_price, i.prev_cost, i.new_cost
    from private.bgte_sync_items i where i.sync_id = p_sync_id order by i.medicine_id, i.id
  loop
    if v_item.kind = 'new' then
      v_new_ids := array_append(v_new_ids, v_item.medicine_id);
      if exists (select 1 from private.sales s where s.pharmacy_id = p_pharmacy_id and s.medicine_id = v_item.medicine_id
                 and s.sold_at >= v_sync.started_at)
         or exists (select 1 from public.reservations r where r.pharmacy_id = p_pharmacy_id and r.medicine_id = v_item.medicine_id
                    and r.status in ('pending', 'accepted')) then
        v_kept := v_kept + 1;
        continue;
      end if;
      delete from private.inventory_costs where pharmacy_id = p_pharmacy_id and medicine_id = v_item.medicine_id;
      delete from public.pharmacy_barcodes where pharmacy_id = p_pharmacy_id and medicine_id = v_item.medicine_id;
      delete from private.bgte_links where pharmacy_id = p_pharmacy_id and medicine_id = v_item.medicine_id;
      delete from public.inventory where pharmacy_id = p_pharmacy_id and medicine_id = v_item.medicine_id;  -- batches follow
      v_gone := array_append(v_gone, v_item.medicine_id);
      v_removed := v_removed + 1;
    else
      update public.inventory
      set quantity = least(100000, greatest(0, quantity - (v_item.new_quantity - coalesce(v_item.prev_quantity, 0)))),
          sale_price = case when v_item.kind = 'changed' and sale_price is not distinct from v_item.new_price
                            then v_item.prev_price else sale_price end
      where pharmacy_id = p_pharmacy_id and medicine_id = v_item.medicine_id;
      if found then
        v_restored := v_restored + 1;
      end if;
      if v_item.kind = 'changed' and v_item.new_cost is distinct from v_item.prev_cost then
        if v_item.prev_cost is null then
          delete from private.inventory_costs
          where pharmacy_id = p_pharmacy_id and medicine_id = v_item.medicine_id and unit_cost = v_item.new_cost;
        else
          update private.inventory_costs set unit_cost = v_item.prev_cost, updated_at = now()
          where pharmacy_id = p_pharmacy_id and medicine_id = v_item.medicine_id and unit_cost = v_item.new_cost;
        end if;
      end if;
    end if;
  end loop;

  -- The dates: the upload's batches go (not the ones received afterwards), the previous ones come back.
  for v_item in
    select u.medicine_id, u.batches from private.import_undo_batches u
    where u.sync_id = p_sync_id and not (u.medicine_id = any (v_new_ids))
  loop
    continue when not exists (select 1 from public.inventory where pharmacy_id = p_pharmacy_id and medicine_id = v_item.medicine_id);
    delete from private.stock_batches
    where pharmacy_id = p_pharmacy_id and medicine_id = v_item.medicine_id and created_at <= v_end;
    insert into private.stock_batches as b (pharmacy_id, medicine_id, quantity, expires_on, batch_no, unit_cost)
    select p_pharmacy_id, v_item.medicine_id, p.quantity, p.expires_on, p.batch_no, p.unit_cost
    from jsonb_to_recordset(v_item.batches) as p(quantity integer, expires_on date, batch_no text, unit_cost numeric)
    on conflict (pharmacy_id, medicine_id, expires_on, (coalesce(batch_no, '')))
    do update set quantity = b.quantity + excluded.quantity;
    -- Never more dated boxes than boxes: what was sold since leaves the earliest dates first.
    select coalesce(sum(b.quantity), 0) - (select i.quantity from public.inventory i
                                           where i.pharmacy_id = p_pharmacy_id and i.medicine_id = v_item.medicine_id)
    into v_over from private.stock_batches b where b.pharmacy_id = p_pharmacy_id and b.medicine_id = v_item.medicine_id;
    for v_batch in
      select b.id, b.quantity from private.stock_batches b
      where b.pharmacy_id = p_pharmacy_id and b.medicine_id = v_item.medicine_id order by b.expires_on, b.id
    loop
      exit when v_over <= 0;
      if v_batch.quantity <= v_over then
        delete from private.stock_batches where id = v_batch.id;
      else
        update private.stock_batches set quantity = quantity - v_over where id = v_batch.id;
      end if;
      v_over := v_over - v_batch.quantity;
    end loop;
    -- Availability counts expired boxes out: computed again with the batches back.
    update public.inventory set quantity = quantity where pharmacy_id = p_pharmacy_id and medicine_id = v_item.medicine_id;
  end loop;

  -- Pharmacy products this upload created and nobody else has: removed altogether.
  for v_item in
    select m.id from public.medicines m
    join private.private_products x on x.medicine_id = m.id
    where m.id = any (v_gone) and m.created_at >= v_sync.started_at and x.pharmacy_id = p_pharmacy_id
      and not exists (select 1 from public.inventory i where i.medicine_id = m.id)
      and not exists (select 1 from private.sales s where s.medicine_id = m.id)
      and not exists (select 1 from public.reservations r where r.medicine_id = m.id)
  loop
    begin
      delete from public.medicines where id = v_item.id;
    exception when foreign_key_violation then
      null;  -- still referenced somewhere: it stays in the catalogue
    end;
  end loop;

  update private.bgte_syncs set status = 'done', finished_at = coalesce(finished_at, clock_timestamp()), undone_at = now()
  where id = p_sync_id;
  return jsonb_build_object('removed', v_removed, 'restored', v_restored, 'kept', v_kept);
end;
$$;

-- -----------------------------------------------------------------------------
-- 6. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.price_rights(uuid), private.cash_expected(uuid, date, uuid),
  private.sell_cart(uuid, uuid, jsonb, numeric, jsonb, numeric, timestamptz)
  from public, anon, authenticated;
revoke all on function public.get_sale_settings(uuid), public.set_sale_settings(uuid, boolean, numeric, jsonb),
  public.sell_cart(uuid, uuid, jsonb, numeric, jsonb, numeric, timestamptz),
  public.sale_tickets(uuid, date, date, uuid, text, integer, integer), public.payment_summary(uuid, date, date, text),
  public.cash_day(uuid, date), public.close_cash(uuid, date, jsonb, text, uuid),
  public.last_import(uuid), public.undo_last_import(uuid, uuid), public.sell_catalog(uuid)
  from public, anon;
grant execute on function public.get_sale_settings(uuid), public.set_sale_settings(uuid, boolean, numeric, jsonb),
  public.sell_cart(uuid, uuid, jsonb, numeric, jsonb, numeric, timestamptz),
  public.sale_tickets(uuid, date, date, uuid, text, integer, integer), public.payment_summary(uuid, date, date, text),
  public.cash_day(uuid, date), public.close_cash(uuid, date, jsonb, text, uuid),
  public.last_import(uuid), public.undo_last_import(uuid, uuid), public.sell_catalog(uuid)
  to authenticated;

notify pgrst, 'reload schema';
