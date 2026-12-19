-- Dawaï — test of 015_anonymous_guard. Paste into the SQL Editor (after 015) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_015()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- pharmacist (owner), normal account
  c uuid := gen_random_uuid();   -- anonymous citizen
  c2 uuid := gen_random_uuid();  -- another anonymous citizen
  ph uuid;
  m uuid;
  r1 uuid; r2 uuid; r3 uuid;
  j jsonb;
  n int;
  got text;
  ts timestamptz;
  calls text[][];
  i int;
  as_owner text;
  as_anon text;
begin
  begin
    -- ------------------------------------------------------------------ setup
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o,  't015.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner"}'),
      (c,  null, 'authenticated', 'authenticated', true, '{}'),
      (c2, null, 'authenticated', 'authenticated', true, '{}');
    insert into public.medicines (name, form) values ('Test015 Medicine', 'Comprimé') returning id into m;
    as_owner := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_anon := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text;

    -- ------------------------------------------------------------------ a pharmacist still works (wrappers pass through)
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_owner, true);

    j := public.create_pharmacy('Pharmacie Test 015', 'ksar', null, '+22222456789', null, 18.1, -15.98, null);
    ph := (j ->> 'id')::uuid;
    names := array_append(names, 'pharmacist: create_pharmacy works'::text); oks := array_append(oks, ph is not null); details := array_append(details, j::text);

    got := public.get_join_code(ph);
    names := array_append(names, 'pharmacist: get_join_code works'::text); oks := array_append(oks, got like 'PH-%'); details := array_append(details, coalesce(got, 'null'));

    n := public.set_stock(ph, m, 5);
    names := array_append(names, 'pharmacist: set_stock works'::text); oks := array_append(oks, n = 5); details := array_append(details, n::text);

    n := public.present_count(ph);
    names := array_append(names, 'pharmacist: present_count works'::text); oks := array_append(oks, n = 0); details := array_append(details, n::text);

    names := array_append(names, 'pharmacist: is_anonymous() = false'::text); oks := array_append(oks, not private.is_anonymous()); details := array_append(details, private.is_anonymous()::text);

    begin perform private.get_join_code(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'moved original not callable by clients'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got);

    perform set_config('role', 'postgres', true);
    insert into public.attendance (pharmacy_id, user_id, method) values (ph, o, 'face');  -- pharmacy opens

    -- ------------------------------------------------------------------ anonymous user: every pharmacist RPC refused
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_anon, true);

    names := array_append(names, 'anonymous: is_anonymous() = true'::text); oks := array_append(oks, private.is_anonymous()); details := array_append(details, private.is_anonymous()::text);

    calls := array[
      ['create_pharmacy',            'select public.create_pharmacy(''Anon'', ''ksar'', null, ''+22222456789'', null, 18.1, -15.98, null)'],
      ['join_pharmacy',              'select public.join_pharmacy(''PH-0000'')'],
      ['approve_member',             format('select public.approve_member(%L, %L)', ph, c)],
      ['reject_member',              format('select public.reject_member(%L, %L)', ph, c)],
      ['add_worker_by_email',        format('select public.add_worker_by_email(%L, ''x@dawai.test'')', ph)],
      ['get_join_code',              format('select public.get_join_code(%L)', ph)],
      ['set_stock',                  format('select public.set_stock(%L, %L, 1)', ph, m)],
      ['adjust_stock',               format('select public.adjust_stock(%L, %L, -1)', ph, m)],
      ['remove_from_stock',          format('select public.remove_from_stock(%L, %L)', ph, m)],
      ['add_medicine',               format('select public.add_medicine(%L, ''Anon med'', null, null, null, 1)', ph)],
      ['enroll_face',                'select public.enroll_face(''[]''::jsonb, true)'],
      ['my_face_status',             'select public.my_face_status()'],
      ['delete_my_face',             'select public.delete_my_face()'],
      ['check_in',                   'select public.check_in(''[]''::jsonb, 18.1, -15.98)'],
      ['check_out',                  'select public.check_out(''[]''::jsonb, 18.1, -15.98)'],
      ['set_pharmacy_settings',      format('select public.set_pharmacy_settings(%L, 100, false)', ph)],
      ['sell_medicine',              format('select public.sell_medicine(%L, p_medicine_id => %L)', ph, m)],
      ['link_barcode',               format('select public.link_barcode(%L, %L, ''6111234567890'')', ph, m)],
      ['bulk_import_stock',          format('select public.bulk_import_stock(%L, ''[]''::jsonb, ''add'')', ph)],
      ['present_count',              format('select public.present_count(%L)', ph)],
      ['update_pharmacy',            format('select public.update_pharmacy(%L, ''Anon'', ''ksar'', null, null, null, null, null, null)', ph)],
      ['accept_reservation',         format('select public.accept_reservation(%L)', gen_random_uuid())],
      ['reject_reservation',         format('select public.reject_reservation(%L, ''no'')', gen_random_uuid())],
      ['mark_reservation_collected', format('select public.mark_reservation_collected(%L)', gen_random_uuid())]
    ];
    for i in 1 .. array_length(calls, 1) loop
      begin execute calls[i][2]; got := 'no error'; exception when others then got := sqlerrm; end;
      names := array_append(names, ('anonymous refused: ' || calls[i][1])::text);
      oks := array_append(oks, got = 'anonymous_not_allowed');
      details := array_append(details, got);
    end loop;

    -- Every client-callable function in public is guarded, except the 3 allowed ones.
    -- (Catches a future migration that forgets the guard.)
    select string_agg(p.oid::regprocedure::text, ', ') into got
    from pg_proc p
    join pg_namespace s on s.oid = p.pronamespace
    where s.nspname = 'public'
      and has_function_privilege('authenticated', p.oid, 'execute')
      and p.proname not in ('create_reservation', 'cancel_reservation', 'get_medicine_availability')
      and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
      and p.prosrc not like '%private.assert_not_anonymous%';
    names := array_append(names, 'every other public function is guarded'::text); oks := array_append(oks, got is null); details := array_append(details, coalesce('unguarded: ' || got, 'none unguarded'));

    -- ------------------------------------------------------------------ anonymous user: tables
    select count(*) into n from public.profiles;
    names := array_append(names, 'anonymous reads no profile (not even own)'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows = ' || n)::text);

    select count(*) into n from public.inventory;
    names := array_append(names, 'anonymous reads no stock'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows = ' || n)::text);

    select count(*) into n from public.pharmacy_members;
    names := array_append(names, 'anonymous reads no members'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows = ' || n)::text);

    begin insert into public.medicines (name) values ('Anon medicine'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anonymous cannot add to the catalog'::text); oks := array_append(oks, got like '%row-level security%'); details := array_append(details, got);

    select (select count(*) from public.pharmacies where id = ph)
         + (select count(*) from public.pharmacy_status where pharmacy_id = ph and is_open)
         + (select count(*) from public.medicines where id = m)
         + (select count(*) from public.availability where pharmacy_id = ph and medicine_id = m)
         + (select count(*) from public.get_medicine_availability(m))
      into n;
    names := array_append(names, 'anonymous still reads public data (5 reads)'::text); oks := array_append(oks, n = 5); details := array_append(details, ('found = ' || n || ' / 5')::text);

    -- ------------------------------------------------------------------ anonymous user: reservations allowed
    r1 := (public.create_reservation(ph, m, 1, 'Aminetou', '22456789') ->> 'id')::uuid;
    select expires_at into ts from public.reservations where id = r1;
    names := array_append(names, 'anonymous creates; pending expires in 30 min'::text);
    oks := array_append(oks, ts is not null and abs(extract(epoch from ts - (now() + interval '30 minutes'))) < 2);
    details := array_append(details, coalesce(ts::text, 'null'));

    r2 := (public.create_reservation(ph, m, 1, 'Aminetou', '22456789') ->> 'id')::uuid;
    select count(*) into n from public.reservation_details;
    names := array_append(names, 'anonymous reads own reservations'::text); oks := array_append(oks, n = 2); details := array_append(details, ('rows = ' || n)::text);

    begin perform public.create_reservation(ph, m, 1, 'Aminetou', '22456789'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'limit still 2 active'::text); oks := array_append(oks, got = 'too_many_active'); details := array_append(details, got);

    perform set_config('request.jwt.claims', json_build_object('sub', c2, 'role', 'authenticated', 'is_anonymous', true)::text, true);
    select count(*) into n from public.reservations;
    names := array_append(names, 'another anonymous user sees none'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows = ' || n)::text);

    -- ------------------------------------------------------------------ pending without answer: expired after 30 min
    perform set_config('role', 'postgres', true);
    update public.reservations set expires_at = now() - interval '1 minute' where id = r1;  -- as if 31 min passed
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_anon, true);

    select effective_status into got from public.reservation_details where id = r1;
    names := array_append(names, 'pending past 30 min reads expired'::text); oks := array_append(oks, got = 'expired'); details := array_append(details, coalesce(got, 'absent'));

    r3 := (public.create_reservation(ph, m, 1, 'Aminetou', '22456789') ->> 'id')::uuid;
    names := array_append(names, 'expired pending does not count in the limit'::text); oks := array_append(oks, r3 is not null); details := array_append(details, coalesce(r3::text, 'null'));

    begin perform public.cancel_reservation(r1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'expired pending cannot be cancelled'::text); oks := array_append(oks, got = 'not_active'); details := array_append(details, got);

    perform public.cancel_reservation(r3);
    select status into got from public.reservations where id = r3;
    names := array_append(names, 'anonymous cancels own reservation'::text); oks := array_append(oks, got = 'cancelled'); details := array_append(details, coalesce(got, 'absent'));

    perform set_config('request.jwt.claims', as_owner, true);
    begin perform public.accept_reservation(r1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'expired pending cannot be accepted'::text); oks := array_append(oks, got = 'reservation_expired'); details := array_append(details, got);

    begin perform public.reject_reservation(r1, 'trop tard'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'expired pending cannot be rejected'::text); oks := array_append(oks, got = 'not_active'); details := array_append(details, got);

    j := public.accept_reservation(r2);
    ts := (j ->> 'expires_at')::timestamptz;
    names := array_append(names, 'accepting sets 45 min (replaces the 30)'::text);
    oks := array_append(oks, abs(extract(epoch from ts - (now() + interval '45 minutes'))) < 2); details := array_append(details, j::text);

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      -- Show the real error: its code, its message, and the last step that ran.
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

select * from pg_temp.test_015();
