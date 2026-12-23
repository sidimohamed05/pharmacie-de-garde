-- =============================================================================
-- Dawaï — 034_expiry_batches
-- Expiry dates, by batch.
--   * private.stock_batches: the DATED batches of a medicine in a pharmacy (quantity, expiry date,
--     optional batch number). No client reads or writes it; everything goes through the functions below.
--   * The quantity in public.inventory stays the total, as before: what is not in a dated batch is
--     "undated" (undated = quantity - sum of the dated batches). Existing medicines are therefore
--     unchanged: all their boxes are undated until the pharmacist adds a date. Invariant:
--     sum(dated batches) <= inventory.quantity (a trigger keeps it when the quantity goes down).
--   * Adding stock with a date: add_stock_batch (owner), and add_medicine / the stock import with a date.
--   * Selling (by scan, by name, or a collected reservation): the batch that expires first goes
--     first (FEFO), then the undated boxes. private.take_stock does it for both.
--   * An expired batch (date before today, Nouakchott) is never sold (insufficient_stock when only
--     expired boxes are left) and is not counted in what citizens see: availability is computed from
--     the SELLABLE quantity = quantity - expired boxes. The date passing changes nothing in the
--     inventory, so private.expiry_daily() (pg_cron, once a day) refreshes availability and queues
--     the reminders. The owner sees expired batches in red and discards them (discard_batch).
--   * Reminder (push, kind expiry_soon): once a day at most, to the owner and the active workers of
--     a pharmacy that has medicines expiring within 3 months; the same batch is not reminded again
--     before 7 days.
--   * Reading: medicine_batches, stock_expiry_summary, expiring_batches (members of the pharmacy).
-- Limits: undoing an import brings the total quantity back but not the batches it replaced; a
-- supervisor merging two medicines moves the batches along.
-- Run once, as a whole, after 033. Then the cron line at the end (SQL Editor, once).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Table
-- -----------------------------------------------------------------------------
create table private.stock_batches (
  id bigint generated always as identity primary key,
  pharmacy_id uuid not null,
  medicine_id uuid not null,
  quantity integer not null check (quantity between 1 and 100000),
  expires_on date not null check (expires_on between date '2000-01-01' and date '2100-01-01'),
  batch_no text check (batch_no is null or char_length(batch_no) between 1 and 40),
  created_at timestamptz not null default now(),
  foreign key (pharmacy_id, medicine_id) references public.inventory (pharmacy_id, medicine_id) on delete cascade
);
alter table private.stock_batches enable row level security;
revoke all on private.stock_batches from public, anon, authenticated;
-- One row per (medicine, date, batch number): the same batch added twice adds up.
create unique index stock_batches_key on private.stock_batches (pharmacy_id, medicine_id, expires_on, (coalesce(batch_no, '')));
create index stock_batches_expiry_idx on private.stock_batches (expires_on);

-- Batches already reminded (one row per batch: the day of the last reminder).
create table private.expiry_reminders (
  batch_id bigint primary key references private.stock_batches (id) on delete cascade,
  notified_on date not null
);
alter table private.expiry_reminders enable row level security;
revoke all on private.expiry_reminders from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 2. Helpers
-- -----------------------------------------------------------------------------
-- Today in Nouakchott.
create function private.today_nkc()
returns date
language sql set search_path = ''
as $$ select (now() at time zone 'Africa/Nouakchott')::date $$;

-- « Expiring soon » = within this many months (the card, the colour, the reminder).
create function private.expiry_soon_months()
returns integer
language sql immutable set search_path = ''
as $$ select 3 $$;

-- Boxes of this medicine in this pharmacy whose batch has expired.
create function private.expired_quantity(p_pharmacy_id uuid, p_medicine_id uuid)
returns integer
language sql set search_path = ''
as $$
  select coalesce(sum(b.quantity), 0)::integer
  from private.stock_batches b
  where b.pharmacy_id = p_pharmacy_id and b.medicine_id = p_medicine_id and b.expires_on < private.today_nkc()
$$;

-- What can be sold (and shown to citizens) out of a quantity: expired boxes do not count.
create function private.sellable_quantity(p_pharmacy_id uuid, p_medicine_id uuid, p_quantity integer)
returns integer
language sql set search_path = ''
as $$ select greatest(0, p_quantity - private.expired_quantity(p_pharmacy_id, p_medicine_id)) $$;

-- -----------------------------------------------------------------------------
-- 3. Citizens: availability comes from the sellable quantity (013's function, one line changed)
-- -----------------------------------------------------------------------------
create or replace function private.sync_availability()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_sellable integer;
begin
  if tg_op = 'DELETE' then
    delete from public.availability
    where pharmacy_id = old.pharmacy_id and medicine_id = old.medicine_id;
    return null;
  end if;

  v_sellable := private.sellable_quantity(new.pharmacy_id, new.medicine_id, new.quantity);
  insert into public.availability as a (pharmacy_id, medicine_id, in_stock, level, updated_at)
  values (new.pharmacy_id, new.medicine_id, v_sellable > 0, private.stock_level(v_sellable), now())
  on conflict (pharmacy_id, medicine_id) do update
    set in_stock = excluded.in_stock, level = excluded.level, updated_at = now()
    where a.in_stock is distinct from excluded.in_stock or a.level is distinct from excluded.level;
  return null;
end;
$$;

-- The quantity goes down (a sale, a correction, an import that replaces): the dated batches must
-- still fit in it. The undated boxes go first (they are what is left over); only if that is not
-- enough, batches are trimmed: expired first, then the one that expires first. A sale has already
-- taken its boxes from the batches (take_stock), so it never gets here with something to trim.
-- Named so that it runs before inventory_sync_availability (triggers run in name order).
create function private.trim_batches()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_excess integer;
  v_row record;
begin
  v_excess := (select coalesce(sum(b.quantity), 0) from private.stock_batches b
               where b.pharmacy_id = new.pharmacy_id and b.medicine_id = new.medicine_id) - new.quantity;
  if v_excess <= 0 then
    return null;
  end if;
  for v_row in
    select b.id, b.quantity from private.stock_batches b
    where b.pharmacy_id = new.pharmacy_id and b.medicine_id = new.medicine_id
    order by (b.expires_on < private.today_nkc()) desc, b.expires_on, b.id
    for update
  loop
    exit when v_excess <= 0;
    if v_row.quantity <= v_excess then
      delete from private.stock_batches where id = v_row.id;
      v_excess := v_excess - v_row.quantity;
    else
      update private.stock_batches set quantity = quantity - v_excess where id = v_row.id;
      v_excess := 0;
    end if;
  end loop;
  return null;
end;
$$;

create trigger inventory_batches_trim
  after update of quantity on public.inventory
  for each row when (new.quantity < old.quantity)
  execute function private.trim_batches();

-- -----------------------------------------------------------------------------
-- 4. Taking boxes out (sale, collected reservation): FEFO, expired never
-- -----------------------------------------------------------------------------
-- Returns the sellable boxes left and the unit price of the moment. Errors as before:
-- not_in_stock_list, insufficient_stock (also when only expired boxes are left).
create function private.take_stock(p_pharmacy_id uuid, p_medicine_id uuid, p_quantity integer)
returns table (quantity_left integer, unit_price numeric)
language plpgsql security definer set search_path = ''
as $$
declare
  v_quantity integer;
  v_price numeric;
  v_expired integer;
  v_need integer := p_quantity;
  v_take integer;
  v_row record;
begin
  -- The row is locked: two phones selling the last box at the same time cannot both succeed.
  select i.quantity, i.sale_price into v_quantity, v_price from public.inventory i
  where i.pharmacy_id = p_pharmacy_id and i.medicine_id = p_medicine_id for update;
  if not found then
    raise exception 'not_in_stock_list';
  end if;
  v_expired := private.expired_quantity(p_pharmacy_id, p_medicine_id);
  if v_quantity - v_expired < p_quantity then
    raise exception 'insufficient_stock';
  end if;

  for v_row in
    select b.id, b.quantity from private.stock_batches b
    where b.pharmacy_id = p_pharmacy_id and b.medicine_id = p_medicine_id and b.expires_on >= private.today_nkc()
    order by b.expires_on, b.id
    for update
  loop
    exit when v_need <= 0;
    v_take := least(v_need, v_row.quantity);
    if v_take = v_row.quantity then
      delete from private.stock_batches where id = v_row.id;
    else
      update private.stock_batches set quantity = quantity - v_take where id = v_row.id;
    end if;
    v_need := v_need - v_take;
  end loop;

  update public.inventory set quantity = quantity - p_quantity
  where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id;
  return query select v_quantity - v_expired - p_quantity, v_price;
end;
$$;

-- Adds a dated batch to a medicine of the pharmacy's stock (created in the list if needed).
-- No permission check: the callers do it. Returns the new total quantity.
create function private.receive_batch(
  p_pharmacy_id uuid, p_medicine_id uuid, p_quantity integer, p_expires_on date, p_batch_no text, p_sale_price numeric
)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_batch text := nullif(btrim(coalesce(p_batch_no, '')), '');
  v_total integer;
begin
  insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price)
  values (p_pharmacy_id, p_medicine_id, 0, coalesce(p_sale_price, private.official_sale_price(p_medicine_id)))
  on conflict (pharmacy_id, medicine_id) do nothing;
  select quantity into v_total from public.inventory
  where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id for update;
  v_total := v_total + p_quantity;
  if v_total > 100000 then
    raise exception 'invalid_quantity';
  end if;
  insert into private.stock_batches as b (pharmacy_id, medicine_id, quantity, expires_on, batch_no)
  values (p_pharmacy_id, p_medicine_id, p_quantity, p_expires_on, v_batch)
  on conflict (pharmacy_id, medicine_id, expires_on, (coalesce(batch_no, '')))
  do update set quantity = b.quantity + excluded.quantity;
  update public.inventory set quantity = v_total, sale_price = coalesce(p_sale_price, sale_price)
  where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id;
  return v_total;
end;
$$;

-- Same checks for every way a date comes in by hand.
create function private.check_new_expiry(p_expires_on date, p_batch_no text)
returns void
language plpgsql set search_path = ''
as $$
begin
  if p_expires_on is null then
    raise exception 'expiry_required';
  end if;
  if p_expires_on < private.today_nkc() then
    raise exception 'expiry_in_past';
  end if;
  if p_expires_on > private.today_nkc() + interval '20 years' then
    raise exception 'invalid_expiry';
  end if;
  if p_batch_no is not null and char_length(btrim(p_batch_no)) > 40 then
    raise exception 'invalid_batch_no';
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. Sale and collected reservation: through take_stock (027 / 029, only the stock block changed)
-- -----------------------------------------------------------------------------
-- sell_medicine (027)
create or replace function private.sell_medicine(
  p_pharmacy_id uuid,
  p_barcode text default null,
  p_quantity integer default 1,
  p_medicine_id uuid default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_barcode text := private.clean_barcode(p_barcode);
  v_medicine public.medicines;
  v_left integer;
  v_price numeric;
begin
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  if p_quantity is null or p_quantity < 1 or p_quantity > 100 then
    raise exception 'invalid_quantity';
  end if;
  if (v_barcode is null) = (p_medicine_id is null) then
    raise exception 'invalid_input';
  end if;

  if p_medicine_id is not null then
    select * into v_medicine from public.medicines where id = p_medicine_id;
    if not found then
      raise exception 'medicine_not_found';
    end if;
  else
    if not private.valid_barcode(v_barcode) then
      raise exception 'invalid_barcode';
    end if;
    select * into v_medicine from public.medicines where barcode = v_barcode;
    if not found then
      select m.* into v_medicine
      from public.pharmacy_barcodes b join public.medicines m on m.id = b.medicine_id
      where b.pharmacy_id = p_pharmacy_id and b.barcode = v_barcode;
    end if;
    if not found then
      raise exception 'barcode_unknown';
    end if;
  end if;

  -- Atomic (the row is locked); the batch that expires first goes first; expired boxes are never sold.
  select t.quantity_left, t.unit_price into v_left, v_price from private.take_stock(p_pharmacy_id, v_medicine.id, p_quantity) t;

  insert into private.sales (pharmacy_id, medicine_id, quantity, unit_price, sold_by, source)
  values (p_pharmacy_id, v_medicine.id, p_quantity, v_price, (select auth.uid()), 'sale');

  return jsonb_build_object('medicine_id', v_medicine.id, 'name', v_medicine.name, 'form', v_medicine.form, 'quantity', v_left,
                            'unit_price', v_price);
end;
$$;

-- mark_reservation_collected (029)
create or replace function private.mark_reservation_collected(p_reservation_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_res public.reservations := private.member_reservation(p_reservation_id);
  v_left integer;
  v_price numeric;
begin
  if private.reservation_status(v_res.status, v_res.expires_at) = 'expired' then
    raise exception 'reservation_expired';
  end if;
  if v_res.status <> 'accepted' then
    raise exception 'not_accepted';
  end if;

  -- Still « accepted » at this moment (the row is locked by member_reservation; checked again here).
  update public.reservations
  set status = 'collected', collected_at = now(), handled_by = (select auth.uid())
  where id = v_res.id and status = 'accepted';
  if not found then
    raise exception 'not_accepted';
  end if;

  select t.quantity_left, t.unit_price into v_left, v_price from private.take_stock(v_res.pharmacy_id, v_res.medicine_id, v_res.quantity) t;

  insert into private.sales (pharmacy_id, medicine_id, quantity, unit_price, sold_by, source, reservation_id)
  values (v_res.pharmacy_id, v_res.medicine_id, v_res.quantity, v_price, (select auth.uid()), 'reservation', v_res.id);

  return jsonb_build_object('medicine_id', v_res.medicine_id, 'quantity', v_left);
end;
$$;

-- -----------------------------------------------------------------------------
-- 6. Import (027) + dated batches per line; merge (027) moves the batches
-- -----------------------------------------------------------------------------
create or replace function public.import_stock_batch(p_import_id uuid, p_batch integer, p_rows jsonb)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_import public.stock_imports;
  v_row jsonb;
  v_i bigint;
  v_name text;
  v_dci text;
  v_form text;
  v_barcode text;
  v_linked text;
  v_qty_text text;
  v_price_text text;
  v_price numeric;
  v_id uuid;
  v_created boolean;
  v_previous integer;
  v_new bigint;
  v_count_created integer := 0;
  v_batches jsonb;
  v_batch jsonb;
  v_batch_sum bigint;
  v_date date;
begin
  perform private.assert_not_anonymous();
  select * into v_import from public.stock_imports where id = p_import_id for update;
  if not found then
    raise exception 'import_not_found';
  end if;
  if not private.is_owner(v_import.pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if v_import.undone_at is not null then
    raise exception 'import_undone';
  end if;
  if p_batch is null or p_batch < 1 or p_batch > v_import.batches then
    raise exception 'invalid_batch';
  end if;
  if p_batch = any (v_import.batches_done) then
    return jsonb_build_object('imported', 0, 'created', 0, 'already_applied', true);
  end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) = 0 then
    raise exception 'import_empty';
  end if;
  if jsonb_array_length(p_rows) > 500 then
    raise exception 'import_too_many_rows';
  end if;

  for v_row, v_i in select e.value, e.ordinality from jsonb_array_elements(p_rows) with ordinality as e loop
    if jsonb_typeof(v_row) <> 'object' then
      raise exception 'import_invalid_row' using detail = 'row ' || v_i;
    end if;
    v_barcode := private.clean_barcode(v_row ->> 'barcode');
    v_qty_text := trim(coalesce(v_row ->> 'quantity', ''));
    v_price_text := trim(coalesce(v_row ->> 'price', ''));
    v_price := null;
    v_id := null;
    v_created := false;
    v_linked := null;
    v_batches := coalesce(v_row -> 'batches', '[]'::jsonb);

    if jsonb_typeof(v_batches) <> 'array' or jsonb_array_length(v_batches) > 20 then
      raise exception 'invalid_batches' using detail = 'row ' || v_i;
    end if;
    if v_barcode is not null and not private.valid_barcode(v_barcode) then
      raise exception 'invalid_barcode' using detail = 'row ' || v_i;
    end if;
    if v_qty_text !~ '^[0-9]{1,6}$' or v_qty_text::integer > 100000 then
      raise exception 'invalid_quantity' using detail = 'row ' || v_i;
    end if;
    if v_price_text <> '' then
      if v_price_text !~ '^[0-9]{1,7}(\.[0-9]{1,2})?$' or not private.valid_sale_price(v_price_text::numeric) then
        raise exception 'invalid_price' using detail = 'row ' || v_i;
      end if;
      v_price := v_price_text::numeric;
    end if;

    if v_row ->> 'medicine_id' is not null then
      begin
        select m.id into v_id from public.medicines m
        where m.id = (v_row ->> 'medicine_id')::uuid and private.medicine_visible(m, v_import.pharmacy_id);
      exception when invalid_text_representation then
        v_id := null;
      end;
      if v_id is null then
        raise exception 'medicine_not_found' using detail = 'row ' || v_i;
      end if;
    else
      v_name := private.clean_text(v_row ->> 'name');
      v_dci := private.clean_text(v_row ->> 'dci');
      v_form := private.clean_text(v_row ->> 'form');
      if v_name is null or length(v_name) < 2 or length(v_name) > 200 then
        raise exception 'invalid_medicine_name' using detail = 'row ' || v_i;
      end if;
      if length(coalesce(v_dci, '')) > 200 or length(coalesce(v_form, '')) > 200 then
        raise exception 'import_invalid_row' using detail = 'row ' || v_i;
      end if;
      -- Another pharmacy may have added it since the review.
      if v_barcode is not null then
        select id into v_id from public.medicines where barcode = v_barcode;
      end if;
      if v_id is null then
        -- The one without a manufacturer, or the only one. Several manufacturers: nothing is guessed.
        select (array_agg(id order by holder_key))[1] into v_id from public.medicines
        where lower(name) = lower(v_name) and lower(coalesce(form, '')) = lower(coalesce(v_form, ''))
        having count(*) = 1 or bool_or(holder_key = '');
      end if;
      if v_id is null then
        insert into public.medicines (name, dci, form, verified, proposed_by)
        values (v_name, v_dci, v_form, false, v_import.pharmacy_id)
        on conflict do nothing
        returning id into v_id;
        if v_id is null then
          -- Added by someone else between the two lines above: trying again finds it.
          raise exception 'medicine_exists' using detail = 'row ' || v_i;
        end if;
        v_created := true;
        v_count_created := v_count_created + 1;
      end if;
    end if;

    if exists (select 1 from public.stock_import_items where import_id = p_import_id and medicine_id = v_id) then
      raise exception 'duplicate_row' using detail = 'row ' || v_i;
    end if;

    if v_barcode is not null and not exists (select 1 from public.medicines o where o.barcode = v_barcode) then
      insert into public.pharmacy_barcodes (pharmacy_id, barcode, medicine_id)
      values (v_import.pharmacy_id, v_barcode, v_id)
      on conflict do nothing
      returning barcode into v_linked;
    end if;

    select quantity into v_previous from public.inventory
    where pharmacy_id = v_import.pharmacy_id and medicine_id = v_id for update;
    v_new := v_qty_text::integer + case when v_import.mode = 'add' then coalesce(v_previous, 0) else 0 end;
    if v_new > 100000 then
      raise exception 'invalid_quantity' using detail = 'row ' || v_i;
    end if;

    -- Dated batches of the row ([{ "quantity": 12, "expires_on": "2027-06-30", "batch_no": "A12" }]):
    -- checked first, their total fits in the quantity of the line; the rest stays undated.
    v_batch_sum := 0;
    for v_batch in select e.value from jsonb_array_elements(v_batches) as e loop
      if jsonb_typeof(v_batch) <> 'object'
         or coalesce(v_batch ->> 'quantity', '') !~ '^[0-9]{1,6}$' or (v_batch ->> 'quantity')::integer < 1
         or coalesce(v_batch ->> 'expires_on', '') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
         or char_length(coalesce(v_batch ->> 'batch_no', '')) > 40 then
        raise exception 'invalid_batches' using detail = 'row ' || v_i;
      end if;
      begin
        v_date := (v_batch ->> 'expires_on')::date;
      exception when others then
        raise exception 'invalid_expiry' using detail = 'row ' || v_i;
      end;
      if v_date < date '2000-01-01' or v_date > private.today_nkc() + interval '20 years' then
        raise exception 'invalid_expiry' using detail = 'row ' || v_i;
      end if;
      v_batch_sum := v_batch_sum + (v_batch ->> 'quantity')::integer;
    end loop;
    if v_batch_sum > v_qty_text::integer then
      raise exception 'invalid_batches' using detail = 'row ' || v_i;
    end if;

    -- « Replace »: the file is the truth, the old batches of this medicine go first (before the quantity
    -- is replaced, so the batches are not trimmed in the wrong order).
    if v_import.mode = 'replace' then
      delete from private.stock_batches where pharmacy_id = v_import.pharmacy_id and medicine_id = v_id;
    end if;

    insert into public.inventory as inv (pharmacy_id, medicine_id, quantity, sale_price)
    values (v_import.pharmacy_id, v_id, v_new, coalesce(v_price, private.official_sale_price(v_id)))
    on conflict (pharmacy_id, medicine_id)
    do update set quantity = excluded.quantity, sale_price = coalesce(v_price, inv.sale_price, excluded.sale_price);

    for v_batch in select e.value from jsonb_array_elements(v_batches) as e loop
      insert into private.stock_batches as b (pharmacy_id, medicine_id, quantity, expires_on, batch_no)
      values (v_import.pharmacy_id, v_id, (v_batch ->> 'quantity')::integer, (v_batch ->> 'expires_on')::date,
              nullif(btrim(coalesce(v_batch ->> 'batch_no', '')), ''))
      on conflict (pharmacy_id, medicine_id, expires_on, (coalesce(batch_no, '')))
      do update set quantity = b.quantity + excluded.quantity;
    end loop;
    insert into public.stock_import_items (import_id, medicine_id, batch, previous_quantity, new_quantity, created_medicine, linked_barcode)
    values (p_import_id, v_id, p_batch, v_previous, v_new, v_created, v_linked);
  end loop;

  update public.stock_imports set batches_done = array_append(batches_done, p_batch) where id = p_import_id;
  return jsonb_build_object('imported', jsonb_array_length(p_rows), 'created', v_count_created, 'already_applied', false);
end;
$$;

-- merge_medicine (027): the batches follow
create or replace function public.merge_medicine(p_medicine_id uuid, p_into_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_from public.medicines;
  v_into public.medicines;
  v_stock integer;
  v_barcodes integer;
  v_reservations integer;
  v_sales integer;
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  if p_medicine_id is not distinct from p_into_id then
    raise exception 'same_medicine';
  end if;
  select * into v_from from public.medicines where id = p_medicine_id for update;
  if not found then
    raise exception 'medicine_not_found';
  end if;
  if v_from.verified then
    raise exception 'not_pharmacy_medicine';
  end if;
  select * into v_into from public.medicines where id = p_into_id for update;
  if not found then
    raise exception 'medicine_not_found';
  end if;
  if not v_into.verified then
    raise exception 'not_registry_medicine';
  end if;

  -- The price of the pharmacy's row of the registry medicine wins; else the copy's.
  insert into public.inventory as inv (pharmacy_id, medicine_id, quantity, sale_price)
  select i.pharmacy_id, p_into_id, i.quantity, i.sale_price from public.inventory i where i.medicine_id = p_medicine_id
  on conflict (pharmacy_id, medicine_id)
  do update set quantity = inv.quantity + excluded.quantity, sale_price = coalesce(inv.sale_price, excluded.sale_price), updated_at = now();
  get diagnostics v_stock = row_count;
  -- The dated batches go with the boxes (034).
  insert into private.stock_batches as b (pharmacy_id, medicine_id, quantity, expires_on, batch_no)
  select s.pharmacy_id, p_into_id, s.quantity, s.expires_on, s.batch_no from private.stock_batches s where s.medicine_id = p_medicine_id
  on conflict (pharmacy_id, medicine_id, expires_on, (coalesce(batch_no, '')))
  do update set quantity = b.quantity + excluded.quantity;
  delete from public.inventory where medicine_id = p_medicine_id;

  -- (pharmacy, barcode) is the key: no barcode can clash. They stay the pharmacies' own (018).
  update public.pharmacy_barcodes set medicine_id = p_into_id where medicine_id = p_medicine_id;
  get diagnostics v_barcodes = row_count;
  update public.reservations set medicine_id = p_into_id where medicine_id = p_medicine_id;
  get diagnostics v_reservations = row_count;
  update private.sales set medicine_id = p_into_id where medicine_id = p_medicine_id;
  get diagnostics v_sales = row_count;

  -- Import lines (018) of this medicine go with it: the undo of an old import no longer touches it.
  delete from public.medicines where id = p_medicine_id;

  perform private.log_admin('medicine_merged', v_from.proposed_by, concat_ws(' ', v_from.name, v_from.form),
    jsonb_build_object('into_id', p_into_id, 'into', concat_ws(' ', v_into.name, v_into.form),
                       'pharmacies', v_stock, 'barcodes', v_barcodes, 'reservations', v_reservations, 'sales', v_sales));
  return jsonb_build_object('pharmacies', v_stock, 'barcodes', v_barcodes, 'reservations', v_reservations, 'sales', v_sales);
end;
$$;

-- -----------------------------------------------------------------------------
-- 7. add_medicine (027) + a first batch (date and batch number)
-- -----------------------------------------------------------------------------
drop function public.add_medicine(uuid, text, text, text, text, integer, numeric);
drop function private.add_medicine(uuid, text, text, text, text, integer, numeric);

create function private.add_medicine(
  p_pharmacy_id uuid,
  p_name text,
  p_dci text,
  p_form text,
  p_barcode text,
  p_quantity integer,
  p_sale_price numeric default null,
  p_expires_on date default null,
  p_batch_no text default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_name text := trim(coalesce(p_name, ''));
  v_form text := nullif(trim(coalesce(p_form, '')), '');
  v_barcode text := private.clean_barcode(p_barcode);
  v_id uuid;
  v_found public.medicines;
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if length(v_name) < 2 or length(v_name) > 200 then
    raise exception 'invalid_medicine_name';
  end if;
  if v_barcode is not null and v_barcode !~ '^[0-9A-Za-z-]{4,64}$' then
    raise exception 'invalid_barcode';
  end if;
  if p_quantity is null or p_quantity < 0 or p_quantity > 100000 then
    raise exception 'invalid_quantity';
  end if;
  if p_sale_price is not null and not private.valid_sale_price(p_sale_price) then
    raise exception 'invalid_price';
  end if;
  -- A date only means something with boxes. The app always asks for it; an older app sends none: undated.
  if p_quantity > 0 and p_expires_on is not null then
    perform private.check_new_expiry(p_expires_on, p_batch_no);
  end if;
  select * into v_found from public.medicines
  where lower(name) = lower(v_name) and lower(coalesce(form, '')) = lower(coalesce(v_form, ''))
  order by verified desc, holder_key, id limit 1;
  if found then
    -- Visible: « already in the catalog, choose it there ». Hidden by a supervisor: used as it is (stays hidden).
    if private.medicine_visible(v_found, p_pharmacy_id) then
      raise exception 'medicine_exists';
    end if;
    v_id := v_found.id;
    v_name := v_found.name;
  else
    -- One pharmacy at a time, so two calls together cannot both pass the limit.
    perform pg_advisory_xact_lock(hashtext('add_medicine:' || p_pharmacy_id::text));
    if (select count(*) from public.medicines m
        where m.proposed_by = p_pharmacy_id and m.created_at > now() - interval '24 hours'
          and not exists (select 1 from public.stock_import_items s where s.medicine_id = m.id and s.created_medicine))
       >= private.manual_medicines_per_day() then
      raise exception 'daily_limit_reached';
    end if;
    insert into public.medicines (name, dci, form, verified, proposed_by)
    values (v_name, nullif(trim(coalesce(p_dci, '')), ''), v_form, false, p_pharmacy_id)
    returning id into v_id;
  end if;

  insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price)
  values (p_pharmacy_id, v_id, p_quantity, p_sale_price);
  if p_quantity > 0 and p_expires_on is not null then
    insert into private.stock_batches (pharmacy_id, medicine_id, quantity, expires_on, batch_no)
    values (p_pharmacy_id, v_id, p_quantity, p_expires_on, nullif(btrim(coalesce(p_batch_no, '')), ''));
  end if;
  if v_barcode is not null then
    -- Refuses a code already used in the catalog or by this pharmacy (barcode_taken): nothing is saved.
    perform private.link_barcode(p_pharmacy_id, v_id, v_barcode);
  end if;

  return jsonb_build_object('id', v_id, 'name', v_name);
exception
  when unique_violation then
    raise exception 'medicine_exists';
end;
$$;

create function public.add_medicine(
  p_pharmacy_id uuid,
  p_name text,
  p_dci text,
  p_form text,
  p_barcode text,
  p_quantity integer,
  p_sale_price numeric default null,
  p_expires_on date default null,
  p_batch_no text default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.add_medicine(p_pharmacy_id => p_pharmacy_id, p_name => p_name, p_dci => p_dci, p_form => p_form,
                              p_barcode => p_barcode, p_quantity => p_quantity, p_sale_price => p_sale_price,
                              p_expires_on => p_expires_on, p_batch_no => p_batch_no);
end;
$$;
comment on function public.add_medicine(uuid, text, text, text, text, integer, numeric, date, text) is 'Refuses anonymous users (015), then runs private.add_medicine.';

-- -----------------------------------------------------------------------------
-- 8. Functions for the app
-- -----------------------------------------------------------------------------
-- Owner: receives a batch (quantity + expiry date, batch number optional). The medicine is added to
-- the stock list if it is not there yet. p_sale_price: sets the price too (else the one already set).
-- Errors: not_owner, invalid_quantity, expiry_required, expiry_in_past, invalid_expiry, invalid_batch_no,
-- medicine_not_found, invalid_price. Returns the new total quantity.
create function public.add_stock_batch(
  p_pharmacy_id uuid,
  p_medicine_id uuid,
  p_quantity integer,
  p_expires_on date,
  p_batch_no text default null,
  p_sale_price numeric default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_total integer;
begin
  perform private.assert_not_anonymous();
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_quantity is null or p_quantity < 1 or p_quantity > 100000 then
    raise exception 'invalid_quantity';
  end if;
  perform private.check_new_expiry(p_expires_on, p_batch_no);
  if p_sale_price is not null and not private.valid_sale_price(p_sale_price) then
    raise exception 'invalid_price';
  end if;
  if not exists (select 1 from public.medicines where id = p_medicine_id) then
    raise exception 'medicine_not_found';
  end if;
  v_total := private.receive_batch(p_pharmacy_id, p_medicine_id, p_quantity, p_expires_on, p_batch_no, p_sale_price);
  return jsonb_build_object('quantity', v_total);
end;
$$;

-- Owner: throws a batch away (an expired one, usually). The boxes leave the stock. Returns the new quantity.
create function public.discard_batch(p_pharmacy_id uuid, p_batch_id bigint)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_batch private.stock_batches;
  v_total integer;
begin
  perform private.assert_not_anonymous();
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  select * into v_batch from private.stock_batches where id = p_batch_id and pharmacy_id = p_pharmacy_id for update;
  if not found then
    raise exception 'batch_not_found';
  end if;
  delete from private.stock_batches where id = v_batch.id;
  update public.inventory set quantity = quantity - v_batch.quantity
  where pharmacy_id = v_batch.pharmacy_id and medicine_id = v_batch.medicine_id
  returning quantity into v_total;
  return v_total;
end;
$$;

-- Members: the dated batches of one medicine, the one that expires first on top.
-- state: expired (date passed), soon (within 3 months), ok. Undated boxes are the rest of the quantity.
create function public.medicine_batches(p_pharmacy_id uuid, p_medicine_id uuid)
returns table (id bigint, quantity integer, expires_on date, batch_no text, state text)
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  return query
    select b.id, b.quantity, b.expires_on, b.batch_no,
           case when b.expires_on < private.today_nkc() then 'expired'
                when b.expires_on <= private.today_nkc() + make_interval(months => private.expiry_soon_months()) then 'soon'
                else 'ok' end
    from private.stock_batches b
    where b.pharmacy_id = p_pharmacy_id and b.medicine_id = p_medicine_id
    order by b.expires_on, b.id;
end;
$$;

-- Members: one row per medicine that has dated batches (the stock list and the sale screen use it).
-- expired / soon / dated: boxes; next_expiry: the nearest date not yet passed (null if none).
create function public.stock_expiry_summary(p_pharmacy_id uuid)
returns table (medicine_id uuid, expired integer, soon integer, dated integer, next_expiry date)
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  return query
    select b.medicine_id,
           (coalesce(sum(b.quantity) filter (where b.expires_on < private.today_nkc()), 0))::integer,
           (coalesce(sum(b.quantity) filter (where b.expires_on >= private.today_nkc()
              and b.expires_on <= private.today_nkc() + make_interval(months => private.expiry_soon_months())), 0))::integer,
           (sum(b.quantity))::integer,
           min(b.expires_on) filter (where b.expires_on >= private.today_nkc())
    from private.stock_batches b
    where b.pharmacy_id = p_pharmacy_id
    group by b.medicine_id;
end;
$$;

-- Members: expired batches and those expiring within p_months (1 to 12, 3 by default), by date. At most 500.
create function public.expiring_batches(p_pharmacy_id uuid, p_months integer default 3)
returns table (id bigint, medicine_id uuid, name text, form text, quantity integer, expires_on date, batch_no text, state text)
language plpgsql security definer set search_path = ''
as $$
declare
  v_until date := private.today_nkc() + make_interval(months => least(greatest(coalesce(p_months, 3), 1), 12));
begin
  perform private.assert_not_anonymous();
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  return query
    select b.id, b.medicine_id, m.name, m.form, b.quantity, b.expires_on, b.batch_no,
           case when b.expires_on < private.today_nkc() then 'expired' else 'soon' end
    from private.stock_batches b
    join public.medicines m on m.id = b.medicine_id
    where b.pharmacy_id = p_pharmacy_id and b.expires_on <= v_until
    order by b.expires_on, m.name, b.id
    limit 500;
end;
$$;

-- -----------------------------------------------------------------------------
-- 9. Once a day: availability and reminders
-- -----------------------------------------------------------------------------
alter table public.push_outbox drop constraint push_outbox_kind_check;
alter table public.push_outbox add constraint push_outbox_kind_check
  check (kind in ('reservation_new', 'reservation_accepted', 'reservation_rejected', 'subscription_ending', 'expiry_soon'));

-- A date passing changes no inventory row, so the public availability of the medicines that have an
-- expired batch is recomputed here (and broadcast to the citizens watching them, as for any change).
-- Returns how many availability rows changed.
create function private.refresh_expired_availability()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_count integer;
begin
  with expired as (
    select b.pharmacy_id, b.medicine_id, sum(b.quantity)::integer as boxes
    from private.stock_batches b
    where b.expires_on < private.today_nkc()
    group by b.pharmacy_id, b.medicine_id
  ), target as (
    select i.pharmacy_id, i.medicine_id, greatest(0, i.quantity - e.boxes) as sellable
    from expired e
    join public.inventory i on i.pharmacy_id = e.pharmacy_id and i.medicine_id = e.medicine_id
  )
  update public.availability a
  set in_stock = t.sellable > 0, level = private.stock_level(t.sellable), updated_at = now()
  from target t
  where a.pharmacy_id = t.pharmacy_id and a.medicine_id = t.medicine_id
    and (a.in_stock is distinct from (t.sellable > 0) or a.level is distinct from private.stock_level(t.sellable));
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

-- One notification per pharmacy and day at most, for the owner and the active workers who have a device,
-- when batches expire within 3 months (or have expired and are still in the stock). A batch is not
-- reminded again before 7 days; the count is of the medicines reminded today. Returns how many pharmacies.
create function private.queue_expiry_reminders()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_today date := private.today_nkc();
  v_until date := private.today_nkc() + make_interval(months => private.expiry_soon_months());
  v_row record;
  v_count integer := 0;
begin
  for v_row in
    select b.pharmacy_id, p.name,
           count(distinct b.medicine_id) filter (where b.expires_on >= v_today) as soon,
           count(distinct b.medicine_id) filter (where b.expires_on < v_today) as expired
    from private.stock_batches b
    join public.pharmacies p on p.id = b.pharmacy_id
    left join private.expiry_reminders r on r.batch_id = b.id
    where not p.is_demo and b.expires_on <= v_until
      and (r.batch_id is null or r.notified_on <= v_today - 7)
    group by b.pharmacy_id, p.name
  loop
    perform private.queue_push(m.user_id, 'expiry_soon',
      jsonb_build_object('pharmacy', v_row.name, 'count', v_row.soon, 'expired', v_row.expired))
    from public.pharmacy_members m
    where m.pharmacy_id = v_row.pharmacy_id and m.status = 'active';
    insert into private.expiry_reminders (batch_id, notified_on)
    select b.id, v_today from private.stock_batches b
    where b.pharmacy_id = v_row.pharmacy_id and b.expires_on <= v_until
    on conflict (batch_id) do update set notified_on = excluded.notified_on
      where private.expiry_reminders.notified_on <= v_today - 7;
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

-- The only line pg_cron runs (see the end of this file).
create function private.expiry_daily()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_availability integer := private.refresh_expired_availability();
  v_reminders integer := private.queue_expiry_reminders();
begin
  return jsonb_build_object('availability', v_availability, 'reminders', v_reminders);
end;
$$;

-- -----------------------------------------------------------------------------
-- 10. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.today_nkc(), private.expiry_soon_months(), private.expired_quantity(uuid, uuid),
  private.sellable_quantity(uuid, uuid, integer), private.trim_batches(), private.take_stock(uuid, uuid, integer),
  private.receive_batch(uuid, uuid, integer, date, text, numeric), private.check_new_expiry(date, text),
  private.add_medicine(uuid, text, text, text, text, integer, numeric, date, text),
  private.refresh_expired_availability(), private.queue_expiry_reminders(), private.expiry_daily()
  from public, anon, authenticated;
revoke all on function public.add_medicine(uuid, text, text, text, text, integer, numeric, date, text),
  public.add_stock_batch(uuid, uuid, integer, date, text, numeric), public.discard_batch(uuid, bigint),
  public.medicine_batches(uuid, uuid), public.stock_expiry_summary(uuid), public.expiring_batches(uuid, integer)
  from public, anon;
grant execute on function public.add_medicine(uuid, text, text, text, text, integer, numeric, date, text),
  public.add_stock_batch(uuid, uuid, integer, date, text, numeric), public.discard_batch(uuid, bigint),
  public.medicine_batches(uuid, uuid), public.stock_expiry_summary(uuid), public.expiring_batches(uuid, integer)
  to authenticated;

notify pgrst, 'reload schema';

-- =============================================================================
-- pg_cron (once, after this file; the extension is already on for 032 — see docs/PUSH.md, step 9):
--
--   select cron.schedule('dawai-expiry-daily', '5 0 * * *', $$select private.expiry_daily()$$);
--
-- 00:05 every day (Nouakchott = UTC). Check: select jobname, schedule, active from cron.job;
-- Stop: select cron.unschedule('dawai-expiry-daily');
-- Also fine by hand at any time (nothing is queued twice): select private.expiry_daily();
-- =============================================================================
