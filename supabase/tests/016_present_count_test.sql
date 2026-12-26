-- Dawaï — test of 016_present_count. Paste into the SQL Editor (after 016) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_016()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  a uuid := gen_random_uuid();  -- owner
  w uuid := gen_random_uuid();  -- active worker
  p uuid := gen_random_uuid();  -- pending worker
  c uuid := gen_random_uuid();  -- anonymous citizen
  ph uuid;
  n int;
  got text;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    -- ------------------------------------------------------------------ setup
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (a, 't016.owner@dawai.test',   'authenticated', 'authenticated', false, '{"full_name":"Owner"}'),
      (w, 't016.worker@dawai.test',  'authenticated', 'authenticated', false, '{"full_name":"Worker"}'),
      (p, 't016.pending@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Pending"}'),
      (c, null,                      'authenticated', 'authenticated', true,  '{}');

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    ph := (public.create_pharmacy('Pharmacie Test 016', 'ksar', null, '+22222456789', null, 18.1, -15.98, null) ->> 'id')::uuid;

    perform set_config('role', 'postgres', true);
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (ph, w, 'worker', 'active'), (ph, p, 'worker', 'pending');
    perform set_config('role', 'authenticated', true);

    -- ------------------------------------------------------------------ counting
    n := public.present_count(ph);
    names := array_append(names, 'nobody checked in -> 0'::text); oks := array_append(oks, n = 0); details := array_append(details, n::text);

    perform set_config('role', 'postgres', true);
    insert into public.attendance (pharmacy_id, user_id, check_in_at, method) values
      (ph, a, now() - interval '2 hours', 'face'),
      (ph, w, now() - interval '1 hour', 'face');
    insert into public.attendance (pharmacy_id, user_id, check_in_at, check_out_at, method) values
      (ph, w, now() - interval '1 day', now() - interval '20 hours', 'face');
    perform set_config('role', 'authenticated', true);

    n := public.present_count(ph);
    names := array_append(names, 'owner sees 2 present (closed shift not counted)'::text); oks := array_append(oks, n = 2); details := array_append(details, n::text);

    perform set_config('request.jwt.claims', json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    n := public.present_count(ph);
    names := array_append(names, 'active worker sees the same count'::text); oks := array_append(oks, n = 2); details := array_append(details, n::text);

    select count(*) into n from public.attendance where pharmacy_id = ph;
    names := array_append(names, 'worker still reads only own rows'::text); oks := array_append(oks, n = 2); details := array_append(details, ('rows visible = ' || n)::text);

    -- ------------------------------------------------------------------ refusals
    perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    begin perform public.present_count(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'pending worker refused'::text); oks := array_append(oks, got = 'not_member'); details := array_append(details, got);

    perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text, true);
    begin perform public.present_count(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anonymous user refused'::text); oks := array_append(oks, got = 'anonymous_not_allowed'); details := array_append(details, got);

    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    begin perform public.present_count(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anon role refused'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);

    -- ------------------------------------------------------------------ 015 rule still holds
    -- Every client-callable function in public is guarded, except the 3 allowed ones.
    select string_agg(pr.oid::regprocedure::text, ', ') into got
    from pg_proc pr
    join pg_namespace s on s.oid = pr.pronamespace
    where s.nspname = 'public'
      and has_function_privilege('authenticated', pr.oid, 'execute')
      and pr.proname not in ('create_reservation', 'cancel_reservation', 'get_medicine_availability', 'search_medicines', 'get_pharmacy_services',
                            'get_pharmacy_medicine_level', 'get_medicine_stock_levels', 'get_pharmacy_hours', 'find_medicine_by_barcode', 'delete_my_account',
                            'register_push_token', 'unregister_push_token', -- 032: anonymous citizens too
                            'offline_catalog', 'offline_pharmacy_hours')
      and not exists (select 1 from pg_depend d where d.objid = pr.oid and d.deptype = 'e')
      and pr.prosrc not like '%private.assert_not_anonymous%';
    names := array_append(names, 'every other public function is guarded'::text); oks := array_append(oks, got is null); details := array_append(details, coalesce('unguarded: ' || got, 'none unguarded'));

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
      oks := array_append(oks, false);
      details := array_append(details, format('SQLSTATE %s: %s (after: %s)', sqlstate, sqlerrm,
        coalesce(names[array_length(names, 1) - 1], 'setup')));
    end if;
  end;

  return query
    select t.t_name, case when t.t_ok then 'نجح' else 'فشل' end, t.t_detail
    from unnest(names, oks, details) with ordinality as t(t_name, t_ok, t_detail, t_i)
    order by t.t_i;
end;
$fn$;

select * from pg_temp.test_016();
