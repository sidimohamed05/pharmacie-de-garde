-- =============================================================================
-- Dawaï — 080_work_shifts (work shifts, step 1: settings and attribution)
--   The day of a pharmacy can be cut into 1 to 3 shifts. Nothing else changes yet: the till, the closings and the
--   guards still work by day.
--   Rules:
--     * A day stays the calendar day of Nouakchott: midnight always ends the last shift.
--     * p starts {a, b, c}: shift 1 runs from midnight to b (a is its displayed beginning), shift 2 from b to c,
--       shift 3 from c to midnight.
--     * Saturday and Sunday are one shift, whatever the settings. A pharmacy without settings has one shift.
--     * A boundary is the moment the team confirms it (private.shift_marks, written by a later migration). While it is
--       not confirmed, the shift stays open for max_delay_minutes after its planned end; past that, the boundary is
--       the planned time.
--     * A change of settings applies from the next day: past days keep their shifts.
-- Run once, as a whole, after 079. Then supabase/tests/080_work_shifts_test.sql.
-- =============================================================================

create table private.shift_settings (
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  effective_from date not null,
  starts time[] not null check (cardinality(starts) between 1 and 3),
  max_delay_minutes integer not null default 60 check (max_delay_minutes between 0 and 180),
  updated_by uuid references public.profiles (id) on delete set null,
  updated_at timestamptz not null default now(),
  primary key (pharmacy_id, effective_from)
);
alter table private.shift_settings enable row level security;
revoke all on private.shift_settings from public, anon, authenticated;
create index shift_settings_by_idx on private.shift_settings (updated_by) where updated_by is not null;

-- One row per boundary somebody acted on: shift_no is the shift that ends there. ended_at null: only postponed.
create table private.shift_marks (
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  day date not null,
  shift_no smallint not null check (shift_no between 1 and 2),
  scheduled_end timestamptz not null,
  ended_at timestamptz,
  confirmed_by uuid references public.profiles (id) on delete set null,
  snoozed_until timestamptz,
  primary key (pharmacy_id, day, shift_no)
);
alter table private.shift_marks enable row level security;
revoke all on private.shift_marks from public, anon, authenticated;
create index shift_marks_by_idx on private.shift_marks (confirmed_by) where confirmed_by is not null;

-- The settings in force on a day (no row: none).
create function private.shift_setting(p_pharmacy_id uuid, p_day date)
returns private.shift_settings
language sql stable security definer set search_path = ''
as $$
  select * from private.shift_settings s
  where s.pharmacy_id = p_pharmacy_id and s.effective_from <= p_day
  order by s.effective_from desc limit 1
$$;

-- The shifts of a day: [from_at, to_at), without gap or overlap, from midnight to midnight.
create function private.shift_bounds(p_pharmacy_id uuid, p_day date, p_now timestamptz default now())
returns table (shift_no integer, from_at timestamptz, to_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_tz constant text := private.stats_time_zone();
  v_set private.shift_settings;
  v_from timestamptz := p_day::timestamp at time zone v_tz;
  v_end timestamptz := (p_day + 1)::timestamp at time zone v_tz;
  v_planned timestamptz;
  v_to timestamptz;
  v_count integer := 1;
begin
  if extract(isodow from p_day) < 6 then
    v_set := private.shift_setting(p_pharmacy_id, p_day);
    v_count := coalesce(cardinality(v_set.starts), 1);
  end if;
  for i in 1 .. v_count - 1 loop
    v_planned := (p_day + v_set.starts[i + 1]) at time zone v_tz;
    select m.ended_at into v_to from private.shift_marks m
    where m.pharmacy_id = p_pharmacy_id and m.day = p_day and m.shift_no = i and m.ended_at is not null;
    if not found then
      v_to := v_planned + make_interval(mins => v_set.max_delay_minutes);
      if p_now >= v_to then
        v_to := v_planned;
      end if;
    end if;
    v_to := greatest(v_from, least(v_to, v_end));
    shift_no := i;
    from_at := v_from;
    to_at := v_to;
    return next;
    v_from := v_to;
  end loop;
  shift_no := v_count;
  from_at := v_from;
  to_at := v_end;
  return next;
end;
$$;

-- The day and the shift a moment belongs to.
create function private.shift_of(p_pharmacy_id uuid, p_at timestamptz, p_now timestamptz default now())
returns table (day date, shift_no integer)
language sql stable security definer set search_path = ''
as $$
  select d.day, b.shift_no
  from (select (p_at at time zone private.stats_time_zone())::date as day) d
  cross join lateral private.shift_bounds(p_pharmacy_id, d.day, p_now) b
  where p_at >= b.from_at and p_at < b.to_at
$$;

revoke all on function private.shift_setting(uuid, date), private.shift_bounds(uuid, date, timestamptz),
  private.shift_of(uuid, timestamptz, timestamptz) from public, anon, authenticated;

-- Errors: not_member, viewer_read_only, subscription_inactive.
-- What the settings screen shows: today's shifts, and the change waiting for its day.
create function public.get_shift_settings(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_today date := private.today_nkc();
  v_now private.shift_settings;
  v_next private.shift_settings;
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_member(p_pharmacy_id);
  -- A viewer changes nothing and is never asked to close a shift: not for him.
  if private.is_viewer(p_pharmacy_id) then
    raise exception 'viewer_read_only';
  end if;
  v_now := private.shift_setting(p_pharmacy_id, v_today);
  select * into v_next from private.shift_settings s where s.pharmacy_id = p_pharmacy_id and s.effective_from > v_today
  order by s.effective_from limit 1;
  return jsonb_build_object(
    'can_edit', private.is_owner(p_pharmacy_id),
    'configured', v_now.pharmacy_id is not null,
    'starts', (select jsonb_agg(to_char(t, 'HH24:MI') order by n)
               from unnest(coalesce(v_now.starts, array['00:00'::time])) with ordinality as u(t, n)),
    'max_delay_minutes', coalesce(v_now.max_delay_minutes, 60),
    'pending', case when v_next.pharmacy_id is not null then jsonb_build_object(
      'effective_from', v_next.effective_from, 'max_delay_minutes', v_next.max_delay_minutes,
      'starts', (select jsonb_agg(to_char(t, 'HH24:MI') order by n) from unnest(v_next.starts) with ordinality as u(t, n))) end);
end;
$$;

-- p_starts: 1 to 3 times, rising, whole minutes, the boundaries at least an hour apart and more than the delay.
-- Errors: not_member, viewer_read_only, subscription_inactive, not_owner, invalid_shifts.
create function public.set_shift_settings(p_pharmacy_id uuid, p_starts time[], p_max_delay_minutes integer default 60)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_from date := private.today_nkc() + 1;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_starts is null or p_max_delay_minutes is null or p_max_delay_minutes not between 0 and 180
     or array_ndims(p_starts) is distinct from 1 or cardinality(p_starts) not between 1 and 3
     or exists (select 1 from unnest(p_starts) with ordinality as a(t, n)
                where t is null or t >= '24:00' or extract(second from t) <> 0)
     or exists (select 1 from unnest(p_starts) with ordinality as a(t, n)
                join unnest(p_starts) with ordinality as b(t, n) on b.n = a.n + 1
                where b.t - a.t < interval '1 hour' or b.t - a.t <= make_interval(mins => p_max_delay_minutes)) then
    raise exception 'invalid_shifts';
  end if;
  insert into private.shift_settings (pharmacy_id, effective_from, starts, max_delay_minutes, updated_by)
  values (p_pharmacy_id, v_from, p_starts, p_max_delay_minutes, (select auth.uid()))
  on conflict (pharmacy_id, effective_from) do update
    set starts = excluded.starts, max_delay_minutes = excluded.max_delay_minutes,
        updated_by = excluded.updated_by, updated_at = now();
  return jsonb_build_object('effective_from', v_from);
end;
$$;
revoke all on function public.get_shift_settings(uuid), public.set_shift_settings(uuid, time[], integer) from public, anon;
grant execute on function public.get_shift_settings(uuid), public.set_shift_settings(uuid, time[], integer) to authenticated;

notify pgrst, 'reload schema';
