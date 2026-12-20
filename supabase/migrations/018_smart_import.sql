-- =============================================================================
-- Dawaï — 018_smart_import
-- Stock import from messy files (Excel, CSV, Word), parsed in the browser:
--   1. match_import_rows  : file rows ↔ catalog (barcode → cleaned name → pg_trgm similarity)
--   2. start_stock_import + import_stock_batch : applied in batches
--   3. undo_stock_import  : takes back the last import
--   4. stock_import_layouts : the columns the owner confirmed, kept for the pharmacy
-- The shared catalog is protected: a medicine created by an import or by hand is "unverified", visible only to
-- the pharmacies that stock it or brought it, until it is reviewed (private.approve_medicine). The barcodes of a
-- file, or scanned and linked by the owner, are kept for that pharmacy only (pharmacy_barcodes): no pharmacy
-- writes on a shared medicine. A barcode becomes shared when it is reviewed.
-- For citizens an unverified medicine appears on the page of the pharmacy that stocks it, not in the general search.
-- bulk_import_stock (009) is kept: the app online still uses it. 019 drops it once the new app is online.
-- Every new public function refuses anonymous users (015).
-- =============================================================================

create extension if not exists pg_trgm with schema extensions;

-- -----------------------------------------------------------------------------
-- 1. Cleaned names. "DOLIPRANE 1000MG CP B/8" and "Doliprane" + "Comprimé 1 g" give the
--    same key: "1000mg comprime doliprane".
-- -----------------------------------------------------------------------------

-- One word → its usual spelling; null = carries no information.
create function private.med_word(p_word text)
returns text
language sql immutable set search_path = ''
as $$
  select case
    when p_word in ('cp', 'cps', 'cpr', 'cprs', 'comp', 'comps', 'comprimes', 'tab', 'tabs', 'tablet', 'tablets') then 'comprime'
    when p_word in ('gelules', 'gell', 'glle', 'glles', 'gle', 'caps', 'capsule', 'capsules') then 'gelule'
    when p_word in ('sir', 'sirops', 'syrup', 'syr') then 'sirop'
    when p_word in ('susp', 'suspensions') then 'suspension'
    when p_word in ('buv', 'buvables', 'oral', 'orale') then 'buvable'
    when p_word in ('pdr', 'pdre', 'pdres', 'poudres', 'sach', 'sachet', 'sachets', 'sht') then 'poudre'
    when p_word in ('eff', 'efferv', 'effer', 'effervescents') then 'effervescent'
    when p_word in ('sol', 'solutions') then 'solution'
    when p_word in ('inj', 'injectables', 'injection') then 'injectable'
    when p_word in ('amp', 'amps', 'ampoules') then 'ampoule'
    when p_word in ('supp', 'suppo', 'suppos', 'suppositoires') then 'suppositoire'
    when p_word in ('pom', 'pomm', 'pommades') then 'pommade'
    when p_word in ('crm', 'cr', 'cremes') then 'creme'
    when p_word in ('coll', 'collyres') then 'collyre'
    when p_word in ('gtte', 'gttes', 'gtt', 'gouttes') then 'goutte'
    when p_word in ('spray', 'aer', 'aeros', 'inhalateur', 'inhal') then 'aerosol'
    when p_word in ('enf', 'enfants', 'ped', 'pediatrique') then 'enfant'
    when p_word in ('ad', 'adultes') then 'adulte'
    when p_word in ('nour', 'nourr', 'nourrissons', 'nrs') then 'nourrisson'
    when p_word in ('vit', 'vitamines') then 'vitamine'
    when p_word in ('ft', 'fte') then 'forte'
    when p_word in ('', 'de', 'du', 'des', 'la', 'le', 'les', 'et', 'a', 'en', 'pour', 'ml', 'mg', 'g',
                    'dose', 'doses', 'bt', 'bts', 'bte', 'btes', 'boite', 'boites', 'fl', 'flc', 'flacon', 'tube', 'tb',
                    'plq', 'plaquette', 'pell', 'pellicule', 'pellicules', 'sec', 'secable', 'secables') then null
    else p_word
  end;
$$;

-- Distinct, sorted tokens of a medicine label: words, "1000mg" / "100mcg" / "2.4%" / "per5ml",
-- and bare numbers. Pack sizes (B/8, BT 30, x20, FL 100ML, 200 doses) are dropped.
create function private.med_tokens(p_text text)
returns text[]
language plpgsql immutable set search_path = ''
as $$
declare
  s text := lower(coalesce(p_text, ''));
  w text;
  m text[];
  n numeric;
  v_words text[] := '{}';
  v_doses text[] := '{}';
  v_bare text[] := '{}';
begin
  s := translate(s, 'àâäáãåçéèêëîïíìôöóòõûüùúñÿ’´`µμ', 'aaaaaaceeeeiiiiooooouuuuny''''''uu');
  s := replace(s, 'œ', 'oe');
  s := translate(s, 'أإآٱةى', 'ااااهي');
  s := regexp_replace(s, '\m[dl]''', ' ', 'g');
  s := regexp_replace(s, '(\d),(\d)', '\1.\2', 'g');
  -- "cp30" → "cp 30" ("b12" stays one word)
  s := regexp_replace(s, '\m(cp|cps|cpr|comp|gel|gelules|sach|sachets|amp|supp)(\d)', '\1 \2', 'g');
  -- number + unit → "1000@mg"
  s := regexp_replace(s, '(\d)\s*(mg|mcg|ug|gr|g|kg|ml|cl|l|mui|ui|iu|meq)\M', '\1@\2 ', 'g');
  s := regexp_replace(s, '(\d)\s*%', '\1@% ', 'g');
  -- pack sizes
  s := regexp_replace(s, '\m(b|bt|bts|bte|btes|boite|boites|pl|plq|plaquettes?|x)\s*/\s*\d+(?![\d.@])', ' ', 'g');
  s := regexp_replace(s, '\m(bt|bts|bte|btes|boite|boites|plq|plaquettes?)\s*\.?\s*(de\s+)?\d+(?![\d.@])', ' ', 'g');
  s := regexp_replace(s, '\mx\s*\d+(?![\d.@])', ' ', 'g');
  s := regexp_replace(s, '\m(fl|flc|flacons?|t|tb|tubes?)\s*[/.]?\s*(de\s+)?\d+(\.\d+)?@(ml|cl|l)', ' ', 'g');
  s := regexp_replace(s, '\m(t|tb|tubes?)\s*[/.]?\s*(de\s+)?\d+(\.\d+)?@(g|gr)\M', ' ', 'g');
  s := regexp_replace(s, '\m(fl|flc|flacons?|t|tb|tubes?)\s*/\s*\d+(?![\d.@])', ' ', 'g');
  s := regexp_replace(s, '\m\d+\s*doses?\M', ' ', 'g');
  -- "800/160@mg" → both in mg
  s := regexp_replace(s, '(\d+(?:\.\d+)?)\s*/\s*(\d+(?:\.\d+)?)@(mg|mcg|ug|gr|g)\M', '\1@\3 \2@\3', 'g');
  -- concentration: 100 mg/5 ml is not 100 mg/ml
  s := regexp_replace(s, '@(mg|mcg|ug|gr|g|ui|iu)\s*/\s*ml\M', '@\1 per1ml ', 'g');
  s := regexp_replace(s, '@(mg|mcg|ug|gr|g|ui|iu)\s*/\s*(\d|1\d|20)(\.\d+)?@ml', '@\1 per\2\3ml ', 'g');

  foreach w in array regexp_split_to_array(s, '[^a-z0-9.@%ء-ي]+') loop
    w := trim(both '.' from w);
    m := regexp_match(w, '^(\d{1,9}(?:\.\d{1,6})?)@([a-z%]+)$');
    if m is not null then
      n := m[1]::numeric;
      case
        when m[2] in ('g', 'gr') then
          -- more than 10 g is the weight of the tube or box, not a strength
          if n <= 10 then v_doses := array_append(v_doses, trim_scale(n * 1000)::text || 'mg'); end if;
        when m[2] in ('mcg', 'ug') then
          v_doses := array_append(v_doses, case when n >= 1000 then trim_scale(n / 1000)::text || 'mg' else trim_scale(n)::text || 'mcg' end);
        when m[2] in ('ui', 'iu') then v_doses := array_append(v_doses, trim_scale(n)::text || 'ui');
        when m[2] = 'mui' then v_doses := array_append(v_doses, trim_scale(n * 1000000)::text || 'ui');
        when m[2] in ('mg', '%', 'meq') then v_doses := array_append(v_doses, trim_scale(n)::text || m[2]);
        else null; -- volumes and kg: the size of the bottle
      end case;
    elsif w ~ '^per[\d.]+ml$' then
      v_doses := array_append(v_doses, w);
    elsif w ~ '^\d{1,9}(\.\d{1,6})?$' then
      v_bare := array_append(v_bare, trim_scale(w::numeric)::text);
    else
      w := private.med_word(w);
      if w is not null then v_words := array_append(v_words, w); end if;
    end if;
  end loop;

  -- "GEL" next to a strength in mg is a gélule; "gel" alone is a gel.
  if 'gel' = any (v_words) and exists (select 1 from unnest(v_doses) d where d like '%mg') then
    v_words := array_replace(v_words, 'gel', 'gelule');
  end if;
  -- The strength is known: a small number left alone is the number of tablets.
  if cardinality(v_doses) > 0 then
    v_bare := array(select b from unnest(v_bare) b where b::numeric > 100 or b like '%.%');
  end if;
  return array(select distinct t collate "C" from unnest(v_words || v_doses || v_bare) t order by 1);
end;
$$;

create function private.med_is_dose(p_token text)
returns boolean
language sql immutable set search_path = ''
as $$ select p_token ~ '^\d+(\.\d+)?(mg|mcg|ui|%|meq)$' or p_token ~ '^per[\d.]+ml$' $$;

-- Every token: equal keys = the same medicine (name, form and strength).
create function private.med_key(p_text text)
returns text
language sql immutable set search_path = ''
as $$ select nullif(array_to_string(private.med_tokens(p_text), ' '), '') $$;

-- The brand words only (no form, strength or number).
create function private.med_brand(p_text text)
returns text
language sql immutable set search_path = ''
as $$
  select string_agg(t, ' ' order by i)
  from unnest(private.med_tokens(p_text)) with ordinality as x(t, i)
  where not private.med_is_dose(t) and t !~ '^\d+(\.\d+)?$'
    and t not in ('comprime', 'gelule', 'sirop', 'suspension', 'buvable', 'poudre', 'effervescent', 'solution', 'injectable',
                  'ampoule', 'suppositoire', 'pommade', 'creme', 'gel', 'collyre', 'goutte', 'aerosol', 'enfant', 'adulte',
                  'nourrisson', 'lm', 'lp', 'orodispersible');
$$;

revoke all on function private.med_word(text), private.med_tokens(text), private.med_is_dose(text),
  private.med_key(text), private.med_brand(text) from public, anon, authenticated;

alter table public.medicines
  add column match_key text generated always as (private.med_key(name || ' ' || coalesce(form, ''))) stored,
  add column match_brand text generated always as (private.med_brand(name || ' ' || coalesce(form, ''))) stored;
create index medicines_match_key_idx on public.medicines (match_key);
create index medicines_match_brand_idx on public.medicines using gin (match_brand extensions.gin_trgm_ops);

-- -----------------------------------------------------------------------------
-- Unverified medicines and barcodes of one pharmacy
-- -----------------------------------------------------------------------------
alter table public.medicines
  add column verified boolean not null default true,
  add column proposed_by uuid references public.pharmacies (id) on delete set null,
  -- The shared barcode is for reviewed medicines only (see pharmacy_barcodes).
  add constraint medicines_unverified_no_barcode check (verified or barcode is null);
create index medicines_proposed_by_idx on public.medicines (proposed_by) where proposed_by is not null;

create table public.pharmacy_barcodes (
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  barcode text not null,
  medicine_id uuid not null references public.medicines (id) on delete cascade,
  primary key (pharmacy_id, barcode)
);
create index pharmacy_barcodes_medicine_idx on public.pharmacy_barcodes (medicine_id);
alter table public.pharmacy_barcodes enable row level security;
revoke all on public.pharmacy_barcodes from public, anon, authenticated;

-- Reviewed, brought by this pharmacy, or already in its stock list.
create function private.medicine_visible(p_medicine public.medicines, p_pharmacy_id uuid)
returns boolean
language sql stable set search_path = ''
as $$
  select p_medicine.verified or p_medicine.proposed_by is not distinct from p_pharmacy_id
    or exists (select 1 from public.inventory i where i.pharmacy_id = p_pharmacy_id and i.medicine_id = p_medicine.id);
$$;

-- The catalog as one pharmacy sees it (members).
create function public.pharmacy_catalog(p_pharmacy_id uuid)
returns table (id uuid, name text, dci text, form text, barcode text)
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
                                where b.pharmacy_id = p_pharmacy_id and b.medicine_id = m.id))
    from public.medicines m
    where m.verified or private.medicine_visible(m, p_pharmacy_id);
end;
$$;

-- Scan at the counter (members): shared barcode first, then the pharmacy's own. Null = unknown.
create function public.find_pharmacy_medicine(p_pharmacy_id uuid, p_barcode text)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_barcode text := private.clean_barcode(p_barcode);
begin
  perform private.assert_not_anonymous();
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  return (
    select jsonb_build_object('id', m.id, 'name', m.name, 'dci', m.dci, 'form', m.form, 'barcode', v_barcode)
    from public.medicines m
    where m.barcode = v_barcode
       or m.id = (select b.medicine_id from public.pharmacy_barcodes b where b.pharmacy_id = p_pharmacy_id and b.barcode = v_barcode)
    order by (m.barcode = v_barcode) is true desc
    limit 1
  );
end;
$$;

-- link_barcode (006): the barcode stays in the pharmacy, even for a reviewed medicine: a wrong link never
-- reaches the others. It waits for the review (see "Review" below) to become shared.
create or replace function private.link_barcode(p_pharmacy_id uuid, p_medicine_id uuid, p_barcode text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_barcode text := private.clean_barcode(p_barcode);
  v_medicine public.medicines;
  v_own uuid;
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if v_barcode is null or not private.valid_barcode(v_barcode) then
    raise exception 'invalid_barcode';
  end if;
  select * into v_medicine from public.medicines where id = p_medicine_id;
  if not found or not private.medicine_visible(v_medicine, p_pharmacy_id) then
    raise exception 'medicine_not_found';
  end if;
  if v_medicine.barcode = v_barcode then
    return jsonb_build_object('medicine_id', v_medicine.id, 'barcode', v_barcode);
  end if;
  if v_medicine.barcode is not null then
    raise exception 'medicine_has_barcode';
  end if;
  if exists (select 1 from public.medicines where barcode = v_barcode) then
    raise exception 'barcode_taken';
  end if;

  insert into public.pharmacy_barcodes (pharmacy_id, barcode, medicine_id)
  values (p_pharmacy_id, v_barcode, p_medicine_id) on conflict do nothing;
  select medicine_id into v_own from public.pharmacy_barcodes where pharmacy_id = p_pharmacy_id and barcode = v_barcode;
  if v_own <> p_medicine_id then
    raise exception 'barcode_taken';
  end if;
  return jsonb_build_object('medicine_id', v_medicine.id, 'barcode', v_barcode);
end;
$$;

-- add_medicine (003): same rules as an import. The medicine is unverified and its barcode stays in
-- the pharmacy. When another pharmacy already brought the same name and form (hidden from this one),
-- that entry is used instead of answering "already exists, search for it".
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
  where lower(name) = lower(v_name) and lower(coalesce(form, '')) = lower(coalesce(v_form, ''));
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

-- sell_medicine (010): a barcode may also be one of the pharmacy's own.
create or replace function private.sell_medicine(
  p_pharmacy_id uuid,
  p_barcode text default null,
  p_quantity integer default 1,
  p_medicine_id uuid default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_barcode text := private.clean_barcode(p_barcode);
  v_medicine public.medicines;
  v_left integer;
begin
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  if p_quantity is null or p_quantity < 1 or p_quantity > 100 then
    raise exception 'invalid_quantity';
  end if;
  if (v_barcode is null) = (p_medicine_id is null) then
    raise exception 'invalid_input';
  end if;

  if p_medicine_id is not null then
    select * into v_medicine from public.medicines where id = p_medicine_id;
    if not found then
      raise exception 'medicine_not_found';
    end if;
  else
    if not private.valid_barcode(v_barcode) then
      raise exception 'invalid_barcode';
    end if;
    select * into v_medicine from public.medicines where barcode = v_barcode;
    if not found then
      select m.* into v_medicine
      from public.pharmacy_barcodes b join public.medicines m on m.id = b.medicine_id
      where b.pharmacy_id = p_pharmacy_id and b.barcode = v_barcode;
    end if;
    if not found then
      raise exception 'barcode_unknown';
    end if;
  end if;

  -- Atomic: two phones selling the last box at the same time cannot both succeed.
  update public.inventory
  set quantity = quantity - p_quantity
  where pharmacy_id = p_pharmacy_id and medicine_id = v_medicine.id and quantity >= p_quantity
  returning quantity into v_left;

  if not found then
    if exists (select 1 from public.inventory where pharmacy_id = p_pharmacy_id and medicine_id = v_medicine.id) then
      raise exception 'insufficient_stock';
    end if;
    raise exception 'not_in_stock_list';
  end if;

  return jsonb_build_object('medicine_id', v_medicine.id, 'name', v_medicine.name, 'form', v_medicine.form, 'quantity', v_left);
end;
$$;

-- Review, from the SQL Editor (no client access; a review screen can come later).
--   Medicines to review:  select id, name, form, dci, proposed_by from public.medicines where not verified;
--   To accept one:        select private.approve_medicine('<id>', 'Flagyl', 'Comprimé 250 mg', '<barcode or null>');
--   Barcodes to review (proposed by the pharmacies for a medicine without a shared one):
--     select m.id, m.name, m.form, m.verified, b.barcode, count(*) as pharmacies
--     from public.pharmacy_barcodes b join public.medicines m on m.id = b.medicine_id
--     where m.barcode is null group by m.id, b.barcode order by pharmacies desc, m.name;
--   To share one:         select private.approve_medicine('<id>', p_barcode => '<barcode>');
-- Name, form and barcode: null keeps the current value.
create function private.approve_medicine(p_medicine_id uuid, p_name text default null, p_form text default null, p_barcode text default null)
returns void
language plpgsql set search_path = ''
as $$
begin
  if p_barcode is not null and not coalesce(private.valid_barcode(private.clean_barcode(p_barcode)), false) then
    raise exception 'invalid_barcode';
  end if;
  update public.medicines
  set verified = true, name = coalesce(private.clean_text(p_name), name), form = coalesce(private.clean_text(p_form), form),
      barcode = coalesce(private.clean_barcode(p_barcode), barcode)
  where id = p_medicine_id;
  if not found then
    raise exception 'medicine_not_found';
  end if;
end;
$$;

revoke all on function private.medicine_visible(public.medicines, uuid),
  private.approve_medicine(uuid, text, text, text),
  private.link_barcode(uuid, uuid, text),
  private.add_medicine(uuid, text, text, text, text, integer),
  private.sell_medicine(uuid, text, integer, uuid) from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- match_import_rows
--   p_rows: [{ "name", "form", "barcode" }, ...] (1..500); writes nothing.
-- Returns one object per row, in order:
--   { status: 'confirmed' | 'suggested' | 'new', by: 'barcode' | 'name' | 'similar' | null,
--     candidates: [{ id, name, dci, form, barcode, score, strong }] }   (3 at most, best first)
--   Only medicines this pharmacy can see (reviewed, or its own).
--   confirmed = known barcode, or same cleaned name, form and strength.
--   suggested = needs the owner's decision. Never proposed when the strengths contradict
--   each other (500 mg / 1000 mg). strong = the only candidate that has everything the row says.
-- -----------------------------------------------------------------------------
create function public.match_import_rows(p_pharmacy_id uuid, p_rows jsonb)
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
             private.med_tokens(l.label) as tokens, private.med_key(l.label) as key, private.med_brand(l.label) as brand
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
    exact as materialized (
      select p.i, (array_agg(m.id))[1] as id
      from parts p join public.medicines m on m.match_key = p.key and (m.verified or private.medicine_visible(m, p_pharmacy_id))
      where p.brand is not null and not exists (select 1 from by_code c where c.i = p.i)
      group by p.i having count(*) = 1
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
                         where not (t = any (c.tokens) or (t = any (p.bare) and (t || 'mg') = any (c.tokens)))) as covers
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
      select f.*, row_number() over (partition by f.i order by f.by = 'barcode' desc, f.covers desc, f.score desc, f.id) as rank,
             count(*) filter (where f.covers) over (partition by f.i) as covering
      from found f
    ),
    answers as (
      select r.i,
             (array_agg(r.by order by r.rank))[1] as by,
             bool_or(r.doubtful) as doubtful,
             jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'dci', m.dci, 'form', m.form,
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

-- -----------------------------------------------------------------------------
-- 2. Import journal: what undo needs. No client access at all (RPC only).
-- -----------------------------------------------------------------------------
create table public.stock_imports (
  id uuid primary key default gen_random_uuid(),
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  created_by uuid references auth.users (id) on delete set null,
  file_name text check (length(file_name) <= 200),
  mode text not null check (mode in ('replace', 'add')),
  batches integer not null check (batches between 1 and 100),
  batches_done integer[] not null default '{}',
  created_at timestamptz not null default clock_timestamp(),
  undone_at timestamptz
);
create index stock_imports_pharmacy_idx on public.stock_imports (pharmacy_id, created_at desc);
create index stock_imports_created_by_idx on public.stock_imports (created_by);

create table public.stock_import_items (
  import_id uuid not null references public.stock_imports (id) on delete cascade,
  medicine_id uuid not null references public.medicines (id) on delete cascade,
  batch integer not null,
  previous_quantity integer,              -- null: was not in the stock list
  new_quantity integer not null,
  created_medicine boolean not null,      -- added to the catalog by this import
  linked_barcode text,                    -- barcode this import added to pharmacy_barcodes
  primary key (import_id, medicine_id)
);
create index stock_import_items_medicine_idx on public.stock_import_items (medicine_id);

alter table public.stock_imports enable row level security;
alter table public.stock_import_items enable row level security;
revoke all on public.stock_imports, public.stock_import_items from public, anon, authenticated;

create function public.start_stock_import(p_pharmacy_id uuid, p_mode text, p_file_name text, p_batches integer)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_id uuid;
begin
  perform private.assert_not_anonymous();
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_mode is null or p_mode not in ('replace', 'add') then
    raise exception 'invalid_mode';
  end if;
  if p_batches is null or p_batches < 1 then
    raise exception 'import_empty';
  end if;
  if p_batches > 100 then
    raise exception 'import_too_many_rows';
  end if;
  insert into public.stock_imports (pharmacy_id, created_by, file_name, mode, batches)
  values (p_pharmacy_id, auth.uid(), left(private.clean_text(p_file_name), 200), p_mode, p_batches)
  returning id into v_id;
  return v_id;
end;
$$;

-- -----------------------------------------------------------------------------
-- import_stock_batch: one batch, all or nothing.
--   p_rows (1..500): { "medicine_id", "barcode"?, "quantity" }            chosen in the catalog
--                 or { "name", "dci"?, "form"?, "barcode"?, "quantity" }  new medicine (unverified)
--   Sending a batch again (lost answer) changes nothing: { already_applied: true }.
--   A barcode the catalog does not know is kept for this pharmacy only.
-- Errors: import_not_found, import_undone, invalid_batch, import_empty, import_too_many_rows,
--   and with detail 'row N': import_invalid_row, medicine_not_found, invalid_medicine_name,
--   invalid_barcode, invalid_quantity, duplicate_row.
-- -----------------------------------------------------------------------------
create function public.import_stock_batch(p_import_id uuid, p_batch integer, p_rows jsonb)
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
        select id into v_id from public.medicines
        where lower(name) = lower(v_name) and lower(coalesce(form, '')) = lower(coalesce(v_form, ''));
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
-- 3. Undo of the last import
-- -----------------------------------------------------------------------------
create function private.import_undo_days()
returns integer
language sql immutable set search_path = ''
as $$ select 7 $$;

-- The last import that changed something, or null.
create function public.last_stock_import(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  return (
    select jsonb_build_object(
      'id', i.id, 'file_name', i.file_name, 'mode', i.mode, 'created_at', i.created_at, 'undone_at', i.undone_at,
      'complete', cardinality(i.batches_done) = i.batches,
      'added', (select count(*) from public.stock_import_items t where t.import_id = i.id and t.previous_quantity is null),
      'updated', (select count(*) from public.stock_import_items t where t.import_id = i.id and t.previous_quantity is not null),
      'can_undo', i.undone_at is null and i.created_at > now() - make_interval(days => private.import_undo_days()))
    from public.stock_imports i
    where i.pharmacy_id = p_pharmacy_id and cardinality(i.batches_done) > 0
    order by i.created_at desc, i.id
    limit 1
  );
end;
$$;

-- Takes back the quantities of the last import. What was sold (or added) since then is kept:
-- 10 → import 500 → 2 sold → undo = 8. A medicine that was not in the stock list leaves it,
-- and leaves the catalog if this import created it, nobody else uses it and it was not reviewed.
-- The barcodes of the file are forgotten.
-- Returns { restored, removed, changed_since }.
create function public.undo_stock_import(p_import_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_import public.stock_imports;
  v_item public.stock_import_items;
  v_current integer;
  v_restored integer := 0;
  v_removed integer := 0;
  v_changed integer := 0;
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
  if exists (select 1 from public.stock_imports i where i.pharmacy_id = v_import.pharmacy_id
             and i.created_at > v_import.created_at and cardinality(i.batches_done) > 0) then
    raise exception 'import_not_last';
  end if;
  if v_import.created_at <= now() - make_interval(days => private.import_undo_days()) then
    raise exception 'import_too_old';
  end if;

  for v_item in select * from public.stock_import_items where import_id = p_import_id order by medicine_id loop
    select quantity into v_current from public.inventory
    where pharmacy_id = v_import.pharmacy_id and medicine_id = v_item.medicine_id for update;
    -- Taken out of the stock list by the owner since then: it stays out.
    if found then
      if v_current <> v_item.new_quantity then
        v_changed := v_changed + 1;
      end if;
      if v_item.previous_quantity is null then
        delete from public.inventory where pharmacy_id = v_import.pharmacy_id and medicine_id = v_item.medicine_id;
        v_removed := v_removed + 1;
      else
        update public.inventory
        set quantity = least(100000, greatest(0, v_item.previous_quantity + v_current - v_item.new_quantity))
        where pharmacy_id = v_import.pharmacy_id and medicine_id = v_item.medicine_id;
        v_restored := v_restored + 1;
      end if;
    end if;

    if v_item.linked_barcode is not null then
      delete from public.pharmacy_barcodes
      where pharmacy_id = v_import.pharmacy_id and barcode = v_item.linked_barcode and medicine_id = v_item.medicine_id;
    end if;
    if v_item.created_medicine then
      begin
        delete from public.medicines m
        where m.id = v_item.medicine_id and not m.verified
          and not exists (select 1 from public.inventory s where s.medicine_id = m.id)
          and not exists (select 1 from public.reservations r where r.medicine_id = m.id)
          and not exists (select 1 from public.stock_import_items o where o.medicine_id = m.id and o.import_id <> p_import_id);
      exception when foreign_key_violation then
        null; -- used elsewhere: it stays in the catalog
      end;
    end if;
  end loop;

  update public.stock_imports set undone_at = clock_timestamp() where id = p_import_id;
  return jsonb_build_object('restored', v_restored, 'removed', v_removed, 'changed_since', v_changed);
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. Columns confirmed by the owner, per file layout (signature = the header texts)
-- -----------------------------------------------------------------------------
create table public.stock_import_layouts (
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  signature text not null check (length(signature) between 1 and 600),
  columns jsonb not null check (jsonb_typeof(columns) = 'object' and pg_column_size(columns) < 1000),
  updated_at timestamptz not null default now(),
  primary key (pharmacy_id, signature)
);
alter table public.stock_import_layouts enable row level security;
revoke all on public.stock_import_layouts from public, anon, authenticated;

-- { signature: columns, ... }: the app compares them with the first lines of the file.
create function public.get_import_layouts(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  return coalesce((select jsonb_object_agg(signature, columns) from public.stock_import_layouts where pharmacy_id = p_pharmacy_id), '{}');
end;
$$;

-- Keeps the 20 most recent layouts of the pharmacy.
create function public.save_import_layout(p_pharmacy_id uuid, p_signature text, p_columns jsonb)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_signature is null or length(p_signature) not between 1 and 600
     or p_columns is null or jsonb_typeof(p_columns) <> 'object' or pg_column_size(p_columns) >= 1000 then
    raise exception 'invalid_input';
  end if;
  insert into public.stock_import_layouts (pharmacy_id, signature, columns, updated_at)
  values (p_pharmacy_id, p_signature, p_columns, clock_timestamp())
  on conflict (pharmacy_id, signature) do update set columns = excluded.columns, updated_at = excluded.updated_at;
  delete from public.stock_import_layouts
  where pharmacy_id = p_pharmacy_id and signature not in (
    select l.signature from public.stock_import_layouts l where l.pharmacy_id = p_pharmacy_id order by l.updated_at desc limit 20);
end;
$$;

-- -----------------------------------------------------------------------------
-- Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.import_undo_days() from public, anon, authenticated;
revoke all on function
  public.match_import_rows(uuid, jsonb),
  public.start_stock_import(uuid, text, text, integer),
  public.pharmacy_catalog(uuid),
  public.find_pharmacy_medicine(uuid, text),
  public.import_stock_batch(uuid, integer, jsonb),
  public.last_stock_import(uuid),
  public.undo_stock_import(uuid),
  public.get_import_layouts(uuid),
  public.save_import_layout(uuid, text, jsonb)
from public, anon;
grant execute on function
  public.match_import_rows(uuid, jsonb),
  public.start_stock_import(uuid, text, text, integer),
  public.pharmacy_catalog(uuid),
  public.find_pharmacy_medicine(uuid, text),
  public.import_stock_batch(uuid, integer, jsonb),
  public.last_stock_import(uuid),
  public.undo_stock_import(uuid),
  public.get_import_layouts(uuid),
  public.save_import_layout(uuid, text, jsonb)
to authenticated;

notify pgrst, 'reload schema';
