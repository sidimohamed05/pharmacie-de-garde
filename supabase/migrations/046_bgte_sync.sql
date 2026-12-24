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
--   4. Pharmacy products (nobody is ever asked about an item): what is not matched with confidence (saved link, barcode,
--      CIP7, automatic name) is created as a « pharmacy product » (hidden from citizens until the supervisor reviews it):
--      private.private_products, admin_unregistered_* (grouped by code, then by cleaned name), admin_review_unregistered
--      (link to the registry / preparation or supply / not registered), journaled. merge_medicine (036) now also moves the
--      purchase prices and the BGTE links. Citizens never see a pharmacy product before the review.
--   5. Prices: the sale price is always the pharmacy's own (its file, what it typed, or its own margin rule applied to its own
--      purchase price). The registry price is never used as a sale price: private.official_sale_price now returns null
--      (027's import and « add medicine » no longer fall back to it); it stays a comparison for the owner.
--   6. Profit: take_stock (036) uses the file's purchase price (Pump, private.inventory_costs) for the boxes without a dated batch.
--   7. Margin rule: changing it never changes current prices; recompute_prices (preview, then apply) is optional; every change
--      (global, pharmacy, recompute) is in private.pricing_log.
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

-- Every change of the rule: global (pharmacy_id null), a pharmacy's own rates, or an « apply to current prices ».
create table private.pricing_log (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  scope text not null check (scope in ('global', 'pharmacy', 'recompute')),
  pharmacy_id uuid references public.pharmacies (id) on delete cascade,
  user_id uuid references auth.users (id) on delete set null,
  before jsonb,
  after jsonb
);
alter table private.pricing_log enable row level security;
revoke all on private.pricing_log from public, anon, authenticated;
create index pricing_log_pharmacy_idx on private.pricing_log (pharmacy_id, at desc) where pharmacy_id is not null;
create index pricing_log_user_idx on private.pricing_log (user_id) where user_id is not null;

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
declare
  v_before jsonb;
begin
  perform private.assert_paid_owner(p_pharmacy_id);
  v_before := private.pricing_rules(p_pharmacy_id);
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
  insert into private.pricing_log (scope, pharmacy_id, user_id, before, after)
  values ('pharmacy', p_pharmacy_id, (select auth.uid()), v_before, private.pricing_rules(p_pharmacy_id));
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
  insert into private.pricing_log (scope, user_id, before, after)
  values ('global', (select auth.uid()), v_before, private.pricing_rules(null));
  return private.pricing_rules(null);
end;
$$;

-- The purchase price known for an item: the file's (Pump), else the average of its dated batches that have one.
create function private.unit_cost_of(p_pharmacy_id uuid, p_medicine_id uuid)
returns numeric
language plpgsql stable security definer set search_path = ''
as $$
begin
  return coalesce(
    (select c.unit_cost from private.inventory_costs c where c.pharmacy_id = p_pharmacy_id and c.medicine_id = p_medicine_id),
    (select round(sum(b.quantity * b.unit_cost) / nullif(sum(b.quantity), 0), 2)
     from private.stock_batches b
     where b.pharmacy_id = p_pharmacy_id and b.medicine_id = p_medicine_id and b.unit_cost is not null and b.quantity > 0));
end;
$$;

-- Optional « recompute »: the rule applied to the items that have a purchase price. Preview first (counts + 30 examples);
-- applying changes only the sale price of those items, and is journaled. Owner / co-owner.
create function private.recompute_prices(p_pharmacy_id uuid, p_preview boolean default true)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_changed integer;
  v_same integer;
  v_nocost integer;
  v_sample jsonb;
begin
  perform private.assert_paid_owner(p_pharmacy_id);
  with calc as materialized (
    select i.medicine_id, i.sale_price as old_price,
           private.suggest_sale_price(p_pharmacy_id, private.unit_cost_of(p_pharmacy_id, i.medicine_id)) as new_price
    from public.inventory i where i.pharmacy_id = p_pharmacy_id
  )
  select count(*) filter (where c.new_price is not null and c.old_price is distinct from c.new_price),
         count(*) filter (where c.new_price is not null and c.old_price is not distinct from c.new_price),
         count(*) filter (where c.new_price is null),
         coalesce((select jsonb_agg(jsonb_build_object('medicine_id', x.medicine_id, 'name', x.name, 'old', x.old_price, 'new', x.new_price) order by x.name, x.medicine_id)
                   from (select c2.*, m.name from calc c2 join public.medicines m on m.id = c2.medicine_id
                         where c2.new_price is not null and c2.old_price is distinct from c2.new_price
                         order by m.name, c2.medicine_id limit 30) x), '[]')
  into v_changed, v_same, v_nocost, v_sample
  from calc c;
  if not coalesce(p_preview, true) then
    update public.inventory i set sale_price = c.new_price
    from (select i2.medicine_id, i2.sale_price as old_price,
                 private.suggest_sale_price(p_pharmacy_id, private.unit_cost_of(p_pharmacy_id, i2.medicine_id)) as new_price
          from public.inventory i2 where i2.pharmacy_id = p_pharmacy_id) c
    where i.pharmacy_id = p_pharmacy_id and i.medicine_id = c.medicine_id
      and c.new_price is not null and c.old_price is distinct from c.new_price;
    insert into private.pricing_log (scope, pharmacy_id, user_id, before, after)
    values ('recompute', p_pharmacy_id, (select auth.uid()), private.pricing_rules(p_pharmacy_id),
            jsonb_build_object('changed', v_changed, 'unchanged', v_same, 'no_cost', v_nocost));
  end if;
  return jsonb_build_object('applied', not coalesce(p_preview, true), 'changed', v_changed, 'unchanged', v_same,
                            'no_cost', v_nocost, 'sample', v_sample);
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
  off_rule_n integer not null default 0,
  linked_n integer not null default 0,     -- rows tied to a registry medicine
  private_n integer not null default 0     -- rows that are pharmacy products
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

-- A pharmacy product: an item of a BGTE file that is not (with confidence) a registry medicine. It is a row of
-- public.medicines (verified = false, hidden_at set: no citizen sees it, 026) so that stock, sales and statistics work as usual.
-- Two pharmacies with the same product name share the row (a medicine name + form + manufacturer is unique, 021).
create table private.private_products (
  medicine_id uuid primary key references public.medicines (id) on delete cascade,
  pharmacy_id uuid references public.pharmacies (id) on delete set null,   -- the pharmacy that created it
  code text check (code is null or code ~ '^[0-9A-Z-]{4,64}$'),            -- a real barcode only, never a BGTE internal code
  bgte_key text check (bgte_key is null or char_length(bgte_key) <= 200),
  name_key text not null,                                                   -- cleaned name (private.med_key): the grouping key
  state text not null default 'pending' check (state in ('pending', 'preparation', 'unregistered')),
  decided_by uuid references auth.users (id) on delete set null,
  decided_at timestamptz,
  created_at timestamptz not null default now()
);
alter table private.private_products enable row level security;
revoke all on private.private_products from public, anon, authenticated;
create index private_products_pharmacy_idx on private.private_products (pharmacy_id) where pharmacy_id is not null;
create index private_products_code_idx on private.private_products (code) where code is not null;
create index private_products_name_key_idx on private.private_products (name_key);
create index private_products_state_idx on private.private_products (state, created_at);
create index private_products_decided_by_idx on private.private_products (decided_by) where decided_by is not null;

-- Grouping key of the supervisor's list: the code when there is one, else the cleaned name.
create function private.private_group_key(p_code text, p_name_key text)
returns text
language sql immutable set search_path = ''
as $$ select case when p_code is not null then 'c:' || p_code else 'n:' || p_name_key end $$;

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
    elsif found and exists (select 1 from public.medicines m where m.id = v_link.medicine_id
                            and (m.hidden_at is null or exists (select 1 from private.private_products x where x.medicine_id = m.id))) then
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

-- The pharmacy product of an item that is not a registry medicine. Created hidden (no citizen sees it); a decision already
-- taken by the supervisor for the same code (or, without a code, the same cleaned name) applies at once: « preparation » shares
-- the visible row, « not registered » stays hidden. p_distinct: the name is already used in this upload by another item.
create function private.bgte_private_product(p_pharmacy_id uuid, p_key text, p_name text, p_barcode text, p_distinct boolean default false)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_base text := left(trim(coalesce(p_name, '')), 200);
  v_name text;
  v_code text := private.normalize_barcode(p_barcode);
  v_nkey text;
  v_prev record;
  v_same uuid;
  v_id uuid;
  v_state text := 'pending';
  v_try integer := 0;
begin
  if char_length(v_base) < 2 then
    v_base := left('Produit ' || coalesce(nullif(trim(p_key), ''), '?'), 200);
  end if;
  v_name := v_base;
  v_nkey := coalesce(private.med_key(v_base), lower(regexp_replace(v_base, '\s+', ' ', 'g')));
  if (select count(*) from private.private_products pp where pp.pharmacy_id = p_pharmacy_id) >= 20000 then
    raise exception 'too_many_private_products';
  end if;

  select pp.medicine_id, pp.state into v_prev from private.private_products pp
  where pp.state in ('preparation', 'unregistered')
    and ((v_code is not null and pp.code = v_code) or (v_code is null and pp.code is null and pp.name_key = v_nkey))
  order by (pp.state = 'preparation') desc, pp.decided_at desc nulls last, pp.medicine_id limit 1;
  if found then
    if v_prev.state = 'preparation' and not p_distinct then
      return v_prev.medicine_id;
    end if;
    v_state := case when v_prev.state = 'unregistered' then 'unregistered' else 'pending' end;
  end if;

  loop
    select m.id into v_same from public.medicines m
    where lower(m.name) = lower(v_name) and lower(coalesce(m.form, '')) = '' and m.holder_key = private.holder_key(null);
    exit when not found;
    if not p_distinct and v_try = 0 and exists (select 1 from private.private_products x where x.medicine_id = v_same) then
      return v_same;   -- the same product of another pharmacy: one row (stock is per pharmacy)
    end if;
    v_try := v_try + 1;
    if v_try > 4 then
      raise exception 'private_product_name_clash';
    end if;
    v_name := left(v_base, 180) || ' · ' || case when v_try = 1 then left(coalesce(p_key, ''), 12) else substr(md5(random()::text), 1, 6) end;
  end loop;

  insert into public.medicines (name, verified, proposed_by, hidden_at)
  values (v_name, false, p_pharmacy_id, now())
  returning id into v_id;
  insert into private.private_products (medicine_id, pharmacy_id, code, bgte_key, name_key, state, decided_at)
  values (v_id, p_pharmacy_id, v_code, left(p_key, 200), v_nkey, v_state, case when v_state <> 'pending' then now() end);
  return v_id;
end;
$$;

-- rows: [{ key, medicine_id | null, ignore, name, barcode, stock, pump, price, label }] (≤ 500)
-- A row WITHOUT medicine_id is a pharmacy product (created if it does not exist yet): nobody is asked about an item.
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
  v_med_text text;
  v_name text;
  v_new_private boolean;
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
  v_linked integer := 0;
  v_private integer := 0;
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

    v_med_text := nullif(trim(coalesce(v_row ->> 'medicine_id', '')), '');
    v_new_private := v_med_text is null;
    v_name := left(coalesce(nullif(trim(v_row ->> 'name'), ''), nullif(trim(v_row ->> 'label'), ''), v_key), 200);
    if not v_new_private then
      begin
        v_med := v_med_text::uuid;
      exception when invalid_text_representation then
        v_med := null;
      end;
      if v_med is null or not exists (
           select 1 from public.medicines m
           where m.id = v_med
             and ((m.hidden_at is null and (m.verified or private.medicine_visible(m, v_sync.pharmacy_id)))
                  or (private.medicine_visible(m, v_sync.pharmacy_id) and exists (select 1 from private.private_products x where x.medicine_id = m.id)))) then
        raise exception 'medicine_not_found' using detail = 'row ' || v_i;
      end if;
    end if;

    if coalesce(v_row ->> 'stock', '') !~ '^[0-9]{1,6}$' or (v_row ->> 'stock')::integer > 100000 then
      raise exception 'invalid_quantity' using detail = 'row ' || v_i;
    end if;
    v_stock := (v_row ->> 'stock')::integer;

    -- Two BGTE items of the same upload on the same registry medicine: the first one is linked, the next ones are kept
    -- as pharmacy products of their own (nothing of the file is lost; the supervisor can merge them later).
    if not v_new_private and exists (select 1 from private.bgte_sync_seen s where s.sync_id = p_sync_id and s.medicine_id = v_med and s.bgte_key <> v_key) then
      v_duplicate := v_duplicate + 1;
      v_new_private := true;
      v_med := null;
    end if;

    -- Not stocked here and nothing in the file: nothing is created (neither a product nor a link).
    if v_new_private and v_stock = 0 and v_sync.only_in_stock then
      insert into private.bgte_sync_seen (sync_id, bgte_key) values (p_sync_id, v_key) on conflict do nothing;
      v_skipped := v_skipped + 1;
      continue;
    end if;

    if v_new_private and not v_dry then
      v_med := private.bgte_private_product(v_sync.pharmacy_id, v_key, v_name, v_row ->> 'barcode');
      -- the shared row of a same-name product may already be taken by another item of this upload
      if exists (select 1 from private.bgte_sync_seen s where s.sync_id = p_sync_id and s.medicine_id = v_med and s.bgte_key <> v_key) then
        v_med := private.bgte_private_product(v_sync.pharmacy_id, v_key, v_name, v_row ->> 'barcode', true);
      end if;
    end if;
    insert into private.bgte_sync_seen (sync_id, bgte_key, medicine_id) values (p_sync_id, v_key, v_med)
    on conflict (sync_id, bgte_key) do update set medicine_id = excluded.medicine_id;

    if v_new_private or exists (select 1 from private.private_products x where x.medicine_id = v_med) then
      v_private := v_private + 1;
    else
      v_linked := v_linked + 1;
    end if;

    -- Prices (MRU): what is not a valid price is ignored, never an error. The registry price is never used.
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

    v_inv := null;
    v_old_cost := null;
    if v_med is not null then
      select * into v_inv from public.inventory where pharmacy_id = v_sync.pharmacy_id and medicine_id = v_med;
      select unit_cost into v_old_cost from private.inventory_costs where pharmacy_id = v_sync.pharmacy_id and medicine_id = v_med;
    end if;

    -- The price the item will have: the file's; else the pharmacy's own rule when it has none; else what it has.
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
      off_rule_n = off_rule_n + v_off, linked_n = linked_n + v_linked, private_n = private_n + v_private
  where id = p_sync_id;

  return jsonb_build_object('created', v_created, 'changed', v_changed, 'unchanged', v_unchanged, 'skipped', v_skipped,
    'ignored', v_ignored, 'duplicate', v_duplicate, 'off_rule', v_off, 'above_rule', v_above, 'rule_priced', v_ruled,
    'linked', v_linked, 'private', v_private, 'changes', v_detail);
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
    'unchanged', v_sync.unchanged_n, 'skipped', v_sync.skipped_n, 'linked', v_sync.linked_n, 'private', v_sync.private_n);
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
      'off_rule', s.off_rule_n, 'linked', s.linked_n, 'private', s.private_n) order by s.finished_at desc)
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
-- 6b. Pharmacy products, prices and profit
-- -----------------------------------------------------------------------------
-- The registry price is never a sale price (027's import and « add medicine » used it when the pharmacy had none): the
-- sale price is the pharmacy's own. The official price stays visible to the owner as a comparison only.
create or replace function private.official_sale_price(p_medicine_id uuid)
returns numeric
language sql stable set search_path = ''
as $$ select null::numeric $$;

-- take_stock (036): the boxes without a dated batch (imported from BGTE) cost the file's purchase price (Pump), so the
-- profit of their sales is known.
create or replace function private.take_stock(p_pharmacy_id uuid, p_medicine_id uuid, p_quantity integer)
returns table (quantity_left integer, unit_price numeric, unit_cost numeric)
language plpgsql security definer set search_path = ''
as $$
declare
  v_quantity integer;
  v_price numeric;
  v_expired integer;
  v_need integer := p_quantity;
  v_take integer;
  v_row record;
  v_cost_sum numeric := 0;
  v_unknown boolean := false;   -- some boxes taken have no purchase price
  v_pump numeric;
begin
  -- The row is locked: two phones selling the last box at the same time cannot both succeed.
  select i.quantity, i.sale_price into v_quantity, v_price from public.inventory i
  where i.pharmacy_id = p_pharmacy_id and i.medicine_id = p_medicine_id for update;
  if not found then
    raise exception 'not_in_stock_list';
  end if;
  v_expired := private.expired_quantity(p_pharmacy_id, p_medicine_id);
  if v_quantity - v_expired < p_quantity then
    raise exception 'insufficient_stock';
  end if;
  select c.unit_cost into v_pump from private.inventory_costs c where c.pharmacy_id = p_pharmacy_id and c.medicine_id = p_medicine_id;

  for v_row in
    select b.id, b.quantity, b.unit_cost from private.stock_batches b
    where b.pharmacy_id = p_pharmacy_id and b.medicine_id = p_medicine_id and b.expires_on >= private.today_nkc()
    order by b.expires_on, b.id
    for update
  loop
    exit when v_need <= 0;
    v_take := least(v_need, v_row.quantity);
    if v_row.unit_cost is null then
      v_unknown := true;
    else
      v_cost_sum := v_cost_sum + v_take * v_row.unit_cost;
    end if;
    if v_take = v_row.quantity then
      delete from private.stock_batches where id = v_row.id;
    else
      update private.stock_batches set quantity = quantity - v_take where id = v_row.id;
    end if;
    v_need := v_need - v_take;
  end loop;

  if v_need > 0 then
    -- undated boxes: the purchase price of the file when there is one
    if v_pump is null then
      v_unknown := true;
    else
      v_cost_sum := v_cost_sum + v_need * v_pump;
    end if;
  end if;

  update public.inventory set quantity = quantity - p_quantity
  where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id;
  return query select v_quantity - v_expired - p_quantity, v_price,
                       case when v_unknown then null else round(v_cost_sum / p_quantity, 4) end;
end;
$$;

-- A scan finds the pharmacy's own product (a pharmacy product keeps its code for the pharmacy that has it).
create or replace function private.barcode_medicine(p_pharmacy_id uuid, p_code text)
returns uuid
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    (select case when c.status in ('official', 'confirmed') then c.medicine_id
                 else (select v.medicine_id from private.barcode_votes v where v.code = c.code and v.pharmacy_id = p_pharmacy_id) end
     from private.barcode_codes c
     where c.code = private.normalize_barcode(p_code)),
    (select pp.medicine_id from private.private_products pp
     join public.inventory i on i.medicine_id = pp.medicine_id and i.pharmacy_id = p_pharmacy_id
     where pp.code = private.normalize_barcode(p_code)
     order by pp.created_at, pp.medicine_id limit 1));
$$;

-- merge_medicine (036) split in two: the core merges `from` into `into` (no check), the public function keeps the checks.
-- New: the file's purchase prices (Pump) and the BGTE links and adjustment lines follow the medicine; each pharmacy keeps
-- its own sale price (the price of the pharmacy's row of the target wins; else the copy's).
create function private.merge_medicine_core(p_medicine_id uuid, p_into_id uuid)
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
  select * into v_from from public.medicines where id = p_medicine_id for update;
  select * into v_into from public.medicines where id = p_into_id for update;

  insert into public.inventory as inv (pharmacy_id, medicine_id, quantity, sale_price)
  select i.pharmacy_id, p_into_id, i.quantity, i.sale_price from public.inventory i where i.medicine_id = p_medicine_id
  on conflict (pharmacy_id, medicine_id)
  do update set quantity = inv.quantity + excluded.quantity, sale_price = coalesce(inv.sale_price, excluded.sale_price), updated_at = now();
  get diagnostics v_stock = row_count;
  insert into private.inventory_costs (pharmacy_id, medicine_id, unit_cost, updated_at)
  select c.pharmacy_id, p_into_id, c.unit_cost, c.updated_at from private.inventory_costs c where c.medicine_id = p_medicine_id
  on conflict (pharmacy_id, medicine_id) do nothing;
  insert into private.stock_batches as b (pharmacy_id, medicine_id, quantity, expires_on, batch_no, unit_cost)
  select s.pharmacy_id, p_into_id, s.quantity, s.expires_on, s.batch_no, s.unit_cost from private.stock_batches s where s.medicine_id = p_medicine_id
  on conflict (pharmacy_id, medicine_id, expires_on, (coalesce(batch_no, '')))
  do update set quantity = b.quantity + excluded.quantity,
    unit_cost = private.merge_cost(b.quantity, b.unit_cost, excluded.quantity, excluded.unit_cost);
  delete from public.inventory where medicine_id = p_medicine_id;

  -- The barcode dictionary follows (045).
  update private.barcode_votes v set medicine_id = p_into_id where v.medicine_id = p_medicine_id
    and not exists (select 1 from private.barcode_votes x where x.code = v.code and x.pharmacy_id = v.pharmacy_id and x.medicine_id = p_into_id);
  delete from private.barcode_votes where medicine_id = p_medicine_id;
  update private.barcode_codes set medicine_id = p_into_id where medicine_id = p_medicine_id;
  perform private.barcode_recompute(c.code) from private.barcode_codes c where c.medicine_id = p_into_id and c.status <> 'official';
  update public.pharmacy_barcodes set medicine_id = p_into_id where medicine_id = p_medicine_id;
  get diagnostics v_barcodes = row_count;
  update public.reservations set medicine_id = p_into_id where medicine_id = p_medicine_id;
  get diagnostics v_reservations = row_count;
  update private.sales set medicine_id = p_into_id where medicine_id = p_medicine_id;
  get diagnostics v_sales = row_count;
  update private.bgte_links set medicine_id = p_into_id where medicine_id = p_medicine_id;
  update private.bgte_sync_items set medicine_id = p_into_id where medicine_id = p_medicine_id;

  delete from public.medicines where id = p_medicine_id;

  perform private.log_admin('medicine_merged', v_from.proposed_by, concat_ws(' ', v_from.name, v_from.form),
    jsonb_build_object('into_id', p_into_id, 'into', concat_ws(' ', v_into.name, v_into.form),
                       'pharmacies', v_stock, 'barcodes', v_barcodes, 'reservations', v_reservations, 'sales', v_sales));
  return jsonb_build_object('pharmacies', v_stock, 'barcodes', v_barcodes, 'reservations', v_reservations, 'sales', v_sales);
end;
$$;

create or replace function public.merge_medicine(p_medicine_id uuid, p_into_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_from public.medicines;
  v_into public.medicines;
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
  return private.merge_medicine_core(p_medicine_id, p_into_id);
end;
$$;

-- ---- The supervisor's review of pharmacy products -----------------------------------------------------------------
-- Groups: by code, then (no code) by cleaned name; the most pharmacies first; search on name or code.
create function private.admin_unregistered_groups(p_search text default null, p_state text default 'pending',
                                                  p_limit integer default 30, p_offset integer default 0)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_q text := nullif(lower(trim(coalesce(p_search, ''))), '');
  v_state text := coalesce(p_state, 'pending');
  v_limit integer := least(greatest(coalesce(p_limit, 30), 1), 100);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_total integer;
  v_rows jsonb;
begin
  perform private.assert_admin();
  if v_state not in ('pending', 'preparation', 'unregistered', 'all') then
    raise exception 'invalid_state';
  end if;
  with pp as (
    select p.medicine_id, p.code, p.state, m.name, p.created_at, private.private_group_key(p.code, p.name_key) as gkey
    from private.private_products p join public.medicines m on m.id = p.medicine_id
    where v_state = 'all' or p.state = v_state
  ), g as (
    select pp.gkey, min(pp.code) as code, (array_agg(pp.name order by pp.created_at, pp.medicine_id))[1] as label,
           min(pp.state) as state, count(*)::integer as products, array_agg(pp.medicine_id) as ids,
           (array_agg(distinct pp.name))[1:5] as names
    from pp group by pp.gkey
  ), f as (
    select g.gkey, g.code, g.label, g.state, g.products,
           (select count(distinct i.pharmacy_id) from public.inventory i where i.medicine_id = any (g.ids))::integer as pharmacies,
           g.names,
           (select coalesce(array_agg(x.name), '{}') from (
              select distinct ph.name from public.inventory i join public.pharmacies ph on ph.id = i.pharmacy_id
              where i.medicine_id = any (g.ids) order by ph.name limit 5) x) as pharmacy_names
    from g
    where v_q is null or strpos(lower(g.label), v_q) > 0 or strpos(lower(coalesce(g.code, '')), v_q) > 0
          or exists (select 1 from unnest(g.names) n where strpos(lower(n), v_q) > 0)
  )
  select (select count(*) from f),
         coalesce((select jsonb_agg(jsonb_build_object('key', x.gkey, 'code', x.code, 'label', x.label, 'state', x.state,
                     'products', x.products, 'pharmacies', x.pharmacies, 'names', x.names, 'pharmacy_names', x.pharmacy_names)
                   order by x.pharmacies desc, x.products desc, x.label, x.gkey)
                   from (select * from f order by f.pharmacies desc, f.products desc, f.label, f.gkey limit v_limit offset v_offset) x), '[]')
  into v_total, v_rows;
  return jsonb_build_object('total', v_total, 'groups', v_rows);
end;
$$;

create function private.admin_unregistered_counts()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_admin();
  return jsonb_build_object(
    'pending_products', (select count(*) from private.private_products where state = 'pending'),
    'pending_groups', (select count(distinct private.private_group_key(code, name_key)) from private.private_products where state = 'pending'),
    'preparation_products', (select count(*) from private.private_products where state = 'preparation'),
    'unregistered_products', (select count(*) from private.private_products where state = 'unregistered'));
end;
$$;

-- decision: link (p_target = a registry medicine) | preparation | unregistered. Applies to the pending products of the group.
create function private.admin_review_unregistered(p_group_key text, p_decision text, p_target_id uuid default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_ids uuid[];
  v_id uuid;
  v_canon uuid;
  v_label text;
  v_code text;
  v_target public.medicines;
  v_pharmacies integer;
  v_code_added boolean := false;
  v_n integer;
begin
  perform private.assert_admin();
  if p_decision not in ('link', 'preparation', 'unregistered') then
    raise exception 'invalid_decision';
  end if;
  if p_group_key is null or p_group_key !~ '^[cn]:.+' then
    raise exception 'group_not_found';
  end if;
  select array_agg(p.medicine_id order by p.created_at, p.medicine_id), (array_agg(m.name order by p.created_at, p.medicine_id))[1],
         min(p.code)
  into v_ids, v_label, v_code
  from private.private_products p join public.medicines m on m.id = p.medicine_id
  where p.state = 'pending' and private.private_group_key(p.code, p.name_key) = p_group_key;
  if v_ids is null then
    raise exception 'group_not_found';
  end if;
  select count(distinct i.pharmacy_id) into v_pharmacies from public.inventory i where i.medicine_id = any (v_ids);
  v_n := cardinality(v_ids);

  if p_decision = 'link' then
    select * into v_target from public.medicines where id = p_target_id;
    if not found or not v_target.verified or v_target.hidden_at is not null then
      raise exception 'not_registry_medicine';
    end if;
    foreach v_id in array v_ids loop
      perform private.merge_medicine_core(v_id, p_target_id);
    end loop;
    if v_code is not null then
      with up as (
        insert into private.barcode_codes as c (code, medicine_id, status, source, decided_by, decided_at, confirmed_at, note)
        values (v_code, p_target_id, 'confirmed', 'admin', (select auth.uid()), now(), now(), 'pharmacy products linked by the supervisor')
        on conflict (code) do update
          set medicine_id = excluded.medicine_id, status = 'confirmed', source = 'admin', decided_by = excluded.decided_by,
              decided_at = excluded.decided_at, confirmed_at = excluded.confirmed_at, updated_at = now()
          where c.status in ('suggested', 'disputed') or c.medicine_id = excluded.medicine_id
        returning 1)
      select exists (select 1 from up) into v_code_added;
      if v_code_added then
        perform private.barcode_log_add(v_code, 'admin_set', null, p_target_id, jsonb_build_object('from', 'pharmacy products'));
      end if;
    end if;
  elsif p_decision = 'preparation' then
    select p.medicine_id into v_canon from private.private_products p
    where p.state = 'preparation' and private.private_group_key(p.code, p.name_key) = p_group_key
    order by p.created_at, p.medicine_id limit 1;
    if v_canon is null then
      v_canon := v_ids[1];
    end if;
    foreach v_id in array v_ids loop
      if v_id <> v_canon then
        perform private.merge_medicine_core(v_id, v_canon);
      end if;
    end loop;
    update private.private_products set state = 'preparation', decided_by = (select auth.uid()), decided_at = now()
    where medicine_id = v_canon;
    update public.medicines set hidden_at = null, hidden_by = null where id = v_canon;
  else
    update private.private_products set state = 'unregistered', decided_by = (select auth.uid()), decided_at = now()
    where medicine_id = any (v_ids);
  end if;

  perform private.log_admin('private_product_' || p_decision, null, v_label,
    jsonb_build_object('group', p_group_key, 'products', v_n, 'pharmacies', v_pharmacies, 'target', p_target_id,
                       'code_added', v_code_added));
  return jsonb_build_object('products', v_n, 'pharmacies', v_pharmacies, 'code_added', v_code_added);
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

create function public.recompute_prices(p_pharmacy_id uuid, p_preview boolean default true)
returns jsonb
language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.recompute_prices(p_pharmacy_id, p_preview); end; $$;

create function public.admin_unregistered_groups(p_search text default null, p_state text default 'pending',
                                                 p_limit integer default 30, p_offset integer default 0)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.admin_unregistered_groups(p_search, p_state, p_limit, p_offset); end; $$;

create function public.admin_unregistered_counts()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.admin_unregistered_counts(); end; $$;

create function public.admin_review_unregistered(p_group_key text, p_decision text, p_target_id uuid default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.admin_review_unregistered(p_group_key, p_decision, p_target_id); end; $$;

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
  private.bgte_missing_items(uuid), private.bgte_sync_log(uuid, integer), private.bgte_summary(uuid), private.bgte_get_layout(uuid), private.bgte_save_layout(uuid, jsonb),
  private.unit_cost_of(uuid, uuid), private.recompute_prices(uuid, boolean), private.private_group_key(text, text),
  private.bgte_private_product(uuid, text, text, text, boolean), private.merge_medicine_core(uuid, uuid),
  private.admin_unregistered_groups(text, text, integer, integer), private.admin_unregistered_counts(),
  private.admin_review_unregistered(text, text, uuid)
  from public, anon, authenticated;
revoke all on function public.get_pricing_rules(uuid), public.set_pharmacy_pricing(uuid, numeric, numeric),
  public.admin_set_pricing(numeric, numeric, numeric, numeric), public.bgte_match(uuid, jsonb),
  public.bgte_start_sync(uuid, text, boolean, boolean), public.bgte_sync_chunk(uuid, jsonb), public.bgte_finish_sync(uuid, boolean),
  public.bgte_sync_log(uuid, integer), public.bgte_summary(uuid), public.bgte_get_layout(uuid), public.bgte_save_layout(uuid, jsonb),
  public.recompute_prices(uuid, boolean), public.admin_unregistered_groups(text, text, integer, integer),
  public.admin_unregistered_counts(), public.admin_review_unregistered(text, text, uuid)
  from public, anon;
grant execute on function public.get_pricing_rules(uuid), public.set_pharmacy_pricing(uuid, numeric, numeric),
  public.admin_set_pricing(numeric, numeric, numeric, numeric), public.bgte_match(uuid, jsonb),
  public.bgte_start_sync(uuid, text, boolean, boolean), public.bgte_sync_chunk(uuid, jsonb), public.bgte_finish_sync(uuid, boolean),
  public.bgte_sync_log(uuid, integer), public.bgte_summary(uuid), public.bgte_get_layout(uuid), public.bgte_save_layout(uuid, jsonb),
  public.recompute_prices(uuid, boolean), public.admin_unregistered_groups(text, text, integer, integer),
  public.admin_unregistered_counts(), public.admin_review_unregistered(text, text, uuid)
  to authenticated;

notify pgrst, 'reload schema';
