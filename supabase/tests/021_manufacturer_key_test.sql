-- Dawaï — test of 021_manufacturer_key. Paste into the SQL Editor (after 021) and run.
-- Invented medicines; everything is rolled back, only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_021()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  a uuid := gen_random_uuid();   -- supervisor and owner of a pharmacy
  ph uuid; mgen uuid; mone uuid; y1 uuid; y2 uuid; i uuid;
  j jsonb; j2 jsonb; got text; got2 text; n int;
  as_a text;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data)
    values (a, 't021.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Supervisor"}');
    insert into private.admins (user_id) values (a);
    as_a := json_build_object('sub', a, 'role', 'authenticated', 'is_anonymous', false)::text;

    -- ------------------------------------------------------------------ cleaned manufacturer
    names := array_append(names, 'manufacturer: same despite case, spaces, slash, hyphen'::text); oks := array_append(oks, coalesce(private.holder_key('SANOFI-AVENTIS / France') = private.holder_key('Sanofi Aventis/ FRANCE') and private.holder_key(null) = '', false)); details := array_append(details, coalesce((private.holder_key('SANOFI-AVENTIS / France'))::text, 'null'));
    names := array_append(names, 'typing error accepted, other manufacturer not'::text); oks := array_append(oks, coalesce(private.holders_fit('opella healthcare france', 'opella helthcare france') and not private.holders_fit('guangdong yangcheng', 'synmex inde') and not private.holders_fit('unlink inde', 'bal pharma inde'), false)); details := array_append(details, coalesce(('ok')::text, 'null'));
    names := array_append(names, 'flag "same name and form as line N" ignored, other flags kept'::text); oks := array_append(oks, coalesce(private.registry_flag('même nom et forme que la ligne 57') is null and private.registry_flag('même nom et forme que la ligne 57, 58 ; texte coupé') = 'texte coupé' and private.registry_flag('texte coupé ; même nom et forme que la ligne 5') = 'texte coupé', false)); details := array_append(details, coalesce((private.registry_flag('même nom et forme que la ligne 57, 58 ; texte coupé'))::text, 'null'));

    -- ------------------------------------------------------------------ a pharmacy and its own medicines
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_a, true);
    ph := (public.create_pharmacy('Pharmacie Test 021', 'ksar', null, '+22222456789', null, 18.1, -15.98, null) ->> 'id')::uuid;
    mgen := (public.add_medicine(ph, 'Generixol', null, 'Cp 400mg B/1', null, 6) ->> 'id')::uuid;
    mone := (public.add_medicine(ph, 'Solovex', null, 'Cp 5mg B/10', null, 3) ->> 'id')::uuid;

    -- ------------------------------------------------------------------ year 1
    y1 := public.start_registry_release('Test 021 an 1', current_date + 200, 'an1.csv', 13);
    perform public.upload_registry_lines(y1, '[
      {"n":56,"nom":"GENERIXOL","dci":"Generixine","forme":"Cp 400mg B/1","titulaire":"GUANGDONG YANGCHENG","source":"Hors monopole","prix_public_mru":"12","a_verifier":"même nom et forme que la ligne 57"},
      {"n":57,"nom":"GENERIXOL","dci":"Generixine","forme":"CP 400MG B/1","titulaire":"SYNMEX / Inde","source":"Hors monopole","prix_public_mru":"13","a_verifier":"même nom et forme que la ligne 56"},
      {"n":60,"nom":"TWINKIT","dci":"Twinine","forme":"Cp 1g B/4","titulaire":"AJANTA/ Inde","source":"Monopole","prix_public_mru":"388"},
      {"n":61,"nom":"TWINKIT","dci":"Twinine","forme":"Cp 1g B/4","titulaire":"AJANTA / INDE","source":"Hors monopole","prix_public_mru":"369"},
      {"n":62,"nom":"TWINKIT","dci":"Twinine","forme":"Cp 1g B/4","titulaire":"STALLION/ Inde","source":"Hors monopole","prix_public_mru":"300"},
      {"n":70,"nom":"MONOTWIN","dci":"Monotwine","forme":"Cp 2mg B/10","titulaire":"AJANTA/ Inde","source":"Monopole","prix_public_mru":"50"},
      {"n":71,"nom":"MONOTWIN","dci":"Monotwine","forme":"Cp 2mg B/10","titulaire":"AJANTA/ Inde","source":"Hors monopole","prix_public_mru":"50"},
      {"n":80,"nom":"REPETOL","dci":"Repetine","forme":"Cp 3mg B/10","titulaire":"JABA/ Portugal","source":"Monopole","prix_public_mru":"300"},
      {"n":81,"nom":"REPETOL","dci":"Repetine","forme":"Cp 3mg B/10","titulaire":"JABA / PORTUGAL","source":"Monopole","prix_public_mru":"300"},
      {"n":90,"nom":"SOLOVEX","dci":"Soline","forme":"Cp 5mg B/10","titulaire":"LAB UNIQUE/ Maroc","source":"Hors monopole","prix_public_mru":"70"},
      {"n":91,"nom":"MOVALEX","dci":"Movaline","forme":"Cp 6mg B/10","titulaire":"GUANGDONG YANGCHENG","source":"Hors monopole","prix_public_mru":"20"},
      {"n":92,"nom":"TYPOVAL","dci":"Typovaline","forme":"Cp 7mg B/10","titulaire":"OPELLA HEALTHCARE/ France","source":"Hors monopole","prix_public_mru":"30"},
      {"n":93,"nom":"CORRIGAN","dci":"Corigine","forme":"Cp 8mg B/10","titulaire":"GSK/ Angleterre","source":"Hors monopole","prix_public_mru":"40"}]');
    j := public.preview_registry_release(y1);
    names := array_append(names, 'preview: new 7, merged 1, duplicate 1, review 4'::text); oks := array_append(oks, coalesce((j ->> 'new')::int = 7 and (j ->> 'merged')::int = 1 and (j ->> 'duplicate')::int = 1 and (j ->> 'review')::int = 4, false)); details := array_append(details, coalesce((j)::text, 'null'));
    j := public.registry_preview_items(y1, 'new', 'generixol');
    names := array_append(names, 'same name and form, two manufacturers: two new medicines, no review'::text); oks := array_append(oks, coalesce((j ->> 'total')::int = 2, false)); details := array_append(details, coalesce((j)::text, 'null'));
    j := public.registry_preview_items(y1, 'review');
    select string_agg((x ->> 'n') || ' ' || (x ->> 'reason'), ', ' order by (x ->> 'n')::int) into got from jsonb_array_elements(j -> 'items') x;
    names := array_append(names, 'review: same manufacturer too, with another price or only another monopoly'::text); oks := array_append(oks, coalesce(got = '60 duplicate, 61 duplicate, 70 duplicate, 71 duplicate', false)); details := array_append(details, coalesce((got)::text, 'null'));
    j := public.registry_preview_items(y1, 'merged');
    names := array_append(names, 'single manufacturer: the medicine added by the pharmacy is recognised'::text); oks := array_append(oks, coalesce((j -> 'items' -> 0 -> 'medicine' ->> 'id')::uuid = mone, false)); details := array_append(details, coalesce((j)::text, 'null'));
    j := public.registry_preview_items(y1, 'unmatched', 'generixol');
    names := array_append(names, 'two manufacturers: not guessed, both suggested with their name'::text); oks := array_append(oks, coalesce(j -> 'items' -> 0 -> 'suggestions' -> 0 ->> 'holder' = 'GUANGDONG YANGCHENG' and j -> 'items' -> 0 -> 'suggestions' -> 1 ->> 'holder' = 'SYNMEX / Inde', false)); details := array_append(details, coalesce((j -> 'items' -> 0 -> 'suggestions')::text, 'null'));
    begin perform public.decide_registry_lines(y1, '{60,61}', 'accept'); got := 'no error'; exception when others then got := sqlerrm; end;
    j := public.decide_registry_lines(y1, '{61}', 'accept');
    names := array_append(names, 'one line accepted: its twin left aside, the other manufacturer not touched'::text); oks := array_append(oks, coalesce(got = 'registry_same_medicine' and (j ->> 'skipped')::int = 1 and (j ->> 'review')::int = 2 and (select count(*) from jsonb_array_elements(public.registry_preview_items(y1, 'new', 'twinkit') -> 'items')) = 2, false)); details := array_append(details, coalesce((got || ' ' || j)::text, 'null'));
    perform public.decide_registry_medicine(y1, mgen, 57);
    j := public.apply_registry_release(y1);
    select string_agg(m.official_price::int || ' ' || m.holder, ', ' order by m.official_price) into got from public.medicines m where lower(m.name) = 'generixol';
    select official_price::int || ' ' || verified into got2 from public.medicines where id = mgen;
    names := array_append(names, 'applied: one medicine and one price per manufacturer; the linked one kept its id'::text); oks := array_append(oks, coalesce(got = '12 GUANGDONG YANGCHENG, 13 SYNMEX / Inde' and got2 = '13 true', false)); details := array_append(details, coalesce((got || ' / ' || got2)::text, 'null'));

    -- ------------------------------------------------------------------ citizen and pharmacist
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    select string_agg(s.holder, ', ' order by s.holder) || ' ' || bool_and(s.namesake) into got from public.search_medicines('generixol') s;
    select s.holder || ' ' || s.namesake into got2 from public.search_medicines('solovex') s;
    names := array_append(names, 'search: manufacturer given, namesake true only when several'::text); oks := array_append(oks, coalesce(got = 'GUANGDONG YANGCHENG, SYNMEX / Inde true' and got2 = 'LAB UNIQUE/ Maroc false', false)); details := array_append(details, coalesce((got || ' / ' || got2)::text, 'null'));
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_a, true);
    select count(*) into n from public.pharmacy_catalog(ph) c where c.name = 'GENERIXOL' and c.holder is not null;
    names := array_append(names, 'catalog of the pharmacist: manufacturer given'::text); oks := array_append(oks, coalesce(n = 2, false)); details := array_append(details, coalesce((n)::text, 'null'));
    j := public.match_import_rows(ph, '[{"name":"GENERIXOL 400MG CP B/1"},{"name":"SOLOVEX 5MG CP"}]');
    names := array_append(names, 'stock import: two manufacturers = to decide, both shown; one = confirmed'::text); oks := array_append(oks, coalesce(j -> 0 ->> 'status' = 'suggested' and j -> 0 -> 'candidates' -> 0 ->> 'holder' is not null and j -> 0 -> 'candidates' -> 1 ->> 'holder' is not null and j -> 1 ->> 'status' = 'confirmed', false)); details := array_append(details, coalesce((j)::text, 'null'));
    begin perform public.add_medicine(ph, 'generixol', null, 'cp 400MG b/1', null, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'added by hand again: "already in the catalog"'::text); oks := array_append(oks, coalesce(got = 'medicine_exists', false)); details := array_append(details, coalesce((got)::text, 'null'));
    i := public.start_stock_import(ph, 'replace', 'f.csv', 1);
    j := public.import_stock_batch(i, 1, '[{"name":"GENERIXOL","form":"Cp 400mg B/1","quantity":"4"}]');
    perform set_config('role', 'postgres', true);  -- 025: proposed_by is not readable by clients
    select count(*) into n from public.medicines where lower(name) = 'generixol' and not verified and holder is null and proposed_by = ph;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'import, "new medicine" although two exist: no manufacturer is guessed'::text); oks := array_append(oks, coalesce((j ->> 'created')::int = 1 and n = 1, false)); details := array_append(details, coalesce((j::text || ' ' || n)::text, 'null'));

    -- ------------------------------------------------------------------ year 2
    y2 := public.start_registry_release('Test 021 an 2', current_date + 300, 'an2.csv', 5);
    perform public.upload_registry_lines(y2, '[
      {"n":1,"nom":"GENERIXOL","dci":"Generixine","forme":"Cp 400mg B/1","titulaire":"Synmex/ INDE","source":"Hors monopole","prix_public_mru":"14"},
      {"n":2,"nom":"MOVALEX","dci":"Movaline","forme":"Cp 6mg B/10","titulaire":"BAILLY CREAT/ France","source":"Hors monopole","prix_public_mru":"45"},
      {"n":3,"nom":"TYPOVAL","dci":"Typovaline","forme":"Cp 7mg B/10","titulaire":"OPELLA HELTHCARE/ France","source":"Hors monopole","prix_public_mru":"30"},
      {"n":4,"nom":"CORRIGAN","dci":"Corrigine (chlorhydrate)","forme":"Cp 8mg B/10","titulaire":"GSK / ANGLETERRE","source":"Hors monopole","prix_public_mru":"40"},
      {"n":5,"nom":"TWINKIT","dci":"Twinine","forme":"Cp 1g B/4","titulaire":"AJANTA/ Inde","source":"Hors monopole","prix_public_mru":"369"}]');
    j := public.preview_registry_release(y2);
    j2 := public.registry_preview_items(y2, 'price_changed');
    names := array_append(names, 'year 2: price changed for the right manufacturer (13 → 14)'::text); oks := array_append(oks, coalesce((j ->> 'price_changed')::int = 1 and (j2 -> 'items' -> 0 -> 'medicine' ->> 'id')::uuid = mgen and (j2 -> 'items' -> 0 ->> 'previous_price')::numeric = 13, false)); details := array_append(details, coalesce((j2)::text, 'null'));
    names := array_append(names, 'typing error in the manufacturer, corrected ingredient: same medicine'::text); oks := array_append(oks, coalesce((j ->> 'unchanged')::int = 3, false)); details := array_append(details, coalesce((j)::text, 'null'));
    j2 := public.registry_preview_items(y2, 'left', 'movalex');
    names := array_append(names, 'another manufacturer instead: new + left, suggested to the supervisor'::text); oks := array_append(oks, coalesce((j ->> 'new')::int = 1 and j2 -> 'items' -> 0 ->> 'holder' = 'GUANGDONG YANGCHENG' and j2 -> 'items' -> 0 -> 'suggestions' -> 0 ->> 'holder' = 'BAILLY CREAT/ France', false)); details := array_append(details, coalesce((j2)::text, 'null'));
    j := public.apply_registry_release(y2);
    select string_agg(m.registry_status || ' ' || m.official_price::int, ', ' order by m.official_price) into got from public.medicines m where lower(m.name) = 'generixol' and m.holder is not null;
    names := array_append(names, 'one manufacturer gone: only that medicine is marked out'::text); oks := array_append(oks, coalesce(got = 'out 12, in 14', false)); details := array_append(details, coalesce((got)::text, 'null'));

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text); oks := array_append(oks, false);
      details := array_append(details, (sqlstate || ' ' || sqlerrm || ' — after: ' || coalesce(names[cardinality(names) - 1], 'start'))::text);
    end if;
  end;

  return query
    select t.t_name, case when t.t_ok then 'نجح' else 'فشل' end, t.t_detail
    from unnest(names, oks, details) with ordinality as t(t_name, t_ok, t_detail, t_i)
    order by t.t_i;
end;
$fn$;

select * from pg_temp.test_021();
