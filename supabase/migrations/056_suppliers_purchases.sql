-- =============================================================================
-- Dawaï — 056_suppliers_purchases
--   1. Suppliers of a pharmacy (name unique in the pharmacy; archived, or deleted only when they have no invoice).
--   2. Purchase invoices: a draft (header + lines), then ONE approval that creates the dated batches, adds the stock,
--      sets the purchase and sale prices and keeps where each item came from (supplier + invoice). Once only; an
--      approved invoice is never edited (a return corrects it, 057).
--   3. Who sees what: owner / co-owner everything; viewer reads everything; a worker writes drafts and receives goods,
--      approves only when the owner allows it, and NEVER receives a debt, a profit or the purchase price of an approved
--      invoice (of a draft only when he is allowed to approve it: he needs them to do so).
--   4. Tables of payments and returns (used by 057; a cash invoice writes its payment here at approval).
-- Every table is in « private »: no client reads or writes it, everything goes through the functions.
-- Run once, as a whole, after 055. Then supabase/tests/056_suppliers_purchases_test.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Tables
-- -----------------------------------------------------------------------------
create table private.purchase_settings (
  pharmacy_id uuid primary key references public.pharmacies (id) on delete cascade,
  worker_can_approve boolean not null default false,
  updated_at timestamptz not null default now(),
  updated_by uuid references public.profiles (id) on delete set null
);
alter table private.purchase_settings enable row level security;
revoke all on private.purchase_settings from public, anon, authenticated;
create index purchase_settings_updated_by_idx on private.purchase_settings (updated_by) where updated_by is not null;

create table private.suppliers (
  id uuid primary key default gen_random_uuid(),
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  name text not null check (char_length(name) between 2 and 120),
  name_key text not null,
  phone text check (phone is null or char_length(phone) <= 40),
  address text check (address is null or char_length(address) <= 200),
  bank_account text check (bank_account is null or char_length(bank_account) <= 80),
  note text check (note is null or char_length(note) <= 300),
  archived_at timestamptz,
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (pharmacy_id, name_key)
);
alter table private.suppliers enable row level security;
revoke all on private.suppliers from public, anon, authenticated;
create index suppliers_created_by_idx on private.suppliers (created_by) where created_by is not null;

create table private.purchase_invoices (
  id uuid primary key,                                   -- chosen by the app: a draft saved twice is one draft
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  supplier_id uuid not null references private.suppliers (id),
  supplier_ref text not null check (char_length(supplier_ref) between 1 and 60),
  ref_key text not null,
  invoice_date date not null,
  terms text not null check (terms in ('cash', 'credit')),
  due_date date,
  discount numeric(14, 2) not null default 0 check (discount >= 0),
  note text check (note is null or char_length(note) <= 300),
  status text not null default 'draft' check (status in ('draft', 'approved')),
  version integer not null default 1,
  subtotal numeric(14, 2),                               -- set at approval
  total numeric(14, 2),
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  approved_by uuid references public.profiles (id) on delete set null,
  approved_at timestamptz,
  unique (supplier_id, ref_key),                         -- the same supplier invoice is never entered twice
  check (terms = 'cash' or due_date is not null)
);
alter table private.purchase_invoices enable row level security;
revoke all on private.purchase_invoices from public, anon, authenticated;
create index purchase_invoices_pharmacy_idx on private.purchase_invoices (pharmacy_id, invoice_date desc, id);
create index purchase_invoices_due_idx on private.purchase_invoices (pharmacy_id, due_date) where status = 'approved' and terms = 'credit';
create index purchase_invoices_created_by_idx on private.purchase_invoices (created_by) where created_by is not null;
create index purchase_invoices_approved_by_idx on private.purchase_invoices (approved_by) where approved_by is not null;

create table private.purchase_lines (
  id uuid primary key,
  invoice_id uuid not null references private.purchase_invoices (id) on delete cascade,
  position integer not null,
  medicine_id uuid references public.medicines (id),
  new_name text check (new_name is null or char_length(new_name) between 2 and 200),   -- created at approval
  new_form text check (new_form is null or char_length(new_form) <= 200),
  barcode text check (barcode is null or barcode ~ '^[0-9A-Z-]{4,64}$'),
  quantity integer not null check (quantity between 1 and 100000),
  cost_total numeric(14, 2) check (cost_total is null or (cost_total >= 0 and cost_total <= 100000000)),
  sale_price numeric(12, 2),                             -- per box
  expires_on date check (expires_on is null or expires_on between date '2000-01-01' and date '2100-01-01'),
  batch_no text check (batch_no is null or char_length(batch_no) <= 40),
  net_total numeric(14, 2),                              -- set at approval: cost_total minus its share of the discount
  check (medicine_id is not null or new_name is not null)
);
alter table private.purchase_lines enable row level security;
revoke all on private.purchase_lines from public, anon, authenticated;
create index purchase_lines_invoice_idx on private.purchase_lines (invoice_id, position);
create index purchase_lines_medicine_idx on private.purchase_lines (medicine_id) where medicine_id is not null;

create table private.supplier_payments (
  id bigint generated always as identity primary key,
  group_key uuid not null,                               -- one payment typed once may cover several invoices
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  supplier_id uuid not null references private.suppliers (id),
  invoice_id uuid not null references private.purchase_invoices (id) on delete cascade,
  method text not null references private.payment_methods (code),
  amount numeric(14, 2) not null check (amount > 0),
  day date not null,
  reference text check (reference is null or char_length(reference) <= 60),
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  unique (group_key, invoice_id)
);
alter table private.supplier_payments enable row level security;
revoke all on private.supplier_payments from public, anon, authenticated;
create index supplier_payments_invoice_idx on private.supplier_payments (invoice_id);
create index supplier_payments_supplier_idx on private.supplier_payments (supplier_id);
create index supplier_payments_day_idx on private.supplier_payments (pharmacy_id, day);
create index supplier_payments_created_by_idx on private.supplier_payments (created_by) where created_by is not null;

create table private.purchase_returns (
  id uuid primary key,
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  invoice_id uuid not null references private.purchase_invoices (id) on delete cascade,
  day date not null,
  total numeric(14, 2) not null check (total >= 0),
  debt_reduction numeric(14, 2) not null check (debt_reduction >= 0),
  refund_amount numeric(14, 2) not null check (refund_amount >= 0),
  refund_method text references private.payment_methods (code),
  note text check (note is null or char_length(note) <= 300),
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  check (total = debt_reduction + refund_amount),
  check (refund_amount = 0 or refund_method is not null)
);
alter table private.purchase_returns enable row level security;
revoke all on private.purchase_returns from public, anon, authenticated;
create index purchase_returns_invoice_idx on private.purchase_returns (invoice_id);
create index purchase_returns_day_idx on private.purchase_returns (pharmacy_id, day);
create index purchase_returns_created_by_idx on private.purchase_returns (created_by) where created_by is not null;

create table private.purchase_return_lines (
  return_id uuid not null references private.purchase_returns (id) on delete cascade,
  line_id uuid not null references private.purchase_lines (id) on delete cascade,
  quantity integer not null check (quantity > 0),
  amount numeric(14, 2) not null check (amount >= 0),
  primary key (return_id, line_id)
);
alter table private.purchase_return_lines enable row level security;
revoke all on private.purchase_return_lines from public, anon, authenticated;
create index purchase_return_lines_line_idx on private.purchase_return_lines (line_id);

-- -----------------------------------------------------------------------------
-- 2. Helpers
-- -----------------------------------------------------------------------------
create function private.supplier_key(p_name text)
returns text
language sql immutable set search_path = ''
as $$ select private.plain(p_name) $$;

create function private.invoice_ref_key(p_ref text)
returns text
language sql immutable set search_path = ''
as $$ select lower(regexp_replace(translate(coalesce(p_ref, ''), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\s', '', 'g')) $$;

-- Owner / co-owner, or a worker the owner allowed.
create function private.can_approve_purchases(p_pharmacy_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select private.is_owner(p_pharmacy_id)
      or (private.is_team_member(p_pharmacy_id)
          and coalesce((select s.worker_can_approve from private.purchase_settings s where s.pharmacy_id = p_pharmacy_id), false));
$$;

-- What is still owed on an invoice (0 while it is a draft).
create function private.invoice_outstanding(p_invoice_id uuid)
returns numeric
language sql stable security definer set search_path = ''
as $$
  select case when i.status <> 'approved' then 0 else
    i.total
    - coalesce((select sum(p.amount) from private.supplier_payments p where p.invoice_id = i.id), 0)
    - coalesce((select sum(r.debt_reduction) from private.purchase_returns r where r.invoice_id = i.id), 0)
  end
  from private.purchase_invoices i where i.id = p_invoice_id;
$$;

-- A money amount typed by the user: null when empty, raises when it is not a number with 2 decimals at most.
create function private.purchase_amount(p_text text, p_max numeric, p_error text)
returns numeric
language plpgsql immutable set search_path = ''
as $$
declare
  v text := btrim(coalesce(p_text, ''));
begin
  if v = '' then
    return null;
  end if;
  if v !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' or v::numeric > p_max then
    raise exception '%', p_error;
  end if;
  return v::numeric;
end;
$$;

-- The medicine of an invoice line that had none: the catalog's when the name and form are exactly the same, else a new
-- product of the pharmacy (as « add a medicine » does).
create function private.purchase_product(p_pharmacy_id uuid, p_name text, p_form text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_name text := btrim(p_name);
  v_form text := nullif(btrim(coalesce(p_form, '')), '');
  v_id uuid;
begin
  select m.id into v_id from public.medicines m
  where lower(m.name) = lower(v_name) and lower(coalesce(m.form, '')) = lower(coalesce(v_form, ''))
  order by private.medicine_visible(m, p_pharmacy_id) desc, m.verified desc, m.holder_key, m.id limit 1;
  if v_id is null then
    insert into public.medicines (name, form, verified, proposed_by)
    values (v_name, v_form, false, p_pharmacy_id)
    on conflict do nothing
    returning id into v_id;
    if v_id is null then
      raise exception 'medicine_exists';
    end if;
  end if;
  return v_id;
end;
$$;

revoke all on function private.supplier_key(text), private.invoice_ref_key(text), private.can_approve_purchases(uuid),
  private.invoice_outstanding(uuid), private.purchase_amount(text, numeric, text), private.purchase_product(uuid, text, text)
  from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 3. Settings
-- -----------------------------------------------------------------------------
-- What the signed-in member may do (the screens follow it; every function checks it again).
create function public.get_purchase_settings(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_member(p_pharmacy_id);
  return jsonb_build_object(
    'can_write', not private.is_viewer(p_pharmacy_id),
    'can_manage', private.is_owner(p_pharmacy_id),
    'can_approve', not private.is_viewer(p_pharmacy_id) and private.can_approve_purchases(p_pharmacy_id),
    'sees_money', private.can_see_profit(p_pharmacy_id),
    'worker_can_approve', coalesce((select s.worker_can_approve from private.purchase_settings s where s.pharmacy_id = p_pharmacy_id), false));
end;
$$;

create function public.set_purchase_settings(p_pharmacy_id uuid, p_worker_can_approve boolean)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  insert into private.purchase_settings (pharmacy_id, worker_can_approve, updated_by)
  values (p_pharmacy_id, coalesce(p_worker_can_approve, false), (select auth.uid()))
  on conflict (pharmacy_id) do update
    set worker_can_approve = excluded.worker_can_approve, updated_at = now(), updated_by = excluded.updated_by;
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. Suppliers
-- -----------------------------------------------------------------------------
-- Money (totals, debt, bank account) only for who sees profit; a worker gets the names to write a draft.
create function public.list_suppliers(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_money boolean;
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_member(p_pharmacy_id);
  v_money := private.can_see_profit(p_pharmacy_id);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', s.id, 'name', s.name, 'phone', s.phone, 'address', s.address, 'note', s.note,
             'archived', s.archived_at is not null,
             'bank_account', case when v_money then s.bank_account end,
             'invoices', (select count(*) from private.purchase_invoices i where i.supplier_id = s.id),
             'purchases_total', case when v_money then
               coalesce((select sum(i.total) from private.purchase_invoices i where i.supplier_id = s.id and i.status = 'approved'), 0)
               - coalesce((select sum(r.total) from private.purchase_returns r join private.purchase_invoices i on i.id = r.invoice_id
                           where i.supplier_id = s.id), 0) end,
             'debt', case when v_money then
               coalesce((select sum(private.invoice_outstanding(i.id)) from private.purchase_invoices i
                         where i.supplier_id = s.id and i.status = 'approved'), 0) end,
             'last_invoice', (select jsonb_build_object('id', i.id, 'ref', i.supplier_ref, 'date', i.invoice_date, 'status', i.status)
                              from private.purchase_invoices i where i.supplier_id = s.id
                              order by i.invoice_date desc, i.created_at desc, i.id limit 1)
           ) order by s.archived_at is not null, s.name_key)
    from private.suppliers s where s.pharmacy_id = p_pharmacy_id), '[]'::jsonb);
end;
$$;

-- p_id null = a new supplier (any writer: a worker may need one for a draft); changing one: owner / co-owner.
create function public.save_supplier(
  p_pharmacy_id uuid, p_id uuid, p_name text, p_phone text default null, p_address text default null,
  p_bank_account text default null, p_note text default null
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_name text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
  v_phone text := nullif(btrim(coalesce(p_phone, '')), '');
  v_address text := nullif(btrim(coalesce(p_address, '')), '');
  v_bank text := nullif(btrim(coalesce(p_bank_account, '')), '');
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_id uuid;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if char_length(v_name) not between 2 and 120 then
    raise exception 'invalid_supplier_name';
  end if;
  if char_length(coalesce(v_phone, '')) > 40 or char_length(coalesce(v_address, '')) > 200
     or char_length(coalesce(v_bank, '')) > 80 or char_length(coalesce(v_note, '')) > 300 then
    raise exception 'invalid_input';
  end if;
  if p_id is null then
    insert into private.suppliers (pharmacy_id, name, name_key, phone, address, bank_account, note, created_by)
    values (p_pharmacy_id, v_name, private.supplier_key(v_name), v_phone, v_address,
            case when private.is_owner(p_pharmacy_id) then v_bank end, v_note, (select auth.uid()))
    returning id into v_id;
  else
    if not private.is_owner(p_pharmacy_id) then
      raise exception 'not_owner';
    end if;
    update private.suppliers
    set name = v_name, name_key = private.supplier_key(v_name), phone = v_phone, address = v_address,
        bank_account = v_bank, note = v_note, updated_at = now()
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

create function public.archive_supplier(p_pharmacy_id uuid, p_id uuid, p_archived boolean)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  update private.suppliers set archived_at = case when p_archived then coalesce(archived_at, now()) end, updated_at = now()
  where id = p_id and pharmacy_id = p_pharmacy_id;
  if not found then
    raise exception 'supplier_not_found';
  end if;
end;
$$;

-- Only a supplier without any invoice (a draft counts).
create function public.delete_supplier(p_pharmacy_id uuid, p_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if exists (select 1 from private.purchase_invoices where supplier_id = p_id and pharmacy_id = p_pharmacy_id) then
    raise exception 'supplier_has_invoices';
  end if;
  delete from private.suppliers where id = p_id and pharmacy_id = p_pharmacy_id;
  if not found then
    raise exception 'supplier_not_found';
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. Invoices: reading
-- -----------------------------------------------------------------------------
create function public.list_purchases(
  p_pharmacy_id uuid, p_supplier_id uuid default null, p_status text default null, p_limit integer default 50, p_offset integer default 0
)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_money boolean;
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_member(p_pharmacy_id);
  if p_status is not null and p_status not in ('draft', 'approved') then
    raise exception 'invalid_input';
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 200 or p_offset is null or p_offset < 0 then
    raise exception 'invalid_limit';
  end if;
  v_money := private.can_see_profit(p_pharmacy_id);
  return (
    with f as (
      select i.* from private.purchase_invoices i
      where i.pharmacy_id = p_pharmacy_id
        and (p_supplier_id is null or i.supplier_id = p_supplier_id)
        and (p_status is null or i.status = p_status)
    ),
    page as (
      select * from f order by (f.status = 'draft') desc, f.invoice_date desc, f.created_at desc, f.id limit p_limit offset p_offset
    )
    select jsonb_build_object(
      'total_count', (select count(*) from f),
      'invoices', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'id', p.id, 'supplier_id', p.supplier_id, 'supplier', s.name, 'ref', p.supplier_ref, 'date', p.invoice_date,
                 'terms', p.terms, 'due_date', p.due_date, 'status', p.status,
                 'lines', (select count(*) from private.purchase_lines l where l.invoice_id = p.id),
                 'boxes', (select coalesce(sum(l.quantity), 0) from private.purchase_lines l where l.invoice_id = p.id),
                 'total', case when v_money then coalesce(p.total,
                            greatest(0, (select coalesce(sum(l.cost_total), 0) from private.purchase_lines l where l.invoice_id = p.id) - p.discount)) end,
                 'outstanding', case when v_money then private.invoice_outstanding(p.id) end,
                 'created_by', coalesce(nullif(pr.full_name, ''), pr.email)
               ) order by (p.status = 'draft') desc, p.invoice_date desc, p.created_at desc, p.id)
        from page p
        join private.suppliers s on s.id = p.supplier_id
        left join public.profiles pr on pr.id = p.created_by), '[]'::jsonb)));
end;
$$;

create function public.get_purchase(p_pharmacy_id uuid, p_invoice_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_inv private.purchase_invoices;
  v_money boolean;
  v_costs boolean;
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_member(p_pharmacy_id);
  select * into v_inv from private.purchase_invoices where id = p_invoice_id and pharmacy_id = p_pharmacy_id;
  if not found then
    raise exception 'invoice_not_found';
  end if;
  v_money := private.can_see_profit(p_pharmacy_id);
  -- A worker allowed to approve reads the purchase prices of a draft (he cannot approve without them), nothing else.
  v_costs := v_money or (v_inv.status = 'draft' and private.can_approve_purchases(p_pharmacy_id));
  return jsonb_build_object(
    'id', v_inv.id, 'supplier_id', v_inv.supplier_id,
    'supplier', (select s.name from private.suppliers s where s.id = v_inv.supplier_id),
    'ref', v_inv.supplier_ref, 'date', v_inv.invoice_date, 'terms', v_inv.terms, 'due_date', v_inv.due_date,
    'note', v_inv.note, 'status', v_inv.status, 'version', v_inv.version, 'sees_costs', v_costs,
    'discount', case when v_costs then v_inv.discount end,
    'total', case when v_costs then v_inv.total end,
    'outstanding', case when v_money then private.invoice_outstanding(v_inv.id) end,
    'created_by', (select coalesce(nullif(full_name, ''), email) from public.profiles where id = v_inv.created_by),
    'approved_by', (select coalesce(nullif(full_name, ''), email) from public.profiles where id = v_inv.approved_by),
    'approved_at', v_inv.approved_at,
    'lines', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', l.id, 'medicine_id', l.medicine_id, 'name', coalesce(m.name, l.new_name),
               'form', case when l.medicine_id is null then l.new_form else m.form end,
               'is_new', l.medicine_id is null, 'barcode', l.barcode, 'quantity', l.quantity,
               'cost_total', case when v_costs then l.cost_total end,
               'net_total', case when v_costs then l.net_total end,
               'sale_price', l.sale_price,
               'current_price', (select v.sale_price from public.inventory v where v.pharmacy_id = p_pharmacy_id and v.medicine_id = l.medicine_id),
               'expires_on', l.expires_on, 'batch_no', l.batch_no,
               'returned', coalesce((select sum(x.quantity) from private.purchase_return_lines x where x.line_id = l.id), 0)
             ) order by l.position, l.id)
      from private.purchase_lines l
      left join public.medicines m on m.id = l.medicine_id
      where l.invoice_id = v_inv.id), '[]'::jsonb),
    'payments', case when v_money then coalesce((
      select jsonb_agg(jsonb_build_object('day', p.day, 'method', p.method, 'amount', p.amount, 'reference', p.reference,
                                          'by', coalesce(nullif(pr.full_name, ''), pr.email)) order by p.created_at, p.id)
      from private.supplier_payments p left join public.profiles pr on pr.id = p.created_by
      where p.invoice_id = v_inv.id), '[]'::jsonb) end,
    'returns', case when v_money then coalesce((
      select jsonb_agg(jsonb_build_object('day', r.day, 'total', r.total, 'debt_reduction', r.debt_reduction,
                                          'refund_amount', r.refund_amount, 'refund_method', r.refund_method, 'note', r.note,
                                          'boxes', (select sum(x.quantity) from private.purchase_return_lines x where x.return_id = r.id))
                       order by r.created_at, r.id)
      from private.purchase_returns r where r.invoice_id = v_inv.id), '[]'::jsonb) end);
end;
$$;

-- -----------------------------------------------------------------------------
-- 6. Invoices: the draft
-- -----------------------------------------------------------------------------
-- p_invoice: {id, supplier_id, ref, date, terms, due_date, discount, note, version (0 = new),
--             lines: [{id, medicine_id | new_name + new_form, barcode, quantity, cost_total, sale_price, expires_on, batch_no}]}
-- A worker not allowed to approve cannot set purchase prices or the discount: what the manager typed is kept.
-- Errors: not_member, viewer_read_only, invalid_input, supplier_not_found, ref_required, duplicate_invoice, invalid_date,
--   due_date_required, invalid_discount, invalid_quantity, invalid_cost, invalid_price, invalid_expiry, invalid_batch_no,
--   medicine_not_found, invalid_medicine_name, draft_conflict, already_approved. detail = line number. Returns the version.
create function public.save_purchase_draft(p_pharmacy_id uuid, p_invoice jsonb)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_costs boolean;
  v_id uuid;
  v_supplier uuid;
  v_ref text := btrim(coalesce(p_invoice ->> 'ref', ''));
  v_date date;
  v_due date;
  v_terms text := p_invoice ->> 'terms';
  v_discount numeric;
  v_note text := nullif(btrim(coalesce(p_invoice ->> 'note', '')), '');
  v_version integer;
  v_old private.purchase_invoices;
  v_found boolean;
  v_lines jsonb := p_invoice -> 'lines';
  v_line jsonb;
  v_i bigint;
  v_line_id uuid;
  v_medicine uuid;
  v_name text;
  v_form text;
  v_barcode text;
  v_qty text;
  v_cost numeric;
  v_sale numeric;
  v_expiry date;
  v_batch text;
  v_old_costs jsonb;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  v_costs := private.can_approve_purchases(p_pharmacy_id);

  begin
    v_id := (p_invoice ->> 'id')::uuid;
    v_supplier := (p_invoice ->> 'supplier_id')::uuid;
    v_version := coalesce((p_invoice ->> 'version')::integer, 0);
  exception when others then
    raise exception 'invalid_input';
  end;
  if v_id is null or v_terms is null or v_terms not in ('cash', 'credit') or v_lines is null
     or jsonb_typeof(v_lines) <> 'array' or jsonb_array_length(v_lines) > 300 or char_length(coalesce(v_note, '')) > 300 then
    raise exception 'invalid_input';
  end if;
  if v_ref = '' or char_length(v_ref) > 60 then
    raise exception 'ref_required';
  end if;
  begin
    v_date := (p_invoice ->> 'date')::date;
    v_due := nullif(p_invoice ->> 'due_date', '')::date;
  exception when others then
    raise exception 'invalid_date';
  end;
  if v_date is null or v_date > private.today_nkc() + 1 or v_date < private.today_nkc() - 800
     or v_due > private.today_nkc() + 800 then
    raise exception 'invalid_date';
  end if;
  if v_terms = 'credit' and (v_due is null or v_due < v_date) then
    raise exception 'due_date_required';
  end if;
  if v_terms = 'cash' then
    v_due := null;
  end if;
  if not exists (select 1 from private.suppliers s where s.id = v_supplier and s.pharmacy_id = p_pharmacy_id) then
    raise exception 'supplier_not_found';
  end if;

  perform pg_advisory_xact_lock(hashtext('purchase:' || v_id::text));
  select * into v_old from private.purchase_invoices where id = v_id for update;
  v_found := found;
  if v_found then
    if v_old.pharmacy_id <> p_pharmacy_id then
      raise exception 'invoice_not_found';
    end if;
    if v_old.status <> 'draft' then
      raise exception 'already_approved';
    end if;
    if v_old.version <> v_version then
      raise exception 'draft_conflict';
    end if;
  elsif v_version <> 0 then
    raise exception 'draft_conflict';
  end if;
  if (not v_found or v_old.supplier_id <> v_supplier)
     and exists (select 1 from private.suppliers s where s.id = v_supplier and s.archived_at is not null) then
    raise exception 'supplier_archived';
  end if;
  if exists (select 1 from private.purchase_invoices i
             where i.supplier_id = v_supplier and i.ref_key = private.invoice_ref_key(v_ref) and i.id <> v_id) then
    raise exception 'duplicate_invoice';
  end if;

  if v_costs then
    v_discount := coalesce(private.purchase_amount(p_invoice ->> 'discount', 100000000, 'invalid_discount'), 0);
  else
    v_discount := coalesce(v_old.discount, 0);
  end if;

  select coalesce(jsonb_object_agg(l.id, l.cost_total), '{}'::jsonb) into v_old_costs
  from private.purchase_lines l where l.invoice_id = v_id and l.cost_total is not null;

  if v_found then
    update private.purchase_invoices
    set supplier_id = v_supplier, supplier_ref = v_ref, ref_key = private.invoice_ref_key(v_ref), invoice_date = v_date,
        terms = v_terms, due_date = v_due, discount = v_discount, note = v_note, version = version + 1, updated_at = now()
    where id = v_id;
  else
    insert into private.purchase_invoices (id, pharmacy_id, supplier_id, supplier_ref, ref_key, invoice_date, terms, due_date,
                                           discount, note, created_by)
    values (v_id, p_pharmacy_id, v_supplier, v_ref, private.invoice_ref_key(v_ref), v_date, v_terms, v_due, v_discount, v_note, v_uid);
  end if;

  delete from private.purchase_lines where invoice_id = v_id;
  for v_line, v_i in select e.value, e.ordinality from jsonb_array_elements(v_lines) with ordinality as e loop
    begin
      v_line_id := (v_line ->> 'id')::uuid;
      v_medicine := nullif(v_line ->> 'medicine_id', '')::uuid;
    exception when others then
      raise exception 'invalid_input' using detail = v_i::text;
    end;
    if v_line_id is null then
      raise exception 'invalid_input' using detail = v_i::text;
    end if;
    v_name := null;
    v_form := null;
    if v_medicine is null then
      v_name := private.clean_text(v_line ->> 'new_name');
      v_form := private.clean_text(v_line ->> 'new_form');
      if v_name is null or char_length(v_name) not between 2 and 200 or char_length(coalesce(v_form, '')) > 200 then
        raise exception 'invalid_medicine_name' using detail = v_i::text;
      end if;
    elsif not exists (select 1 from public.medicines m where m.id = v_medicine and private.medicine_visible(m, p_pharmacy_id)) then
      raise exception 'medicine_not_found' using detail = v_i::text;
    end if;
    v_barcode := private.normalize_barcode(v_line ->> 'barcode');
    v_qty := btrim(coalesce(v_line ->> 'quantity', ''));
    if v_qty !~ '^[0-9]{1,6}$' or v_qty::integer not between 1 and 100000 then
      raise exception 'invalid_quantity' using detail = v_i::text;
    end if;
    begin
      v_cost := case when v_costs then private.purchase_amount(v_line ->> 'cost_total', 100000000, 'invalid_cost')
                     else (v_old_costs ->> v_line_id::text)::numeric end;
      v_sale := private.purchase_amount(v_line ->> 'sale_price', 1000000, 'invalid_price');
    exception when raise_exception then
      raise exception '%', sqlerrm using detail = v_i::text;
    end;
    if v_sale is not null and not private.valid_sale_price(v_sale) then
      raise exception 'invalid_price' using detail = v_i::text;
    end if;
    begin
      v_expiry := nullif(v_line ->> 'expires_on', '')::date;
    exception when others then
      raise exception 'invalid_expiry' using detail = v_i::text;
    end;
    if v_expiry < date '2000-01-01' or v_expiry > private.today_nkc() + interval '20 years' then
      raise exception 'invalid_expiry' using detail = v_i::text;
    end if;
    v_batch := nullif(btrim(coalesce(v_line ->> 'batch_no', '')), '');
    if char_length(coalesce(v_batch, '')) > 40 then
      raise exception 'invalid_batch_no' using detail = v_i::text;
    end if;
    begin
      insert into private.purchase_lines (id, invoice_id, position, medicine_id, new_name, new_form, barcode, quantity,
                                          cost_total, sale_price, expires_on, batch_no)
      values (v_line_id, v_id, v_i::integer, v_medicine, v_name, v_form, v_barcode, v_qty::integer, v_cost, v_sale, v_expiry, v_batch);
    exception when unique_violation then
      raise exception 'invalid_input' using detail = v_i::text;
    end;
  end loop;
  return (select version from private.purchase_invoices where id = v_id);
exception
  when unique_violation then
    raise exception 'duplicate_invoice';
end;
$$;

-- A draft only (its author, or the owner / co-owner).
create function public.delete_purchase_draft(p_pharmacy_id uuid, p_invoice_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_inv private.purchase_invoices;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  select * into v_inv from private.purchase_invoices where id = p_invoice_id and pharmacy_id = p_pharmacy_id for update;
  if not found then
    raise exception 'invoice_not_found';
  end if;
  if v_inv.status <> 'draft' then
    raise exception 'already_approved';
  end if;
  if not private.is_owner(p_pharmacy_id) and v_inv.created_by is distinct from (select auth.uid()) then
    raise exception 'not_owner';
  end if;
  delete from private.purchase_invoices where id = v_inv.id;
end;
$$;

-- -----------------------------------------------------------------------------
-- 7. Approval: once, all or nothing
-- -----------------------------------------------------------------------------
-- p_version: the version on screen. p_method: how a cash invoice was paid (ignored for a credit one).
-- The discount of the invoice is shared between the lines in proportion (to the cent): the purchase price kept with the
-- stock is what was really paid. Sale price of a line: what is written, else the price already set, else the margin rule.
-- Errors: not_member, viewer_read_only, not_allowed, invoice_not_found, already_approved, draft_conflict, invoice_empty,
--   cost_required, price_required, expiry_in_past, invalid_discount, invalid_payment, invalid_quantity (detail = line).
create function public.approve_purchase(p_pharmacy_id uuid, p_invoice_id uuid, p_version integer, p_method text default 'cash')
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_inv private.purchase_invoices;
  v_line private.purchase_lines;
  v_subtotal numeric := 0;
  v_cum numeric := 0;
  v_given numeric := 0;
  v_share numeric;
  v_net numeric;
  v_unit numeric;
  v_sale numeric;
  v_medicine uuid;
  v_n integer := 0;
  v_new integer := 0;
  v_boxes integer := 0;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.can_approve_purchases(p_pharmacy_id) then
    raise exception 'not_allowed';
  end if;
  select * into v_inv from private.purchase_invoices where id = p_invoice_id and pharmacy_id = p_pharmacy_id for update;
  if not found then
    raise exception 'invoice_not_found';
  end if;
  if v_inv.status <> 'draft' then
    raise exception 'already_approved';
  end if;
  if v_inv.version is distinct from p_version then
    raise exception 'draft_conflict';
  end if;
  if not exists (select 1 from private.purchase_lines where invoice_id = v_inv.id) then
    raise exception 'invoice_empty';
  end if;
  select l.position into v_n from private.purchase_lines l where l.invoice_id = v_inv.id and l.cost_total is null order by l.position limit 1;
  if found then
    raise exception 'cost_required' using detail = v_n::text;
  end if;
  select sum(l.cost_total) into v_subtotal from private.purchase_lines l where l.invoice_id = v_inv.id;
  if v_inv.discount > v_subtotal then
    raise exception 'invalid_discount';
  end if;
  if v_inv.terms = 'cash' and v_subtotal - v_inv.discount > 0
     and not exists (select 1 from private.payment_methods m where m.code = p_method and m.active) then
    raise exception 'invalid_payment';
  end if;

  v_n := 0;
  for v_line in select * from private.purchase_lines l where l.invoice_id = v_inv.id order by l.position, l.id loop
    v_cum := v_cum + v_line.cost_total;
    v_share := case when v_subtotal > 0 then round(v_inv.discount * v_cum / v_subtotal, 2) - v_given else 0 end;
    v_given := v_given + v_share;
    v_net := greatest(0, v_line.cost_total - v_share);
    v_unit := nullif(round(v_net / v_line.quantity, 2), 0);
    if v_line.expires_on < private.today_nkc() then
      raise exception 'expiry_in_past' using detail = v_line.position::text;
    end if;

    v_medicine := v_line.medicine_id;
    if v_medicine is null then
      v_medicine := private.purchase_product(p_pharmacy_id, v_line.new_name, v_line.new_form);
      v_new := v_new + 1;
    end if;
    v_sale := coalesce(
      v_line.sale_price,
      (select i.sale_price from public.inventory i where i.pharmacy_id = p_pharmacy_id and i.medicine_id = v_medicine),
      private.suggest_sale_price(p_pharmacy_id, v_unit));
    if v_sale is null then
      raise exception 'price_required' using detail = v_line.position::text;
    end if;

    begin
      perform private.receive_batch(p_pharmacy_id, v_medicine, v_line.quantity, v_line.expires_on, v_line.batch_no, v_sale, v_unit);
    exception when raise_exception then
      raise exception '%', sqlerrm using detail = v_line.position::text;
    end;
    -- The last purchase price of the item (read by the price rule and for the boxes without a date).
    if v_unit is not null then
      insert into private.inventory_costs (pharmacy_id, medicine_id, unit_cost) values (p_pharmacy_id, v_medicine, v_unit)
      on conflict (pharmacy_id, medicine_id) do update set unit_cost = excluded.unit_cost, updated_at = now();
    end if;
    -- A real barcode (never a shop's internal code) teaches the shared dictionary; an official code is left alone.
    if v_line.barcode ~ '^([0-9]{8}|[0-9]{12,14})$' and not (length(v_line.barcode) = 13 and left(v_line.barcode, 1) = '2') then
      perform private.barcode_cast_vote(p_pharmacy_id, v_line.barcode, v_medicine, v_uid, false);
    end if;
    update private.purchase_lines set medicine_id = v_medicine, net_total = v_net, sale_price = v_sale where id = v_line.id;
    v_n := v_n + 1;
    v_boxes := v_boxes + v_line.quantity;
  end loop;

  update private.purchase_invoices
  set status = 'approved', subtotal = v_subtotal, total = v_subtotal - v_inv.discount, approved_by = v_uid, approved_at = now(),
      version = version + 1, updated_at = now()
  where id = v_inv.id;

  if v_inv.terms = 'cash' and v_subtotal - v_inv.discount > 0 then
    insert into private.supplier_payments (group_key, pharmacy_id, supplier_id, invoice_id, method, amount, day, created_by)
    values (v_inv.id, p_pharmacy_id, v_inv.supplier_id, v_inv.id, p_method, v_subtotal - v_inv.discount, private.today_nkc(), v_uid);
  end if;

  return jsonb_build_object('lines', v_n, 'boxes', v_boxes, 'new_products', v_new);
end;
$$;

-- -----------------------------------------------------------------------------
-- 8. Rows of a supplier's file -> medicines (exact code or exact name only, never a resemblance)
-- -----------------------------------------------------------------------------
-- p_rows: [{name, codes: [..]}], 300 at most. Returns, in the same order:
--   [{medicine_id, name, form, sale_price}] (all null when nothing matches).
create function public.match_purchase_rows(p_pharmacy_id uuid, p_rows jsonb)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) > 300 then
    raise exception 'invalid_input';
  end if;
  return (
    with q as (
      select e.ordinality as i, private.plain(e.value ->> 'name') as key,
             upper(regexp_replace(btrim(coalesce(e.value ->> 'name', '')), '\s+', ' ', 'g')) as upper_name,
             case when jsonb_typeof(e.value -> 'codes') = 'array' then e.value -> 'codes' else '[]'::jsonb end as codes
      from jsonb_array_elements(p_rows) with ordinality as e
    ),
    mine as (
      select m.id, private.plain(m.name) as key, private.plain(concat_ws(' ', m.name, m.form)) as long_key
      from public.inventory i join public.medicines m on m.id = i.medicine_id where i.pharmacy_id = p_pharmacy_id
    ),
    catalog as (
      select m.id, private.plain(m.name) as key, private.plain(concat_ws(' ', m.name, m.form)) as long_key
      from public.medicines m where private.medicine_visible(m, p_pharmacy_id)
    ),
    found as (
      select q.i, coalesce(
        -- 1. a barcode the pharmacy or the dictionary knows
        (select x.id from jsonb_array_elements_text(q.codes) with ordinality as c(code, n)
         cross join lateral (
           select coalesce(
             private.barcode_medicine(p_pharmacy_id, c.code),
             (select m.id from public.medicines m where m.barcode = private.normalize_barcode(c.code)),
             (select b.medicine_id from public.pharmacy_barcodes b
              where b.pharmacy_id = p_pharmacy_id and b.barcode = private.normalize_barcode(c.code))) as id) x
         where x.id is not null order by c.n limit 1),
        -- 2. the name the pharmacy's own file import used
        (select b.medicine_id from private.bgte_links b
         where b.pharmacy_id = p_pharmacy_id and b.bgte_key = left('n:' || q.upper_name, 200) and b.medicine_id is not null limit 1),
        -- 3. exactly the same name, alone in the stock, else alone in the catalog
        (select min(m.id::text)::uuid from mine m where q.key <> '' and (m.long_key = q.key or m.key = q.key) having count(*) = 1),
        (select min(c.id::text)::uuid from catalog c where q.key <> '' and c.long_key = q.key having count(*) = 1),
        (select min(c.id::text)::uuid from catalog c where q.key <> '' and c.key = q.key having count(*) = 1)
      ) as id
      from q
    )
    select coalesce(jsonb_agg(jsonb_build_object(
             'medicine_id', m.id, 'name', m.name, 'form', m.form,
             'sale_price', (select v.sale_price from public.inventory v where v.pharmacy_id = p_pharmacy_id and v.medicine_id = m.id)
           ) order by f.i), '[]'::jsonb)
    from found f left join public.medicines m on m.id = f.id and private.medicine_visible(m, p_pharmacy_id));
end;
$$;

-- -----------------------------------------------------------------------------
-- 9. The other places that move or delete medicines know about invoice lines
-- -----------------------------------------------------------------------------
do $patch$
declare
  v_def text;
  v_new text;
begin
  -- Merge of two medicines (046): the invoice lines follow.
  v_def := pg_get_functiondef('private.merge_medicine_core(uuid,uuid)'::regprocedure);
  v_new := replace(v_def, 'update private.bgte_links set medicine_id = p_into_id where medicine_id = p_medicine_id;',
    'update private.bgte_links set medicine_id = p_into_id where medicine_id = p_medicine_id;
  update private.purchase_lines set medicine_id = p_into_id where medicine_id = p_medicine_id;');
  if v_new = v_def then raise exception 'patch 056: merge_medicine_core not changed'; end if;
  execute v_new;

  -- Emptying the registry (049): a medicine on an invoice line is kept as a pharmacy product.
  v_def := pg_get_functiondef('public.clear_registry(text,uuid)'::regprocedure);
  v_new := replace(v_def, 'or exists (select 1 from public.reservations r where r.medicine_id = m.id));',
    'or exists (select 1 from public.reservations r where r.medicine_id = m.id)
      or exists (select 1 from private.purchase_lines l where l.medicine_id = m.id));');
  if v_new = v_def then raise exception 'patch 056: clear_registry not changed'; end if;
  execute v_new;
end;
$patch$;

-- -----------------------------------------------------------------------------
-- 10. Privileges
-- -----------------------------------------------------------------------------
revoke all on function public.get_purchase_settings(uuid), public.set_purchase_settings(uuid, boolean), public.list_suppliers(uuid),
  public.save_supplier(uuid, uuid, text, text, text, text, text), public.archive_supplier(uuid, uuid, boolean),
  public.delete_supplier(uuid, uuid), public.list_purchases(uuid, uuid, text, integer, integer), public.get_purchase(uuid, uuid),
  public.save_purchase_draft(uuid, jsonb), public.delete_purchase_draft(uuid, uuid), public.approve_purchase(uuid, uuid, integer, text),
  public.match_purchase_rows(uuid, jsonb)
  from public, anon;
grant execute on function public.get_purchase_settings(uuid), public.set_purchase_settings(uuid, boolean), public.list_suppliers(uuid),
  public.save_supplier(uuid, uuid, text, text, text, text, text), public.archive_supplier(uuid, uuid, boolean),
  public.delete_supplier(uuid, uuid), public.list_purchases(uuid, uuid, text, integer, integer), public.get_purchase(uuid, uuid),
  public.save_purchase_draft(uuid, jsonb), public.delete_purchase_draft(uuid, uuid), public.approve_purchase(uuid, uuid, integer, text),
  public.match_purchase_rows(uuid, jsonb)
  to authenticated;

notify pgrst, 'reload schema';
