-- Dawaï — 015 wrappers and clocking in / out. Paste into the SQL Editor and run (read-only:
-- everything is rolled back; only the result table is returned).
-- Checks:
--   1. every 015 wrapper has exactly the arguments (names, types, defaults) and result of the
--      original it calls in private;
--   2. check_in / check_out through the wrappers, with a normal pharmacist account and a
--      synthetic 1024-number face: every result code, and the same answer as the original.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_015_clock()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- pharmacist (owner), normal account
  x uuid := gen_random_uuid();   -- signed in, member of no pharmacy
  c uuid := gen_random_uuid();   -- anonymous citizen
  ph uuid;
  face jsonb;                    -- the pharmacist's face (enrolled)
  other jsonb;                   -- someone else's face
  short jsonb;                   -- not an embedding (500 numbers)
  as_owner text;
  j jsonb;
  j2 jsonb;
  got text;
  n int;
  lat0 constant double precision := 18.1;
  lng0 constant double precision := -15.98;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    -- ------------------------------------------------------------------ 1. signatures
    select string_agg(format('%s: public(%s) → %s / private(%s) → %s', pub.proname,
             pg_get_function_arguments(pub.oid), pg_get_function_result(pub.oid),
             pg_get_function_arguments(prv.oid), pg_get_function_result(prv.oid)), ' | ')
      into got
    from pg_proc pub
    join pg_namespace ns on ns.oid = pub.pronamespace and ns.nspname = 'public'
    join pg_proc prv on prv.proname = pub.proname
    join pg_namespace ps on ps.oid = prv.pronamespace and ps.nspname = 'private'
    where pub.prosrc like '%private.assert_not_anonymous%'
      and (pg_get_function_arguments(pub.oid) <> pg_get_function_arguments(prv.oid)
        or pg_get_function_result(pub.oid) <> pg_get_function_result(prv.oid)
        or pub.proretset <> prv.proretset);
    names := array_append(names, 'every wrapper = same arguments and result as its original'::text);
    oks := array_append(oks, got is null); details := array_append(details, coalesce('different: ' || got, 'all identical'));

    select count(*) into n
    from pg_proc pub join pg_namespace ns on ns.oid = pub.pronamespace and ns.nspname = 'public'
    where pub.prosrc like '%private.assert_not_anonymous%'
      and exists (select 1 from pg_proc prv join pg_namespace ps on ps.oid = prv.pronamespace
                  where ps.nspname = 'private' and prv.proname = pub.proname);
    names := array_append(names, 'wrappers compared'::text); oks := array_append(oks, n >= 20); details := array_append(details, n::text);

    select prosrc into got from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where s.nspname = 'public' and p.proname = 'check_in';
    names := array_append(names, 'check_in wrapper passes the 3 arguments'::text);
    oks := array_append(oks, got like '%p_embedding => p_embedding%' and got like '%p_lat => p_lat%' and got like '%p_lng => p_lng%' and got like '%return private.check_in(%');
    details := array_append(details, got);

    select prosrc into got from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where s.nspname = 'public' and p.proname = 'check_out';
    names := array_append(names, 'check_out wrapper passes the 3 arguments'::text);
    oks := array_append(oks, got like '%p_embedding => p_embedding%' and got like '%p_lat => p_lat%' and got like '%p_lng => p_lng%' and got like '%return private.check_out(%');
    details := array_append(details, got);

    -- ------------------------------------------------------------------ setup
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't015c.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner"}'),
      (x, 't015c.nobody@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Nobody"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    select jsonb_agg(sin(i)) into face from generate_series(1, 1024) as i;
    select jsonb_agg(cos(i * 7.0)) into other from generate_series(1, 1024) as i;
    select jsonb_agg(sin(i)) into short from generate_series(1, 500) as i;
    as_owner := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_owner, true);
    ph := (public.create_pharmacy('Pharmacie Test 015c', 'ksar', null, '+22222456789', null, lat0, lng0, null) ->> 'id')::uuid;

    j := public.enroll_face(jsonb_build_array(face), true);
    names := array_append(names, 'enroll_face through the wrapper'::text); oks := array_append(oks, (j ->> 'references')::int = 1); details := array_append(details, j::text);

    j := public.my_face_status();
    names := array_append(names, 'my_face_status through the wrapper'::text); oks := array_append(oks, (j ->> 'enrolled')::boolean); details := array_append(details, j::text);

    -- ------------------------------------------------------------------ 2. check_in: every refusal
    j := public.check_in(face, null, null);
    names := array_append(names, 'check_in without position → location_required'::text); oks := array_append(oks, j ->> 'result' = 'location_required'); details := array_append(details, j::text);

    j := public.check_in(face, lat0 + 0.01, lng0);  -- about 1.1 km north
    names := array_append(names, 'check_in 1 km away → too_far (+ distance)'::text);
    oks := array_append(oks, j ->> 'result' = 'too_far' and (j ->> 'distance_m')::int between 1000 and 1200 and (j ->> 'radius_m')::int = 100);
    details := array_append(details, j::text);

    j := public.check_in(short, lat0, lng0);
    names := array_append(names, 'check_in with 500 numbers → invalid_embedding'::text); oks := array_append(oks, j ->> 'result' = 'invalid_embedding'); details := array_append(details, j::text);

    j := public.check_in(other, lat0, lng0);
    names := array_append(names, 'check_in with another face → face_mismatch'::text); oks := array_append(oks, j ->> 'result' = 'face_mismatch'); details := array_append(details, j::text);

    -- Same call on the original (as the database owner, same user in the JWT): same answer.
    perform set_config('role', 'postgres', true);
    j2 := private.check_in(other, lat0, lng0);
    names := array_append(names, 'original check_in gives the same answer'::text); oks := array_append(oks, j2 = j); details := array_append(details, coalesce(j2::text, 'null'));
    perform set_config('role', 'authenticated', true);

    -- ------------------------------------------------------------------ check_in OK
    j := public.check_in(face, lat0 + 0.0003, lng0);  -- about 33 m
    names := array_append(names, 'check_in with own face at 33 m → ok'::text);
    oks := array_append(oks, j ->> 'result' = 'ok' and j ? 'check_in_at' and (j ->> 'distance_m')::int between 25 and 40);
    details := array_append(details, j::text);

    perform set_config('role', 'postgres', true);
    select count(*) into n from public.attendance where pharmacy_id = ph and user_id = o and check_out_at is null;
    names := array_append(names, 'attendance row created'::text); oks := array_append(oks, n = 1); details := array_append(details, ('open rows = ' || n)::text);
    select count(*) into n from public.pharmacy_status where pharmacy_id = ph and is_open;
    names := array_append(names, 'pharmacy shown open'::text); oks := array_append(oks, n = 1); details := array_append(details, ('open = ' || n)::text);
    perform set_config('role', 'authenticated', true);

    j := public.check_in(face, lat0, lng0);
    names := array_append(names, 'second check_in → already_checked_in'::text); oks := array_append(oks, j ->> 'result' = 'already_checked_in'); details := array_append(details, j::text);

    -- ------------------------------------------------------------------ check_out
    j := public.check_out(other, null, null);
    names := array_append(names, 'check_out with another face → face_mismatch'::text); oks := array_append(oks, j ->> 'result' = 'face_mismatch'); details := array_append(details, j::text);

    j := public.check_out(face, null, null);  -- no position needed (005)
    names := array_append(names, 'check_out with own face, no position → ok'::text); oks := array_append(oks, j ->> 'result' = 'ok' and j ? 'check_out_at'); details := array_append(details, j::text);

    j := public.check_out(face, null, null);
    names := array_append(names, 'second check_out → not_checked_in'::text); oks := array_append(oks, j ->> 'result' = 'not_checked_in'); details := array_append(details, j::text);

    -- ------------------------------------------------------------------ demo_mode: distance ignored
    perform public.set_pharmacy_settings(ph, 100, true);
    j := public.check_in(face, null, null);
    names := array_append(names, 'demo_mode: check_in without position → ok'::text); oks := array_append(oks, j ->> 'result' = 'ok'); details := array_append(details, j::text);

    -- ------------------------------------------------------------------ raised errors keep their key
    perform set_config('request.jwt.claims', json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    begin perform public.check_in(face, lat0, lng0); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'not a member → not_member (key unchanged)'::text); oks := array_append(oks, got = 'not_member'); details := array_append(details, got);

    perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text, true);
    begin perform public.check_in(face, lat0, lng0); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anonymous → anonymous_not_allowed'::text); oks := array_append(oks, got = 'anonymous_not_allowed'); details := array_append(details, got);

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

select * from pg_temp.test_015_clock();
