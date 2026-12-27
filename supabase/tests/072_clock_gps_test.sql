-- Dawaï — test of 072_clock_gps. Paste into the SQL Editor (after 072) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح » (17 rows).
create or replace function pg_temp.test_072()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid(); w uuid := gen_random_uuid(); x uuid := gen_random_uuid();
  as_o text; as_w text; as_x text;
  a uuid; j jsonb; got text; open_now boolean; m text;
  dev text := 'test072-approved-computer-token';
  here jsonb; far jsonb;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't072.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 072"}'),
      (w, 't072.w@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 072"}'),
      (x, 't072.x@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 072"}');
    insert into public.pharmacies (name, quartier, owner_id, lat, lng, checkin_radius_m, demo_mode)
    values ('Test 072', 'ksar', o, 18.0858, -15.9785, 100, false) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, w, 'worker', 'active')
    on conflict (pharmacy_id, user_id) do nothing;
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    here := '{"lat":18.0859,"lng":-15.9785,"accuracy":15,"age_s":2,"mock":false}';
    far := '{"lat":18.0958,"lng":-15.9785,"accuracy":15,"age_s":2,"mock":false}';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);

    step := 'refusals';
    j := public.clock_in_here(a, far);
    names := array_append(names, '~1.1 km away: too_far with the distance'::text);
    oks := array_append(oks, j ->> 'result' = 'too_far' and (j ->> 'distance_m')::int between 1000 and 1200); details := array_append(details, j::text);
    j := public.clock_in_here(a, null);
    names := array_append(names, 'no position: location_required'::text); oks := array_append(oks, j ->> 'result' = 'location_required'); details := array_append(details, j::text);
    j := public.clock_in_here(a, here || '{"mock":true}');
    names := array_append(names, 'simulated position refused'::text); oks := array_append(oks, j ->> 'result' = 'mock_location'); details := array_append(details, j::text);
    j := public.clock_in_here(a, here || '{"age_s":300}');
    names := array_append(names, 'old fix refused'::text); oks := array_append(oks, j ->> 'result' = 'location_stale'); details := array_append(details, j::text);
    j := public.clock_in_here(a, here || '{"accuracy":900}');
    names := array_append(names, 'vague fix refused'::text); oks := array_append(oks, j ->> 'result' = 'location_inaccurate'); details := array_append(details, j::text);

    step := 'clock in';
    j := public.clock_in_here(a, here);
    perform set_config('role', 'postgres', true);
    select s.is_open into open_now from public.pharmacy_status s where s.pharmacy_id = a;
    select t.method into m from public.attendance t where t.pharmacy_id = a and t.user_id = w and t.check_out_at is null;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'inside: ok, method gps'::text); oks := array_append(oks, j ->> 'result' = 'ok' and m = 'gps'); details := array_append(details, j::text || ' ' || coalesce(m, '-'));
    names := array_append(names, 'the pharmacy is open for citizens'::text); oks := array_append(oks, open_now); details := array_append(details, open_now::text);
    j := public.clock_in_here(a, here);
    names := array_append(names, 'twice: already_checked_in'::text); oks := array_append(oks, j ->> 'result' = 'already_checked_in'); details := array_append(details, j::text);

    step := 'clock out';
    j := public.clock_out_here(a, far);
    names := array_append(names, 'leaving from far is refused'::text); oks := array_append(oks, j ->> 'result' = 'too_far'); details := array_append(details, j::text);
    j := public.clock_out_here(a, here);
    perform set_config('role', 'postgres', true);
    select s.is_open into open_now from public.pharmacy_status s where s.pharmacy_id = a;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'leaving from inside: ok'::text); oks := array_append(oks, j ->> 'result' = 'ok'); details := array_append(details, j::text);
    names := array_append(names, 'the pharmacy is closed for citizens'::text); oks := array_append(oks, not open_now); details := array_append(details, open_now::text);
    j := public.clock_out_here(a, here);
    names := array_append(names, 'leaving twice: not_checked_in'::text); oks := array_append(oks, j ->> 'result' = 'not_checked_in'); details := array_append(details, j::text);

    step := 'approved computer';
    perform set_config('request.jwt.claims', as_o, true);
    perform public.approve_sale_device(a, dev, 'Caisse');
    perform set_config('request.jwt.claims', as_w, true);
    j := public.clock_in_here(a, null, dev);
    names := array_append(names, 'approved computer: no position needed'::text); oks := array_append(oks, j ->> 'result' = 'ok'); details := array_append(details, j::text);
    j := public.clock_out_here(a, null, dev);
    names := array_append(names, 'approved computer: leaving too'::text); oks := array_append(oks, j ->> 'result' = 'ok'); details := array_append(details, j::text);

    step := 'demo mode';
    perform set_config('role', 'postgres', true);
    update public.pharmacies set demo_mode = true where id = a;
    perform set_config('role', 'authenticated', true);
    j := public.clock_in_here(a, null);
    names := array_append(names, 'demo mode: no position needed'::text); oks := array_append(oks, j ->> 'result' = 'ok'); details := array_append(details, j::text);

    step := 'stranger';
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.clock_in_here(a, here); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a stranger cannot clock in there'::text); oks := array_append(oks, got = 'not_member'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'anon cannot call them'::text);
    oks := array_append(oks, not has_function_privilege('anon', 'public.clock_in_here(uuid,jsonb,text)', 'execute')
      and not has_function_privilege('anon', 'public.clock_out_here(uuid,jsonb,text)', 'execute')
      and not has_function_privilege('authenticated', 'private.clock_here(text,uuid,jsonb,text)', 'execute'));
    details := array_append(details, 'privileges'::text);

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text); oks := array_append(oks, false);
      details := array_append(details, 'SQLSTATE ' || sqlstate || ': ' || sqlerrm || ' (step: ' || step || ')');
    end if;
  end;
  perform set_config('role', 'postgres', true);
  return query select u.n, case when u.k then 'نجح' else 'فشل' end, u.d from unnest(names, oks, details) as u(n, k, d);
end;
$fn$;

select * from pg_temp.test_072();
