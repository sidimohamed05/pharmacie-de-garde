-- =============================================================================
-- Dawaï — 026_pharmacy_medicines
-- A medicine added by a pharmacy (not in the national registry) is shown to citizens AT ONCE.
-- The review comes after, not before: a supervisor can hide it or merge it into a registry medicine.
--
--   * medicines.source: 'registry' (the national registry and the reviewed catalog) or 'pharmacy'
--     (added by a pharmacy, by hand or by a file import, not reviewed). Computed from `verified`
--     (018): approve_medicine (018) and the registry (020/021) still turn a medicine into 'registry'.
--   * A 'pharmacy' medicine never has an official price, and never changes a registry medicine:
--     add_medicine only creates new rows, its barcode stays in the pharmacy (pharmacy_barcodes, 018).
--   * Visible to citizens: search, medicine page, availability, map. Visible to every pharmacy:
--     catalog of « Add a medicine », import suggestions; another pharmacy uses it instead of a copy.
--   * Duplicates: similar_medicines(pharmacy, name, form) (pg_trgm, registry and pharmacy medicines)
--     is called by « Add a medicine » before creating: « Did you mean…? ».
--   * At most 50 medicines added by hand per pharmacy in 24 hours (daily_limit_reached).
--     A file import is not counted (owner only, can be undone for 7 days, see 018).
--   * Supervisors (private.admins, 020): list of pharmacy medicines, hide / show again, merge into a
--     registry medicine (stock, barcodes and reservations move, then the copy is deleted). Journal (023).
--   * Hidden: gone for citizens and for the other pharmacies; still in the stock of the pharmacies
--     that have it (they sell it as before).
--
-- Works with or without the national registry applied (/admin/registry): only columns of 018–021 are used.
-- Run once, as a whole, after 025. Then supabase/tests/026_pharmacy_medicines_test.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Columns
-- -----------------------------------------------------------------------------
alter table public.medicines
  add column source text generated always as (case when verified then 'registry' else 'pharmacy' end) stored,
  add column hidden_at timestamptz,
  add column hidden_by uuid references auth.users (id) on delete set null;
create index medicines_pharmacy_source_idx on public.medicines (created_at desc) where not verified;
create index medicines_hidden_by_idx on public.medicines (hidden_by) where hidden_by is not null;

-- Clients read `source`; hidden_at and hidden_by stay on the server.
grant select (source) on public.medicines to anon, authenticated;

-- A registry medicine is never hidden; a pharmacy medicine never has an official price.
create function private.medicines_source_rules()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  if new.verified then
    new.hidden_at := null;
    new.hidden_by := null;
  else
    new.official_price := null;
  end if;
  return new;
end;
$$;
create trigger medicines_source_rules
  before insert or update on public.medicines
  for each row execute function private.medicines_source_rules();

-- -----------------------------------------------------------------------------
-- 2. Who reads a hidden medicine: members of a pharmacy that stocks it, supervisors
-- -----------------------------------------------------------------------------
create function private.sees_hidden_medicine(p_medicine_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select private.is_admin()
    or exists (select 1 from public.inventory i where i.medicine_id = p_medicine_id and private.is_member(i.pharmacy_id));
$$;

drop policy "medicines: public read" on public.medicines;
create policy "medicines: public read" on public.medicines
  for select to anon, authenticated
  using (hidden_at is null);
create policy "medicines: hidden, stocking members and supervisors" on public.medicines
  for select to authenticated
  using (hidden_at is not null and private.sees_hidden_medicine(id));

-- Every pharmacy sees the pharmacy medicines (018 limited them to the one that brought them),
-- except hidden ones it does not have.
create or replace function private.medicine_visible(p_medicine public.medicines, p_pharmacy_id uuid)
returns boolean
language sql stable set search_path = ''
as $$
  select p_medicine.verified or p_medicine.hidden_at is null or p_medicine.proposed_by is not distinct from p_pharmacy_id
    or exists (select 1 from public.inventory i where i.pharmacy_id = p_pharmacy_id and i.medicine_id = p_medicine.id);
$$;

-- -----------------------------------------------------------------------------
-- 3. add_medicine (021) + the daily limit
-- -----------------------------------------------------------------------------
create function private.manual_medicines_per_day()
returns integer
language sql immutable set search_path = ''
as $$ select 50 $$;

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
  order by verified desc, holder_key, id limit 1;
  if found then
    -- Visible: « already in the catalog, choose it there ». Hidden by a supervisor: used as it is (stays hidden).
    if private.medicine_visible(v_found, p_pharmacy_id) then
      raise exception 'medicine_exists';
    end if;
    v_id := v_found.id;
    v_name := v_found.name;
  else
    -- One pharmacy at a time, so two calls together cannot both pass the limit.
    perform pg_advisory_xact_lock(hashtext('add_medicine:' || p_pharmacy_id::text));
    if (select count(*) from public.medicines m
        where m.proposed_by = p_pharmacy_id and m.created_at > now() - interval '24 hours'
          and not exists (select 1 from public.stock_import_items s where s.medicine_id = m.id and s.created_medicine))
       >= private.manual_medicines_per_day() then
      raise exception 'daily_limit_reached';
    end if;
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

-- -----------------------------------------------------------------------------
-- 4. « Did you mean…? » before creating a medicine (owner)
-- Registry and pharmacy medicines this pharmacy can see, closest first, at most 8.
-- -----------------------------------------------------------------------------
create function public.similar_medicines(p_pharmacy_id uuid, p_name text, p_form text default null)
returns table (id uuid, name text, dci text, form text, holder text, barcode text, source text, in_stock boolean, score real)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_label text := left(concat_ws(' ', nullif(trim(coalesce(p_name, '')), ''), nullif(trim(coalesce(p_form, '')), '')), 400);
  v_brand text := private.med_brand(v_label);
  v_key text := private.med_key(v_label);
begin
  perform private.assert_not_anonymous();
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if coalesce(length(v_brand), 0) < 2 then
    return;
  end if;
  return query
    select m.id, m.name, m.dci, m.form, m.holder,
           coalesce(m.barcode, (select min(b.barcode) from public.pharmacy_barcodes b
                                where b.pharmacy_id = p_pharmacy_id and b.medicine_id = m.id)),
           m.source,
           exists (select 1 from public.inventory i where i.pharmacy_id = p_pharmacy_id and i.medicine_id = m.id),
           greatest(extensions.similarity(v_brand, m.match_brand), case when m.match_key = v_key then 1 else 0 end)::real as score
    from public.medicines m
    where (m.match_brand operator(extensions.%) v_brand or m.match_key = v_key)
      and private.medicine_visible(m, p_pharmacy_id)
    order by score desc, m.verified desc, m.name, m.form, m.id
    limit 8;
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. Catalog of a pharmacy (021) + source
-- -----------------------------------------------------------------------------
drop function public.pharmacy_catalog(uuid);
create function public.pharmacy_catalog(p_pharmacy_id uuid)
returns table (id uuid, name text, dci text, form text, barcode text, holder text, source text)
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
           m.holder, m.source
    from public.medicines m
    where private.medicine_visible(m, p_pharmacy_id);
end;
$$;

-- -----------------------------------------------------------------------------
-- 6. Citizens: pharmacy medicines found at once, hidden ones never
-- -----------------------------------------------------------------------------
drop function public.search_medicines(text, integer);
create function public.search_medicines(p_query text, p_limit integer default 8)
returns table (id uuid, name text, dci text, form text, available boolean, holder text, namesake boolean, source text)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_query text := left(private.plain(p_query), 80);
  v_words text[];
  v_limit integer := least(greatest(coalesce(p_limit, 8), 1), 20);
begin
  if length(v_query) < 2 then
    return;
  end if;
  v_words := array(
    select '%' || replace(replace(replace(w, '\', '\\'), '%', '\%'), '_', '\_') || '%'
    from unnest(string_to_array(v_query, ' ')) with ordinality as x(w, i) where i <= 8);
  return query
    select m.id, m.name, m.dci, m.form, s.available, m.holder, private.has_namesake(m), m.source
    from public.medicines m
    cross join lateral (select exists (select 1 from public.availability a where a.medicine_id = m.id and a.in_stock
                                             and a.pharmacy_id not in (select private.offline_pharmacies())) as available) s
    where m.hidden_at is null and m.search_text like all (v_words)
    order by case when starts_with(m.search_text, v_query) then 0
                  when private.plain(m.name) like v_words[1] then 1 else 2 end,
             s.available desc, m.verified desc, (m.registry_status is distinct from 'out') desc, m.name, m.form, m.id
    limit v_limit;
  if not found then
    return query
      select m.id, m.name, m.dci, m.form, s.available, m.holder, private.has_namesake(m), m.source
      from public.medicines m
      cross join lateral (select extensions.word_similarity(v_query, private.plain(m.name)) as near) w
      cross join lateral (select exists (select 1 from public.availability a where a.medicine_id = m.id and a.in_stock
                                             and a.pharmacy_id not in (select private.offline_pharmacies())) as available) s
      where m.hidden_at is null and w.near >= 0.4
      order by w.near desc, s.available desc, m.verified desc, m.name, m.form, m.id
      limit v_limit;
  end if;
end;
$$;

-- 023, plus: nothing for a hidden medicine.
create or replace function public.get_medicine_availability(p_medicine_id uuid)
returns table (
  pharmacy_id uuid,
  name text,
  quartier text,
  address text,
  phone text,
  whatsapp text,
  lat double precision,
  lng double precision,
  maps_url text,
  is_demo boolean,
  on_duty_today boolean,
  level text,
  open_until timestamptz,
  verified boolean
)
language sql stable security definer set search_path = ''
as $$
  with now_local as (
    select (now() at time zone 'Africa/Nouakchott')::date as today
  )
  select
    p.id, p.name, p.quartier, p.address, p.phone, p.whatsapp, p.lat, p.lng, p.maps_url, p.is_demo,
    s.on_duty_today,
    a.level,
    (
      -- End of the shift running right now (a shift may end after midnight).
      select max(shift.ends_at)
      from public.work_schedule w
      cross join lateral (
        select
          (w.date + w.start_time) at time zone 'Africa/Nouakchott' as starts_at,
          (case when w.end_time > w.start_time then w.date + w.end_time
                else w.date + 1 + w.end_time end) at time zone 'Africa/Nouakchott' as ends_at
      ) shift
      where w.pharmacy_id = p.id
        and w.date between (select today from now_local) - 1 and (select today from now_local)
        and now() >= shift.starts_at
        and now() < shift.ends_at
    ) as open_until,
    private.pharmacy_verified(p.id)
  from public.availability a
  join public.pharmacies p on p.id = a.pharmacy_id
  join public.pharmacy_status s on s.pharmacy_id = a.pharmacy_id
  where a.medicine_id = p_medicine_id
    and a.level in ('available', 'low')
    and s.is_open
    and a.pharmacy_id not in (select private.offline_pharmacies())
    and not exists (select 1 from public.medicines m where m.id = p_medicine_id and m.hidden_at is not null)
  order by p.name;
$$;

-- 025, plus: a hidden medicine is « out » everywhere.
create or replace function public.get_pharmacy_medicine_level(p_pharmacy_id uuid, p_medicine_id uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select case
    when p_pharmacy_id in (select private.offline_pharmacies())
      then jsonb_build_object('level', null, 'stock_online', false)
    else jsonb_build_object(
      'level', coalesce((select a.level from public.availability a
                         join public.medicines m on m.id = a.medicine_id and m.hidden_at is null
                         where a.pharmacy_id = p_pharmacy_id and a.medicine_id = p_medicine_id), 'out'),
      'stock_online', true)
  end;
$$;

create or replace function public.get_medicine_stock_levels(p_medicine_id uuid)
returns table (pharmacy_id uuid, level text)
language sql stable security definer set search_path = ''
as $$
  select a.pharmacy_id, a.level
  from public.availability a
  join public.medicines m on m.id = a.medicine_id and m.hidden_at is null
  where a.medicine_id = p_medicine_id
    and a.level in ('available', 'low')
    and a.pharmacy_id not in (select private.offline_pharmacies());
$$;

-- -----------------------------------------------------------------------------
-- 7. Supervisors
-- -----------------------------------------------------------------------------

-- Pharmacy medicines, newest first: who brought it, when, how many pharmacies have it.
-- p_status: 'all' | 'visible' | 'hidden'.
create function public.admin_pharmacy_medicines(p_query text default null, p_status text default 'all',
                                                p_limit integer default 50, p_offset integer default 0)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_query text := left(private.plain(p_query), 80);
  v_like text := '%' || replace(replace(replace(v_query, '\', '\\'), '%', '\%'), '_', '\_') || '%';
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 200);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  if coalesce(p_status, 'all') not in ('all', 'visible', 'hidden') then
    raise exception 'invalid_status';
  end if;
  return (
    with list as (
      select m.*, count(*) over () as total
      from public.medicines m
      where not m.verified
        and (length(v_query) < 2 or m.search_text like v_like)
        and case coalesce(p_status, 'all') when 'visible' then m.hidden_at is null
                                           when 'hidden' then m.hidden_at is not null else true end
      order by m.created_at desc, m.id
      limit v_limit offset v_offset
    )
    select jsonb_build_object(
      'total', coalesce(max(l.total), 0),
      'items', coalesce(jsonb_agg(jsonb_build_object(
        'id', l.id, 'name', l.name, 'dci', l.dci, 'form', l.form, 'created_at', l.created_at,
        'hidden', l.hidden_at is not null, 'hidden_at', l.hidden_at,
        'pharmacy_id', l.proposed_by, 'pharmacy_name', p.name,
        'pharmacies', (select count(*) from public.inventory i where i.medicine_id = l.id)
      ) order by l.created_at desc, l.id), '[]'::jsonb))
    from list l left join public.pharmacies p on p.id = l.proposed_by
  );
end;
$$;

-- Registry medicines to merge into: closest to the pharmacy medicine, or matching p_query.
create function public.admin_merge_candidates(p_medicine_id uuid, p_query text default null)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_medicine public.medicines;
  v_query text := left(private.plain(p_query), 80);
  v_words text[];
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  select * into v_medicine from public.medicines where id = p_medicine_id;
  if not found then
    raise exception 'medicine_not_found';
  end if;
  if length(v_query) >= 2 then
    v_words := array(
      select '%' || replace(replace(replace(w, '\', '\\'), '%', '\%'), '_', '\_') || '%'
      from unnest(string_to_array(v_query, ' ')) with ordinality as x(w, i) where i <= 8);
    return coalesce((
      select jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'dci', c.dci, 'form', c.form, 'holder', c.holder,
                                          'official_price', c.official_price, 'score', null) order by c.rank, c.name, c.form, c.id)
      from (select m.*, case when starts_with(m.search_text, v_query) then 0 else 1 end as rank
            from public.medicines m
            where m.verified and m.search_text like all (v_words)
            order by rank, m.name, m.form, m.id limit 12) c), '[]'::jsonb);
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'dci', c.dci, 'form', c.form, 'holder', c.holder,
                                        'official_price', c.official_price, 'score', round(c.score::numeric, 2))
                     order by c.score desc, c.name, c.form, c.id)
    from (select m.*, greatest(extensions.similarity(v_medicine.match_brand, m.match_brand),
                               case when m.match_key = v_medicine.match_key then 1 else 0 end) as score
          from public.medicines m
          where m.verified and m.id <> v_medicine.id
            and (m.match_brand operator(extensions.%) v_medicine.match_brand or m.match_key = v_medicine.match_key)
          order by score desc, m.name, m.form, m.id limit 12) c), '[]'::jsonb);
end;
$$;

-- Hide (true) or show again (false) a pharmacy medicine.
create function public.set_medicine_hidden(p_medicine_id uuid, p_hidden boolean)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_medicine public.medicines;
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  select * into v_medicine from public.medicines where id = p_medicine_id for update;
  if not found then
    raise exception 'medicine_not_found';
  end if;
  if v_medicine.verified then
    raise exception 'not_pharmacy_medicine';
  end if;
  if (v_medicine.hidden_at is not null) = coalesce(p_hidden, false) then
    return;
  end if;
  update public.medicines
  set hidden_at = case when p_hidden then now() end,
      hidden_by = case when p_hidden then (select auth.uid()) end
  where id = p_medicine_id;
  perform private.log_admin(case when p_hidden then 'medicine_hidden' else 'medicine_shown' end, v_medicine.proposed_by,
    concat_ws(' ', v_medicine.name, v_medicine.form));
end;
$$;

-- Merge a pharmacy medicine into a registry medicine: stock (quantities added in a pharmacy that has
-- both), the pharmacies' barcodes and the reservations move; the pharmacy medicine is then deleted.
create function public.merge_medicine(p_medicine_id uuid, p_into_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_from public.medicines;
  v_into public.medicines;
  v_stock integer;
  v_barcodes integer;
  v_reservations integer;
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

  insert into public.inventory as inv (pharmacy_id, medicine_id, quantity)
  select i.pharmacy_id, p_into_id, i.quantity from public.inventory i where i.medicine_id = p_medicine_id
  on conflict (pharmacy_id, medicine_id) do update set quantity = inv.quantity + excluded.quantity, updated_at = now();
  get diagnostics v_stock = row_count;
  delete from public.inventory where medicine_id = p_medicine_id;

  -- (pharmacy, barcode) is the key: no barcode can clash. They stay the pharmacies' own (018).
  update public.pharmacy_barcodes set medicine_id = p_into_id where medicine_id = p_medicine_id;
  get diagnostics v_barcodes = row_count;
  update public.reservations set medicine_id = p_into_id where medicine_id = p_medicine_id;
  get diagnostics v_reservations = row_count;

  -- Import lines (018) of this medicine go with it: the undo of an old import no longer touches it.
  delete from public.medicines where id = p_medicine_id;

  perform private.log_admin('medicine_merged', v_from.proposed_by, concat_ws(' ', v_from.name, v_from.form),
    jsonb_build_object('into_id', p_into_id, 'into', concat_ws(' ', v_into.name, v_into.form),
                       'pharmacies', v_stock, 'barcodes', v_barcodes, 'reservations', v_reservations));
  return jsonb_build_object('pharmacies', v_stock, 'barcodes', v_barcodes, 'reservations', v_reservations);
end;
$$;

-- -----------------------------------------------------------------------------
-- 8. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.medicines_source_rules(), private.manual_medicines_per_day(),
  private.medicine_visible(public.medicines, uuid), private.add_medicine(uuid, text, text, text, text, integer)
  from public, anon, authenticated;
revoke all on function private.sees_hidden_medicine(uuid) from public, anon, authenticated;
grant execute on function private.sees_hidden_medicine(uuid) to authenticated;  -- used by the policy above

revoke all on function public.similar_medicines(uuid, text, text), public.pharmacy_catalog(uuid),
  public.admin_pharmacy_medicines(text, text, integer, integer), public.admin_merge_candidates(uuid, text),
  public.set_medicine_hidden(uuid, boolean), public.merge_medicine(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.similar_medicines(uuid, text, text), public.pharmacy_catalog(uuid),
  public.admin_pharmacy_medicines(text, text, integer, integer), public.admin_merge_candidates(uuid, text),
  public.set_medicine_hidden(uuid, boolean), public.merge_medicine(uuid, uuid)
  to authenticated;

revoke all on function public.search_medicines(text, integer), public.get_medicine_availability(uuid),
  public.get_pharmacy_medicine_level(uuid, uuid), public.get_medicine_stock_levels(uuid)
  from public, anon, authenticated;
grant execute on function public.search_medicines(text, integer), public.get_medicine_availability(uuid),
  public.get_pharmacy_medicine_level(uuid, uuid), public.get_medicine_stock_levels(uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';
