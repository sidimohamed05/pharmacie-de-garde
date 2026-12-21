-- =============================================================================
-- Dawaï — 027_sales_stats
-- Sale price per pharmacy, a record of every sale, statistics for the owner.
--
--   1. inventory.sale_price (MRU): the pharmacy's own price. Never shown to citizens (they keep
--      seeing the official price of the national registry, 020). Medicines already in stock keep
--      a null price: nothing breaks, the stock page shows « X medicines without a price ».
--   2. private.sales: one row per sale (scan / search, 006–010) and per collected reservation (014),
--      with the unit price of that moment, so old statistics never move when a price changes.
--      No client reads it: only the statistics functions below.
--      Before 027 no sale was recorded. Collected reservations are copied in, without a price:
--      they count as sales, not in the revenue.
--   3. Prices are written by set_stock and add_medicine (new optional p_sale_price), set_sale_price
--      (owner) and import_stock_batch (row key "price"; else the price already set; else the
--      official price).
--   4. pharmacy_catalog also returns official_price (pre-filled price in « Add a medicine »).
--   5. merge_medicine (026) also moves the sales of the copy.
--   6. Statistics (owner only, also the revenue and the sales per member; workers see none):
--      pharmacy_stats(pharmacy, from, to) and pharmacy_sales(pharmacy, from, to) for the CSV.
--      Days in Nouakchott time (UTC+0). At most 366 days.
--
-- Every new public function = private function + wrapper that refuses anonymous users (015).
-- Run once, as a whole, after 026. Then supabase/tests/027_sales_stats_test.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Sale price
-- -----------------------------------------------------------------------------
alter table public.inventory
  add column sale_price numeric(12, 2) check (sale_price is null or (sale_price > 0 and sale_price <= 1000000));

-- A price a pharmacist can type: more than 0, at most 1 000 000 MRU, at most 2 decimals.
create function private.valid_sale_price(p_price numeric)
returns boolean
language sql immutable set search_path = ''
as $$ select p_price is not null and p_price > 0 and p_price <= 1000000 and p_price = round(p_price, 2) $$;

-- Official price of the registry when it can be used as a sale price, else null.
create function private.official_sale_price(p_medicine_id uuid)
returns numeric
language sql stable set search_path = ''
as $$
  select m.official_price from public.medicines m
  where m.id = p_medicine_id and private.valid_sale_price(m.official_price)
$$;

-- -----------------------------------------------------------------------------
-- 2. Sales
-- -----------------------------------------------------------------------------
create table private.sales (
  id uuid primary key default gen_random_uuid(),
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  -- No cascade: a medicine with sales is never deleted (merge_medicine moves them; the undo of an
  -- import catches foreign_key_violation and keeps it). Not « restrict »: that raises another code.
  medicine_id uuid not null references public.medicines (id),
  quantity integer not null check (quantity between 1 and 100000),
  unit_price numeric(12, 2) check (unit_price is null or unit_price > 0),  -- null: no price at that moment
  amount numeric(14, 2) generated always as (quantity * unit_price) stored,
  sold_by uuid references public.profiles (id) on delete set null,
  source text not null check (source in ('sale', 'reservation')),
  reservation_id uuid unique references public.reservations (id) on delete set null,
  sold_at timestamptz not null default now()
);
create index sales_pharmacy_time_idx on private.sales (pharmacy_id, sold_at);
create index sales_medicine_idx on private.sales (medicine_id);
create index sales_sold_by_idx on private.sales (sold_by) where sold_by is not null;

alter table private.sales enable row level security;
revoke all on private.sales from public, anon, authenticated;

-- When the record started (the time 027 was run): shown on the statistics page.
do $$
begin
  execute format(
    'create function private.sales_recorded_since() returns timestamptz language sql immutable set search_path = '''' as %L',
    format('select %L::timestamptz', now()));
end;
$$;

-- Collected reservations of before 027: a sale each, without a price.
insert into private.sales (pharmacy_id, medicine_id, quantity, unit_price, sold_by, source, reservation_id, sold_at)
select r.pharmacy_id, r.medicine_id, r.quantity, null, r.handled_by, 'reservation', r.id, coalesce(r.collected_at, r.updated_at)
from public.reservations r
where r.status = 'collected';

-- -----------------------------------------------------------------------------
-- 3. Sale (018) and collected reservation (014): the sale is recorded with its unit price
-- -----------------------------------------------------------------------------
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

  -- Atomic: two phones selling the last box at the same time cannot both succeed.
  update public.inventory
  set quantity = quantity - p_quantity
  where pharmacy_id = p_pharmacy_id and medicine_id = v_medicine.id and quantity >= p_quantity
  returning quantity, sale_price into v_left, v_price;

  if not found then
    if exists (select 1 from public.inventory where pharmacy_id = p_pharmacy_id and medicine_id = v_medicine.id) then
      raise exception 'insufficient_stock';
    end if;
    raise exception 'not_in_stock_list';
  end if;

  insert into private.sales (pharmacy_id, medicine_id, quantity, unit_price, sold_by, source)
  values (p_pharmacy_id, v_medicine.id, p_quantity, v_price, (select auth.uid()), 'sale');

  return jsonb_build_object('medicine_id', v_medicine.id, 'name', v_medicine.name, 'form', v_medicine.form, 'quantity', v_left,
                            'unit_price', v_price);
end;
$$;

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

  update public.inventory
  set quantity = quantity - v_res.quantity
  where pharmacy_id = v_res.pharmacy_id and medicine_id = v_res.medicine_id and quantity >= v_res.quantity
  returning quantity, sale_price into v_left, v_price;
  if not found then
    if exists (select 1 from public.inventory where pharmacy_id = v_res.pharmacy_id and medicine_id = v_res.medicine_id) then
      raise exception 'insufficient_stock';
    end if;
    raise exception 'not_in_stock_list';
  end if;

  update public.reservations
  set status = 'collected', collected_at = now(), handled_by = (select auth.uid())
  where id = v_res.id;

  insert into private.sales (pharmacy_id, medicine_id, quantity, unit_price, sold_by, source, reservation_id)
  values (v_res.pharmacy_id, v_res.medicine_id, v_res.quantity, v_price, (select auth.uid()), 'reservation', v_res.id);

  return jsonb_build_object('medicine_id', v_res.medicine_id, 'quantity', v_left);
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. Writing the price
-- -----------------------------------------------------------------------------

-- set_stock (003) + p_sale_price. Null keeps the price already set (old calls work unchanged).
drop function public.set_stock(uuid, uuid, integer);
drop function private.set_stock(uuid, uuid, integer);

create function private.set_stock(p_pharmacy_id uuid, p_medicine_id uuid, p_quantity integer, p_sale_price numeric default null)
returns integer
language plpgsql security definer set search_path = ''
as $$
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_quantity is null or p_quantity < 0 or p_quantity > 100000 then
    raise exception 'invalid_quantity';
  end if;
  if p_sale_price is not null and not private.valid_sale_price(p_sale_price) then
    raise exception 'invalid_price';
  end if;
  if not exists (select 1 from public.medicines where id = p_medicine_id) then
    raise exception 'medicine_not_found';
  end if;

  insert into public.inventory as inv (pharmacy_id, medicine_id, quantity, sale_price)
  values (p_pharmacy_id, p_medicine_id, p_quantity, p_sale_price)
  on conflict (pharmacy_id, medicine_id)
  do update set quantity = excluded.quantity, sale_price = coalesce(excluded.sale_price, inv.sale_price);
  return p_quantity;
end;
$$;

create function public.set_stock(p_pharmacy_id uuid, p_medicine_id uuid, p_quantity integer, p_sale_price numeric default null)
returns integer
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.set_stock(p_pharmacy_id => p_pharmacy_id, p_medicine_id => p_medicine_id,
                           p_quantity => p_quantity, p_sale_price => p_sale_price);
end;
$$;
comment on function public.set_stock(uuid, uuid, integer, numeric) is 'Refuses anonymous users (015), then runs private.set_stock.';

-- add_medicine (026) + p_sale_price.
drop function public.add_medicine(uuid, text, text, text, text, integer);
drop function private.add_medicine(uuid, text, text, text, text, integer);

create function private.add_medicine(
  p_pharmacy_id uuid,
  p_name text,
  p_dci text,
  p_form text,
  p_barcode text,
  p_quantity integer,
  p_sale_price numeric default null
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
  p_sale_price numeric default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.add_medicine(p_pharmacy_id => p_pharmacy_id, p_name => p_name, p_dci => p_dci, p_form => p_form,
                              p_barcode => p_barcode, p_quantity => p_quantity, p_sale_price => p_sale_price);
end;
$$;
comment on function public.add_medicine(uuid, text, text, text, text, integer, numeric) is 'Refuses anonymous users (015), then runs private.add_medicine.';

-- Owner: the price of a medicine already in the stock list. Returns it.
create function private.set_sale_price(p_pharmacy_id uuid, p_medicine_id uuid, p_sale_price numeric)
returns numeric
language plpgsql security definer set search_path = ''
as $$
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if not private.valid_sale_price(p_sale_price) then
    raise exception 'invalid_price';
  end if;
  update public.inventory set sale_price = p_sale_price
  where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id;
  if not found then
    raise exception 'not_in_stock_list';
  end if;
  return p_sale_price;
end;
$$;

create function public.set_sale_price(p_pharmacy_id uuid, p_medicine_id uuid, p_sale_price numeric)
returns numeric
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.set_sale_price(p_pharmacy_id => p_pharmacy_id, p_medicine_id => p_medicine_id, p_sale_price => p_sale_price);
end;
$$;
comment on function public.set_sale_price(uuid, uuid, numeric) is 'Refuses anonymous users (015), then runs private.set_sale_price.';

-- import_stock_batch (021) + row key "price": that price; else the price already set; else the
-- official price; else none (the import page asks for it before sending).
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

    insert into public.inventory as inv (pharmacy_id, medicine_id, quantity, sale_price)
    values (v_import.pharmacy_id, v_id, v_new, coalesce(v_price, private.official_sale_price(v_id)))
    on conflict (pharmacy_id, medicine_id)
    do update set quantity = excluded.quantity, sale_price = coalesce(v_price, inv.sale_price, excluded.sale_price);
    insert into public.stock_import_items (import_id, medicine_id, batch, previous_quantity, new_quantity, created_medicine, linked_barcode)
    values (p_import_id, v_id, p_batch, v_previous, v_new, v_created, v_linked);
  end loop;

  update public.stock_imports set batches_done = array_append(batches_done, p_batch) where id = p_import_id;
  return jsonb_build_object('imported', jsonb_array_length(p_rows), 'created', v_count_created, 'already_applied', false);
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. Catalog of a pharmacy (026) + official_price
-- -----------------------------------------------------------------------------
drop function public.pharmacy_catalog(uuid);
create function public.pharmacy_catalog(p_pharmacy_id uuid)
returns table (id uuid, name text, dci text, form text, barcode text, holder text, source text, official_price numeric)
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  return query
    select m.id, m.name, m.dci, m.form,
           coalesce(m.barcode, (select min(b.barcode) from public.pharmacy_barcodes b
                                where b.pharmacy_id = p_pharmacy_id and b.medicine_id = m.id)),
           m.holder, m.source, m.official_price
    from public.medicines m
    where private.medicine_visible(m, p_pharmacy_id);
end;
$$;

-- -----------------------------------------------------------------------------
-- 6. Merge (026): the sales of the copy go to the registry medicine
-- -----------------------------------------------------------------------------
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
-- 7. Statistics (owner only)
-- -----------------------------------------------------------------------------
create function private.stats_time_zone()
returns text
language sql immutable set search_path = ''
as $$ select 'Africa/Nouakchott' $$;

create function private.stats_max_days()
returns integer
language sql immutable set search_path = ''
as $$ select 366 $$;

-- « Low » on the pharmacist side (same value as web/src/pro/stockLevels.ts; citizens see 013's levels).
create function private.pro_low_stock()
returns integer
language sql immutable set search_path = ''
as $$ select 5 $$;

-- From / to: calendar days in Nouakchott, both included.
create function private.pharmacy_stats(p_pharmacy_id uuid, p_from date, p_to date)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_tz constant text := private.stats_time_zone();
  v_low constant integer := private.pro_low_stock();
  v_days integer;
  v_start timestamptz;
  v_end timestamptz;
  v_previous timestamptz;
  v_result jsonb;
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from >= private.stats_max_days() then
    raise exception 'invalid_period';
  end if;
  v_days := p_to - p_from + 1;
  v_start := p_from::timestamp at time zone v_tz;
  v_end := (p_to + 1)::timestamp at time zone v_tz;
  v_previous := (p_from - v_days)::timestamp at time zone v_tz;

  with s as (
    select x.*, x.sold_at at time zone v_tz as local_at
    from private.sales x
    where x.pharmacy_id = p_pharmacy_id and x.sold_at >= v_start and x.sold_at < v_end
  ),
  per_medicine as (
    select s.medicine_id, m.name, m.form,
           sum(s.quantity)::integer as boxes, count(*)::integer as sales, coalesce(sum(s.amount), 0) as revenue,
           count(*) filter (where s.unit_price is null)::integer as unpriced_sales
    from s join public.medicines m on m.id = s.medicine_id
    group by s.medicine_id, m.name, m.form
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
                 'revenue', coalesce(sum(s.amount), 0),
                 'sales', count(*),
                 'boxes', coalesce(sum(s.quantity), 0),
                 'unpriced_sales', count(*) filter (where s.unit_price is null),
                 'unpriced_boxes', coalesce(sum(s.quantity) filter (where s.unit_price is null), 0))
               from s),
    'previous', (select jsonb_build_object(
                   'from', p_from - v_days, 'to', p_from - 1,
                   'revenue', coalesce(sum(x.amount), 0), 'sales', count(*), 'boxes', coalesce(sum(x.quantity), 0))
                 from private.sales x
                 where x.pharmacy_id = p_pharmacy_id and x.sold_at >= v_previous and x.sold_at < v_start),
    'top_by_boxes', coalesce((select jsonb_agg(to_jsonb(t) order by t.rank) from (
                       select p.*, row_number() over (order by p.boxes desc, p.revenue desc, p.name, p.medicine_id) as rank
                       from per_medicine p order by rank limit 10) t), '[]'::jsonb),
    'top_by_revenue', coalesce((select jsonb_agg(to_jsonb(t) order by t.rank) from (
                         select p.*, row_number() over (order by p.revenue desc, p.boxes desc, p.name, p.medicine_id) as rank
                         from per_medicine p where p.revenue > 0 order by rank limit 10) t), '[]'::jsonb),
    'by_day', (select jsonb_agg(jsonb_build_object('day', d.day, 'sales', coalesce(a.sales, 0), 'boxes', coalesce(a.boxes, 0),
                                                   'revenue', coalesce(a.revenue, 0)) order by d.day)
               from (select g::date as day from generate_series(p_from::timestamp, p_to::timestamp, interval '1 day') g) d
               left join (select s.local_at::date as day, count(*) as sales, sum(s.quantity) as boxes, coalesce(sum(s.amount), 0) as revenue
                          from s group by 1) a on a.day = d.day),
    'by_hour', (select jsonb_agg(jsonb_build_object('hour', h.hour, 'sales', coalesce(a.sales, 0), 'boxes', coalesce(a.boxes, 0),
                                                    'revenue', coalesce(a.revenue, 0)) order by h.hour)
                from generate_series(0, 23) as h(hour)
                left join (select extract(hour from s.local_at)::integer as hour, count(*) as sales, sum(s.quantity) as boxes,
                                  coalesce(sum(s.amount), 0) as revenue
                           from s group by 1) a on a.hour = h.hour),
    'reservations', (select jsonb_build_object(
                       'total', count(*),
                       'collected', count(*) filter (where r.status = 'collected'),
                       'cancelled', count(*) filter (where r.status = 'cancelled'),
                       'expired', count(*) filter (where r.status = 'expired'),
                       'rejected', count(*) filter (where r.status = 'rejected'),
                       'open', count(*) filter (where r.status in ('pending', 'accepted')))
                     from r),
    'by_member', coalesce((select jsonb_agg(to_jsonb(t) order by t.revenue desc, t.sales desc, t.name) from (
                    select s.sold_by as user_id, coalesce(nullif(pr.full_name, ''), pr.email) as name,
                           count(*)::integer as sales, sum(s.quantity)::integer as boxes, coalesce(sum(s.amount), 0) as revenue
                    from s left join public.profiles pr on pr.id = s.sold_by
                    group by s.sold_by, pr.full_name, pr.email) t), '[]'::jsonb),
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

create function public.pharmacy_stats(p_pharmacy_id uuid, p_from date, p_to date)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.pharmacy_stats(p_pharmacy_id => p_pharmacy_id, p_from => p_from, p_to => p_to);
end;
$$;
comment on function public.pharmacy_stats(uuid, date, date) is 'Refuses anonymous users (015), then runs private.pharmacy_stats.';

-- Every sale of the period, oldest first (CSV export).
create function private.pharmacy_sales(p_pharmacy_id uuid, p_from date, p_to date)
returns table (sale_id uuid, sold_at timestamptz, medicine_id uuid, name text, form text, quantity integer,
               unit_price numeric, amount numeric, source text, seller text)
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
           coalesce(nullif(pr.full_name, ''), pr.email)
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
               unit_price numeric, amount numeric, source text, seller text)
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return query select * from private.pharmacy_sales(p_pharmacy_id => p_pharmacy_id, p_from => p_from, p_to => p_to);
end;
$$;
comment on function public.pharmacy_sales(uuid, date, date) is 'Refuses anonymous users (015), then runs private.pharmacy_sales.';

-- -----------------------------------------------------------------------------
-- 8. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.valid_sale_price(numeric), private.official_sale_price(uuid), private.sales_recorded_since(),
  private.set_stock(uuid, uuid, integer, numeric), private.add_medicine(uuid, text, text, text, text, integer, numeric),
  private.set_sale_price(uuid, uuid, numeric), private.stats_time_zone(), private.stats_max_days(), private.pro_low_stock(),
  private.pharmacy_stats(uuid, date, date), private.pharmacy_sales(uuid, date, date)
  from public, anon, authenticated;

revoke all on function public.set_stock(uuid, uuid, integer, numeric), public.add_medicine(uuid, text, text, text, text, integer, numeric),
  public.set_sale_price(uuid, uuid, numeric), public.pharmacy_catalog(uuid), public.pharmacy_stats(uuid, date, date),
  public.pharmacy_sales(uuid, date, date)
  from public, anon, authenticated;
grant execute on function public.set_stock(uuid, uuid, integer, numeric), public.add_medicine(uuid, text, text, text, text, integer, numeric),
  public.set_sale_price(uuid, uuid, numeric), public.pharmacy_catalog(uuid), public.pharmacy_stats(uuid, date, date),
  public.pharmacy_sales(uuid, date, date)
  to authenticated;

notify pgrst, 'reload schema';
