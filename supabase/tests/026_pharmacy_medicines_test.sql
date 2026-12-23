-- Dawaï — test of 026_pharmacy_medicines. Paste into the SQL Editor (after 026) and run.
-- Works with or without the national registry applied. Everything it creates is rolled back;
-- only the result table is returned. Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_026()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner of ph
  x uuid := gen_random_uuid();   -- owner of ph2
  y uuid := gen_random_uuid();   -- owner of ph3 (never stocks the hidden medicine)
  a uuid := gen_random_uuid();   -- supervisor
  as_o text; as_x text; as_y text; as_a text;
  ph uuid; ph2 uuid; ph3 uuid;
  mreg uuid; mhand uuid; mbar uuid; mnear uuid;
  j jsonb;
  n int;
  q int;
  got text;
  got2 text;
  i int;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    -- ------------------------------------------------------------------ setup (postgres)
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't026.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner"}'),
      (x, 't026.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other"}'),
      (y, 't026.third@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Third"}'),
      (a, 't026.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Supervisor"}');
    insert into private.admins (user_id) values (a);
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 026', 'ksar', o) returning id into ph;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 026 other', 'arafat', x) returning id into ph2;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 026 third', 'tevragh_zeina', y) returning id into ph3;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (ph, o, 'owner', 'active'), (ph2, x, 'owner', 'active'), (ph3, y, 'owner', 'active');
    insert into public.medicines (name, form, barcode, official_price, verified)
      values ('Test026 Doliprol', 'Comprimé 500 mg', '6110260000019', 120, true) returning id into mreg;
    insert into public.attendance (pharmacy_id, user_id, method) values (ph, o, 'face');  -- ph opens now
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_y := json_build_object('sub', y, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_a := json_build_object('sub', a, 'role', 'authenticated', 'is_anonymous', false)::text;

    -- ------------------------------------------------------------------ added by hand: at once, source pharmacy
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    mhand := (public.add_medicine(ph, 'Test026 Manuvol', 'Manuvoline', 'Sirop 2 %', null, 10) ->> 'id')::uuid;
    select source || ' ' || coalesce(official_price::text, 'no price') into got from public.medicines where id = mhand;
    names := array_append(names, 'added by hand: source pharmacy, no official price'::text); oks := array_append(oks, coalesce(got = 'pharmacy no price', false)); details := array_append(details, coalesce(got, 'null'));
    mbar := (public.add_medicine(ph, 'Test026 Barcodix', null, 'Gélule', '6110260000026', 3) ->> 'id')::uuid;
    select coalesce(barcode, 'none') into got from public.medicines where id = mbar;
    got2 := public.find_pharmacy_medicine(ph, '6110260000026') ->> 'id';
    names := array_append(names, 'its barcode stays in the pharmacy (never on the shared row)'::text); oks := array_append(oks, coalesce(got = 'none' and got2::uuid = mbar, false)); details := array_append(details, coalesce(got || ' / ' || got2, 'null'));

    perform set_config('role', 'postgres', true);
    update public.medicines set official_price = 50 where id = mhand;
    select coalesce(official_price::text, 'no price') into got from public.medicines where id = mhand;
    names := array_append(names, 'a pharmacy medicine never gets an official price'::text); oks := array_append(oks, coalesce(got = 'no price', false)); details := array_append(details, coalesce(got, 'null'));

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    begin perform public.add_medicine(ph, 'test026 doliprol', null, 'comprimé 500 mg', '6110260000033', 4); got := 'no error'; exception when others then got := sqlerrm; end;
    select name || ' ' || form || ' ' || official_price::int || ' ' || barcode || ' ' || source into got2 from public.medicines where id = mreg;
    select count(*) into n from public.inventory where pharmacy_id = ph and medicine_id = mreg;
    names := array_append(names, 'same name as a registry medicine: refused, registry row unchanged'::text);
    oks := array_append(oks, coalesce(got = 'medicine_exists' and got2 = 'Test026 Doliprol Comprimé 500 mg 120 6110260000019 registry' and n = 0, false));
    details := array_append(details, coalesce(got || ' / ' || got2 || ' / stock rows ' || n, 'null'));

    -- ------------------------------------------------------------------ citizen (not signed in)
    perform set_config('role', 'anon', true); perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    select string_agg(f.source || ' ' || f.available, ',') into got from public.search_medicines('test026 manuvol') f where f.id = mhand;
    names := array_append(names, 'citizen search: found at once, source pharmacy, available'::text); oks := array_append(oks, coalesce(got = 'pharmacy true', false)); details := array_append(details, coalesce(got, 'not found'));
    select string_agg(f.source, ',') into got from public.search_medicines('test026 doliprol') f where f.id = mreg;
    names := array_append(names, 'citizen search: registry medicine, source registry'::text); oks := array_append(oks, coalesce(got = 'registry', false)); details := array_append(details, coalesce(got, 'not found'));
    select count(*) into n from public.medicines where id = mhand and source = 'pharmacy' and official_price is null;
    names := array_append(names, 'citizen: medicine page readable (table, with source)'::text); oks := array_append(oks, n = 1); details := array_append(details, ('rows = ' || n)::text);
    got := public.get_pharmacy_medicine_level(ph, mhand) ->> 'level';
    select count(*) into n from public.get_medicine_stock_levels(mhand);
    select count(*) into q from public.get_medicine_availability(mhand) v where v.pharmacy_id = ph;
    names := array_append(names, 'citizen: level, map and open pharmacies show it'::text); oks := array_append(oks, coalesce(got = 'available' and n = 1 and q = 1, false)); details := array_append(details, coalesce(got, 'null') || ' / map ' || n || ' / open ' || q);

    -- ------------------------------------------------------------------ another pharmacy uses it
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_x, true);
    select string_agg(c.source, ',') into got from public.pharmacy_catalog(ph2) c where c.id = mhand;
    names := array_append(names, 'other pharmacy: in its catalog « Add a medicine », source pharmacy'::text); oks := array_append(oks, coalesce(got = 'pharmacy', false)); details := array_append(details, coalesce(got, 'absent'));
    select string_agg(s.id::text, ',' order by s.score desc) into got from public.similar_medicines(ph2, 'Test026 Manuvole', null) s;
    names := array_append(names, '« did you mean »: typing error finds the pharmacy medicine'::text); oks := array_append(oks, coalesce(split_part(got, ',', 1)::uuid = mhand, false)); details := array_append(details, coalesce(got, 'none'));
    select string_agg(s.source || ' ' || s.in_stock, ',') into got from public.similar_medicines(ph2, 'TEST026 DOLIPROL 500MG', 'cp') s where s.id = mreg;
    names := array_append(names, '« did you mean »: finds the registry medicine too'::text); oks := array_append(oks, coalesce(got = 'registry false', false)); details := array_append(details, coalesce(got, 'not proposed'));
    select count(*) into n from public.similar_medicines(ph2, '500', null);
    names := array_append(names, '« did you mean »: nothing for a number alone'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows = ' || n)::text);
    begin perform public.similar_medicines(ph, 'Test026', null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, '« did you mean »: owner of this pharmacy only'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);
    begin perform public.add_medicine(ph2, 'TEST026 MANUVOL', null, 'sirop 2 %', null, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    perform public.set_stock(ph2, mhand, 4);
    perform public.set_stock(ph2, mreg, 3);
    perform public.link_barcode(ph2, mhand, '6110260000040');
    select count(*) into n from public.medicines where lower(name) = 'test026 manuvol';
    names := array_append(names, 'other pharmacy: no copy (medicine_exists), stocks the same one'::text); oks := array_append(oks, coalesce(got = 'medicine_exists' and n = 1, false)); details := array_append(details, coalesce(got || ' / copies ' || n, 'null'));

    -- ------------------------------------------------------------------ 50 per pharmacy in 24 hours
    perform set_config('role', 'postgres', true);
    for i in 1..48 loop  -- with mhand and mbar: 50 today
      insert into public.medicines (name, form, verified, proposed_by) values ('Test026 Quota ' || i, 'Comprimé', false, ph);
    end loop;
    update public.medicines set created_at = now() - interval '1 hour' where name like 'Test026 Quota %';
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    begin perform public.add_medicine(ph, 'Test026 Fiftyone', null, null, null, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the 51st medicine of the day is refused'::text); oks := array_append(oks, got = 'daily_limit_reached'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    update public.medicines set created_at = now() - interval '25 hours' where name like 'Test026 Quota _';  -- 1 to 9
    perform set_config('role', 'authenticated', true);
    begin perform public.add_medicine(ph, 'Test026 Fiftyone', null, null, null, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.add_medicine(ph2, 'Test026 Elsewhere', null, null, null, 1); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    names := array_append(names, 'older than 24 hours no longer counts; other pharmacies not affected'::text); oks := array_append(oks, got = 'no error' and got2 = 'no error'); details := array_append(details, got || ' / ' || got2);

    -- ------------------------------------------------------------------ supervisor: list
    begin perform public.admin_pharmacy_medicines(); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'pharmacist: supervisor list refused'::text); oks := array_append(oks, got = 'not_admin'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_a, true);
    j := public.admin_pharmacy_medicines('test026 manuvol');
    names := array_append(names, 'supervisor list: name, pharmacy, date, 2 pharmacies use it'::text);
    oks := array_append(oks, coalesce((j ->> 'total')::int = 1 and j -> 'items' -> 0 ->> 'pharmacy_name' = 'Test 026'
                                      and (j -> 'items' -> 0 ->> 'pharmacies')::int = 2 and j -> 'items' -> 0 ->> 'created_at' is not null
                                      and not (j -> 'items' -> 0 ->> 'hidden')::boolean, false));
    details := array_append(details, coalesce(j::text, 'null'));
    j := public.admin_pharmacy_medicines('test026', 'all', 3, 0);
    names := array_append(names, 'supervisor list: newest first, no registry medicine'::text);
    oks := array_append(oks, coalesce(jsonb_array_length(j -> 'items') = 3 and (j ->> 'total')::int = 52
                                      and (j -> 'items' -> 0 ->> 'created_at')::timestamptz >= (j -> 'items' -> 1 ->> 'created_at')::timestamptz
                                      and (j -> 'items' -> 1 ->> 'created_at')::timestamptz >= (j -> 'items' -> 2 ->> 'created_at')::timestamptz
                                      and not exists (select 1 from jsonb_array_elements(j -> 'items') e where e ->> 'name' like 'Test026 Quota%')
                                      and not exists (select 1 from jsonb_array_elements(j -> 'items') e where (e ->> 'id')::uuid = mreg), false));
    details := array_append(details, coalesce((j ->> 'total') || ' ' || (j -> 'items' -> 0 ->> 'name'), 'null'));

    -- ------------------------------------------------------------------ supervisor: hide
    perform public.set_medicine_hidden(mhand, true);
    perform set_config('role', 'anon', true); perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    select count(*) into n from public.search_medicines('test026 manuvol') f where f.id = mhand;
    select count(*) into q from public.medicines where id = mhand;
    got := public.get_pharmacy_medicine_level(ph, mhand) ->> 'level';
    select count(*) into i from public.get_medicine_stock_levels(mhand);
    names := array_append(names, 'hidden: gone for citizens (search, page, level, map)'::text); oks := array_append(oks, coalesce(n = 0 and q = 0 and got = 'out' and i = 0, false)); details := array_append(details, coalesce(n || ' / ' || q || ' / ' || got || ' / ' || i, 'null'));
    select count(*) into n from public.get_medicine_availability(mhand);
    names := array_append(names, 'hidden: not in the open pharmacies either'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows = ' || n)::text);
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    select count(*) into n from public.inventory i2 join public.medicines m on m.id = i2.medicine_id where i2.pharmacy_id = ph and m.id = mhand;
    select count(*) into q from public.pharmacy_catalog(ph) c where c.id = mhand;
    j := public.sell_medicine(p_pharmacy_id => ph, p_medicine_id => mhand, p_quantity => 1);
    names := array_append(names, 'hidden: still in the stock of its pharmacy, sold as before'::text); oks := array_append(oks, coalesce(n = 1 and q = 1 and (j ->> 'quantity')::int = 9, false)); details := array_append(details, coalesce(n || ' / ' || q || ' / ' || j::text, 'null'));
    perform set_config('request.jwt.claims', as_y, true);
    select count(*) into n from public.pharmacy_catalog(ph3) c where c.id = mhand;
    select count(*) into q from public.similar_medicines(ph3, 'Test026 Manuvol', null) s where s.id = mhand;
    names := array_append(names, 'hidden: gone for a pharmacy that does not have it'::text); oks := array_append(oks, n = 0 and q = 0); details := array_append(details, n || ' / ' || q);
    perform set_config('request.jwt.claims', as_a, true);
    begin perform public.set_medicine_hidden(mreg, true); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a registry medicine cannot be hidden'::text); oks := array_append(oks, got = 'not_pharmacy_medicine'); details := array_append(details, got);
    j := public.admin_pharmacy_medicines('test026 manuvol', 'hidden');
    names := array_append(names, 'supervisor list: hidden filter'::text); oks := array_append(oks, coalesce((j ->> 'total')::int = 1 and (j -> 'items' -> 0 ->> 'hidden')::boolean, false)); details := array_append(details, coalesce(j ->> 'total', 'null'));
    perform public.set_medicine_hidden(mhand, false);
    perform set_config('role', 'anon', true); perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    select count(*) into n from public.search_medicines('test026 manuvol') f where f.id = mhand;
    names := array_append(names, 'shown again: back in the search'::text); oks := array_append(oks, n = 1); details := array_append(details, ('rows = ' || n)::text);

    -- ------------------------------------------------------------------ supervisor: merge into a registry medicine
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_x, true);
    begin perform public.merge_medicine(mhand, mreg); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'pharmacist: merge refused'::text); oks := array_append(oks, got = 'not_admin'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    mnear := (public.add_medicine(ph, 'Test026 Doliprol', null, 'Sirop', null, 2) ->> 'id')::uuid;
    perform set_config('request.jwt.claims', as_a, true);
    j := public.admin_merge_candidates(mnear);
    names := array_append(names, 'merge candidates: the closest registry medicine first'::text); oks := array_append(oks, coalesce((j -> 0 ->> 'id')::uuid = mreg, false)); details := array_append(details, coalesce(left(j::text, 200), 'null'));
    j := public.admin_merge_candidates(mnear, 'test026 dolip');
    names := array_append(names, 'merge candidates: search by name, registry only'::text);
    oks := array_append(oks, coalesce(jsonb_array_length(j) = 1 and (j -> 0 ->> 'id')::uuid = mreg, false)); details := array_append(details, coalesce(left(j::text, 200), 'null'));
    begin perform public.merge_medicine(mhand, mnear); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.merge_medicine(mreg, mhand); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    names := array_append(names, 'merge: into a registry medicine only, from a pharmacy medicine only'::text); oks := array_append(oks, got = 'not_registry_medicine' and got2 = 'not_pharmacy_medicine'); details := array_append(details, got || ' / ' || got2);

    j := public.merge_medicine(mhand, mreg);
    names := array_append(names, 'merge: 2 pharmacies, 1 barcode moved'::text); oks := array_append(oks, coalesce((j ->> 'pharmacies')::int = 2 and (j ->> 'barcodes')::int = 1, false)); details := array_append(details, coalesce(j::text, 'null'));
    perform set_config('role', 'postgres', true);
    select string_agg(i2.pharmacy_id::text || '=' || i2.quantity, ' ' order by i2.quantity) into got from public.inventory i2 where i2.medicine_id = mreg;
    names := array_append(names, 'merge: stock moved, added up where both were (3 + 4 = 7)'::text); oks := array_append(oks, coalesce(got = ph2::text || '=7 ' || ph::text || '=9', false)); details := array_append(details, coalesce(got, 'null'));
    select count(*) into n from public.medicines where id = mhand;
    select count(*) into q from public.availability where medicine_id = mhand;
    names := array_append(names, 'merge: the pharmacy medicine is gone, its levels too'::text); oks := array_append(oks, n = 0 and q = 0); details := array_append(details, n || ' / ' || q);
    select name || ' ' || form || ' ' || official_price::int || ' ' || barcode || ' ' || source into got from public.medicines where id = mreg;
    names := array_append(names, 'merge: the registry medicine is not rewritten'::text); oks := array_append(oks, coalesce(got = 'Test026 Doliprol Comprimé 500 mg 120 6110260000019 registry', false)); details := array_append(details, coalesce(got, 'null'));
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_x, true);
    got := public.find_pharmacy_medicine(ph2, '6110260000040') ->> 'id';
    names := array_append(names, 'merge: the barcode of the other pharmacy now finds the registry medicine'::text); oks := array_append(oks, coalesce(got::uuid = mreg, false)); details := array_append(details, coalesce(got, 'null'));
    perform set_config('role', 'anon', true); perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    got := public.get_pharmacy_medicine_level(ph2, mreg) ->> 'level';
    names := array_append(names, 'merge: citizens see the level on the registry medicine'::text); oks := array_append(oks, coalesce(got = 'available', false)); details := array_append(details, coalesce(got, 'null'));

    perform set_config('role', 'postgres', true);
    select string_agg(l.action, ',' order by l.id) into got from private.admin_log l where l.admin_id = a;
    names := array_append(names, 'journal: hidden, shown, merged'::text); oks := array_append(oks, coalesce(got = 'medicine_hidden,medicine_shown,medicine_merged', false)); details := array_append(details, coalesce(got, 'empty'));

    -- ------------------------------------------------------------------ review after the fact
    update public.medicines set hidden_at = now() where id = mnear;
    perform private.approve_medicine(mnear);
    select source || ' ' || (hidden_at is null)::text into got from public.medicines where id = mnear;
    names := array_append(names, 'approved (018): becomes registry, never hidden'::text); oks := array_append(oks, coalesce(got = 'registry true', false)); details := array_append(details, coalesce(got, 'null'));

    -- ------------------------------------------------------------------ structure
    got := '';
    if has_function_privilege('anon', 'public.similar_medicines(uuid, text, text)', 'execute') then got := got || 'similar '; end if;
    if has_function_privilege('anon', 'public.merge_medicine(uuid, uuid)', 'execute') then got := got || 'merge '; end if;
    if has_function_privilege('anon', 'public.admin_pharmacy_medicines(text, text, integer, integer)', 'execute') then got := got || 'list '; end if;
    if has_column_privilege('anon', 'public.medicines', 'hidden_at', 'select') then got := got || 'hidden_at '; end if;
    if not has_column_privilege('anon', 'public.medicines', 'source', 'select') then got := got || 'no-source '; end if;
    names := array_append(names, 'anon: source readable, hidden_at and the new functions not'::text); oks := array_append(oks, got = ''); details := array_append(details, coalesce(nullif(got, ''), 'ok'));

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

select * from pg_temp.test_026();
