-- Dawaï — test of 004_face. Paste into the SQL Editor (after 004_face.sql) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Fake "faces" are deterministic 1024-number vectors: same seed + small noise = same person.
create or replace function pg_temp.test_004()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  a uuid := gen_random_uuid();  -- owner (also clocks in)
  w uuid := gen_random_uuid();  -- active worker, no face enrolled
  x uuid := gen_random_uuid();  -- account without a pharmacy
  ph uuid;
  plat double precision := 18.1086875;
  plng double precision := -15.9802344;
  face_a jsonb;      -- owner, reference
  face_a2 jsonb;     -- owner, another photo (small noise)
  face_b jsonb;      -- someone else
  r jsonb;
  got text;
  n int;
  b boolean;
begin
  select jsonb_agg(round(sin(i * 1.1)::numeric, 6) order by i) into face_a from generate_series(1, 1024) i;
  select jsonb_agg(round((sin(i * 1.1) + 0.2 * cos(i * 13.7))::numeric, 6) order by i) into face_a2 from generate_series(1, 1024) i;
  select jsonb_agg(round(sin(i * 2.3)::numeric, 6) order by i) into face_b from generate_series(1, 1024) i;

  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    insert into auth.users (id, email, aud, role, raw_user_meta_data) values
      (a, 't004.owner@dawai.test',  'authenticated', 'authenticated', '{"full_name":"Owner"}'),
      (w, 't004.worker@dawai.test', 'authenticated', 'authenticated', '{"full_name":"Worker"}'),
      (x, 't004.other@dawai.test',  'authenticated', 'authenticated', '{"full_name":"Nobody"}');

    -- ---------- structure (as postgres) ----------
    names := array_append(names, 'pgvector installed'::text); oks := array_append(oks, exists (select 1 from pg_extension where extname = 'vector')); details := array_append(details, ''::text);
    names := array_append(names, 'face table not readable by clients'::text);
    oks := array_append(oks, not has_table_privilege('authenticated', 'private.face_embeddings', 'select')
                   and not has_table_privilege('anon', 'private.face_embeddings', 'select'));
    details := array_append(details, ''::text);
    select relrowsecurity into b from pg_class where oid = 'private.face_embeddings'::regclass;
    names := array_append(names, 'RLS enabled on face table'::text); oks := array_append(oks, b); details := array_append(details, ''::text);

    -- ---------- owner: pharmacy + enrollment ----------
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    ph := (public.create_pharmacy('Pharmacie Test 004', 'tevragh_zeina', null, '+22222456789', null, plat, plng, null) ->> 'id')::uuid;
    perform set_config('role', 'postgres', true);
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (ph, w, 'worker', 'active');
    perform set_config('role', 'authenticated', true);

    begin perform public.enroll_face(jsonb_build_array(face_a), false); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'enroll without consent refused'::text); oks := array_append(oks, got = 'consent_required'); details := array_append(details, got::text);

    begin perform public.enroll_face('[[1,2,3]]'::jsonb, true); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'enroll wrong size refused'::text); oks := array_append(oks, got = 'invalid_embedding'); details := array_append(details, got::text);

    begin perform public.enroll_face((select jsonb_agg(face_a) from generate_series(1, 11)), true); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'enroll more than 10 refused'::text); oks := array_append(oks, got = 'invalid_embedding'); details := array_append(details, got::text);

    r := public.my_face_status();
    names := array_append(names, 'status before enrollment'::text); oks := array_append(oks, (r ->> 'enrolled')::boolean = false); details := array_append(details, (r::text)::text);

    r := public.enroll_face(jsonb_build_array(face_a, face_a2, face_a), true);
    names := array_append(names, 'enroll 3 references'::text); oks := array_append(oks, (r ->> 'references')::int = 3); details := array_append(details, (r::text)::text);

    r := public.enroll_face(jsonb_build_array(face_a, face_a2), true);
    names := array_append(names, 're-enroll replaces old references'::text);
    oks := array_append(oks, (public.my_face_status() ->> 'references')::int = 2); details := array_append(details, ((public.my_face_status())::text)::text);

    begin select count(*) into n from private.face_embeddings; got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'member cannot read embeddings'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got::text);

    -- ---------- check-in ----------
    r := public.check_in(face_a2, plat + 0.01, plng);
    names := array_append(names, 'check_in ~1.1 km away -> too_far'::text); oks := array_append(oks, r ->> 'result' = 'too_far' and (r ->> 'distance_m')::int between 1050 and 1150); details := array_append(details, (r::text)::text);

    r := public.check_in(face_a2, null, null);
    names := array_append(names, 'check_in without location refused'::text); oks := array_append(oks, r ->> 'result' = 'location_required'); details := array_append(details, (r::text)::text);

    r := public.check_in(face_b, plat + 0.0002, plng);
    names := array_append(names, 'check_in with another face -> face_mismatch'::text); oks := array_append(oks, r ->> 'result' = 'face_mismatch'); details := array_append(details, (r::text)::text);

    r := public.check_in('[1,2]'::jsonb, plat, plng);
    names := array_append(names, 'check_in with bad embedding refused'::text); oks := array_append(oks, r ->> 'result' = 'invalid_embedding'); details := array_append(details, (r::text)::text);

    r := public.check_in(face_a2, plat + 0.0002, plng);
    select is_open into b from public.pharmacy_status where pharmacy_id = ph;
    names := array_append(names, 'check_in at the pharmacy -> ok, pharmacy open'::text); oks := array_append(oks, r ->> 'result' = 'ok' and b); details := array_append(details, (r::text || ' is_open=' || b)::text);

    select method || ' / ' || distance_m into got from public.attendance where pharmacy_id = ph and user_id = a and check_out_at is null;
    names := array_append(names, 'attendance row recorded'::text); oks := array_append(oks, got like 'face / 2%'); details := array_append(details, (coalesce(got, 'no row'))::text);

    r := public.check_in(face_a2, plat, plng);
    names := array_append(names, 'second check_in -> already_checked_in'::text); oks := array_append(oks, r ->> 'result' = 'already_checked_in'); details := array_append(details, (r::text)::text);

    -- ---------- check-out ----------
    r := public.check_out(face_b, plat, plng);
    select is_open into b from public.pharmacy_status where pharmacy_id = ph;
    names := array_append(names, 'check_out with another face refused, still open'::text); oks := array_append(oks, r ->> 'result' = 'face_mismatch' and b); details := array_append(details, (r::text)::text);

    r := public.check_out(face_a, plat, plng);
    select is_open into b from public.pharmacy_status where pharmacy_id = ph;
    names := array_append(names, 'check_out -> ok, pharmacy closed'::text); oks := array_append(oks, r ->> 'result' = 'ok' and not b); details := array_append(details, (r::text || ' is_open=' || b)::text);

    r := public.check_out(face_a, plat, plng);
    names := array_append(names, 'check_out again -> not_checked_in'::text); oks := array_append(oks, r ->> 'result' = 'not_checked_in'); details := array_append(details, (r::text)::text);

    -- ---------- worker ----------
    perform set_config('request.jwt.claims', json_build_object('sub', w, 'role', 'authenticated')::text, true);
    r := public.check_in(face_b, plat, plng);
    names := array_append(names, 'worker without face -> no_face_enrolled'::text); oks := array_append(oks, r ->> 'result' = 'no_face_enrolled'); details := array_append(details, (r::text)::text);

    begin perform public.set_pharmacy_settings(ph, 500, true); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker cannot change settings'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got::text);

    -- ---------- settings ----------
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    begin perform public.set_pharmacy_settings(ph, 5, false); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'radius below 10 m refused'::text); oks := array_append(oks, got = 'invalid_radius'); details := array_append(details, got::text);

    perform public.set_pharmacy_settings(ph, 2000, false);
    r := public.check_in(face_a2, plat + 0.01, plng);
    names := array_append(names, 'radius 2000 m -> 1.1 km accepted'::text); oks := array_append(oks, r ->> 'result' = 'ok'); details := array_append(details, (r::text)::text);
    perform public.check_out(face_a2, plat + 0.01, plng);

    perform public.set_pharmacy_settings(ph, 100, true);
    r := public.check_in(face_a2, plat + 0.05, plng);
    names := array_append(names, 'demo_mode -> 5.5 km accepted'::text); oks := array_append(oks, r ->> 'result' = 'ok'); details := array_append(details, (r::text)::text);
    r := public.check_out(face_a2, null, null);
    names := array_append(names, 'demo_mode -> no location accepted'::text); oks := array_append(oks, r ->> 'result' = 'ok'); details := array_append(details, (r::text)::text);

    perform public.set_pharmacy_settings(ph, 100, true);
    r := public.check_in(face_b, plat, plng);
    names := array_append(names, 'demo_mode still checks the face'::text); oks := array_append(oks, r ->> 'result' = 'face_mismatch'); details := array_append(details, (r::text)::text);

    -- ---------- delete ----------
    n := public.delete_my_face();
    r := public.check_in(face_a2, plat, plng);
    names := array_append(names, 'delete_my_face -> data gone'::text); oks := array_append(oks, n = 2 and (public.my_face_status() ->> 'enrolled')::boolean = false and r ->> 'result' = 'no_face_enrolled'); details := array_append(details, ('deleted ' || n || ', ' || r::text)::text);

    -- ---------- account without pharmacy ----------
    perform set_config('request.jwt.claims', json_build_object('sub', x, 'role', 'authenticated')::text, true);
    begin perform public.enroll_face(jsonb_build_array(face_b), true); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'non-member cannot enroll'::text); oks := array_append(oks, got = 'not_member'); details := array_append(details, got::text);

    -- ---------- anonymous ----------
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    begin perform public.check_in(face_a, plat, plng); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anon cannot call check_in'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got::text);
    begin perform public.my_face_status(); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anon cannot call my_face_status'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got::text);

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

select * from pg_temp.test_004();
