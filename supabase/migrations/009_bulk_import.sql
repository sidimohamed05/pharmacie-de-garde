-- Dawaï — 009: import a whole stock list (CSV / Excel, parsed in the browser) in one call.
-- The owner previews the file first; this function re-validates every row and saves
-- everything or nothing (a function call is one transaction: any error rolls it all back).

-- -----------------------------------------------------------------------------
-- clean_text: trim and collapse inner whitespace; empty -> null. Mirrors the client.
-- -----------------------------------------------------------------------------
create function private.clean_text(p_text text)
returns text
language sql immutable set search_path = ''
as $$
  select nullif(regexp_replace(trim(coalesce(p_text, '')), '\s+', ' ', 'g'), '');
$$;
revoke all on function private.clean_text(text) from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- bulk_import_stock
--   p_rows: [{ "name", "dci", "form", "barcode", "quantity" }, ...]  (1..2000 rows)
--   p_mode: 'replace' (quantity = file value) | 'add' (quantity = current + file value)
-- Matching, same order as the preview:
--   1. barcode found in the catalog -> that medicine;
--   2. else same name + form (case-insensitive) -> that medicine
--      (its barcode is filled in if it had none; a different barcode is a conflict);
--   3. else a new catalog medicine is created.
-- Errors (stable keys): not_owner, invalid_mode, import_empty, import_too_many_rows,
--   import_invalid_row, invalid_medicine_name, invalid_barcode, invalid_quantity,
--   barcode_conflict, duplicate_row, barcode_taken, medicine_exists.
--   The row number (1-based, in p_rows) is in the error detail.
-- Returns { imported, created, linked }.
-- -----------------------------------------------------------------------------
create function public.bulk_import_stock(p_pharmacy_id uuid, p_rows jsonb, p_mode text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_row jsonb;
  v_i bigint;
  v_name text;
  v_dci text;
  v_form text;
  v_barcode text;
  v_qty_text text;
  v_qty integer;
  v_id uuid;
  v_existing_barcode text;
  v_seen uuid[] := '{}';
  v_new_qty integer;
  v_created integer := 0;
  v_linked integer := 0;
  v_constraint text;
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_mode is null or p_mode not in ('replace', 'add') then
    raise exception 'invalid_mode';
  end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) = 0 then
    raise exception 'import_empty';
  end if;
  if jsonb_array_length(p_rows) > 2000 then
    raise exception 'import_too_many_rows';
  end if;

  for v_row, v_i in select e.value, e.ordinality from jsonb_array_elements(p_rows) with ordinality as e loop
    if jsonb_typeof(v_row) <> 'object' then
      raise exception 'import_invalid_row' using detail = 'row ' || v_i;
    end if;

    v_name := private.clean_text(v_row ->> 'name');
    v_dci := private.clean_text(v_row ->> 'dci');
    v_form := private.clean_text(v_row ->> 'form');
    v_barcode := private.clean_barcode(v_row ->> 'barcode');
    v_qty_text := trim(coalesce(v_row ->> 'quantity', ''));

    if v_name is null or length(v_name) < 2 or length(v_name) > 200 then
      raise exception 'invalid_medicine_name' using detail = 'row ' || v_i;
    end if;
    if length(coalesce(v_dci, '')) > 200 or length(coalesce(v_form, '')) > 200 then
      raise exception 'import_invalid_row' using detail = 'row ' || v_i;
    end if;
    if v_barcode is not null and not private.valid_barcode(v_barcode) then
      raise exception 'invalid_barcode' using detail = 'row ' || v_i;
    end if;
    if v_qty_text !~ '^[0-9]{1,6}$' or v_qty_text::integer > 100000 then
      raise exception 'invalid_quantity' using detail = 'row ' || v_i;
    end if;
    v_qty := v_qty_text::integer;

    -- 1. by barcode
    v_id := null;
    if v_barcode is not null then
      select id into v_id from public.medicines where barcode = v_barcode;
    end if;

    -- 2. by name + form
    if v_id is null then
      select id, barcode into v_id, v_existing_barcode
      from public.medicines
      where lower(name) = lower(v_name) and lower(coalesce(form, '')) = lower(coalesce(v_form, ''))
      for update;

      if v_id is not null and v_barcode is not null then
        if v_existing_barcode is null then
          update public.medicines set barcode = v_barcode where id = v_id;
          v_linked := v_linked + 1;
        else
          -- The catalog already knows this medicine under another barcode.
          raise exception 'barcode_conflict' using detail = 'row ' || v_i;
        end if;
      end if;
    end if;

    -- 3. new catalog medicine
    if v_id is null then
      begin
        insert into public.medicines (name, dci, form, barcode)
        values (v_name, v_dci, v_form, v_barcode)
        returning id into v_id;
      exception
        when unique_violation then
          get stacked diagnostics v_constraint = constraint_name;
          raise exception '%', case v_constraint when 'medicines_barcode_key' then 'barcode_taken' else 'medicine_exists' end
            using detail = 'row ' || v_i;
      end;
      v_created := v_created + 1;
    end if;

    if v_id = any (v_seen) then
      raise exception 'duplicate_row' using detail = 'row ' || v_i;
    end if;
    v_seen := v_seen || v_id;

    if p_mode = 'replace' then
      insert into public.inventory (pharmacy_id, medicine_id, quantity)
      values (p_pharmacy_id, v_id, v_qty)
      on conflict (pharmacy_id, medicine_id) do update set quantity = excluded.quantity
      returning quantity into v_new_qty;
    else
      insert into public.inventory (pharmacy_id, medicine_id, quantity)
      values (p_pharmacy_id, v_id, v_qty)
      on conflict (pharmacy_id, medicine_id) do update set quantity = public.inventory.quantity + excluded.quantity
      returning quantity into v_new_qty;
    end if;
    if v_new_qty > 100000 then
      raise exception 'invalid_quantity' using detail = 'row ' || v_i;
    end if;
  end loop;

  return jsonb_build_object('imported', cardinality(v_seen), 'created', v_created, 'linked', v_linked);
end;
$$;

revoke all on function public.bulk_import_stock(uuid, jsonb, text) from public, anon;
grant execute on function public.bulk_import_stock(uuid, jsonb, text) to authenticated;
