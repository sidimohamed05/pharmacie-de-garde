-- Dawaï — test of 005_checkout_no_distance. Paste into the SQL Editor (after 005) and run.
-- Everything it creates is rolled back; only the result table is returned.
create or replace function pg_temp.test_005()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  a uuid := gen_random_uuid();
  ph uuid;
  plat double precision := 18.1086875;
  plng double precision := -15.9802344;
  face_a jsonb;
  face_a2 jsonb;
  face_b jsonb;
  r jsonb;
  b boolean;
begin
  select jsonb_agg(round(sin(i * 1.1)::numeric, 6) order by i) into face_a from generate_series(1, 1024) i;
  select jsonb_agg(round((sin(i * 1.1) + 0.2 * cos(i * 13.7))::numeric, 6) order by i) into face_a2 from generate_series(1, 1024) i;
  select jsonb_agg(round(sin(i * 2.3)::numeric, 6) order by i) into face_b from generate_series(1, 1024) i;

  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    insert into auth.users (id, email, aud, role, raw_user_meta_data)
    values (a, 't005.owner@dawai.test', 'authenticated', 'authenticated', '{"full_name":"Owner"}');

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    ph := (public.create_pharmacy('Pharmacie Test 005', 'ksar', null, '+22222456789', null, plat, plng, null) ->> 'id')::uuid;
    perform public.enroll_face(jsonb_build_array(face_a, face_a2), true);

    r := public.check_in(face_a2, plat + 0.05, plng);
    names := array_append(names, 'check_in still requires the distance'::text); oks := array_append(oks, r ->> 'result' = 'too_far'); details := array_append(details, (r::text)::text);

    r := public.check_in(face_a2, plat + 0.0002, plng);
    names := array_append(names, 'check_in at the pharmacy'::text); oks := array_append(oks, r ->> 'result' = 'ok'); details := array_append(details, (r::text)::text);

    r := public.check_out(face_b, plat + 0.5, plng);
    select is_open into b from public.pharmacy_status where pharmacy_id = ph;
    names := array_append(names, 'check_out with another face refused'::text); oks := array_append(oks, r ->> 'result' = 'face_mismatch' and b); details := array_append(details, (r::text)::text);

    r := public.check_out(face_a, plat + 0.5, plng);
    select is_open into b from public.pharmacy_status where pharmacy_id = ph;
    names := array_append(names, 'check_out 55 km away accepted, pharmacy closed'::text); oks := array_append(oks, r ->> 'result' = 'ok' and not b); details := array_append(details, (r::text || ' is_open=' || b)::text);

    perform public.check_in(face_a2, plat, plng);
    r := public.check_out(face_a2, null, null);
    names := array_append(names, 'check_out without location accepted'::text); oks := array_append(oks, r ->> 'result' = 'ok'); details := array_append(details, (r::text)::text);

    r := public.check_out(face_a2, plat, plng);
    names := array_append(names, 'check_out again -> not_checked_in'::text); oks := array_append(oks, r ->> 'result' = 'not_checked_in'); details := array_append(details, (r::text)::text);

    perform public.delete_my_face();
    perform set_config('role', 'postgres', true);
    insert into public.attendance (pharmacy_id, user_id, method) values (ph, a, 'face');
    perform set_config('role', 'authenticated', true);
    r := public.check_out(face_a2, plat, plng);
    names := array_append(names, 'check_out without enrolled face -> no_face_enrolled'::text); oks := array_append(oks, r ->> 'result' = 'no_face_enrolled'); details := array_append(details, (r::text)::text);

    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    begin perform public.check_out(face_a, plat, plng); r := '"no error"'; exception when others then r := to_jsonb(sqlerrm); end;
    names := array_append(names, 'anon cannot call check_out'::text); oks := array_append(oks, r #>> '{}' like 'permission denied%'); details := array_append(details, (r #>> '{}')::text);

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

select * from pg_temp.test_005();
