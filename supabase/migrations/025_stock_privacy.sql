-- =============================================================================
-- Dawaï — 025_stock_privacy
-- A citizen (anon, or anonymous sign-in) can no longer list what a pharmacy has.
-- Only one medicine at a time, chosen from the search (min 2 characters, at most 20 results).
--
-- Closed:
--   * table availability: SELECT withdrawn from anon; for signed-in users, active members of the
--     pharmacy only (policy "availability: public read, subscription running" of 023 dropped).
--     This also closes Realtime on availability for citizens (Realtime applies the same RLS).
--     Before: `select * from availability where pharmacy_id = X` gave the whole stock (levels).
--   * column medicines.proposed_by: no longer readable by clients. Before: the unreviewed medicines
--     brought by a pharmacy (018) could be listed with `where proposed_by = X`.
--   * search_medicines: at most 20 results (was 50); still nothing under 2 characters.
-- Unchanged, checked: inventory (members only, 001/015), pharmacy_catalog, find_pharmacy_medicine,
--   match_import_rows, last_stock_import and the import tables (members / owner only, 018),
--   get_medicine_availability (one medicine), reservations (own / members, 014).
--
-- New, for citizens (anon and authenticated):
--   * get_pharmacy_medicine_level(pharmacy, medicine) → level of ONE medicine in ONE pharmacy:
--     available | low | out (out also when the pharmacy does not carry it). Never a quantity.
--   * get_medicine_stock_levels(medicine) → for the map: pharmacies having this medicine, with level.
--   * get_pharmacy_hours(pharmacy) → today's opening hours (from work_schedule), never who works.
--   * Realtime without the table: every level change of a medicine sends an empty broadcast on the
--     public topic `medicine-level:<medicine id>` (realtime.send). The page then reads again.
--
-- Run once, as a whole, after 024.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. availability: members only
-- -----------------------------------------------------------------------------
drop policy if exists "availability: public read, subscription running" on public.availability;
drop policy if exists "availability: public read" on public.availability;
create policy "availability: members read" on public.availability
  for select to authenticated
  using (private.is_member(pharmacy_id));
create policy "no anonymous" on public.availability as restrictive for all to authenticated
  using (not private.is_anonymous()) with check (not private.is_anonymous());
revoke all on public.availability from anon;
revoke insert, update, delete, truncate, references, trigger on public.availability from authenticated;
grant select on public.availability to authenticated;

-- -----------------------------------------------------------------------------
-- 2. medicines: every column except proposed_by
-- -----------------------------------------------------------------------------
do $$
declare
  v_columns text;
begin
  select string_agg(quote_ident(column_name), ', ' order by ordinal_position) into v_columns
  from information_schema.columns
  where table_schema = 'public' and table_name = 'medicines' and column_name <> 'proposed_by';
  revoke select on public.medicines from anon, authenticated;
  execute format('grant select (%s) on public.medicines to anon, authenticated', v_columns);
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. search_medicines: same as 023, at most 20 results
-- -----------------------------------------------------------------------------
create or replace function public.search_medicines(p_query text, p_limit integer default 8)
returns table (id uuid, name text, dci text, form text, available boolean, holder text, namesake boolean)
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
    select m.id, m.name, m.dci, m.form, s.available, m.holder, private.has_namesake(m)
    from public.medicines m
    cross join lateral (select exists (select 1 from public.availability a where a.medicine_id = m.id and a.in_stock
                                             and a.pharmacy_id not in (select private.offline_pharmacies())) as available) s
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
      cross join lateral (select exists (select 1 from public.availability a where a.medicine_id = m.id and a.in_stock
                                             and a.pharmacy_id not in (select private.offline_pharmacies())) as available) s
      where m.verified and w.near >= 0.4
      order by w.near desc, s.available desc, m.name, m.form, m.id
      limit v_limit;
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. One medicine in one pharmacy
-- Returns {level: available|low|out|null, stock_online}. level null = subscription ended (023):
-- the stock is not shown, like before. Unknown pharmacy or medicine: level out.
-- -----------------------------------------------------------------------------
create function public.get_pharmacy_medicine_level(p_pharmacy_id uuid, p_medicine_id uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select case
    when p_pharmacy_id in (select private.offline_pharmacies())
      then jsonb_build_object('level', null, 'stock_online', false)
    else jsonb_build_object(
      'level', coalesce((select a.level from public.availability a
                         where a.pharmacy_id = p_pharmacy_id and a.medicine_id = p_medicine_id), 'out'),
      'stock_online', true)
  end;
$$;

-- -----------------------------------------------------------------------------
-- 5. One medicine, every pharmacy that has it (open or closed) — the map with ?m=
-- -----------------------------------------------------------------------------
create function public.get_medicine_stock_levels(p_medicine_id uuid)
returns table (pharmacy_id uuid, level text)
language sql stable security definer set search_path = ''
as $$
  select a.pharmacy_id, a.level
  from public.availability a
  where a.medicine_id = p_medicine_id
    and a.level in ('available', 'low')
    and a.pharmacy_id not in (select private.offline_pharmacies());
$$;

-- -----------------------------------------------------------------------------
-- 6. Today's hours of one pharmacy (Nouakchott time). Shifts merged, never who works.
-- -----------------------------------------------------------------------------
create function public.get_pharmacy_hours(p_pharmacy_id uuid)
returns table (starts_at timestamptz, ends_at timestamptz, is_garde boolean)
language sql stable security definer set search_path = ''
as $$
  with today as (select (now() at time zone 'Africa/Nouakchott')::date as d)
  select distinct shift.starts_at, shift.ends_at, w.is_garde
  from public.work_schedule w
  cross join lateral (
    select
      (w.date + w.start_time) at time zone 'Africa/Nouakchott' as starts_at,
      (case when w.end_time > w.start_time then w.date + w.end_time
            else w.date + 1 + w.end_time end) at time zone 'Africa/Nouakchott' as ends_at
  ) shift
  where w.pharmacy_id = p_pharmacy_id
    and w.date between (select d from today) - 1 and (select d from today)
    and shift.ends_at > now()
  order by shift.starts_at, shift.ends_at;
$$;

-- -----------------------------------------------------------------------------
-- 7. Realtime for citizens, without reading the table: an empty broadcast per medicine
-- A failed send never blocks a sale or a stock change.
-- -----------------------------------------------------------------------------
create function private.broadcast_medicine_level()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_medicine uuid := coalesce(new.medicine_id, old.medicine_id);
begin
  if tg_op = 'UPDATE' and new.level is not distinct from old.level then
    return null;
  end if;
  begin
    perform realtime.send('{}'::jsonb, 'changed', 'medicine-level:' || v_medicine::text, false);
  exception when others then
    raise warning 'broadcast_medicine_level: % %', sqlstate, sqlerrm;
  end;
  return null;
end;
$$;
create trigger availability_broadcast
  after insert or update or delete on public.availability
  for each row execute function private.broadcast_medicine_level();

-- -----------------------------------------------------------------------------
-- 8. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.broadcast_medicine_level() from public, anon, authenticated;
revoke all on function public.get_pharmacy_medicine_level(uuid, uuid), public.get_medicine_stock_levels(uuid),
  public.get_pharmacy_hours(uuid), public.search_medicines(text, integer) from public, anon, authenticated;
grant execute on function public.get_pharmacy_medicine_level(uuid, uuid), public.get_medicine_stock_levels(uuid),
  public.get_pharmacy_hours(uuid), public.search_medicines(text, integer) to anon, authenticated;

notify pgrst, 'reload schema';
