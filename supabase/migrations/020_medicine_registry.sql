-- =============================================================================
-- Dawaï — 020_medicine_registry
-- The national medicine registry (Ministry of Health, one edition a year) becomes the base of the catalog.
--   1. Supervisors (private.admins) and private.is_admin().
--   2. Editions (registry_releases), their lines, the price history; new columns in medicines.
--   3. Supervisor functions: upload by batches → preview → decisions → apply.
--   4. search_medicines: the citizen search runs on the server (no more full catalog in the browser).
--   5. match_import_rows (018): the registry first, and the pack size ("B/30") decides between two boxes.
-- Principles:
--   * The line number changes every year: it only identifies a line inside its edition.
--   * A medicine is recognised by brand + active ingredient + form/pack, cleaned (registry_key).
--   * medicines.id never changes: stock, reservations and barcodes stay attached.
--   * A medicine missing from a new edition is never deleted: registry_status = 'out'.
-- Nothing changes for citizens or pharmacies until a supervisor applies an edition.
-- Run once, as a whole, after 018 (019 may come before or after).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Supervisors
-- -----------------------------------------------------------------------------
create table private.admins (
  user_id uuid primary key references auth.users (id) on delete cascade,
  added_at timestamptz not null default now()
);
alter table private.admins enable row level security;
revoke all on private.admins from public, anon, authenticated;
-- To add a supervisor, from the SQL Editor only:
--   insert into private.admins (user_id) select id from auth.users where email = 'someone@example.com';

create function private.is_admin()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select not private.is_anonymous() and exists (select 1 from private.admins a where a.user_id = (select auth.uid()));
$$;

create function private.assert_admin()
returns void
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not private.is_admin() then
    raise exception 'not_admin';
  end if;
end;
$$;
revoke all on function private.is_admin(), private.assert_admin() from public, anon, authenticated;

-- For the app: show the supervisor pages or not (every function below checks again).
create function public.is_admin()
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.is_admin();
end;
$$;

-- -----------------------------------------------------------------------------
-- 2. Cleaned texts
-- -----------------------------------------------------------------------------

-- Lower case, no accents, single spaces.
create function private.plain(p_text text)
returns text
language sql immutable set search_path = ''
as $$
  select trim(regexp_replace(
    regexp_replace(replace(lower(normalize(replace(coalesce(p_text, ''), chr(160), ' '), NFD)), 'œ', 'oe'), '[\u0300-\u036f]', '', 'g'),
    '\s+', ' ', 'g'));
$$;

-- Replaces 018: abbreviations of the registry ("Gelu", "Sp", "Pde", "PPSB").
create or replace function private.med_word(p_word text)
returns text
language sql immutable set search_path = ''
as $$
  select case
    when p_word in ('cp', 'cps', 'cpr', 'cprs', 'comp', 'comps', 'comprimes', 'tab', 'tabs', 'tablet', 'tablets') then 'comprime'
    when p_word in ('gelules', 'gell', 'glle', 'glles', 'gle', 'gelu', 'gellule', 'gellules', 'caps', 'capsule', 'capsules') then 'gelule'
    when p_word in ('sp', 'sir', 'sirops', 'syrup', 'syr') then 'sirop'
    when p_word in ('susp', 'suspensions') then 'suspension'
    when p_word in ('buv', 'buvables', 'oral', 'orale') then 'buvable'
    when p_word in ('pdr', 'pdre', 'pdres', 'poudres', 'sach', 'sachet', 'sachets', 'sht', 'ppsb', 'pps') then 'poudre'
    when p_word in ('eff', 'efferv', 'effer', 'effervescents') then 'effervescent'
    when p_word in ('sol', 'solutions') then 'solution'
    when p_word in ('inj', 'injectables', 'injection') then 'injectable'
    when p_word in ('amp', 'amps', 'ampoules') then 'ampoule'
    when p_word in ('supp', 'suppo', 'suppos', 'suppositoires') then 'suppositoire'
    when p_word in ('pde', 'pom', 'pomm', 'pommades') then 'pommade'
    when p_word in ('crm', 'cr', 'cremes') then 'creme'
    when p_word in ('coll', 'collyres') then 'collyre'
    when p_word in ('gtte', 'gttes', 'gtt', 'gouttes') then 'goutte'
    when p_word in ('spray', 'aer', 'aeros', 'inhalateur', 'inhal') then 'aerosol'
    when p_word in ('enf', 'enfants', 'ped', 'pediatrique') then 'enfant'
    when p_word in ('ad', 'adultes') then 'adulte'
    when p_word in ('nour', 'nourr', 'nourrissons', 'nrs') then 'nourrisson'
    when p_word in ('vit', 'vitamines') then 'vitamine'
    when p_word in ('ft', 'fte') then 'forte'
    when p_word = 'ovules' then 'ovule'
    when p_word in ('', 'de', 'du', 'des', 'la', 'le', 'les', 'et', 'a', 'en', 'pour', 'ml', 'mg', 'g',
                    'dose', 'doses', 'bt', 'bts', 'bte', 'btes', 'boite', 'boites', 'fl', 'flc', 'flacon', 'tube', 'tb',
                    'plq', 'plaquette', 'pell', 'pellicule', 'pellicules', 'enrobe', 'enrobes', 'enro', 'sec', 'secable', 'secables') then null
    else p_word
  end;
$$;

-- Replaces 018: "10/160/12.5mg" and "10+20mg", and the strength repeated in the brand ("DOLIPRANE 500, Cp 500mg").
create or replace function private.med_tokens(p_text text)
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
  -- "800/160@mg", "10/160/12.5@mg", "10 + 20@mg" → every number in mg
  for i in 1..3 loop
    s := regexp_replace(s, '(\d+(?:\.\d+)?)\s*[/+]\s*(\d+(?:\.\d+)?)@(mg|mcg|ug|gr|g)\M', '\1@\3 \2@\3', 'g');
  end loop;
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
    -- So is a number that repeats the strength ("DOLIPRANE 500, Cp 500mg").
    v_bare := array(select b from unnest(v_bare) b
                    where (b::numeric > 100 or b like '%.%')
                      and not exists (select 1 from unnest(v_doses) d where d ~ ('^' || replace(b, '.', '\.') || '(mg|mcg|ui|%|meq)$')));
  end if;
  return array(select distinct t collate "C" from unnest(v_words || v_doses || v_bare) t order by 1);
end;
$$;

-- The box: {b30} tablets, {v60} ml, {w15} g (tube), {d40} doses. Not in match_key: shown and compared apart.
create function private.med_pack(p_text text)
returns text[]
language plpgsql immutable set search_path = ''
as $$
declare
  s text := private.plain(p_text);
  m text[];
  v text[] := '{}';
begin
  s := regexp_replace(s, '(\d),(\d)', '\1.\2', 'g');
  -- concentrations are not a volume: 125mg/5ml, 4 mg/ml, 0.1mg / 1 ml
  s := regexp_replace(s, '(mg|mcg|ug|µg|gr|g|ui|iu|mui|%)\s*/\s*(\d|1\d|20)?(\.\d+)?\s*ml\M', '\1 ', 'g');
  for m in select regexp_matches(s, '\m(?:b|bt|bts|bte|btes|boite|boites|plq|plaquettes?)\s*[/.]?\s*(?:de\s+)?(\d{1,4})(?:\s*\*\s*(\d{1,3}))?(?![\d.]*\s*(?:mg|ml|g)\M)', 'g') loop
    v := array_append(v, 'b' || m[1]::integer * coalesce(m[2]::integer, 1));
  end loop;
  for m in select regexp_matches(s, '(\d+(?:\.\d+)?)\s*ml\M', 'g') loop
    v := array_append(v, 'v' || trim_scale(m[1]::numeric));
  end loop;
  for m in select regexp_matches(s, '\m(?:t|tb|tubes?)\s*[/.]?\s*(?:de\s+)?(\d+(?:\.\d+)?)\s*gr?\M', 'g') loop
    v := array_append(v, 'w' || trim_scale(m[1]::numeric));
  end loop;
  for m in select regexp_matches(s, '(\d+)\s*doses?\M', 'g') loop
    v := array_append(v, 'd' || m[1]::integer);
  end loop;
  return array(select distinct x collate "C" from unnest(v) x order by 1);
end;
$$;

-- False when both texts give a number of tablets (or ml, g, doses) and they differ.
create function private.packs_fit(p_a text[], p_b text[])
returns boolean
language sql immutable set search_path = ''
as $$
  select not exists (
    select 1 from unnest(p_a) a
    where exists (select 1 from unnest(p_b) b where left(b, 1) = left(a, 1)) and not (a = any (p_b)));
$$;

revoke all on function private.plain(text), private.med_pack(text), private.packs_fit(text[], text[]) from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 3. Tables
-- -----------------------------------------------------------------------------
create table public.registry_releases (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(name) between 2 and 120),
  released_on date not null,
  file_name text check (length(file_name) <= 200),
  total_lines integer not null check (total_lines between 1 and 20000),
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  previewed_at timestamptz,
  applied_at timestamptz
);
create index registry_releases_created_by_idx on public.registry_releases (created_by);
alter table public.registry_releases enable row level security;
revoke all on public.registry_releases from public, anon, authenticated;
-- "Official price · national registry, March 2026" on the medicine page.
grant select (id, name, released_on, applied_at) on public.registry_releases to anon, authenticated;
create policy "registry: applied editions are public" on public.registry_releases
  for select to anon, authenticated using (applied_at is not null);

alter table public.medicines
  add column official_price numeric(12, 2) check (official_price >= 0),  -- MRU, public price
  add column registry_status text check (registry_status in ('in', 'out')), -- null: never in the registry
  add column last_release_id uuid references public.registry_releases (id) on delete set null,
  add column holder text,        -- marketing authorisation holder
  add column monopoly boolean,   -- true: "Monopole" (CAMEC)
  add column registry_key text,  -- cleaned brand | active ingredient | form, as last seen in the registry
  add column search_text text generated always as (private.plain(name || ' ' || coalesce(dci, '') || ' ' || coalesce(form, ''))) stored;
create unique index medicines_registry_key_idx on public.medicines (registry_key);
create index medicines_last_release_idx on public.medicines (last_release_id);
create index medicines_search_idx on public.medicines using gin (search_text extensions.gin_trgm_ops);
-- match_key and match_brand (018) are recomputed with the new functions.
update public.medicines set name = name;

-- Every line of every edition, as published, plus what the preview found.
create table private.registry_lines (
  release_id uuid not null references public.registry_releases (id) on delete cascade,
  n integer not null,
  name text not null check (length(name) between 2 and 200),
  dci text,
  form text,
  foreign_price numeric,
  currency text,
  holder text,
  source text,
  pght numeric,
  camec numeric,
  wholesale_price numeric,
  public_price numeric check (public_price >= 0),
  to_check text,
  key text not null generated always as (private.plain(name) || '|' || private.plain(dci) || '|' || private.plain(form)) stored,
  name_form text not null generated always as (private.plain(name) || '|' || private.plain(form)) stored,
  match_key text generated always as (private.med_key(name || ' ' || coalesce(form, ''))) stored,
  match_brand text generated always as (private.med_brand(name || ' ' || coalesce(form, ''))) stored,
  pack text[] not null generated always as (private.med_pack(name || ' ' || coalesce(form, ''))) stored,
  decision text check (decision in ('accept', 'skip')),
  status text check (status in ('new', 'merged', 'price_changed', 'unchanged', 'returned', 'duplicate', 'review', 'skipped')),
  reason text,
  medicine_id uuid references public.medicines (id) on delete set null,
  previous_price numeric,
  applied boolean not null default false,
  primary key (release_id, n)
);
create index registry_lines_key_idx on private.registry_lines (release_id, key);
create index registry_lines_match_key_idx on private.registry_lines (release_id, match_key);
create index registry_lines_brand_idx on private.registry_lines using gin (match_brand extensions.gin_trgm_ops);
create index registry_lines_medicine_idx on private.registry_lines (medicine_id);

-- Catalog medicines that no line matches: 'left' (were in the registry) or 'unmatched' (never were).
create table private.registry_orphans (
  release_id uuid not null references public.registry_releases (id) on delete cascade,
  medicine_id uuid not null references public.medicines (id) on delete cascade,
  kind text not null check (kind in ('left', 'unmatched')),
  suggestions integer[] not null default '{}',   -- line numbers, best first
  decision text check (decision in ('link', 'separate')),
  line_n integer,
  primary key (release_id, medicine_id),
  check ((decision = 'link') = (line_n is not null) or decision is null and line_n is null)
);
create index registry_orphans_medicine_idx on private.registry_orphans (medicine_id);

-- Official price of a medicine in every edition it appeared in.
create table private.medicine_prices (
  medicine_id uuid not null references public.medicines (id) on delete cascade,
  release_id uuid not null references public.registry_releases (id) on delete cascade,
  public_price numeric(12, 2),
  wholesale_price numeric(12, 2),
  recorded_at timestamptz not null default now(),
  primary key (medicine_id, release_id)
);
create index medicine_prices_release_idx on private.medicine_prices (release_id);

alter table private.registry_lines enable row level security;
alter table private.registry_orphans enable row level security;
alter table private.medicine_prices enable row level security;
revoke all on private.registry_lines, private.registry_orphans, private.medicine_prices from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 4. Upload (supervisor). The file is read in the browser and sent by batches of 500 lines at most.
-- -----------------------------------------------------------------------------
create function public.start_registry_release(p_name text, p_released_on date, p_file_name text, p_total_lines integer)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_name text := private.clean_text(p_name);
  v_id uuid;
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  if v_name is null or length(v_name) not between 2 and 120 then
    raise exception 'invalid_release_name';
  end if;
  if p_released_on is null or p_released_on not between date '2000-01-01' and current_date + 366 then
    raise exception 'invalid_release_date';
  end if;
  if p_total_lines is null or p_total_lines not between 1 and 20000 then
    raise exception 'registry_too_many_lines';
  end if;
  insert into public.registry_releases (name, released_on, file_name, total_lines, created_by)
  values (v_name, p_released_on, left(private.clean_text(p_file_name), 200), p_total_lines, (select auth.uid()))
  returning id into v_id;
  return v_id;
end;
$$;

-- p_lines: objects with the column names of the CSV (n, nom, dci, forme, prix_devise, devise, titulaire,
-- source, pght, camec, prix_grossiste, prix_public_mru, a_verifier). Sending a batch again replaces it.
create function public.upload_registry_lines(p_release_id uuid, p_lines jsonb)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_release public.registry_releases;
  v_bad text;
  v_count integer;
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  select * into v_release from public.registry_releases where id = p_release_id for update;
  if not found then
    raise exception 'release_not_found';
  end if;
  if v_release.applied_at is not null then
    raise exception 'release_applied';
  end if;
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) not between 1 and 500 then
    raise exception 'invalid_batch';
  end if;

  select string_agg(coalesce(e.r ->> 'n', '?'), ', ') into v_bad
  from jsonb_array_elements(p_lines) as e(r)
  where jsonb_typeof(e.r) <> 'object'
     or coalesce(e.r ->> 'n', '') !~ '^\d{1,6}$'
     or length(coalesce(private.clean_text(e.r ->> 'nom'), '')) not between 2 and 200
     or greatest(length(e.r ->> 'dci'), length(e.r ->> 'forme'), length(e.r ->> 'titulaire'), length(e.r ->> 'a_verifier')) > 500
     or exists (select 1 from unnest(array['prix_devise', 'pght', 'camec', 'prix_grossiste', 'prix_public_mru']) as c
                where coalesce(e.r ->> c, '') !~ '^(\d{1,9}(\.\d{1,6})?)?$');
  if v_bad is not null then
    raise exception 'registry_invalid_line' using detail = 'line ' || left(v_bad, 200);
  end if;
  if (select count(distinct (r ->> 'n')::integer) from jsonb_array_elements(p_lines) as r) < jsonb_array_length(p_lines) then
    raise exception 'registry_invalid_line' using detail = 'same number twice';
  end if;

  delete from private.registry_lines
  where release_id = p_release_id and n in (select (r ->> 'n')::integer from jsonb_array_elements(p_lines) as r);
  insert into private.registry_lines (release_id, n, name, dci, form, foreign_price, currency, holder, source, pght, camec,
                                      wholesale_price, public_price, to_check)
  select p_release_id, (r ->> 'n')::integer, private.clean_text(r ->> 'nom'), private.clean_text(r ->> 'dci'), private.clean_text(r ->> 'forme'),
         nullif(r ->> 'prix_devise', '')::numeric, private.clean_text(r ->> 'devise'), private.clean_text(r ->> 'titulaire'),
         private.clean_text(r ->> 'source'), nullif(r ->> 'pght', '')::numeric, nullif(r ->> 'camec', '')::numeric,
         nullif(r ->> 'prix_grossiste', '')::numeric, nullif(r ->> 'prix_public_mru', '')::numeric, private.clean_text(r ->> 'a_verifier')
  from jsonb_array_elements(p_lines) as r;
  update public.registry_releases set previewed_at = null where id = p_release_id;

  select count(*) into v_count from private.registry_lines where release_id = p_release_id;
  return v_count;
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. Matching an edition with the catalog. Writes only in registry_lines and registry_orphans.
-- Status of a line:
--   new            no such medicine in the catalog
--   merged         a catalog medicine that was not from the registry: it keeps its id and becomes official
--   price_changed / unchanged / returned (had left the registry)
--   duplicate      same medicine and price listed again (another laboratory): nothing to do
--   review         needs a decision: reason = duplicate (same name and form, different price or ingredient),
--                  to_check (flagged in the file), no_price, price_jump (more than 3 times up or down)
--   skipped        left aside by the supervisor
-- -----------------------------------------------------------------------------
create function private.match_registry(p_release_id uuid)
returns void
language plpgsql set search_path = ''
as $$
begin
  update private.registry_lines
  set status = case when decision = 'skip' then 'skipped' end, reason = null, medicine_id = null, previous_price = null
  where release_id = p_release_id and not applied;

  -- Same name and form several times in the edition.
  with sets as (
    select name_form, count(distinct (private.plain(dci), public_price)) as variants, min(n) as first_n
    from private.registry_lines
    where release_id = p_release_id and status is distinct from 'skipped'
    group by name_form having count(*) > 1
  )
  update private.registry_lines l
  set status = case when s.variants > 1 and l.decision is null then 'review' when s.variants = 1 and l.n > s.first_n then 'duplicate' end,
      reason = case when s.variants > 1 and l.decision is null then 'duplicate' end
  from sets s
  where l.release_id = p_release_id and not l.applied and l.status is distinct from 'skipped' and l.name_form = s.name_form;

  update private.registry_lines
  set status = 'review', reason = case when to_check is not null then 'to_check' else 'no_price' end
  where release_id = p_release_id and not applied and status is null and decision is null and (to_check is not null or public_price is null);

  -- a. what the supervisor decided
  update private.registry_lines l set medicine_id = o.medicine_id
  from private.registry_orphans o
  where o.release_id = p_release_id and o.decision = 'link' and l.release_id = p_release_id and l.n = o.line_n and not l.applied;

  -- b. same key as in an earlier edition
  update private.registry_lines l set medicine_id = m.id
  from public.medicines m
  where l.release_id = p_release_id and not l.applied and l.medicine_id is null and m.registry_key = l.key
    and not exists (select 1 from private.registry_lines x where x.release_id = p_release_id and x.medicine_id = m.id);

  -- c. same name and form: the ingredient was corrected, or a pharmacy had added it
  update private.registry_lines l set medicine_id = f.id
  from (
    select distinct on (private.plain(m.name) || '|' || private.plain(m.form))
           m.id, private.plain(m.name) || '|' || private.plain(m.form) as name_form
    from public.medicines m
    where not exists (select 1 from private.registry_lines x where x.release_id = p_release_id and x.medicine_id = m.id)
    order by 2, m.registry_status is not null desc, m.verified desc, m.created_at, m.id
  ) f
  where l.release_id = p_release_id and not l.applied and l.medicine_id is null and l.name_form = f.name_form;

  -- d. clearly the same: name, form and strength equal once abbreviations are read, box not different,
  --    and only one possible line for the medicine, one possible medicine for the line
  with free as materialized (
    select m.id, m.match_key, private.med_pack(m.name || ' ' || coalesce(m.form, '')) as pack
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
             order by l.match_key = m.match_key desc,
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

create function private.registry_counts(p_release_id uuid)
returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('total', r.total_lines, 'uploaded', (select count(*) from private.registry_lines where release_id = r.id),
           'applied_at', r.applied_at, 'previewed_at', r.previewed_at,
           'applied', (select count(*) from private.registry_lines where release_id = r.id and applied),
           'left_with_suggestion', (select count(*) from private.registry_orphans where release_id = r.id and kind = 'left' and suggestions <> '{}' and decision is null),
           'unmatched_with_suggestion', (select count(*) from private.registry_orphans where release_id = r.id and kind = 'unmatched' and suggestions <> '{}' and decision is null))
         || (select jsonb_object_agg(k.kind, (select count(*) from private.registry_lines l where l.release_id = r.id and l.status = k.kind))
             from unnest(array['new', 'merged', 'price_changed', 'unchanged', 'returned', 'duplicate', 'review', 'skipped']) as k(kind))
         || (select jsonb_object_agg(k.kind, (select count(*) from private.registry_orphans o where o.release_id = r.id and o.kind = k.kind and o.decision is distinct from 'link'))
             from unnest(array['left', 'unmatched']) as k(kind))
  from public.registry_releases r where r.id = p_release_id;
$$;

-- Compares the edition with the catalog; changes nothing in the catalog. Returns the counts.
create function public.preview_registry_release(p_release_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_release public.registry_releases;
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  select * into v_release from public.registry_releases where id = p_release_id for update;
  if not found then
    raise exception 'release_not_found';
  end if;
  if (select count(*) from private.registry_lines where release_id = p_release_id) <> v_release.total_lines then
    raise exception 'registry_incomplete';
  end if;
  perform private.match_registry(p_release_id);
  update public.registry_releases set previewed_at = now() where id = p_release_id;
  return private.registry_counts(p_release_id);
end;
$$;

-- One list of the preview, by pages.
--   p_kind: a line status, or 'left' / 'unmatched'.  Returns { total, items }.
create function public.registry_preview_items(p_release_id uuid, p_kind text, p_search text default null,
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
        select o.*, m.name, m.dci, m.form, m.official_price, m.verified, cardinality(o.suggestions) > 0 as hint
        from private.registry_orphans o join public.medicines m on m.id = o.medicine_id
        where o.release_id = p_release_id and o.kind = p_kind and m.search_text like v_like
      ),
      page as (select * from found order by hint desc, name, form, medicine_id offset v_offset limit v_limit)
      select jsonb_build_object('total', (select count(*) from found), 'items', coalesce((
        select jsonb_agg(jsonb_build_object('medicine_id', p.medicine_id, 'name', p.name, 'dci', p.dci, 'form', p.form,
                 'price', p.official_price, 'verified', p.verified, 'decision', p.decision, 'line_n', p.line_n,
                 'pharmacies', (select count(*) from public.inventory i where i.medicine_id = p.medicine_id),
                 'suggestions', coalesce((
                   select jsonb_agg(jsonb_build_object('n', l.n, 'name', l.name, 'dci', l.dci, 'form', l.form, 'price', l.public_price) order by s.i)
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
        and private.plain(l.name || ' ' || coalesce(l.dci, '') || ' ' || coalesce(l.form, '')) like v_like
    ),
    page as (select * from found order by n offset v_offset limit v_limit)
    select jsonb_build_object('total', (select count(*) from found), 'items', coalesce((
      select jsonb_agg(jsonb_build_object('n', p.n, 'name', p.name, 'dci', p.dci, 'form', p.form, 'holder', p.holder, 'source', p.source,
               'price', p.public_price, 'previous_price', p.previous_price, 'to_check', p.to_check, 'reason', p.reason,
               'decision', p.decision, 'applied', p.applied,
               'medicine', case when m.id is not null then jsonb_build_object('id', m.id, 'name', m.name, 'form', m.form) end) order by p.n)
      from page p left join public.medicines m on m.id = p.medicine_id), '[]'::jsonb)));
end;
$$;

-- Lines to review: 'accept' (take them as they are), 'skip' (leave them aside), null (undecided again).
-- Accepting one of several lines with the same name and form leaves the others aside.
create function public.decide_registry_lines(p_release_id uuid, p_lines integer[], p_decision text)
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
    group by name_form having count(*) > 1) then
    raise exception 'registry_same_medicine';
  end if;
  update private.registry_lines set decision = p_decision where release_id = p_release_id and n = any (p_lines) and not applied;
  if p_decision = 'accept' then
    update private.registry_lines l set decision = 'skip'
    from private.registry_lines a
    where a.release_id = p_release_id and a.n = any (p_lines)
      and l.release_id = p_release_id and l.name_form = a.name_form and l.n <> a.n and not l.applied;
  end if;
  perform private.match_registry(p_release_id);
  return private.registry_counts(p_release_id);
end;
$$;

-- A medicine of 'left' or 'unmatched': this line (it keeps its id and takes the official data),
-- or 'separate' (p_line_n null): not in the registry. p_undo: undecided again.
create function public.decide_registry_medicine(p_release_id uuid, p_medicine_id uuid, p_line_n integer default null, p_undo boolean default false)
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
  if not exists (select 1 from private.registry_orphans where release_id = p_release_id and medicine_id = p_medicine_id) then
    raise exception 'medicine_not_found';
  end if;
  if not coalesce(p_undo, false) and p_line_n is not null and not exists (
    select 1 from private.registry_lines l
    where l.release_id = p_release_id and l.n = p_line_n and not l.applied and l.status in ('new', 'review') and l.medicine_id is null) then
    raise exception 'registry_line_taken';
  end if;
  update private.registry_orphans
  set decision = case when coalesce(p_undo, false) then null when p_line_n is null then 'separate' else 'link' end,
      line_n = case when coalesce(p_undo, false) then null else p_line_n end
  where release_id = p_release_id and medicine_id = p_medicine_id;
  perform private.match_registry(p_release_id);
  return private.registry_counts(p_release_id);
end;
$$;

-- -----------------------------------------------------------------------------
-- 6. Apply: all or nothing. Undecided lines ('review') are left out; once decided, applying again adds them.
-- -----------------------------------------------------------------------------
create function public.apply_registry_release(p_release_id uuid)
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
                   where o.id <> l.medicine_id and lower(o.name) = lower(l.name) and lower(coalesce(o.form, '')) = lower(coalesce(l.form, ''))) as taken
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
  -- The name and form belong to a medicine matched with another line: to look at.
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

create function public.list_registry_releases()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name, 'released_on', r.released_on, 'file_name', r.file_name,
                                        'created_at', r.created_at) || private.registry_counts(r.id)
                     order by r.released_on desc, r.created_at desc)
    from public.registry_releases r), '[]'::jsonb);
end;
$$;

-- Only an edition that was never applied.
create function public.delete_registry_draft(p_release_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  delete from public.registry_releases where id = p_release_id and applied_at is null;
  if not found then
    raise exception 'release_not_found';
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- 7. Citizen search, on the server. Anonymous citizens need it: no guard (like get_medicine_availability).
-- Every word must be somewhere in the brand, ingredient or form; nothing found → closest brand names (typing errors).
-- available: at least one pharmacy has it (open or not); never a quantity.
-- -----------------------------------------------------------------------------
create function public.search_medicines(p_query text, p_limit integer default 8)
returns table (id uuid, name text, dci text, form text, available boolean)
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
    select m.id, m.name, m.dci, m.form, s.available
    from public.medicines m
    cross join lateral (select exists (select 1 from public.availability a where a.medicine_id = m.id and a.in_stock) as available) s
    where m.verified and m.search_text like all (v_words)
    order by case when starts_with(m.search_text, v_query) then 0
                  when private.plain(m.name) like v_words[1] then 1 else 2 end,
             s.available desc, (m.registry_status is distinct from 'out') desc, m.name, m.form, m.id
    limit v_limit;
  if not found then
    return query
      select m.id, m.name, m.dci, m.form, s.available
      from public.medicines m
      cross join lateral (select extensions.word_similarity(v_query, private.plain(m.name)) as near) w
      cross join lateral (select exists (select 1 from public.availability a where a.medicine_id = m.id and a.in_stock) as available) s
      where m.verified and w.near >= 0.4
      order by w.near desc, s.available desc, m.name, m.form, m.id
      limit v_limit;
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- 8. Stock import (018): the registry first, and the box decides between two lines.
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
-- 9. Rights
-- -----------------------------------------------------------------------------
revoke all on function private.match_registry(uuid), private.registry_counts(uuid) from public, anon, authenticated;
revoke all on function
  public.is_admin(),
  public.start_registry_release(text, date, text, integer),
  public.upload_registry_lines(uuid, jsonb),
  public.preview_registry_release(uuid),
  public.registry_preview_items(uuid, text, text, integer, integer),
  public.decide_registry_lines(uuid, integer[], text),
  public.decide_registry_medicine(uuid, uuid, integer, boolean),
  public.apply_registry_release(uuid),
  public.list_registry_releases(),
  public.delete_registry_draft(uuid),
  public.search_medicines(text, integer) from public, anon;
grant execute on function
  public.is_admin(),
  public.start_registry_release(text, date, text, integer),
  public.upload_registry_lines(uuid, jsonb),
  public.preview_registry_release(uuid),
  public.registry_preview_items(uuid, text, text, integer, integer),
  public.decide_registry_lines(uuid, integer[], text),
  public.decide_registry_medicine(uuid, uuid, integer, boolean),
  public.apply_registry_release(uuid),
  public.list_registry_releases(),
  public.delete_registry_draft(uuid) to authenticated;
grant execute on function public.search_medicines(text, integer) to anon, authenticated;
