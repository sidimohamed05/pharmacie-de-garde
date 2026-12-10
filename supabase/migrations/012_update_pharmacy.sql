-- Dawaï — 012: the owner edits the pharmacy details (Settings tab).
-- Same rules as create_pharmacy (002). Direct UPDATE on pharmacies is withdrawn from
-- clients, so these rules cannot be bypassed: every change goes through an RPC
-- (update_pharmacy here, set_pharmacy_settings for the radius / demo mode).

-- -----------------------------------------------------------------------------
-- update_pharmacy
-- Errors: not_owner, invalid_name, invalid_quartier, invalid_phone, invalid_whatsapp,
--   location_required, invalid_input.
-- Returns the saved public details.
-- -----------------------------------------------------------------------------
create function public.update_pharmacy(
  p_pharmacy_id uuid,
  p_name text,
  p_quartier text,
  p_address text,
  p_phone text,
  p_whatsapp text,
  p_lat double precision,
  p_lng double precision,
  p_maps_url text
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_phone text := nullif(regexp_replace(coalesce(p_phone, ''), '[^0-9+]', '', 'g'), '');
  v_whatsapp text := nullif(regexp_replace(coalesce(p_whatsapp, ''), '[^0-9+]', '', 'g'), '');
  v_pharmacy public.pharmacies;
  v_constraint text;
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_quartier is null then
    raise exception 'invalid_quartier';
  end if;
  if length(trim(coalesce(p_name, ''))) < 2 then
    raise exception 'invalid_name';
  end if;
  if v_phone is null or v_phone !~ '^\+222[0-9]{8}$' then
    raise exception 'invalid_phone';
  end if;
  if v_whatsapp is not null and v_whatsapp !~ '^\+222[0-9]{8}$' then
    raise exception 'invalid_whatsapp';
  end if;
  if p_lat is null or p_lng is null or p_lat not between -90 and 90 or p_lng not between -180 and 180 then
    raise exception 'location_required';
  end if;

  update public.pharmacies
  set name = trim(p_name),
      quartier = p_quartier,
      address = nullif(trim(coalesce(p_address, '')), ''),
      phone = v_phone,
      whatsapp = v_whatsapp,
      lat = p_lat,
      lng = p_lng,
      maps_url = nullif(trim(coalesce(p_maps_url, '')), '')
  where id = p_pharmacy_id
  returning * into v_pharmacy;

  return jsonb_build_object(
    'id', v_pharmacy.id, 'name', v_pharmacy.name, 'quartier', v_pharmacy.quartier,
    'address', v_pharmacy.address, 'phone', v_pharmacy.phone, 'whatsapp', v_pharmacy.whatsapp,
    'lat', v_pharmacy.lat, 'lng', v_pharmacy.lng, 'maps_url', v_pharmacy.maps_url
  );
exception
  when check_violation then
    get stacked diagnostics v_constraint = constraint_name;
    raise exception '%', case v_constraint
      when 'pharmacies_quartier_check' then 'invalid_quartier'
      when 'pharmacies_name_check' then 'invalid_name'
      else 'invalid_input'
    end;
end;
$$;

revoke all on function public.update_pharmacy(uuid, text, text, text, text, text, double precision, double precision, text) from public, anon;
grant execute on function public.update_pharmacy(uuid, text, text, text, text, text, double precision, double precision, text) to authenticated;

-- Writes to pharmacies only through RPCs from now on (the owner policy of 001 stays as defense in depth).
revoke update on public.pharmacies from authenticated;
