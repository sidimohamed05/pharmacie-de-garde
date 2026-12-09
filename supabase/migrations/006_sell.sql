-- =============================================================================
-- Dawaï — 006_sell
-- Sale by barcode (owner and workers) and barcode linking (owner).
-- Stock only goes down through sell_medicine; the inventory trigger (001) then
-- updates the public availability ("Unavailable" at 0) live for citizens.
-- Errors are stable keys translated by the front-end.
-- =============================================================================

-- Barcodes are looked up and stored in a normalized form (spaces removed, see 003).
create function private.valid_barcode(p_barcode text)
returns boolean
language sql immutable set search_path = ''
as $$ select p_barcode ~ '^[0-9A-Za-z-]{4,64}$' $$;
revoke all on function private.valid_barcode(text) from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- sell_medicine: any active member sells p_quantity boxes of the scanned medicine.
-- Returns {medicine_id, name, form, quantity (left)}.
-- -----------------------------------------------------------------------------
create function public.sell_medicine(p_pharmacy_id uuid, p_barcode text, p_quantity integer default 1)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_barcode text := private.clean_barcode(p_barcode);
  v_medicine public.medicines;
  v_left integer;
begin
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  if p_quantity is null or p_quantity < 1 or p_quantity > 100 then
    raise exception 'invalid_quantity';
  end if;
  if v_barcode is null or not private.valid_barcode(v_barcode) then
    raise exception 'invalid_barcode';
  end if;

  select * into v_medicine from public.medicines where barcode = v_barcode;
  if not found then
    raise exception 'barcode_unknown';
  end if;

  -- Atomic: two phones selling the last box at the same time cannot both succeed.
  update public.inventory
  set quantity = quantity - p_quantity
  where pharmacy_id = p_pharmacy_id and medicine_id = v_medicine.id and quantity >= p_quantity
  returning quantity into v_left;

  if not found then
    if exists (select 1 from public.inventory where pharmacy_id = p_pharmacy_id and medicine_id = v_medicine.id) then
      raise exception 'insufficient_stock';
    end if;
    raise exception 'not_in_stock_list';
  end if;

  return jsonb_build_object('medicine_id', v_medicine.id, 'name', v_medicine.name, 'form', v_medicine.form, 'quantity', v_left);
end;
$$;

-- -----------------------------------------------------------------------------
-- link_barcode: the owner attaches a scanned barcode to a catalog medicine that has none.
-- This is how the shared catalog gets its barcodes.
-- -----------------------------------------------------------------------------
create function public.link_barcode(p_pharmacy_id uuid, p_medicine_id uuid, p_barcode text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_barcode text := private.clean_barcode(p_barcode);
  v_medicine public.medicines;
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if v_barcode is null or not private.valid_barcode(v_barcode) then
    raise exception 'invalid_barcode';
  end if;
  select * into v_medicine from public.medicines where id = p_medicine_id for update;
  if not found then
    raise exception 'medicine_not_found';
  end if;
  if v_medicine.barcode = v_barcode then
    return jsonb_build_object('medicine_id', v_medicine.id, 'barcode', v_barcode);
  end if;
  if v_medicine.barcode is not null then
    raise exception 'medicine_has_barcode';
  end if;
  if exists (select 1 from public.medicines where barcode = v_barcode) then
    raise exception 'barcode_taken';
  end if;

  update public.medicines set barcode = v_barcode where id = p_medicine_id;
  return jsonb_build_object('medicine_id', v_medicine.id, 'barcode', v_barcode);
exception
  when unique_violation then
    raise exception 'barcode_taken';
end;
$$;

-- -----------------------------------------------------------------------------
-- Privileges: signed-in users only (each function checks the caller itself).
-- -----------------------------------------------------------------------------
revoke all on function
  public.sell_medicine(uuid, text, integer),
  public.link_barcode(uuid, uuid, text)
from public, anon;

grant execute on function
  public.sell_medicine(uuid, text, integer),
  public.link_barcode(uuid, uuid, text)
to authenticated;
