-- =============================================================================
-- Dawaï — 008_demo_seed
-- Demo pharmacies of Nouakchott for the citizen map: no members, a live status
-- and a varied stock built from the catalog (003).
--
-- * Demo pharmacies are flagged is_demo (new column, public): the app shows a
--   quiet "Demo" badge on them.
-- * No phone or WhatsApp: the app hides those buttons.
-- * Omiz and Tanganil are never stocked here, so the real "Pharmacie Paris" stays
--   the only pharmacy that has them during the demo.
-- * They all belong to one technical "demo owner" account that cannot sign in
--   (no password, banned). pharmacies.owner_id is required (001); no row is
--   added to pharmacy_members, so nobody can manage or clock in there.
-- * Re-runnable: the previous demo pharmacies (same demo owner) are deleted
--   first (cascade: status, stock, availability).
-- * Status is set directly. It stays as written until someone clocks in or a
--   schedule changes (the triggers then recompute it), which never happens for
--   these pharmacies.
-- * Stock is deterministic (hash of pharmacy + medicine names), so the same data
--   comes back on every run. Profiles: 'rich' (most medicines, few shortages),
--   'medium', 'poor' (many missing or out of stock).
--
-- To remove all demo data later:
--   delete from public.pharmacies where owner_id = '00000000-0000-4000-8000-00000000d3a0';
-- =============================================================================

alter table public.pharmacies add column is_demo boolean not null default false;

-- Column-level read grants (001): the new column must be added explicitly.
grant select (is_demo) on public.pharmacies to anon, authenticated;

do $seed$
declare
  v_owner constant uuid := '00000000-0000-4000-8000-00000000d3a0';

  -- One object per pharmacy (approximate coordinates inside each moughataa).
  --   quartier: tevragh_zeina | ksar | teyarett | dar_naim | toujounine | sebkha | el_mina | arafat | riyad
  --   open: shown "Open now"; on_duty: shown "On duty tonight"; stock: 'rich' | 'medium' | 'poor'
  v_pharmacies constant jsonb := '[
    {"name": "صيدلية الشفاء", "quartier": "tevragh_zeina", "lat": 18.0995, "lng": -15.9725, "open": true,  "on_duty": true,  "stock": "rich"},
    {"name": "صيدلية الرحمة", "quartier": "ksar",          "lat": 18.1080, "lng": -15.9520, "open": true,  "on_duty": false, "stock": "medium"},
    {"name": "صيدلية السلام", "quartier": "teyarett",      "lat": 18.1340, "lng": -15.9470, "open": false, "on_duty": false, "stock": "medium"},
    {"name": "صيدلية النور",  "quartier": "dar_naim",      "lat": 18.1150, "lng": -15.9230, "open": true,  "on_duty": true,  "stock": "poor"},
    {"name": "صيدلية الهدى",  "quartier": "sebkha",        "lat": 18.0720, "lng": -15.9800, "open": false, "on_duty": false, "stock": "rich"},
    {"name": "صيدلية الأمل",  "quartier": "arafat",        "lat": 18.0480, "lng": -15.9480, "open": false, "on_duty": false, "stock": "poor"}
  ]';

  v_item jsonb;
  v_id uuid;
  v_level integer;
  v_roll integer;
  v_quantity integer;
  v_medicine record;
begin
  -- Guard: refuse to run while placeholders are left.
  if exists (
    select 1 from jsonb_array_elements(v_pharmacies) p
    where p ->> 'name' = 'TODO' or (p ->> 'lat')::double precision = 0
  ) then
    raise exception 'Fill in the demo pharmacies (names, coordinates) before running 008_demo_seed.';
  end if;

  -- Technical owner (no password, banned: cannot sign in). The profile is created by the 001 trigger.
  insert into auth.users (id, email, aud, role, raw_user_meta_data, banned_until, created_at, updated_at)
  values (v_owner, 'demo-owner@dawai.invalid', 'authenticated', 'authenticated',
          '{"full_name": "Dawaï démo"}', 'infinity', now(), now())
  on conflict (id) do nothing;

  -- Re-runnable: drop the previous demo pharmacies (cascade to status, stock, availability).
  delete from public.pharmacies where owner_id = v_owner;

  for v_item in select value from jsonb_array_elements(v_pharmacies) loop
    insert into public.pharmacies (name, quartier, address, phone, whatsapp, lat, lng, maps_url, owner_id, is_demo)
    values (
      v_item ->> 'name',
      v_item ->> 'quartier',
      nullif(v_item ->> 'address', ''),
      v_item ->> 'phone',
      nullif(v_item ->> 'whatsapp', ''),
      (v_item ->> 'lat')::double precision,
      (v_item ->> 'lng')::double precision,
      nullif(v_item ->> 'maps_url', ''),
      v_owner,
      true
    )
    returning id into v_id;

    -- Status (row created by the 001 trigger).
    update public.pharmacy_status
    set is_open = coalesce((v_item ->> 'open')::boolean, false),
        on_duty_today = coalesce((v_item ->> 'on_duty')::boolean, false),
        updated_at = now()
    where pharmacy_id = v_id;

    -- Stock: % chance that a medicine is missing from the list / out of stock / low.
    v_level := case v_item ->> 'stock' when 'rich' then 0 when 'poor' then 2 else 1 end;
    for v_medicine in
      select id, name, coalesce(form, '') as form from public.medicines
      where name not ilike 'omiz%' and name not ilike 'tanganil%'  -- kept for Pharmacie Paris only
    loop
      v_roll := abs(hashtext((v_item ->> 'name') || '|' || v_medicine.name || '|' || v_medicine.form)) % 100;
      if v_roll < (array[10, 25, 45])[v_level + 1] then
        continue;                                   -- not carried by this pharmacy
      elsif v_roll < (array[15, 35, 65])[v_level + 1] then
        v_quantity := 0;                            -- out of stock → "Unavailable"
      elsif v_roll < (array[25, 50, 80])[v_level + 1] then
        v_quantity := 1 + v_roll % 5;               -- low (1..5)
      else
        v_quantity := 6 + v_roll % 40;              -- normal
      end if;
      -- The inventory trigger (001) writes the public availability.
      insert into public.inventory (pharmacy_id, medicine_id, quantity) values (v_id, v_medicine.id, v_quantity);
    end loop;
  end loop;
end;
$seed$;
