-- =============================================================================
-- Dawaï — 051_import_names (a real GTI export: 380 items named by digits only, 2026-12-26)
--   1. An item without a name (« صنف بلا اسم — code ») is a pharmacy product of state « unnamed »: the pharmacy keeps,
--      counts and sells it, citizens never see it (hidden) until someone of the pharmacy names it.
--   2. A new upload of the same file corrects what an earlier one imported: swapped name / code, names found by barcode,
--      nameless items labelled. Never a second copy. A name typed by the pharmacist is never overwritten.
--   3. stock_unnamed (which items) and name_item (owner / co-owner).
-- The importer itself (046 / 049) is unchanged: its two public functions get the corrections around it.
-- Run once, as a whole, after 050. Then supabase/tests/051_import_names_test.sql.
-- =============================================================================

alter table private.private_products drop constraint private_products_state_check;
alter table private.private_products add constraint private_products_state_check
  check (state in ('pending', 'preparation', 'excluded', 'unnamed'));

-- The label the importer gives to an item without a name (same words in web/src/pro/bgte/parse.ts).
create function private.is_unnamed_label(p_name text)
returns boolean
language sql immutable set search_path = ''
as $$ select coalesce(p_name, '') like 'صنف بلا اسم — %' $$;

-- 049's function; a nameless item is never shared between two pharmacies (their codes mean different things).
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
  v_unnamed boolean;
  v_try integer := 0;
begin
  if char_length(v_base) < 2 then
    v_base := left('Produit ' || coalesce(nullif(trim(p_key), ''), '?'), 200);
  end if;
  v_unnamed := private.is_unnamed_label(v_base);
  v_name := v_base;
  v_nkey := coalesce(private.med_key(v_base), lower(regexp_replace(v_base, '\s+', ' ', 'g')));

  select pp.medicine_id, pp.state into v_prev from private.private_products pp
  where not v_unnamed and pp.state in ('preparation', 'excluded')
    and ((v_code is not null and pp.code = v_code) or (v_code is null and pp.code is null and pp.name_key = v_nkey))
  order by (pp.state = 'preparation') desc, pp.decided_at desc nulls last, pp.medicine_id limit 1;
  if found then
    if v_prev.state = 'preparation' and not p_distinct then
      return v_prev.medicine_id;
    end if;
    v_state := case when v_prev.state = 'excluded' then 'excluded' else 'pending' end;
  end if;
  if v_unnamed then
    v_state := 'unnamed';
  end if;

  loop
    select m.id into v_same from public.medicines m
    where lower(m.name) = lower(v_name) and lower(coalesce(m.form, '')) = '' and m.holder_key = private.holder_key(null);
    exit when not found;
    if not p_distinct and v_try = 0 and exists (select 1 from private.private_products x
         where x.medicine_id = v_same and (not v_unnamed or x.pharmacy_id = p_pharmacy_id)) then
      return v_same;   -- the same product of another pharmacy: one row (stock is per pharmacy)
    end if;
    v_try := v_try + 1;
    if v_try > 4 then
      raise exception 'private_product_name_clash';
    end if;
    v_name := left(v_base, 180) || ' · ' || case when v_try = 1 then left(regexp_replace(coalesce(p_key, ''), '^n:', ''), 12) else substr(md5(random()::text), 1, 6) end;
  end loop;

  insert into public.medicines (name, verified, proposed_by, hidden_at, hidden_by)
  values (v_name, false, p_pharmacy_id, case when v_state in ('excluded', 'unnamed') then now() end, null)
  returning id into v_id;
  insert into private.private_products (medicine_id, pharmacy_id, code, bgte_key, name_key, state, decided_at)
  values (v_id, p_pharmacy_id, v_code, left(p_key, 200), v_nkey, v_state, case when v_state in ('preparation', 'excluded') then now() end);
  return v_id;
end;
$$;

-- A pharmacy product that only this pharmacy holds: what an import or the pharmacy itself may rename or merge.
create function private.is_own_product(p_pharmacy_id uuid, p_medicine_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from private.private_products pp where pp.medicine_id = p_medicine_id)
    and exists (select 1 from public.inventory i where i.pharmacy_id = p_pharmacy_id and i.medicine_id = p_medicine_id)
    and not exists (select 1 from public.inventory i where i.pharmacy_id <> p_pharmacy_id and i.medicine_id = p_medicine_id)
$$;

-- No name yet: digits as an import left them, or the « unnamed » label.
create function private.is_nameless_product(p_medicine_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from private.private_products pp join public.medicines m on m.id = pp.medicine_id
                 where pp.medicine_id = p_medicine_id and (pp.state = 'unnamed' or (pp.state = 'pending' and m.name !~ '[[:alpha:]]')))
$$;

-- Renames a pharmacy product; « unnamed » hides it from citizens, a name shows it. Another medicine with the same name
-- keeps its row: this one gets a short suffix.
create function private.rename_product(p_medicine_id uuid, p_name text)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_base text := left(trim(regexp_replace(p_name, '\s+', ' ', 'g')), 200);
  v_name text := v_base;
  v_unnamed boolean := private.is_unnamed_label(v_base);
  v_try integer := 0;
begin
  loop
    begin
      update public.medicines set name = v_name, hidden_at = case when v_unnamed then coalesce(hidden_at, now()) end, hidden_by = null
      where id = p_medicine_id;
      exit;
    exception when unique_violation then
      v_try := v_try + 1;
      if v_try > 4 then
        raise exception 'private_product_name_clash';
      end if;
      v_name := left(v_base, 180) || ' · ' || substr(md5(random()::text), 1, 4);
    end;
  end loop;
  update private.private_products
  set state = case when v_unnamed then 'unnamed' else 'pending' end,
      name_key = coalesce(private.med_key(v_name), lower(v_name))
  where medicine_id = p_medicine_id;
  return v_name;
end;
$$;

-- The medicines an earlier import tied to the keys of these rows (read before the chunk moves the links).
create function private.import_old_items(p_sync_id uuid, p_rows jsonb)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(distinct jsonb_build_object('key', k.key, 'old', l.medicine_id, 'old_key', k.old_key)), '[]')
  from private.bgte_syncs y
  cross join jsonb_array_elements(case when jsonb_typeof(p_rows) = 'array' then p_rows else '[]' end) as r
  cross join lateral (
    select left(trim(coalesce(r.value ->> 'key', '')), 200) as key, left(o.v, 200) as old_key
    from (select r.value ->> 'key' as v
          union all
          select t.x from jsonb_array_elements_text(case when jsonb_typeof(r.value -> 'old_keys') = 'array' then r.value -> 'old_keys' else '[]' end) as t(x)) o
  ) k
  join private.bgte_links l on l.pharmacy_id = y.pharmacy_id and l.bgte_key = k.old_key and l.medicine_id is not null
  where y.id = p_sync_id
$$;

-- After a chunk of a real upload: the nameless copies an earlier import made are merged into the item of the row (stock,
-- price and dates stay what the file says), and an item still nameless takes the name of the row.
create function private.import_fix_names(p_sync_id uuid, p_rows jsonb, p_old jsonb)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_sync private.bgte_syncs;
  v_row jsonb;
  v_old record;
  v_key text;
  v_name text;
  v_med uuid;
  v_inv public.inventory;
begin
  select * into v_sync from private.bgte_syncs where id = p_sync_id;
  if not found or v_sync.status = 'preview' then
    return;
  end if;
  for v_row in select e.value from jsonb_array_elements(p_rows) as e loop
    v_key := left(trim(coalesce(v_row ->> 'key', '')), 200);
    select s.medicine_id into v_med from private.bgte_sync_seen s where s.sync_id = p_sync_id and s.bgte_key = v_key;
    continue when v_med is null;

    for v_old in
      select (o.value ->> 'old')::uuid as id, o.value ->> 'old_key' as old_key
      from jsonb_array_elements(p_old) as o where o.value ->> 'key' = v_key
    loop
      if v_old.id <> v_med and private.is_own_product(v_sync.pharmacy_id, v_old.id) and private.is_nameless_product(v_old.id)
         and not exists (select 1 from private.bgte_sync_seen s where s.sync_id = p_sync_id and s.medicine_id = v_old.id) then
        select * into v_inv from public.inventory where pharmacy_id = v_sync.pharmacy_id and medicine_id = v_med;
        continue when not found;
        perform private.merge_medicine_core(v_old.id, v_med);
        update public.inventory set quantity = v_inv.quantity, sale_price = v_inv.sale_price
        where pharmacy_id = v_sync.pharmacy_id and medicine_id = v_med;
      end if;
      if v_old.old_key <> v_key then
        delete from private.bgte_links where pharmacy_id = v_sync.pharmacy_id and bgte_key = v_old.old_key and medicine_id = v_med;
      end if;
    end loop;

    v_name := nullif(trim(coalesce(v_row ->> 'label', v_row ->> 'name', '')), '');
    continue when v_name is null or v_name !~ '[[:alpha:]]';
    if private.is_own_product(v_sync.pharmacy_id, v_med) and private.is_nameless_product(v_med)
       and not exists (select 1 from public.medicines m where m.id = v_med
                       and (m.name = v_name or (private.is_unnamed_label(v_name) and private.is_unnamed_label(m.name)))) then
      perform private.rename_product(v_med, v_name);
    end if;
  end loop;
end;
$$;

create or replace function public.bgte_sync_chunk(p_sync_id uuid, p_rows jsonb, p_chunk integer default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_old jsonb;
  v_result jsonb;
begin
  perform private.assert_not_anonymous();
  v_old := private.import_old_items(p_sync_id, p_rows);
  v_result := private.bgte_sync_chunk(p_sync_id, p_rows, p_chunk);   -- checks the caller
  perform private.import_fix_names(p_sync_id, p_rows, v_old);
  return v_result;
end;
$$;

-- 049's matching, plus: a swapped line finds the item its digits made before; an item still nameless is looked up by its
-- barcode (dictionary, BDPM, registry) again.
create or replace function public.bgte_match(p_pharmacy_id uuid, p_rows jsonb)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_out jsonb;
  v_result jsonb := '[]';
  v_item jsonb;
  v_row jsonb;
  v_rows jsonb;
  v_link private.bgte_links;
  v_med uuid;
  v_code text;
begin
  perform private.assert_not_anonymous();
  v_out := private.bgte_match(p_pharmacy_id, p_rows);   -- checks the caller and the rows
  select coalesce(jsonb_object_agg(r.value ->> 'i', r.value), '{}') into v_rows
  from jsonb_array_elements(p_rows) as r where r.value ->> 'i' is not null;

  for v_item in select e.value from jsonb_array_elements(v_out) as e loop
    v_row := v_rows -> (v_item ->> 'i');
    -- Swapped line: the item its digits made, unless the barcode names a registry medicine (the copy is then merged into it).
    if v_item ->> 'status' not in ('linked', 'ignored') and jsonb_typeof(v_row -> 'old_keys') = 'array'
       and not (v_item ->> 'status' in ('barcode', 'cip')
                and exists (select 1 from public.medicines m where m.id = (v_item ->> 'medicine_id')::uuid and m.verified)) then
      select l.* into v_link from jsonb_array_elements_text(v_row -> 'old_keys') with ordinality as t(x, o)
      join private.bgte_links l on l.pharmacy_id = p_pharmacy_id and l.bgte_key = left(t.x, 200)
      order by t.o limit 1;
      if found and v_link.medicine_id is null then
        v_item := v_item || '{"status": "ignored", "medicine_id": null}';
      elsif found then
        v_item := v_item || jsonb_build_object('status', 'linked', 'medicine_id', v_link.medicine_id);
      end if;
    end if;
    -- Linked to an item that still has no name: the barcode may know it now.
    if v_item ->> 'status' = 'linked' and coalesce((v_row ->> 'needs_name')::boolean, false)
       and private.is_nameless_product((v_item ->> 'medicine_id')::uuid) then
      for v_code in
        select c from (
          select private.normalize_barcode(v_row ->> 'barcode') as c, 1 as o
          union all
          select private.normalize_barcode(x), 2 from jsonb_array_elements_text(coalesce(v_row -> 'cip13', '[]')) as t(x)
        ) q where c is not null order by o
      loop
        v_med := private.barcode_medicine(p_pharmacy_id, v_code);
        if v_med is not null and v_med <> (v_item ->> 'medicine_id')::uuid
           and exists (select 1 from public.medicines where id = v_med and hidden_at is null and name ~ '[[:alpha:]]') then
          v_item := v_item || jsonb_build_object('status', 'barcode', 'medicine_id', v_med);
          exit;
        end if;
      end loop;
    end if;
    v_result := v_result || jsonb_build_array(v_item);
  end loop;
  return v_result;
end;
$$;

-- The items of the pharmacy that wait for a name (the stock filter « بلا اسم »).
create function public.stock_unnamed(p_pharmacy_id uuid)
returns uuid[]
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if not private.is_team_member(p_pharmacy_id) then   -- the team (a viewer account reads levels, not the stock work)
    raise exception 'not_member';
  end if;
  return coalesce((select array_agg(pp.medicine_id) from private.private_products pp
                   join public.inventory i on i.medicine_id = pp.medicine_id and i.pharmacy_id = p_pharmacy_id
                   where pp.state = 'unnamed'), '{}');
end;
$$;

-- Owner / co-owner: names an unnamed item. Citizens see it from then on.
create function public.name_item(p_pharmacy_id uuid, p_medicine_id uuid, p_name text)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_name text := trim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if char_length(v_name) not between 2 and 200 or v_name !~ '[[:alpha:]]' or private.is_unnamed_label(v_name) then
    raise exception 'invalid_name';
  end if;
  if not private.is_own_product(p_pharmacy_id, p_medicine_id)
     or not exists (select 1 from private.private_products where medicine_id = p_medicine_id and state = 'unnamed') then
    raise exception 'item_not_found';
  end if;
  v_name := private.rename_product(p_medicine_id, v_name);
  update private.bgte_links set label = v_name where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id;
  return v_name;
end;
$$;

revoke all on function private.is_unnamed_label(text), private.bgte_private_product(uuid, text, text, text, boolean),
  private.is_own_product(uuid, uuid), private.is_nameless_product(uuid), private.rename_product(uuid, text),
  private.import_old_items(uuid, jsonb), private.import_fix_names(uuid, jsonb, jsonb) from public, anon, authenticated;
revoke all on function public.stock_unnamed(uuid), public.name_item(uuid, uuid, text) from public, anon;
grant execute on function public.stock_unnamed(uuid), public.name_item(uuid, uuid, text) to authenticated;

notify pgrst, 'reload schema';
