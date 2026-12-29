-- =============================================================================
-- Dawaï — 083_shift_change (work shifts, step 6: the state of the shifts, the confirmation, the postponement)
--   At the planned end of a shift the team is asked to begin the next one. It may postpone (5, 10, 15 or 30 minutes,
--   the same for every device) until the delay of the pharmacy is over. Confirming sets the boundary at that moment
--   (081 can then close the shift). Nobody confirmed when the delay is over: the boundary is the planned time (080).
--   Who: the owner, a co-owner, a worker. The viewer is never asked.
--   The private functions take the moment as an argument so that they can be tested at any hour of any day.
-- Run once, as a whole, after 082. Then supabase/tests/083_shift_change_test.sql.
-- =============================================================================

-- The planned end of a shift and the last moment to confirm it. No row: that shift has no boundary to confirm
-- (the last one, a single shift, a weekend).
create function private.shift_window(p_pharmacy_id uuid, p_day date, p_shift integer)
returns table (planned_end timestamptz, expires_at timestamptz)
language sql stable security definer set search_path = ''
as $$
  select w.planned, w.planned + make_interval(mins => (w.s).max_delay_minutes)
  from (
    select (p_day + (x.s).starts[p_shift + 1]) at time zone private.stats_time_zone() as planned, x.s
    from (select private.shift_setting(p_pharmacy_id, p_day) as s) x
  ) w
  where p_shift >= 1
    and p_shift < (select count(*) from private.shift_bounds(p_pharmacy_id, p_day))
$$;

-- 081 compared with the end of the shift, which is cut at midnight: a delay running past midnight was taken as over.
create or replace function private.shift_pending(p_pharmacy_id uuid, p_day date, p_shift integer, p_now timestamptz default now())
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from private.shift_window(p_pharmacy_id, p_day, p_shift) w
    where p_now >= w.planned_end and p_now < w.expires_at
      and not exists (select 1 from private.shift_marks m
                      where m.pharmacy_id = p_pharmacy_id and m.day = p_day and m.shift_no = p_shift and m.ended_at is not null))
$$;

create function private.shift_state_at(p_pharmacy_id uuid, p_now timestamptz)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_today date := (p_now at time zone private.stats_time_zone())::date;
  v_count integer;
  v_shift integer;
  v_pending jsonb;
  v_next jsonb;
begin
  select count(*) into v_count from private.shift_bounds(p_pharmacy_id, v_today, p_now);
  select s.shift_no into v_shift from private.shift_of(p_pharmacy_id, p_now, p_now) s;
  -- Yesterday too: a delay may run past midnight.
  select jsonb_build_object('day', d.day, 'shift_no', k.n, 'planned_end', w.planned_end, 'expires_at', w.expires_at,
                            'snoozed_until', (select m.snoozed_until from private.shift_marks m
                                              where m.pharmacy_id = p_pharmacy_id and m.day = d.day and m.shift_no = k.n))
  into v_pending
  from (values (v_today - 1), (v_today)) d(day)
  cross join (values (1), (2)) k(n)
  cross join lateral private.shift_window(p_pharmacy_id, d.day, k.n) w
  where private.shift_pending(p_pharmacy_id, d.day, k.n, p_now)
  order by w.planned_end desc limit 1;
  -- The next planned end of today, for the screen's timer.
  select jsonb_build_object('shift_no', k.n, 'planned_end', w.planned_end) into v_next
  from (values (1), (2)) k(n)
  cross join lateral private.shift_window(p_pharmacy_id, v_today, k.n) w
  where w.planned_end > p_now
  order by w.planned_end limit 1;
  return jsonb_build_object('now', p_now, 'day', v_today, 'shift_no', v_shift, 'count', v_count,
                            'pending', v_pending, 'next', v_next);
end;
$$;

-- Confirming twice, from two devices: the first moment stays.
create function private.confirm_shift_at(p_pharmacy_id uuid, p_day date, p_shift integer, p_user uuid, p_now timestamptz)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_w record;
  v_ended timestamptz;
  v_done integer;
begin
  select * into v_w from private.shift_window(p_pharmacy_id, p_day, p_shift);
  if not found then
    raise exception 'invalid_shift';
  end if;
  select m.ended_at into v_ended from private.shift_marks m
  where m.pharmacy_id = p_pharmacy_id and m.day = p_day and m.shift_no = p_shift;
  if v_ended is null then
    if p_now < v_w.planned_end then
      raise exception 'shift_not_due';
    end if;
    if p_now >= v_w.expires_at then
      raise exception 'shift_confirm_late';
    end if;
  end if;
  insert into private.shift_marks as m (pharmacy_id, day, shift_no, scheduled_end, ended_at, confirmed_by)
  values (p_pharmacy_id, p_day, p_shift, v_w.planned_end, coalesce(v_ended, p_now), p_user)
  on conflict (pharmacy_id, day, shift_no) do update
    set ended_at = excluded.ended_at, confirmed_by = excluded.confirmed_by where m.ended_at is null;
  get diagnostics v_done = row_count;
  select m.ended_at into v_ended from private.shift_marks m
  where m.pharmacy_id = p_pharmacy_id and m.day = p_day and m.shift_no = p_shift;
  return jsonb_build_object('confirmed', v_done = 1, 'ended_at', v_ended);
end;
$$;

create function private.snooze_shift_at(p_pharmacy_id uuid, p_day date, p_shift integer, p_minutes integer, p_now timestamptz)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_w record;
  v_until timestamptz;
begin
  if p_minutes is null or p_minutes not in (5, 10, 15, 30) then
    raise exception 'invalid_input';
  end if;
  select * into v_w from private.shift_window(p_pharmacy_id, p_day, p_shift);
  if not found then
    raise exception 'invalid_shift';
  end if;
  if p_now < v_w.planned_end then
    raise exception 'shift_not_due';
  end if;
  if p_now >= v_w.expires_at
     or exists (select 1 from private.shift_marks m where m.pharmacy_id = p_pharmacy_id and m.day = p_day
                and m.shift_no = p_shift and m.ended_at is not null) then
    raise exception 'shift_confirm_late';
  end if;
  -- Never past the delay.
  v_until := least(p_now + make_interval(mins => p_minutes), v_w.expires_at);
  insert into private.shift_marks (pharmacy_id, day, shift_no, scheduled_end, snoozed_until)
  values (p_pharmacy_id, p_day, p_shift, v_w.planned_end, v_until)
  on conflict (pharmacy_id, day, shift_no) do update set snoozed_until = excluded.snoozed_until;
  return jsonb_build_object('snoozed_until', v_until);
end;
$$;

revoke all on function private.shift_window(uuid, date, integer), private.shift_state_at(uuid, timestamptz),
  private.confirm_shift_at(uuid, date, integer, uuid, timestamptz),
  private.snooze_shift_at(uuid, date, integer, integer, timestamptz) from public, anon, authenticated;

-- Errors: not_member, viewer_read_only, subscription_inactive.
create function public.shift_state(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  return private.shift_state_at(p_pharmacy_id, now());
end;
$$;

-- Errors: those above, and invalid_shift, shift_not_due, shift_confirm_late.
create function public.confirm_shift(p_pharmacy_id uuid, p_day date, p_shift integer)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  return private.confirm_shift_at(p_pharmacy_id, p_day, p_shift, (select auth.uid()), now());
end;
$$;

-- p_minutes: 5, 10, 15 or 30. Errors: those of confirm_shift, and invalid_input.
create function public.snooze_shift(p_pharmacy_id uuid, p_day date, p_shift integer, p_minutes integer)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  return private.snooze_shift_at(p_pharmacy_id, p_day, p_shift, p_minutes, now());
end;
$$;

revoke all on function public.shift_state(uuid), public.confirm_shift(uuid, date, integer),
  public.snooze_shift(uuid, date, integer, integer) from public, anon;
grant execute on function public.shift_state(uuid), public.confirm_shift(uuid, date, integer),
  public.snooze_shift(uuid, date, integer, integer) to authenticated;

notify pgrst, 'reload schema';
