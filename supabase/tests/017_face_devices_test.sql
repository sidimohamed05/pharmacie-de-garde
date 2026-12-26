-- Dawaï — 017 face devices. Paste into the SQL Editor after the migration and run
-- (everything is rolled back; only the result table is returned).
-- Synthetic 1024-number faces: "phone", "laptop", "tablet" and "stranger" do not match each
-- other, like the same person seen by two very different cameras.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_017()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- pharmacist (owner)
  x uuid := gen_random_uuid();   -- signed in, member of no pharmacy
  c uuid := gen_random_uuid();   -- anonymous citizen
  d1 uuid := gen_random_uuid();
  d2 uuid := gen_random_uuid();
  d3 uuid := gen_random_uuid();
  ph uuid;
  phone jsonb; laptop jsonb; tablet jsonb; stranger jsonb; short jsonb;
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
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't017.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner"}'),
      (x, 't017.nobody@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Nobody"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    select jsonb_agg(sin(i)), jsonb_agg(cos(i * 7.0)), jsonb_agg(sin(i * 3.0)), jsonb_agg(cos(i * 5.0))
      into phone, laptop, tablet, stranger from generate_series(1, 1024) as i;
    select jsonb_agg(sin(i)) into short from generate_series(1, 500) as i;
    as_owner := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_owner, true);
    ph := (public.create_pharmacy('Pharmacie Test 017', 'ksar', null, '+22222456789', null, lat0, lng0, null) ->> 'id')::uuid;

    -- ------------------------------------------------------------------ app already online (2 arguments)
    j := public.enroll_face(p_embeddings => jsonb_build_array(phone), p_consent => true);
    names := array_append(names, 'old call with 2 arguments still works'::text); oks := array_append(oks, coalesce((j ->> 'references')::int = 1 and (j ->> 'devices')::int = 1, false)); details := array_append(details, coalesce(j::text, 'null'));
    j := public.check_in(laptop, lat0, lng0);
    names := array_append(names, 'before: laptop face refused (the reported problem)'::text); oks := array_append(oks, coalesce(j ->> 'result' = 'face_mismatch', false)); details := array_append(details, coalesce(j::text, 'null'));

    -- ------------------------------------------------------------------ second device
    j := public.enroll_face(jsonb_build_array(laptop), true, d1, 'computer');
    names := array_append(names, 'enroll on the laptop adds a device'::text); oks := array_append(oks, coalesce((j ->> 'devices')::int = 2, false)); details := array_append(details, coalesce(j::text, 'null'));
    j := public.check_in(laptop, lat0, lng0);
    names := array_append(names, 'check_in from the laptop = ok'::text); oks := array_append(oks, coalesce(j ->> 'result' = 'ok', false)); details := array_append(details, coalesce(j::text, 'null'));
    j := public.check_out(laptop, null, null);
    names := array_append(names, 'check_out from the laptop = ok'::text); oks := array_append(oks, coalesce(j ->> 'result' = 'ok', false)); details := array_append(details, coalesce(j::text, 'null'));
    j := public.check_in(phone, lat0, lng0);
    names := array_append(names, 'check_in from the phone = ok'::text); oks := array_append(oks, coalesce(j ->> 'result' = 'ok', false)); details := array_append(details, coalesce(j::text, 'null'));
    j := public.check_out(phone, null, null);
    names := array_append(names, 'check_out from the phone = ok'::text); oks := array_append(oks, coalesce(j ->> 'result' = 'ok', false)); details := array_append(details, coalesce(j::text, 'null'));
    j := public.check_in(stranger, lat0, lng0);
    names := array_append(names, 'another face is still refused'::text); oks := array_append(oks, coalesce(j ->> 'result' = 'face_mismatch', false)); details := array_append(details, coalesce(j::text, 'null'));

    j := public.my_face_status();
    names := array_append(names, 'status lists both devices'::text); oks := array_append(oks, coalesce((j ->> 'enrolled')::boolean and (j ->> 'references')::int = 2 and jsonb_array_length(j -> 'devices') = 2 and (j ->> 'max_devices')::int = 3, false)); details := array_append(details, coalesce(j::text, 'null'));
    names := array_append(names, 'status never contains the face data'::text); oks := array_append(oks, coalesce(j::text not like '%embedding%' and length(j::text) < 1000, false)); details := array_append(details, coalesce(('length = ' || length(j::text))::text, 'null'));

    -- ------------------------------------------------------------------ same device again, limit
    j := public.enroll_face(jsonb_build_array(laptop, laptop), true, d1, 'computer');
    j2 := public.my_face_status();
    names := array_append(names, 'same device again replaces only its own references'::text); oks := array_append(oks, coalesce((j ->> 'devices')::int = 2 and (j2 ->> 'references')::int = 3, false)); details := array_append(details, coalesce(j2::text, 'null'));
    j := public.enroll_face(jsonb_build_array(tablet), true, d2, 'phone');
    names := array_append(names, 'third device accepted'::text); oks := array_append(oks, coalesce((j ->> 'devices')::int = 3, false)); details := array_append(details, coalesce(j::text, 'null'));
    begin perform public.enroll_face(jsonb_build_array(stranger), true, d3, 'phone'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'fourth device = too_many_devices'::text); oks := array_append(oks, coalesce(got = 'too_many_devices', false)); details := array_append(details, coalesce(got, 'null'));
    j := public.enroll_face(jsonb_build_array(tablet), true, d2, 'phone');
    names := array_append(names, 'at the limit, a known device can enroll again'::text); oks := array_append(oks, coalesce((j ->> 'devices')::int = 3, false)); details := array_append(details, coalesce(j::text, 'null'));

    -- ------------------------------------------------------------------ refusals
    begin perform public.enroll_face(jsonb_build_array(laptop), false, d1, 'computer'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'no consent = consent_required'::text); oks := array_append(oks, coalesce(got = 'consent_required', false)); details := array_append(details, coalesce(got, 'null'));
    begin perform public.enroll_face(jsonb_build_array(laptop), true, d1, 'fridge'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'unknown kind = invalid_device'::text); oks := array_append(oks, coalesce(got = 'invalid_device', false)); details := array_append(details, coalesce(got, 'null'));
    begin perform public.enroll_face(jsonb_build_array(short), true, d1, 'computer'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, '500 numbers = invalid_embedding'::text); oks := array_append(oks, coalesce(got = 'invalid_embedding', false)); details := array_append(details, coalesce(got, 'null'));
    begin perform count(*) from private.face_embeddings; got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'face table not readable by the client'::text); oks := array_append(oks, coalesce(got like 'permission denied%', false)); details := array_append(details, coalesce(got, 'null'));

    -- ------------------------------------------------------------------ another user
    perform set_config('request.jwt.claims', json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    begin perform public.enroll_face(jsonb_build_array(laptop), true, d1, 'computer'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'not a member = not_member'::text); oks := array_append(oks, coalesce(got = 'not_member', false)); details := array_append(details, coalesce(got, 'null'));
    n := public.delete_my_face_device(d1);
    names := array_append(names, 'another user cannot delete my device'::text); oks := array_append(oks, coalesce(n = 0, false)); details := array_append(details, coalesce(n::text, 'null'));
    perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text, true);
    begin perform public.enroll_face(jsonb_build_array(laptop), true, d1, 'computer'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anonymous: enroll refused'::text); oks := array_append(oks, coalesce(got = 'anonymous_not_allowed', false)); details := array_append(details, coalesce(got, 'null'));
    begin perform public.delete_my_face_device(d1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anonymous: delete refused'::text); oks := array_append(oks, coalesce(got = 'anonymous_not_allowed', false)); details := array_append(details, coalesce(got, 'null'));
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    begin perform public.enroll_face(jsonb_build_array(laptop), true, d1, 'computer'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anon role refused'::text); oks := array_append(oks, coalesce(got like 'permission denied%', false)); details := array_append(details, coalesce(got, 'null'));
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_owner, true);

    -- ------------------------------------------------------------------ deletion
    n := public.delete_my_face_device(d1);
    names := array_append(names, 'delete the laptop = its 2 references'::text); oks := array_append(oks, coalesce(n = 2, false)); details := array_append(details, coalesce(n::text, 'null'));
    j := public.check_in(laptop, lat0, lng0);
    names := array_append(names, 'laptop face refused again'::text); oks := array_append(oks, coalesce(j ->> 'result' = 'face_mismatch', false)); details := array_append(details, coalesce(j::text, 'null'));
    n := public.delete_my_face_device(null);
    names := array_append(names, 'delete the references from before 017'::text); oks := array_append(oks, coalesce(n = 1, false)); details := array_append(details, coalesce(n::text, 'null'));
    n := public.delete_my_face();
    j := public.my_face_status();
    names := array_append(names, 'delete_my_face removes the rest'::text); oks := array_append(oks, coalesce(n = 1 and not (j ->> 'enrolled')::boolean and (j -> 'devices') = '[]'::jsonb, false)); details := array_append(details, coalesce(j::text, 'null'));
    perform set_config('role', 'postgres', true);

    -- ------------------------------------------------------------------ 015 rule still holds
    -- Every client-callable function in public is guarded, except the 3 allowed ones.
    select string_agg(pr.oid::regprocedure::text, ', ') into got
    from pg_proc pr
    join pg_namespace s on s.oid = pr.pronamespace
    where s.nspname = 'public'
      and has_function_privilege('authenticated', pr.oid, 'execute')
      and pr.proname not in ('create_reservation', 'cancel_reservation', 'get_medicine_availability', 'search_medicines', 'get_pharmacy_services',
                            'get_pharmacy_medicine_level', 'get_medicine_stock_levels', 'get_pharmacy_hours', 'delete_my_account',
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

select * from pg_temp.test_017();
