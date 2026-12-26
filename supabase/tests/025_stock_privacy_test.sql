-- Dawaï — test of 025_stock_privacy. Paste into the SQL Editor (after 024 and 025) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_025()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner of ph
  w uuid := gen_random_uuid();   -- employee of ph
  x uuid := gen_random_uuid();   -- owner of another pharmacy
  c uuid := gen_random_uuid();   -- citizen (anonymous sign-in)
  ph uuid; ph2 uuid;
  m1 uuid; m2 uuid; m3 uuid; m4 uuid; mu uuid;
  j jsonb;
  n int;
  got text;
  i int;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    -- ------------------------------------------------------------------ setup (postgres)
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't025.owner@dawai.test',  'authenticated', 'authenticated', false, '{"full_name":"Owner"}'),
      (w, 't025.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker"}'),
      (x, 't025.other@dawai.test',  'authenticated', 'authenticated', false, '{"full_name":"Other"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 025', 'ksar', o) returning id into ph;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 025 other', 'arafat', x) returning id into ph2;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (ph, o, 'owner', 'active'), (ph, w, 'worker', 'active'), (ph2, x, 'owner', 'active');
    insert into public.medicines (name, form, verified) values ('Test025 Alpha', 'Comprimé', true) returning id into m1;
    insert into public.medicines (name, form, verified) values ('Test025 Beta', 'Comprimé', true) returning id into m2;
    insert into public.medicines (name, form, verified) values ('Test025 Gamma', 'Comprimé', true) returning id into m3;
    insert into public.medicines (name, form, verified) values ('Test025 Delta', 'Comprimé', true) returning id into m4;
    insert into public.medicines (name, form, verified, proposed_by) values ('Test025 Hidden', 'Comprimé', false, ph) returning id into mu;
    for i in 1..25 loop
      insert into public.medicines (name, form, verified) values ('Test025 Many ' || i, 'Comprimé', true);
    end loop;
    insert into public.inventory (pharmacy_id, medicine_id, quantity) values (ph, m1, 10), (ph, m2, 2), (ph, m3, 0), (ph, mu, 5);
    insert into public.work_schedule (pharmacy_id, user_id, date, start_time, end_time, is_garde)
      values (ph, w, (now() at time zone 'Africa/Nouakchott')::date, '00:00', '23:59', true);

    -- ------------------------------------------------------------------ not signed in (anon)
    perform set_config('role', 'anon', true); perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    begin select count(*) into n from public.availability; got := 'rows = ' || n; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anon: availability table refused'::text); oks := array_append(oks, coalesce(got like 'permission denied%', false)); details := array_append(details, coalesce(got, 'null'));
    begin select count(*) into n from public.inventory; got := 'rows = ' || n; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anon: inventory table refused'::text); oks := array_append(oks, coalesce(got like 'permission denied%', false)); details := array_append(details, coalesce(got, 'null'));
    begin select count(*) into n from public.medicines where proposed_by = ph; got := 'rows = ' || n; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anon: medicines.proposed_by refused'::text); oks := array_append(oks, coalesce(got like 'permission denied%', false)); details := array_append(details, coalesce(got, 'null'));
    select count(*) into n from public.medicines where id = m1 and name = 'Test025 Alpha' and verified;
    names := array_append(names, 'anon: the catalog itself is still public'::text); oks := array_append(oks, n = 1); details := array_append(details, ('rows = ' || n)::text);

    select string_agg(coalesce(public.get_pharmacy_medicine_level(ph, v.m) ->> 'level', 'null'), ' ' order by v.i) into got
    from unnest(array[m1, m2, m3, m4, gen_random_uuid()]) with ordinality as v(m, i);
    names := array_append(names, 'one medicine: available / low / out / not carried = out / unknown = out'::text); oks := array_append(oks, got = 'available low out out out'); details := array_append(details, coalesce(got, 'null'));
    j := public.get_pharmacy_medicine_level(ph, m1);
    select string_agg(k, ',' order by k) into got from jsonb_object_keys(j) k;
    names := array_append(names, 'one medicine: only level, stock_online and (036) the sale price, never a quantity'::text); oks := array_append(oks, got = 'level,sale_price,stock_online'); details := array_append(details, coalesce(j::text, 'null'));
    select string_agg(s.pharmacy_id::text || '=' || s.level, ' ') into got from public.get_medicine_stock_levels(m1) s;
    select count(*) into n from public.get_medicine_stock_levels(m3);
    names := array_append(names, 'map: pharmacies having one medicine, nothing at 0'::text); oks := array_append(oks, got = ph::text || '=available' and n = 0); details := array_append(details, coalesce(got, 'none') || ' / at 0: ' || n);

    select count(*) into n from public.search_medicines('t');
    names := array_append(names, 'search: nothing under 2 characters'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows = ' || n)::text);
    select count(*) into n from public.search_medicines('test025 many', 1000);
    names := array_append(names, 'search: at most 20 results'::text); oks := array_append(oks, n = 20); details := array_append(details, ('rows = ' || n)::text);
    select count(*) into n from public.search_medicines('test025 hidden', 20) f where f.id = mu;
    names := array_append(names, 'search: pharmacy medicine found at once (026)'::text); oks := array_append(oks, n = 1); details := array_append(details, ('rows = ' || n)::text);

    select count(*) || ' ' || bool_and(h.is_garde) into got from public.get_pharmacy_hours(ph) h;
    names := array_append(names, 'hours of today, readable'::text); oks := array_append(oks, got = '1 true'); details := array_append(details, coalesce(got, 'null'));
    got := pg_get_function_result('public.get_pharmacy_hours(uuid)'::regprocedure);
    names := array_append(names, 'hours: never who works'::text); oks := array_append(oks, got not like '%user%'); details := array_append(details, got);

    -- ------------------------------------------------------------------ citizen with an anonymous session
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text, true);
    select (select count(*) from public.availability) + (select count(*) from public.inventory) into n;
    names := array_append(names, 'anonymous citizen: reads no stock (availability + inventory)'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows = ' || n)::text);
    j := public.get_pharmacy_medicine_level(ph, m2);
    names := array_append(names, 'anonymous citizen: one medicine works'::text); oks := array_append(oks, j ->> 'level' = 'low'); details := array_append(details, coalesce(j::text, 'null'));

    -- ------------------------------------------------------------------ another pharmacist
    perform set_config('request.jwt.claims', json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    select (select count(*) from public.availability where pharmacy_id = ph) + (select count(*) from public.inventory where pharmacy_id = ph) into n;
    names := array_append(names, 'another pharmacist: reads nothing of this stock'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows = ' || n)::text);
    begin perform public.pharmacy_catalog(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'another pharmacist: pharmacy_catalog refused'::text); oks := array_append(oks, got = 'not_member'); details := array_append(details, got);

    -- ------------------------------------------------------------------ members
    perform set_config('request.jwt.claims', json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    select count(*) into n from public.availability where pharmacy_id = ph;
    names := array_append(names, 'employee: reads the levels of their pharmacy'::text); oks := array_append(oks, n = 4); details := array_append(details, ('rows = ' || n)::text);
    perform set_config('request.jwt.claims', json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    select sum(quantity) into n from public.inventory where pharmacy_id = ph;
    names := array_append(names, 'owner: reads the quantities of their stock'::text); oks := array_append(oks, n = 17); details := array_append(details, ('sum = ' || coalesce(n, -1))::text);
    begin
      perform public.sell_medicine(p_pharmacy_id => ph, p_medicine_id => m2, p_quantity => 2);
      got := public.get_pharmacy_medicine_level(ph, m2) ->> 'level';
    exception when others then got := sqlerrm; end;
    names := array_append(names, 'sale still works (broadcast trigger), level follows'::text); oks := array_append(oks, got = 'out'); details := array_append(details, coalesce(got, 'null'));

    -- ------------------------------------------------------------------ subscription ended (023)
    perform set_config('role', 'postgres', true);
    update private.subscriptions set ends_at = now() - interval '1 second' where pharmacy_id = ph;
    perform set_config('role', 'anon', true); perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    j := public.get_pharmacy_medicine_level(ph, m1);
    select count(*) into n from public.get_medicine_stock_levels(m1);
    names := array_append(names, 'ended: level hidden, not on the map'::text); oks := array_append(oks, j = '{"level": null, "stock_online": false}'::jsonb and n = 0); details := array_append(details, coalesce(j::text, 'null') || ' / map ' || n);

    -- ------------------------------------------------------------------ structure
    perform set_config('role', 'postgres', true);
    select string_agg(policyname || ' ' || array_to_string(roles, ','), '; ') into got
    from pg_policies where schemaname = 'public' and tablename = 'availability' and (roles @> array['anon']::name[] or qual = 'true');
    names := array_append(names, 'availability: no public policy left'::text); oks := array_append(oks, got is null); details := array_append(details, coalesce(got, 'none'));

    -- Every function a non-signed-in visitor can call (except the ones that refuse anonymous users).
    select string_agg(p.proname, ', ' order by p.proname) into got
    from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where s.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
      and p.prosrc not like '%private.assert_not_anonymous%';
    names := array_append(names, 'anon can call exactly these functions'::text);
    oks := array_append(oks, got = 'find_medicine_by_barcode, get_medicine_availability, get_medicine_stock_levels, get_pharmacy_hours, get_pharmacy_medicine_level, get_pharmacy_services, offline_catalog, offline_pharmacy_hours, search_medicines');
    details := array_append(details, coalesce(got, 'none'));

    select string_agg(p.oid::regprocedure::text, ', ') into got
    from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where s.nspname = 'public'
      and has_function_privilege('authenticated', p.oid, 'execute')
      and p.proname not in ('create_reservation', 'cancel_reservation', 'get_medicine_availability', 'search_medicines', 'get_pharmacy_services',
                            'get_pharmacy_medicine_level', 'get_medicine_stock_levels', 'get_pharmacy_hours', 'find_medicine_by_barcode', 'delete_my_account',
                            'register_push_token', 'unregister_push_token', -- 032: anonymous citizens too
                            'offline_catalog', 'offline_pharmacy_hours')
      and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
      and p.prosrc not like '%private.assert_not_anonymous%';
    names := array_append(names, 'every other public function is guarded (015)'::text); oks := array_append(oks, got is null); details := array_append(details, coalesce('unguarded: ' || got, 'none unguarded'));

    select count(*) into n from pg_trigger where tgrelid = 'public.availability'::regclass and tgname = 'availability_broadcast';
    names := array_append(names, 'broadcast trigger on availability'::text); oks := array_append(oks, n = 1); details := array_append(details, ('triggers = ' || n)::text);
    got := coalesce(to_regprocedure('realtime.send(jsonb, text, text, boolean)')::text, 'missing');
    names := array_append(names, 'realtime.send exists (live updates for citizens)'::text); oks := array_append(oks, got <> 'missing'); details := array_append(details, got);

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

select * from pg_temp.test_025();
