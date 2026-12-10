-- Dawaï — 010: sell without a barcode (search by name in the pharmacy's stock).
-- sell_medicine now takes either a barcode or a medicine id. The parameter order is
-- unchanged and the new one comes last with a default, so existing calls keep working.

drop function public.sell_medicine(uuid, text, integer);

-- -----------------------------------------------------------------------------
-- sell_medicine: any active member sells p_quantity boxes.
--   Give exactly one of p_barcode (scan / typed code) or p_medicine_id (name search).
-- Errors: not_member, invalid_quantity, invalid_input (none or both given),
--   invalid_barcode, barcode_unknown, medicine_not_found, insufficient_stock, not_in_stock_list.
-- Returns {medicine_id, name, form, quantity (left)}.
-- -----------------------------------------------------------------------------
create function public.sell_medicine(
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
      raise exception 'barcode_unknown';
    end if;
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

revoke all on function public.sell_medicine(uuid, text, integer, uuid) from public, anon;
grant execute on function public.sell_medicine(uuid, text, integer, uuid) to authenticated;
