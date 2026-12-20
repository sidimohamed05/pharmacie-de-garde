-- =============================================================================
-- Dawaï — 024_mauritanian_phones
-- One rule for every Mauritanian number (pharmacy phone, WhatsApp, reservation, renewal contact):
-- exactly 8 digits starting with 2, 3 or 4, stored as +222XXXXXXXX.
-- Accepted when typed: "+222 22 45 67 89", "00222 22456789", "22.45.67.89", "22-45-67-89",
-- "222 22456789", Arabic-Indic digits (٢٢٤٥…). Anything else: invalid_phone / invalid_whatsapp.
--
-- Where it is checked:
--   * private.mr_phone(text): normalizes, or null when the number does not follow the rule.
--   * create_pharmacy, update_pharmacy (private originals, 002/012 → 015) and create_reservation (014):
--     same bodies, the phone lines use private.mr_phone.
--   * BEFORE triggers on pharmacies, reservations and private.subscription_settings: any write
--     (RPC, SQL Editor, future code) goes through the same rule — but ONLY when the number changes.
--     Numbers already saved that do not follow it are kept as they are (nothing breaks); the list is
--     at the end of this file, the owner fixes them in Settings.
-- The old check constraints (^\+222[0-9]{8}$) stay.
-- Run once, as a whole, after 023.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. The rule
-- -----------------------------------------------------------------------------
create function private.mr_phone(p_raw text)
returns text
language sql immutable set search_path = ''
as $$
  select case when y.d ~ '^[234][0-9]{7}$' then '+222' || y.d end
  from (
    select case
      when x.s ~ '^\+222[0-9]+$' then substr(x.s, 5)
      when x.s ~ '^00222[0-9]+$' then substr(x.s, 6)
      when x.s ~ '^222[0-9]{8}$' then substr(x.s, 4)
      else x.s
    end as d
    from (
      select regexp_replace(translate(coalesce(p_raw, ''), '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹', '01234567890123456789'),
                            '[[:space:].()/-]', '', 'g') as s
    ) x
  ) y;
$$;

-- -----------------------------------------------------------------------------
-- 2. Triggers: only a number that changes is checked (and normalized)
-- -----------------------------------------------------------------------------
create function private.pharmacy_phone_rule()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  if new.phone is not null and (tg_op = 'INSERT' or new.phone is distinct from old.phone) then
    new.phone := private.mr_phone(new.phone);
    if new.phone is null then
      raise exception 'invalid_phone';
    end if;
  end if;
  if new.whatsapp is not null and (tg_op = 'INSERT' or new.whatsapp is distinct from old.whatsapp) then
    new.whatsapp := private.mr_phone(new.whatsapp);
    if new.whatsapp is null then
      raise exception 'invalid_whatsapp';
    end if;
  end if;
  return new;
end;
$$;
create trigger pharmacies_phone_rule
  before insert or update of phone, whatsapp on public.pharmacies
  for each row execute function private.pharmacy_phone_rule();

create function private.reservation_phone_rule()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  if tg_op = 'INSERT' or new.customer_phone is distinct from old.customer_phone then
    new.customer_phone := private.mr_phone(new.customer_phone);
    if new.customer_phone is null then
      raise exception 'invalid_phone';
    end if;
  end if;
  return new;
end;
$$;
create trigger reservations_phone_rule
  before insert or update of customer_phone on public.reservations
  for each row execute function private.reservation_phone_rule();

create function private.contact_phone_rule()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  if new.contact_whatsapp is not null and (tg_op = 'INSERT' or new.contact_whatsapp is distinct from old.contact_whatsapp) then
    new.contact_whatsapp := private.mr_phone(new.contact_whatsapp);
    if new.contact_whatsapp is null then
      raise exception 'invalid_whatsapp';
    end if;
  end if;
  return new;
end;
$$;
create trigger subscription_settings_phone_rule
  before insert or update of contact_whatsapp on private.subscription_settings
  for each row execute function private.contact_phone_rule();

-- -----------------------------------------------------------------------------
-- 3. create_pharmacy (002, private since 015): same body, phone lines changed
-- -----------------------------------------------------------------------------
create or replace function private.create_pharmacy(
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
  v_uid uuid := (select auth.uid());
  v_phone text := private.mr_phone(p_phone);
  v_whatsapp text := private.mr_phone(p_whatsapp);
  v_pharmacy public.pharmacies;
  v_constraint text;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  if exists (select 1 from public.pharmacy_members where user_id = v_uid) then
    raise exception 'already_member';
  end if;
  if p_quartier is null then
    raise exception 'invalid_quartier';
  end if;
  if length(trim(coalesce(p_name, ''))) < 2 then
    raise exception 'invalid_name';
  end if;
  if v_phone is null then
    raise exception 'invalid_phone';
  end if;
  if v_whatsapp is null and nullif(trim(coalesce(p_whatsapp, '')), '') is not null then
    raise exception 'invalid_whatsapp';
  end if;
  if p_lat is null or p_lng is null or p_lat not between -90 and 90 or p_lng not between -180 and 180 then
    raise exception 'location_required';
  end if;

  insert into public.pharmacies (name, quartier, address, phone, whatsapp, lat, lng, maps_url, owner_id)
  values (trim(p_name), p_quartier, nullif(trim(coalesce(p_address, '')), ''), v_phone, v_whatsapp,
          p_lat, p_lng, nullif(trim(coalesce(p_maps_url, '')), ''), v_uid)
  returning * into v_pharmacy;

  insert into public.pharmacy_members (pharmacy_id, user_id, role, status)
  values (v_pharmacy.id, v_uid, 'owner', 'active');

  return jsonb_build_object('id', v_pharmacy.id, 'name', v_pharmacy.name, 'join_code', v_pharmacy.join_code);
exception
  when check_violation then
    get stacked diagnostics v_constraint = constraint_name;
    raise exception '%', case v_constraint
      when 'pharmacies_quartier_check' then 'invalid_quartier'
      when 'pharmacies_name_check' then 'invalid_name'
      else 'invalid_input'
    end;
  when unique_violation then
    raise exception 'already_member';
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. update_pharmacy (012, private since 015): same body, phone lines changed
-- -----------------------------------------------------------------------------
create or replace function private.update_pharmacy(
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
  v_phone text := private.mr_phone(p_phone);
  v_whatsapp text := private.mr_phone(p_whatsapp);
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
  if v_phone is null then
    raise exception 'invalid_phone';
  end if;
  if v_whatsapp is null and nullif(trim(coalesce(p_whatsapp, '')), '') is not null then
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

-- -----------------------------------------------------------------------------
-- 5. create_reservation (014): same body, phone lines changed
-- -----------------------------------------------------------------------------
create or replace function public.create_reservation(
  p_pharmacy_id uuid,
  p_medicine_id uuid,
  p_quantity integer,
  p_name text,
  p_phone text,
  p_note text default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_name text := private.clean_text(p_name);
  v_phone text := private.mr_phone(p_phone);
  v_note text := private.clean_text(p_note);
  v_pharmacy public.pharmacies;
  v_active integer;
  v_id uuid;
  v_code text;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  if p_quantity is null or p_quantity < 1 or p_quantity > 3 then
    raise exception 'invalid_quantity';
  end if;
  if v_name is null or length(v_name) not between 2 and 80 then
    raise exception 'invalid_name';
  end if;
  if v_phone is null then
    raise exception 'invalid_phone';
  end if;
  if v_note is not null and length(v_note) > 300 then
    raise exception 'invalid_note';
  end if;

  select * into v_pharmacy from public.pharmacies where id = p_pharmacy_id;
  if not found then
    raise exception 'pharmacy_not_found';
  end if;
  if v_pharmacy.is_demo then
    raise exception 'demo_pharmacy'; -- nobody works there to answer
  end if;
  if not exists (select 1 from public.pharmacy_status where pharmacy_id = p_pharmacy_id and is_open) then
    raise exception 'pharmacy_closed';
  end if;
  if not exists (select 1 from public.medicines where id = p_medicine_id) then
    raise exception 'medicine_not_found';
  end if;
  if not exists (
    select 1 from public.availability
    where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id and level in ('available', 'low')
  ) then
    raise exception 'out_of_stock';
  end if;

  -- One user at a time: two quick taps cannot both pass the limit.
  perform pg_advisory_xact_lock(hashtext('reservations:' || v_uid::text));
  select count(*) into v_active
  from public.reservations
  where user_id = v_uid
    and private.reservation_status(status, expires_at) in ('pending', 'accepted');
  if v_active >= private.max_active_reservations() then
    raise exception 'too_many_active';
  end if;

  v_code := private.new_reservation_code();
  insert into public.reservations (code, pharmacy_id, medicine_id, quantity, user_id, customer_name, customer_phone, note)
  values (v_code, p_pharmacy_id, p_medicine_id, p_quantity, v_uid, v_name, v_phone, v_note)
  returning id into v_id;

  return jsonb_build_object('id', v_id, 'code', v_code);
end;
$$;

-- -----------------------------------------------------------------------------
-- 6. Privileges (create or replace keeps the existing ones of the three RPCs)
-- -----------------------------------------------------------------------------
revoke all on function private.mr_phone(text), private.pharmacy_phone_rule(), private.reservation_phone_rule(),
  private.contact_phone_rule() from public, anon, authenticated;

notify pgrst, 'reload schema';

-- -----------------------------------------------------------------------------
-- 7. Numbers already saved that do not follow the rule (kept as they are). Read only.
-- -----------------------------------------------------------------------------
select 'pharmacies.phone' as "where", p.name as "who", p.phone as "number"
from public.pharmacies p where p.phone is not null and private.mr_phone(p.phone) is distinct from p.phone
union all
select 'pharmacies.whatsapp', p.name, p.whatsapp
from public.pharmacies p where p.whatsapp is not null and private.mr_phone(p.whatsapp) is distinct from p.whatsapp
union all
select 'reservations.customer_phone', r.code, r.customer_phone
from public.reservations r where private.mr_phone(r.customer_phone) is distinct from r.customer_phone
union all
select 'subscription_settings.contact_whatsapp', 'settings', s.contact_whatsapp
from private.subscription_settings s where s.contact_whatsapp is not null and private.mr_phone(s.contact_whatsapp) is distinct from s.contact_whatsapp;
