-- =============================================================================
-- Dawaï — 045_barcode_dictionary
-- One barcode dictionary shared by ALL pharmacies: code -> medicine of the national registry.
--
-- What existed (006, 018, 020, 026): public.medicines.barcode (unique, reviewed medicines only, set by a supervisor
-- or a registry edition) and public.pharmacy_barcodes (the code a pharmacy linked or imported, private to it).
-- Nothing was shared: every pharmacy had to teach the app the same box again.
--
-- Now (this file):
--   * private.barcode_codes : one row per code (normalized) -> medicine, with a state:
--        suggested (مقترح)            one pharmacy linked it
--        confirmed (مؤكد)             two different pharmacies linked the SAME medicine
--        disputed  (متنازع عليه)       pharmacies linked DIFFERENT medicines; a supervisor decides (/admin/barcodes)
--        official  (مؤكد من المصدر)    the registry, a public database (BDPM) or a supervisor decision; nobody overrides it
--   * private.barcode_votes : one vote per (code, pharmacy) = the medicine that pharmacy pinned. Count = « pharmacies who pinned it ».
--   * private.barcode_log   : every link, confirmation, change, status change, supervisor correction.
--   * The code is normalized on the server (private.normalize_barcode: GS1 « 01 » + GTIN-14 -> GTIN, leading zeros,
--     UPC-A -> EAN-13, spaces, case) and the same rule is applied by the browser (web/src/sell/scan.ts).
--   * Only the team of a pharmacy (owner, co-owner, worker, with paid access) writes; a viewer, a citizen, an anonymous
--     session cannot. A citizen only READS confirmed / official codes (find_medicine_by_barcode).
--   * Everything legacy keeps working: medicines.barcode and pharmacy_barcodes are migrated into the dictionary (official
--     / votes), a trigger on pharmacy_barcodes feeds every legacy writer (link_barcode, imports) into the votes, and
--     sell_medicine, find_pharmacy_medicine, match_import_rows, merge_medicine look the dictionary up first.
--
-- Run once, as a whole, after 044. Then supabase/tests/045_barcode_dictionary_test.sql.
-- Optional, afterwards: supabase/manual/barcodes_seed_bdpm.sql (French public database, high-confidence matches only).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Normalization (the one rule; the browser mirrors it)
-- -----------------------------------------------------------------------------
create function private.normalize_barcode(p_raw text)
returns text
language plpgsql immutable set search_path = ''
as $$
declare
  v text := coalesce(p_raw, '');
begin
  v := replace(v, chr(29), '');                       -- GS1 group separator
  v := regexp_replace(v, '\s', '', 'g');
  v := regexp_replace(v, '^\][A-Za-z][0-9]', '');     -- symbology identifier (]d2 …)
  v := replace(replace(v, '(', ''), ')', '');         -- (01)0340… written with brackets
  if v ~ '^01[0-9]{14}' then                          -- GS1 element string: AI 01 + GTIN-14 (the rest is expiry, batch …)
    v := substr(v, 3, 14);
  end if;
  if v ~ '^[0-9]+$' then
    if length(v) = 14 and left(v, 1) = '0' then
      v := substr(v, 2);                              -- GTIN-14 with a leading 0 = the EAN-13 under the bars (CIP13)
    elsif length(v) = 12 then
      v := '0' || v;                                  -- UPC-A = EAN-13 with a leading 0
    end if;
  end if;
  v := upper(v);
  if v !~ '^[0-9A-Z-]{4,64}$' then
    return null;
  end if;
  return v;
end;
$$;

-- -----------------------------------------------------------------------------
-- 2. Tables
-- -----------------------------------------------------------------------------
create table private.barcode_codes (
  code text primary key check (code ~ '^[0-9A-Z-]{4,64}$'),
  medicine_id uuid not null references public.medicines (id) on delete cascade,   -- disputed: the leading candidate
  status text not null check (status in ('suggested', 'confirmed', 'disputed', 'official')),
  source text not null default 'pharmacy' check (source in ('pharmacy', 'registry', 'bdpm', 'admin')),
  linked_by uuid references auth.users (id) on delete set null,                   -- who linked it first
  linked_pharmacy_id uuid references public.pharmacies (id) on delete set null,
  linked_at timestamptz not null default now(),
  confirmed_at timestamptz,
  decided_by uuid references auth.users (id) on delete set null,                  -- supervisor decision
  decided_at timestamptz,
  note text check (length(note) <= 300),
  updated_at timestamptz not null default now()
);
create index barcode_codes_status_idx on private.barcode_codes (status, updated_at desc);
create index barcode_codes_medicine_idx on private.barcode_codes (medicine_id);
create index barcode_codes_linked_by_idx on private.barcode_codes (linked_by) where linked_by is not null;
create index barcode_codes_linked_pharmacy_idx on private.barcode_codes (linked_pharmacy_id) where linked_pharmacy_id is not null;
create index barcode_codes_decided_by_idx on private.barcode_codes (decided_by) where decided_by is not null;
alter table private.barcode_codes enable row level security;
revoke all on private.barcode_codes from public, anon, authenticated;

create table private.barcode_votes (
  code text not null references private.barcode_codes (code) on delete cascade,
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  medicine_id uuid not null references public.medicines (id) on delete cascade,
  user_id uuid references auth.users (id) on delete set null,
  at timestamptz not null default now(),
  primary key (code, pharmacy_id)
);
create index barcode_votes_medicine_idx on private.barcode_votes (medicine_id);
create index barcode_votes_pharmacy_idx on private.barcode_votes (pharmacy_id);
create index barcode_votes_user_idx on private.barcode_votes (user_id) where user_id is not null;
alter table private.barcode_votes enable row level security;
revoke all on private.barcode_votes from public, anon, authenticated;

create table private.barcode_log (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  code text not null,
  action text not null,        -- link | confirm | change | status | admin_set | admin_delete | seed
  actor_id uuid,
  pharmacy_id uuid,
  medicine_id uuid,
  details jsonb not null default '{}'
);
create index barcode_log_code_idx on private.barcode_log (code, at desc);
create index barcode_log_pharmacy_idx on private.barcode_log (pharmacy_id, at desc) where pharmacy_id is not null;
alter table private.barcode_log enable row level security;
revoke all on private.barcode_log from public, anon, authenticated;

create function private.barcode_log_add(p_code text, p_action text, p_pharmacy_id uuid, p_medicine_id uuid, p_details jsonb default '{}')
returns void
language sql security definer set search_path = ''
as $$
  insert into private.barcode_log (code, action, actor_id, pharmacy_id, medicine_id, details)
  values (p_code, p_action, (select auth.uid()), p_pharmacy_id, p_medicine_id, coalesce(p_details, '{}'));
$$;

-- -----------------------------------------------------------------------------
-- 3. The state of a code, from its votes
-- -----------------------------------------------------------------------------
create function private.barcode_recompute(p_code text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_row private.barcode_codes;
  v_top uuid;
  v_top_n integer;
  v_kinds integer;
  v_status text;
begin
  select * into v_row from private.barcode_codes where code = p_code for update;
  if not found or v_row.status = 'official' then
    return;                                            -- official: only a supervisor changes it
  end if;
  select count(distinct medicine_id) into v_kinds from private.barcode_votes where code = p_code;
  if v_kinds = 0 then
    delete from private.barcode_codes where code = p_code;
    return;
  end if;
  select v.medicine_id, count(*) into v_top, v_top_n
  from private.barcode_votes v where v.code = p_code
  group by v.medicine_id order by count(*) desc, min(v.at) limit 1;
  v_status := case when v_kinds >= 2 then 'disputed' when v_top_n >= 2 then 'confirmed' else 'suggested' end;
  update private.barcode_codes
  set medicine_id = v_top, status = v_status, updated_at = now(),
      confirmed_at = case when v_status = 'confirmed' then coalesce(confirmed_at, now()) else confirmed_at end
  where code = p_code;
  if v_row.status is distinct from v_status then
    perform private.barcode_log_add(p_code, 'status', null, v_top, jsonb_build_object('from', v_row.status, 'to', v_status));
  end if;
end;
$$;

-- A pharmacy pins a medicine on a code (« this is it » / « no, another medicine » is the same call).
-- p_strict false: used by the legacy trigger, never raises (an official code just ignores the vote).
create function private.barcode_cast_vote(p_pharmacy_id uuid, p_code text, p_medicine_id uuid, p_user uuid, p_strict boolean default true)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_code text := private.normalize_barcode(p_code);
  v_row private.barcode_codes;
  v_prev uuid;
  v_action text;
  v_n integer;
begin
  if v_code is null then
    if p_strict then raise exception 'invalid_barcode'; end if;
    return null;
  end if;
  select * into v_row from private.barcode_codes where code = v_code for update;
  if found and v_row.status = 'official' then
    if v_row.medicine_id = p_medicine_id then
      return jsonb_build_object('code', v_code, 'status', 'official', 'medicine_id', v_row.medicine_id);
    end if;
    if p_strict then raise exception 'barcode_official'; end if;
    return null;
  end if;
  if not found then
    insert into private.barcode_codes (code, medicine_id, status, source, linked_by, linked_pharmacy_id)
    values (v_code, p_medicine_id, 'suggested', 'pharmacy', p_user, p_pharmacy_id)
    on conflict (code) do nothing;
  end if;
  select medicine_id into v_prev from private.barcode_votes where code = v_code and pharmacy_id = p_pharmacy_id;
  if v_prev is not distinct from p_medicine_id then
    v_action := null;                                  -- same vote again: nothing to write
  elsif v_prev is not null then
    v_action := 'change';
  elsif exists (select 1 from private.barcode_votes where code = v_code and medicine_id = p_medicine_id) then
    v_action := 'confirm';
  else
    v_action := 'link';
  end if;
  if v_action is not null then
    insert into private.barcode_votes (code, pharmacy_id, medicine_id, user_id)
    values (v_code, p_pharmacy_id, p_medicine_id, p_user)
    on conflict (code, pharmacy_id) do update set medicine_id = excluded.medicine_id, user_id = excluded.user_id, at = now();
    perform private.barcode_log_add(v_code, v_action, p_pharmacy_id, p_medicine_id,
      case when v_prev is null then '{}'::jsonb else jsonb_build_object('before', v_prev) end);
    perform private.barcode_recompute(v_code);
  end if;
  select * into v_row from private.barcode_codes where code = v_code;
  select count(*) into v_n from private.barcode_votes where code = v_code and medicine_id = v_row.medicine_id;
  return jsonb_build_object('code', v_code, 'status', v_row.status, 'medicine_id', v_row.medicine_id, 'pharmacies', v_n);
end;
$$;

-- The medicine a pharmacy gets when it scans this code WITHOUT being asked anything: official / confirmed, or its own pin.
create function private.barcode_medicine(p_pharmacy_id uuid, p_code text)
returns uuid
language sql stable security definer set search_path = ''
as $$
  select case when c.status in ('official', 'confirmed') then c.medicine_id
              else (select v.medicine_id from private.barcode_votes v where v.code = c.code and v.pharmacy_id = p_pharmacy_id) end
  from private.barcode_codes c
  where c.code = private.normalize_barcode(p_code);
$$;

-- -----------------------------------------------------------------------------
-- 4. What the scanning pharmacy is shown
-- -----------------------------------------------------------------------------
create function private.medicine_card(p_medicine_id uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object('id', m.id, 'name', m.name, 'dci', m.dci, 'form', m.form, 'holder', m.holder)
  from public.medicines m where m.id = p_medicine_id;
$$;

-- state: official | confirmed (opens at once) | mine (this pharmacy pinned it: opens) | suggested (another pharmacy's
-- proposal: ask « yes, this is it / no, another medicine ») | disputed (several candidates: ask « what is this medicine? »)
-- | unknown (ask « what is this medicine? »).
create function private.resolve_barcode(p_pharmacy_id uuid, p_code text)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_code text := private.normalize_barcode(p_code);
  v_row private.barcode_codes;
  v_mine uuid;
  v_med public.medicines;
  v_id uuid;
  v_state text;
  v_n integer;
begin
  perform private.assert_can_write(p_pharmacy_id);
  if v_code is null then
    raise exception 'invalid_barcode';
  end if;
  select * into v_row from private.barcode_codes where code = v_code;
  if not found then
    return jsonb_build_object('code', v_code, 'state', 'unknown');
  end if;
  select medicine_id into v_mine from private.barcode_votes where code = v_code and pharmacy_id = p_pharmacy_id;
  if v_row.status in ('official', 'confirmed') then
    v_state := v_row.status; v_id := v_row.medicine_id;
  elsif v_mine is not null then
    v_state := 'mine'; v_id := v_mine;
  elsif v_row.status = 'suggested' then
    v_state := 'suggested'; v_id := v_row.medicine_id;
  else
    v_state := 'disputed'; v_id := null;
  end if;
  if v_id is not null then
    select * into v_med from public.medicines where id = v_id;
    if not found or not private.medicine_visible(v_med, p_pharmacy_id) then
      return jsonb_build_object('code', v_code, 'state', 'unknown');   -- hidden by a supervisor: ask again
    end if;
    select count(*) into v_n from private.barcode_votes where code = v_code and medicine_id = v_id;
    return jsonb_build_object('code', v_code, 'state', v_state, 'status', v_row.status, 'medicine', private.medicine_card(v_id),
                              'pharmacies', v_n, 'linked_at', v_row.linked_at);
  end if;
  return jsonb_build_object('code', v_code, 'state', 'disputed', 'status', 'disputed',
    'candidates', coalesce((
      select jsonb_agg(private.medicine_card(c.medicine_id) || jsonb_build_object('pharmacies', c.n) order by c.n desc, c.first_at)
      from (select v.medicine_id, count(*) as n, min(v.at) as first_at
            from private.barcode_votes v join public.medicines m on m.id = v.medicine_id
            where v.code = v_code and private.medicine_visible(m, p_pharmacy_id)
            group by v.medicine_id) c), '[]'::jsonb));
end;
$$;

create function private.set_barcode_link(p_pharmacy_id uuid, p_code text, p_medicine_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_med public.medicines;
begin
  perform private.assert_can_write(p_pharmacy_id);
  if private.normalize_barcode(p_code) is null then
    raise exception 'invalid_barcode';
  end if;
  select * into v_med from public.medicines where id = p_medicine_id;
  if not found or not private.medicine_visible(v_med, p_pharmacy_id) then
    raise exception 'medicine_not_found';
  end if;
  if (select count(*) from private.barcode_log
      where pharmacy_id = p_pharmacy_id and action in ('link', 'confirm', 'change') and at > now() - interval '24 hours') >= 300 then
    raise exception 'daily_limit_reached';
  end if;
  return private.barcode_cast_vote(p_pharmacy_id, p_code, p_medicine_id, (select auth.uid()));
end;
$$;

-- Citizen: the medicine of a code, only when the code is confirmed or official (never a lone suggestion).
create function private.find_medicine_by_barcode(p_code text)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select private.medicine_card(m.id)
  from private.barcode_codes c join public.medicines m on m.id = c.medicine_id
  where c.code = private.normalize_barcode(p_code) and c.status in ('official', 'confirmed') and m.hidden_at is null;
$$;

-- -----------------------------------------------------------------------------
-- 5. Existing data goes in the dictionary
-- -----------------------------------------------------------------------------
-- medicines.barcode (reviewed catalog) -> official; two medicines whose codes normalize to the same value: the first wins.
insert into private.barcode_codes (code, medicine_id, status, source, linked_at)
select distinct on (private.normalize_barcode(m.barcode)) private.normalize_barcode(m.barcode), m.id, 'official', 'registry', coalesce(m.created_at, now())
from public.medicines m
where m.barcode is not null and private.normalize_barcode(m.barcode) is not null
order by private.normalize_barcode(m.barcode), m.created_at, m.id
on conflict (code) do nothing;

-- pharmacy_barcodes -> one vote per pharmacy (official codes ignore them).
do $seed$
declare
  r record;
begin
  for r in select b.pharmacy_id, b.barcode, b.medicine_id from public.pharmacy_barcodes b order by b.pharmacy_id, b.barcode loop
    perform private.barcode_cast_vote(r.pharmacy_id, r.barcode, r.medicine_id, null, false);
  end loop;
end
$seed$;

-- From now on every legacy writer (link_barcode, imports, add_medicine) feeds the votes.
create function private.barcode_vote_from_legacy()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.barcode_cast_vote(new.pharmacy_id, new.barcode, new.medicine_id, (select auth.uid()), false);
  return new;
end;
$$;
create trigger pharmacy_barcodes_to_votes
  after insert or update of medicine_id on public.pharmacy_barcodes
  for each row execute function private.barcode_vote_from_legacy();

-- A link undone in the old table (undo of an import, review) takes the pharmacy's vote with it.
create function private.barcode_vote_from_legacy_delete()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_code text := private.normalize_barcode(old.barcode);
begin
  if v_code is not null then
    delete from private.barcode_votes where code = v_code and pharmacy_id = old.pharmacy_id and medicine_id = old.medicine_id;
    perform private.barcode_recompute(v_code);
  end if;
  return old;
end;
$$;
create trigger pharmacy_barcodes_delete_votes
  after delete on public.pharmacy_barcodes
  for each row execute function private.barcode_vote_from_legacy_delete();

-- The shared barcode of a reviewed medicine (registry edition, supervisor review) is « official »; removing it removes
-- the dictionary row unless a supervisor decided that code in the dictionary itself.
create function private.barcode_official_from_medicine()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_code text;
begin
  if tg_op = 'UPDATE' and old.barcode is not null and old.barcode is distinct from new.barcode then
    v_code := private.normalize_barcode(old.barcode);
    if v_code is not null then
      delete from private.barcode_codes where code = v_code and source = 'registry' and medicine_id = old.id;
    end if;
  end if;
  v_code := private.normalize_barcode(new.barcode);
  if v_code is not null then
    insert into private.barcode_codes (code, medicine_id, status, source)
    values (v_code, new.id, 'official', 'registry')
    on conflict (code) do update
      set medicine_id = excluded.medicine_id, status = 'official', source = 'registry', updated_at = now()
      where private.barcode_codes.source <> 'admin';
  end if;
  return new;
end;
$$;
create trigger medicines_barcode_to_dictionary_ins
  after insert on public.medicines
  for each row when (new.barcode is not null)
  execute function private.barcode_official_from_medicine();
create trigger medicines_barcode_to_dictionary_upd
  after update of barcode on public.medicines
  for each row when (old.barcode is distinct from new.barcode)
  execute function private.barcode_official_from_medicine();

-- -----------------------------------------------------------------------------
-- 6. Patch the functions that read a barcode (text of the live definition)
-- -----------------------------------------------------------------------------
do $patch$
declare
  v_def text;
  v_new text;
begin
  -- Sale by barcode.
  v_def := pg_get_functiondef('private.sell_medicine(uuid,text,integer,uuid)'::regprocedure);
  v_new := replace(v_def,
    '    select * into v_medicine from public.medicines where barcode = v_barcode;
    if not found then
      select m.* into v_medicine',
    '    select m.* into v_medicine from public.medicines m where m.id = private.barcode_medicine(p_pharmacy_id, v_barcode);
    if not found then
      select * into v_medicine from public.medicines where barcode = v_barcode;
    end if;
    if not found then
      select m.* into v_medicine');
  if v_new = v_def then raise exception 'patch 045: sell_medicine not changed'; end if;
  execute v_new;

  -- Stock / batch screens: find the medicine of a scanned code in this pharmacy.
  v_def := pg_get_functiondef('public.find_pharmacy_medicine(uuid,text)'::regprocedure);
  v_new := replace(v_def,
    'where m.barcode = v_barcode
       or m.id = (select b.medicine_id',
    'where m.barcode = v_barcode
       or m.id = private.barcode_medicine(p_pharmacy_id, v_barcode)
       or m.id = (select b.medicine_id');
  if v_new = v_def then raise exception 'patch 045: find_pharmacy_medicine (where) not changed'; end if;
  v_def := v_new;
  v_new := replace(v_def, 'order by (m.barcode = v_barcode) is true desc',
    'order by (m.id = private.barcode_medicine(p_pharmacy_id, v_barcode)) is true desc, (m.barcode = v_barcode) is true desc');
  if v_new = v_def then raise exception 'patch 045: find_pharmacy_medicine (order) not changed'; end if;
  execute v_new;

  -- Import: a code known by the dictionary matches its medicine.
  v_def := pg_get_functiondef('public.match_import_rows(uuid,jsonb)'::regprocedure);
  v_new := replace(v_def,
    '(select b.medicine_id from public.pharmacy_barcodes b where b.pharmacy_id = p_pharmacy_id and b.barcode = q.barcode)) as medicine_id',
    '(select b.medicine_id from public.pharmacy_barcodes b where b.pharmacy_id = p_pharmacy_id and b.barcode = q.barcode),
          private.barcode_medicine(p_pharmacy_id, q.barcode)) as medicine_id');
  if v_new = v_def then raise exception 'patch 045: match_import_rows not changed'; end if;
  execute v_new;

  -- Merge of two medicines (supervisor): the dictionary follows.
  v_def := pg_get_functiondef('public.merge_medicine(uuid,uuid)'::regprocedure);
  v_new := replace(v_def,
    '  update public.pharmacy_barcodes set medicine_id = p_into_id where medicine_id = p_medicine_id;',
    '  update private.barcode_votes v set medicine_id = p_into_id where v.medicine_id = p_medicine_id
    and not exists (select 1 from private.barcode_votes x where x.code = v.code and x.pharmacy_id = v.pharmacy_id and x.medicine_id = p_into_id);
  delete from private.barcode_votes where medicine_id = p_medicine_id;
  update private.barcode_codes set medicine_id = p_into_id where medicine_id = p_medicine_id;
  perform private.barcode_recompute(c.code) from private.barcode_codes c where c.medicine_id = p_into_id and c.status <> ''official'';
  update public.pharmacy_barcodes set medicine_id = p_into_id where medicine_id = p_medicine_id;');
  if v_new = v_def then raise exception 'patch 045: merge_medicine not changed'; end if;
  execute v_new;
end
$patch$;

-- -----------------------------------------------------------------------------
-- 7. Supervisor: /admin/barcodes
-- -----------------------------------------------------------------------------
create function private.admin_barcode_counts()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_admin();
  return jsonb_build_object(
    'suggested', (select count(*) from private.barcode_codes where status = 'suggested'),
    'confirmed', (select count(*) from private.barcode_codes where status = 'confirmed'),
    'disputed', (select count(*) from private.barcode_codes where status = 'disputed'),
    'official', (select count(*) from private.barcode_codes where status = 'official'));
end;
$$;

create function private.admin_barcodes(p_status text default null, p_query text default null, p_limit integer default 50, p_offset integer default 0)
returns table (
  code text, status text, source text, medicine_id uuid, medicine_name text, medicine_form text,
  pharmacies integer, first_pharmacy text, linked_at timestamptz, candidates integer, total_count bigint)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_q text := nullif(trim(coalesce(p_query, '')), '');
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 200);
begin
  perform private.assert_admin();
  if p_status is not null and p_status not in ('suggested', 'confirmed', 'disputed', 'official') then
    raise exception 'invalid_status';
  end if;
  return query
    select c.code, c.status, c.source, c.medicine_id, m.name, m.form,
           (select count(*)::integer from private.barcode_votes v where v.code = c.code and v.medicine_id = c.medicine_id),
           (select p.name from public.pharmacies p where p.id = c.linked_pharmacy_id),
           c.linked_at,
           (select count(distinct v.medicine_id)::integer from private.barcode_votes v where v.code = c.code),
           count(*) over ()
    from private.barcode_codes c join public.medicines m on m.id = c.medicine_id
    where (p_status is null or c.status = p_status)
      and (v_q is null or c.code like '%' || upper(replace(v_q, ' ', '')) || '%' or private.plain(m.name) like '%' || private.plain(v_q) || '%')
    order by (c.status = 'disputed') desc, (c.status = 'suggested') desc, c.updated_at desc, c.code
    limit v_limit offset greatest(coalesce(p_offset, 0), 0);
end;
$$;

create function private.admin_barcode_detail(p_code text)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_code text := private.normalize_barcode(p_code);
  v_row private.barcode_codes;
begin
  perform private.assert_admin();
  select * into v_row from private.barcode_codes where code = v_code;
  if not found then
    raise exception 'barcode_not_found';
  end if;
  return jsonb_build_object(
    'code', v_row.code, 'status', v_row.status, 'source', v_row.source, 'linked_at', v_row.linked_at, 'confirmed_at', v_row.confirmed_at,
    'decided_at', v_row.decided_at, 'note', v_row.note,
    'linked_by', (select coalesce(nullif(full_name, ''), email) from public.profiles where id = v_row.linked_by),
    'decided_by', (select coalesce(nullif(full_name, ''), email) from public.profiles where id = v_row.decided_by),
    'medicine', private.medicine_card(v_row.medicine_id),
    'votes', coalesce((
      select jsonb_agg(jsonb_build_object('pharmacy_id', v.pharmacy_id, 'pharmacy', p.name, 'quartier', p.quartier, 'at', v.at,
                                          'medicine', private.medicine_card(v.medicine_id)) order by v.at)
      from private.barcode_votes v join public.pharmacies p on p.id = v.pharmacy_id where v.code = v_code), '[]'::jsonb),
    'log', coalesce((
      select jsonb_agg(jsonb_build_object('at', l.at, 'action', l.action, 'pharmacy', (select name from public.pharmacies where id = l.pharmacy_id),
                                          'medicine', (select name from public.medicines where id = l.medicine_id),
                                          'actor', (select coalesce(nullif(full_name, ''), email) from public.profiles where id = l.actor_id),
                                          'details', l.details) order by l.at desc)
      from (select * from private.barcode_log where code = v_code order by at desc limit 30) l), '[]'::jsonb));
end;
$$;

-- A supervisor corrects or decides a code: it becomes « official » (source admin) and nobody overrides it.
create function private.admin_set_barcode(p_code text, p_medicine_id uuid, p_note text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_code text := private.normalize_barcode(p_code);
  v_note text := nullif(left(trim(coalesce(p_note, '')), 300), '');
  v_name text;
begin
  perform private.assert_admin();
  if v_code is null then
    raise exception 'invalid_barcode';
  end if;
  select name into v_name from public.medicines where id = p_medicine_id;
  if not found then
    raise exception 'medicine_not_found';
  end if;
  insert into private.barcode_codes (code, medicine_id, status, source, decided_by, decided_at, note)
  values (v_code, p_medicine_id, 'official', 'admin', (select auth.uid()), now(), v_note)
  on conflict (code) do update
    set medicine_id = excluded.medicine_id, status = 'official', source = 'admin', decided_by = excluded.decided_by,
        decided_at = excluded.decided_at, note = excluded.note, updated_at = now();
  -- Legacy places must not contradict the decision.
  update public.medicines set barcode = null where barcode is not null and id <> p_medicine_id and private.normalize_barcode(barcode) = v_code;
  delete from public.pharmacy_barcodes where medicine_id <> p_medicine_id and private.normalize_barcode(barcode) = v_code;
  perform private.barcode_log_add(v_code, 'admin_set', null, p_medicine_id, jsonb_build_object('note', v_note));
  perform private.log_admin('barcode_set', null, v_code, jsonb_build_object('medicine', v_name, 'note', v_note));
end;
$$;

create function private.admin_delete_barcode(p_code text, p_note text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_code text := private.normalize_barcode(p_code);
  v_note text := nullif(left(trim(coalesce(p_note, '')), 300), '');
  v_row private.barcode_codes;
begin
  perform private.assert_admin();
  select * into v_row from private.barcode_codes where code = v_code for update;
  if not found then
    raise exception 'barcode_not_found';
  end if;
  delete from private.barcode_codes where code = v_code;     -- the votes go with it
  update public.medicines set barcode = null where barcode is not null and private.normalize_barcode(barcode) = v_code;
  delete from public.pharmacy_barcodes where private.normalize_barcode(barcode) = v_code;
  perform private.barcode_log_add(v_code, 'admin_delete', null, v_row.medicine_id, jsonb_build_object('note', v_note, 'status', v_row.status));
  perform private.log_admin('barcode_delete', null, v_code, jsonb_build_object('status', v_row.status, 'note', v_note));
end;
$$;

-- -----------------------------------------------------------------------------
-- 8. Public wrappers
-- -----------------------------------------------------------------------------
create function public.resolve_barcode(p_pharmacy_id uuid, p_code text)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.resolve_barcode(p_pharmacy_id, p_code); end; $$;

create function public.set_barcode_link(p_pharmacy_id uuid, p_code text, p_medicine_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.set_barcode_link(p_pharmacy_id, p_code, p_medicine_id); end; $$;

-- Citizen (anonymous session included): a code that is confirmed or official.
create function public.find_medicine_by_barcode(p_code text)
returns jsonb
language sql stable security definer set search_path = ''
as $$ select private.find_medicine_by_barcode(p_code) $$;

create function public.admin_barcode_counts()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.admin_barcode_counts(); end; $$;

create function public.admin_barcodes(p_status text default null, p_query text default null, p_limit integer default 50, p_offset integer default 0)
returns table (
  code text, status text, source text, medicine_id uuid, medicine_name text, medicine_form text,
  pharmacies integer, first_pharmacy text, linked_at timestamptz, candidates integer, total_count bigint)
language plpgsql stable security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return query select * from private.admin_barcodes(p_status, p_query, p_limit, p_offset); end; $$;

create function public.admin_barcode_detail(p_code text)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.admin_barcode_detail(p_code); end; $$;

create function public.admin_set_barcode(p_code text, p_medicine_id uuid, p_note text default null)
returns void
language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); perform private.admin_set_barcode(p_code, p_medicine_id, p_note); end; $$;

create function public.admin_delete_barcode(p_code text, p_note text default null)
returns void
language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); perform private.admin_delete_barcode(p_code, p_note); end; $$;

-- -----------------------------------------------------------------------------
-- 9. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.normalize_barcode(text), private.barcode_log_add(text, text, uuid, uuid, jsonb),
  private.barcode_recompute(text), private.barcode_cast_vote(uuid, text, uuid, uuid, boolean), private.barcode_medicine(uuid, text),
  private.medicine_card(uuid), private.resolve_barcode(uuid, text), private.set_barcode_link(uuid, text, uuid),
  private.find_medicine_by_barcode(text), private.barcode_vote_from_legacy(), private.barcode_vote_from_legacy_delete(),
  private.barcode_official_from_medicine(),
  private.admin_barcode_counts(), private.admin_barcodes(text, text, integer, integer), private.admin_barcode_detail(text),
  private.admin_set_barcode(text, uuid, text), private.admin_delete_barcode(text, text) from public, anon, authenticated;
revoke all on function public.resolve_barcode(uuid, text), public.set_barcode_link(uuid, text, uuid), public.find_medicine_by_barcode(text),
  public.admin_barcode_counts(), public.admin_barcodes(text, text, integer, integer), public.admin_barcode_detail(text),
  public.admin_set_barcode(text, uuid, text), public.admin_delete_barcode(text, text) from public, anon;
grant execute on function public.resolve_barcode(uuid, text), public.set_barcode_link(uuid, text, uuid),
  public.admin_barcode_counts(), public.admin_barcodes(text, text, integer, integer), public.admin_barcode_detail(text),
  public.admin_set_barcode(text, uuid, text), public.admin_delete_barcode(text, text) to authenticated;
-- The citizen reads confirmed codes: anonymous sessions have the « authenticated » role in Supabase; anon too for safety.
grant execute on function public.find_medicine_by_barcode(text) to anon, authenticated;

notify pgrst, 'reload schema';

-- Check (read once): how the existing codes were sorted.
select c.status, c.source, count(*) as codes
from private.barcode_codes c
group by c.status, c.source
order by c.status, c.source;
