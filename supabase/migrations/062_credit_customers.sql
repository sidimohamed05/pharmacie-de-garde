-- =============================================================================
-- Dawaï — 062_credit_customers
--   1. Customers who buy on credit (person, doctor, company, insurer): limit, opening balance, note.
--   2. A sixth payment method « credit » (دين): a sale on credit names its customer; it can be mixed with the others.
--      Owner / co-owner always; a worker only when the owner allows it. It never counts in the drawer.
--   3. A customer pays with one of the five real methods; cash enters the drawer.
--   4. The account statement of a customer.
--   The viewer reads. A worker who may not sell on credit sees no customer.
-- Run once, as a whole, after 061. Then supabase/tests/062_credit_customers_test.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Tables
-- -----------------------------------------------------------------------------
create table private.customers (
  id uuid primary key default gen_random_uuid(),
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  name text not null check (char_length(name) between 2 and 120),
  name_key text not null,
  phone text check (phone is null or char_length(phone) <= 40),
  kind text not null default 'person' check (kind in ('person', 'doctor', 'company', 'insurance')),
  -- null = no limit. The limit warns, it never blocks.
  credit_limit numeric(14, 2) check (credit_limit is null or (credit_limit >= 0 and credit_limit <= 100000000)),
  opening_balance numeric(14, 2) not null default 0 check (opening_balance >= 0 and opening_balance <= 100000000),
  opening_date date,
  opening_set_at timestamptz,
  note text check (note is null or char_length(note) <= 300),
  archived_at timestamptz,
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (pharmacy_id, name_key),
  check (opening_balance = 0 or opening_date is not null)
);
alter table private.customers enable row level security;
revoke all on private.customers from public, anon, authenticated;
create index customers_created_by_idx on private.customers (created_by) where created_by is not null;

create table private.customer_payments (
  id bigint generated always as identity primary key,
  group_key uuid not null unique,                        -- a payment sent twice is recorded once
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  customer_id uuid not null references private.customers (id),
  method text not null references private.payment_methods (code),
  amount numeric(14, 2) not null check (amount > 0),
  day date not null,
  reference text check (reference is null or char_length(reference) <= 60),
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now()
);
alter table private.customer_payments enable row level security;
revoke all on private.customer_payments from public, anon, authenticated;
create index customer_payments_customer_idx on private.customer_payments (customer_id);
create index customer_payments_day_idx on private.customer_payments (pharmacy_id, day);
create index customer_payments_created_by_idx on private.customer_payments (created_by) where created_by is not null;

insert into private.payment_methods (code, name_ar, name_fr, name_en, sort) values ('credit', 'دين', 'Crédit', 'Credit', 6);

alter table private.sale_payments
  add column customer_id uuid references private.customers (id),
  add constraint sale_payments_credit_customer check ((method = 'credit') = (customer_id is not null));
create index sale_payments_customer_idx on private.sale_payments (customer_id) where customer_id is not null;

alter table private.sale_settings add column worker_can_credit boolean not null default false;

-- -----------------------------------------------------------------------------
-- 2. Helpers
-- -----------------------------------------------------------------------------
-- May sell on credit and record a customer's payment: owner / co-owner, or a worker the owner allowed.
create function private.can_credit(p_pharmacy_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select private.is_owner(p_pharmacy_id)
      or (private.is_team_member(p_pharmacy_id)
          and coalesce((select s.worker_can_credit from private.sale_settings s where s.pharmacy_id = p_pharmacy_id), false));
$$;

create function private.assert_reads_customers(p_pharmacy_id uuid)
returns void
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_paid_member(p_pharmacy_id);
  if not (private.can_see_profit(p_pharmacy_id) or private.can_credit(p_pharmacy_id)) then
    raise exception 'credit_not_allowed';
  end if;
end;
$$;

-- The customer of a payment part: null unless the method is credit.
create function private.credit_customer(p_pharmacy_id uuid, p_pay jsonb)
returns uuid
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_text text := p_pay ->> 'customer_id';
begin
  if p_pay ->> 'method' is distinct from 'credit' then
    return null;
  end if;
  if coalesce(v_text, '') !~ '^[0-9a-fA-F-]{36}$' then
    raise exception 'customer_required';
  end if;
  if not exists (select 1 from private.customers c
                 where c.id = v_text::uuid and c.pharmacy_id = p_pharmacy_id and c.archived_at is null) then
    raise exception 'customer_not_found';
  end if;
  return v_text::uuid;
end;
$$;

-- What a customer owes.
create function private.customer_balance(p_customer_id uuid)
returns numeric
language sql stable security definer set search_path = ''
as $$
  select c.opening_balance
       + coalesce((select sum(p.amount) from private.sale_payments p where p.customer_id = c.id), 0)
       - coalesce((select sum(p.amount) from private.customer_payments p where p.customer_id = c.id), 0)
  from private.customers c where c.id = p_customer_id;
$$;

revoke all on function private.can_credit(uuid), private.assert_reads_customers(uuid), private.credit_customer(uuid, jsonb),
  private.customer_balance(uuid) from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 3. The sale, its correction, the settings and the till learn « credit »
-- -----------------------------------------------------------------------------
do $patch$
declare
  v_def text;
  v_new text;

begin
  -- the sale
  v_def := pg_get_functiondef('private.sell_cart(uuid,uuid,jsonb,numeric,jsonb,numeric,timestamptz)'::regprocedure);
  v_new := replace(v_def, '(m.code = ''cash'' or pm.enabled)',
    '(case when m.code = ''credit'' then private.can_credit(p_pharmacy_id) else m.code = ''cash'' or pm.enabled end)');
  if v_new = v_def then raise exception 'patch 062: sell_cart method check'; end if;
  v_def := v_new;
  v_new := replace(v_def, 'insert into private.sale_payments (ticket_id, method, amount, reference)',
    'insert into private.sale_payments (ticket_id, method, amount, reference, customer_id)');
  v_new := replace(v_new, 'nullif(btrim(coalesce(v_pay ->> ''reference'', '''')), ''''));',
    'nullif(btrim(coalesce(v_pay ->> ''reference'', '''')), ''''), private.credit_customer(p_pharmacy_id, v_pay));');
  if v_new = v_def or position('credit_customer' in v_new) = 0 then raise exception 'patch 062: sell_cart insert'; end if;
  execute v_new;

  -- a correction of the payment
  v_def := pg_get_functiondef('public.change_sale_payments(uuid,uuid,jsonb,boolean)'::regprocedure);
  v_new := replace(v_def, '(m.code = ''cash'' or pm.enabled)',
    '(case when m.code = ''credit'' then private.can_credit(p_pharmacy_id) else m.code = ''cash'' or pm.enabled end)');
  if v_new = v_def then raise exception 'patch 062: change_sale_payments method check'; end if;
  v_def := v_new;
  -- « already on the ticket » means the same method AND the same customer
  v_new := replace(v_def, 'y.method = v_pay ->> ''method'')',
    'y.method = v_pay ->> ''method'' and (y.customer_id is null or y.customer_id::text = v_pay ->> ''customer_id''))');
  if v_new = v_def then raise exception 'patch 062: change_sale_payments existing'; end if;
  v_def := v_new;
  v_new := replace(v_def, '''reference'', nullif(btrim(coalesce(v_pay ->> ''reference'', '''')), '''')));',
    '''reference'', nullif(btrim(coalesce(v_pay ->> ''reference'', '''')), ''''),
      ''customer_id'', case when v_pay ->> ''method'' = ''credit'' then
         coalesce((select y.customer_id from private.sale_payments y
                   where y.ticket_id = p_ticket_id and y.customer_id::text = v_pay ->> ''customer_id''),
                  private.credit_customer(p_pharmacy_id, v_pay)) end));');
  if v_new = v_def then raise exception 'patch 062: change_sale_payments new part'; end if;
  v_def := v_new;
  v_new := replace(v_def, '''amount'', y.amount, ''reference'', y.reference) order by y.id)',
    '''amount'', y.amount, ''reference'', y.reference, ''customer_id'', y.customer_id) order by y.id)');
  if v_new = v_def then raise exception 'patch 062: change_sale_payments old'; end if;
  v_def := v_new;
  v_new := replace(v_def, 'insert into private.sale_payments (ticket_id, method, amount, reference)',
    'insert into private.sale_payments (ticket_id, method, amount, reference, customer_id)');
  v_new := replace(v_new, '(e.value ->> ''amount'')::numeric, e.value ->> ''reference''
  from jsonb_array_elements(v_new)',
    '(e.value ->> ''amount'')::numeric, e.value ->> ''reference'', (e.value ->> ''customer_id'')::uuid
  from jsonb_array_elements(v_new)');
  if v_new = v_def or position('(e.value ->> ''customer_id'')::uuid' in v_new) = 0 then
    raise exception 'patch 062: change_sale_payments insert';
  end if;
  execute v_new;

  -- the settings the selling screen reads
  v_def := pg_get_functiondef('public.get_sale_settings(uuid)'::regprocedure);
  v_new := replace(v_def, '''enabled'', m.code = ''cash'' or coalesce(pm.enabled, false),',
    '''enabled'', case when m.code = ''credit'' then private.can_credit(p_pharmacy_id)
                                     else m.code = ''cash'' or coalesce(pm.enabled, false) end,');
  v_new := replace(v_new, '''can_edit_price'', r.can_edit,',
    '''can_edit_price'', r.can_edit,
      ''worker_can_credit'', coalesce(s.worker_can_credit, false),');
  if v_new = v_def or position('worker_can_credit' in v_new) = 0 or position('can_credit(p_pharmacy_id)' in v_new) = 0 then
    raise exception 'patch 062: get_sale_settings';
  end if;
  execute v_new;

  -- « credit » is not a method the pharmacy switches on (an app not updated sends it back with the others)
  v_def := pg_get_functiondef('public.set_sale_settings(uuid,boolean,numeric,jsonb)'::regprocedure);
  v_new := replace(v_def, 'v_code := nullif(btrim(coalesce(v_item ->> ''merchant_code'', '''')), '''');',
    'continue when v_item ->> ''code'' = ''credit'';
      v_code := nullif(btrim(coalesce(v_item ->> ''merchant_code'', '''')), '''');');
  if v_new = v_def then raise exception 'patch 062: set_sale_settings'; end if;
  execute v_new;

  -- never a way to pay a supplier, or to get money back from him
  v_def := pg_get_functiondef('public.pay_supplier(uuid,uuid,uuid,numeric,text,uuid,text)'::regprocedure);
  v_new := replace(v_def, 'm.code = p_method and m.active', 'm.code = p_method and m.code <> ''credit'' and m.active');
  if v_new = v_def then raise exception 'patch 062: pay_supplier'; end if;
  execute v_new;
  v_def := pg_get_functiondef('public.approve_purchase(uuid,uuid,integer,text)'::regprocedure);
  v_new := replace(v_def, 'm.code = p_method and m.active', 'm.code = p_method and m.code <> ''credit'' and m.active');
  if v_new = v_def then raise exception 'patch 062: approve_purchase'; end if;
  execute v_new;
  v_def := pg_get_functiondef('public.return_purchase(uuid,uuid,uuid,jsonb,text,text)'::regprocedure);
  v_new := replace(v_def, 'm.code = p_refund_method and m.active', 'm.code = p_refund_method and m.code <> ''credit'' and m.active');
  if v_new = v_def then raise exception 'patch 062: return_purchase'; end if;
  execute v_new;

  -- at the closing the credit of the day is what the sales say: nothing to count
  v_def := pg_get_functiondef('public.close_cash(uuid,date,jsonb,text,uuid)'::regprocedure);
  v_new := replace(v_def, 'coalesce(c.counted, x.expected),',
    'case when coalesce(x.method, c.method) = ''credit'' then coalesce(x.expected, 0) else coalesce(c.counted, x.expected) end,');
  v_new := replace(v_new, 'coalesce(x.method, c.method) <> ''cash'' and c.counted is not null',
    'coalesce(x.method, c.method) not in (''cash'', ''credit'') and c.counted is not null');
  if v_new = v_def or position('not in (''cash'', ''credit'')' in v_new) = 0 then raise exception 'patch 062: close_cash'; end if;
  execute v_new;

  -- the log names the customer
  v_def := pg_get_functiondef('public.sale_tickets(uuid,date,date,uuid,text,integer,integer)'::regprocedure);
  v_new := replace(v_def, 'jsonb_build_object(''method'', y.method, ''amount'', y.amount, ''reference'', y.reference)',
    'jsonb_build_object(''method'', y.method, ''amount'', y.amount, ''reference'', y.reference, ''customer_id'', y.customer_id,
                                                    ''customer'', (select c.name from private.customers c where c.id = y.customer_id))');
  if v_new = v_def then raise exception 'patch 062: sale_tickets'; end if;
  execute v_new;

  -- the drawer also says what customers paid in cash
  v_def := pg_get_functiondef('public.cash_day(uuid,date)'::regprocedure);
  v_new := replace(v_def, '''supplier_cash_out'',',
    '''customer_cash_in'', coalesce((select sum(k.amount) from private.customer_payments k
       where k.pharmacy_id = p_pharmacy_id and k.day = p_day and k.method = ''cash'' and (v_all or k.created_by = v_uid)), 0),
    ''supplier_cash_out'',');
  if v_new = v_def then raise exception 'patch 062: cash_day'; end if;
  execute v_new;
end;
$patch$;

-- 057's function with the customers' cash.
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
    select 'cash', k.amount from private.customer_payments k
    where k.pharmacy_id = p_pharmacy_id and k.day = p_day and k.method = 'cash' and (p_seller is null or k.created_by = p_seller)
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

-- -----------------------------------------------------------------------------
-- 4. Customers
-- -----------------------------------------------------------------------------
create function public.set_credit_settings(p_pharmacy_id uuid, p_worker_can_credit boolean)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_worker_can_credit is null then
    raise exception 'invalid_input';
  end if;
  insert into private.sale_settings (pharmacy_id, worker_can_credit, updated_by)
  values (p_pharmacy_id, p_worker_can_credit, (select auth.uid()))
  on conflict (pharmacy_id) do update
    set worker_can_credit = excluded.worker_can_credit, updated_at = now(), updated_by = excluded.updated_by;
end;
$$;

-- Owner, co-owner, viewer, and a worker allowed to sell on credit.
create function public.list_customers(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_reads_customers(p_pharmacy_id);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', c.id, 'name', c.name, 'phone', c.phone, 'kind', c.kind, 'credit_limit', c.credit_limit,
             'opening_balance', c.opening_balance, 'opening_date', c.opening_date, 'has_opening', c.opening_set_at is not null,
             'note', c.note, 'archived', c.archived_at is not null, 'balance', private.customer_balance(c.id),
             'moves', (select count(*) from private.sale_payments p where p.customer_id = c.id)
                      + (select count(*) from private.customer_payments p where p.customer_id = c.id)
           ) order by c.name_key, c.id)
    from private.customers c where c.pharmacy_id = p_pharmacy_id), '[]'::jsonb);
end;
$$;

-- p_id null = new (anyone who may sell on credit: the quick add of the till). Changing: owner / co-owner.
-- Errors: not_member, viewer_read_only, credit_not_allowed, not_owner, customer_not_found, customer_exists,
--   invalid_customer_name, invalid_input, invalid_amount.
create function public.save_customer(
  p_pharmacy_id uuid, p_id uuid, p_name text, p_phone text default null, p_kind text default 'person',
  p_credit_limit numeric default null, p_note text default null
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_name text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
  v_phone text := nullif(btrim(coalesce(p_phone, '')), '');
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_id uuid;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.can_credit(p_pharmacy_id) then
    raise exception 'credit_not_allowed';
  end if;
  if p_id is not null and not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if char_length(v_name) not between 2 and 120 then
    raise exception 'invalid_customer_name';
  end if;
  if char_length(coalesce(v_phone, '')) > 40 or char_length(coalesce(v_note, '')) > 300
     or p_kind is null or p_kind not in ('person', 'doctor', 'company', 'insurance') then
    raise exception 'invalid_input';
  end if;
  if p_credit_limit is not null and (p_credit_limit < 0 or p_credit_limit > 100000000 or p_credit_limit <> round(p_credit_limit, 2)) then
    raise exception 'invalid_amount';
  end if;
  if exists (select 1 from private.customers c where c.pharmacy_id = p_pharmacy_id
             and c.name_key = private.supplier_key(v_name) and c.id is distinct from p_id) then
    raise exception 'customer_exists';
  end if;
  if p_id is null then
    insert into private.customers (pharmacy_id, name, name_key, phone, kind, credit_limit, note, created_by)
    values (p_pharmacy_id, v_name, private.supplier_key(v_name), v_phone, p_kind, p_credit_limit, v_note, (select auth.uid()))
    returning id into v_id;
  else
    update private.customers
    set name = v_name, name_key = private.supplier_key(v_name), phone = v_phone, kind = p_kind, credit_limit = p_credit_limit,
        note = v_note, updated_at = now()
    where id = p_id and pharmacy_id = p_pharmacy_id
    returning id into v_id;
    if v_id is null then
      raise exception 'customer_not_found';
    end if;
  end if;
  return v_id;
exception
  when unique_violation then
    raise exception 'customer_exists';
end;
$$;

-- What the customer owed on a date. 0 with a date = « nothing on that day »; 0 without a date = no opening balance.
create function public.set_customer_opening(p_pharmacy_id uuid, p_customer_id uuid, p_amount numeric, p_date date)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_amount is null or p_amount < 0 or p_amount > 100000000 or p_amount <> round(p_amount, 2) then
    raise exception 'invalid_amount';
  end if;
  if (p_amount > 0 and p_date is null) or p_date > private.today_nkc() or p_date < date '2000-01-01' then
    raise exception 'invalid_date';
  end if;
  update private.customers
  set opening_balance = p_amount, opening_date = p_date, opening_set_at = case when p_date is not null then clock_timestamp() end,
      updated_at = now()
  where id = p_customer_id and pharmacy_id = p_pharmacy_id;
  if not found then
    raise exception 'customer_not_found';
  end if;
end;
$$;

create function public.archive_customer(p_pharmacy_id uuid, p_id uuid, p_archived boolean)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  update private.customers set archived_at = case when p_archived then now() end, updated_at = now()
  where id = p_id and pharmacy_id = p_pharmacy_id;
  if not found then
    raise exception 'customer_not_found';
  end if;
end;
$$;

-- Only a customer with no movement is deleted; the others are archived.
create function public.delete_customer(p_pharmacy_id uuid, p_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if exists (select 1 from private.sale_payments p join private.customers c on c.id = p.customer_id
             where c.id = p_id and c.pharmacy_id = p_pharmacy_id)
     or exists (select 1 from private.customer_payments p where p.customer_id = p_id and p.pharmacy_id = p_pharmacy_id) then
    raise exception 'customer_has_movements';
  end if;
  delete from private.customers where id = p_id and pharmacy_id = p_pharmacy_id;
  if not found then
    raise exception 'customer_not_found';
  end if;
end;
$$;

-- A customer pays what he owes, all or part, with one of the five real methods.
-- Errors: viewer_read_only, credit_not_allowed, invalid_amount, invalid_payment, customer_not_found, nothing_due,
--   amount_too_high.
create function public.pay_customer(
  p_pharmacy_id uuid, p_key uuid, p_customer_id uuid, p_amount numeric, p_method text, p_reference text default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_reference text := nullif(btrim(coalesce(p_reference, '')), '');
  v_due numeric;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.can_credit(p_pharmacy_id) then
    raise exception 'credit_not_allowed';
  end if;
  if p_key is null or p_amount is null or p_amount <= 0 or p_amount > 100000000 or p_amount <> round(p_amount, 2) then
    raise exception 'invalid_amount';
  end if;
  if not exists (select 1 from private.payment_methods m where m.code = p_method and m.code <> 'credit' and m.active)
     or char_length(coalesce(v_reference, '')) > 60 then
    raise exception 'invalid_payment';
  end if;
  if not exists (select 1 from private.customers c where c.id = p_customer_id and c.pharmacy_id = p_pharmacy_id) then
    raise exception 'customer_not_found';
  end if;
  -- One payment at a time per customer: two phones cannot collect the same debt twice.
  perform pg_advisory_xact_lock(hashtext('customer:' || p_customer_id::text));
  if exists (select 1 from private.customer_payments p where p.group_key = p_key and p.pharmacy_id = p_pharmacy_id) then
    return jsonb_build_object('replayed', true);
  end if;
  v_due := private.customer_balance(p_customer_id);
  if v_due <= 0 then
    raise exception 'nothing_due';
  end if;
  if p_amount > v_due then
    raise exception 'amount_too_high';
  end if;
  insert into private.customer_payments (group_key, pharmacy_id, customer_id, method, amount, day, reference, created_by)
  values (p_key, p_pharmacy_id, p_customer_id, p_method, p_amount, private.today_nkc(), v_reference, (select auth.uid()));
  return jsonb_build_object('replayed', false, 'remaining', v_due - p_amount);
end;
$$;

-- Oldest first, the opening balance before everything; the running balance is after each row.
create function public.customer_statement(p_pharmacy_id uuid, p_customer_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_c private.customers;
  v_tz constant text := private.stats_time_zone();
begin
  perform private.assert_not_anonymous();
  perform private.assert_reads_customers(p_pharmacy_id);
  select * into v_c from private.customers where id = p_customer_id and pharmacy_id = p_pharmacy_id;
  if not found then
    raise exception 'customer_not_found';
  end if;
  return (
    with moves as (
      select 'sale'::text as kind, 1 as rank, (t.sold_at at time zone v_tz)::date as day, t.sold_at as at, p.amount as debit,
             0::numeric as credit, null::text as method, p.reference,
             (select string_agg(m.name || ' × ' || s.quantity, '، ' order by m.name)
              from private.sales s join public.medicines m on m.id = s.medicine_id
              where s.pharmacy_id = p_pharmacy_id and s.cart_id = t.id) as details,
             t.sold_by as by_id, p.id as seq
      from private.sale_payments p join private.sale_tickets t on t.id = p.ticket_id
      where p.customer_id = v_c.id
      union all
      select 'payment', 2, k.day, k.created_at, 0, k.amount, k.method, k.reference, null, k.created_by, k.id
      from private.customer_payments k where k.customer_id = v_c.id
    ),
    ordered as (select m.*, row_number() over (order by m.day, m.at, m.rank, m.seq) as n from moves m),
    run as (select o.*, v_c.opening_balance + sum(o.debit - o.credit) over (order by o.n) as balance from ordered o)
    select jsonb_build_object(
      'customer', jsonb_build_object('id', v_c.id, 'name', v_c.name, 'phone', v_c.phone, 'kind', v_c.kind,
                                     'credit_limit', v_c.credit_limit, 'note', v_c.note),
      'opening_balance', v_c.opening_balance,
      'opening_date', v_c.opening_date,
      'has_opening', v_c.opening_set_at is not null,
      'total_debit', coalesce((select sum(debit) from moves), 0),
      'total_credit', coalesce((select sum(credit) from moves), 0),
      'balance', private.customer_balance(v_c.id),
      'rows', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'kind', r.kind, 'day', r.day, 'debit', r.debit, 'credit', r.credit, 'method', r.method,
                 'reference', r.reference, 'details', r.details, 'balance', r.balance, 'counted', true,
                 'by', (select coalesce(nullif(full_name, ''), email) from public.profiles where id = r.by_id),
                 'before_opening', coalesce(r.kind = 'sale' and r.day < v_c.opening_date, false)
               ) order by r.n)
        from run r), '[]'::jsonb)));
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. Privileges
-- -----------------------------------------------------------------------------
revoke all on function public.set_credit_settings(uuid, boolean), public.list_customers(uuid),
  public.save_customer(uuid, uuid, text, text, text, numeric, text), public.set_customer_opening(uuid, uuid, numeric, date),
  public.archive_customer(uuid, uuid, boolean), public.delete_customer(uuid, uuid),
  public.pay_customer(uuid, uuid, uuid, numeric, text, text), public.customer_statement(uuid, uuid)
  from public, anon;
grant execute on function public.set_credit_settings(uuid, boolean), public.list_customers(uuid),
  public.save_customer(uuid, uuid, text, text, text, numeric, text), public.set_customer_opening(uuid, uuid, numeric, date),
  public.archive_customer(uuid, uuid, boolean), public.delete_customer(uuid, uuid),
  public.pay_customer(uuid, uuid, uuid, numeric, text, text), public.customer_statement(uuid, uuid)
  to authenticated;

notify pgrst, 'reload schema';
