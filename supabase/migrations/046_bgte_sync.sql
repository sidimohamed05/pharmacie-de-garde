-- =============================================================================
-- Dawaï — 046_bgte_sync
-- Stock synchronisation from the BGTE software export (« Suivi du stock » → Exporter la liste), and the
-- Mauritanian margin rule used by every price form.
--
--   1. Margin rule: private.pricing_settings (global: threshold 2000, 25 % below, 15 % from the threshold, round up
--      to 5) + private.pharmacy_pricing (per-pharmacy rates). private.suggest_sale_price is the ONLY place of the
--      calculation (the app has a copy for typing; the test checks 1999 / 2000 / 2001).
--   2. BGTE tables (all private, RLS on, no client privilege):
--        bgte_links     pharmacy × BGTE item key → medicine (or « ignored »): never asked again
--        bgte_layouts   the columns the user mapped by hand, per pharmacy
--        bgte_syncs     one row per upload: who, when, counts (log)
--        bgte_sync_seen the keys met in one upload (what disappeared = linked items not seen)
--        bgte_sync_items what an upload changed: quantity / prices before and after (the « BGTE sync » adjustment log)
--        inventory_costs last purchase price (Pump) of the boxes without a dated batch
--   3. Functions (public wrappers refuse anonymous sessions, 015):
--        bgte_match       rows → medicine: link of the pharmacy, barcode dictionary (045), CIP7 → CIP13, then the name
--        bgte_start_sync  opens an upload (preview or apply)
--        bgte_sync_chunk  ≤ 500 rows: quantity SET to the file value (no duplicates, a second upload only updates)
--        bgte_finish_sync items that disappeared from the file go to 0 (never deleted); closes the upload
--        bgte_sync_log, bgte_summary, bgte_get_layout, bgte_save_layout
--        get_pricing_rules, set_pharmacy_pricing, admin_set_pricing
--   Who uploads: the owner and the co-owner; the supervisor on behalf of any pharmacy. Workers, viewers, citizens: no.
--   The subscription lock applies to everyone (subscription_inactive).
-- The boxes of a sync have no expiry date: the quantity set is the total of the pharmacy; what is not in a dated
-- batch is « undated » (034). A dated batch is trimmed only if the file says there are fewer boxes than its total.
-- Run once, as a whole, after 045. Then supabase/tests/046_bgte_sync_test.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Margin rule
-- -----------------------------------------------------------------------------
create table private.pricing_settings (
  id boolean primary key default true check (id),
  threshold numeric(12, 2) not null default 2000 check (threshold > 0 and threshold <= 100000000),
  low_rate numeric(6, 2) not null default 25 check (low_rate between 0 and 500),
  high_rate numeric(6, 2) not null default 15 check (high_rate between 0 and 500),
  rounding numeric(8, 2) not null default 5 check (rounding between 0 and 100000),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users (id) on delete set null
);
alter table private.pricing_settings enable row level security;
revoke all on private.pricing_settings from public, anon, authenticated;
insert into private.pricing_settings (id) values (true);
create index pricing_settings_updated_by_idx on private.pricing_settings (updated_by) where updated_by is not null;

create table private.pharmacy_pricing (
  pharmacy_id uuid primary key references public.pharmacies (id) on delete cascade,
  low_rate numeric(6, 2) check (low_rate is null or low_rate between 0 and 500),
  high_rate numeric(6, 2) check (high_rate is null or high_rate between 0 and 500),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users (id) on delete set null
);
alter table private.pharmacy_pricing enable row level security;
revoke all on private.pharmacy_pricing from public, anon, authenticated;
create index pharmacy_pricing_updated_by_idx on private.pharmacy_pricing (updated_by) where updated_by is not null;

-- The rules in force for a pharmacy (null = the global ones).
create function private.pricing_rules(p_pharmacy_id uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'threshold', s.threshold,
    'low_rate', coalesce(pp.low_rate, s.low_rate),
    'high_rate', coalesce(pp.high_rate, s.high_rate),
    'rounding', s.rounding,
    'default_low_rate', s.low_rate,
    'default_high_rate', s.high_rate,
    'custom', pp.low_rate is not null or pp.high_rate is not null)
  from private.pricing_settings s
  left join private.pharmacy_pricing pp on pp.pharmacy_id = p_pharmacy_id;
$$;

-- Suggested sale price: purchase × (1 + rate), rounded UP to the step. Below the threshold the low-price rate, from the
-- threshold on the other. null when there is no usable purchase price or the result is not a valid price.
create function private.suggest_sale_price(p_pharmacy_id uuid, p_purchase numeric)
returns numeric
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_rules jsonb := private.pricing_rules(p_pharmacy_id);
  v_rate numeric;
  v_raw numeric;
  v_step numeric := (v_rules ->> 'rounding')::numeric;
  v_price numeric;
begin
  if p_purchase is null or p_purchase <= 0 then
    return null;
  end if;
  v_rate := case when p_purchase < (v_rules ->> 'threshold')::numeric
                 then (v_rules ->> 'low_rate')::numeric else (v_rules ->> 'high_rate')::numeric end;
  v_raw := p_purchase * (100 + v_rate) / 100;
  v_price := case when v_step > 0 then ceil(v_raw / v_step) * v_step else ceil(v_raw * 100) / 100 end;
  return case when private.valid_sale_price(v_price) then v_price else null end;
end;
$$;

create function private.get_pricing_rules(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if p_pharmacy_id is not null and not private.is_member(p_pharmacy_id) and not private.is_admin() then
    raise exception 'not_member';
  end if;
  return private.pricing_rules(p_pharmacy_id);
end;
$$;

-- Owner / co-owner: the pharmacy's own rates (null = back to the global rate).
create function private.set_pharmacy_pricing(p_pharmacy_id uuid, p_low_rate numeric, p_high_rate numeric)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_paid_owner(p_pharmacy_id);
  if (p_low_rate is not null and (p_low_rate < 0 or p_low_rate > 500 or p_low_rate <> round(p_low_rate, 2)))
     or (p_high_rate is not null and (p_high_rate < 0 or p_high_rate > 500 or p_high_rate <> round(p_high_rate, 2))) then
    raise exception 'invalid_rate';
  end if;
  if p_low_rate is null and p_high_rate is null then
    delete from private.pharmacy_pricing where pharmacy_id = p_pharmacy_id;
  else
    insert into private.pharmacy_pricing (pharmacy_id, low_rate, high_rate, updated_by)
    values (p_pharmacy_id, p_low_rate, p_high_rate, (select auth.uid()))
    on conflict (pharmacy_id) do update
      set low_rate = excluded.low_rate, high_rate = excluded.high_rate, updated_at = now(), updated_by = excluded.updated_by;
  end if;
  return private.pricing_rules(p_pharmacy_id);
end;
$$;

-- Supervisor: the global rule.
create function private.admin_set_pricing(p_threshold numeric, p_low_rate numeric, p_high_rate numeric, p_rounding numeric)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_before jsonb := private.pricing_rules(null);
begin
  perform private.assert_admin();
  if p_threshold is null or p_threshold <= 0 or p_threshold > 100000000 or p_threshold <> round(p_threshold, 2)
     or p_low_rate is null or p_low_rate < 0 or p_low_rate > 500 or p_low_rate <> round(p_low_rate, 2)
     or p_high_rate is null or p_high_rate < 0 or p_high_rate > 500 or p_high_rate <> round(p_high_rate, 2)
     or p_rounding is null or p_rounding < 0 or p_rounding > 100000 or p_rounding <> round(p_rounding, 2) then
    raise exception 'invalid_rate';
  end if;
  update private.pricing_settings
  set threshold = p_threshold, low_rate = p_low_rate, high_rate = p_high_rate, rounding = p_rounding,
      updated_at = now(), updated_by = (select auth.uid());
  perform private.log_admin('pricing_defaults', null, 'global',
    jsonb_build_object('before', v_before, 'after', private.pricing_rules(null)));
  return private.pricing_rules(null);
end;
$$;

-- -----------------------------------------------------------------------------
-- 2. Tables
-- -----------------------------------------------------------------------------
create table private.bgte_links (
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  bgte_key text not null check (char_length(bgte_key) between 1 and 200),
  medicine_id uuid references public.medicines (id) on delete cascade,   -- null = « ignore this item »
  label text check (label is null or char_length(label) <= 200),
  last_sync_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (pharmacy_id, bgte_key)
);
alter table private.bgte_links enable row level security;
revoke all on private.bgte_links from public, anon, authenticated;
create index bgte_links_medicine_idx on private.bgte_links (medicine_id) where medicine_id is not null;

create table private.bgte_layouts (
  pharmacy_id uuid primary key references public.pharmacies (id) on delete cascade,
  columns jsonb not null check (jsonb_typeof(columns) = 'object'),
  updated_at timestamptz not null default now()
);
alter table private.bgte_layouts enable row level security;
revoke all on private.bgte_layouts from public, anon, authenticated;

create table private.bgte_syncs (
  id uuid primary key default gen_random_uuid(),
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  user_id uuid references auth.users (id) on delete set null,
  on_behalf boolean not null default false,
  file_name text check (file_name is null or char_length(file_name) <= 200),
  status text not null check (status in ('preview', 'running', 'done')),
  only_in_stock boolean not null default true,
  first_sync boolean not null default false,
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  created_n integer not null default 0,
  changed_n integer not null default 0,
  unchanged_n integer not null default 0,
  zeroed_n integer not null default 0,
  skipped_n integer not null default 0,
  ignored_n integer not null default 0,
  duplicate_n integer not null default 0,
  off_rule_n integer not null default 0
);
alter table private.bgte_syncs enable row level security;
revoke all on private.bgte_syncs from public, anon, authenticated;
create index bgte_syncs_pharmacy_idx on private.bgte_syncs (pharmacy_id, started_at desc);
create index bgte_syncs_user_idx on private.bgte_syncs (user_id) where user_id is not null;

create table private.bgte_sync_seen (
  sync_id uuid not null references private.bgte_syncs (id) on delete cascade,
  bgte_key text not null,
  medicine_id uuid,
  primary key (sync_id, bgte_key)
);
alter table private.bgte_sync_seen enable row level security;
revoke all on private.bgte_sync_seen from public, anon, authenticated;
create index bgte_sync_seen_medicine_idx on private.bgte_sync_seen (sync_id, medicine_id) where medicine_id is not null;

create table private.bgte_sync_items (
  id bigint generated always as identity primary key,
  sync_id uuid not null references private.bgte_syncs (id) on delete cascade,
  medicine_id uuid not null references public.medicines (id) on delete cascade,
  kind text not null check (kind in ('new', 'changed', 'zeroed')),
  prev_quantity integer,
  new_quantity integer,
  prev_price numeric(12, 2),
  new_price numeric(12, 2),
  prev_cost numeric(12, 2),
  new_cost numeric(12, 2)
);
alter table private.bgte_sync_items enable row level security;
revoke all on private.bgte_sync_items from public, anon, authenticated;
create index bgte_sync_items_sync_idx on private.bgte_sync_items (sync_id);
create index bgte_sync_items_medicine_idx on private.bgte_sync_items (medicine_id);

create table private.inventory_costs (
  pharmacy_id uuid not null,
  medicine_id uuid not null,
  unit_cost numeric(12, 2) not null check (unit_cost > 0 and unit_cost <= 10000000),
  updated_at timestamptz not null default now(),
  primary key (pharmacy_id, medicine_id),
  foreign key (pharmacy_id, medicine_id) references public.inventory (pharmacy_id, medicine_id) on delete cascade
);
alter table private.inventory_costs enable row level security;
revoke all on private.inventory_costs from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 3. Who may upload
-- -----------------------------------------------------------------------------
-- Owner / co-owner, or the supervisor on behalf of the pharmacy; the subscription lock applies to all. Returns « on behalf ».
create function private.assert_bgte_uploader(p_pharmacy_id uuid)
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_on_behalf boolean := false;
begin
  if private.is_owner(p_pharmacy_id) then
    v_on_behalf := false;
  elsif private.is_admin() then
    if not exists (select 1 from public.pharmacies where id = p_pharmacy_id) then
      raise exception 'pharmacy_not_found';
    end if;
    v_on_behalf := true;
  else
    raise exception 'not_owner';
  end if;
  if not private.pharmacy_has_paid_access(p_pharmacy_id) then
    raise exception 'subscription_inactive';
  end if;
  return v_on_behalf;
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. Matching: link → barcode dictionary → CIP7 → name
-- -----------------------------------------------------------------------------
-- Name matching (the logic of 018's match_import_rows, on the name only): same cleaned key, else similar brand with the
-- same strengths. Returns, per row index, how it was found and up to 3 candidates.
create function private.bgte_name_match(p_pharmacy_id uuid, p_rows jsonb)
returns table (i bigint, by text, candidates jsonb)
language sql stable security definer set search_path = ''
as $$
  with src as materialized (
    select (e.r ->> 'i')::bigint as i, l.label, private.med_tokens(l.label) as tokens, private.med_key(l.label) as key, private.med_brand(l.label) as brand
    from jsonb_array_elements(p_rows) as e(r)
    cross join lateral (select left(coalesce(e.r ->> 'name', ''), 400) as label) as l
    where not coalesce((e.r ->> 'link_only')::boolean, false)
  ),
  parts as materialized (
    select s.*,
           array(select t from unnest(s.tokens) t where private.med_is_dose(t)) as doses,
           array(select t from unnest(s.tokens) t where t ~ '^\d+(\.\d+)?$') as bare
    from src s
  ),
  exact as materialized (
    select p.i, (array_agg(m.id))[1] as id
    from parts p join public.medicines m on m.match_key = p.key and m.hidden_at is null and (m.verified or private.medicine_visible(m, p_pharmacy_id))
    where p.brand is not null
    group by p.i having count(*) = 1
  ),
  unknown as materialized (
    select p.* from parts p where not exists (select 1 from exact x where x.i = p.i)
  ),
  near as (
    select p.i, m.id,
           extensions.similarity(p.brand, m.match_brand) * 0.7 + extensions.similarity(p.key, m.match_key) * 0.3 as score,
           not exists (select 1 from unnest(p.tokens) t
                       where not (t = any (c.tokens) or (t = any (p.bare) and (t || 'mg') = any (c.tokens)))) as covers
    from unknown p
    join public.medicines m on m.match_brand operator(extensions.%) p.brand
    cross join lateral (select string_to_array(m.match_key, ' ') as tokens) c
    cross join lateral (select array(select t from unnest(c.tokens) t where private.med_is_dose(t)) as doses) d
    where extensions.similarity(p.brand, m.match_brand) >= 0.4
      and m.hidden_at is null
      and (m.verified or private.medicine_visible(m, p_pharmacy_id))
      and (cardinality(p.doses) = 0 or cardinality(d.doses) = 0 or p.doses <@ d.doses or d.doses <@ p.doses)
      and (cardinality(d.doses) = 0 or not exists (
            select 1 from unnest(p.bare) b
            where b::numeric >= 100 and not ((b || 'mg') = any (d.doses) or (b || 'mcg') = any (d.doses) or (b || 'ui') = any (d.doses))))
  ),
  found as (
    select x.i, x.id, 1.0::double precision as score, true as covers, 'name'::text as by from exact x
    union all
    select n.i, n.id, n.score, n.covers, 'similar' from near n
  ),
  ranked as (
    select f.*, row_number() over (partition by f.i order by f.covers desc, f.score desc, f.id) as rank,
           count(*) filter (where f.covers) over (partition by f.i) as covering
    from found f
  )
  select r.i, (array_agg(r.by order by r.rank))[1],
         jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'dci', m.dci, 'form', m.form,
           'score', round(r.score::numeric, 2), 'strong', r.covers and r.covering = 1) order by r.rank)
  from ranked r join public.medicines m on m.id = r.id
  where r.rank <= 3
  group by r.i;
$$;

-- rows: [{ i, key, barcode, cip13: [..], name, link_only }] (≤ 500; `i` = the row's own number, unique in the call;
-- link_only = look only at the pharmacy's saved links, no dictionary, no name: the cheap path for items nobody will ask about).
-- Answer, same order:  status = linked | ignored | barcode | cip | name | suggested | none
create function private.bgte_match(p_pharmacy_id uuid, p_rows jsonb)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_out jsonb := '[]';
  v_row jsonb;
  v_i bigint;
  v_link private.bgte_links;
  v_med uuid;
  v_code text;
  v_status text;
  v_by text;
  v_cands jsonb;
  v_names jsonb;
begin
  perform private.assert_bgte_uploader(p_pharmacy_id);
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) = 0 then
    raise exception 'import_empty';
  end if;
  if jsonb_array_length(p_rows) > 500 then
    raise exception 'import_too_many_rows';
  end if;

  select coalesce(jsonb_object_agg(n.i::text, jsonb_build_object('by', n.by, 'candidates', n.candidates)), '{}')
  into v_names from private.bgte_name_match(p_pharmacy_id, p_rows) n;

  for v_row in select e.value from jsonb_array_elements(p_rows) as e loop
    if jsonb_typeof(v_row) <> 'object' or (v_row ->> 'i') is null or (v_row ->> 'i') !~ '^[0-9]{1,9}$' then
      raise exception 'import_invalid_row';
    end if;
    v_i := (v_row ->> 'i')::bigint;
    v_status := 'none';
    v_med := null;
    v_cands := '[]';

    select * into v_link from private.bgte_links where pharmacy_id = p_pharmacy_id and bgte_key = left(coalesce(v_row ->> 'key', ''), 200);
    if found and v_link.medicine_id is null then
      v_status := 'ignored';
    elsif found and exists (select 1 from public.medicines where id = v_link.medicine_id and hidden_at is null) then
      v_status := 'linked';
      v_med := v_link.medicine_id;
    end if;

    -- The barcode dictionary (045): confirmed / official codes, or this pharmacy's own proposal.
    if v_status = 'none' and not coalesce((v_row ->> 'link_only')::boolean, false) then
      for v_code in
        select c from (
          select private.normalize_barcode(v_row ->> 'barcode') as c, 1 as o
          union all
          select private.normalize_barcode(x), 2 from jsonb_array_elements_text(coalesce(v_row -> 'cip13', '[]')) as t(x)
        ) q where c is not null order by o
      loop
        v_med := private.barcode_medicine(p_pharmacy_id, v_code);
        if v_med is not null and exists (select 1 from public.medicines where id = v_med and hidden_at is null) then
          v_status := case when v_code = private.normalize_barcode(v_row ->> 'barcode') then 'barcode' else 'cip' end;
          exit;
        end if;
        v_med := null;
      end loop;
    end if;

    -- The name.
    if v_status = 'none' and v_names ? v_i::text then
      v_by := v_names -> v_i::text ->> 'by';
      v_cands := v_names -> v_i::text -> 'candidates';
      if v_by = 'name' then
        v_status := 'name';
        v_med := (v_cands -> 0 ->> 'id')::uuid;
      elsif (v_cands -> 0 ->> 'strong')::boolean and (v_cands -> 0 ->> 'score')::numeric >= 0.8 then
        v_status := 'name';
        v_med := (v_cands -> 0 ->> 'id')::uuid;
      else
        v_status := 'suggested';
      end if;
    end if;

    v_out := v_out || jsonb_build_array(jsonb_build_object(
      'i', v_row -> 'i', 'status', v_status, 'medicine_id', v_med, 'candidates', v_cands));
  end loop;
  return v_out;
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. Uploads
-- -----------------------------------------------------------------------------
create function private.bgte_start_sync(p_pharmacy_id uuid, p_file_name text, p_only_in_stock boolean, p_preview boolean)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_on_behalf boolean;
  v_id uuid;
  v_first boolean;
begin
  v_on_behalf := private.assert_bgte_uploader(p_pharmacy_id);
  -- Old previews are only scratch: dropped.
  delete from private.bgte_syncs where pharmacy_id = p_pharmacy_id and status = 'preview'
    and (user_id = (select auth.uid()) or started_at < now() - interval '1 hour');
  -- An upload left half-way a day ago is closed as it is (what it applied stays applied).
  update private.bgte_syncs set status = 'done', finished_at = clock_timestamp()
  where pharmacy_id = p_pharmacy_id and status = 'running' and started_at < now() - interval '1 day';

  v_first := not exists (select 1 from private.bgte_syncs where pharmacy_id = p_pharmacy_id and status = 'done');
  insert into private.bgte_syncs (pharmacy_id, user_id, on_behalf, file_name, status, only_in_stock, first_sync)
  values (p_pharmacy_id, (select auth.uid()), v_on_behalf, left(nullif(trim(p_file_name), ''), 200),
          case when coalesce(p_preview, false) then 'preview' else 'running' end, coalesce(p_only_in_stock, true), v_first)
  returning id into v_id;
  return jsonb_build_object('sync_id', v_id, 'first_sync', v_first, 'on_behalf', v_on_behalf);
end;
$$;

-- rows: [{ key, medicine_id | null, ignore, stock, pump, price, label, barcode, user_confirmed }] (≤ 500)
-- Same code for the preview and for the apply: the only difference is that the preview writes nothing but the keys seen.
create function private.bgte_sync_chunk(p_sync_id uuid, p_rows jsonb)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_sync private.bgte_syncs;
  v_dry boolean;
  v_row jsonb;
  v_i bigint;
  v_key text;
  v_med uuid;
  v_stock integer;
  v_pump numeric;
  v_price numeric;
  v_cost numeric;
  v_rule numeric;
  v_target numeric;
  v_inv public.inventory;
  v_old_cost numeric;
  v_kind text;
  v_detail jsonb := '[]';
  v_created integer := 0;
  v_changed integer := 0;
  v_unchanged integer := 0;
  v_skipped integer := 0;
  v_ignored integer := 0;
  v_duplicate integer := 0;
  v_off integer := 0;
  v_above integer := 0;
  v_ruled integer := 0;
  v_code text;
begin
  select * into v_sync from private.bgte_syncs where id = p_sync_id for update;
  if not found then
    raise exception 'sync_not_found';
  end if;
  perform private.assert_bgte_uploader(v_sync.pharmacy_id);
  if v_sync.user_id is distinct from (select auth.uid()) then
    raise exception 'sync_not_found';
  end if;
  if v_sync.status = 'done' then
    raise exception 'sync_closed';
  end if;
  v_dry := v_sync.status = 'preview';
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
    v_key := left(trim(coalesce(v_row ->> 'key', '')), 200);
    if v_key = '' then
      raise exception 'import_invalid_row' using detail = 'row ' || v_i;
    end if;
    v_med := null;
    v_kind := null;

    if coalesce((v_row ->> 'ignore')::boolean, false) then
      insert into private.bgte_sync_seen (sync_id, bgte_key) values (p_sync_id, v_key) on conflict do nothing;
      if not v_dry then
        insert into private.bgte_links (pharmacy_id, bgte_key, medicine_id, label, last_sync_id)
        values (v_sync.pharmacy_id, v_key, null, left(nullif(trim(v_row ->> 'label'), ''), 200), p_sync_id)
        on conflict (pharmacy_id, bgte_key) do update
          set medicine_id = null, label = excluded.label, last_sync_id = p_sync_id, updated_at = now();
      end if;
      v_ignored := v_ignored + 1;
      continue;
    end if;

    begin
      v_med := (v_row ->> 'medicine_id')::uuid;
    exception when invalid_text_representation then
      v_med := null;
    end;
    if v_med is null or not exists (
         select 1 from public.medicines m
         where m.id = v_med and m.hidden_at is null and (m.verified or private.medicine_visible(m, v_sync.pharmacy_id))) then
      raise exception 'medicine_not_found' using detail = 'row ' || v_i;
    end if;

    if coalesce(v_row ->> 'stock', '') !~ '^[0-9]{1,6}$' or (v_row ->> 'stock')::integer > 100000 then
      raise exception 'invalid_quantity' using detail = 'row ' || v_i;
    end if;
    v_stock := (v_row ->> 'stock')::integer;

    -- Two BGTE items of the same upload on the same medicine: the first one counts, the second is reported.
    if exists (select 1 from private.bgte_sync_seen s where s.sync_id = p_sync_id and s.medicine_id = v_med and s.bgte_key <> v_key) then
      insert into private.bgte_sync_seen (sync_id, bgte_key, medicine_id) values (p_sync_id, v_key, null) on conflict do nothing;
      v_duplicate := v_duplicate + 1;
      continue;
    end if;
    insert into private.bgte_sync_seen (sync_id, bgte_key, medicine_id) values (p_sync_id, v_key, v_med)
    on conflict (sync_id, bgte_key) do update set medicine_id = excluded.medicine_id;

    -- Prices (MRU): what is not a valid price is ignored, never an error.
    begin
      v_pump := round((v_row ->> 'pump')::numeric, 2);
    exception when others then
      v_pump := null;
    end;
    begin
      v_price := round((v_row ->> 'price')::numeric, 2);
    exception when others then
      v_price := null;
    end;
    v_cost := case when private.valid_cost(v_pump) then v_pump end;
    v_price := case when private.valid_sale_price(v_price) then v_price end;
    v_rule := case when v_cost is not null then private.suggest_sale_price(v_sync.pharmacy_id, v_cost) end;
    if v_price is not null and v_rule is not null and v_price <> v_rule then
      v_off := v_off + 1;
      if v_price > v_rule then v_above := v_above + 1; end if;
    end if;

    select * into v_inv from public.inventory where pharmacy_id = v_sync.pharmacy_id and medicine_id = v_med;
    select unit_cost into v_old_cost from private.inventory_costs where pharmacy_id = v_sync.pharmacy_id and medicine_id = v_med;

    -- The price the item will have: the file's; else the rule's when it has none; else what it has.
    v_target := coalesce(v_price, case when v_inv.medicine_id is null or v_inv.sale_price is null then v_rule end, v_inv.sale_price);
    if v_price is null and v_rule is not null and v_target = v_rule and (v_inv.medicine_id is null or v_inv.sale_price is null) then
      v_ruled := v_ruled + 1;
    end if;

    if v_inv.medicine_id is null and v_stock = 0 and v_sync.only_in_stock then
      -- Not stocked here and nothing in the file: not created (the link is kept so that it is not asked again).
      v_kind := 'skipped';
      v_skipped := v_skipped + 1;
    elsif v_inv.medicine_id is null then
      v_kind := 'new';
      v_created := v_created + 1;
    elsif v_inv.quantity is distinct from v_stock
          or v_inv.sale_price is distinct from v_target
          or (v_cost is not null and v_old_cost is distinct from v_cost) then
      v_kind := 'changed';
      v_changed := v_changed + 1;
    else
      v_kind := 'unchanged';
      v_unchanged := v_unchanged + 1;
    end if;

    if not v_dry then
      if v_kind in ('new', 'changed') then
        insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price)
        values (v_sync.pharmacy_id, v_med, v_stock, v_target)
        on conflict (pharmacy_id, medicine_id) do update set quantity = excluded.quantity, sale_price = excluded.sale_price;
        if v_cost is not null then
          insert into private.inventory_costs (pharmacy_id, medicine_id, unit_cost) values (v_sync.pharmacy_id, v_med, v_cost)
          on conflict (pharmacy_id, medicine_id) do update set unit_cost = excluded.unit_cost, updated_at = now();
        end if;
        insert into private.bgte_sync_items (sync_id, medicine_id, kind, prev_quantity, new_quantity, prev_price, new_price, prev_cost, new_cost)
        values (p_sync_id, v_med, case when v_kind = 'new' then 'new' else 'changed' end, v_inv.quantity, v_stock,
                v_inv.sale_price, v_target, v_old_cost, coalesce(v_cost, v_old_cost));
      end if;
      insert into private.bgte_links (pharmacy_id, bgte_key, medicine_id, label, last_sync_id)
      values (v_sync.pharmacy_id, v_key, v_med, left(nullif(trim(v_row ->> 'label'), ''), 200), p_sync_id)
      on conflict (pharmacy_id, bgte_key) do update
        set medicine_id = excluded.medicine_id, label = excluded.label, last_sync_id = p_sync_id, updated_at = now();
      -- A barcode the user confirmed by hand goes into the shared dictionary as a proposal (045).
      if coalesce((v_row ->> 'user_confirmed')::boolean, false) and not v_sync.on_behalf then
        v_code := private.normalize_barcode(v_row ->> 'barcode');
        if v_code is not null then
          begin
            perform private.set_barcode_link(v_sync.pharmacy_id, v_code, v_med);
          exception when others then
            null;   -- daily limit, a locked code…: the stock sync does not depend on it
          end;
        end if;
      end if;
    end if;

    if v_kind in ('new', 'changed') then
      v_detail := v_detail || jsonb_build_array(jsonb_build_object(
        'key', v_key, 'medicine_id', v_med, 'kind', v_kind, 'prev_quantity', v_inv.quantity, 'new_quantity', v_stock,
        'prev_price', v_inv.sale_price, 'new_price', v_target));
    end if;
  end loop;

  update private.bgte_syncs
  set created_n = created_n + v_created, changed_n = changed_n + v_changed, unchanged_n = unchanged_n + v_unchanged,
      skipped_n = skipped_n + v_skipped, ignored_n = ignored_n + v_ignored, duplicate_n = duplicate_n + v_duplicate,
      off_rule_n = off_rule_n + v_off
  where id = p_sync_id;

  return jsonb_build_object('created', v_created, 'changed', v_changed, 'unchanged', v_unchanged, 'skipped', v_skipped,
    'ignored', v_ignored, 'duplicate', v_duplicate, 'off_rule', v_off, 'above_rule', v_above, 'rule_priced', v_ruled,
    'changes', v_detail);
end;
$$;

-- Linked items of the pharmacy that have stock and are not in the upload (neither by key nor by medicine).
create function private.bgte_missing_items(p_sync_id uuid)
returns table (medicine_id uuid, quantity integer)
language sql stable security definer set search_path = ''
as $$
  select l.medicine_id, i.quantity
  from private.bgte_syncs y
  join private.bgte_links l on l.pharmacy_id = y.pharmacy_id and l.medicine_id is not null
  join public.inventory i on i.pharmacy_id = l.pharmacy_id and i.medicine_id = l.medicine_id and i.quantity > 0
  where y.id = p_sync_id
    and not exists (select 1 from private.bgte_sync_seen s
                    where s.sync_id = p_sync_id and (s.bgte_key = l.bgte_key or s.medicine_id = l.medicine_id));
$$;

-- The end: linked items that are not in the file go to 0 (never deleted). A file that would zero most of the pharmacy
-- is refused unless the caller says it is intended (a wrong file, a partial export).
create function private.bgte_finish_sync(p_sync_id uuid, p_confirm_many boolean default false)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_sync private.bgte_syncs;
  v_dry boolean;
  v_missing integer;
  v_linked integer;
  v_result jsonb;
  v_row record;
begin
  select * into v_sync from private.bgte_syncs where id = p_sync_id for update;
  if not found or v_sync.user_id is distinct from (select auth.uid()) then
    raise exception 'sync_not_found';
  end if;
  perform private.assert_bgte_uploader(v_sync.pharmacy_id);
  if v_sync.status = 'done' then
    raise exception 'sync_closed';
  end if;
  v_dry := v_sync.status = 'preview';

  select count(*) into v_missing from private.bgte_missing_items(p_sync_id);
  select count(*) into v_linked from private.bgte_links l
  join public.inventory i on i.pharmacy_id = l.pharmacy_id and i.medicine_id = l.medicine_id and i.quantity > 0
  where l.pharmacy_id = v_sync.pharmacy_id and l.medicine_id is not null;

  if v_dry then
    v_result := jsonb_build_object('missing', v_missing, 'linked_in_stock', v_linked,
      'too_many', v_missing > 20 and v_missing * 2 > v_linked);
    delete from private.bgte_syncs where id = p_sync_id;
    return v_result;
  end if;

  if v_missing > 20 and v_missing * 2 > v_linked and not coalesce(p_confirm_many, false) then
    raise exception 'too_many_missing';
  end if;

  for v_row in select * from private.bgte_missing_items(p_sync_id) loop
    update public.inventory set quantity = 0 where pharmacy_id = v_sync.pharmacy_id and medicine_id = v_row.medicine_id;
    insert into private.bgte_sync_items (sync_id, medicine_id, kind, prev_quantity, new_quantity)
    values (p_sync_id, v_row.medicine_id, 'zeroed', v_row.quantity, 0);
  end loop;
  update private.bgte_syncs
  set status = 'done', finished_at = clock_timestamp(), zeroed_n = v_missing
  where id = p_sync_id;
  return jsonb_build_object('zeroed', v_missing, 'created', v_sync.created_n, 'changed', v_sync.changed_n,
    'unchanged', v_sync.unchanged_n, 'skipped', v_sync.skipped_n);
end;
$$;

-- -----------------------------------------------------------------------------
-- 6. Log, summary, saved layout
-- -----------------------------------------------------------------------------
create function private.bgte_sync_log(p_pharmacy_id uuid, p_limit integer default 10)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not private.is_owner(p_pharmacy_id) and not private.is_admin() then
    raise exception 'not_owner';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', s.id, 'at', s.finished_at, 'by', coalesce(nullif(p.full_name, ''), p.email), 'on_behalf', s.on_behalf,
      'file_name', s.file_name, 'first_sync', s.first_sync, 'created', s.created_n, 'changed', s.changed_n,
      'unchanged', s.unchanged_n, 'zeroed', s.zeroed_n, 'skipped', s.skipped_n, 'ignored', s.ignored_n,
      'off_rule', s.off_rule_n) order by s.finished_at desc)
    from (select * from private.bgte_syncs x where x.pharmacy_id = p_pharmacy_id and x.status = 'done'
          order by x.finished_at desc limit least(greatest(coalesce(p_limit, 10), 1), 50)) s
    left join public.profiles p on p.id = s.user_id), '[]');
end;
$$;

create function private.bgte_summary(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not private.is_owner(p_pharmacy_id) and not private.is_admin() then
    raise exception 'not_owner';
  end if;
  return jsonb_build_object(
    'links', (select count(*) from private.bgte_links where pharmacy_id = p_pharmacy_id and medicine_id is not null),
    'ignored', (select count(*) from private.bgte_links where pharmacy_id = p_pharmacy_id and medicine_id is null),
    'syncs', (select count(*) from private.bgte_syncs where pharmacy_id = p_pharmacy_id and status = 'done'),
    'last_at', (select max(finished_at) from private.bgte_syncs where pharmacy_id = p_pharmacy_id and status = 'done'),
    'subscription_active', private.pharmacy_has_paid_access(p_pharmacy_id));
end;
$$;

create function private.bgte_get_layout(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not private.is_owner(p_pharmacy_id) and not private.is_admin() then
    raise exception 'not_owner';
  end if;
  return (select l.columns from private.bgte_layouts l where l.pharmacy_id = p_pharmacy_id);
end;
$$;

create function private.bgte_save_layout(p_pharmacy_id uuid, p_columns jsonb)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_bgte_uploader(p_pharmacy_id);
  if p_columns is null or jsonb_typeof(p_columns) <> 'object' or length(p_columns::text) > 2000 then
    raise exception 'invalid_layout';
  end if;
  insert into private.bgte_layouts (pharmacy_id, columns) values (p_pharmacy_id, p_columns)
  on conflict (pharmacy_id) do update set columns = excluded.columns, updated_at = now();
end;
$$;

-- -----------------------------------------------------------------------------
-- 7. Public wrappers
-- -----------------------------------------------------------------------------
create function public.get_pricing_rules(p_pharmacy_id uuid default null)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.get_pricing_rules(p_pharmacy_id); end; $$;

create function public.set_pharmacy_pricing(p_pharmacy_id uuid, p_low_rate numeric, p_high_rate numeric)
returns jsonb
language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.set_pharmacy_pricing(p_pharmacy_id, p_low_rate, p_high_rate); end; $$;

create function public.admin_set_pricing(p_threshold numeric, p_low_rate numeric, p_high_rate numeric, p_rounding numeric)
returns jsonb
language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.admin_set_pricing(p_threshold, p_low_rate, p_high_rate, p_rounding); end; $$;

create function public.bgte_match(p_pharmacy_id uuid, p_rows jsonb)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.bgte_match(p_pharmacy_id, p_rows); end; $$;

create function public.bgte_start_sync(p_pharmacy_id uuid, p_file_name text, p_only_in_stock boolean, p_preview boolean)
returns jsonb
language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.bgte_start_sync(p_pharmacy_id, p_file_name, p_only_in_stock, p_preview); end; $$;

create function public.bgte_sync_chunk(p_sync_id uuid, p_rows jsonb)
returns jsonb
language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.bgte_sync_chunk(p_sync_id, p_rows); end; $$;

create function public.bgte_finish_sync(p_sync_id uuid, p_confirm_many boolean default false)
returns jsonb
language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.bgte_finish_sync(p_sync_id, p_confirm_many); end; $$;

create function public.bgte_sync_log(p_pharmacy_id uuid, p_limit integer default 10)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.bgte_sync_log(p_pharmacy_id, p_limit); end; $$;

create function public.bgte_summary(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.bgte_summary(p_pharmacy_id); end; $$;

create function public.bgte_get_layout(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.bgte_get_layout(p_pharmacy_id); end; $$;

create function public.bgte_save_layout(p_pharmacy_id uuid, p_columns jsonb)
returns void
language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); perform private.bgte_save_layout(p_pharmacy_id, p_columns); end; $$;

-- -----------------------------------------------------------------------------
-- 8. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.pricing_rules(uuid), private.suggest_sale_price(uuid, numeric), private.get_pricing_rules(uuid),
  private.set_pharmacy_pricing(uuid, numeric, numeric), private.admin_set_pricing(numeric, numeric, numeric, numeric),
  private.assert_bgte_uploader(uuid), private.bgte_name_match(uuid, jsonb), private.bgte_match(uuid, jsonb),
  private.bgte_start_sync(uuid, text, boolean, boolean), private.bgte_sync_chunk(uuid, jsonb), private.bgte_finish_sync(uuid, boolean),
  private.bgte_missing_items(uuid), private.bgte_sync_log(uuid, integer), private.bgte_summary(uuid), private.bgte_get_layout(uuid), private.bgte_save_layout(uuid, jsonb)
  from public, anon, authenticated;
revoke all on function public.get_pricing_rules(uuid), public.set_pharmacy_pricing(uuid, numeric, numeric),
  public.admin_set_pricing(numeric, numeric, numeric, numeric), public.bgte_match(uuid, jsonb),
  public.bgte_start_sync(uuid, text, boolean, boolean), public.bgte_sync_chunk(uuid, jsonb), public.bgte_finish_sync(uuid, boolean),
  public.bgte_sync_log(uuid, integer), public.bgte_summary(uuid), public.bgte_get_layout(uuid), public.bgte_save_layout(uuid, jsonb)
  from public, anon;
grant execute on function public.get_pricing_rules(uuid), public.set_pharmacy_pricing(uuid, numeric, numeric),
  public.admin_set_pricing(numeric, numeric, numeric, numeric), public.bgte_match(uuid, jsonb),
  public.bgte_start_sync(uuid, text, boolean, boolean), public.bgte_sync_chunk(uuid, jsonb), public.bgte_finish_sync(uuid, boolean),
  public.bgte_sync_log(uuid, integer), public.bgte_summary(uuid), public.bgte_get_layout(uuid), public.bgte_save_layout(uuid, jsonb)
  to authenticated;

notify pgrst, 'reload schema';
