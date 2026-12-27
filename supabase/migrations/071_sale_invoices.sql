-- =============================================================================
-- Dawaï — 071_sale_invoices
--   A numbered invoice for a sale of the log, only when somebody asks for it.
--   * Header settings per pharmacy (name, NIF, phones, bank, logo), shared by its devices.
--   * Numbers FAC-<year>-0001, counted per pharmacy and year, taken on the server under a row lock: no number is
--     given twice and none is skipped (a failed call gives its number back with the rollback). Same form as the
--     internal supplier number of 060 (INT-…), but its own counter: a supplier invoice never makes a hole here.
--   * One invoice per sale: asked again, the same one is shown. What it says is frozen when it is issued.
--   Sales, stock, till and statistics are only read, never changed.
-- Run once, as a whole, after 070. Then supabase/tests/071_sale_invoices_test.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Tables (no client access: functions only)
-- -----------------------------------------------------------------------------
create table private.invoice_settings (
  pharmacy_id uuid primary key references public.pharmacies (id) on delete cascade,
  name text not null check (char_length(name) between 1 and 120),
  nif text check (char_length(nif) <= 40),
  phones text[] not null default '{}' check (cardinality(phones) <= 4),
  bank_name text check (char_length(bank_name) <= 80),
  bank_account text check (char_length(bank_account) <= 60),
  logo text check (char_length(logo) <= 300000),          -- a small data: image, prepared by the app
  updated_at timestamptz not null default now(),
  updated_by uuid references public.profiles (id) on delete set null
);
alter table private.invoice_settings enable row level security;
revoke all on private.invoice_settings from public, anon, authenticated;

create table private.sale_invoice_counters (
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  year integer not null,
  last integer not null,
  primary key (pharmacy_id, year)
);
alter table private.sale_invoice_counters enable row level security;
revoke all on private.sale_invoice_counters from public, anon, authenticated;

create table private.sale_invoices (
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  sale_key uuid not null,                                 -- the ticket (or the line of a sale without one)
  year integer not null,
  seq integer not null,
  number text not null,
  issued_at timestamptz not null default now(),
  issued_by uuid references public.profiles (id) on delete set null,
  sold_at timestamptz not null,
  header jsonb not null,
  customer text,                                          -- null: « Client cash »
  lines jsonb not null,
  subtotal numeric(14, 2) not null,
  discount numeric(14, 2) not null,
  total numeric(14, 2) not null,
  primary key (pharmacy_id, sale_key),
  unique (pharmacy_id, year, seq)
);
alter table private.sale_invoices enable row level security;
revoke all on private.sale_invoices from public, anon, authenticated;
create index sale_invoices_issued_by_idx on private.sale_invoices (issued_by) where issued_by is not null;

-- -----------------------------------------------------------------------------
-- 2. Header settings
-- -----------------------------------------------------------------------------
-- Before anything is saved: the pharmacy's name and phone, saved = false.
create function private.invoice_header(p_pharmacy_id uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'saved', s.pharmacy_id is not null,
    'name', coalesce(s.name, p.name),
    'nif', s.nif,
    'phones', to_jsonb(coalesce(s.phones, case when p.phone is null then '{}'::text[] else array[p.phone] end)),
    'bank_name', s.bank_name,
    'bank_account', s.bank_account)
  from public.pharmacies p
  left join private.invoice_settings s on s.pharmacy_id = p.id
  where p.id = p_pharmacy_id;
$$;

create function public.get_invoice_settings(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_member(p_pharmacy_id);
  return private.invoice_header(p_pharmacy_id)
    || jsonb_build_object('logo', (select s.logo from private.invoice_settings s where s.pharmacy_id = p_pharmacy_id));
end;
$$;

-- Owner / co-owner. Errors: not_member, viewer_read_only, subscription_inactive, not_owner, invalid_input.
create function public.set_invoice_settings(
  p_pharmacy_id uuid, p_name text, p_nif text, p_phones text[], p_bank_name text, p_bank_account text, p_logo text
)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_nif text := nullif(btrim(coalesce(p_nif, '')), '');
  v_bank text := nullif(btrim(coalesce(p_bank_name, '')), '');
  v_account text := nullif(btrim(coalesce(p_bank_account, '')), '');
  v_logo text := nullif(p_logo, '');
  v_phones text[];
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  select coalesce(array_agg(btrim(u.phone) order by u.i), '{}') into v_phones
  from unnest(coalesce(p_phones, '{}'::text[])) with ordinality as u(phone, i)
  where btrim(coalesce(u.phone, '')) <> '';
  if char_length(v_name) not between 1 and 120
     or char_length(v_nif) > 40 or char_length(v_bank) > 80 or char_length(v_account) > 60
     or cardinality(v_phones) > 4
     or exists (select 1 from unnest(v_phones) as u(phone) where u.phone !~ '^[0-9+ ().-]{3,30}$')
     or (v_logo is not null and (char_length(v_logo) > 300000 or v_logo !~ '^data:image/(png|jpeg);base64,[A-Za-z0-9+/=]+$'))
  then
    raise exception 'invalid_input';
  end if;
  insert into private.invoice_settings (pharmacy_id, name, nif, phones, bank_name, bank_account, logo, updated_by)
  values (p_pharmacy_id, v_name, v_nif, v_phones, v_bank, v_account, v_logo, (select auth.uid()))
  on conflict (pharmacy_id) do update
  set name = excluded.name, nif = excluded.nif, phones = excluded.phones, bank_name = excluded.bank_name,
      bank_account = excluded.bank_account, logo = excluded.logo, updated_at = now(), updated_by = excluded.updated_by;
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. Invoices
-- -----------------------------------------------------------------------------
-- The sale exists and the signed-in member may see it (the log's rule, 041: a worker sees only his own).
create function private.assert_sale_visible(p_pharmacy_id uuid, p_sale_key uuid)
returns void
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not exists (
    select 1 from private.sales s
    where s.pharmacy_id = p_pharmacy_id and (s.cart_id = p_sale_key or (s.cart_id is null and s.id = p_sale_key))
      and (private.can_see_profit(p_pharmacy_id) or s.sold_by = (select auth.uid()))
  ) then
    raise exception 'sale_not_found';
  end if;
end;
$$;

-- The stored invoice as the app shows it (null: none). « returned »: boxes given back AFTER it was issued.
create function private.invoice_json(p_pharmacy_id uuid, p_sale_key uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'number', i.number, 'issued_at', i.issued_at, 'sold_at', i.sold_at, 'header', i.header,
    'logo', (select s.logo from private.invoice_settings s where s.pharmacy_id = i.pharmacy_id),
    'customer', i.customer, 'lines', i.lines, 'subtotal', i.subtotal, 'discount', i.discount, 'total', i.total,
    'returned', case
      when not exists (select 1 from private.sale_returns r
                       where r.pharmacy_id = i.pharmacy_id and r.sale_key = i.sale_key and r.created_at > i.issued_at) then null
      when not exists (select 1 from private.sales s
                       where s.pharmacy_id = i.pharmacy_id and (s.cart_id = i.sale_key or (s.cart_id is null and s.id = i.sale_key))
                         and s.quantity > (select coalesce(sum(x.quantity), 0) from private.sale_return_lines x where x.sale_id = s.id))
        then 'full'
      else 'partial' end)
  from private.sale_invoices i
  where i.pharmacy_id = p_pharmacy_id and i.sale_key = p_sale_key;
$$;

-- Reads only: never takes a number. Errors: not_member, subscription_inactive, sale_not_found.
create function public.sale_invoice(p_pharmacy_id uuid, p_sale_key uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_member(p_pharmacy_id);
  perform private.assert_sale_visible(p_pharmacy_id, p_sale_key);
  return private.invoice_json(p_pharmacy_id, p_sale_key);
end;
$$;

-- Issues the invoice of a sale, or gives back the one it already has. Boxes already returned are left out.
-- Errors: not_member, viewer_read_only, subscription_inactive, sale_not_found, sale_returned, price_missing,
-- invalid_input.
create function public.create_sale_invoice(p_pharmacy_id uuid, p_sale_key uuid, p_customer text default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer text := nullif(btrim(coalesce(p_customer, '')), '');
  v_year integer := extract(year from private.today_nkc())::integer;
  v_seq integer;
  v_lines jsonb;
  v_subtotal numeric;
  v_total numeric;
  v_unpriced boolean;
  v_sold_at timestamptz;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  perform private.assert_sale_visible(p_pharmacy_id, p_sale_key);
  if char_length(v_customer) > 120 then
    raise exception 'invalid_input';
  end if;
  -- Two devices on the same sale: the second waits here, then finds the invoice of the first.
  perform pg_advisory_xact_lock(hashtextextended('sale_invoice:' || p_pharmacy_id || ':' || p_sale_key, 0));
  if exists (select 1 from private.sale_invoices i where i.pharmacy_id = p_pharmacy_id and i.sale_key = p_sale_key) then
    return private.invoice_json(p_pharmacy_id, p_sale_key);
  end if;

  with line as (
    select s.id, s.medicine_id, s.sold_at, s.unit_price,
           s.quantity - coalesce(x.quantity, 0) as quantity,
           s.amount - coalesce(x.amount, 0) as amount
    from private.sales s
    left join lateral (
      select sum(r.quantity)::integer as quantity, sum(r.amount) as amount
      from private.sale_return_lines r where r.sale_id = s.id
    ) x on true
    where s.pharmacy_id = p_pharmacy_id and (s.cart_id = p_sale_key or (s.cart_id is null and s.id = p_sale_key))
  )
  select
    coalesce(jsonb_agg(jsonb_build_object(
      'code', coalesce(m.barcode,
                       (select min(b.barcode) from public.pharmacy_barcodes b
                        where b.pharmacy_id = p_pharmacy_id and b.medicine_id = m.id),
                       (select pp.code from private.private_products pp where pp.medicine_id = m.id)),
      'name', concat_ws(' ', m.name, m.form),
      'quantity', l.quantity,
      'unit_price', l.unit_price,
      'subtotal', round(l.quantity * l.unit_price, 2)
    ) order by m.name, l.id) filter (where l.quantity > 0), '[]'::jsonb),
    coalesce(sum(round(l.quantity * l.unit_price, 2)) filter (where l.quantity > 0), 0),
    coalesce(sum(l.amount) filter (where l.quantity > 0), 0),
    coalesce(bool_or(l.unit_price is null) filter (where l.quantity > 0), false),
    max(l.sold_at)
  into v_lines, v_subtotal, v_total, v_unpriced, v_sold_at
  from line l
  join public.medicines m on m.id = l.medicine_id;

  if jsonb_array_length(v_lines) = 0 then
    raise exception 'sale_returned';
  end if;
  if v_unpriced then
    raise exception 'price_missing';
  end if;
  if v_customer is null then
    select c.name into v_customer
    from private.sale_payments y
    join private.customers c on c.id = y.customer_id
    where y.ticket_id = p_sale_key
    order by y.id limit 1;
  end if;

  -- The counter row stays locked until the end of the transaction: sales of one pharmacy are numbered one after
  -- the other, and a call that fails gives the number back.
  insert into private.sale_invoice_counters as c (pharmacy_id, year, last)
  values (p_pharmacy_id, v_year, 1)
  on conflict (pharmacy_id, year) do update set last = c.last + 1
  returning c.last into v_seq;

  insert into private.sale_invoices
    (pharmacy_id, sale_key, year, seq, number, issued_by, sold_at, header, customer, lines, subtotal, discount, total)
  values
    (p_pharmacy_id, p_sale_key, v_year, v_seq,
     'FAC-' || v_year || '-' || lpad(v_seq::text, greatest(4, length(v_seq::text)), '0'),
     (select auth.uid()), v_sold_at, private.invoice_header(p_pharmacy_id) - 'saved', v_customer, v_lines,
     v_subtotal, v_subtotal - v_total, v_total);
  return private.invoice_json(p_pharmacy_id, p_sale_key);
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.invoice_header(uuid), private.assert_sale_visible(uuid, uuid),
  private.invoice_json(uuid, uuid) from public, anon, authenticated;
revoke all on function public.get_invoice_settings(uuid),
  public.set_invoice_settings(uuid, text, text, text[], text, text, text),
  public.sale_invoice(uuid, uuid), public.create_sale_invoice(uuid, uuid, text) from public, anon;
grant execute on function public.get_invoice_settings(uuid),
  public.set_invoice_settings(uuid, text, text, text[], text, text, text),
  public.sale_invoice(uuid, uuid), public.create_sale_invoice(uuid, uuid, text) to authenticated;

notify pgrst, 'reload schema';
