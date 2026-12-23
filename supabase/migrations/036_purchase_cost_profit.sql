-- Dawaï — 036: purchase price per batch, profit, and the sale price shown to citizens.
--
--   * private.stock_batches.unit_cost: purchase price of one box of the batch (optional). The same batch
--     added twice adds up with a weighted average; if either side has no price the batch has none.
--   * private.sales.unit_cost: at each sale (sell_medicine, collected reservation) the purchase price of the
--     boxes taken in FEFO order is saved with the sale, as the sale price was in 027 (weighted average over
--     the batches taken; null as soon as one box taken has no purchase price, e.g. undated boxes).
--   * private.sales_daily: cost, costed_revenue, costed_count. Profit = costed_revenue - cost over the sales
--     that have BOTH prices; the others are counted apart (uncosted_sales) and left out of the profit.
--   * private.can_see_profit(pharmacy): ONE function decides who sees profit (today: the owner only).
--     To add a supervisor / viewer later, change this function only. Workers enter purchase prices
--     (add_stock_batch) but never see profit or totals.
--   * Citizens: get_medicine_availability and get_pharmacy_medicine_level return the pharmacy's SALE price of
--     the medicine asked (one at a time, 025). Never a list, never the purchase price or the profit.
--   * Import: optional "cost" per row. CSV export: unit_cost / cost / profit columns, owner only.
--   * add_stock_batch: any active member (before: owner) so a worker receiving stock can enter the
--     purchase price; a worker cannot set the sale price (not_owner).

-- -----------------------------------------------------------------------------
-- 1. Columns
-- -----------------------------------------------------------------------------
alter table private.stock_batches
  add column unit_cost numeric(12, 2) check (unit_cost is null or (unit_cost > 0 and unit_cost <= 10000000));
alter table private.sales
  add column unit_cost numeric(14, 4) check (unit_cost is null or (unit_cost >= 0 and unit_cost <= 10000000));
alter table private.sales_daily
  add column cost numeric(16, 2) not null default 0,
  add column costed_revenue numeric(16, 2) not null default 0,
  add column costed_count integer not null default 0 check (costed_count >= 0);

-- -----------------------------------------------------------------------------
-- 2. Helpers
-- -----------------------------------------------------------------------------
create function private.valid_cost(p_cost numeric)
returns boolean
language sql immutable set search_path = ''
as $$ select p_cost is not null and p_cost > 0 and p_cost <= 10000000 and p_cost = round(p_cost, 2) $$;

-- Cost of a batch when two lots of boxes merge: weighted average, unknown if either side is unknown.
create function private.merge_cost(p_old_quantity integer, p_old_cost numeric, p_new_quantity integer, p_new_cost numeric)
returns numeric
language sql immutable set search_path = ''
as $$
  select case when p_old_cost is null or p_new_cost is null then null
              else round((p_old_quantity * p_old_cost + p_new_quantity * p_new_cost) / (p_old_quantity + p_new_quantity), 2) end
$$;

-- The single place that says who sees profit (and purchase prices in reports).
create function private.can_see_profit(p_pharmacy_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$ select private.is_owner(p_pharmacy_id) $$;

-- -----------------------------------------------------------------------------
-- 3. Receiving a batch
-- -----------------------------------------------------------------------------
drop function public.add_stock_batch(uuid, uuid, integer, date, text, numeric);
drop function private.receive_batch(uuid, uuid, integer, date, text, numeric);
create function private.receive_batch(
  p_pharmacy_id uuid, p_medicine_id uuid, p_quantity integer, p_expires_on date, p_batch_no text, p_sale_price numeric,
  p_unit_cost numeric default null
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
  insert into private.stock_batches as b (pharmacy_id, medicine_id, quantity, expires_on, batch_no, unit_cost)
  values (p_pharmacy_id, p_medicine_id, p_quantity, p_expires_on, v_batch, p_unit_cost)
  on conflict (pharmacy_id, medicine_id, expires_on, (coalesce(batch_no, '')))
  do update set quantity = b.quantity + excluded.quantity,
    unit_cost = private.merge_cost(b.quantity, b.unit_cost, excluded.quantity, excluded.unit_cost);
  update public.inventory set quantity = v_total, sale_price = coalesce(p_sale_price, sale_price)
  where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id;
  return v_total;
end;
$$;

-- Active member (owner or worker): receives a batch. Errors: not_member, not_owner (a worker sets a sale price),
-- invalid_quantity, expiry_required, expiry_in_past, invalid_expiry, invalid_batch_no, medicine_not_found,
-- invalid_price, invalid_cost. Returns the new total quantity.
create function public.add_stock_batch(
  p_pharmacy_id uuid,
  p_medicine_id uuid,
  p_quantity integer,
  p_expires_on date,
  p_batch_no text default null,
  p_sale_price numeric default null,
  p_unit_cost numeric default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_total integer;
begin
  perform private.assert_not_anonymous();
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  if p_sale_price is not null and not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_quantity is null or p_quantity < 1 or p_quantity > 100000 then
    raise exception 'invalid_quantity';
  end if;
  perform private.check_new_expiry(p_expires_on, p_batch_no);
  if p_sale_price is not null and not private.valid_sale_price(p_sale_price) then
    raise exception 'invalid_price';
  end if;
  if p_unit_cost is not null and not private.valid_cost(p_unit_cost) then
    raise exception 'invalid_cost';
  end if;
  if not exists (select 1 from public.medicines where id = p_medicine_id) then
    raise exception 'medicine_not_found';
  end if;
  v_total := private.receive_batch(p_pharmacy_id, p_medicine_id, p_quantity, p_expires_on, p_batch_no, p_sale_price, p_unit_cost);
  return jsonb_build_object('quantity', v_total);
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. Functions rewritten from 029 / 034 / 026 (only the cost / price lines change)
-- -----------------------------------------------------------------------------

-- take_stock (034): also returns the purchase price of what was taken (null if any box has none).
drop function private.take_stock(uuid, uuid, integer);
create function private.take_stock(p_pharmacy_id uuid, p_medicine_id uuid, p_quantity integer)
returns table (quantity_left integer, unit_price numeric, unit_cost numeric)
language plpgsql security definer set search_path = ''
as $$
declare
  v_quantity integer;
  v_price numeric;
  v_expired integer;
  v_need integer := p_quantity;
  v_take integer;
  v_row record;
  v_cost_sum numeric := 0;
  v_unknown boolean := false;   -- some boxes taken have no purchase price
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
    select b.id, b.quantity, b.unit_cost from private.stock_batches b
    where b.pharmacy_id = p_pharmacy_id and b.medicine_id = p_medicine_id and b.expires_on >= private.today_nkc()
    order by b.expires_on, b.id
    for update
  loop
    exit when v_need <= 0;
    v_take := least(v_need, v_row.quantity);
    if v_row.unit_cost is null then
      v_unknown := true;
    else
      v_cost_sum := v_cost_sum + v_take * v_row.unit_cost;
    end if;
    if v_take = v_row.quantity then
      delete from private.stock_batches where id = v_row.id;
    else
      update private.stock_batches set quantity = quantity - v_take where id = v_row.id;
    end if;
    v_need := v_need - v_take;
  end loop;

  if v_need > 0 then
    v_unknown := true;   -- undated boxes: no purchase price
  end if;

  update public.inventory set quantity = quantity - p_quantity
  where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id;
  return query select v_quantity - v_expired - p_quantity, v_price,
                       case when v_unknown then null else round(v_cost_sum / p_quantity, 4) end;
end;
$$;

-- sell_medicine (034): the purchase price of the batch sold is saved with the sale.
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
  v_cost numeric;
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
  select t.quantity_left, t.unit_price, t.unit_cost into v_left, v_price, v_cost from private.take_stock(p_pharmacy_id, v_medicine.id, p_quantity) t;

  insert into private.sales (pharmacy_id, medicine_id, quantity, unit_price, unit_cost, sold_by, source)
  values (p_pharmacy_id, v_medicine.id, p_quantity, v_price, v_cost, (select auth.uid()), 'sale');

  return jsonb_build_object('medicine_id', v_medicine.id, 'name', v_medicine.name, 'form', v_medicine.form, 'quantity', v_left,
                            'unit_price', v_price);
end;
$$;

-- mark_reservation_collected (034): same.
create or replace function private.mark_reservation_collected(p_reservation_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_res public.reservations := private.member_reservation(p_reservation_id);
  v_left integer;
  v_price numeric;
  v_cost numeric;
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

  select t.quantity_left, t.unit_price, t.unit_cost into v_left, v_price, v_cost from private.take_stock(v_res.pharmacy_id, v_res.medicine_id, v_res.quantity) t;

  insert into private.sales (pharmacy_id, medicine_id, quantity, unit_price, unit_cost, sold_by, source, reservation_id)
  values (v_res.pharmacy_id, v_res.medicine_id, v_res.quantity, v_price, v_cost, (select auth.uid()), 'reservation', v_res.id);

  return jsonb_build_object('medicine_id', v_res.medicine_id, 'quantity', v_left);
end;
$$;

-- add_medicine (034) + purchase price of the first batch.
drop function public.add_medicine(uuid, text, text, text, text, integer, numeric, date, text);
drop function private.add_medicine(uuid, text, text, text, text, integer, numeric, date, text);
create function private.add_medicine(
  p_pharmacy_id uuid,
  p_name text,
  p_dci text,
  p_form text,
  p_barcode text,
  p_quantity integer,
  p_sale_price numeric default null,
  p_expires_on date default null,
  p_batch_no text default null,
  p_unit_cost numeric default null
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
  if p_unit_cost is not null and not private.valid_cost(p_unit_cost) then
    raise exception 'invalid_cost';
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
    insert into private.stock_batches (pharmacy_id, medicine_id, quantity, expires_on, batch_no, unit_cost)
    values (p_pharmacy_id, v_id, p_quantity, p_expires_on, nullif(btrim(coalesce(p_batch_no, '')), ''), p_unit_cost);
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
  p_batch_no text default null,
  p_unit_cost numeric default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.add_medicine(p_pharmacy_id => p_pharmacy_id, p_name => p_name, p_dci => p_dci, p_form => p_form,
                              p_barcode => p_barcode, p_quantity => p_quantity, p_sale_price => p_sale_price,
                              p_expires_on => p_expires_on, p_batch_no => p_batch_no, p_unit_cost => p_unit_cost);
end;
$$;
comment on function public.add_medicine(uuid, text, text, text, text, integer, numeric, date, text, numeric) is 'Refuses anonymous users (015), then runs private.add_medicine.';

-- import_stock_batch (034): optional "cost" per row (purchase price of the boxes of its dated batches).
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
  v_cost_text text;
  v_cost numeric;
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
    v_cost := null;
    v_cost_text := trim(coalesce(v_row ->> 'cost', ''));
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
    if v_cost_text <> '' then
      if v_cost_text !~ '^[0-9]{1,7}(\.[0-9]{1,2})?$' or not private.valid_cost(v_cost_text::numeric) then
        raise exception 'invalid_cost' using detail = 'row ' || v_i;
      end if;
      v_cost := v_cost_text::numeric;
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
      insert into private.stock_batches as b (pharmacy_id, medicine_id, quantity, expires_on, batch_no, unit_cost)
      values (v_import.pharmacy_id, v_id, (v_batch ->> 'quantity')::integer, (v_batch ->> 'expires_on')::date,
              nullif(btrim(coalesce(v_batch ->> 'batch_no', '')), ''), v_cost)
      on conflict (pharmacy_id, medicine_id, expires_on, (coalesce(batch_no, '')))
      do update set quantity = b.quantity + excluded.quantity,
    unit_cost = private.merge_cost(b.quantity, b.unit_cost, excluded.quantity, excluded.unit_cost);
    end loop;
    insert into public.stock_import_items (import_id, medicine_id, batch, previous_quantity, new_quantity, created_medicine, linked_barcode)
    values (p_import_id, v_id, p_batch, v_previous, v_new, v_created, v_linked);
  end loop;

  update public.stock_imports set batches_done = array_append(batches_done, p_batch) where id = p_import_id;
  return jsonb_build_object('imported', jsonb_array_length(p_rows), 'created', v_count_created, 'already_applied', false);
end;
$$;

-- merge_medicine (034): the purchase prices of the batches follow.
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
  insert into private.stock_batches as b (pharmacy_id, medicine_id, quantity, expires_on, batch_no, unit_cost)
  select s.pharmacy_id, p_into_id, s.quantity, s.expires_on, s.batch_no, s.unit_cost from private.stock_batches s where s.medicine_id = p_medicine_id
  on conflict (pharmacy_id, medicine_id, expires_on, (coalesce(batch_no, '')))
  do update set quantity = b.quantity + excluded.quantity,
    unit_cost = private.merge_cost(b.quantity, b.unit_cost, excluded.quantity, excluded.unit_cost);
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

-- Summaries (029): cost columns.
drop function private.sales_summary_add(integer, uuid, uuid, uuid, timestamptz, integer, numeric, numeric);
create function private.sales_summary_add(
  p_sign integer, p_pharmacy_id uuid, p_medicine_id uuid, p_sold_by uuid, p_sold_at timestamptz,
  p_quantity integer, p_unit_price numeric, p_amount numeric, p_unit_cost numeric
)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_local timestamp := p_sold_at at time zone private.stats_time_zone();
  v_day date := v_local::date;
  v_hour smallint := extract(hour from v_local)::smallint;
  v_revenue numeric := coalesce(p_amount, 0);
  v_unpriced integer := (p_unit_price is null)::integer;
  -- Profit counts only sales that have both a sale price and a purchase price.
  v_costed integer := (p_unit_price is not null and p_unit_cost is not null)::integer;
  v_cost numeric := case when v_costed = 1 then round(p_quantity * p_unit_cost, 2) else 0 end;
  v_costed_revenue numeric := case when v_costed = 1 then v_revenue else 0 end;
begin
  if p_sign = 1 then
    insert into private.sales_daily as d (pharmacy_id, day, medicine_id, sales_count, units, revenue, unpriced_count, unpriced_units,
                                          cost, costed_revenue, costed_count)
    values (p_pharmacy_id, v_day, p_medicine_id, 1, p_quantity, v_revenue, v_unpriced, v_unpriced * p_quantity,
            v_cost, v_costed_revenue, v_costed)
    on conflict (pharmacy_id, day, medicine_id) do update
    set sales_count = d.sales_count + 1, units = d.units + excluded.units, revenue = d.revenue + excluded.revenue,
        unpriced_count = d.unpriced_count + excluded.unpriced_count, unpriced_units = d.unpriced_units + excluded.unpriced_units,
        cost = d.cost + excluded.cost, costed_revenue = d.costed_revenue + excluded.costed_revenue,
        costed_count = d.costed_count + excluded.costed_count;

    insert into private.sales_hourly as h (pharmacy_id, day, hour, sold_by, sales_count, units, revenue, unpriced_count)
    values (p_pharmacy_id, v_day, v_hour, p_sold_by, 1, p_quantity, v_revenue, v_unpriced)
    on conflict (pharmacy_id, day, hour, sold_by) do update
    set sales_count = h.sales_count + 1, units = h.units + excluded.units, revenue = h.revenue + excluded.revenue,
        unpriced_count = h.unpriced_count + excluded.unpriced_count;
  else
    -- The row may already be gone (pharmacy deleted: both cascade). Last sale of a row: the row goes.
    delete from private.sales_daily
    where pharmacy_id = p_pharmacy_id and day = v_day and medicine_id = p_medicine_id and sales_count = 1;
    if not found then
      update private.sales_daily
      set sales_count = sales_count - 1, units = units - p_quantity, revenue = revenue - v_revenue,
          unpriced_count = unpriced_count - v_unpriced, unpriced_units = unpriced_units - v_unpriced * p_quantity,
          cost = cost - v_cost, costed_revenue = costed_revenue - v_costed_revenue, costed_count = costed_count - v_costed
      where pharmacy_id = p_pharmacy_id and day = v_day and medicine_id = p_medicine_id;
    end if;

    delete from private.sales_hourly
    where pharmacy_id = p_pharmacy_id and day = v_day and hour = v_hour and sold_by is not distinct from p_sold_by
      and sales_count = 1;
    if not found then
      update private.sales_hourly
      set sales_count = sales_count - 1, units = units - p_quantity, revenue = revenue - v_revenue,
          unpriced_count = unpriced_count - v_unpriced
      where pharmacy_id = p_pharmacy_id and day = v_day and hour = v_hour and sold_by is not distinct from p_sold_by;
    end if;
  end if;
end;
$$;

create or replace function private.sales_to_summary()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'UPDATE'
     and (old.pharmacy_id, old.medicine_id, old.sold_by, old.sold_at, old.quantity, old.unit_price, old.unit_cost)
         is not distinct from (new.pharmacy_id, new.medicine_id, new.sold_by, new.sold_at, new.quantity, new.unit_price, new.unit_cost) then
    return null;  -- e.g. reservation_id set to null: nothing counted changes
  end if;
  if tg_op in ('UPDATE', 'DELETE') then
    perform private.sales_summary_add(-1, old.pharmacy_id, old.medicine_id, old.sold_by, old.sold_at,
                                      old.quantity, old.unit_price, old.amount, old.unit_cost);
  end if;
  if tg_op in ('UPDATE', 'INSERT') then
    perform private.sales_summary_add(1, new.pharmacy_id, new.medicine_id, new.sold_by, new.sold_at,
                                      new.quantity, new.unit_price, new.amount, new.unit_cost);
  end if;
  return null;
end;
$$;

create or replace function private.rebuild_sales_summary(p_from date default null, p_to date default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_tz constant text := private.stats_time_zone();
  v_start timestamptz := case when p_from is not null then p_from::timestamp at time zone v_tz end;
  v_end timestamptz := case when p_to is not null then (p_to + 1)::timestamp at time zone v_tz end;
  v_daily bigint;
  v_hourly bigint;
begin
  lock table private.sales in share row exclusive mode;
  delete from private.sales_daily where (p_from is null or day >= p_from) and (p_to is null or day <= p_to);
  delete from private.sales_hourly where (p_from is null or day >= p_from) and (p_to is null or day <= p_to);

  insert into private.sales_daily (pharmacy_id, day, medicine_id, sales_count, units, revenue, unpriced_count, unpriced_units,
                                   cost, costed_revenue, costed_count)
  select s.pharmacy_id, (s.sold_at at time zone v_tz)::date, s.medicine_id, count(*), sum(s.quantity), coalesce(sum(s.amount), 0),
         count(*) filter (where s.unit_price is null), coalesce(sum(s.quantity) filter (where s.unit_price is null), 0),
         coalesce(sum(round(s.quantity * s.unit_cost, 2)) filter (where s.unit_price is not null and s.unit_cost is not null), 0),
         coalesce(sum(s.amount) filter (where s.unit_price is not null and s.unit_cost is not null), 0),
         count(*) filter (where s.unit_price is not null and s.unit_cost is not null)
  from private.sales s
  where (v_start is null or s.sold_at >= v_start) and (v_end is null or s.sold_at < v_end)
  group by 1, 2, 3;
  get diagnostics v_daily = row_count;

  insert into private.sales_hourly (pharmacy_id, day, hour, sold_by, sales_count, units, revenue, unpriced_count)
  select s.pharmacy_id, (s.sold_at at time zone v_tz)::date, extract(hour from s.sold_at at time zone v_tz)::smallint, s.sold_by,
         count(*), sum(s.quantity), coalesce(sum(s.amount), 0), count(*) filter (where s.unit_price is null)
  from private.sales s
  where (v_start is null or s.sold_at >= v_start) and (v_end is null or s.sold_at < v_end)
  group by 1, 2, 3, 4;
  get diagnostics v_hourly = row_count;

  return jsonb_build_object('daily_rows', v_daily, 'hourly_rows', v_hourly);
end;
$$;

-- Statistics (029): + profit block (owner only, through private.can_see_profit).
create or replace function private.pharmacy_stats(p_pharmacy_id uuid, p_from date, p_to date)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_tz constant text := private.stats_time_zone();
  v_low constant integer := private.pro_low_stock();
  v_days integer;
  v_start timestamptz;
  v_end timestamptz;
  v_result jsonb;
  v_profit boolean;
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  v_profit := private.can_see_profit(p_pharmacy_id);
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from >= private.stats_max_days() then
    raise exception 'invalid_period';
  end if;
  v_days := p_to - p_from + 1;
  v_start := p_from::timestamp at time zone v_tz;
  v_end := (p_to + 1)::timestamp at time zone v_tz;

  -- A row's revenue counts only if the row has a priced sale (027: no priced sale = revenue 0, not 0.00).
  with d as (
    select x.*, x.sales_count > x.unpriced_count as priced
    from private.sales_daily x
    where x.pharmacy_id = p_pharmacy_id and x.day between p_from and p_to
  ),
  h as (
    select x.*, x.sales_count > x.unpriced_count as priced
    from private.sales_hourly x
    where x.pharmacy_id = p_pharmacy_id and x.day between p_from and p_to
  ),
  per_medicine as (
    select d.medicine_id, m.name, m.form,
           sum(d.units)::integer as boxes, sum(d.sales_count)::integer as sales,
           coalesce(sum(d.revenue) filter (where d.priced), 0) as revenue,
           sum(d.unpriced_count)::integer as unpriced_sales,
           coalesce(sum(d.costed_revenue) - sum(d.cost), 0) as profit
    from d join public.medicines m on m.id = d.medicine_id
    group by d.medicine_id, m.name, m.form
  ),
  r as (
    select private.reservation_status(x.status, x.expires_at) as status
    from public.reservations x
    where x.pharmacy_id = p_pharmacy_id and x.created_at >= v_start and x.created_at < v_end
  )
  select jsonb_build_object(
    'period', jsonb_build_object('from', p_from, 'to', p_to, 'days', v_days, 'time_zone', v_tz),
    'recorded_since', private.sales_recorded_since(),
    'totals', (select jsonb_build_object(
                 'revenue', coalesce(sum(d.revenue) filter (where d.priced), 0),
                 'sales', coalesce(sum(d.sales_count), 0),
                 'boxes', coalesce(sum(d.units), 0),
                 'unpriced_sales', coalesce(sum(d.unpriced_count), 0),
                 'unpriced_boxes', coalesce(sum(d.unpriced_units), 0))
               from d),
    'previous', (select jsonb_build_object(
                   'from', p_from - v_days, 'to', p_from - 1,
                   'revenue', coalesce(sum(x.revenue) filter (where x.sales_count > x.unpriced_count), 0),
                   'sales', coalesce(sum(x.sales_count), 0), 'boxes', coalesce(sum(x.units), 0))
                 from private.sales_daily x
                 where x.pharmacy_id = p_pharmacy_id and x.day between p_from - v_days and p_from - 1),
    'top_by_boxes', coalesce((select jsonb_agg(to_jsonb(t) order by t.rank) from (
                       select p.medicine_id, p.name, p.form, p.boxes, p.sales, p.revenue, p.unpriced_sales,
                              row_number() over (order by p.boxes desc, p.revenue desc, p.name, p.medicine_id) as rank
                       from per_medicine p order by rank limit 10) t), '[]'::jsonb),
    'profit', case when v_profit then (select jsonb_build_object(
                 'profit', coalesce(sum(d.costed_revenue) - sum(d.cost), 0),
                 'revenue', coalesce(sum(d.costed_revenue), 0),
                 'cost', coalesce(sum(d.cost), 0),
                 'margin_pct', case when coalesce(sum(d.costed_revenue), 0) > 0
                                    then round((sum(d.costed_revenue) - sum(d.cost)) * 100 / sum(d.costed_revenue), 1) end,
                 'costed_sales', coalesce(sum(d.costed_count), 0),
                 'uncosted_sales', coalesce(sum(d.sales_count - d.costed_count), 0))
               from d) end,
    'top_by_profit', case when v_profit then coalesce((select jsonb_agg(to_jsonb(t) order by t.rank) from (
                       select p.medicine_id, p.name, p.form, p.boxes, p.profit,
                              row_number() over (order by p.profit desc, p.boxes desc, p.name, p.medicine_id) as rank
                       from per_medicine p where p.profit > 0 order by rank limit 10) t), '[]'::jsonb) end,
    'top_by_revenue', coalesce((select jsonb_agg(to_jsonb(t) order by t.rank) from (
                         select p.medicine_id, p.name, p.form, p.boxes, p.sales, p.revenue, p.unpriced_sales,
                                row_number() over (order by p.revenue desc, p.boxes desc, p.name, p.medicine_id) as rank
                         from per_medicine p where p.revenue > 0 order by rank limit 10) t), '[]'::jsonb),
    'by_day', (select jsonb_agg(jsonb_build_object('day', g.day, 'sales', coalesce(a.sales, 0), 'boxes', coalesce(a.boxes, 0),
                                                   'revenue', coalesce(a.revenue, 0)) order by g.day)
               from (select x::date as day from generate_series(p_from::timestamp, p_to::timestamp, interval '1 day') x) g
               left join (select d.day, sum(d.sales_count) as sales, sum(d.units) as boxes,
                                 coalesce(sum(d.revenue) filter (where d.priced), 0) as revenue
                          from d group by d.day) a on a.day = g.day),
    'by_hour', (select jsonb_agg(jsonb_build_object('hour', hh.hour, 'sales', coalesce(a.sales, 0), 'boxes', coalesce(a.boxes, 0),
                                                    'revenue', coalesce(a.revenue, 0)) order by hh.hour)
                from generate_series(0, 23) as hh(hour)
                left join (select h.hour, sum(h.sales_count) as sales, sum(h.units) as boxes,
                                  coalesce(sum(h.revenue) filter (where h.priced), 0) as revenue
                           from h group by h.hour) a on a.hour = hh.hour),
    'reservations', (select jsonb_build_object(
                       'total', count(*),
                       'collected', count(*) filter (where r.status = 'collected'),
                       'cancelled', count(*) filter (where r.status = 'cancelled'),
                       'expired', count(*) filter (where r.status = 'expired'),
                       'rejected', count(*) filter (where r.status = 'rejected'),
                       'open', count(*) filter (where r.status in ('pending', 'accepted')))
                     from r),
    'by_member', coalesce((select jsonb_agg(to_jsonb(t) order by t.revenue desc, t.sales desc, t.name, t.user_id) from (
                    select h.sold_by as user_id, coalesce(nullif(pr.full_name, ''), pr.email) as name,
                           sum(h.sales_count)::integer as sales, sum(h.units)::integer as boxes,
                           coalesce(sum(h.revenue) filter (where h.priced), 0) as revenue
                    from h left join public.profiles pr on pr.id = h.sold_by
                    group by h.sold_by, pr.full_name, pr.email) t), '[]'::jsonb),
    -- Now, whatever the period.
    'stock', (select jsonb_build_object(
                'low_threshold', v_low,
                'out', count(*) filter (where i.quantity = 0),
                'low', count(*) filter (where i.quantity between 1 and v_low),
                'unpriced', count(*) filter (where i.sale_price is null),
                'items', coalesce((select jsonb_agg(to_jsonb(t) order by t.quantity, t.name, t.medicine_id) from (
                           select i2.medicine_id, m.name, m.form, i2.quantity
                           from public.inventory i2 join public.medicines m on m.id = i2.medicine_id
                           where i2.pharmacy_id = p_pharmacy_id and i2.quantity <= v_low
                           order by i2.quantity, m.name, i2.medicine_id limit 20) t), '[]'::jsonb))
              from public.inventory i where i.pharmacy_id = p_pharmacy_id)
  ) into v_result;
  return v_result;
end;
$$;

-- CSV export (027): + purchase price and profit columns, for whoever can see profit (the owner) only.
drop function public.pharmacy_sales(uuid, date, date);
drop function private.pharmacy_sales(uuid, date, date);
create function private.pharmacy_sales(p_pharmacy_id uuid, p_from date, p_to date)
returns table (sale_id uuid, sold_at timestamptz, medicine_id uuid, name text, form text, quantity integer,
               unit_price numeric, amount numeric, source text, seller text, unit_cost numeric, cost numeric, profit numeric)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_tz constant text := private.stats_time_zone();
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from >= private.stats_max_days() then
    raise exception 'invalid_period';
  end if;
  return query
    select s.id, s.sold_at, s.medicine_id, m.name, m.form, s.quantity, s.unit_price, s.amount, s.source,
           coalesce(nullif(pr.full_name, ''), pr.email),
           case when private.can_see_profit(p_pharmacy_id) then s.unit_cost end,
           case when private.can_see_profit(p_pharmacy_id) and s.unit_cost is not null then round(s.quantity * s.unit_cost, 2) end,
           case when private.can_see_profit(p_pharmacy_id) and s.unit_cost is not null and s.unit_price is not null
                then round(s.amount - s.quantity * s.unit_cost, 2) end
    from private.sales s
    join public.medicines m on m.id = s.medicine_id
    left join public.profiles pr on pr.id = s.sold_by
    where s.pharmacy_id = p_pharmacy_id
      and s.sold_at >= (p_from::timestamp at time zone v_tz) and s.sold_at < ((p_to + 1)::timestamp at time zone v_tz)
    order by s.sold_at, s.id;
end;
$$;

create function public.pharmacy_sales(p_pharmacy_id uuid, p_from date, p_to date)
returns table (sale_id uuid, sold_at timestamptz, medicine_id uuid, name text, form text, quantity integer,
               unit_price numeric, amount numeric, source text, seller text, unit_cost numeric, cost numeric, profit numeric)
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return query select * from private.pharmacy_sales(p_pharmacy_id => p_pharmacy_id, p_from => p_from, p_to => p_to);
end;
$$;
comment on function public.pharmacy_sales(uuid, date, date) is 'Refuses anonymous users (015), then runs private.pharmacy_sales.';

-- Citizen: the pharmacy sale price of the medicine searched (one medicine at a time, 025).
drop function public.get_medicine_availability(uuid);
create or replace function public.get_medicine_availability(p_medicine_id uuid)
returns table (
  pharmacy_id uuid,
  name text,
  quartier text,
  address text,
  phone text,
  whatsapp text,
  lat double precision,
  lng double precision,
  maps_url text,
  is_demo boolean,
  on_duty_today boolean,
  level text,
  open_until timestamptz,
  verified boolean,
  sale_price numeric
)
language sql stable security definer set search_path = ''
as $$
  with now_local as (
    select (now() at time zone 'Africa/Nouakchott')::date as today
  )
  select
    p.id, p.name, p.quartier, p.address, p.phone, p.whatsapp, p.lat, p.lng, p.maps_url, p.is_demo,
    s.on_duty_today,
    a.level,
    (
      -- End of the shift running right now (a shift may end after midnight).
      select max(shift.ends_at)
      from public.work_schedule w
      cross join lateral (
        select
          (w.date + w.start_time) at time zone 'Africa/Nouakchott' as starts_at,
          (case when w.end_time > w.start_time then w.date + w.end_time
                else w.date + 1 + w.end_time end) at time zone 'Africa/Nouakchott' as ends_at
      ) shift
      where w.pharmacy_id = p.id
        and w.date between (select today from now_local) - 1 and (select today from now_local)
        and now() >= shift.starts_at
        and now() < shift.ends_at
    ) as open_until,
    private.pharmacy_verified(p.id),
    -- The price of THIS medicine (never a list, never the purchase price).
    (select i.sale_price from public.inventory i where i.pharmacy_id = p.id and i.medicine_id = p_medicine_id)
  from public.availability a
  join public.pharmacies p on p.id = a.pharmacy_id
  join public.pharmacy_status s on s.pharmacy_id = a.pharmacy_id
  where a.medicine_id = p_medicine_id
    and a.level in ('available', 'low')
    and s.is_open
    and a.pharmacy_id not in (select private.offline_pharmacies())
    and not exists (select 1 from public.medicines m where m.id = p_medicine_id and m.hidden_at is not null)
  order by p.name;
$$;

create or replace function public.get_pharmacy_medicine_level(p_pharmacy_id uuid, p_medicine_id uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select case
    when p_pharmacy_id in (select private.offline_pharmacies())
      then jsonb_build_object('level', null, 'stock_online', false)
    else jsonb_build_object(
      'level', coalesce((select a.level from public.availability a
                         join public.medicines m on m.id = a.medicine_id and m.hidden_at is null
                         where a.pharmacy_id = p_pharmacy_id and a.medicine_id = p_medicine_id), 'out'),
      'stock_online', true,
      'sale_price', (select i.sale_price from public.inventory i
                     join public.availability a on a.pharmacy_id = i.pharmacy_id and a.medicine_id = i.medicine_id
                     where i.pharmacy_id = p_pharmacy_id and i.medicine_id = p_medicine_id and a.level in ('available', 'low')))
  end;
$$;

-- Batches of a medicine (034): + the purchase price, only for whoever can see profit (the owner).
drop function public.medicine_batches(uuid, uuid);
create function public.medicine_batches(p_pharmacy_id uuid, p_medicine_id uuid)
returns table (id bigint, quantity integer, expires_on date, batch_no text, state text, unit_cost numeric)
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
                else 'ok' end,
           case when private.can_see_profit(p_pharmacy_id) then b.unit_cost end
    from private.stock_batches b
    where b.pharmacy_id = p_pharmacy_id and b.medicine_id = p_medicine_id
    order by b.expires_on, b.id;
end;
$$;


-- -----------------------------------------------------------------------------
-- 5. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.valid_cost(numeric), private.merge_cost(integer, numeric, integer, numeric),
  private.can_see_profit(uuid), private.take_stock(uuid, uuid, integer),
  private.receive_batch(uuid, uuid, integer, date, text, numeric, numeric),
  private.add_medicine(uuid, text, text, text, text, integer, numeric, date, text, numeric),
  private.sales_summary_add(integer, uuid, uuid, uuid, timestamptz, integer, numeric, numeric, numeric),
  private.sales_to_summary(), private.rebuild_sales_summary(date, date), private.pharmacy_sales(uuid, date, date)
  from public, anon, authenticated;
revoke all on function public.add_stock_batch(uuid, uuid, integer, date, text, numeric, numeric),
  public.add_medicine(uuid, text, text, text, text, integer, numeric, date, text, numeric),
  public.pharmacy_sales(uuid, date, date), public.get_medicine_availability(uuid), public.medicine_batches(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.add_stock_batch(uuid, uuid, integer, date, text, numeric, numeric),
  public.add_medicine(uuid, text, text, text, text, integer, numeric, date, text, numeric),
  public.pharmacy_sales(uuid, date, date), public.medicine_batches(uuid, uuid) to authenticated;
grant execute on function public.get_medicine_availability(uuid) to anon, authenticated;

notify pgrst, 'reload schema';
