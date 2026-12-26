-- =============================================================================
-- Dawaï — 061_supplier_statement_invoice_details
--   1. Margin rule: default threshold 200, default rounding to the NEAREST ouguiya; the rounding method is a setting
--      (nearest / up5 / up10 / none), global and per pharmacy, like the threshold and the two rates.
--   2. Supplier: customer number, commercial representative, several phones, default payment terms.
--   3. Opening balance of a supplier (dated), payable; account statement with a running balance.
--   4. Line discount (percent or amount). cost_total stays what the line really costs (after its discount).
--   5. Invoice: optional reference; the entry date is returned.
--   6. Photos of the paper invoice: private bucket 'purchase-invoices', <pharmacy>/<invoice>/<file>.jpg
-- Current stock prices are not touched. Run once, as a whole, after 060.
-- Then supabase/tests/061_supplier_statement_invoice_details_test.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Margin rule
-- -----------------------------------------------------------------------------
alter table private.pricing_settings
  add column rounding_mode text not null default 'nearest' check (rounding_mode in ('nearest', 'up5', 'up10', 'none'));
alter table private.pricing_settings drop column rounding;
alter table private.pricing_settings alter column threshold set default 200;
update private.pricing_settings set threshold = 200, rounding_mode = 'nearest', updated_at = now() where true;

alter table private.pharmacy_pricing
  add column threshold numeric(12, 2) check (threshold is null or (threshold > 0 and threshold <= 100000000)),
  add column rounding_mode text check (rounding_mode is null or rounding_mode in ('nearest', 'up5', 'up10', 'none'));

-- 'rounding' (a number) stays in the answer for the apps already installed.
create or replace function private.pricing_rules(p_pharmacy_id uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'threshold', coalesce(pp.threshold, s.threshold),
    'low_rate', coalesce(pp.low_rate, s.low_rate),
    'high_rate', coalesce(pp.high_rate, s.high_rate),
    'rounding_mode', coalesce(pp.rounding_mode, s.rounding_mode),
    'rounding', case coalesce(pp.rounding_mode, s.rounding_mode) when 'up5' then 5 when 'up10' then 10 when 'nearest' then 1 else 0 end,
    'default_threshold', s.threshold,
    'default_low_rate', s.low_rate,
    'default_high_rate', s.high_rate,
    'default_rounding_mode', s.rounding_mode,
    'custom', pp.pharmacy_id is not null)
  from private.pricing_settings s
  left join private.pharmacy_pricing pp on pp.pharmacy_id = p_pharmacy_id;
$$;

create or replace function private.suggest_sale_price(p_pharmacy_id uuid, p_purchase numeric)
returns numeric
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_rules jsonb := private.pricing_rules(p_pharmacy_id);
  v_mode text := v_rules ->> 'rounding_mode';
  v_rate numeric;
  v_raw numeric;
  v_price numeric;
begin
  if p_purchase is null or p_purchase <= 0 then
    return null;
  end if;
  v_rate := case when p_purchase < (v_rules ->> 'threshold')::numeric
                 then (v_rules ->> 'low_rate')::numeric else (v_rules ->> 'high_rate')::numeric end;
  v_raw := p_purchase * (100 + v_rate) / 100;
  v_price := case v_mode
    -- A price under half an ouguiya would round to 0: kept at 1.
    when 'nearest' then greatest(1, round(v_raw))
    when 'up5' then ceil(v_raw / 5) * 5
    when 'up10' then ceil(v_raw / 10) * 10
    else ceil(v_raw * 100) / 100 end;
  return case when private.valid_sale_price(v_price) then v_price else null end;
end;
$$;

drop function public.set_pharmacy_pricing(uuid, numeric, numeric);
drop function private.set_pharmacy_pricing(uuid, numeric, numeric);
drop function public.admin_set_pricing(numeric, numeric, numeric, numeric);
drop function private.admin_set_pricing(numeric, numeric, numeric, numeric);

-- Owner / co-owner: the pharmacy's own values (null = back to the general one).
create function private.set_pharmacy_pricing(p_pharmacy_id uuid, p_low_rate numeric, p_high_rate numeric, p_threshold numeric, p_rounding_mode text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_before jsonb;
begin
  perform private.assert_paid_owner(p_pharmacy_id);
  v_before := private.pricing_rules(p_pharmacy_id);
  if (p_low_rate is not null and (p_low_rate < 0 or p_low_rate > 500 or p_low_rate <> round(p_low_rate, 2)))
     or (p_high_rate is not null and (p_high_rate < 0 or p_high_rate > 500 or p_high_rate <> round(p_high_rate, 2)))
     or (p_threshold is not null and (p_threshold <= 0 or p_threshold > 100000000 or p_threshold <> round(p_threshold, 2)))
     or (p_rounding_mode is not null and p_rounding_mode not in ('nearest', 'up5', 'up10', 'none')) then
    raise exception 'invalid_rate';
  end if;
  if num_nonnulls(p_low_rate, p_high_rate, p_threshold, p_rounding_mode) = 0 then
    delete from private.pharmacy_pricing where pharmacy_id = p_pharmacy_id;
  else
    insert into private.pharmacy_pricing (pharmacy_id, low_rate, high_rate, threshold, rounding_mode, updated_by)
    values (p_pharmacy_id, p_low_rate, p_high_rate, p_threshold, p_rounding_mode, (select auth.uid()))
    on conflict (pharmacy_id) do update
      set low_rate = excluded.low_rate, high_rate = excluded.high_rate, threshold = excluded.threshold,
          rounding_mode = excluded.rounding_mode, updated_at = now(), updated_by = excluded.updated_by;
  end if;
  insert into private.pricing_log (scope, pharmacy_id, user_id, before, after)
  values ('pharmacy', p_pharmacy_id, (select auth.uid()), v_before, private.pricing_rules(p_pharmacy_id));
  return private.pricing_rules(p_pharmacy_id);
end;
$$;

create function private.admin_set_pricing(p_threshold numeric, p_low_rate numeric, p_high_rate numeric, p_rounding_mode text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_before jsonb := private.pricing_rules(null);
begin
  perform private.assert_admin();
  if p_threshold is null or p_threshold <= 0 or p_threshold > 100000000 or p_threshold <> round(p_threshold, 2)
     or p_low_rate is null or p_low_rate < 0 or p_low_rate > 500 or p_low_rate <> round(p_low_rate, 2)
     or p_high_rate is null or p_high_rate < 0 or p_high_rate > 500 or p_high_rate <> round(p_high_rate, 2)
     or p_rounding_mode is null or p_rounding_mode not in ('nearest', 'up5', 'up10', 'none') then
    raise exception 'invalid_rate';
  end if;
  update private.pricing_settings
  set threshold = p_threshold, low_rate = p_low_rate, high_rate = p_high_rate, rounding_mode = p_rounding_mode,
      updated_at = now(), updated_by = (select auth.uid())
  where true;
  perform private.log_admin('pricing_defaults', null, 'global',
    jsonb_build_object('before', v_before, 'after', private.pricing_rules(null)));
  insert into private.pricing_log (scope, user_id, before, after)
  values ('global', (select auth.uid()), v_before, private.pricing_rules(null));
  return private.pricing_rules(null);
end;
$$;

-- The defaults let an app not yet updated keep saving the two rates.
create function public.set_pharmacy_pricing(
  p_pharmacy_id uuid, p_low_rate numeric, p_high_rate numeric, p_threshold numeric default null, p_rounding_mode text default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.set_pharmacy_pricing(p_pharmacy_id, p_low_rate, p_high_rate, p_threshold, p_rounding_mode); end; $$;

create function public.admin_set_pricing(p_threshold numeric, p_low_rate numeric, p_high_rate numeric, p_rounding_mode text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.admin_set_pricing(p_threshold, p_low_rate, p_high_rate, p_rounding_mode); end; $$;

revoke all on function private.set_pharmacy_pricing(uuid, numeric, numeric, numeric, text), private.admin_set_pricing(numeric, numeric, numeric, text)
  from public, anon, authenticated;
revoke all on function public.set_pharmacy_pricing(uuid, numeric, numeric, numeric, text), public.admin_set_pricing(numeric, numeric, numeric, text)
  from public, anon;
grant execute on function public.set_pharmacy_pricing(uuid, numeric, numeric, numeric, text), public.admin_set_pricing(numeric, numeric, numeric, text)
  to authenticated;

-- -----------------------------------------------------------------------------
-- 2. Supplier
-- -----------------------------------------------------------------------------
alter table private.suppliers
  add column customer_no text check (customer_no is null or char_length(customer_no) <= 40),
  add column rep_name text check (rep_name is null or char_length(rep_name) <= 120),
  add column other_phones text[] not null default '{}' check (cardinality(other_phones) <= 5),
  add column terms text not null default 'cash' check (terms in ('cash', 'credit')),
  add column credit_days integer check (credit_days is null or credit_days between 1 and 365),
  add column opening_balance numeric(14, 2) not null default 0 check (opening_balance >= 0 and opening_balance <= 100000000),
  add column opening_date date,
  add constraint suppliers_credit_days check (terms = 'cash' or credit_days is not null),
  add constraint suppliers_opening_date check (opening_balance = 0 or opening_date is not null);

-- A payment without an invoice pays the opening balance.
alter table private.supplier_payments alter column invoice_id drop not null;

create function private.opening_outstanding(p_supplier_id uuid)
returns numeric
language sql stable security definer set search_path = ''
as $$
  select s.opening_balance
       - coalesce((select sum(p.amount) from private.supplier_payments p where p.supplier_id = s.id and p.invoice_id is null), 0)
  from private.suppliers s where s.id = p_supplier_id;
$$;

-- Everything still owed to a supplier.
create function private.supplier_debt(p_supplier_id uuid)
returns numeric
language sql stable security definer set search_path = ''
as $$
  select private.opening_outstanding(p_supplier_id)
       + coalesce((select sum(private.invoice_outstanding(i.id)) from private.purchase_invoices i
                   where i.supplier_id = p_supplier_id and i.status = 'approved'), 0);
$$;

revoke all on function private.opening_outstanding(uuid), private.supplier_debt(uuid) from public, anon, authenticated;

drop function public.save_supplier(uuid, uuid, text, text, text, text, text);
-- p_id null = new. In the new fields null = leave as it is, '' (or an empty list) = clear.
-- Errors: not_member, viewer_read_only, not_owner (changing), supplier_not_found, supplier_exists,
--   invalid_supplier_name, invalid_input, invalid_terms.
create function public.save_supplier(
  p_pharmacy_id uuid, p_id uuid, p_name text, p_phone text default null, p_address text default null,
  p_bank_account text default null, p_note text default null, p_customer_no text default null, p_rep_name text default null,
  p_other_phones text[] default null, p_terms text default null, p_credit_days integer default null
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_name text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
  v_phone text := nullif(btrim(coalesce(p_phone, '')), '');
  v_address text := nullif(btrim(coalesce(p_address, '')), '');
  v_bank text := nullif(btrim(coalesce(p_bank_account, '')), '');
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_customer text := nullif(btrim(coalesce(p_customer_no, '')), '');
  v_rep text := nullif(btrim(coalesce(p_rep_name, '')), '');
  v_phones text[];
  v_id uuid;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if p_id is not null and not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_other_phones is not null then
    select coalesce(array_agg(btrim(x.p) order by x.i), '{}') into v_phones
    from unnest(p_other_phones) with ordinality as x(p, i) where btrim(coalesce(x.p, '')) <> '';
  end if;
  if char_length(v_name) not between 2 and 120 then
    raise exception 'invalid_supplier_name';
  end if;
  if char_length(coalesce(v_phone, '')) > 40 or char_length(coalesce(v_address, '')) > 200
     or char_length(coalesce(v_bank, '')) > 80 or char_length(coalesce(v_note, '')) > 300
     or char_length(coalesce(v_customer, '')) > 40 or char_length(coalesce(v_rep, '')) > 120
     or cardinality(v_phones) > 5 or exists (select 1 from unnest(v_phones) as x(p) where char_length(x.p) > 40) then
    raise exception 'invalid_input';
  end if;
  if p_terms is not null and (p_terms not in ('cash', 'credit') or (p_terms = 'credit' and coalesce(p_credit_days, 0) not between 1 and 365)) then
    raise exception 'invalid_terms';
  end if;
  if exists (select 1 from private.suppliers s where s.pharmacy_id = p_pharmacy_id
             and s.name_key = private.supplier_key(v_name) and s.id is distinct from p_id) then
    raise exception 'supplier_exists';
  end if;
  if p_id is null then
    insert into private.suppliers (pharmacy_id, name, name_key, phone, address, bank_account, note, customer_no, rep_name,
                                   other_phones, terms, credit_days, created_by)
    values (p_pharmacy_id, v_name, private.supplier_key(v_name), v_phone, v_address,
            case when private.is_owner(p_pharmacy_id) then v_bank end, v_note, v_customer, v_rep,
            coalesce(v_phones, '{}'), coalesce(p_terms, 'cash'), case when p_terms = 'credit' then p_credit_days end, v_uid)
    returning id into v_id;
  else
    update private.suppliers
    set name = v_name, name_key = private.supplier_key(v_name), phone = v_phone, address = v_address, bank_account = v_bank,
        note = v_note,
        customer_no = case when p_customer_no is null then customer_no else v_customer end,
        rep_name = case when p_rep_name is null then rep_name else v_rep end,
        other_phones = coalesce(v_phones, other_phones),
        terms = coalesce(p_terms, terms),
        credit_days = case when p_terms is null then credit_days when p_terms = 'credit' then p_credit_days end,
        updated_at = now()
    where id = p_id and pharmacy_id = p_pharmacy_id
    returning id into v_id;
    if v_id is null then
      raise exception 'supplier_not_found';
    end if;
  end if;
  return v_id;
exception
  when unique_violation then
    raise exception 'supplier_exists';
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. Opening balance and statement
-- -----------------------------------------------------------------------------
-- What the pharmacy already owed when it started. 0 removes it. Errors: not_owner, supplier_not_found, invalid_amount,
-- invalid_date, opening_below_paid.
create function public.set_supplier_opening(p_pharmacy_id uuid, p_supplier_id uuid, p_amount numeric, p_date date)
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
  if p_amount > 0 and (p_date is null or p_date > private.today_nkc() or p_date < date '2000-01-01') then
    raise exception 'invalid_date';
  end if;
  perform pg_advisory_xact_lock(hashtext('supplier:' || p_supplier_id::text));
  if not exists (select 1 from private.suppliers s where s.id = p_supplier_id and s.pharmacy_id = p_pharmacy_id) then
    raise exception 'supplier_not_found';
  end if;
  if p_amount < coalesce((select sum(p.amount) from private.supplier_payments p
                          where p.supplier_id = p_supplier_id and p.invoice_id is null), 0) then
    raise exception 'opening_below_paid';
  end if;
  update private.suppliers
  set opening_balance = p_amount, opening_date = case when p_amount > 0 then p_date end, updated_at = now()
  where id = p_supplier_id and pharmacy_id = p_pharmacy_id;
end;
$$;

-- Owner, co-owner, viewer. Oldest first, the opening balance before everything; the running balance is after each row.
-- An invoice raises it, a payment and the part of a return that lowered the debt reduce it.
create function public.supplier_statement(p_pharmacy_id uuid, p_supplier_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_s private.suppliers;
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_owner_data(p_pharmacy_id);
  select * into v_s from private.suppliers where id = p_supplier_id and pharmacy_id = p_pharmacy_id;
  if not found then
    raise exception 'supplier_not_found';
  end if;
  return (
    with moves as (
      select 'invoice'::text as kind, i.invoice_date as day, 1 as rank, i.approved_at as at, i.id as invoice_id,
             i.supplier_ref as ref, i.total as debit, 0::numeric as credit, null::text as method, null::text as reference,
             null::numeric as returned, null::numeric as refunded, 0::bigint as seq
      from private.purchase_invoices i where i.supplier_id = v_s.id and i.status = 'approved'
      union all
      select 'payment', p.day, 2, min(p.created_at), case when count(*) = 1 then min(p.invoice_id::text)::uuid end,
             case when count(*) = 1 then min(i.supplier_ref) end, 0, sum(p.amount), min(p.method), min(p.reference), null, null, min(p.id)
      from private.supplier_payments p
      left join private.purchase_invoices i on i.id = p.invoice_id
      where p.supplier_id = v_s.id
      group by p.group_key, p.day
      union all
      select 'return', r.day, 3, r.created_at, i.id, i.supplier_ref, 0, r.debt_reduction, r.refund_method, null, r.total, r.refund_amount, 0
      from private.purchase_returns r join private.purchase_invoices i on i.id = r.invoice_id
      where i.supplier_id = v_s.id
    ),
    ordered as (
      select m.*, row_number() over (order by m.day, m.rank, m.at, m.seq, m.invoice_id) as n from moves m
    ),
    run as (
      select o.*, v_s.opening_balance + sum(o.debit - o.credit) over (order by o.n) as balance from ordered o
    )
    select jsonb_build_object(
      'supplier', jsonb_build_object('id', v_s.id, 'name', v_s.name, 'customer_no', v_s.customer_no, 'rep_name', v_s.rep_name,
                                     'phone', v_s.phone, 'other_phones', to_jsonb(v_s.other_phones), 'address', v_s.address),
      'opening_balance', v_s.opening_balance,
      'opening_date', v_s.opening_date,
      'total_debit', coalesce((select sum(debit) from moves), 0),
      'total_credit', coalesce((select sum(credit) from moves), 0),
      'balance', private.supplier_debt(v_s.id),
      'rows', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'kind', r.kind, 'day', r.day, 'invoice_id', r.invoice_id, 'ref', r.ref, 'debit', r.debit, 'credit', r.credit,
                 'method', r.method, 'reference', r.reference, 'returned', r.returned, 'refunded', r.refunded, 'balance', r.balance,
                 -- Dated before the opening balance: probably already counted in it.
                 'before_opening', coalesce(r.kind = 'invoice' and r.day < v_s.opening_date, false)
               ) order by r.n)
        from run r), '[]'::jsonb)));
end;
$$;

-- list_suppliers: the new fields, and the debt includes the opening balance.
do $patch$
declare
  v_def text := pg_get_functiondef('public.list_suppliers(uuid)'::regprocedure);
  v_start integer;
  v_end integer;
begin
  if position('''archived''' in v_def) = 0 then
    raise exception 'patch 061: list_suppliers not as expected';
  end if;
  v_def := replace(v_def, '''archived''',
    '''customer_no'', s.customer_no, ''rep_name'', s.rep_name, ''other_phones'', to_jsonb(s.other_phones),
           ''terms'', s.terms, ''credit_days'', s.credit_days,
           ''opening_balance'', case when private.can_see_profit(p_pharmacy_id) then s.opening_balance end,
           ''opening_date'', case when private.can_see_profit(p_pharmacy_id) then s.opening_date end,
           ''archived''');
  v_start := position('''debt''' in v_def);
  v_end := position('''last_invoice''' in v_def);
  if v_start = 0 or v_end <= v_start then
    raise exception 'patch 061: list_suppliers debt not found';
  end if;
  v_def := left(v_def, v_start - 1)
    || '''debt'', case when private.can_see_profit(p_pharmacy_id) then private.supplier_debt(s.id) end,
           '
    || substr(v_def, v_end);
  execute v_def;
end;
$patch$;

-- purchase_stats: the debt includes the opening balances.
do $patch$
declare
  v_def text := pg_get_functiondef('public.purchase_stats(uuid,date,date)'::regprocedure);
  v_start integer := position('''debt''' in v_def);
  v_end integer := position('''stock_value''' in v_def);
begin
  if v_start = 0 or v_end <= v_start then
    raise exception 'patch 061: purchase_stats not changed';
  end if;
  v_def := left(v_def, v_start - 1)
    || '''debt'', coalesce((select sum(private.supplier_debt(s.id)) from private.suppliers s where s.pharmacy_id = p_pharmacy_id), 0),
      '
    || substr(v_def, v_end);
  execute v_def;
end;
$patch$;

-- pay_supplier: without an invoice, the opening balance (the oldest debt) is paid first.
create or replace function public.pay_supplier(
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
  v_opening numeric := 0;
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
  if p_invoice_id is null then
    v_opening := greatest(0, private.opening_outstanding(p_supplier_id));
  end if;
  select v_opening + coalesce(sum(private.invoice_outstanding(i.id)), 0) into v_due
  from private.purchase_invoices i
  where i.supplier_id = p_supplier_id and i.status = 'approved' and (p_invoice_id is null or i.id = p_invoice_id);
  if v_due <= 0 then
    raise exception 'nothing_due';
  end if;
  if p_amount > v_due then
    raise exception 'amount_too_high';
  end if;
  v_left := p_amount;
  if v_opening > 0 then
    v_part := least(v_left, v_opening);
    insert into private.supplier_payments (group_key, pharmacy_id, supplier_id, invoice_id, method, amount, day, reference, created_by)
    values (p_key, p_pharmacy_id, p_supplier_id, null, p_method, v_part, private.today_nkc(), v_reference, v_uid);
    v_left := v_left - v_part;
  end if;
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

-- A supplier with an opening balance partly paid is not deleted either.
do $patch$
declare
  v_def text := pg_get_functiondef('public.delete_supplier(uuid,uuid)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, 'delete from private.suppliers where',
    'if exists (select 1 from private.supplier_payments where supplier_id = p_id and pharmacy_id = p_pharmacy_id) then
    raise exception ''supplier_has_payments'';
  end if;
  delete from private.suppliers where');
  if v_new = v_def then
    raise exception 'patch 061: delete_supplier not changed';
  end if;
  execute v_new;
end;
$patch$;

-- -----------------------------------------------------------------------------
-- 4 + 5. Invoice lines and header
-- -----------------------------------------------------------------------------
alter table private.purchase_invoices add column reference text check (reference is null or char_length(reference) <= 60);
-- gross_total: quantity × price as written on the paper; cost_total: the same minus the line's discount.
alter table private.purchase_lines
  add column gross_total numeric(14, 2) check (gross_total is null or (gross_total >= 0 and gross_total <= 100000000)),
  add column discount_kind text check (discount_kind is null or discount_kind in ('percent', 'amount')),
  add column discount_value numeric(14, 2) check (discount_value is null or discount_value >= 0),
  add constraint purchase_lines_discount check ((discount_kind is null) = (discount_value is null));
update private.purchase_lines set gross_total = cost_total where cost_total is not null;

-- save_purchase_draft: patched where it reads and writes. An app not yet updated sends no discount: cost_total is then
-- the gross of the line, and its reference is kept.
do $patch$
declare
  v_def text := pg_get_functiondef('public.save_purchase_draft(uuid,jsonb)'::regprocedure);
  v_error text := 'patch 061: save_purchase_draft not changed';
  v_new text;
begin
  -- declarations
  v_new := replace(v_def, 'v_old_costs jsonb;', 'v_old_costs jsonb;
  v_reference text := nullif(btrim(coalesce(p_invoice ->> ''reference'', '''')), '''');
  v_kind text;
  v_value numeric;
  v_gross numeric;');
  if v_new = v_def then raise exception '%', v_error; end if;
  v_def := v_new;
  v_new := replace(v_def, 'if v_ref = '''' or char_length(v_ref) > 60 then',
    'if char_length(coalesce(v_reference, '''')) > 60 then
    raise exception ''invalid_input'';
  end if;
  if v_ref = '''' or char_length(v_ref) > 60 then');
  if v_new = v_def then raise exception '%', v_error; end if;
  v_def := v_new;
  -- what a worker who may not set prices keeps
  v_new := replace(v_def, 'jsonb_object_agg(l.id, l.cost_total)',
    'jsonb_object_agg(l.id, jsonb_build_object(''gross'', l.gross_total, ''cost'', l.cost_total, ''kind'', l.discount_kind, ''value'', l.discount_value))');
  if v_new = v_def then raise exception '%', v_error; end if;
  v_def := v_new;
  -- header
  v_new := replace(v_def, 'note = v_note, version = version + 1',
    'note = v_note, reference = case when p_invoice ? ''reference'' then v_reference else reference end, version = version + 1');
  if v_new = v_def then raise exception '%', v_error; end if;
  v_def := v_new;
  v_new := replace(v_def, 'discount, note, created_by)', 'discount, note, reference, created_by)');
  v_new := replace(v_new, 'v_discount, v_note, v_uid);', 'v_discount, v_note, v_reference, v_uid);');
  if v_new = v_def then raise exception '%', v_error; end if;
  v_def := v_new;
  -- the line's price and discount
  v_new := replace(v_def, 'v_cost := case when v_costs then private.purchase_amount(v_line ->> ''cost_total'', 100000000, ''invalid_cost'')
                     else (v_old_costs ->> v_line_id::text)::numeric end;',
    'if v_costs then
        v_gross := private.purchase_amount(v_line ->> ''cost_total'', 100000000, ''invalid_cost'');
        v_kind := nullif(v_line ->> ''discount_kind'', '''');
        v_value := private.purchase_amount(v_line ->> ''discount_value'', 100000000, ''invalid_discount'');
        if coalesce(v_value, 0) = 0 or v_gross is null then
          v_kind := null;
          v_value := null;
          v_cost := v_gross;
        elsif v_kind = ''percent'' and v_value <= 100 then
          v_cost := v_gross - round(v_gross * v_value / 100, 2);
        elsif v_kind = ''amount'' and v_value <= v_gross then
          v_cost := v_gross - v_value;
        else
          raise exception ''invalid_discount'';
        end if;
      else
        v_gross := (v_old_costs -> v_line_id::text ->> ''gross'')::numeric;
        v_cost := (v_old_costs -> v_line_id::text ->> ''cost'')::numeric;
        v_kind := v_old_costs -> v_line_id::text ->> ''kind'';
        v_value := (v_old_costs -> v_line_id::text ->> ''value'')::numeric;
      end if;');
  if v_new = v_def then raise exception '%', v_error; end if;
  v_def := v_new;
  v_new := replace(v_def, 'cost_total, sale_price, expires_on, batch_no)', 'cost_total, sale_price, expires_on, batch_no, gross_total, discount_kind, discount_value)');
  v_new := replace(v_new, 'v_cost, v_sale, v_expiry, v_batch);', 'v_cost, v_sale, v_expiry, v_batch, v_gross, v_kind, v_value);');
  if v_new = v_def then raise exception '%', v_error; end if;
  execute v_new;
end;
$patch$;

do $patch$
declare
  v_def text := pg_get_functiondef('public.get_purchase(uuid,uuid)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, '''note'', v_inv.note,', '''note'', v_inv.note, ''reference'', v_inv.reference, ''created_at'', v_inv.created_at,');
  if v_new = v_def then raise exception 'patch 061: get_purchase header not changed'; end if;
  v_def := v_new;
  v_new := replace(v_def, '''cost_total'', case when v_costs then l.cost_total end,',
    '''cost_total'', case when v_costs then l.cost_total end,
               ''gross_total'', case when v_costs then l.gross_total end,
               ''discount_kind'', case when v_costs then l.discount_kind end,
               ''discount_value'', case when v_costs then l.discount_value end,');
  if v_new = v_def then raise exception 'patch 061: get_purchase lines not changed'; end if;
  execute v_new;
end;
$patch$;

-- -----------------------------------------------------------------------------
-- 6. Photos of the paper invoice
-- -----------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('purchase-invoices', 'purchase-invoices', false, 4194304, array['image/jpeg'])
on conflict (id) do update
set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- p_action: 'read' (owner, co-owner, viewer, a worker allowed to approve), 'add' (the same without the viewer, 10
-- photos at most), 'remove' (owner / co-owner; an allowed worker while the invoice is a draft).
create function private.invoice_file_allowed(p_name text, p_action text)
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_pharmacy uuid;
  v_invoice uuid;
  v_status text;
begin
  if coalesce(p_name, '') !~ '^[0-9a-f-]{36}/[0-9a-f-]{36}/[0-9a-f-]{36}\.jpg$' then
    return false;
  end if;
  v_pharmacy := split_part(p_name, '/', 1)::uuid;
  v_invoice := split_part(p_name, '/', 2)::uuid;
  select i.status into v_status from private.purchase_invoices i where i.id = v_invoice and i.pharmacy_id = v_pharmacy;
  if not found or not private.is_member(v_pharmacy) or not private.pharmacy_has_paid_access(v_pharmacy) then
    return false;
  end if;
  if p_action = 'read' then
    return private.can_see_profit(v_pharmacy) or private.can_approve_purchases(v_pharmacy);
  end if;
  if private.is_viewer(v_pharmacy) or not private.can_approve_purchases(v_pharmacy) then
    return false;
  end if;
  if p_action = 'add' then
    return (select count(*) from storage.objects o
            where o.bucket_id = 'purchase-invoices' and o.name like v_pharmacy::text || '/' || v_invoice::text || '/%') < 10;
  end if;
  return p_action = 'remove' and (private.is_owner(v_pharmacy) or v_status = 'draft');
end;
$$;
revoke all on function private.invoice_file_allowed(text, text) from public, anon;
grant execute on function private.invoice_file_allowed(text, text) to authenticated;

create policy purchase_invoices_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'purchase-invoices' and private.invoice_file_allowed(name, 'add'));
create policy purchase_invoices_select on storage.objects
  for select to authenticated
  using (bucket_id = 'purchase-invoices' and private.invoice_file_allowed(name, 'read'));
create policy purchase_invoices_delete on storage.objects
  for delete to authenticated
  using (bucket_id = 'purchase-invoices' and private.invoice_file_allowed(name, 'remove'));

-- -----------------------------------------------------------------------------
-- 7. Privileges
-- -----------------------------------------------------------------------------
revoke all on function public.save_supplier(uuid, uuid, text, text, text, text, text, text, text, text[], text, integer),
  public.set_supplier_opening(uuid, uuid, numeric, date), public.supplier_statement(uuid, uuid)
  from public, anon;
grant execute on function public.save_supplier(uuid, uuid, text, text, text, text, text, text, text, text[], text, integer),
  public.set_supplier_opening(uuid, uuid, numeric, date), public.supplier_statement(uuid, uuid)
  to authenticated;

notify pgrst, 'reload schema';
