-- Dawaï — 021: the manufacturer is part of the identity of a medicine.
-- Run in Supabase → SQL Editor, after 020. Then supabase/tests/021_manufacturer_key_test.sql and 020 (updated).
-- Many generics are registered under the name of the ingredient (ALBENDAZOLE, PARACETAMOL…) by several
-- laboratories: they are different products, each with its own official price.
--   1. Key of the registry: brand | ingredient | form | manufacturer (cleaned).
--   2. "To review" only when all of it is the same, manufacturer included, and the price, the ingredient or the
--      monopoly differs (DAZEL KIT of AJANTA twice).
--   3. The catalog may hold the same name and form from several manufacturers.
--   4. The manufacturer is returned to the screens: search, catalog of the pharmacist, stock import, registry pages.
-- Editions already uploaded are kept: opening one in /admin/registry compares it again. No decision is lost.

-- -----------------------------------------------------------------------------
-- 1. Cleaned manufacturer, and the new keys
-- -----------------------------------------------------------------------------

-- "SANDOZ / Autriche" = "SANDOZ/ Autriche"; "SANOFI-AVENTIS / France" = "SANOFI AVENTIS/ France". '' = unknown.
create function private.holder_key(p_holder text)
returns text
language sql immutable set search_path = ''
as $$
  select trim(regexp_replace(private.plain(p_holder), '[^a-z0-9]+', ' ', 'g'));
$$;

-- Unknown on one side, or the same up to a typing error ("OPELLA HELTHCARE"). Cleaned texts.
create function private.holders_fit(p_a text, p_b text)
returns boolean
language sql immutable set search_path = ''
as $$
  select coalesce(p_a, '') = '' or coalesce(p_b, '') = '' or p_a = p_b or extensions.similarity(p_a, p_b) >= 0.6;
$$;

-- The flag of the file, without "same name and form as line N": the server compares the lines itself.
create function private.registry_flag(p_to_check text)
returns text
language sql immutable set search_path = ''
as $$
  select nullif(trim(both ' ;' from regexp_replace(coalesce(p_to_check, ''), 'même nom[^;]* que la ligne [0-9, ]+', '', 'g')), '');
$$;

alter table public.medicines
  add column holder_key text not null generated always as (private.holder_key(holder)) stored;
-- Same name and form: one medicine per manufacturer (and one without manufacturer).
drop index public.medicines_name_form_idx;
create unique index medicines_name_form_idx on public.medicines (lower(name), lower(coalesce(form, '')), holder_key);

drop index private.registry_lines_key_idx;
alter table private.registry_lines drop column key;
alter table private.registry_lines
  add column key text not null generated always as
    (private.plain(name) || '|' || private.plain(dci) || '|' || private.plain(form) || '|' || private.holder_key(holder)) stored,
  add column same_key text not null generated always as
    (private.plain(name) || '|' || private.plain(form) || '|' || private.holder_key(holder)) stored;
create index registry_lines_key_idx on private.registry_lines (release_id, key);
create index registry_lines_same_key_idx on private.registry_lines (release_id, same_key);
create index registry_lines_name_form_idx on private.registry_lines (release_id, name_form);
-- Only if an edition was already applied: its medicines take the new key.
update public.medicines
set registry_key = private.plain(name) || '|' || private.plain(dci) || '|' || private.plain(form) || '|' || holder_key
where registry_key is not null;

-- Another reviewed medicine reads the same (name, form, strength) but comes from another manufacturer.
create function private.has_namesake(p_medicine public.medicines)
returns boolean
language sql stable set search_path = ''
as $$
  select exists (select 1 from public.medicines o
                 where o.match_key = p_medicine.match_key and o.verified and o.id <> p_medicine.id and o.holder_key <> p_medicine.holder_key);
$$;

revoke all on function private.holder_key(text), private.holders_fit(text, text), private.registry_flag(text),
  private.has_namesake(public.medicines) from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 2. Registry: comparison, lists, decisions, apply (020 with the new key)
-- -----------------------------------------------------------------------------
create or replace function private.match_registry(p_release_id uuid)
returns void
language plpgsql set search_path = ''
as $$
begin
  update private.registry_lines
  set status = case when decision = 'skip' then 'skipped' end, reason = null, medicine_id = null, previous_price = null
  where release_id = p_release_id and not applied;

  -- Same name, form AND manufacturer several times in the edition.
  with sets as (
    select same_key, count(distinct (private.plain(dci), public_price, private.plain(source))) as variants, min(n) as first_n
    from private.registry_lines
    where release_id = p_release_id and status is distinct from 'skipped'
    group by same_key having count(*) > 1
  )
  update private.registry_lines l
  set status = case when s.variants > 1 and l.decision is null then 'review' when s.variants = 1 and l.n > s.first_n then 'duplicate' end,
      reason = case when s.variants > 1 and l.decision is null then 'duplicate' end
  from sets s
  where l.release_id = p_release_id and not l.applied and l.status is distinct from 'skipped' and l.same_key = s.same_key;

  update private.registry_lines
  set status = 'review', reason = case when private.registry_flag(to_check) is not null then 'to_check' else 'no_price' end
  where release_id = p_release_id and not applied and status is null and decision is null
    and (private.registry_flag(to_check) is not null or public_price is null);

  -- a. what the supervisor decided
  update private.registry_lines l set medicine_id = o.medicine_id
  from private.registry_orphans o
  where o.release_id = p_release_id and o.decision = 'link' and l.release_id = p_release_id and l.n = o.line_n and not l.applied;

  -- b. same key as in an earlier edition
  update private.registry_lines l set medicine_id = m.id
  from public.medicines m
  where l.release_id = p_release_id and not l.applied and l.medicine_id is null and m.registry_key = l.key
    and not exists (select 1 from private.registry_lines x where x.release_id = p_release_id and x.medicine_id = m.id);

  -- c. same name, form and manufacturer: the ingredient was corrected
  update private.registry_lines l set medicine_id = f.id
  from (
    select distinct on (k.same_key) m.id, k.same_key
    from public.medicines m
    cross join lateral (select private.plain(m.name) || '|' || private.plain(m.form) || '|' || m.holder_key as same_key) k
    where m.holder_key <> ''
      and not exists (select 1 from private.registry_lines x where x.release_id = p_release_id and x.medicine_id = m.id)
    order by k.same_key, m.registry_status is not null desc, m.created_at, m.id
  ) f
  where l.release_id = p_release_id and not l.applied and l.medicine_id is null and l.same_key = f.same_key;

  -- c2. same name and form, manufacturer unknown on one side or spelled almost the same:
  --     only when a single product and a single medicine are possible. Otherwise the supervisor decides.
  with free as materialized (
    select m.id, m.holder_key, private.plain(m.name) || '|' || private.plain(m.form) as name_form
    from public.medicines m
    where not exists (select 1 from private.registry_lines x where x.release_id = p_release_id and x.medicine_id = m.id)
      and not exists (select 1 from private.registry_orphans o where o.release_id = p_release_id and o.medicine_id = m.id and o.decision = 'separate')
  ),
  pairs as (
    select x.*, count(*) over (partition by x.id) as products, count(*) over (partition by x.same_key) as medicines
    from (
      select f.id, l.same_key, bool_and(l.medicine_id is null) as open
      from free f
      join private.registry_lines l on l.release_id = p_release_id and l.name_form = f.name_form
       and private.holders_fit(f.holder_key, private.holder_key(l.holder))
      group by f.id, l.same_key
    ) x
  )
  update private.registry_lines l set medicine_id = p.id
  from pairs p
  where l.release_id = p_release_id and not l.applied and l.medicine_id is null and l.same_key = p.same_key
    and p.open and p.products = 1 and p.medicines = 1;

  -- d. clearly the same: name, form and strength equal once abbreviations are read, box not different,
  --    manufacturer not different, and only one possible line for the medicine, one possible medicine for the line
  with free as materialized (
    select m.id, m.match_key, m.holder_key, private.med_pack(m.name || ' ' || coalesce(m.form, '')) as pack
    from public.medicines m
    where m.match_brand is not null
      and not exists (select 1 from private.registry_lines x where x.release_id = p_release_id and x.medicine_id = m.id)
      and not exists (select 1 from private.registry_orphans o where o.release_id = p_release_id and o.medicine_id = m.id and o.decision = 'separate')
  ),
  pairs as (
    select f.id, l.n, l.medicine_id is null as open,
           count(*) over (partition by f.id) as lines, count(*) over (partition by l.n) as medicines
    from free f
    join private.registry_lines l on l.release_id = p_release_id and l.match_key = f.match_key and private.packs_fit(f.pack, l.pack)
     and private.holders_fit(f.holder_key, private.holder_key(l.holder))
    where l.status is distinct from 'duplicate' and l.status is distinct from 'skipped'
  )
  update private.registry_lines l set medicine_id = p.id
  from pairs p
  where l.release_id = p_release_id and l.n = p.n and p.open and p.lines = 1 and p.medicines = 1 and not l.applied;

  update private.registry_lines l
  set previous_price = m.official_price,
      status = case when m.registry_status is null then 'merged'
                    when l.decision is null and m.official_price > 0 and l.public_price not between m.official_price / 3 and m.official_price * 3 then 'review'
                    when m.registry_status = 'out' then 'returned'
                    when m.official_price is distinct from l.public_price then 'price_changed'
                    else 'unchanged' end
  from public.medicines m
  where l.release_id = p_release_id and not l.applied and l.status is null and m.id = l.medicine_id;
  update private.registry_lines set reason = 'price_jump'
  where release_id = p_release_id and not applied and status = 'review' and reason is null;
  update private.registry_lines l set previous_price = m.official_price
  from public.medicines m
  where l.release_id = p_release_id and not l.applied and l.status = 'review' and m.id = l.medicine_id;
  update private.registry_lines set status = 'new' where release_id = p_release_id and not applied and status is null;

  -- Catalog medicines without a line. "left" is only written before the edition is applied.
  delete from private.registry_orphans o
  where o.release_id = p_release_id and o.decision is null
    and (o.kind = 'unmatched' or not exists (select 1 from public.registry_releases r where r.id = p_release_id and r.applied_at is not null));
  insert into private.registry_orphans (release_id, medicine_id, kind)
  select p_release_id, m.id, case when m.registry_status = 'in' then 'left' else 'unmatched' end
  from public.medicines m
  where m.registry_status is distinct from 'out'
    and not exists (select 1 from private.registry_lines x where x.release_id = p_release_id and x.medicine_id = m.id)
  on conflict do nothing;

  -- At most 3 lines that could be the same medicine under another spelling or box.
  with near as (
    select o.medicine_id, l.n,
           row_number() over (partition by o.medicine_id
             order by l.match_key = m.match_key desc, private.holders_fit(m.holder_key, private.holder_key(l.holder)) desc,
                      extensions.similarity(m.match_brand, l.match_brand) * 0.7 + extensions.similarity(m.match_key, l.match_key) * 0.3 desc, l.n) as rank
    from private.registry_orphans o
    join public.medicines m on m.id = o.medicine_id
    join private.registry_lines l on l.release_id = p_release_id and l.match_brand operator(extensions.%) m.match_brand
    cross join lateral (select array(select t from unnest(string_to_array(m.match_key, ' ')) t where private.med_is_dose(t)) as md,
                               array(select t from unnest(string_to_array(l.match_key, ' ')) t where private.med_is_dose(t)) as ld) d
    where o.release_id = p_release_id and o.decision is null and not l.applied and l.medicine_id is null
      and l.status in ('new', 'review')
      and extensions.similarity(m.match_brand, l.match_brand) >= 0.4
      and (cardinality(d.md) = 0 or cardinality(d.ld) = 0 or d.md <@ d.ld or d.ld <@ d.md)
  )
  update private.registry_orphans o set suggestions = n.lines
  from (select medicine_id, array_agg(n order by rank) as lines from near where rank <= 3 group by medicine_id) n
  where o.release_id = p_release_id and o.medicine_id = n.medicine_id;
end;
$$;

create or replace function public.registry_preview_items(p_release_id uuid, p_kind text, p_search text default null,
                                              p_offset integer default 0, p_limit integer default 50)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_like text := '%' || replace(replace(replace(private.plain(p_search), '\', '\\'), '%', '\%'), '_', '\_') || '%';
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 200);
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  if not exists (select 1 from public.registry_releases where id = p_release_id) then
    raise exception 'release_not_found';
  end if;

  if p_kind in ('left', 'unmatched') then
    return (
      with found as (
        select o.*, m.name, m.dci, m.form, m.holder, m.official_price, m.verified, cardinality(o.suggestions) > 0 as hint
        from private.registry_orphans o join public.medicines m on m.id = o.medicine_id
        where o.release_id = p_release_id and o.kind = p_kind and m.search_text like v_like
      ),
      page as (select * from found order by hint desc, name, form, medicine_id offset v_offset limit v_limit)
      select jsonb_build_object('total', (select count(*) from found), 'items', coalesce((
        select jsonb_agg(jsonb_build_object('medicine_id', p.medicine_id, 'name', p.name, 'dci', p.dci, 'form', p.form, 'holder', p.holder,
                 'price', p.official_price, 'verified', p.verified, 'decision', p.decision, 'line_n', p.line_n,
                 'pharmacies', (select count(*) from public.inventory i where i.medicine_id = p.medicine_id),
                 'suggestions', coalesce((
                   select jsonb_agg(jsonb_build_object('n', l.n, 'name', l.name, 'dci', l.dci, 'form', l.form, 'holder', l.holder, 'price', l.public_price) order by s.i)
                   from unnest(p.suggestions) with ordinality as s(n, i)
                   join private.registry_lines l on l.release_id = p_release_id and l.n = s.n), '[]'::jsonb))
                 order by p.hint desc, p.name, p.form, p.medicine_id)
        from page p), '[]'::jsonb)));
  end if;

  if p_kind is null or p_kind not in ('new', 'merged', 'price_changed', 'unchanged', 'returned', 'duplicate', 'review', 'skipped') then
    raise exception 'invalid_kind';
  end if;
  return (
    with found as (
      select l.* from private.registry_lines l
      where l.release_id = p_release_id and l.status = p_kind
        and private.plain(l.name || ' ' || coalesce(l.dci, '') || ' ' || coalesce(l.form, '') || ' ' || coalesce(l.holder, '')) like v_like
    ),
    page as (select * from found order by n offset v_offset limit v_limit)
    select jsonb_build_object('total', (select count(*) from found), 'items', coalesce((
      select jsonb_agg(jsonb_build_object('n', p.n, 'name', p.name, 'dci', p.dci, 'form', p.form, 'holder', p.holder, 'source', p.source,
               'price', p.public_price, 'previous_price', p.previous_price, 'to_check', private.registry_flag(p.to_check), 'reason', p.reason,
               'decision', p.decision, 'applied', p.applied,
               'medicine', case when m.id is not null then jsonb_build_object('id', m.id, 'name', m.name, 'form', m.form, 'holder', m.holder) end) order by p.n)
      from page p left join public.medicines m on m.id = p.medicine_id), '[]'::jsonb)));
end;
$$;

-- Accepting one of several lines of the same product leaves the others aside.
create or replace function public.decide_registry_lines(p_release_id uuid, p_lines integer[], p_decision text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  perform 1 from public.registry_releases where id = p_release_id for update;
  if not found then
    raise exception 'release_not_found';
  end if;
  if p_lines is null or cardinality(p_lines) not between 1 and 2000 or (p_decision is not null and p_decision not in ('accept', 'skip')) then
    raise exception 'invalid_input';
  end if;
  if p_decision = 'accept' and exists (
    select 1 from private.registry_lines where release_id = p_release_id and n = any (p_lines)
    group by same_key having count(*) > 1) then
    raise exception 'registry_same_medicine';
  end if;
  update private.registry_lines set decision = p_decision where release_id = p_release_id and n = any (p_lines) and not applied;
  if p_decision = 'accept' then
    update private.registry_lines l set decision = 'skip'
    from private.registry_lines a
    where a.release_id = p_release_id and a.n = any (p_lines)
      and l.release_id = p_release_id and l.same_key = a.same_key and l.n <> a.n and not l.applied;
  end if;
  perform private.match_registry(p_release_id);
  return private.registry_counts(p_release_id);
end;
$$;

create or replace function public.apply_registry_release(p_release_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_release public.registry_releases;
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  perform pg_advisory_xact_lock(hashtext('apply_registry_release'));
  select * into v_release from public.registry_releases where id = p_release_id for update;
  if not found then
    raise exception 'release_not_found';
  end if;
  if v_release.previewed_at is null then
    raise exception 'registry_not_previewed';
  end if;
  if exists (select 1 from public.registry_releases where applied_at is not null and id <> p_release_id and released_on > v_release.released_on) then
    raise exception 'registry_older';
  end if;
  -- The catalog may have changed since the preview.
  perform private.match_registry(p_release_id);

  -- Known medicines: same id, official data.
  update public.medicines m
  set name = case when t.taken then m.name else l.name end,
      form = case when t.taken then m.form else l.form end,
      dci = coalesce(l.dci, m.dci), official_price = coalesce(l.public_price, m.official_price), holder = l.holder,
      monopoly = private.plain(l.source) = 'monopole', registry_status = 'in', last_release_id = p_release_id,
      registry_key = l.key, verified = true
  from private.registry_lines l
  cross join lateral (
    select exists (select 1 from public.medicines o
                   where o.id <> l.medicine_id and lower(o.name) = lower(l.name) and lower(coalesce(o.form, '')) = lower(coalesce(l.form, ''))
                     and o.holder_key = private.holder_key(l.holder)) as taken
  ) t
  where l.release_id = p_release_id and not l.applied and l.status in ('merged', 'price_changed', 'unchanged', 'returned') and m.id = l.medicine_id;

  with added as (
    insert into public.medicines (name, dci, form, official_price, holder, monopoly, registry_status, last_release_id, registry_key, verified)
    select l.name, l.dci, l.form, l.public_price, l.holder, private.plain(l.source) = 'monopole', 'in', p_release_id, l.key, true
    from private.registry_lines l
    where l.release_id = p_release_id and not l.applied and l.status = 'new'
    on conflict do nothing
    returning id, registry_key
  )
  update private.registry_lines l set medicine_id = a.id
  from added a
  where l.release_id = p_release_id and not l.applied and l.status = 'new' and l.key = a.registry_key;
  -- The name, form and manufacturer belong to a medicine matched with another line: to look at.
  update private.registry_lines set status = 'review', reason = 'name_taken', decision = null
  where release_id = p_release_id and not applied and status = 'new' and medicine_id is null;

  update private.registry_lines set applied = true
  where release_id = p_release_id and not applied and status in ('new', 'merged', 'price_changed', 'unchanged', 'returned');
  insert into private.medicine_prices (medicine_id, release_id, public_price, wholesale_price)
  select medicine_id, release_id, public_price, wholesale_price
  from private.registry_lines where release_id = p_release_id and applied and medicine_id is not null
  on conflict (medicine_id, release_id) do nothing;

  -- Gone from the registry: kept in the catalog, with its last price and edition.
  update public.medicines m set registry_status = 'out'
  from private.registry_orphans o
  where o.release_id = p_release_id and o.kind = 'left' and o.decision is distinct from 'link' and m.id = o.medicine_id
    and m.registry_status = 'in' and m.last_release_id is distinct from p_release_id;

  update public.registry_releases set applied_at = coalesce(applied_at, now()) where id = p_release_id;
  return private.registry_counts(p_release_id);
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. Medicines added by a pharmacy, by hand or by import (018): several manufacturers are possible
-- -----------------------------------------------------------------------------
create or replace function private.add_medicine(
  p_pharmacy_id uuid,
  p_name text,
  p_dci text,
  p_form text,
  p_barcode text,
  p_quantity integer
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_name text := trim(coalesce(p_name, ''));
  v_form text := nullif(trim(coalesce(p_form, '')), '');
  v_barcode text := private.clean_barcode(p_barcode);
  v_id uuid;
  v_found public.medicines;
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if length(v_name) < 2 or length(v_name) > 200 then
    raise exception 'invalid_medicine_name';
  end if;
  if v_barcode is not null and v_barcode !~ '^[0-9A-Za-z-]{4,64}$' then
    raise exception 'invalid_barcode';
  end if;
  if p_quantity is null or p_quantity < 0 or p_quantity > 100000 then
    raise exception 'invalid_quantity';
  end if;
  select * into v_found from public.medicines
  where lower(name) = lower(v_name) and lower(coalesce(form, '')) = lower(coalesce(v_form, ''))
  -- Several manufacturers: any of them means "already in the catalog, choose it there".
  order by verified desc, holder_key, id limit 1;
  if found then
    if private.medicine_visible(v_found, p_pharmacy_id) then
      raise exception 'medicine_exists';
    end if;
    v_id := v_found.id;
    v_name := v_found.name;
  else
    insert into public.medicines (name, dci, form, verified, proposed_by)
    values (v_name, nullif(trim(coalesce(p_dci, '')), ''), v_form, false, p_pharmacy_id)
    returning id into v_id;
  end if;

  insert into public.inventory (pharmacy_id, medicine_id, quantity)
  values (p_pharmacy_id, v_id, p_quantity);
  if v_barcode is not null then
    -- Refuses a code already used in the catalog or by this pharmacy (barcode_taken): nothing is saved.
    perform private.link_barcode(p_pharmacy_id, v_id, v_barcode);
  end if;

  return jsonb_build_object('id', v_id, 'name', v_name);
exception
  when unique_violation then
    raise exception 'medicine_exists';
end;
$$;

create or replace function public.import_stock_batch(p_import_id uuid, p_batch integer, p_rows jsonb)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_import public.stock_imports;
  v_row jsonb;
  v_i bigint;
  v_name text;
  v_dci text;
  v_form text;
  v_barcode text;
  v_linked text;
  v_qty_text text;
  v_id uuid;
  v_created boolean;
  v_previous integer;
  v_new bigint;
  v_count_created integer := 0;
begin
  perform private.assert_not_anonymous();
  select * into v_import from public.stock_imports where id = p_import_id for update;
  if not found then
    raise exception 'import_not_found';
  end if;
  if not private.is_owner(v_import.pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if v_import.undone_at is not null then
    raise exception 'import_undone';
  end if;
  if p_batch is null or p_batch < 1 or p_batch > v_import.batches then
    raise exception 'invalid_batch';
  end if;
  if p_batch = any (v_import.batches_done) then
    return jsonb_build_object('imported', 0, 'created', 0, 'already_applied', true);
  end if;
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
    v_barcode := private.clean_barcode(v_row ->> 'barcode');
    v_qty_text := trim(coalesce(v_row ->> 'quantity', ''));
    v_id := null;
    v_created := false;
    v_linked := null;

    if v_barcode is not null and not private.valid_barcode(v_barcode) then
      raise exception 'invalid_barcode' using detail = 'row ' || v_i;
    end if;
    if v_qty_text !~ '^[0-9]{1,6}$' or v_qty_text::integer > 100000 then
      raise exception 'invalid_quantity' using detail = 'row ' || v_i;
    end if;

    if v_row ->> 'medicine_id' is not null then
      begin
        select m.id into v_id from public.medicines m
        where m.id = (v_row ->> 'medicine_id')::uuid and private.medicine_visible(m, v_import.pharmacy_id);
      exception when invalid_text_representation then
        v_id := null;
      end;
      if v_id is null then
        raise exception 'medicine_not_found' using detail = 'row ' || v_i;
      end if;
    else
      v_name := private.clean_text(v_row ->> 'name');
      v_dci := private.clean_text(v_row ->> 'dci');
      v_form := private.clean_text(v_row ->> 'form');
      if v_name is null or length(v_name) < 2 or length(v_name) > 200 then
        raise exception 'invalid_medicine_name' using detail = 'row ' || v_i;
      end if;
      if length(coalesce(v_dci, '')) > 200 or length(coalesce(v_form, '')) > 200 then
        raise exception 'import_invalid_row' using detail = 'row ' || v_i;
      end if;
      -- Another pharmacy may have added it since the review.
      if v_barcode is not null then
        select id into v_id from public.medicines where barcode = v_barcode;
      end if;
      if v_id is null then
        -- The one without a manufacturer, or the only one. Several manufacturers: nothing is guessed.
        select (array_agg(id order by holder_key))[1] into v_id from public.medicines
        where lower(name) = lower(v_name) and lower(coalesce(form, '')) = lower(coalesce(v_form, ''))
        having count(*) = 1 or bool_or(holder_key = '');
      end if;
      if v_id is null then
        insert into public.medicines (name, dci, form, verified, proposed_by)
        values (v_name, v_dci, v_form, false, v_import.pharmacy_id)
        on conflict do nothing
        returning id into v_id;
        if v_id is null then
          -- Added by someone else between the two lines above: trying again finds it.
          raise exception 'medicine_exists' using detail = 'row ' || v_i;
        end if;
        v_created := true;
        v_count_created := v_count_created + 1;
      end if;
    end if;

    if exists (select 1 from public.stock_import_items where import_id = p_import_id and medicine_id = v_id) then
      raise exception 'duplicate_row' using detail = 'row ' || v_i;
    end if;

    if v_barcode is not null and not exists (select 1 from public.medicines o where o.barcode = v_barcode) then
      insert into public.pharmacy_barcodes (pharmacy_id, barcode, medicine_id)
      values (v_import.pharmacy_id, v_barcode, v_id)
      on conflict do nothing
      returning barcode into v_linked;
    end if;

    select quantity into v_previous from public.inventory
    where pharmacy_id = v_import.pharmacy_id and medicine_id = v_id for update;
    v_new := v_qty_text::integer + case when v_import.mode = 'add' then coalesce(v_previous, 0) else 0 end;
    if v_new > 100000 then
      raise exception 'invalid_quantity' using detail = 'row ' || v_i;
    end if;

    insert into public.inventory (pharmacy_id, medicine_id, quantity)
    values (v_import.pharmacy_id, v_id, v_new)
    on conflict (pharmacy_id, medicine_id) do update set quantity = excluded.quantity;
    insert into public.stock_import_items (import_id, medicine_id, batch, previous_quantity, new_quantity, created_medicine, linked_barcode)
    values (p_import_id, v_id, p_batch, v_previous, v_new, v_created, v_linked);
  end loop;

  update public.stock_imports set batches_done = array_append(batches_done, p_batch) where id = p_import_id;
  return jsonb_build_object('imported', jsonb_array_length(p_rows), 'created', v_count_created, 'already_applied', false);
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. The manufacturer, for the screens
-- -----------------------------------------------------------------------------
create or replace function public.match_import_rows(p_pharmacy_id uuid, p_rows jsonb)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) = 0 then
    raise exception 'import_empty';
  end if;
  if jsonb_array_length(p_rows) > 500 then
    raise exception 'import_too_many_rows';
  end if;

  return (
    with src as materialized (
      select e.i, l.label, private.clean_barcode(e.r ->> 'barcode') as barcode,
             private.med_tokens(l.label) as tokens, private.med_key(l.label) as key, private.med_brand(l.label) as brand,
             private.med_pack(l.label) as pack
      from jsonb_array_elements(p_rows) with ordinality as e(r, i)
      cross join lateral (select left(concat_ws(' ', e.r ->> 'name', e.r ->> 'form'), 400) as label) as l
    ),
    parts as materialized (
      select s.*,
             array(select t from unnest(s.tokens) t where private.med_is_dose(t)) as doses,
             array(select t from unnest(s.tokens) t where t ~ '^\d+(\.\d+)?$') as bare
      from src s
    ),
    by_code as materialized (
      select p.i, m.id,
             -- Same code but nothing in common in the names: the file may have the wrong code.
             (p.brand ~ '[a-z]' and m.match_brand is not null
              and extensions.similarity(p.brand, m.match_brand) < 0.2) as doubtful
      from (
        select q.i, q.brand, coalesce(
          (select c.id from public.medicines c where c.barcode = q.barcode),
          (select b.medicine_id from public.pharmacy_barcodes b where b.pharmacy_id = p_pharmacy_id and b.barcode = q.barcode)) as medicine_id
        from parts q where q.barcode is not null
      ) p
      join public.medicines m on m.id = p.medicine_id
    ),
    -- Same name, form and strength. The registry first; the pack decides between several boxes.
    same as materialized (
      select p.i, m.id, m.registry_status is not distinct from 'in' as official,
             private.packs_fit(p.pack, private.med_pack(m.name || ' ' || coalesce(m.form, ''))) as fits
      from parts p join public.medicines m on m.match_key = p.key and (m.verified or private.medicine_visible(m, p_pharmacy_id))
      where p.brand is not null and not exists (select 1 from by_code c where c.i = p.i)
    ),
    exact as materialized (
      select s.i, (array_agg(s.id))[1] as id
      from same s
      where s.fits and (s.official or not exists (select 1 from same o where o.i = s.i and o.fits and o.official))
      group by s.i having count(*) = 1
    ),
    -- The similarity search is the slow part: only for the rows still unknown.
    unknown as materialized (
      select p.* from parts p
      where not exists (select 1 from by_code b where b.i = p.i and not b.doubtful)
        and not exists (select 1 from exact x where x.i = p.i)
    ),
    near as (
      select p.i, m.id,
             extensions.similarity(p.brand, m.match_brand) * 0.7 + extensions.similarity(p.key, m.match_key) * 0.3 as score,
             -- A number without unit ("DOLIPRANE 1000") counts as mg.
             not exists (select 1 from unnest(p.tokens) t
                         where not (t = any (c.tokens) or (t = any (p.bare) and (t || 'mg') = any (c.tokens))))
               and private.packs_fit(p.pack, private.med_pack(m.name || ' ' || coalesce(m.form, ''))) as covers
      from unknown p
      join public.medicines m on m.match_brand operator(extensions.%) p.brand
      cross join lateral (select string_to_array(m.match_key, ' ') as tokens) c
      cross join lateral (select array(select t from unnest(c.tokens) t where private.med_is_dose(t)) as doses) d
      where extensions.similarity(p.brand, m.match_brand) >= 0.4
        and (m.verified or private.medicine_visible(m, p_pharmacy_id))
        and (cardinality(p.doses) = 0 or cardinality(d.doses) = 0 or p.doses <@ d.doses or d.doses <@ p.doses)
        and (cardinality(d.doses) = 0 or not exists (
              select 1 from unnest(p.bare) b
              where b::numeric >= 100 and not ((b || 'mg') = any (d.doses) or (b || 'mcg') = any (d.doses) or (b || 'ui') = any (d.doses))))
    ),
    found as (
      select i, id, 1.0::double precision as score, true as covers, 'barcode'::text as by, doubtful from by_code
      union all
      select i, id, 1.0, true, 'name', false from exact
      union all
      select i, id, score, covers, 'similar', false from near
    ),
    ranked as (
      select f.*, row_number() over (partition by f.i order by f.by = 'barcode' desc, f.covers desc, round(f.score::numeric, 2) desc,
                                (r.registry_status is not distinct from 'in') desc, f.id) as rank,
             count(*) filter (where f.covers) over (partition by f.i) as covering
      from found f join public.medicines r on r.id = f.id
    ),
    answers as (
      select r.i,
             (array_agg(r.by order by r.rank))[1] as by,
             bool_or(r.doubtful) as doubtful,
             jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'dci', m.dci, 'form', m.form, 'holder', m.holder,
               'barcode', case when r.by = 'barcode' then p.barcode else m.barcode end,
               'score', round(r.score::numeric, 2), 'strong', r.covers and r.covering = 1 and not r.doubtful) order by r.rank) as candidates
      from ranked r join public.medicines m on m.id = r.id join parts p on p.i = r.i
      where r.rank <= 3
      group by r.i
    )
    select jsonb_agg(
      case when a.i is null then jsonb_build_object('status', 'new', 'by', null, 'candidates', '[]'::jsonb)
           else jsonb_build_object('status', case when a.by in ('barcode', 'name') and not a.doubtful then 'confirmed' else 'suggested' end,
                                   'by', a.by, 'candidates', a.candidates)
      end order by p.i)
    from parts p left join answers a on a.i = p.i
  );
end;
$$;

-- New column in the answer: the function has to be created again.
drop function public.pharmacy_catalog(uuid);
create or replace function public.pharmacy_catalog(p_pharmacy_id uuid)
returns table (id uuid, name text, dci text, form text, barcode text, holder text)
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  return query
    select m.id, m.name, m.dci, m.form,
           coalesce(m.barcode, (select min(b.barcode) from public.pharmacy_barcodes b
                                where b.pharmacy_id = p_pharmacy_id and b.medicine_id = m.id)),
           m.holder
    from public.medicines m
    where m.verified or private.medicine_visible(m, p_pharmacy_id);
end;
$$;

-- namesake: several manufacturers have this name and form, so the manufacturer must be shown.
drop function public.search_medicines(text, integer);
create or replace function public.search_medicines(p_query text, p_limit integer default 8)
returns table (id uuid, name text, dci text, form text, available boolean, holder text, namesake boolean)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_query text := left(private.plain(p_query), 80);
  v_words text[];
  v_limit integer := least(greatest(coalesce(p_limit, 8), 1), 50);
begin
  if length(v_query) < 2 then
    return;
  end if;
  v_words := array(
    select '%' || replace(replace(replace(w, '\', '\\'), '%', '\%'), '_', '\_') || '%'
    from unnest(string_to_array(v_query, ' ')) with ordinality as x(w, i) where i <= 8);
  return query
    select m.id, m.name, m.dci, m.form, s.available, m.holder, private.has_namesake(m)
    from public.medicines m
    cross join lateral (select exists (select 1 from public.availability a where a.medicine_id = m.id and a.in_stock) as available) s
    where m.verified and m.search_text like all (v_words)
    order by case when starts_with(m.search_text, v_query) then 0
                  when private.plain(m.name) like v_words[1] then 1 else 2 end,
             s.available desc, (m.registry_status is distinct from 'out') desc, m.name, m.form, m.id
    limit v_limit;
  if not found then
    return query
      select m.id, m.name, m.dci, m.form, s.available, m.holder, private.has_namesake(m)
      from public.medicines m
      cross join lateral (select extensions.word_similarity(v_query, private.plain(m.name)) as near) w
      cross join lateral (select exists (select 1 from public.availability a where a.medicine_id = m.id and a.in_stock) as available) s
      where m.verified and w.near >= 0.4
      order by w.near desc, s.available desc, m.name, m.form, m.id
      limit v_limit;
  end if;
end;
$$;

revoke all on function public.pharmacy_catalog(uuid), public.search_medicines(text, integer) from public, anon;
grant execute on function public.pharmacy_catalog(uuid) to authenticated;
grant execute on function public.search_medicines(text, integer) to anon, authenticated;
