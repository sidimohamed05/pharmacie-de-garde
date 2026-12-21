-- =============================================================================
-- Dawaï — 028_offline
-- The citizen app keeps working with a weak or no connection.
--   * medicines.updated_at (+ trigger): the phone downloads the catalog once, then only what changed.
--   * offline_catalog(since) → public, compact: visible medicines changed since `since` (all if null),
--     ids of medicines hidden since then, the total of visible medicines (the phone checks its count:
--     a different count = something was deleted, e.g. a merge → it downloads everything again).
--   * offline_pharmacy_hours() → public: opening hours of every pharmacy, yesterday → tomorrow
--     (like get_pharmacy_hours, 025: never who works).
--   * create_reservation(..., p_client_key): a reservation saved on the phone without a connection is
--     sent once when the connection is back. The same key sent again by the same user returns the
--     first reservation (replayed = true) instead of creating a second one.
-- Nothing about stock, sales or pharmacists is stored on the phone (the client side keeps citizen
-- data only). Run once, as a whole, after 027.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. medicines.updated_at
-- -----------------------------------------------------------------------------
alter table public.medicines add column updated_at timestamptz not null default now();
create index medicines_updated_at_idx on public.medicines (updated_at);
-- Not readable by clients (the column grants of 025 list the columns of that time): only offline_catalog uses it.

create function private.touch_medicine()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

-- Only a change of what offline_catalog sends moves the date (020 recomputes columns with
-- "set name = name"). Generated columns cannot be read here: verified stands for source.
create trigger medicines_touch
  before update on public.medicines
  for each row when ((old.name, old.dci, old.form, old.holder, old.official_price, old.verified, old.hidden_at)
                     is distinct from (new.name, new.dci, new.form, new.holder, new.official_price, new.verified, new.hidden_at))
  execute function private.touch_medicine();

-- -----------------------------------------------------------------------------
-- 2. offline_catalog(since)
-- -----------------------------------------------------------------------------
-- rows: [id, name, dci, form, holder, official_price, source] (arrays: about half the size of objects).
-- Two minutes of overlap: a change committed late with an earlier now() is not missed; the phone
-- replaces rows by id, so a row received twice does no harm.
create function public.offline_catalog(p_since timestamptz default null)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  with changed as (
    select m.id, m.name, m.dci, m.form, m.holder, m.official_price, m.source, m.hidden_at
    from public.medicines m
    where p_since is null or m.updated_at > p_since - interval '2 minutes'
  )
  select jsonb_build_object(
    'server_time', now(),
    'full', p_since is null,
    'total', (select count(*) from public.medicines where hidden_at is null),
    'rows', coalesce((
      select jsonb_agg(jsonb_build_array(c.id, c.name, c.dci, c.form, c.holder, c.official_price, c.source) order by c.name, c.id)
      from changed c where c.hidden_at is null), '[]'::jsonb),
    'removed', case when p_since is null then '[]'::jsonb else coalesce((
      select jsonb_agg(c.id order by c.id) from changed c where c.hidden_at is not null), '[]'::jsonb) end
  );
$$;

-- -----------------------------------------------------------------------------
-- 3. offline_pharmacy_hours()
-- -----------------------------------------------------------------------------
create function public.offline_pharmacy_hours()
returns table (pharmacy_id uuid, starts_at timestamptz, ends_at timestamptz, is_garde boolean)
language sql stable security definer set search_path = ''
as $$
  with today as (select (now() at time zone 'Africa/Nouakchott')::date as d)
  select distinct w.pharmacy_id, shift.starts_at, shift.ends_at, w.is_garde
  from public.work_schedule w
  cross join lateral (
    select
      (w.date + w.start_time) at time zone 'Africa/Nouakchott' as starts_at,
      (case when w.end_time > w.start_time then w.date + w.end_time
            else w.date + 1 + w.end_time end) at time zone 'Africa/Nouakchott' as ends_at
  ) shift
  where w.date between (select d from today) - 1 and (select d from today) + 1
    and shift.ends_at > now()
  order by w.pharmacy_id, shift.starts_at, shift.ends_at;
$$;

-- -----------------------------------------------------------------------------
-- 4. create_reservation: idempotency key
-- -----------------------------------------------------------------------------
alter table public.reservations add column client_key uuid;
create unique index reservations_client_key_idx on public.reservations (user_id, client_key) where client_key is not null;

-- Same rules as 024; one function only (no overload PostgREST could not choose between).
drop function public.create_reservation(uuid, uuid, integer, text, text, text);
create function public.create_reservation(
  p_pharmacy_id uuid,
  p_medicine_id uuid,
  p_quantity integer,
  p_name text,
  p_phone text,
  p_note text default null,
  p_client_key uuid default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_name text := private.clean_text(p_name);
  v_phone text := private.mr_phone(p_phone);
  v_note text := private.clean_text(p_note);
  v_pharmacy public.pharmacies;
  v_active integer;
  v_id uuid;
  v_code text;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;

  -- Sent again (the phone did not get the first answer): the first reservation, whatever happened
  -- since (pharmacy closed, stock out). Checked under the user's lock: two copies sent at once
  -- cannot both get through.
  perform pg_advisory_xact_lock(hashtext('reservations:' || v_uid::text));
  if p_client_key is not null then
    select r.id, r.code into v_id, v_code from public.reservations r where r.user_id = v_uid and r.client_key = p_client_key;
    if found then
      return jsonb_build_object('id', v_id, 'code', v_code, 'replayed', true);
    end if;
  end if;

  if p_quantity is null or p_quantity < 1 or p_quantity > 3 then
    raise exception 'invalid_quantity';
  end if;
  if v_name is null or length(v_name) not between 2 and 80 then
    raise exception 'invalid_name';
  end if;
  if v_phone is null then
    raise exception 'invalid_phone';
  end if;
  if v_note is not null and length(v_note) > 300 then
    raise exception 'invalid_note';
  end if;

  select * into v_pharmacy from public.pharmacies where id = p_pharmacy_id;
  if not found then
    raise exception 'pharmacy_not_found';
  end if;
  if v_pharmacy.is_demo then
    raise exception 'demo_pharmacy'; -- nobody works there to answer
  end if;
  if not exists (select 1 from public.pharmacy_status where pharmacy_id = p_pharmacy_id and is_open) then
    raise exception 'pharmacy_closed';
  end if;
  if not exists (select 1 from public.medicines where id = p_medicine_id) then
    raise exception 'medicine_not_found';
  end if;
  if not exists (
    select 1 from public.availability
    where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id and level in ('available', 'low')
  ) then
    raise exception 'out_of_stock';
  end if;

  select count(*) into v_active
  from public.reservations
  where user_id = v_uid
    and private.reservation_status(status, expires_at) in ('pending', 'accepted');
  if v_active >= private.max_active_reservations() then
    raise exception 'too_many_active';
  end if;

  v_code := private.new_reservation_code();
  insert into public.reservations (code, pharmacy_id, medicine_id, quantity, user_id, customer_name, customer_phone, note, client_key)
  values (v_code, p_pharmacy_id, p_medicine_id, p_quantity, v_uid, v_name, v_phone, v_note, p_client_key)
  returning id into v_id;

  return jsonb_build_object('id', v_id, 'code', v_code, 'replayed', false);
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.touch_medicine() from public, anon, authenticated;

revoke all on function public.create_reservation(uuid, uuid, integer, text, text, text, uuid) from public, anon;
grant execute on function public.create_reservation(uuid, uuid, integer, text, text, text, uuid) to authenticated;

-- Citizens, signed in or not: same data as search_medicines / get_pharmacy_hours.
revoke all on function public.offline_catalog(timestamptz), public.offline_pharmacy_hours() from public;
grant execute on function public.offline_catalog(timestamptz), public.offline_pharmacy_hours() to anon, authenticated;

notify pgrst, 'reload schema';
