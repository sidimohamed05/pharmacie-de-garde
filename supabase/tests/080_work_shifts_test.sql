-- Dawaï — test of 080_work_shifts. Paste into the SQL Editor (after 080) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_080()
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
  a uuid; j jsonb; got text; got2 text;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
  -- A Monday of a past week, and the Saturday and Sunday after it (Nouakchott = UTC).
  mon date := date_trunc('week', (now() at time zone 'Africa/Nouakchott')::date - 14)::date;
  t0 timestamptz;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't080.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"O 080"}'),
      (w, 't080.w@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W 080"}'),
      (v, 't080.v@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"V 080","account_kind":"viewer"}');
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 080', 'ksar', o, 18.1, -15.97) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, o, 'owner', 'active'), (a, w, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    t0 := mon::timestamp at time zone 'Africa/Nouakchott';

    step := 'no settings';
    select string_agg(shift_no || ':' || (extract(epoch from to_at - from_at) / 3600)::int, ' ') into got from private.shift_bounds(a, mon);
    names := array_append(names, 'without settings: one shift, the whole day'::text); oks := array_append(oks, got = '1:24'); details := array_append(details, got);

    step := 'rights';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.set_shift_settings(a, array['08:00', '16:00']::time[]); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a worker may not set the shifts'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.set_shift_settings(a, array['08:00', '16:00']::time[]); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a viewer may not'::text); oks := array_append(oks, got = 'viewer_read_only'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.set_shift_settings(a, array['16:00', '08:00']::time[]); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'times must rise'::text); oks := array_append(oks, got = 'invalid_shifts'); details := array_append(details, got);
    begin perform public.set_shift_settings(a, array['08:00', '10:00', '12:00', '14:00']::time[]); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'four shifts are refused'::text); oks := array_append(oks, got = 'invalid_shifts'); details := array_append(details, got);
    begin perform public.set_shift_settings(a, array['08:00', '09:30']::time[], 120); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'boundaries closer than the delay are refused'::text); oks := array_append(oks, got = 'invalid_shifts'); details := array_append(details, got);
    j := public.set_shift_settings(a, array['08:00', '16:00']::time[]);
    names := array_append(names, 'the owner sets two shifts: from tomorrow'::text); oks := array_append(oks, (j ->> 'effective_from')::date = today + 1); details := array_append(details, j::text);
    perform public.set_shift_settings(a, array['08:00', '15:00']::time[], 30);
    perform set_config('request.jwt.claims', as_w, true);
    j := public.get_shift_settings(a);
    names := array_append(names, 'a worker reads: today one shift, the last change pending'::text);
    oks := array_append(oks, not (j ->> 'configured')::boolean and not (j ->> 'can_edit')::boolean and j -> 'starts' = '["00:00"]'::jsonb
      and j -> 'pending' -> 'starts' = '["08:00", "15:00"]'::jsonb and (j -> 'pending' ->> 'max_delay_minutes')::int = 30);
    details := array_append(details, j::text);
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.get_shift_settings(a); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a viewer does not read them'::text); oks := array_append(oks, got = 'viewer_read_only'); details := array_append(details, got);
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
    begin perform public.get_shift_settings(a); got := 'no error'; exception when others then got := sqlstate; end;
    names := array_append(names, 'anon cannot call it'::text); oks := array_append(oks, got = '42501'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);

    step := 'two shifts';
    delete from private.shift_settings where pharmacy_id = a;
    insert into private.shift_settings (pharmacy_id, effective_from, starts) values (a, mon, array['08:00', '16:00']::time[]);
    -- before 08:00, at 15:59:59, at 16:00, at 23:59:59
    select string_agg(s.shift_no::text, '' order by x.n) into got
    from unnest(array[interval '3 hours', interval '15:59:59', interval '16 hours', interval '23:59:59']) with ordinality as x(d, n)
    cross join lateral private.shift_of(a, t0 + x.d) s;
    names := array_append(names, 'the night goes to the first shift, 16:00 begins the second'::text); oks := array_append(oks, got = '1122'); details := array_append(details, got);
    select s.day || ' ' || s.shift_no into got from private.shift_of(a, t0 + interval '1 day') s;
    names := array_append(names, 'midnight begins the next day'::text); oks := array_append(oks, got = (mon + 1) || ' 1'); details := array_append(details, got);

    step := 'weekend';
    select count(*)::text || ' ' || min(extract(epoch from to_at - from_at) / 3600)::int into got from private.shift_bounds(a, mon + 5);
    select count(*)::text || ' ' || min(extract(epoch from to_at - from_at) / 3600)::int into got2 from private.shift_bounds(a, mon + 6);
    names := array_append(names, 'Saturday and Sunday: one shift'::text); oks := array_append(oks, got = '1 24' and got2 = '1 24'); details := array_append(details, got || ' / ' || got2);
    select count(*)::text into got from private.shift_bounds(a, mon + 4);
    names := array_append(names, 'Friday keeps its two shifts'::text); oks := array_append(oks, got = '2'); details := array_append(details, got);

    step := 'waiting for the confirmation';
    select s.shift_no::text into got from private.shift_of(a, t0 + interval '16:20', t0 + interval '16:30') s;
    select s.shift_no::text into got2 from private.shift_of(a, t0 + interval '16:20', t0 + interval '17:00') s;
    names := array_append(names, 'not confirmed: open during the delay, then the planned time'::text); oks := array_append(oks, got = '1' and got2 = '2'); details := array_append(details, got || ' then ' || got2);
    insert into private.shift_marks (pharmacy_id, day, shift_no, scheduled_end, snoozed_until)
    values (a, mon, 1, t0 + interval '16 hours', t0 + interval '16:15');
    select s.shift_no::text into got from private.shift_of(a, t0 + interval '16:20') s;
    names := array_append(names, 'a postponement alone moves no boundary'::text); oks := array_append(oks, got = '2'); details := array_append(details, got);
    update private.shift_marks set ended_at = t0 + interval '16:25' where pharmacy_id = a;
    select string_agg(s.shift_no::text, '' order by x.n) into got
    from unnest(array[interval '16:24:59', interval '16:25']) with ordinality as x(d, n)
    cross join lateral private.shift_of(a, t0 + x.d) s;
    names := array_append(names, 'confirmed at 16:25: that is the boundary'::text); oks := array_append(oks, got = '12'); details := array_append(details, got);

    step := 'three shifts and history';
    insert into private.shift_settings (pharmacy_id, effective_from, starts) values (a, mon + 1, array['00:00', '08:00', '16:00']::time[]);
    select string_agg(shift_no || '=' || extract(epoch from to_at - from_at) / 3600, ' ' order by shift_no) into got from private.shift_bounds(a, mon + 1);
    select bool_and(ok)::text into got2 from (
      select from_at = coalesce(lag(to_at) over (order by shift_no), (mon + 1)::timestamp at time zone 'Africa/Nouakchott') as ok
      from private.shift_bounds(a, mon + 1)) z;
    names := array_append(names, 'three shifts of 8 hours, no gap'::text);
    oks := array_append(oks, (select array_agg((to_at - from_at) order by shift_no) from private.shift_bounds(a, mon + 1))
      = array[interval '8 hours', interval '8 hours', interval '8 hours'] and got2 = 'true');
    details := array_append(details, got);
    select count(*)::text into got from private.shift_bounds(a, mon);
    names := array_append(names, 'the day before the change keeps its two shifts'::text); oks := array_append(oks, got = '2'); details := array_append(details, got);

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
select * from pg_temp.test_080();
