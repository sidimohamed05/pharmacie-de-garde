-- =============================================================================
-- Dawaï — 063_gti_dues_ledger
--   1. Upload of GTI's « Suivi des Paies »: each name is classified once (supplier / customer / ignored), each line is
--      an invoice keyed by (party, Code): added or updated, never twice. The stock is not touched. Undo during 24 h.
--      A line is history of invoices, not a debt: it enters the debt only once the party has an opening balance, when
--      it is not older than that date and was not already known on it. A line matching an invoice entered in Dawaï is
--      linked to it and counts once.
--   2. The journal of money movements with suppliers and customers, and its summary.
--   3. The last supplier and purchase price of a medicine.
-- Run once, as a whole, after 062. Then supabase/tests/063_gti_dues_ledger_test.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Tables
-- -----------------------------------------------------------------------------
alter table private.suppliers add column opening_set_at timestamptz;
update private.suppliers set opening_set_at = updated_at where opening_date is not null;

create table private.gti_parties (
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  name_key text not null,
  name text not null check (char_length(name) between 2 and 120),
  kind text not null check (kind in ('supplier', 'customer', 'ignore')),
  supplier_id uuid references private.suppliers (id) on delete set null,
  customer_id uuid references private.customers (id) on delete set null,
  updated_at timestamptz not null default now(),
  primary key (pharmacy_id, name_key)
);
alter table private.gti_parties enable row level security;
revoke all on private.gti_parties from public, anon, authenticated;
create index gti_parties_supplier_idx on private.gti_parties (supplier_id) where supplier_id is not null;
create index gti_parties_customer_idx on private.gti_parties (customer_id) where customer_id is not null;

create table private.gti_syncs (
  id uuid primary key,                                   -- chosen by the app: sent twice, applied once
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  user_id uuid references public.profiles (id) on delete set null,
  file_name text check (file_name is null or char_length(file_name) <= 200),
  at timestamptz not null default clock_timestamp(),
  counts jsonb not null default '{}',
  created_suppliers uuid[] not null default '{}',
  created_customers uuid[] not null default '{}',
  parties_before jsonb not null default '[]',
  party_keys text[] not null default '{}',
  undone_at timestamptz
);
alter table private.gti_syncs enable row level security;
revoke all on private.gti_syncs from public, anon, authenticated;
create index gti_syncs_pharmacy_idx on private.gti_syncs (pharmacy_id, at desc);
create index gti_syncs_user_idx on private.gti_syncs (user_id) where user_id is not null;

create table private.gti_invoices (
  id uuid primary key default gen_random_uuid(),
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  name_key text not null,
  code text not null check (char_length(code) between 1 and 60),
  amount numeric(14, 2) not null check (amount <> 0 and amount between -100000000 and 100000000),
  due_date date not null check (due_date between date '2000-01-01' and date '2100-01-01'),
  gti_user text check (gti_user is null or char_length(gti_user) <= 60),
  supplier_id uuid references private.suppliers (id),
  customer_id uuid references private.customers (id),
  -- The invoice (or sale on credit) entered in Dawaï that this line is.
  purchase_invoice_id uuid references private.purchase_invoices (id) on delete set null,
  sale_ticket_id uuid references private.sale_tickets (id) on delete set null,
  sync_id uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default now(),
  unique (pharmacy_id, name_key, code),
  check (num_nonnulls(supplier_id, customer_id) = 1)
);
alter table private.gti_invoices enable row level security;
revoke all on private.gti_invoices from public, anon, authenticated;
create index gti_invoices_supplier_idx on private.gti_invoices (supplier_id) where supplier_id is not null;
create index gti_invoices_customer_idx on private.gti_invoices (customer_id) where customer_id is not null;
create index gti_invoices_purchase_idx on private.gti_invoices (purchase_invoice_id) where purchase_invoice_id is not null;
create index gti_invoices_ticket_idx on private.gti_invoices (sale_ticket_id) where sale_ticket_id is not null;
create index gti_invoices_day_idx on private.gti_invoices (pharmacy_id, due_date);

-- What an upload replaced (row = null: the upload added it).
create table private.gti_undo (
  sync_id uuid not null references private.gti_syncs (id) on delete cascade,
  invoice_id uuid not null,
  before jsonb,
  primary key (sync_id, invoice_id)
);
alter table private.gti_undo enable row level security;
revoke all on private.gti_undo from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 2. What counts
-- -----------------------------------------------------------------------------
-- A line that is an invoice or a credit sale of Dawaï: counted there.
create function private.gti_linked(g private.gti_invoices)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select g.purchase_invoice_id is not null
      or exists (select 1 from private.sale_payments p where p.ticket_id = g.sale_ticket_id and p.customer_id = g.customer_id);
$$;

-- Does a line enter the debt? p_date / p_set_at: the party's opening balance (date, and when it was typed).
create function private.gti_counted(g private.gti_invoices, p_date date, p_set_at timestamptz)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select p_set_at is not null and p_date is not null and g.due_date >= p_date
     -- already known when the balance was typed, and on its date: it is inside the balance
     and not (g.created_at < p_set_at and (g.created_at at time zone private.stats_time_zone())::date <= p_date)
     and not private.gti_linked(g);
$$;

create function private.supplier_gti_due(p_supplier_id uuid, p_until date)
returns numeric
language sql stable security definer set search_path = ''
as $$
  select coalesce(sum(g.amount), 0)
  from private.suppliers s join private.gti_invoices g on g.supplier_id = s.id
  where s.id = p_supplier_id and (p_until is null or g.due_date <= p_until)
    and private.gti_counted(g, s.opening_date, s.opening_set_at);
$$;

-- What is owed to a supplier outside the invoices entered in Dawaï: the opening balance and the GTI lines, less the
-- payments made without an invoice (061's pay_supplier pays this first).
create or replace function private.opening_outstanding(p_supplier_id uuid)
returns numeric
language sql stable security definer set search_path = ''
as $$
  select s.opening_balance + private.supplier_gti_due(s.id, null)
       - coalesce((select sum(p.amount) from private.supplier_payments p where p.supplier_id = s.id and p.invoice_id is null), 0)
  from private.suppliers s where s.id = p_supplier_id;
$$;

create or replace function private.customer_balance(p_customer_id uuid)
returns numeric
language sql stable security definer set search_path = ''
as $$
  select c.opening_balance
       + coalesce((select sum(p.amount) from private.sale_payments p where p.customer_id = c.id), 0)
       + coalesce((select sum(g.amount) from private.gti_invoices g
                   where g.customer_id = c.id and private.gti_counted(g, c.opening_date, c.opening_set_at)), 0)
       - coalesce((select sum(p.amount) from private.customer_payments p where p.customer_id = c.id), 0)
  from private.customers c where c.id = p_customer_id;
$$;

-- 061's function: 0 with a date is an opening balance too (« nothing owed that day »).
create or replace function public.set_supplier_opening(p_pharmacy_id uuid, p_supplier_id uuid, p_amount numeric, p_date date)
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
  perform pg_advisory_xact_lock(hashtext('supplier:' || p_supplier_id::text));
  update private.suppliers
  set opening_balance = p_amount, opening_date = p_date, opening_set_at = case when p_date is not null then clock_timestamp() end,
      updated_at = now()
  where id = p_supplier_id and pharmacy_id = p_pharmacy_id;
  if not found then
    raise exception 'supplier_not_found';
  end if;
  if private.opening_outstanding(p_supplier_id) < 0 then
    raise exception 'opening_below_paid';
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. Linking lines to what Dawaï already has (same party, same amount, a near date)
-- -----------------------------------------------------------------------------
create function private.gti_link_purchase(p_invoice_id uuid)
returns void
language sql security definer set search_path = ''
as $$
  update private.gti_invoices t set purchase_invoice_id = p_invoice_id, updated_at = now()
  where t.id = (
    select g.id from private.purchase_invoices i
    join private.gti_invoices g on g.supplier_id = i.supplier_id and g.amount = i.total and g.purchase_invoice_id is null
      and least(abs(g.due_date - i.invoice_date), abs(g.due_date - coalesce(i.due_date, i.invoice_date))) <= 7
    where i.id = p_invoice_id and i.status = 'approved'
      and not exists (select 1 from private.gti_invoices x where x.purchase_invoice_id = i.id)
    order by least(abs(g.due_date - i.invoice_date), abs(g.due_date - coalesce(i.due_date, i.invoice_date))), g.code
    limit 1);
$$;

create function private.gti_link_ticket(p_ticket_id uuid)
returns void
language sql security definer set search_path = ''
as $$
  update private.gti_invoices t set sale_ticket_id = p_ticket_id, updated_at = now()
  where t.id = (
    select g.id from private.sale_payments p
    join private.sale_tickets k on k.id = p.ticket_id
    join private.gti_invoices g on g.customer_id = p.customer_id and g.amount = p.amount and g.sale_ticket_id is null
      and abs(g.due_date - (k.sold_at at time zone private.stats_time_zone())::date) <= 3
    where p.ticket_id = p_ticket_id and p.method = 'credit'
      and not exists (select 1 from private.gti_invoices x where x.sale_ticket_id = p_ticket_id)
    order by abs(g.due_date - (k.sold_at at time zone private.stats_time_zone())::date), g.code
    limit 1);
$$;

create function private.gti_after_approval()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.gti_link_purchase(new.id);
  return null;
end;
$$;
create trigger gti_after_approval after update of status on private.purchase_invoices
  for each row when (new.status = 'approved' and old.status <> 'approved') execute function private.gti_after_approval();

create function private.gti_after_credit()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.gti_link_ticket(new.ticket_id);
  return null;
end;
$$;
create trigger gti_after_credit after insert on private.sale_payments
  for each row when (new.method = 'credit') execute function private.gti_after_credit();

-- -----------------------------------------------------------------------------
-- 4. The upload
-- -----------------------------------------------------------------------------
-- p_rows: [{party, code, amount, due (YYYY-MM-DD), user}]. A line that cannot be read is left out; the same
-- (party, code) twice: the last one.
create function private.gti_rows(p_rows jsonb)
returns table (name_key text, name text, code text, amount numeric, due_date date, gti_user text)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) not between 1 and 20000 then
    raise exception 'gti_file_invalid';
  end if;
  return query
    with raw as (
      select e.n,
             left(btrim(regexp_replace(coalesce(e.value ->> 'party', ''), '\s+', ' ', 'g')), 120) as party,
             btrim(coalesce(e.value ->> 'code', '')) as code,
             case when coalesce(e.value ->> 'amount', '') ~ '^-?[0-9]{1,9}([.][0-9]{1,4})?$'
                  then round((e.value ->> 'amount')::numeric, 2) end as amount,
             case when coalesce(e.value ->> 'due', '') ~ '^20[0-9]{2}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$'
                       and substr(e.value ->> 'due', 9, 2)::integer <= extract(day from
                             (make_date(substr(e.value ->> 'due', 1, 4)::integer, substr(e.value ->> 'due', 6, 2)::integer, 1)
                              + interval '1 month - 1 day'))
                  then (e.value ->> 'due')::date end as due,
             nullif(left(btrim(coalesce(e.value ->> 'user', '')), 60), '') as who
      from jsonb_array_elements(p_rows) with ordinality as e(value, n)
    )
    select distinct on (private.supplier_key(r.party), r.code)
           private.supplier_key(r.party), r.party, r.code, r.amount, r.due, r.who
    from raw r
    where char_length(r.party) >= 2 and private.supplier_key(r.party) <> '' and char_length(r.code) between 1 and 60
      and r.amount is not null and r.amount <> 0 and abs(r.amount) <= 100000000 and r.due is not null
    order by private.supplier_key(r.party), r.code, r.n desc;
end;
$$;

-- Nothing is written. Per name of the file: its saved class (or a suggestion) and what its lines would do.
create function public.gti_preview(p_pharmacy_id uuid, p_rows jsonb)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  return (
    with r as (select * from private.gti_rows(p_rows)),
    diff as (
      select r.name_key, min(r.name) as name, count(*) as lines, sum(r.amount) as amount,
             count(*) filter (where g.id is null) as new,
             count(*) filter (where g.id is not null and (g.amount <> r.amount or g.due_date <> r.due_date)) as updated,
             count(*) filter (where g.id is not null and g.amount = r.amount and g.due_date = r.due_date) as unchanged
      from r
      left join private.gti_invoices g on g.pharmacy_id = p_pharmacy_id and g.name_key = r.name_key and g.code = r.code
      group by r.name_key
    )
    select jsonb_build_object(
      'lines', coalesce((select sum(d.lines) from diff d), 0),
      'left_out', jsonb_array_length(p_rows) - coalesce((select sum(d.lines) from diff d), 0),
      'parties', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'key', d.name_key, 'name', d.name, 'lines', d.lines, 'amount', d.amount, 'new', d.new, 'updated', d.updated,
                 'unchanged', d.unchanged, 'kind', k.kind,
                 'suggestion', case
                   when exists (select 1 from private.suppliers s where s.pharmacy_id = p_pharmacy_id and s.name_key = d.name_key) then 'supplier'
                   when exists (select 1 from private.customers c where c.pharmacy_id = p_pharmacy_id and c.name_key = d.name_key) then 'customer'
                 end) order by (k.kind is not null), d.name_key)
        from diff d
        left join private.gti_parties k on k.pharmacy_id = p_pharmacy_id and k.name_key = d.name_key), '[]'::jsonb)));
end;
$$;

-- p_classes: [{key, kind}] for the names not yet classified (or to change). Errors: not_owner, viewer_read_only,
-- gti_file_invalid, gti_unclassified (a name without class).
create function public.gti_apply(p_pharmacy_id uuid, p_sync_id uuid, p_file_name text, p_rows jsonb, p_classes jsonb default '[]')
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_sync private.gti_syncs;
  v_party record;
  v_id uuid;
  v_suppliers uuid[] := '{}';
  v_customers uuid[] := '{}';
  v_keys text[];
  v_before jsonb;
  v_counts jsonb;
  v_new integer;
  v_updated integer;
  v_unchanged integer;
  v_ignored integer;
  v_link record;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_sync_id is null or p_classes is null or jsonb_typeof(p_classes) <> 'array'
     or exists (select 1 from jsonb_array_elements(p_classes) e
                where coalesce(e.value ->> 'kind', '') not in ('supplier', 'customer', 'ignore')) then
    raise exception 'gti_file_invalid';
  end if;
  perform pg_advisory_xact_lock(hashtext('gti:' || p_pharmacy_id::text));
  select * into v_sync from private.gti_syncs where id = p_sync_id;
  if found then
    if v_sync.pharmacy_id <> p_pharmacy_id then
      raise exception 'gti_file_invalid';
    end if;
    return v_sync.counts || jsonb_build_object('replayed', true);
  end if;

  drop table if exists pg_temp.gti_file;
  create temporary table gti_file on commit drop as select * from private.gti_rows(p_rows);
  drop table if exists pg_temp.gti_class;
  create temporary table gti_class on commit drop as
    select f.name_key, min(f.name) as name, coalesce(min(c.kind), min(k.kind)) as kind
    from pg_temp.gti_file f
    left join (select e.value ->> 'key' as name_key, e.value ->> 'kind' as kind from jsonb_array_elements(p_classes) e) c
      on c.name_key = f.name_key
    left join private.gti_parties k on k.pharmacy_id = p_pharmacy_id and k.name_key = f.name_key
    group by f.name_key;
  if exists (select 1 from pg_temp.gti_class x where x.kind is null) then
    raise exception 'gti_unclassified';
  end if;

  select coalesce(array_agg(x.name_key), '{}') into v_keys from pg_temp.gti_class x;
  select coalesce(jsonb_agg(to_jsonb(k)), '[]'::jsonb) into v_before
  from private.gti_parties k where k.pharmacy_id = p_pharmacy_id and k.name_key = any (v_keys);

  insert into private.gti_syncs (id, pharmacy_id, user_id, file_name, parties_before, party_keys)
  values (p_sync_id, p_pharmacy_id, v_uid, left(p_file_name, 200), v_before, v_keys);

  -- The suppliers and customers behind the names (found by name, else created).
  for v_party in select * from pg_temp.gti_class order by name_key loop
    insert into private.gti_parties (pharmacy_id, name_key, name, kind)
    values (p_pharmacy_id, v_party.name_key, v_party.name, v_party.kind)
    on conflict (pharmacy_id, name_key) do update set kind = excluded.kind, updated_at = now();
    if v_party.kind = 'supplier' then
      select coalesce(
        (select k.supplier_id from private.gti_parties k where k.pharmacy_id = p_pharmacy_id and k.name_key = v_party.name_key),
        (select s.id from private.suppliers s where s.pharmacy_id = p_pharmacy_id and s.name_key = v_party.name_key)) into v_id;
      if v_id is null then
        insert into private.suppliers (pharmacy_id, name, name_key, created_by)
        values (p_pharmacy_id, v_party.name, v_party.name_key, v_uid) returning id into v_id;
        v_suppliers := array_append(v_suppliers, v_id);
      end if;
      update private.gti_parties set supplier_id = v_id, customer_id = null
      where pharmacy_id = p_pharmacy_id and name_key = v_party.name_key;
    elsif v_party.kind = 'customer' then
      select coalesce(
        (select k.customer_id from private.gti_parties k where k.pharmacy_id = p_pharmacy_id and k.name_key = v_party.name_key),
        (select c.id from private.customers c where c.pharmacy_id = p_pharmacy_id and c.name_key = v_party.name_key)) into v_id;
      if v_id is null then
        insert into private.customers (pharmacy_id, name, name_key, created_by)
        values (p_pharmacy_id, v_party.name, v_party.name_key, v_uid) returning id into v_id;
        v_customers := array_append(v_customers, v_id);
      end if;
      update private.gti_parties set customer_id = v_id, supplier_id = null
      where pharmacy_id = p_pharmacy_id and name_key = v_party.name_key;
    end if;
  end loop;

  -- What changes. A name now ignored loses its lines.
  insert into private.gti_undo (sync_id, invoice_id, before)
  select p_sync_id, g.id, to_jsonb(g)
  from private.gti_invoices g
  join pg_temp.gti_class x on x.name_key = g.name_key
  join private.gti_parties k on k.pharmacy_id = g.pharmacy_id and k.name_key = g.name_key
  left join pg_temp.gti_file f on f.name_key = g.name_key and f.code = g.code
  where g.pharmacy_id = p_pharmacy_id
    and (x.kind = 'ignore' or g.supplier_id is distinct from k.supplier_id or g.customer_id is distinct from k.customer_id
         or (f.code is not null and (f.amount <> g.amount or f.due_date <> g.due_date)));

  delete from private.gti_invoices g using pg_temp.gti_class x
  where g.pharmacy_id = p_pharmacy_id and g.name_key = x.name_key and x.kind = 'ignore';

  select count(*) into v_ignored from pg_temp.gti_file f join pg_temp.gti_class x using (name_key) where x.kind = 'ignore';
  select count(*) filter (where g.id is null),
         count(*) filter (where g.id is not null and (g.amount <> f.amount or g.due_date <> f.due_date)),
         count(*) filter (where g.id is not null and g.amount = f.amount and g.due_date = f.due_date)
  into v_new, v_updated, v_unchanged
  from pg_temp.gti_file f
  join pg_temp.gti_class x on x.name_key = f.name_key and x.kind <> 'ignore'
  left join private.gti_invoices g on g.pharmacy_id = p_pharmacy_id and g.name_key = f.name_key and g.code = f.code;

  -- A changed amount, date or party: the old link no longer holds.
  update private.gti_invoices g
  set amount = f.amount, due_date = f.due_date, gti_user = f.gti_user, supplier_id = k.supplier_id, customer_id = k.customer_id,
      purchase_invoice_id = null, sale_ticket_id = null, sync_id = p_sync_id, updated_at = now()
  from pg_temp.gti_file f, private.gti_parties k
  where g.pharmacy_id = p_pharmacy_id and g.name_key = f.name_key and g.code = f.code
    and k.pharmacy_id = g.pharmacy_id and k.name_key = g.name_key and k.kind <> 'ignore'
    and (f.amount <> g.amount or f.due_date <> g.due_date
         or g.supplier_id is distinct from k.supplier_id or g.customer_id is distinct from k.customer_id);

  with added as (
    insert into private.gti_invoices (pharmacy_id, name_key, code, amount, due_date, gti_user, supplier_id, customer_id, sync_id)
    select p_pharmacy_id, f.name_key, f.code, f.amount, f.due_date, f.gti_user, k.supplier_id, k.customer_id, p_sync_id
    from pg_temp.gti_file f
    join private.gti_parties k on k.pharmacy_id = p_pharmacy_id and k.name_key = f.name_key and k.kind <> 'ignore'
    on conflict (pharmacy_id, name_key, code) do nothing
    returning id
  )
  insert into private.gti_undo (sync_id, invoice_id, before) select p_sync_id, a.id, null from added a;

  -- Link to the invoices and credit sales already in Dawaï.
  for v_link in
    select i.id from private.purchase_invoices i
    where i.pharmacy_id = p_pharmacy_id and i.status = 'approved'
      and exists (select 1 from private.gti_invoices g where g.supplier_id = i.supplier_id and g.amount = i.total and g.purchase_invoice_id is null)
    order by i.invoice_date, i.id
  loop
    perform private.gti_link_purchase(v_link.id);
  end loop;
  for v_link in
    select p.ticket_id from private.sale_payments p join private.sale_tickets t on t.id = p.ticket_id
    where t.pharmacy_id = p_pharmacy_id and p.method = 'credit'
      and exists (select 1 from private.gti_invoices g where g.customer_id = p.customer_id and g.amount = p.amount and g.sale_ticket_id is null)
    order by t.sold_at, p.ticket_id
  loop
    perform private.gti_link_ticket(v_link.ticket_id);
  end loop;

  v_counts := jsonb_build_object(
    'new', v_new, 'updated', v_updated, 'unchanged', v_unchanged, 'ignored', v_ignored,
    'left_out', jsonb_array_length(p_rows) - (select count(*) from pg_temp.gti_file),
    'suppliers_created', cardinality(v_suppliers), 'customers_created', cardinality(v_customers),
    'linked', (select count(*) from private.gti_invoices g where g.pharmacy_id = p_pharmacy_id and private.gti_linked(g)));
  update private.gti_syncs set counts = v_counts, created_suppliers = v_suppliers, created_customers = v_customers
  where id = p_sync_id;
  return v_counts || jsonb_build_object('replayed', false);
end;
$$;

-- The last upload, if it can still be undone.
create function public.gti_last(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_owner_data(p_pharmacy_id);
  return (
    select jsonb_build_object(
      'sync_id', s.id, 'at', s.at, 'file_name', s.file_name, 'counts', s.counts, 'until', s.at + interval '24 hours',
      'can_undo', s.undone_at is null and s.at > now() - interval '24 hours')
    from private.gti_syncs s where s.pharmacy_id = p_pharmacy_id order by s.at desc limit 1);
end;
$$;

-- Errors: not_owner, nothing_to_undo. A supplier or customer used since is kept.
create function public.gti_undo(p_pharmacy_id uuid, p_sync_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_sync private.gti_syncs;
  v_removed integer;
  v_restored integer;
  v_kept integer := 0;
  v_id uuid;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  perform pg_advisory_xact_lock(hashtext('gti:' || p_pharmacy_id::text));
  select * into v_sync from private.gti_syncs where pharmacy_id = p_pharmacy_id order by at desc limit 1;
  if not found or v_sync.id <> p_sync_id or v_sync.undone_at is not null or v_sync.at <= now() - interval '24 hours' then
    raise exception 'nothing_to_undo';
  end if;

  select count(*) filter (where u.before is null), count(*) filter (where u.before is not null)
  into v_removed, v_restored from private.gti_undo u where u.sync_id = p_sync_id;
  delete from private.gti_invoices g using private.gti_undo u
  where u.sync_id = p_sync_id and u.invoice_id = g.id and g.pharmacy_id = p_pharmacy_id;
  insert into private.gti_invoices
  select (jsonb_populate_record(null::private.gti_invoices, u.before)).*
  from private.gti_undo u where u.sync_id = p_sync_id and u.before is not null;

  delete from private.gti_parties where pharmacy_id = p_pharmacy_id and name_key = any (v_sync.party_keys);
  insert into private.gti_parties
  select (jsonb_populate_record(null::private.gti_parties, e.value)).* from jsonb_array_elements(v_sync.parties_before) e;

  foreach v_id in array v_sync.created_suppliers loop
    if exists (select 1 from private.purchase_invoices where supplier_id = v_id)
       or exists (select 1 from private.supplier_payments where supplier_id = v_id)
       or exists (select 1 from private.gti_invoices where supplier_id = v_id)
       or exists (select 1 from private.suppliers where id = v_id and opening_set_at is not null) then
      v_kept := v_kept + 1;
    else
      delete from private.suppliers where id = v_id and pharmacy_id = p_pharmacy_id;
    end if;
  end loop;
  foreach v_id in array v_sync.created_customers loop
    if exists (select 1 from private.sale_payments where customer_id = v_id)
       or exists (select 1 from private.customer_payments where customer_id = v_id)
       or exists (select 1 from private.gti_invoices where customer_id = v_id)
       or exists (select 1 from private.customers where id = v_id and opening_set_at is not null) then
      v_kept := v_kept + 1;
    else
      delete from private.customers where id = v_id and pharmacy_id = p_pharmacy_id;
    end if;
  end loop;

  update private.gti_syncs set undone_at = now() where id = p_sync_id;
  return jsonb_build_object('removed', v_removed, 'restored', v_restored, 'kept', v_kept);
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. Existing screens: statements, lists, deleting
-- -----------------------------------------------------------------------------
-- 061's function with the GTI lines. A line that does not count is shown « for the record », outside the balance.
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
             null::numeric as returned, null::numeric as refunded, 0::bigint as seq, true as counted
      from private.purchase_invoices i where i.supplier_id = v_s.id and i.status = 'approved'
      union all
      select 'gti', g.due_date, 1, g.created_at, null, g.code, g.amount, 0, null, null, null, null, 0,
             private.gti_counted(g, v_s.opening_date, v_s.opening_set_at)
      from private.gti_invoices g where g.supplier_id = v_s.id and not private.gti_linked(g)
      union all
      select 'payment', p.day, 2, min(p.created_at), case when count(*) = 1 then min(p.invoice_id::text)::uuid end,
             case when count(*) = 1 then min(i.supplier_ref) end, 0, sum(p.amount), min(p.method), min(p.reference), null, null,
             min(p.id), true
      from private.supplier_payments p
      left join private.purchase_invoices i on i.id = p.invoice_id
      where p.supplier_id = v_s.id
      group by p.group_key, p.day
      union all
      select 'return', r.day, 3, r.created_at, i.id, i.supplier_ref, 0, r.debt_reduction, r.refund_method, null, r.total,
             r.refund_amount, 0, true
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
      'total_credit', coalesce((select sum(credit) from moves), 0),
      'balance', private.supplier_debt(v_s.id),
      'rows', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'kind', r.kind, 'day', r.day, 'invoice_id', r.invoice_id, 'ref', r.ref, 'debit', r.debit, 'credit', r.credit,
                 'method', r.method, 'reference', r.reference, 'returned', r.returned, 'refunded', r.refunded,
                 'balance', r.balance, 'counted', r.counted,
                 -- Dated before the opening balance: probably already counted in it.
                 'before_opening', coalesce(r.kind = 'invoice' and r.day < v_s.opening_date, false)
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
             t.sold_by as by_id, p.id as seq, true as counted
      from private.sale_payments p join private.sale_tickets t on t.id = p.ticket_id
      where p.customer_id = v_c.id
      union all
      select 'gti', 1, g.due_date, g.created_at, g.amount, 0, null, null, g.code, null, s.user_id, 0,
             private.gti_counted(g, v_c.opening_date, v_c.opening_set_at)
      from private.gti_invoices g left join private.gti_syncs s on s.id = g.sync_id
      where g.customer_id = v_c.id and not private.gti_linked(g)
      union all
      select 'payment', 2, k.day, k.created_at, 0, k.amount, k.method, k.reference, null, null, k.created_by, k.id, true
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
      'total_credit', coalesce((select sum(credit) from moves), 0),
      'balance', private.customer_balance(v_c.id),
      'rows', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'kind', r.kind, 'day', r.day, 'debit', r.debit, 'credit', r.credit, 'method', r.method,
                 'reference', r.reference, 'ref', r.ref, 'details', r.details, 'balance', r.balance, 'counted', r.counted,
                 'by', (select coalesce(nullif(full_name, ''), email) from public.profiles where id = r.by_id),
                 'before_opening', coalesce(r.kind = 'sale' and r.day < v_c.opening_date, false)
               ) order by r.n)
        from run r), '[]'::jsonb)));
end;
$$;

-- The lists say which parties still need an opening balance.
do $patch$
declare
  v_def text := pg_get_functiondef('public.list_suppliers(uuid)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, '''archived''',
    '''has_opening'', s.opening_set_at is not null,
           ''gti_lines'', (select count(*) from private.gti_invoices g where g.supplier_id = s.id),
           ''archived''');
  if v_new = v_def then raise exception 'patch 063: list_suppliers'; end if;
  execute v_new;

  v_def := pg_get_functiondef('public.list_customers(uuid)'::regprocedure);
  v_new := replace(v_def, '''note'', c.note,',
    '''note'', c.note, ''gti_lines'', (select count(*) from private.gti_invoices g where g.customer_id = c.id),');
  if v_new = v_def then raise exception 'patch 063: list_customers'; end if;
  execute v_new;

  v_def := pg_get_functiondef('public.delete_supplier(uuid,uuid)'::regprocedure);
  v_new := replace(v_def, 'delete from private.suppliers where',
    'if exists (select 1 from private.gti_invoices where supplier_id = p_id and pharmacy_id = p_pharmacy_id) then
    raise exception ''supplier_has_payments'';
  end if;
  delete from private.suppliers where');
  if v_new = v_def then raise exception 'patch 063: delete_supplier'; end if;
  execute v_new;

  v_def := pg_get_functiondef('public.delete_customer(uuid,uuid)'::regprocedure);
  v_new := replace(v_def, 'delete from private.customers where',
    'if exists (select 1 from private.gti_invoices where customer_id = p_id and pharmacy_id = p_pharmacy_id) then
    raise exception ''customer_has_movements'';
  end if;
  delete from private.customers where');
  if v_new = v_def then raise exception 'patch 063: delete_customer'; end if;
  execute v_new;
end;
$patch$;

-- -----------------------------------------------------------------------------
-- 6. The journal of money movements
-- -----------------------------------------------------------------------------
create function private.party_moves(p_pharmacy_id uuid)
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
         i.id, i.due_date, true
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
  select 'p:' || p.group_key, 'supplier', s.id, s.name, 'payment', 'dawai', p.day, min(p.created_at), sum(p.amount), min(p.method),
         min(p.created_by::text)::uuid, string_agg(i.supplier_ref, '، ' order by p.id), min(p.reference), null, null,
         case when count(*) = 1 then min(p.invoice_id::text)::uuid end, null, true
  from private.supplier_payments p
  join private.suppliers s on s.id = p.supplier_id
  left join private.purchase_invoices i on i.id = p.invoice_id
  where p.pharmacy_id = p_pharmacy_id
  group by p.group_key, p.day, s.id, s.name
  union all
  select 'r:' || r.id, 'supplier', s.id, s.name, 'return', 'dawai', r.day, r.created_at, r.total,
         case when r.refund_amount > 0 then r.refund_method end, r.created_by, i.supplier_ref, null, r.note,
         (select string_agg(coalesce(m.name, l.new_name) || ' × ' || x.quantity, '، ' order by l.position)
          from private.purchase_return_lines x join private.purchase_lines l on l.id = x.line_id
          left join public.medicines m on m.id = l.medicine_id where x.return_id = r.id),
         i.id, null, true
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
         null, null, true
  from private.sale_payments p
  join private.sale_tickets t on t.id = p.ticket_id
  join private.customers c on c.id = p.customer_id
  where t.pharmacy_id = p_pharmacy_id
  union all
  select 'c:' || k.id, 'customer', c.id, c.name, 'collection', 'dawai', k.day, k.created_at, k.amount, k.method, k.created_by,
         null, k.reference, null, null, null, null, true
  from private.customer_payments k join private.customers c on c.id = k.customer_id
  where k.pharmacy_id = p_pharmacy_id
$$;

-- Owner, co-owner, viewer. p_kinds: invoice, payment, return, sale, collection (null = all). Newest first.
create function public.party_transactions(
  p_pharmacy_id uuid, p_from date default null, p_to date default null, p_kinds text[] default null, p_side text default null,
  p_party uuid default null, p_limit integer default 50, p_offset integer default 0
)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_owner_data(p_pharmacy_id);
  if (p_from is not null and p_to is not null and p_from > p_to) or (p_side is not null and p_side not in ('supplier', 'customer')) then
    raise exception 'invalid_period';
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 5000 or p_offset is null or p_offset < 0 then
    raise exception 'invalid_limit';
  end if;
  return (
    with f as (
      select m.* from private.party_moves(p_pharmacy_id) m
      where (p_from is null or m.day >= p_from) and (p_to is null or m.day <= p_to)
        and (p_kinds is null or m.kind = any (p_kinds)) and (p_side is null or m.side = p_side)
        and (p_party is null or m.party_id = p_party)
    ),
    page as (select * from f order by f.day desc, f.at desc, f.key limit p_limit offset p_offset)
    select jsonb_build_object(
      'total_count', (select count(*) from f),
      'rows', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'key', p.key, 'side', p.side, 'party_id', p.party_id, 'party', p.party, 'kind', p.kind, 'source', p.source,
                 'day', p.day, 'at', p.at, 'amount', p.amount, 'method', p.method,
                 'by', (select coalesce(nullif(full_name, ''), email) from public.profiles where id = p.by_id),
                 'ref', p.ref, 'reference', p.reference, 'note', p.note, 'details', p.details, 'invoice_id', p.invoice_id,
                 'due_date', p.due_date, 'counted', p.counted) order by p.day desc, p.at desc, p.key)
        from page p), '[]'::jsonb)));
end;
$$;

-- What is owed both ways, and what the pharmacy must pay within 7 days (late ones included).
create function public.party_summary(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_until date := private.today_nkc() + 7;
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_owner_data(p_pharmacy_id);
  return (
    with s as (
      select x.id, x.opening_balance, x.opening_set_at, private.supplier_debt(x.id) as debt
      from private.suppliers x where x.pharmacy_id = p_pharmacy_id
    ),
    due as (
      select least(greatest(0, s.debt),
               coalesce((select sum(private.invoice_outstanding(i.id)) from private.purchase_invoices i
                         where i.supplier_id = s.id and i.status = 'approved' and i.terms = 'credit' and i.due_date <= v_until), 0)
               -- payments without an invoice pay the opening balance first, then the earliest GTI lines
               + greatest(0, private.supplier_gti_due(s.id, v_until)
                             - greatest(0, coalesce((select sum(p.amount) from private.supplier_payments p
                                                     where p.supplier_id = s.id and p.invoice_id is null), 0) - s.opening_balance))) as amount
      from s
    ),
    c as (
      select x.id, x.opening_set_at, private.customer_balance(x.id) as balance
      from private.customers x where x.pharmacy_id = p_pharmacy_id
    )
    select jsonb_build_object(
      'owed_suppliers', coalesce((select sum(greatest(0, debt)) from s), 0),
      'owed_by_customers', coalesce((select sum(greatest(0, balance)) from c), 0),
      'due_soon', coalesce((select sum(amount) from due), 0),
      'missing_opening',
        (select count(*) from s where s.opening_set_at is null and exists (select 1 from private.gti_invoices g where g.supplier_id = s.id))
        + (select count(*) from c where c.opening_set_at is null and exists (select 1 from private.gti_invoices g where g.customer_id = c.id))));
end;
$$;

-- -----------------------------------------------------------------------------
-- 7. The last purchase of a medicine
-- -----------------------------------------------------------------------------
-- For each medicine: the last approved purchase from p_supplier_id (« same ») and from anyone (« last »). Price per
-- box, discounts taken off. Those who see purchase prices.
create function public.supplier_price_memory(p_pharmacy_id uuid, p_medicine_ids uuid[], p_supplier_id uuid default null)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_owner_data(p_pharmacy_id);
  if p_medicine_ids is null or cardinality(p_medicine_ids) > 300 then
    raise exception 'invalid_input';
  end if;
  return (
    with bought as (
      select l.medicine_id, i.supplier_id, s.name as supplier, round(l.net_total / l.quantity, 2) as unit_cost,
             i.invoice_date as day, i.approved_at as at
      from private.purchase_lines l
      join private.purchase_invoices i on i.id = l.invoice_id
      join private.suppliers s on s.id = i.supplier_id
      where i.pharmacy_id = p_pharmacy_id and i.status = 'approved' and l.medicine_id = any (p_medicine_ids) and l.net_total > 0
    ),
    last as (select distinct on (b.medicine_id) b.* from bought b order by b.medicine_id, b.day desc, b.at desc),
    same as (
      select distinct on (b.medicine_id) b.* from bought b where b.supplier_id = p_supplier_id
      order by b.medicine_id, b.day desc, b.at desc
    )
    select coalesce(jsonb_object_agg(l.medicine_id, jsonb_build_object(
             'last', jsonb_build_object('supplier_id', l.supplier_id, 'supplier', l.supplier, 'unit_cost', l.unit_cost, 'day', l.day),
             'same', case when x.medicine_id is not null then
                       jsonb_build_object('unit_cost', x.unit_cost, 'day', x.day) end)), '{}'::jsonb)
    from last l left join same x on x.medicine_id = l.medicine_id);
end;
$$;

-- -----------------------------------------------------------------------------
-- 8. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.gti_linked(private.gti_invoices), private.gti_counted(private.gti_invoices, date, timestamptz),
  private.supplier_gti_due(uuid, date), private.gti_link_purchase(uuid), private.gti_link_ticket(uuid),
  private.gti_after_approval(), private.gti_after_credit(), private.gti_rows(jsonb), private.party_moves(uuid)
  from public, anon, authenticated;
revoke all on function public.gti_preview(uuid, jsonb), public.gti_apply(uuid, uuid, text, jsonb, jsonb), public.gti_last(uuid),
  public.gti_undo(uuid, uuid), public.party_transactions(uuid, date, date, text[], text, uuid, integer, integer),
  public.party_summary(uuid), public.supplier_price_memory(uuid, uuid[], uuid)
  from public, anon;
grant execute on function public.gti_preview(uuid, jsonb), public.gti_apply(uuid, uuid, text, jsonb, jsonb), public.gti_last(uuid),
  public.gti_undo(uuid, uuid), public.party_transactions(uuid, date, date, text[], text, uuid, integer, integer),
  public.party_summary(uuid), public.supplier_price_memory(uuid, uuid[], uuid)
  to authenticated;

notify pgrst, 'reload schema';
