-- =============================================================================
-- Dawaï — 059_sale_location
--   « Sales inside the pharmacy only » (off by default, radius 50–300 m, 100 m by default).
--   When on, ONLY selling is restricted (the cart, collecting a reservation, sell_medicine), for every member who
--   sells, unless the sale is made on a computer the manager approved. The check is made here, in the sale
--   function itself. A sale made without a connection is never lost: it is recorded and flagged.
--   The position is kept with each sale only (no tracking). Refused mock positions are logged for the manager.
--   The old signatures stay: sell_cart / mark_reservation_collected / sell_medicine check with no position.
--   The app calls sell_cart_here / mark_reservation_collected_here.
-- Run once, as a whole, after 058. Then supabase/tests/059_sale_location_test.sql.
-- =============================================================================

create table private.sale_location_settings (
  pharmacy_id uuid primary key references public.pharmacies (id) on delete cascade,
  enabled boolean not null default false,
  radius_m integer not null default 100 check (radius_m between 50 and 300),
  updated_at timestamptz not null default now(),
  updated_by uuid references public.profiles (id) on delete set null
);
alter table private.sale_location_settings enable row level security;
revoke all on private.sale_location_settings from public, anon, authenticated;

-- A computer of the pharmacy, approved by a manager: sales made on it need no position.
-- Only the fingerprint of the token kept on the device is stored.
create table private.sale_devices (
  id uuid primary key default gen_random_uuid(),
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  token_hash text not null,
  name text not null check (char_length(name) between 1 and 40),
  added_by uuid references public.profiles (id) on delete set null,
  added_at timestamptz not null default now(),
  revoked_at timestamptz,
  revoked_by uuid references public.profiles (id) on delete set null,
  last_used_at timestamptz,
  unique (pharmacy_id, token_hash)
);
alter table private.sale_devices enable row level security;
revoke all on private.sale_devices from public, anon, authenticated;

-- One row per sale made while the rule is on (kind 'sale'), and one per refused mock position (kind 'mock').
create table private.sale_locations (
  id bigint generated always as identity primary key,
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  user_id uuid references public.profiles (id) on delete set null,
  kind text not null check (kind in ('sale', 'mock')),
  status text not null check (status in ('inside', 'device', 'outside', 'inaccurate', 'no_location', 'mock')),
  ticket_id uuid references private.sale_tickets (id) on delete cascade,
  reservation_id uuid,
  sold_at timestamptz not null default now(),
  recorded_at timestamptz not null default now(),
  offline boolean not null default false,
  lat double precision,
  lng double precision,
  accuracy_m integer,
  distance_m integer,
  radius_m integer,
  device_id uuid references private.sale_devices (id) on delete set null
);
alter table private.sale_locations enable row level security;
revoke all on private.sale_locations from public, anon, authenticated;
create index sale_locations_pharmacy_idx on private.sale_locations (pharmacy_id, recorded_at desc);
create index sale_locations_ticket_idx on private.sale_locations (ticket_id) where ticket_id is not null;
create index sale_locations_user_idx on private.sale_locations (user_id) where user_id is not null;
create index sale_locations_device_idx on private.sale_locations (device_id) where device_id is not null;

-- -----------------------------------------------------------------------------
-- 1. The check
-- -----------------------------------------------------------------------------
create function private.sale_device_hash(p_device text)
returns text
language sql immutable set search_path = ''
as $$
  select case when char_length(coalesce(p_device, '')) between 20 and 100
              then encode(sha256(convert_to(p_device, 'UTF8')), 'hex') end
$$;

-- p_location: {lat, lng, accuracy (m), age_s (seconds since the fix), mock}. Anything unreadable = no position.
create function private.read_sale_position(p_location jsonb)
returns table (lat double precision, lng double precision, accuracy double precision, age_s double precision, mock boolean)
language plpgsql immutable set search_path = ''
as $$
begin
  if p_location is null or jsonb_typeof(p_location) <> 'object'
     or jsonb_typeof(p_location -> 'lat') is distinct from 'number'
     or jsonb_typeof(p_location -> 'lng') is distinct from 'number'
     or jsonb_typeof(p_location -> 'accuracy') is distinct from 'number' then
    return;
  end if;
  lat := (p_location ->> 'lat')::double precision;
  lng := (p_location ->> 'lng')::double precision;
  accuracy := (p_location ->> 'accuracy')::double precision;
  if lat not between -90 and 90 or lng not between -180 and 180 or accuracy not between 0 and 1000000 then
    return;
  end if;
  age_s := case when jsonb_typeof(p_location -> 'age_s') = 'number' then (p_location ->> 'age_s')::double precision end;
  mock := coalesce(p_location -> 'mock' = 'true'::jsonb, false);
  return next;
end;
$$;

-- Null when the rule is off (or the pharmacy has no registered position). Otherwise what to keep with the sale.
-- Online (p_offline false) a bad position raises: sale_location_required, mock_location, location_stale,
-- location_inaccurate, outside_pharmacy (detail = metres). Offline it only marks the status.
create function private.sale_location_check(p_pharmacy_id uuid, p_location jsonb, p_device text, p_offline boolean)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_radius integer;
  v_lat double precision;
  v_lng double precision;
  v_device uuid;
  v_pos record;
  v_distance integer;
  v_status text;
begin
  select s.radius_m, p.lat, p.lng into v_radius, v_lat, v_lng
  from private.sale_location_settings s join public.pharmacies p on p.id = s.pharmacy_id
  where s.pharmacy_id = p_pharmacy_id and s.enabled;
  if not found or v_lat is null or v_lng is null then
    return null;
  end if;

  update private.sale_devices d set last_used_at = now()
  where d.pharmacy_id = p_pharmacy_id and d.token_hash = private.sale_device_hash(p_device) and d.revoked_at is null
  returning d.id into v_device;
  if v_device is not null then
    return jsonb_build_object('status', 'device', 'device_id', v_device, 'radius', v_radius);
  end if;

  select * into v_pos from private.read_sale_position(p_location);
  if not found then
    if not p_offline then
      raise exception 'sale_location_required';
    end if;
    return jsonb_build_object('status', 'no_location', 'radius', v_radius);
  end if;
  v_distance := round(private.distance_m(v_lat, v_lng, v_pos.lat, v_pos.lng))::integer;

  if v_pos.mock then
    if not p_offline then
      raise exception 'mock_location';
    end if;
    v_status := 'mock';
  elsif not p_offline and (v_pos.age_s is null or v_pos.age_s > 60) then
    raise exception 'location_stale';
  elsif v_pos.accuracy > v_radius then
    if not p_offline then
      raise exception 'location_inaccurate';
    end if;
    v_status := case when v_distance > v_radius then 'outside' else 'inaccurate' end;
  elsif v_distance > v_radius then
    if not p_offline then
      raise exception 'outside_pharmacy' using detail = v_distance::text;
    end if;
    v_status := 'outside';
  else
    v_status := 'inside';
  end if;
  return jsonb_build_object('status', v_status, 'lat', v_pos.lat, 'lng', v_pos.lng,
    'accuracy', round(v_pos.accuracy)::integer, 'distance', v_distance, 'radius', v_radius);
end;
$$;

create function private.record_sale_location(
  p_pharmacy_id uuid, p_check jsonb, p_ticket_id uuid, p_reservation_id uuid, p_sold_at timestamptz, p_offline boolean
)
returns void
language sql security definer set search_path = ''
as $$
  insert into private.sale_locations (pharmacy_id, user_id, kind, status, ticket_id, reservation_id, sold_at, offline,
                                      lat, lng, accuracy_m, distance_m, radius_m, device_id)
  values (p_pharmacy_id, (select auth.uid()), 'sale', p_check ->> 'status', p_ticket_id, p_reservation_id,
          coalesce(p_sold_at, now()), p_offline,
          (p_check ->> 'lat')::double precision, (p_check ->> 'lng')::double precision,
          (p_check ->> 'accuracy')::integer, (p_check ->> 'distance')::integer, (p_check ->> 'radius')::integer,
          (p_check ->> 'device_id')::uuid)
$$;

-- -----------------------------------------------------------------------------
-- 2. The three ways of selling
-- -----------------------------------------------------------------------------
create function private.sell_cart_located(
  p_pharmacy_id uuid, p_key uuid, p_items jsonb, p_discount numeric, p_payments jsonb, p_cash_received numeric,
  p_sold_at timestamptz, p_location jsonb, p_device text
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_offline boolean := p_sold_at is not null and p_sold_at > now() - interval '7 days' and p_sold_at <= now();
  v_check jsonb;
  v_result jsonb;
begin
  -- Membership first: a stranger learns nothing about the distance.
  perform private.assert_can_write(p_pharmacy_id);
  if p_key is not null then
    perform pg_advisory_xact_lock(hashtext(p_key::text));
    -- Already recorded (lost answer): sell_cart answers again, nothing to check.
    if exists (select 1 from private.sale_tickets t where t.id = p_key) then
      return private.sell_cart(p_pharmacy_id, p_key, p_items, p_discount, p_payments, p_cash_received, p_sold_at);
    end if;
  end if;
  v_check := private.sale_location_check(p_pharmacy_id, p_location, p_device, v_offline);
  v_result := private.sell_cart(p_pharmacy_id, p_key, p_items, p_discount, p_payments, p_cash_received, p_sold_at);
  if v_check is not null and not coalesce((v_result ->> 'replayed')::boolean, false) then
    perform private.record_sale_location(p_pharmacy_id, v_check, p_key, null,
      (select t.sold_at from private.sale_tickets t where t.id = p_key), v_offline);
  end if;
  return v_result;
end;
$$;

create or replace function public.sell_cart(
  p_pharmacy_id uuid, p_key uuid, p_items jsonb, p_discount numeric default 0, p_payments jsonb default null,
  p_cash_received numeric default null, p_sold_at timestamptz default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.sell_cart_located(p_pharmacy_id, p_key, p_items, p_discount, p_payments, p_cash_received, p_sold_at,
    null, null);
end;
$$;

create function public.sell_cart_here(
  p_pharmacy_id uuid, p_key uuid, p_items jsonb, p_discount numeric default 0, p_payments jsonb default null,
  p_cash_received numeric default null, p_sold_at timestamptz default null, p_location jsonb default null,
  p_device text default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.sell_cart_located(p_pharmacy_id, p_key, p_items, p_discount, p_payments, p_cash_received, p_sold_at,
    p_location, p_device);
end;
$$;

create function private.collect_reservation_located(p_reservation_id uuid, p_location jsonb, p_device text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  -- Refuses a stranger and a viewer, and locks the row.
  v_res public.reservations := private.member_reservation(p_reservation_id);
  v_check jsonb := private.sale_location_check(v_res.pharmacy_id, p_location, p_device, false);
  v_result jsonb;
begin
  v_result := private.mark_reservation_collected(p_reservation_id);
  if v_check is not null then
    perform private.record_sale_location(v_res.pharmacy_id, v_check,
      (select s.cart_id from private.sales s where s.reservation_id = v_res.id and s.pharmacy_id = v_res.pharmacy_id limit 1),
      v_res.id, now(), false);
  end if;
  return v_result;
end;
$$;

create or replace function public.mark_reservation_collected(p_reservation_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$begin perform private.assert_not_anonymous(); return private.collect_reservation_located(p_reservation_id, null, null); end;$$;

create function public.mark_reservation_collected_here(
  p_reservation_id uuid, p_location jsonb default null, p_device text default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$begin perform private.assert_not_anonymous(); return private.collect_reservation_located(p_reservation_id, p_location, p_device); end;$$;

-- The one-medicine sale of the older app has no position to give: refused while the rule is on.
create or replace function public.sell_medicine(
  p_pharmacy_id uuid, p_barcode text default null, p_quantity integer default 1, p_medicine_id uuid default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  perform private.sale_location_check(p_pharmacy_id, null, null, false);
  return private.sell_medicine(p_pharmacy_id => p_pharmacy_id, p_barcode => p_barcode, p_quantity => p_quantity,
    p_medicine_id => p_medicine_id);
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. The setting, the approved computers, the journal
-- -----------------------------------------------------------------------------
-- Every member who sells: the rule, the registered position, and whether this device is approved.
create function public.sale_location_rule(p_pharmacy_id uuid, p_device text default null)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  return (
    select jsonb_build_object(
      'enabled', coalesce(s.enabled, false) and p.lat is not null and p.lng is not null,
      'radius_m', coalesce(s.radius_m, 100),
      'lat', p.lat,
      'lng', p.lng,
      'device', (select d.name from private.sale_devices d
                 where d.pharmacy_id = p.id and d.token_hash = private.sale_device_hash(p_device) and d.revoked_at is null))
    from public.pharmacies p
    left join private.sale_location_settings s on s.pharmacy_id = p.id
    where p.id = p_pharmacy_id);
end;
$$;

create function public.set_sale_location_settings(p_pharmacy_id uuid, p_enabled boolean, p_radius_m integer)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_enabled is null or p_radius_m is null or p_radius_m not between 50 and 300 then
    raise exception 'invalid_sale_radius';
  end if;
  if p_enabled and exists (select 1 from public.pharmacies p where p.id = p_pharmacy_id and (p.lat is null or p.lng is null)) then
    raise exception 'pharmacy_location_missing';
  end if;
  insert into private.sale_location_settings (pharmacy_id, enabled, radius_m, updated_by)
  values (p_pharmacy_id, p_enabled, p_radius_m, (select auth.uid()))
  on conflict (pharmacy_id) do update
    set enabled = excluded.enabled, radius_m = excluded.radius_m, updated_at = now(), updated_by = excluded.updated_by;
end;
$$;

-- Approves the device the manager is using (again after a revocation: same row).
create function public.approve_sale_device(p_pharmacy_id uuid, p_device text, p_name text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_hash text := private.sale_device_hash(p_device);
  v_name text := btrim(coalesce(p_name, ''));
  v_id uuid;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if v_hash is null then
    raise exception 'invalid_device';
  end if;
  if char_length(v_name) not between 1 and 40 then
    raise exception 'invalid_device_name';
  end if;
  if (select count(*) from private.sale_devices d
      where d.pharmacy_id = p_pharmacy_id and d.revoked_at is null and d.token_hash <> v_hash) >= 10 then
    raise exception 'too_many_devices';
  end if;
  insert into private.sale_devices (pharmacy_id, token_hash, name, added_by)
  values (p_pharmacy_id, v_hash, v_name, (select auth.uid()))
  on conflict (pharmacy_id, token_hash) do update
    set name = excluded.name, added_by = excluded.added_by, added_at = now(), revoked_at = null, revoked_by = null
  returning id into v_id;
  return v_id;
end;
$$;

create function public.revoke_sale_device(p_pharmacy_id uuid, p_device_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  update private.sale_devices set revoked_at = now(), revoked_by = (select auth.uid())
  where id = p_device_id and pharmacy_id = p_pharmacy_id and revoked_at is null;
  if not found then
    raise exception 'device_not_found';
  end if;
end;
$$;

-- The approved computers (managers). current: the device asking.
create function public.sale_devices(p_pharmacy_id uuid, p_device text default null)
returns table (id uuid, name text, added_at timestamptz, added_by text, last_used_at timestamptz, is_current boolean)
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  return query
    select d.id, d.name, d.added_at, pr.full_name::text, d.last_used_at,
           coalesce(d.token_hash = private.sale_device_hash(p_device), false)
    from private.sale_devices d left join public.profiles pr on pr.id = d.added_by
    where d.pharmacy_id = p_pharmacy_id and d.revoked_at is null
    order by d.added_at;
end;
$$;

-- The Android app refused a mock position (a refused sale leaves nothing, so this is a call of its own).
-- One entry per member and pharmacy in 5 minutes.
create function public.report_mock_location(p_pharmacy_id uuid, p_location jsonb default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_pos record;
  v_distance integer;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if exists (select 1 from private.sale_locations l
             where l.pharmacy_id = p_pharmacy_id and l.user_id = (select auth.uid()) and l.kind = 'mock'
               and l.recorded_at > now() - interval '5 minutes') then
    return;
  end if;
  select * into v_pos from private.read_sale_position(p_location);
  select round(private.distance_m(p.lat, p.lng, v_pos.lat, v_pos.lng))::integer into v_distance
  from public.pharmacies p where p.id = p_pharmacy_id;
  insert into private.sale_locations (pharmacy_id, user_id, kind, status, lat, lng, accuracy_m, distance_m)
  values (p_pharmacy_id, (select auth.uid()), 'mock', 'mock', v_pos.lat, v_pos.lng, round(v_pos.accuracy)::integer, v_distance);
end;
$$;

-- What the manager must look at: flagged sales and refused mock positions, newest first.
create function public.sale_location_events(p_pharmacy_id uuid)
returns table (
  id bigint, kind text, status text, sold_at timestamptz, recorded_at timestamptz, offline boolean, person text,
  distance_m integer, accuracy_m integer, lat double precision, lng double precision, total numeric
)
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  return query
    select l.id, l.kind, l.status, l.sold_at, l.recorded_at, l.offline, pr.full_name::text,
           l.distance_m, l.accuracy_m, l.lat, l.lng, t.total
    from private.sale_locations l
    left join public.profiles pr on pr.id = l.user_id
    left join private.sale_tickets t on t.id = l.ticket_id
    where l.pharmacy_id = p_pharmacy_id and l.status not in ('inside', 'device')
    order by l.recorded_at desc, l.id desc
    limit 50;
end;
$$;

-- The flagged ones among these sales of the transaction log: all for a manager, his own for a worker.
create function public.sale_location_flags(p_pharmacy_id uuid, p_ticket_ids uuid[])
returns table (ticket_id uuid, status text, distance_m integer)
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  return query
    select l.ticket_id, l.status, l.distance_m
    from private.sale_locations l
    where l.pharmacy_id = p_pharmacy_id and l.ticket_id = any (p_ticket_ids[1:500])
      and l.status not in ('inside', 'device')
      and (private.is_owner(p_pharmacy_id) or l.user_id = (select auth.uid()));
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.sale_device_hash(text), private.read_sale_position(jsonb),
  private.sale_location_check(uuid, jsonb, text, boolean),
  private.record_sale_location(uuid, jsonb, uuid, uuid, timestamptz, boolean),
  private.sell_cart_located(uuid, uuid, jsonb, numeric, jsonb, numeric, timestamptz, jsonb, text),
  private.collect_reservation_located(uuid, jsonb, text) from public, anon, authenticated;
revoke all on function public.sell_cart_here(uuid, uuid, jsonb, numeric, jsonb, numeric, timestamptz, jsonb, text),
  public.mark_reservation_collected_here(uuid, jsonb, text), public.sale_location_rule(uuid, text),
  public.set_sale_location_settings(uuid, boolean, integer), public.approve_sale_device(uuid, text, text),
  public.revoke_sale_device(uuid, uuid), public.sale_devices(uuid, text), public.report_mock_location(uuid, jsonb),
  public.sale_location_events(uuid), public.sale_location_flags(uuid, uuid[]) from public, anon;
grant execute on function public.sell_cart_here(uuid, uuid, jsonb, numeric, jsonb, numeric, timestamptz, jsonb, text),
  public.mark_reservation_collected_here(uuid, jsonb, text), public.sale_location_rule(uuid, text),
  public.set_sale_location_settings(uuid, boolean, integer), public.approve_sale_device(uuid, text, text),
  public.revoke_sale_device(uuid, uuid), public.sale_devices(uuid, text), public.report_mock_location(uuid, jsonb),
  public.sale_location_events(uuid), public.sale_location_flags(uuid, uuid[]) to authenticated;

notify pgrst, 'reload schema';
