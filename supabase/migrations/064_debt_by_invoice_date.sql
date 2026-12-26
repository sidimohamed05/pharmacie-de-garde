-- Dawaï — 064: what the opening balance already contains is never counted again.
-- Paste into the Supabase SQL Editor after 063, then run tests/064_debt_by_invoice_date_test.sql.
--
-- The rule is the date of the invoice: a supplier invoice (entered in Dawaï or read from GTI) dated on the opening
-- balance's date or before is kept for the record, whenever it is entered or uploaded. The date GTI exports
-- (« Date d'exigibilité ») is the invoice date: the pharmacy's file has no date after the day it was exported.
-- Payments, returns and sales on credit have a moment of their own: they are left out only when they are dated on the
-- balance's date or before AND were already recorded when the balance was typed.

-- -----------------------------------------------------------------------------
-- 1. What counts
-- -----------------------------------------------------------------------------
create function private.invoice_in_opening(i private.purchase_invoices)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from private.suppliers s
                 where s.id = i.supplier_id and s.opening_set_at is not null and i.invoice_date <= s.opening_date);
$$;

-- A payment, a return, a sale on credit: inside the balance only if it was known when the balance was typed.
create function private.entry_counted(p_day date, p_at timestamptz, p_date date, p_set_at timestamptz)
returns boolean
language sql immutable set search_path = ''
as $$
  select p_set_at is null or p_date is null or p_day > p_date or p_at >= p_set_at;
$$;

-- A cash invoice inside the balance was paid when it was bought: its payment does not lower the debt either.
create function private.payment_counted(p private.supplier_payments)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select case
    when i.id is not null and not private.invoice_in_opening(i) then true
    when i.id is not null and i.terms = 'cash' then false
    else private.entry_counted(p.day, p.created_at, s.opening_date, s.opening_set_at)
  end
  from private.suppliers s left join private.purchase_invoices i on i.id = p.invoice_id
  where s.id = p.supplier_id;
$$;

create function private.return_counted(r private.purchase_returns)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select case
    when not private.invoice_in_opening(i) then true
    when i.terms = 'cash' then false
    else private.entry_counted(r.day, r.created_at, s.opening_date, s.opening_set_at)
  end
  from private.purchase_invoices i join private.suppliers s on s.id = i.supplier_id
  where i.id = r.invoice_id;
$$;

create or replace function private.gti_counted(g private.gti_invoices, p_date date, p_set_at timestamptz)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select p_set_at is not null and p_date is not null and g.due_date > p_date and not private.gti_linked(g);
$$;

-- Nothing is owed « on » an invoice that is inside the opening balance: the balance is what is paid.
create or replace function private.invoice_outstanding(p_invoice_id uuid)
returns numeric
language sql stable security definer set search_path = ''
as $$
  select case when i.status <> 'approved' or private.invoice_in_opening(i) then 0 else
    i.total
    - coalesce((select sum(p.amount) from private.supplier_payments p where p.invoice_id = i.id), 0)
    - coalesce((select sum(r.debt_reduction) from private.purchase_returns r where r.invoice_id = i.id), 0)
  end
  from private.purchase_invoices i where i.id = p_invoice_id;
$$;

-- The opening balance and the GTI lines, less what was paid or returned against them.
create or replace function private.opening_outstanding(p_supplier_id uuid)
returns numeric
language sql stable security definer set search_path = ''
as $$
  select s.opening_balance + private.supplier_gti_due(s.id, null)
       - coalesce((select sum(p.amount) from private.supplier_payments p
                   left join private.purchase_invoices i on i.id = p.invoice_id
                   where p.supplier_id = s.id and (i.id is null or private.invoice_in_opening(i)) and private.payment_counted(p)), 0)
       - coalesce((select sum(r.debt_reduction) from private.purchase_returns r
                   join private.purchase_invoices i on i.id = r.invoice_id
                   where i.supplier_id = s.id and private.invoice_in_opening(i) and private.return_counted(r)), 0)
  from private.suppliers s where s.id = p_supplier_id;
$$;

create or replace function private.customer_balance(p_customer_id uuid)
returns numeric
language sql stable security definer set search_path = ''
as $$
  select c.opening_balance
       + coalesce((select sum(p.amount) from private.sale_payments p join private.sale_tickets t on t.id = p.ticket_id
                   where p.customer_id = c.id and private.entry_counted(
                     (t.sold_at at time zone private.stats_time_zone())::date, t.sold_at, c.opening_date, c.opening_set_at)), 0)
       + coalesce((select sum(g.amount) from private.gti_invoices g
                   where g.customer_id = c.id and private.gti_counted(g, c.opening_date, c.opening_set_at)), 0)
       - coalesce((select sum(k.amount) from private.customer_payments k
                   where k.customer_id = c.id and private.entry_counted(k.day, k.created_at, c.opening_date, c.opening_set_at)), 0)
  from private.customers c where c.id = p_customer_id;
$$;

revoke all on function private.invoice_in_opening(private.purchase_invoices),
  private.entry_counted(date, timestamptz, date, timestamptz), private.payment_counted(private.supplier_payments),
  private.return_counted(private.purchase_returns) from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 2. A return of an invoice bought on credit and inside the balance lowers the balance
-- -----------------------------------------------------------------------------
do $patch$
declare
  v_def text := pg_get_functiondef('public.return_purchase(uuid,uuid,uuid,jsonb,text,text)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, 'v_due := greatest(0, private.invoice_outstanding(v_inv.id));',
    'v_due := case when private.invoice_in_opening(v_inv) and v_inv.terms = ''credit''
                then greatest(0, private.opening_outstanding(v_inv.supplier_id))
                else greatest(0, private.invoice_outstanding(v_inv.id)) end;');
  if v_new = v_def then raise exception 'patch 064: return_purchase'; end if;
  execute v_new;

  v_def := pg_get_functiondef('public.get_purchase(uuid,uuid)'::regprocedure);
  v_new := replace(v_def, '''sees_costs'', v_costs,',
    '''sees_costs'', v_costs, ''in_opening'', v_money and private.invoice_in_opening(v_inv),');
  if v_new = v_def then raise exception 'patch 064: get_purchase'; end if;
  execute v_new;

  v_def := pg_get_functiondef('public.list_purchases(uuid,uuid,text,integer,integer)'::regprocedure);
  v_new := replace(v_def, '''outstanding'', case when v_money then private.invoice_outstanding(p.id) end,',
    '''outstanding'', case when v_money then private.invoice_outstanding(p.id) end,
                 ''in_opening'', v_money and exists (select 1 from private.purchase_invoices x
                                                    where x.id = p.id and private.invoice_in_opening(x)),');
  if v_new = v_def then raise exception 'patch 064: list_purchases'; end if;
  execute v_new;
end;
$patch$;

-- -----------------------------------------------------------------------------
-- 3. Statements and journal say which lines count
-- -----------------------------------------------------------------------------
create or replace function private.party_moves(p_pharmacy_id uuid)
returns table (
  key text, side text, party_id uuid, party text, kind text, source text, day date, at timestamptz, amount numeric,
  method text, by_id uuid, ref text, reference text, note text, details text, invoice_id uuid, due_date date, counted boolean
)
language sql stable security definer set search_path = ''
as $$
  select 'i:' || i.id, 'supplier', s.id, s.name, 'invoice', 'dawai', i.invoice_date, i.approved_at, i.total, null, i.approved_by,
         i.supplier_ref, i.reference, i.note,
         (select string_agg(coalesce(m.name, l.new_name) || ' × ' || l.quantity, '، ' order by l.position)
          from private.purchase_lines l left join public.medicines m on m.id = l.medicine_id where l.invoice_id = i.id),
         i.id, i.due_date, not private.invoice_in_opening(i)
  from private.purchase_invoices i join private.suppliers s on s.id = i.supplier_id
  where i.pharmacy_id = p_pharmacy_id and i.status = 'approved'
  union all
  select 'g:' || g.id, case when g.supplier_id is not null then 'supplier' else 'customer' end,
         coalesce(s.id, c.id), coalesce(s.name, c.name), 'invoice', 'gti', g.due_date, g.created_at, g.amount, null, y.user_id,
         g.code, null, null, g.gti_user, null, g.due_date,
         case when g.supplier_id is not null then private.gti_counted(g, s.opening_date, s.opening_set_at)
              else private.gti_counted(g, c.opening_date, c.opening_set_at) end
  from private.gti_invoices g
  left join private.suppliers s on s.id = g.supplier_id
  left join private.customers c on c.id = g.customer_id
  left join private.gti_syncs y on y.id = g.sync_id
  where g.pharmacy_id = p_pharmacy_id and not private.gti_linked(g)
  union all
  select 'p:' || p.group_key || case when private.payment_counted(p) then '' else ':x' end, 'supplier', s.id, s.name, 'payment', 'dawai', p.day, min(p.created_at), sum(p.amount), min(p.method),
         min(p.created_by::text)::uuid, string_agg(i.supplier_ref, '، ' order by p.id), min(p.reference), null, null,
         case when count(*) = 1 then min(p.invoice_id::text)::uuid end, null, private.payment_counted(p)
  from private.supplier_payments p
  join private.suppliers s on s.id = p.supplier_id
  left join private.purchase_invoices i on i.id = p.invoice_id
  where p.pharmacy_id = p_pharmacy_id
  group by p.group_key, p.day, s.id, s.name, private.payment_counted(p)
  union all
  select 'r:' || r.id, 'supplier', s.id, s.name, 'return', 'dawai', r.day, r.created_at, r.total,
         case when r.refund_amount > 0 then r.refund_method end, r.created_by, i.supplier_ref, null, r.note,
         (select string_agg(coalesce(m.name, l.new_name) || ' × ' || x.quantity, '، ' order by l.position)
          from private.purchase_return_lines x join private.purchase_lines l on l.id = x.line_id
          left join public.medicines m on m.id = l.medicine_id where x.return_id = r.id),
         i.id, null, private.return_counted(r)
  from private.purchase_returns r
  join private.purchase_invoices i on i.id = r.invoice_id
  join private.suppliers s on s.id = i.supplier_id
  where r.pharmacy_id = p_pharmacy_id
  union all
  select 's:' || p.id, 'customer', c.id, c.name, 'sale', 'dawai', (t.sold_at at time zone private.stats_time_zone())::date,
         t.sold_at, p.amount, 'credit', t.sold_by, null, p.reference, null,
         (select string_agg(m.name || ' × ' || x.quantity, '، ' order by m.name)
          from private.sales x join public.medicines m on m.id = x.medicine_id
          where x.pharmacy_id = p_pharmacy_id and x.cart_id = t.id),
         null, null,
         private.entry_counted((t.sold_at at time zone private.stats_time_zone())::date, t.sold_at, c.opening_date, c.opening_set_at)
  from private.sale_payments p
  join private.sale_tickets t on t.id = p.ticket_id
  join private.customers c on c.id = p.customer_id
  where t.pharmacy_id = p_pharmacy_id
  union all
  select 'c:' || k.id, 'customer', c.id, c.name, 'collection', 'dawai', k.day, k.created_at, k.amount, k.method, k.created_by,
         null, k.reference, null, null, null, null, private.entry_counted(k.day, k.created_at, c.opening_date, c.opening_set_at)
  from private.customer_payments k join private.customers c on c.id = k.customer_id
  where k.pharmacy_id = p_pharmacy_id
$$;

create or replace function public.supplier_statement(p_pharmacy_id uuid, p_supplier_id uuid)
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
             null::numeric as returned, null::numeric as refunded, 0::bigint as seq, not private.invoice_in_opening(i) as counted
      from private.purchase_invoices i where i.supplier_id = v_s.id and i.status = 'approved'
      union all
      select 'gti', g.due_date, 1, g.created_at, null, g.code, g.amount, 0, null, null, null, null, 0,
             private.gti_counted(g, v_s.opening_date, v_s.opening_set_at)
      from private.gti_invoices g where g.supplier_id = v_s.id and not private.gti_linked(g)
      union all
      select 'payment', p.day, 2, min(p.created_at), case when count(*) = 1 then min(p.invoice_id::text)::uuid end,
             case when count(*) = 1 then min(i.supplier_ref) end, 0, sum(p.amount), min(p.method), min(p.reference), null, null,
             min(p.id), private.payment_counted(p)
      from private.supplier_payments p
      left join private.purchase_invoices i on i.id = p.invoice_id
      where p.supplier_id = v_s.id
      group by p.group_key, p.day, private.payment_counted(p)
      union all
      select 'return', r.day, 3, r.created_at, i.id, i.supplier_ref, 0, r.debt_reduction, r.refund_method, null, r.total,
             r.refund_amount, 0, private.return_counted(r)
      from private.purchase_returns r join private.purchase_invoices i on i.id = r.invoice_id
      where i.supplier_id = v_s.id
    ),
    ordered as (
      select m.*, row_number() over (order by m.day, m.rank, m.at, m.seq, m.ref, m.invoice_id) as n from moves m
    ),
    run as (
      select o.*, v_s.opening_balance + sum(case when o.counted then o.debit - o.credit else 0 end) over (order by o.n) as balance
      from ordered o
    )
    select jsonb_build_object(
      'supplier', jsonb_build_object('id', v_s.id, 'name', v_s.name, 'customer_no', v_s.customer_no, 'rep_name', v_s.rep_name,
                                     'phone', v_s.phone, 'other_phones', to_jsonb(v_s.other_phones), 'address', v_s.address),
      'opening_balance', v_s.opening_balance,
      'opening_date', v_s.opening_date,
      'has_opening', v_s.opening_set_at is not null,
      'gti_lines', (select count(*) from private.gti_invoices g where g.supplier_id = v_s.id),
      'total_debit', coalesce((select sum(debit) from moves where counted), 0),
      'total_credit', coalesce((select sum(credit) from moves where counted), 0),
      'balance', private.supplier_debt(v_s.id),
      'rows', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'kind', r.kind, 'day', r.day, 'invoice_id', r.invoice_id, 'ref', r.ref, 'debit', r.debit, 'credit', r.credit,
                 'method', r.method, 'reference', r.reference, 'returned', r.returned, 'refunded', r.refunded,
                 'balance', r.balance, 'counted', r.counted
               ) order by r.n)
        from run r), '[]'::jsonb)));
end;
$$;

create or replace function public.customer_statement(p_pharmacy_id uuid, p_customer_id uuid)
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
             0::numeric as credit, null::text as method, p.reference, null::text as ref,
             (select string_agg(m.name || ' × ' || s.quantity, '، ' order by m.name)
              from private.sales s join public.medicines m on m.id = s.medicine_id
              where s.pharmacy_id = p_pharmacy_id and s.cart_id = t.id) as details,
             t.sold_by as by_id, p.id as seq,
             private.entry_counted((t.sold_at at time zone v_tz)::date, t.sold_at, v_c.opening_date, v_c.opening_set_at) as counted
      from private.sale_payments p join private.sale_tickets t on t.id = p.ticket_id
      where p.customer_id = v_c.id
      union all
      select 'gti', 1, g.due_date, g.created_at, g.amount, 0, null, null, g.code, null, s.user_id, 0,
             private.gti_counted(g, v_c.opening_date, v_c.opening_set_at)
      from private.gti_invoices g left join private.gti_syncs s on s.id = g.sync_id
      where g.customer_id = v_c.id and not private.gti_linked(g)
      union all
      select 'payment', 2, k.day, k.created_at, 0, k.amount, k.method, k.reference, null, null, k.created_by, k.id,
             private.entry_counted(k.day, k.created_at, v_c.opening_date, v_c.opening_set_at)
      from private.customer_payments k where k.customer_id = v_c.id
    ),
    ordered as (select m.*, row_number() over (order by m.day, m.at, m.rank, m.seq, m.ref) as n from moves m),
    run as (
      select o.*, v_c.opening_balance + sum(case when o.counted then o.debit - o.credit else 0 end) over (order by o.n) as balance
      from ordered o
    )
    select jsonb_build_object(
      'customer', jsonb_build_object('id', v_c.id, 'name', v_c.name, 'phone', v_c.phone, 'kind', v_c.kind,
                                     'credit_limit', v_c.credit_limit, 'note', v_c.note),
      'opening_balance', v_c.opening_balance,
      'opening_date', v_c.opening_date,
      'has_opening', v_c.opening_set_at is not null,
      'gti_lines', (select count(*) from private.gti_invoices g where g.customer_id = v_c.id),
      'total_debit', coalesce((select sum(debit) from moves where counted), 0),
      'total_credit', coalesce((select sum(credit) from moves where counted), 0),
      'balance', private.customer_balance(v_c.id),
      'rows', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'kind', r.kind, 'day', r.day, 'debit', r.debit, 'credit', r.credit, 'method', r.method,
                 'reference', r.reference, 'ref', r.ref, 'details', r.details, 'balance', r.balance, 'counted', r.counted,
                 'by', (select coalesce(nullif(full_name, ''), email) from public.profiles where id = r.by_id)
               ) order by r.n)
        from run r), '[]'::jsonb)));
end;
$$;

notify pgrst, 'reload schema';
