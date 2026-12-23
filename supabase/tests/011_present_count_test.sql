-- Dawaï — test of 011_present_count. Paste into the SQL Editor (after 011) and run.
-- Everything it creates is rolled back; only the result table is returned.
create or replace function pg_temp.test_011()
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
  ph uuid;
  n int;
  got text;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    insert into auth.users (id, email, aud, role, raw_user_meta_data) values
      (a, 't011.owner@dawai.test',   'authenticated', 'authenticated', '{"full_name":"Owner"}'),
      (w, 't011.worker@dawai.test',  'authenticated', 'authenticated', '{"full_name":"Worker"}'),
      (p, 't011.pending@dawai.test', 'authenticated', 'authenticated', '{"full_name":"Pending"}');

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    ph := (public.create_pharmacy('Pharmacie Test 011', 'ksar', null, '+22222456789', null, 18.1, -15.98, null) ->> 'id')::uuid;

    perform set_config('role', 'postgres', true);
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (ph, w, 'worker', 'active'), (ph, p, 'worker', 'pending');
    perform set_config('role', 'authenticated', true);

    n := public.present_count(ph);
    names := array_append(names, 'nobody checked in -> 0'::text); oks := array_append(oks, n = 0); details := array_append(details, (n::text)::text);

    perform set_config('role', 'postgres', true);
    insert into public.attendance (pharmacy_id, user_id, check_in_at, method) values
      (ph, a, now() - interval '2 hours', 'face'),
      (ph, w, now() - interval '1 hour', 'face');
    insert into public.attendance (pharmacy_id, user_id, check_in_at, check_out_at, method) values
      (ph, w, now() - interval '1 day', now() - interval '20 hours', 'face');
    perform set_config('role', 'authenticated', true);

    n := public.present_count(ph);
    names := array_append(names, 'owner sees 2 present (closed shift not counted)'::text); oks := array_append(oks, n = 2); details := array_append(details, (n::text)::text);

    perform set_config('request.jwt.claims', json_build_object('sub', w, 'role', 'authenticated')::text, true);
    n := public.present_count(ph);
    names := array_append(names, 'worker sees the same count'::text); oks := array_append(oks, n = 2); details := array_append(details, (n::text)::text);

    select count(*) into n from public.attendance where pharmacy_id = ph;
    names := array_append(names, 'worker still reads only own rows'::text); oks := array_append(oks, n = 2); details := array_append(details, ('rows visible = ' || n)::text);

    perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
    begin perform public.present_count(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'pending worker refused'::text); oks := array_append(oks, got = 'not_member'); details := array_append(details, got::text);

    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    begin perform public.present_count(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anon refused'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got::text);

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text); oks := array_append(oks, false); details := array_append(details, sqlerrm::text);
    end if;
  end;

  return query
    select t.t_name, case when t.t_ok then 'نجح' else 'فشل' end, t.t_detail
    from unnest(names, oks, details) with ordinality as t(t_name, t_ok, t_detail, t_i)
    order by t.t_i;
end;
$fn$;

select * from pg_temp.test_011();
