-- Dawaï — test of 083_shift_change. Paste into the SQL Editor (after 083) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_083()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid(); w uuid := gen_random_uuid(); v uuid := gen_random_uuid();
  as_o text; as_w text; as_v text;
  a uuid; j jsonb; got text; got2 text; q integer;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
  -- A Monday of a past week, and the Saturday and Sunday after it (Nouakchott = UTC).
  mon date := date_trunc('week', (now() at time zone 'Africa/Nouakchott')::date - 14)::date;
  t0 timestamptz;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't083.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"O 083"}'),
      (w, 't083.w@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W 083"}'),
      (v, 't083.v@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"V 083","account_kind":"viewer"}');
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 083', 'ksar', o, 18.1, -15.97) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, o, 'owner', 'active'), (a, w, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    t0 := mon::timestamp at time zone 'Africa/Nouakchott';

    -- Two shifts from that Monday: the change is planned at 16:00, the delay is 60 minutes.
    insert into private.shift_settings (pharmacy_id, effective_from, starts) values (a, mon, array['08:00', '16:00']::time[]);

    step := 'state';
    j := private.shift_state_at(a, t0 + interval '10 hours');
    names := array_append(names, '10:00: first shift, nothing asked, the next end at 16:00'::text);
    oks := array_append(oks, (j ->> 'shift_no')::int = 1 and (j ->> 'count')::int = 2 and j -> 'pending' = 'null'::jsonb
      and (j -> 'next' ->> 'planned_end')::timestamptz = t0 + interval '16 hours');
    details := array_append(details, j::text);
    j := private.shift_state_at(a, t0 + interval '16:10');
    names := array_append(names, '16:10: the change of shift 1 is waiting, until 17:00'::text);
    oks := array_append(oks, (j ->> 'shift_no')::int = 1 and (j -> 'pending' ->> 'shift_no')::int = 1
      and (j -> 'pending' ->> 'expires_at')::timestamptz = t0 + interval '17 hours' and j -> 'pending' ->> 'snoozed_until' is null);
    details := array_append(details, j::text);
    j := private.shift_state_at(a, t0 + interval '17 hours');
    names := array_append(names, '17:00 unconfirmed: second shift, nothing asked'::text);
    oks := array_append(oks, (j ->> 'shift_no')::int = 2 and j -> 'pending' = 'null'::jsonb); details := array_append(details, j::text);
    j := private.shift_state_at(a, (mon + 5)::timestamp at time zone 'Africa/Nouakchott' + interval '16:10');
    names := array_append(names, 'a Saturday: one shift, nothing asked'::text);
    oks := array_append(oks, (j ->> 'count')::int = 1 and j -> 'pending' = 'null'::jsonb and j -> 'next' = 'null'::jsonb); details := array_append(details, j::text);

    step := 'postponing';
    begin perform private.snooze_shift_at(a, mon, 1, 10, t0 + interval '15:59'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'nothing to postpone before the end'::text); oks := array_append(oks, got = 'shift_not_due'); details := array_append(details, got);
    begin perform private.snooze_shift_at(a, mon, 1, 45, t0 + interval '16:10'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, '45 minutes is not offered'::text); oks := array_append(oks, got = 'invalid_input'); details := array_append(details, got);
    j := private.snooze_shift_at(a, mon, 1, 15, t0 + interval '16:10');
    got := private.shift_state_at(a, t0 + interval '16:12') -> 'pending' ->> 'snoozed_until';
    names := array_append(names, 'postponed 15 minutes: every device reads 16:25'::text);
    oks := array_append(oks, (j ->> 'snoozed_until')::timestamptz = t0 + interval '16:25' and got::timestamptz = t0 + interval '16:25'); details := array_append(details, j::text);
    j := private.snooze_shift_at(a, mon, 1, 30, t0 + interval '16:50');
    names := array_append(names, 'never past the delay: 17:00'::text); oks := array_append(oks, (j ->> 'snoozed_until')::timestamptz = t0 + interval '17 hours'); details := array_append(details, j::text);
    begin perform private.snooze_shift_at(a, mon, 1, 5, t0 + interval '17 hours'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the delay over: too late'::text); oks := array_append(oks, got = 'shift_confirm_late'); details := array_append(details, got);

    step := 'confirming';
    begin perform private.confirm_shift_at(a, mon, 1, w, t0 + interval '15:59'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'not before the planned end'::text); oks := array_append(oks, got = 'shift_not_due'); details := array_append(details, got);
    begin perform private.confirm_shift_at(a, mon, 1, w, t0 + interval '17 hours'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'not after the delay'::text); oks := array_append(oks, got = 'shift_confirm_late'); details := array_append(details, got);
    begin perform private.confirm_shift_at(a, mon, 2, w, t0 + interval '16:10'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the last shift has no change to confirm'::text); oks := array_append(oks, got = 'invalid_shift'); details := array_append(details, got);
    j := private.confirm_shift_at(a, mon, 1, w, t0 + interval '16:20');
    names := array_append(names, 'confirmed at 16:20'::text); oks := array_append(oks, (j ->> 'confirmed')::boolean and (j ->> 'ended_at')::timestamptz = t0 + interval '16:20'); details := array_append(details, j::text);
    j := private.confirm_shift_at(a, mon, 1, o, t0 + interval '16:30');
    names := array_append(names, 'a second confirmation keeps the first'::text); oks := array_append(oks, not (j ->> 'confirmed')::boolean and (j ->> 'ended_at')::timestamptz = t0 + interval '16:20'); details := array_append(details, j::text);
    select string_agg(s.shift_no::text, '' order by x.n) into got
    from unnest(array[interval '16:19', interval '16:20']) with ordinality as x(d, n)
    cross join lateral private.shift_of(a, t0 + x.d) s;
    j := private.shift_state_at(a, t0 + interval '16:21');
    names := array_append(names, 'the boundary is 16:20: nothing more asked, shift 1 closable'::text);
    oks := array_append(oks, got = '12' and j -> 'pending' = 'null'::jsonb and (j ->> 'shift_no')::int = 2
      and not private.shift_pending(a, mon, 1, t0 + interval '16:21'));
    details := array_append(details, got || ' ' || j::text);

    step := 'past midnight';
    -- From Tuesday the change is at 23:30: its delay runs to 00:30.
    insert into private.shift_settings (pharmacy_id, effective_from, starts) values (a, mon + 1, array['08:00', '23:30']::time[]);
    j := private.shift_state_at(a, t0 + interval '2 days 10 minutes');
    names := array_append(names, 'at 00:10 the change of the evening before is still asked'::text);
    oks := array_append(oks, (j -> 'pending' ->> 'day')::date = mon + 1 and (j ->> 'day')::date = mon + 2); details := array_append(details, j::text);

    step := 'rights';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    j := public.shift_state(a);
    names := array_append(names, 'a worker reads the state'::text); oks := array_append(oks, j ->> 'day' = today::text); details := array_append(details, j::text);
    begin perform public.confirm_shift(a, mon, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.snooze_shift(a, mon - 7, 1, 5); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    names := array_append(names, 'he calls both actions (already confirmed; a day without shifts)'::text);
    oks := array_append(oks, got = 'no error' and got2 = 'invalid_shift'); details := array_append(details, got || ' / ' || got2);
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.shift_state(a); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.confirm_shift(a, mon, 1); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    names := array_append(names, 'a viewer is refused'::text); oks := array_append(oks, got = 'viewer_read_only' and got2 = 'viewer_read_only'); details := array_append(details, got || ' / ' || got2);
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
    begin perform public.shift_state(a); got := 'no error'; exception when others then got := sqlstate; end;
    names := array_append(names, 'anon cannot call it'::text); oks := array_append(oks, got = '42501'); details := array_append(details, got);

    raise exception 'rollback_test';
  exception
    when others then
      if sqlerrm <> 'rollback_test' then
        names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
        oks := array_append(oks, false);
        details := array_append(details, format('SQLSTATE %s: %s (after: %s)', sqlstate, sqlerrm, coalesce(names[array_length(names, 1)], step)));
      end if;
  end;
  return query
    select u.n, case when u.ok then 'نجح' else 'فشل' end, u.d
    from unnest(names, oks, details) as u(n, ok, d);
end;
$fn$;
select * from pg_temp.test_083();
