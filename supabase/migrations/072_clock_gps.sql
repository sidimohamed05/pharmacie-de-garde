-- =============================================================================
-- Dawaï — 072_clock_gps
--   Attendance without the face: a button. Clocking IN needs the position, checked as for a sale (059):
--   fresh fix (60 s), accuracy, no simulated position, distance computed here; a computer approved for
--   selling needs none. The radius is the attendance radius (checkin_radius_m); demo_mode skips it all.
--   Clocking OUT is possible from anywhere (as since 005): someone who left and forgot must be able to
--   close the shift, or the pharmacy would stay shown « open ». No position is read or kept then.
--   Nothing is dropped: check_in / check_out and the face tables stay, so the app already published
--   keeps working between this migration and the new code. Cleanup comes in a later migration.
--   The 'open now' status follows the attendance rows as before (001 trigger).
-- Run once, as a whole, after 071. Then supabase/tests/072_clock_gps_test.sql.
-- =============================================================================

alter table public.attendance drop constraint attendance_method_check;
alter table public.attendance add constraint attendance_method_check check (method in ('face', 'pin', 'gps'));

-- p_action: 'in' | 'out'. p_location: {lat, lng, accuracy (m), age_s, mock}, as for a sale.
-- Returns {"result": "ok" | "<refusal>", ...}.
create function private.clock_here(p_action text, p_pharmacy_id uuid, p_location jsonb, p_device text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_pharmacy public.pharmacies;
  v_pharmacy_id uuid;
  v_open uuid;
  v_pos record;
  v_has_position boolean;
  v_approved boolean;
  v_distance integer;
  v_at timestamptz;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  v_pharmacy_id := coalesce(p_pharmacy_id, private.my_active_pharmacy());
  if v_pharmacy_id is null or not private.can_write(v_pharmacy_id) then
    raise exception 'not_member';
  end if;
  select * into v_pharmacy from public.pharmacies where id = v_pharmacy_id;

  select id into v_open from public.attendance
  where pharmacy_id = v_pharmacy_id and user_id = v_uid and check_out_at is null;
  if p_action = 'in' and v_open is not null then
    return jsonb_build_object('result', 'already_checked_in');
  end if;
  if p_action = 'out' and v_open is null then
    return jsonb_build_object('result', 'not_checked_in');
  end if;

  -- Leaving: no position asked, from anywhere.
  if p_action = 'out' then
    update public.attendance set check_out_at = now() where id = v_open
    returning check_out_at into v_at;
    return jsonb_build_object('result', 'ok', 'check_out_at', v_at);
  end if;

  select * into v_pos from private.read_sale_position(p_location);
  v_has_position := found;
  if v_has_position and v_pharmacy.lat is not null and v_pharmacy.lng is not null then
    v_distance := round(private.distance_m(v_pharmacy.lat, v_pharmacy.lng, v_pos.lat, v_pos.lng))::integer;
  end if;

  v_approved := exists (
    select 1 from private.sale_devices d
    where d.pharmacy_id = v_pharmacy_id and d.token_hash = private.sale_device_hash(p_device) and d.revoked_at is null);

  if not v_pharmacy.demo_mode and not v_approved then
    if v_pharmacy.lat is null or v_pharmacy.lng is null then
      return jsonb_build_object('result', 'pharmacy_location_missing');
    end if;
    if not v_has_position then
      return jsonb_build_object('result', 'location_required');
    end if;
    if v_pos.mock then
      return jsonb_build_object('result', 'mock_location');
    end if;
    if v_pos.age_s is null or v_pos.age_s > 60 then
      return jsonb_build_object('result', 'location_stale');
    end if;
    -- A vague fix proves nothing. Never stricter than 50 m, whatever the radius.
    if v_pos.accuracy > greatest(v_pharmacy.checkin_radius_m, 50) then
      return jsonb_build_object('result', 'location_inaccurate');
    end if;
    if v_distance > v_pharmacy.checkin_radius_m then
      return jsonb_build_object('result', 'too_far', 'distance_m', v_distance, 'radius_m', v_pharmacy.checkin_radius_m);
    end if;
  end if;

  insert into public.attendance (pharmacy_id, user_id, lat, lng, distance_m, method)
  values (v_pharmacy_id, v_uid, v_pos.lat, v_pos.lng, v_distance, 'gps')
  returning check_in_at into v_at;
  return jsonb_build_object('result', 'ok', 'distance_m', v_distance, 'check_in_at', v_at);
exception
  when unique_violation then
    return jsonb_build_object('result', 'already_checked_in');
end;
$$;

create function public.clock_in_here(p_pharmacy_id uuid default null, p_location jsonb default null, p_device text default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$begin perform private.assert_not_anonymous(); return private.clock_here('in', p_pharmacy_id, p_location, p_device); end;$$;

-- Same parameters as clock_in_here for one client call; position and device are ignored.
create function public.clock_out_here(p_pharmacy_id uuid default null, p_location jsonb default null, p_device text default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$begin perform private.assert_not_anonymous(); return private.clock_here('out', p_pharmacy_id, p_location, p_device); end;$$;

revoke all on function private.clock_here(text, uuid, jsonb, text) from public, anon, authenticated;
revoke all on function public.clock_in_here(uuid, jsonb, text), public.clock_out_here(uuid, jsonb, text) from public, anon;
grant execute on function public.clock_in_here(uuid, jsonb, text), public.clock_out_here(uuid, jsonb, text) to authenticated;

notify pgrst, 'reload schema';
