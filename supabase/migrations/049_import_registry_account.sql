-- =============================================================================
-- Dawaï — 049_import_registry_account (feedback of the first real pharmacy, 2026-12-26)
--   1. One importer (the 046 engine) for every file: items are keyed by their cleaned NAME (not by the software's code),
--      an item already in the pharmacy's stock is recognised by that name, all the barcodes of an item are kept, expiry
--      dates of the file become batches, writes are set-based, and a chunk sent twice is applied once (resume).
--   2. Expiry dates are optional everywhere; undated boxes can be dated later; the sales log knows the expiry date.
--   3. Registry: « approve all » (no line by line review, lines without a price are accepted), « empty the registry »
--      (every pharmacy item linked to it first becomes a pharmacy product: nothing of any stock changes).
--   4. Account deletion by the user (Google Play / Apple requirement).
-- Run once, as a whole, after 048. Then supabase/tests/049_import_registry_account_test.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Import
-- -----------------------------------------------------------------------------
-- The key of an item: its name, upper case, single spaces. Never a similarity: « B/10 » and « B/30 » are two items.
create function private.import_key(p_name text)
returns text
language sql immutable set search_path = ''
as $$
  select left('n:' || upper(btrim(regexp_replace(translate(coalesce(p_name, ''), chr(160) || chr(8239) || chr(8201), '   '), '\s+', ' ', 'g'))), 200)
$$;

-- Links saved by 046 were keyed by the software's code: re-keyed by name (one link per name, the latest wins).
delete from private.bgte_links l
where l.label is not null and exists (
  select 1 from private.bgte_links x
  where x.pharmacy_id = l.pharmacy_id and x.label is not null and private.import_key(x.label) = private.import_key(l.label)
    and (x.updated_at, x.bgte_key) > (l.updated_at, l.bgte_key));
update private.bgte_links l set bgte_key = private.import_key(l.label)
where l.label is not null and l.bgte_key is distinct from private.import_key(l.label)
  and not exists (select 1 from private.bgte_links x where x.pharmacy_id = l.pharmacy_id and x.bgte_key = private.import_key(l.label));

-- A chunk already applied answers what it answered (a lost connection, « resume »).
create table private.import_chunks (
  sync_id uuid not null references private.bgte_syncs (id) on delete cascade,
  chunk integer not null check (chunk >= 0),
  result jsonb not null,
  primary key (sync_id, chunk)
);
alter table private.import_chunks enable row level security;
revoke all on private.import_chunks from public, anon, authenticated;

-- 046's matching + « already in my stock under this name »; the name search of the registry only runs for the rows that
-- are still unknown (a second import of a big file is cheap).
create or replace function private.bgte_match(p_pharmacy_id uuid, p_rows jsonb)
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
  v_own jsonb;
  v_unknown jsonb;
begin
  perform private.assert_bgte_uploader(p_pharmacy_id);
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) = 0 then
    raise exception 'import_empty';
  end if;
  if jsonb_array_length(p_rows) > 500 then
    raise exception 'import_too_many_rows';
  end if;

  select coalesce(jsonb_object_agg(x.i, x.id), '{}') into v_own
  from (
    select r.value ->> 'i' as i, (array_agg(s.id order by s.id))[1] as id
    from jsonb_array_elements(p_rows) as r
    join (select m.id, private.import_key(m.name) as k from public.inventory inv join public.medicines m on m.id = inv.medicine_id
          where inv.pharmacy_id = p_pharmacy_id) s on s.k = private.import_key(r.value ->> 'name')
    where (r.value ->> 'i') is not null
    group by r.value ->> 'i'
  ) x;

  select coalesce(jsonb_agg(r.value), '[]') into v_unknown
  from jsonb_array_elements(p_rows) as r
  where not (v_own ? (r.value ->> 'i'))
    and not exists (select 1 from private.bgte_links l where l.pharmacy_id = p_pharmacy_id and l.bgte_key = left(coalesce(r.value ->> 'key', ''), 200));
  select coalesce(jsonb_object_agg(n.i::text, jsonb_build_object('by', n.by, 'candidates', n.candidates)), '{}')
  into v_names from private.bgte_name_match(p_pharmacy_id, v_unknown) n;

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

    if v_status = 'none' and v_own ? v_i::text then
      v_status := 'name';
      v_med := (v_own ->> v_i::text)::uuid;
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

-- 047's function without the per-row count of the pharmacy's products (quadratic on a big file: the chunk checks it once).
create or replace function private.bgte_private_product(p_pharmacy_id uuid, p_key text, p_name text, p_barcode text, p_distinct boolean default false)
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

  select pp.medicine_id, pp.state into v_prev from private.private_products pp
  where pp.state in ('preparation', 'excluded')
    and ((v_code is not null and pp.code = v_code) or (v_code is null and pp.code is null and pp.name_key = v_nkey))
  order by (pp.state = 'preparation') desc, pp.decided_at desc nulls last, pp.medicine_id limit 1;
  if found then
    if v_prev.state = 'preparation' and not p_distinct then
      return v_prev.medicine_id;
    end if;
    v_state := case when v_prev.state = 'excluded' then 'excluded' else 'pending' end;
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
    v_name := left(v_base, 180) || ' · ' || case when v_try = 1 then left(regexp_replace(coalesce(p_key, ''), '^n:', ''), 12) else substr(md5(random()::text), 1, 6) end;
  end loop;

  insert into public.medicines (name, verified, proposed_by, hidden_at, hidden_by)
  values (v_name, false, p_pharmacy_id, case when v_state = 'excluded' then now() end, null)
  returning id into v_id;
  insert into private.private_products (medicine_id, pharmacy_id, code, bgte_key, name_key, state, decided_at)
  values (v_id, p_pharmacy_id, v_code, left(p_key, 200), v_nkey, v_state, case when v_state <> 'pending' then now() end);
  return v_id;
end;
$$;

drop function public.bgte_sync_chunk(uuid, jsonb);
drop function private.bgte_sync_chunk(uuid, jsonb);

-- rows: [{ key, medicine_id | null, ignore, name, label, stock, pump, price, barcodes: [..], batches: [{expires_on, quantity}] }]
-- (≤ 500). p_chunk: the number of the chunk in the upload; sent twice = applied once. The decisions are taken row by row,
-- the writes (stock, costs, barcodes, batches, links) are done for the whole chunk at once.
create function private.bgte_sync_chunk(p_sync_id uuid, p_rows jsonb, p_chunk integer default null)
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
  v_barcode text;
  v_codes jsonb;
  v_batches jsonb;
  v_batch jsonb;
  v_dated integer;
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
  v_write jsonb := '[]';
  v_detail jsonb := '[]';
  v_result jsonb;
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
  if p_chunk is not null then
    select c.result into v_result from private.import_chunks c where c.sync_id = p_sync_id and c.chunk = p_chunk;
    if found then
      return v_result;
    end if;
  end if;
  v_dry := v_sync.status = 'preview';
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) = 0 then
    raise exception 'import_empty';
  end if;
  if jsonb_array_length(p_rows) > 500 then
    raise exception 'import_too_many_rows';
  end if;
  if (select count(*) from private.private_products pp where pp.pharmacy_id = v_sync.pharmacy_id) + jsonb_array_length(p_rows) > 100000 then
    raise exception 'too_many_private_products';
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

    v_batches := coalesce(v_row -> 'batches', '[]');
    if jsonb_typeof(v_batches) <> 'array' or jsonb_array_length(v_batches) > 100 then
      raise exception 'import_invalid_row' using detail = 'row ' || v_i;
    end if;
    v_dated := 0;
    for v_batch in select b.value from jsonb_array_elements(v_batches) as b loop
      if coalesce(v_batch ->> 'expires_on', '') !~ '^20[0-9]{2}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$'
         or coalesce(v_batch ->> 'quantity', '') !~ '^[1-9][0-9]{0,5}$' then
        raise exception 'invalid_expiry' using detail = 'row ' || v_i;
      end if;
      begin
        perform (v_batch ->> 'expires_on')::date;
      exception when others then
        raise exception 'invalid_expiry' using detail = 'row ' || v_i;
      end;
      v_dated := v_dated + (v_batch ->> 'quantity')::integer;
    end loop;
    if v_dated > v_stock then
      raise exception 'invalid_quantity' using detail = 'row ' || v_i;
    end if;

    -- The real barcodes of the item (a merged item has several; an older app sends one « barcode »).
    v_codes := case when jsonb_typeof(v_row -> 'barcodes') = 'array' then v_row -> 'barcodes'
                    when v_row ->> 'barcode' is not null then jsonb_build_array(v_row ->> 'barcode') else '[]' end;
    select (array_agg(c.code order by c.o))[1] into v_barcode
    from (select private.normalize_barcode(t.x) as code, t.o
          from jsonb_array_elements_text(v_codes) with ordinality as t(x, o)) c
    where c.code is not null;

    -- Two items of the same upload on the same medicine: the first one is linked, the next ones are kept as pharmacy
    -- products of their own (different names are different items).
    if not v_new_private and exists (select 1 from private.bgte_sync_seen s where s.sync_id = p_sync_id and s.medicine_id = v_med and s.bgte_key <> v_key) then
      v_duplicate := v_duplicate + 1;
      v_new_private := true;
      v_med := null;
    end if;

    -- Not stocked here and nothing in the file: nothing is created (only when the user asked for « in stock only »).
    if v_new_private and v_stock = 0 and v_sync.only_in_stock then
      insert into private.bgte_sync_seen (sync_id, bgte_key) values (p_sync_id, v_key) on conflict do nothing;
      v_skipped := v_skipped + 1;
      continue;
    end if;

    if v_new_private and not v_dry then
      v_med := private.bgte_private_product(v_sync.pharmacy_id, v_key, v_name, v_barcode);
      if exists (select 1 from private.bgte_sync_seen s where s.sync_id = p_sync_id and s.medicine_id = v_med and s.bgte_key <> v_key) then
        v_med := private.bgte_private_product(v_sync.pharmacy_id, v_key, v_name, v_barcode, true);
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
      v_write := v_write || jsonb_build_array(jsonb_build_object(
        'key', v_key, 'medicine_id', v_med, 'kind', v_kind, 'stock', v_stock, 'price', v_target, 'cost', v_cost,
        'prev_quantity', v_inv.quantity, 'prev_price', v_inv.sale_price, 'prev_cost', v_old_cost,
        'label', left(nullif(trim(v_row ->> 'label'), ''), 200),
        'barcodes', v_codes, 'batches', v_batches));
    end if;

    if v_kind in ('new', 'changed') then
      v_detail := v_detail || jsonb_build_array(jsonb_build_object(
        'key', v_key, 'medicine_id', v_med, 'kind', v_kind, 'prev_quantity', v_inv.quantity, 'new_quantity', v_stock,
        'prev_price', v_inv.sale_price, 'new_price', v_target));
    end if;
  end loop;

  if jsonb_array_length(v_write) > 0 then
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price)
    select v_sync.pharmacy_id, w.medicine_id, w.stock, w.price
    from jsonb_to_recordset(v_write) as w(medicine_id uuid, kind text, stock integer, price numeric)
    where w.kind in ('new', 'changed')
    on conflict (pharmacy_id, medicine_id) do update set quantity = excluded.quantity, sale_price = excluded.sale_price;

    insert into private.inventory_costs (pharmacy_id, medicine_id, unit_cost)
    select v_sync.pharmacy_id, w.medicine_id, w.cost
    from jsonb_to_recordset(v_write) as w(medicine_id uuid, kind text, cost numeric)
    where w.kind in ('new', 'changed') and w.cost is not null
    on conflict (pharmacy_id, medicine_id) do update set unit_cost = excluded.unit_cost, updated_at = now();

    insert into private.bgte_sync_items (sync_id, medicine_id, kind, prev_quantity, new_quantity, prev_price, new_price, prev_cost, new_cost)
    select p_sync_id, w.medicine_id, w.kind, w.prev_quantity, w.stock, w.prev_price, w.price, w.prev_cost, coalesce(w.cost, w.prev_cost)
    from jsonb_to_recordset(v_write) as w(medicine_id uuid, kind text, stock integer, price numeric, cost numeric,
                                          prev_quantity integer, prev_price numeric, prev_cost numeric)
    where w.kind in ('new', 'changed');

    -- Every barcode of an item is known when it is scanned in this pharmacy.
    insert into public.pharmacy_barcodes (pharmacy_id, barcode, medicine_id)
    select distinct on (c.code) v_sync.pharmacy_id, c.code, w.medicine_id
    from jsonb_to_recordset(v_write) as w(medicine_id uuid, kind text, barcodes jsonb)
    cross join lateral (select private.normalize_barcode(t.x) as code from jsonb_array_elements_text(w.barcodes) as t(x)) c
    where w.kind <> 'skipped' and c.code is not null
    order by c.code, w.medicine_id
    on conflict (pharmacy_id, barcode) do nothing;

    -- Expiry dates of the file: the file says which boxes have which date (it replaces the dated batches of these items).
    delete from private.stock_batches b
    using jsonb_to_recordset(v_write) as w(medicine_id uuid, kind text, batches jsonb)
    where b.pharmacy_id = v_sync.pharmacy_id and b.medicine_id = w.medicine_id and w.kind <> 'skipped'
      and jsonb_array_length(w.batches) > 0;
    insert into private.stock_batches (pharmacy_id, medicine_id, quantity, expires_on, unit_cost)
    select v_sync.pharmacy_id, w.medicine_id, sum(d.quantity)::integer, d.expires_on, max(w.cost)
    from jsonb_to_recordset(v_write) as w(medicine_id uuid, kind text, cost numeric, batches jsonb)
    cross join lateral jsonb_to_recordset(w.batches) as d(expires_on date, quantity integer)
    where w.kind <> 'skipped'
    group by w.medicine_id, d.expires_on;
    -- Availability counts expired boxes out: computed again once the batches are there.
    update public.inventory i set quantity = i.quantity
    from jsonb_to_recordset(v_write) as w(medicine_id uuid, kind text, batches jsonb)
    where i.pharmacy_id = v_sync.pharmacy_id and i.medicine_id = w.medicine_id and w.kind <> 'skipped'
      and jsonb_array_length(w.batches) > 0;

    insert into private.bgte_links (pharmacy_id, bgte_key, medicine_id, label, last_sync_id)
    select distinct on (w.key) v_sync.pharmacy_id, w.key, w.medicine_id, w.label, p_sync_id
    from jsonb_to_recordset(v_write) as w(key text, medicine_id uuid, label text)
    order by w.key
    on conflict (pharmacy_id, bgte_key) do update
      set medicine_id = excluded.medicine_id, label = excluded.label, last_sync_id = p_sync_id, updated_at = now();
  end if;

  update private.bgte_syncs
  set created_n = created_n + v_created, changed_n = changed_n + v_changed, unchanged_n = unchanged_n + v_unchanged,
      skipped_n = skipped_n + v_skipped, ignored_n = ignored_n + v_ignored, duplicate_n = duplicate_n + v_duplicate,
      off_rule_n = off_rule_n + v_off, linked_n = linked_n + v_linked, private_n = private_n + v_private
  where id = p_sync_id;

  v_result := jsonb_build_object('created', v_created, 'changed', v_changed, 'unchanged', v_unchanged, 'skipped', v_skipped,
    'ignored', v_ignored, 'duplicate', v_duplicate, 'off_rule', v_off, 'above_rule', v_above, 'rule_priced', v_ruled,
    'linked', v_linked, 'private', v_private, 'changes', v_detail);
  if p_chunk is not null then
    insert into private.import_chunks (sync_id, chunk, result) values (p_sync_id, p_chunk, v_result - 'changes' || '{"changes": []}');
  end if;
  return v_result;
end;
$$;

create function public.bgte_sync_chunk(p_sync_id uuid, p_rows jsonb, p_chunk integer default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.bgte_sync_chunk(p_sync_id, p_rows, p_chunk); end; $$;

-- 046's end of an upload + p_zero_missing: a file that is only part of the stock (an Excel list) must not empty the rest.
drop function public.bgte_finish_sync(uuid, boolean);
drop function private.bgte_finish_sync(uuid, boolean);
create function private.bgte_finish_sync(p_sync_id uuid, p_confirm_many boolean default false, p_zero_missing boolean default true)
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

  if coalesce(p_zero_missing, true) then
    if v_missing > 20 and v_missing * 2 > v_linked and not coalesce(p_confirm_many, false) then
      raise exception 'too_many_missing';
    end if;
    for v_row in select * from private.bgte_missing_items(p_sync_id) loop
      update public.inventory set quantity = 0 where pharmacy_id = v_sync.pharmacy_id and medicine_id = v_row.medicine_id;
      insert into private.bgte_sync_items (sync_id, medicine_id, kind, prev_quantity, new_quantity)
      values (p_sync_id, v_row.medicine_id, 'zeroed', v_row.quantity, 0);
    end loop;
  else
    v_missing := 0;
  end if;
  update private.bgte_syncs
  set status = 'done', finished_at = clock_timestamp(), zeroed_n = v_missing
  where id = p_sync_id;
  return jsonb_build_object('zeroed', v_missing, 'created', v_sync.created_n, 'changed', v_sync.changed_n,
    'unchanged', v_sync.unchanged_n, 'skipped', v_sync.skipped_n, 'linked', v_sync.linked_n, 'private', v_sync.private_n);
end;
$$;
create function public.bgte_finish_sync(p_sync_id uuid, p_confirm_many boolean default false, p_zero_missing boolean default true)
returns jsonb
language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.bgte_finish_sync(p_sync_id, p_confirm_many, p_zero_missing); end; $$;

revoke all on function private.import_key(text), private.bgte_match(uuid, jsonb), private.bgte_private_product(uuid, text, text, text, boolean),
  private.bgte_sync_chunk(uuid, jsonb, integer), private.bgte_finish_sync(uuid, boolean, boolean) from public, anon, authenticated;
revoke all on function public.bgte_sync_chunk(uuid, jsonb, integer), public.bgte_finish_sync(uuid, boolean, boolean) from public, anon;
grant execute on function public.bgte_sync_chunk(uuid, jsonb, integer), public.bgte_finish_sync(uuid, boolean, boolean) to authenticated;

-- -----------------------------------------------------------------------------
-- 2. Expiry dates are optional
-- -----------------------------------------------------------------------------
-- No date = undated boxes. A date that is given is still checked.
create or replace function private.check_new_expiry(p_expires_on date, p_batch_no text)
returns void
language plpgsql set search_path = ''
as $$
begin
  if p_expires_on is null then
    return;
  end if;
  if p_expires_on < private.today_nkc() then
    raise exception 'expiry_in_past';
  end if;
  if p_expires_on > private.today_nkc() + interval '20 years' then
    raise exception 'invalid_expiry';
  end if;
  if p_batch_no is not null and char_length(btrim(p_batch_no)) > 40 then
    raise exception 'invalid_batch_no';
  end if;
end;
$$;

-- 036's function: without a date no batch is written; the purchase price is then the item's (inventory_costs).
create or replace function private.receive_batch(
  p_pharmacy_id uuid, p_medicine_id uuid, p_quantity integer, p_expires_on date, p_batch_no text, p_sale_price numeric,
  p_unit_cost numeric default null
)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_batch text := nullif(btrim(coalesce(p_batch_no, '')), '');
  v_total integer;
begin
  insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price)
  values (p_pharmacy_id, p_medicine_id, 0, coalesce(p_sale_price, private.official_sale_price(p_medicine_id)))
  on conflict (pharmacy_id, medicine_id) do nothing;
  select quantity into v_total from public.inventory
  where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id for update;
  v_total := v_total + p_quantity;
  if v_total > 100000 then
    raise exception 'invalid_quantity';
  end if;
  if p_expires_on is not null then
    insert into private.stock_batches as b (pharmacy_id, medicine_id, quantity, expires_on, batch_no, unit_cost)
    values (p_pharmacy_id, p_medicine_id, p_quantity, p_expires_on, v_batch, p_unit_cost)
    on conflict (pharmacy_id, medicine_id, expires_on, (coalesce(batch_no, '')))
    do update set quantity = b.quantity + excluded.quantity,
      unit_cost = private.merge_cost(b.quantity, b.unit_cost, excluded.quantity, excluded.unit_cost);
  elsif p_unit_cost is not null then
    insert into private.inventory_costs (pharmacy_id, medicine_id, unit_cost) values (p_pharmacy_id, p_medicine_id, p_unit_cost)
    on conflict (pharmacy_id, medicine_id) do update set unit_cost = excluded.unit_cost, updated_at = now();
  end if;
  update public.inventory set quantity = v_total, sale_price = coalesce(p_sale_price, sale_price)
  where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id;
  return v_total;
end;
$$;

-- add_medicine (036, patched since): the purchase price of boxes without a date is kept too.
do $$
declare
  v_def text := pg_get_functiondef('private.add_medicine(uuid,text,text,text,text,integer,numeric,date,text,numeric)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, 'if v_barcode is not null then', $patch$if p_unit_cost is not null and p_expires_on is null then
    insert into private.inventory_costs (pharmacy_id, medicine_id, unit_cost) values (p_pharmacy_id, v_id, p_unit_cost)
    on conflict (pharmacy_id, medicine_id) do update set unit_cost = excluded.unit_cost, updated_at = now();
  end if;
  if v_barcode is not null then$patch$);
  if v_new = v_def then
    raise exception 'patch 049: add_medicine not changed';
  end if;
  execute v_new;
end;
$$;

-- Boxes already in stock without a date get one (the quantity does not change).
create function public.date_stock_boxes(p_pharmacy_id uuid, p_medicine_id uuid, p_quantity integer, p_expires_on date, p_batch_no text default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_total integer;
  v_dated integer;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  -- A date already past is accepted here: the box is on the shelf, it must be recorded as expired.
  if p_expires_on is null or p_expires_on < date '2000-01-01' or p_expires_on > private.today_nkc() + interval '20 years' then
    raise exception 'invalid_expiry';
  end if;
  if p_batch_no is not null and char_length(btrim(p_batch_no)) > 40 then
    raise exception 'invalid_batch_no';
  end if;
  select quantity into v_total from public.inventory where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id for update;
  if not found then
    raise exception 'medicine_not_found';
  end if;
  select coalesce(sum(quantity), 0) into v_dated from private.stock_batches where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id;
  if p_quantity is null or p_quantity < 1 or p_quantity > v_total - v_dated then
    raise exception 'invalid_quantity';
  end if;
  insert into private.stock_batches as b (pharmacy_id, medicine_id, quantity, expires_on, batch_no, unit_cost)
  values (p_pharmacy_id, p_medicine_id, p_quantity, p_expires_on, nullif(btrim(coalesce(p_batch_no, '')), ''),
          (select c.unit_cost from private.inventory_costs c where c.pharmacy_id = p_pharmacy_id and c.medicine_id = p_medicine_id))
  on conflict (pharmacy_id, medicine_id, expires_on, (coalesce(batch_no, '')))
  do update set quantity = b.quantity + excluded.quantity;
  update public.inventory set quantity = quantity where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id;
  return jsonb_build_object('quantity', v_total);
end;
$$;
revoke all on function public.date_stock_boxes(uuid, uuid, integer, date, text) from public, anon;
grant execute on function public.date_stock_boxes(uuid, uuid, integer, date, text) to authenticated;

-- The sales log: the earliest expiry date of the boxes that were sold.
alter table private.sales add column expires_on date;

create function private.sales_fill_expiry()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  if new.expires_on is null then
    new.expires_on := nullif(current_setting('dawai.sale_expiry', true), '')::date;
  end if;
  return new;
end;
$$;
revoke all on function private.sales_fill_expiry() from public, anon, authenticated;
create trigger sales_fill_expiry before insert on private.sales for each row execute function private.sales_fill_expiry();

do $$
declare
  v_def text := pg_get_functiondef('private.take_stock(uuid,uuid,integer)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, 'for v_row in
    select b.id, b.quantity, b.unit_cost from private.stock_batches b', $patch$perform set_config('dawai.sale_expiry', coalesce((
    select min(b.expires_on)::text from private.stock_batches b
    where b.pharmacy_id = p_pharmacy_id and b.medicine_id = p_medicine_id and b.expires_on >= private.today_nkc()), ''), true);

  for v_row in
    select b.id, b.quantity, b.unit_cost from private.stock_batches b$patch$);
  if v_new = v_def then
    raise exception 'patch 049: take_stock not changed';
  end if;
  execute v_new;
end;
$$;

-- Expiry dates of lines of the sales log (a worker: only his own sales).
create function public.sale_expiries(p_pharmacy_id uuid, p_sale_ids uuid[])
returns table (sale_id uuid, expires_on date)
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_member(p_pharmacy_id);
  if p_sale_ids is null or cardinality(p_sale_ids) > 500 then
    raise exception 'invalid_limit';
  end if;
  return query
    select s.id, s.expires_on from private.sales s
    where s.pharmacy_id = p_pharmacy_id and s.id = any (p_sale_ids) and s.expires_on is not null
      and (private.can_see_profit(p_pharmacy_id) or s.sold_by = (select auth.uid()));
end;
$$;
revoke all on function public.sale_expiries(uuid, uuid[]) from public, anon;
grant execute on function public.sale_expiries(uuid, uuid[]) to authenticated;

-- -----------------------------------------------------------------------------
-- 3. Registry: « approve all », « empty »
-- -----------------------------------------------------------------------------
-- Accepts every line that waited for a decision (without a price too), applies the edition. Several lines for the same
-- name, form and manufacturer: one is kept (the first one with a price), the others are left out.
create function public.approve_all_registry(p_release_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_counts jsonb;
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  perform 1 from public.registry_releases where id = p_release_id for update;
  if not found then
    raise exception 'release_not_found';
  end if;
  perform private.match_registry(p_release_id);
  with ranked as (
    select l.n, row_number() over (partition by l.same_key order by (l.public_price is null), l.n) as rank,
           exists (select 1 from private.registry_lines a
                   where a.release_id = l.release_id and a.same_key = l.same_key and (a.applied or a.decision = 'accept')) as taken
    from private.registry_lines l
    where l.release_id = p_release_id and not l.applied and l.status = 'review'
  )
  update private.registry_lines l set decision = case when r.rank = 1 and not r.taken then 'accept' else 'skip' end
  from ranked r
  where l.release_id = p_release_id and l.n = r.n;
  update public.registry_releases set previewed_at = coalesce(previewed_at, now()) where id = p_release_id;
  v_counts := public.apply_registry_release(p_release_id);
  -- A pharmacy product the edition recognised is a registry medicine again.
  delete from private.private_products pp using public.medicines m where m.id = pp.medicine_id and m.verified;
  return v_counts;
end;
$$;
revoke all on function public.approve_all_registry(uuid) from public, anon;
grant execute on function public.approve_all_registry(uuid) to authenticated;

-- Removes the registry. A registry medicine that any pharmacy has (stock, sales, reservations) is NOT deleted: it becomes a
-- pharmacy product with the same id, so quantities, prices, batches and history are untouched; its barcodes are written for
-- each pharmacy that stocks it. The others are deleted. p_keep_release: the draft that will replace the registry.
create function public.clear_registry(p_confirm text, p_keep_release uuid default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_used uuid[];
  v_codes jsonb;
  v_deleted integer;
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  if p_confirm is distinct from 'DELETE' then
    raise exception 'confirmation_required';
  end if;
  perform pg_advisory_xact_lock(hashtext('apply_registry_release'));

  select coalesce(array_agg(m.id), '{}') into v_used
  from public.medicines m
  where m.registry_status is not null
    and (exists (select 1 from public.inventory i where i.medicine_id = m.id)
      or exists (select 1 from private.sales s where s.medicine_id = m.id)
      or exists (select 1 from private.sales_daily d where d.medicine_id = m.id)
      or exists (select 1 from public.reservations r where r.medicine_id = m.id));

  -- The codes are read before anything changes (a pharmacy product cannot carry medicines.barcode).
  select coalesce(jsonb_agg(distinct jsonb_build_object('medicine_id', c.medicine_id, 'code', c.code)), '[]') into v_codes
  from (select b.medicine_id, b.code from private.barcode_codes b where b.medicine_id = any (v_used)
        union
        select m.id, private.normalize_barcode(m.barcode) from public.medicines m where m.id = any (v_used)) c
  where c.code is not null;

  insert into private.private_products (medicine_id, pharmacy_id, code, name_key, state)
  select m.id,
         coalesce(m.proposed_by, (select i.pharmacy_id from public.inventory i where i.medicine_id = m.id order by i.pharmacy_id limit 1)),
         case when private.normalize_barcode(m.barcode) ~ '^[0-9A-Z-]{4,64}$' then private.normalize_barcode(m.barcode) end,
         coalesce(private.med_key(concat_ws(' ', m.name, m.form)), lower(m.name)), 'pending'
  from public.medicines m
  where m.id = any (v_used)
  on conflict (medicine_id) do nothing;

  update public.medicines m
  set verified = false, registry_status = null, last_release_id = null, official_price = null, registry_key = null, monopoly = null,
      barcode = null,
      proposed_by = coalesce(m.proposed_by, (select i.pharmacy_id from public.inventory i where i.medicine_id = m.id order by i.pharmacy_id limit 1))
  where m.id = any (v_used);

  -- Each stocking pharmacy keeps the codes as its own (the shared « official » entries go with the registry).
  delete from private.barcode_codes b where b.medicine_id = any (v_used) and b.status = 'official';
  insert into public.pharmacy_barcodes (pharmacy_id, barcode, medicine_id)
  select distinct on (i.pharmacy_id, c.code) i.pharmacy_id, c.code, i.medicine_id
  from jsonb_to_recordset(v_codes) as c(medicine_id uuid, code text)
  join public.inventory i on i.medicine_id = c.medicine_id
  order by i.pharmacy_id, c.code, i.medicine_id
  on conflict (pharmacy_id, barcode) do update set medicine_id = excluded.medicine_id;

  delete from public.medicines m where m.registry_status is not null;
  get diagnostics v_deleted = row_count;
  delete from public.registry_releases r where r.id is distinct from p_keep_release;
  update public.registry_releases set previewed_at = null where id = p_keep_release;

  perform private.log_admin('registry_cleared', null, 'registry',
    jsonb_build_object('kept_as_pharmacy_products', cardinality(v_used), 'deleted', v_deleted, 'replaced_by', p_keep_release));
  return jsonb_build_object('converted', cardinality(v_used), 'deleted', v_deleted);
end;
$$;
revoke all on function public.clear_registry(text, uuid) from public, anon;
grant execute on function public.clear_registry(text, uuid) to authenticated;

-- -----------------------------------------------------------------------------
-- 4. Account deletion by its owner (a pharmacist, a viewer, a citizen's anonymous session)
-- -----------------------------------------------------------------------------
-- The primary owner of a pharmacy first transfers or deletes it. Sales stay in the pharmacy's log without a name
-- (shown as « deleted account »). Memberships, links, face data, push tokens and the citizen's reservations go with the
-- account (foreign keys).
create function public.delete_my_account(p_confirm text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  if coalesce(btrim(p_confirm), '') not in ('حذف', 'SUPPRIMER', 'DELETE') then
    raise exception 'confirmation_required';
  end if;
  if exists (select 1 from public.pharmacies where owner_id = v_uid) then
    raise exception 'owner_must_transfer';
  end if;
  if exists (select 1 from private.admins where user_id = v_uid) then
    raise exception 'admin_account_protected';
  end if;
  -- Names copied into journals, and invitations sent to this phone number.
  update private.member_departures set name = null where user_id = v_uid;
  update private.member_departures set by_name = null where by_id = v_uid;
  update private.viewer_link_log set viewer_name = null where viewer_id = v_uid;
  delete from private.phone_invites i using public.profiles p where p.id = v_uid and p.phone is not null and i.phone = p.phone;
  delete from auth.users where id = v_uid;
end;
$$;
revoke all on function public.delete_my_account(text) from public, anon;
grant execute on function public.delete_my_account(text) to authenticated;

-- The purchase price of each stock item, shown in the stock list (owner, co-owner, viewer; empty for a worker).
create function public.stock_costs(p_pharmacy_id uuid)
returns table (medicine_id uuid, unit_cost numeric)
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  return query
    select c.medicine_id, c.unit_cost from private.inventory_costs c
    where c.pharmacy_id = p_pharmacy_id and private.can_see_profit(p_pharmacy_id)
    order by c.medicine_id;
end;
$$;
revoke all on function public.stock_costs(uuid) from public, anon;
grant execute on function public.stock_costs(uuid) to authenticated;

notify pgrst, 'reload schema';
