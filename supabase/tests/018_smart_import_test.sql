-- Dawaï — 018 smart import. Paste into the SQL Editor after the migration and run
-- (everything is rolled back; only the result table is returned).
create or replace function pg_temp.test_018()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  a uuid := gen_random_uuid();   -- owner
  w uuid := gen_random_uuid();   -- active worker
  b uuid := gen_random_uuid();   -- owner of another pharmacy
  c uuid := gen_random_uuid();   -- anonymous citizen
  ph uuid; ph2 uuid;
  mhand uuid; m1000 uuid; m500 uuid; msyr uuid; mcode uuid; mplain uuid; mnew uuid;
  imp uuid; imp2 uuid;
  j jsonb; big jsonb; got text; got2 text; q int; n int;
  as_a text; as_w text; as_b text; as_c text;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (a, 't018.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner"}'),
      (w, 't018.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker"}'),
      (b, 't018.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    as_a := json_build_object('sub', a, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_b := json_build_object('sub', b, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text;

    -- Invented brand "Zorbaline": nothing of the real catalog can interfere.
    insert into public.medicines (name, form) values ('Zorbaline', 'Comprimé 1000 mg') returning id into m1000;
    insert into public.medicines (name, form) values ('Zorbaline', 'Comprimé 500 mg') returning id into m500;
    insert into public.medicines (name, form) values ('Zorbaline', 'Suspension buvable enfant 100 mg/5 ml') returning id into msyr;
    insert into public.medicines (name, form, barcode) values ('Quixotam', 'Gélule 20 mg', '6110180000012') returning id into mcode;
    insert into public.medicines (name, form) values ('Vexidrol Forte', 'Comprimé 800 mg/160 mg') returning id into mplain;

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_b, true);
    ph2 := (public.create_pharmacy('Pharmacie Test 018 B', 'ksar', null, '+22222456780', null, 18.1, -15.98, null) ->> 'id')::uuid;
    perform set_config('request.jwt.claims', as_a, true);
    ph := (public.create_pharmacy('Pharmacie Test 018', 'ksar', null, '+22222456789', null, 18.1, -15.98, null) ->> 'id')::uuid;
    perform set_config('role', 'postgres', true);
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (ph, w, 'worker', 'active');
    perform set_config('role', 'authenticated', true);

    -- ------------------------------------------------------------------ matching
    j := public.match_import_rows(ph, jsonb_build_array(
      jsonb_build_object('name', 'ZORBALINE 1000MG CP B/8'),
      jsonb_build_object('name', 'zorbaline cpr 1g bte 8'),
      jsonb_build_object('name', 'ZORBALINE ENF SUSP BUV 100MG/5ML FL 150ML'),
      jsonb_build_object('name', 'anything', 'barcode', ' 6110 1800 00012 '),
      jsonb_build_object('name', 'VEXIDROL FTE 800/160MG CP'),
      jsonb_build_object('name', 'ZORBALINE 1000'),
      jsonb_build_object('name', 'ZORBALINE'),
      jsonb_build_object('name', 'ZORBALIN 500 MG'),
      jsonb_build_object('name', 'ZORBALINE 250MG CP'),
      jsonb_build_object('name', 'PRODUITINCONNU 5MG'),
      jsonb_build_object('name', 'Zorbaline', 'form', 'Comprimé 500 mg'),
      jsonb_build_object('name', 'ZORBALINE SUSP 100MG/ML'),
      jsonb_build_object('name', null)));
    names := array_append(names, 'one answer per row'::text); oks := array_append(oks, coalesce(jsonb_array_length(j) = 13, false)); details := array_append(details, coalesce(jsonb_array_length(j)::text, 'null'));
    names := array_append(names, 'ZORBALINE 1000MG CP B/8 = Zorbaline 1000 mg (confirmed)'::text); oks := array_append(oks, coalesce((j -> 0) ->> 'status' = 'confirmed' and (j -> 0) ->> 'by' = 'name' and (j -> 0 -> 'candidates' -> 0 ->> 'id')::uuid = m1000, false)); details := array_append(details, coalesce((j -> 0)::text, 'null'));
    names := array_append(names, 'other order, 1g, bte 8: confirmed'::text); oks := array_append(oks, coalesce((j -> 1) ->> 'status' = 'confirmed' and (j -> 1 -> 'candidates' -> 0 ->> 'id')::uuid = m1000, false)); details := array_append(details, coalesce((j -> 1)::text, 'null'));
    names := array_append(names, 'syrup with bottle size: confirmed'::text); oks := array_append(oks, coalesce((j -> 2) ->> 'status' = 'confirmed' and (j -> 2 -> 'candidates' -> 0 ->> 'id')::uuid = msyr, false)); details := array_append(details, coalesce((j -> 2)::text, 'null'));
    names := array_append(names, 'known barcode: confirmed'::text); oks := array_append(oks, coalesce((j -> 3) ->> 'by' = 'barcode' and (j -> 3 -> 'candidates' -> 0 ->> 'id')::uuid = mcode and jsonb_array_length((j -> 3) -> 'candidates') = 1, false)); details := array_append(details, coalesce((j -> 3)::text, 'null'));
    names := array_append(names, 'FTE 800/160MG: confirmed'::text); oks := array_append(oks, coalesce((j -> 4) ->> 'status' = 'confirmed' and (j -> 4 -> 'candidates' -> 0 ->> 'id')::uuid = mplain, false)); details := array_append(details, coalesce((j -> 4)::text, 'null'));
    names := array_append(names, 'number without unit: strong suggestion, 1000 only'::text); oks := array_append(oks, coalesce((j -> 5) ->> 'status' = 'suggested' and (j -> 5 -> 'candidates' -> 0 ->> 'id')::uuid = m1000 and ((j -> 5) -> 'candidates' -> 0 ->> 'strong')::boolean and jsonb_array_length((j -> 5) -> 'candidates') = 1, false)); details := array_append(details, coalesce((j -> 5)::text, 'null'));
    names := array_append(names, 'name only: 3 candidates, none strong'::text); oks := array_append(oks, coalesce((j -> 6) ->> 'status' = 'suggested' and jsonb_array_length((j -> 6) -> 'candidates') = 3 and not ((j -> 6) -> 'candidates' -> 0 ->> 'strong')::boolean, false)); details := array_append(details, coalesce((j -> 6)::text, 'null'));
    names := array_append(names, 'typing error: suggestion 500 mg, never 1000'::text); oks := array_append(oks, coalesce((j -> 7) ->> 'status' = 'suggested' and (j -> 7 -> 'candidates' -> 0 ->> 'id')::uuid = m500 and jsonb_array_length((j -> 7) -> 'candidates') = 1, false)); details := array_append(details, coalesce((j -> 7)::text, 'null'));
    names := array_append(names, 'other strength (250 mg): not proposed'::text); oks := array_append(oks, coalesce((j -> 8) ->> 'status' = 'new', false)); details := array_append(details, coalesce((j -> 8)::text, 'null'));
    names := array_append(names, 'unknown medicine: new'::text); oks := array_append(oks, coalesce((j -> 9) ->> 'status' = 'new' and (j -> 9) -> 'candidates' = '[]'::jsonb, false)); details := array_append(details, coalesce((j -> 9)::text, 'null'));
    names := array_append(names, 'separate form column: confirmed'::text); oks := array_append(oks, coalesce((j -> 10) ->> 'status' = 'confirmed' and (j -> 10 -> 'candidates' -> 0 ->> 'id')::uuid = m500, false)); details := array_append(details, coalesce((j -> 10)::text, 'null'));
    names := array_append(names, '100 mg/ml is not 100 mg/5 ml'::text); oks := array_append(oks, coalesce((j -> 11) ->> 'status' = 'new', false)); details := array_append(details, coalesce((j -> 11)::text, 'null'));
    names := array_append(names, 'row without name: new, no crash'::text); oks := array_append(oks, coalesce((j -> 12) ->> 'status' = 'new', false)); details := array_append(details, coalesce((j -> 12)::text, 'null'));
    j := public.match_import_rows(ph, jsonb_build_array(jsonb_build_object('name', 'ZORBALINE 500MG CP', 'barcode', '6110180000012')));
    names := array_append(names, 'barcode of a completely different medicine: to decide'::text); oks := array_append(oks, coalesce(j -> 0 ->> 'status' = 'suggested' and (j -> 0 -> 'candidates' @> jsonb_build_array(jsonb_build_object('id', mcode))), false)); details := array_append(details, coalesce((j -> 0)::text, 'null'));
    select jsonb_agg(jsonb_build_object('name', 'x' || i)) into big from generate_series(1, 501) i;
    begin perform public.match_import_rows(ph, big); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'match: more than 500 rows refused'::text); oks := array_append(oks, coalesce(got = 'import_too_many_rows', false)); details := array_append(details, coalesce(got, 'null'));

    -- ------------------------------------------------------------------ import in batches (replace)
    perform public.set_stock(ph, m1000, 10);
    imp := public.start_stock_import(ph, 'replace', 'stock  janvier.xlsx', 2);
    j := public.last_stock_import(ph);
    names := array_append(names, 'started but nothing applied: not the last import'::text); oks := array_append(oks, coalesce(j is null, false)); details := array_append(details, coalesce(j::text, 'null'));
    j := public.import_stock_batch(p_import_id => imp, p_batch => 1, p_rows => jsonb_build_array(
      jsonb_build_object('medicine_id', m1000, 'quantity', 500, 'barcode', '6110180000029'),
      jsonb_build_object('medicine_id', m500, 'quantity', '7')));
    names := array_append(names, 'batch 1 applied'::text); oks := array_append(oks, coalesce(j = '{"imported":2,"created":0,"already_applied":false}'::jsonb, false)); details := array_append(details, coalesce(j::text, 'null'));
    select quantity into q from public.inventory where pharmacy_id = ph and medicine_id = m1000;
    select barcode into got from public.medicines where id = m1000;
    names := array_append(names, 'quantity 10 -> 500, shared catalog barcode untouched'::text); oks := array_append(oks, coalesce(q = 500 and got is null, false)); details := array_append(details, coalesce(q || ' / ' || coalesce(got, 'no barcode'), 'null'));
    j := public.find_pharmacy_medicine(ph, '6110180000029');
    names := array_append(names, 'barcode of the file works for this pharmacy'::text); oks := array_append(oks, coalesce((j ->> 'id')::uuid = m1000, false)); details := array_append(details, coalesce(j::text, 'null'));
    j := public.last_stock_import(ph);
    names := array_append(names, 'last import: not complete yet, can be undone'::text); oks := array_append(oks, coalesce(not (j ->> 'complete')::boolean and (j ->> 'can_undo')::boolean and (j ->> 'updated')::int = 1 and (j ->> 'added')::int = 1 and j ->> 'file_name' = 'stock janvier.xlsx', false)); details := array_append(details, coalesce(j::text, 'null'));
    j := public.import_stock_batch(imp, 2, '[{"name":"Nouvozin 018","dci":"Nouvozine","form":"Sirop 5 %","barcode":"6110180000036","quantity":4}]');
    perform set_config('role', 'postgres', true);  -- 025: proposed_by is not readable by clients
    select id into mnew from public.medicines where name = 'Nouvozin 018' and dci = 'Nouvozine' and form = 'Sirop 5 %' and barcode is null and not verified and proposed_by = ph;
    perform set_config('role', 'authenticated', true);
    select in_stock::text || ' ' || level into got from public.availability where pharmacy_id = ph and medicine_id = mnew;
    names := array_append(names, 'batch 2: new medicine created unverified, in this pharmacy public stock'::text); oks := array_append(oks, coalesce((j ->> 'created')::int = 1 and mnew is not null and got = 'true available', false)); details := array_append(details, coalesce(j::text || ' ' || coalesce(got, 'no availability'), 'null'));
    j := public.import_stock_batch(imp, 2, '[{"name":"Nouvozin 018","form":"Sirop 5 %","quantity":99}]');
    select quantity into q from public.inventory where pharmacy_id = ph and medicine_id = mnew;
    names := array_append(names, 'same batch sent twice: changes nothing'::text); oks := array_append(oks, coalesce((j ->> 'already_applied')::boolean and q = 4, false)); details := array_append(details, coalesce(j::text || ' quantity = ' || q, 'null'));

    -- ------------------------------------------------------------------ the other pharmacies (026: visible to all)
    perform set_config('request.jwt.claims', as_b, true);
    j := public.match_import_rows(ph2, '[{"name":"NOUVOZIN 018 SIROP 5%","barcode":"6110180000036"},{"name":"ZORBALINE 1000MG CP","barcode":"6110180000029"}]');
    names := array_append(names, 'other pharmacy: pharmacy medicine found by name (026)'::text); oks := array_append(oks, coalesce(j -> 0 ->> 'by' = 'name' and (j -> 0 -> 'candidates' -> 0 ->> 'id')::uuid = mnew, false)); details := array_append(details, coalesce((j -> 0)::text, 'null'));
    names := array_append(names, 'other pharmacy: barcode of the file ignored, matched by name'::text); oks := array_append(oks, coalesce(j -> 1 ->> 'by' = 'name', false)); details := array_append(details, coalesce((j -> 1)::text, 'null'));
    select count(*) into n from public.pharmacy_catalog(ph2) x where x.id = mnew;
    j := public.find_pharmacy_medicine(ph2, '6110180000036');
    names := array_append(names, 'other pharmacy: in its catalog (026), not the barcode of the first one'::text); oks := array_append(oks, coalesce(n = 1 and j is null, false)); details := array_append(details, coalesce(n || ' / ' || coalesce(j::text, 'not found'), 'null'));
    select string_agg(x.source, ',') into got from public.similar_medicines(ph2, 'Nouvozin', 'sirop') x where x.id = mnew;
    names := array_append(names, 'other pharmacy: « did you mean » proposes it (026)'::text); oks := array_append(oks, coalesce(got = 'pharmacy', false)); details := array_append(details, coalesce(got, 'not proposed'));
    perform set_config('request.jwt.claims', as_a, true);
    j := public.match_import_rows(ph, '[{"name":"NOUVOZIN 018 SIROP 5%"},{"name":"whatever","barcode":"6110180000036"}]');
    names := array_append(names, 'its own pharmacy: recognised next time, by name and by barcode'::text); oks := array_append(oks, coalesce(j -> 0 ->> 'by' = 'name' and j -> 1 ->> 'by' = 'barcode' and (j -> 1 -> 'candidates' -> 0 ->> 'id')::uuid = mnew, false)); details := array_append(details, coalesce(j::text, 'null'));
    perform public.link_barcode(ph, mnew, '6110180000050');
    select barcode into got from public.medicines where id = mnew;
    names := array_append(names, 'scan linked to an unverified medicine stays in the pharmacy'::text); oks := array_append(oks, coalesce(got is null and (public.find_pharmacy_medicine(ph, '6110180000050') ->> 'id')::uuid = mnew, false)); details := array_append(details, coalesce(coalesce(got, 'no shared barcode'), 'null'));
    perform set_config('request.jwt.claims', as_w, true);
    select count(*) into n from public.pharmacy_catalog(ph) x where x.id = mnew;
    names := array_append(names, 'its worker sees it and can scan it'::text); oks := array_append(oks, coalesce(n = 1 and public.find_pharmacy_medicine(ph, '6110180000036') is not null, false)); details := array_append(details, coalesce(n::text, 'null'));
    perform set_config('request.jwt.claims', as_a, true);

    -- ------------------------------------------------------------------ undo
    perform public.adjust_stock(ph, m1000, -2);   -- 2 boxes leave after the import
    j := public.undo_stock_import(imp);
    select quantity into q from public.inventory where pharmacy_id = ph and medicine_id = m1000;
    select count(*) into n from public.inventory where pharmacy_id = ph;
    select barcode into got from public.medicines where id = m1000;
    names := array_append(names, 'undo: 10 - 2 sold since = 8'::text); oks := array_append(oks, coalesce(q = 8, false)); details := array_append(details, coalesce('quantity = ' || q, 'null'));
    names := array_append(names, 'undo: medicines added by the import leave the stock'::text); oks := array_append(oks, coalesce(n = 1 and j = '{"restored":1,"removed":2,"changed_since":1}'::jsonb, false)); details := array_append(details, coalesce(j::text || ' rows = ' || n, 'null'));
    select count(*) into n from public.medicines where id = mnew;
    got := public.find_pharmacy_medicine(ph, '6110180000029') ->> 'name';
    names := array_append(names, 'undo: created medicine leaves the catalog, file barcodes forgotten'::text); oks := array_append(oks, coalesce(n = 0 and got is null, false)); details := array_append(details, coalesce(n || ' / ' || coalesce(got, 'no barcode'), 'null'));
    select count(*) into n from public.availability where pharmacy_id = ph;
    names := array_append(names, 'undo: public availability follows'::text); oks := array_append(oks, coalesce(n = 1, false)); details := array_append(details, coalesce(n::text, 'null'));
    begin perform public.undo_stock_import(imp); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'undo twice refused'::text); oks := array_append(oks, coalesce(got = 'import_undone', false)); details := array_append(details, coalesce(got, 'null'));
    begin perform public.import_stock_batch(imp, 1, '[{"name":"xx","quantity":1}]'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'no batch after undo'::text); oks := array_append(oks, coalesce(got = 'import_undone', false)); details := array_append(details, coalesce(got, 'null'));

    -- ------------------------------------------------------------------ add mode, and only the last one
    imp := public.start_stock_import(ph, 'add', null, 1);
    perform public.import_stock_batch(imp, 1, jsonb_build_array(jsonb_build_object('medicine_id', m1000, 'quantity', 5),
      jsonb_build_object('name', 'Nouvozin 018', 'form', 'Sirop 5 %', 'quantity', 3)));
    select quantity into q from public.inventory where pharmacy_id = ph and medicine_id = m1000;
    names := array_append(names, 'add: 8 + 5 = 13'::text); oks := array_append(oks, coalesce(q = 13, false)); details := array_append(details, coalesce(q::text, 'null'));
    select id into mnew from public.medicines where name = 'Nouvozin 018';
    perform set_config('request.jwt.claims', as_b, true);
    begin perform public.add_medicine(ph2, 'nouvozin 018', null, 'sirop 5 %', null, 9); got := 'no error'; exception when others then got := sqlerrm; end;
    perform public.set_stock(ph2, mnew, 9);   -- 026: another pharmacy chooses the existing one
    perform public.link_barcode(ph2, mnew, '6110180000067');
    names := array_append(names, 'other pharmacy: same name by hand refused, uses the existing one (026)'::text); oks := array_append(oks, coalesce(got = 'medicine_exists' and (public.find_pharmacy_medicine(ph2, '6110180000067') ->> 'id')::uuid = mnew, false)); details := array_append(details, coalesce(got, 'null'));
    perform set_config('request.jwt.claims', as_a, true);
    imp2 := public.start_stock_import(ph, 'replace', null, 1);
    perform public.import_stock_batch(imp2, 1, jsonb_build_array(jsonb_build_object('medicine_id', m1000, 'quantity', 1)));
    begin perform public.undo_stock_import(imp); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'only the last import can be undone'::text); oks := array_append(oks, coalesce(got = 'import_not_last', false)); details := array_append(details, coalesce(got, 'null'));
    perform public.undo_stock_import(imp2);
    select quantity into q from public.inventory where pharmacy_id = ph and medicine_id = m1000;
    names := array_append(names, 'undo of the last: back to 13'::text); oks := array_append(oks, coalesce(q = 13, false)); details := array_append(details, coalesce(q::text, 'null'));
    perform set_config('role', 'postgres', true);
    update public.stock_imports set created_at = now() - interval '8 days' where id = imp2;
    update public.stock_imports set created_at = now() - interval '9 days' where id = imp;
    perform set_config('role', 'authenticated', true);
    imp2 := public.start_stock_import(ph, 'replace', null, 1);
    perform public.import_stock_batch(imp2, 1, jsonb_build_array(jsonb_build_object('name', 'Nouvozin 018', 'form', 'sirop 5 %', 'quantity', 2)));
    perform public.undo_stock_import(imp2);
    select count(*) into n from public.medicines where id = mnew;
    names := array_append(names, 'medicine used by another pharmacy stays in the catalog'::text); oks := array_append(oks, coalesce(n = 1, false)); details := array_append(details, coalesce(n::text, 'null'));
    imp2 := public.start_stock_import(ph, 'replace', null, 1);
    perform public.import_stock_batch(imp2, 1, jsonb_build_array(jsonb_build_object('medicine_id', m1000, 'quantity', 2)));
    perform set_config('role', 'postgres', true);
    update public.stock_imports set created_at = now() - interval '8 days' where pharmacy_id = ph and id <> imp;
    update public.stock_imports set created_at = now() - interval '7 days 1 hour' where id = imp2;
    perform set_config('role', 'authenticated', true);
    begin perform public.undo_stock_import(imp2); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'undo after 7 days refused'::text); oks := array_append(oks, coalesce(got = 'import_too_old', false)); details := array_append(details, coalesce(got, 'null'));

    -- ------------------------------------------------------------------ review
    perform set_config('role', 'postgres', true);
    perform private.approve_medicine(mnew, 'Nouvozin 018', 'Sirop 5 %', '6110180000036');
    select verified::text || ' ' || barcode into got from public.medicines where id = mnew;
    names := array_append(names, 'review: verified, with its shared barcode'::text); oks := array_append(oks, coalesce(got = 'true 6110180000036', false)); details := array_append(details, coalesce(got, 'null'));
    perform set_config('role', 'authenticated', true);
    begin perform private.approve_medicine(mnew); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'review impossible from the app'::text); oks := array_append(oks, coalesce(got like 'permission denied%', false)); details := array_append(details, coalesce(got, 'null'));

    -- ------------------------------------------------------------------ added by hand: same rules
    mhand := (public.add_medicine(ph, 'Manuvex 018', 'Manuvine', 'Gélule 7 mg', '6110180000074', 5) ->> 'id')::uuid;
    perform set_config('role', 'postgres', true);  -- 025: proposed_by is not readable by clients
    select verified::text || ' ' || coalesce(barcode, 'no shared barcode') || ' ' || (proposed_by = ph)::text into got from public.medicines where id = mhand;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'added by hand: unverified, no shared barcode'::text); oks := array_append(oks, coalesce(got = 'false no shared barcode true', false)); details := array_append(details, coalesce(got, 'null'));
    j := public.sell_medicine(p_pharmacy_id => ph, p_barcode => '6110180000074', p_quantity => 2);
    names := array_append(names, 'added by hand: sold by its barcode here (5 - 2 = 3)'::text); oks := array_append(oks, coalesce((j ->> 'quantity')::int = 3 and (public.find_pharmacy_medicine(ph, '6110180000074') ->> 'id')::uuid = mhand, false)); details := array_append(details, coalesce(j::text, 'null'));
    begin perform public.add_medicine(ph, 'manuvex 018', null, 'gélule 7 mg', null, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.add_medicine(ph, 'Manuvex 018 bis', null, null, '6110180000074', 1); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    select count(*) into n from public.medicines where name = 'Manuvex 018 bis';
    names := array_append(names, 'added by hand twice, or with a code already used: refused'::text); oks := array_append(oks, coalesce(got = 'medicine_exists' and got2 = 'barcode_taken' and n = 0, false)); details := array_append(details, coalesce(got || ' / ' || got2 || ' / ' || n, 'null'));
    perform set_config('request.jwt.claims', as_b, true);
    j := public.match_import_rows(ph2, '[{"name":"MANUVEX 018 GEL 7MG","barcode":"6110180000074"}]');
    select count(*) into n from public.pharmacy_catalog(ph2) x where x.id = mhand;
    begin perform public.sell_medicine(p_pharmacy_id => ph2, p_barcode => '6110180000074'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'added by hand: the other pharmacy finds it (suggestions, catalog), not by the first one''s barcode (026)'::text); oks := array_append(oks, coalesce((j -> 0 -> 'candidates' -> 0 ->> 'id')::uuid = mhand and n = 1 and got = 'barcode_unknown', false)); details := array_append(details, coalesce((j -> 0)::text || ' ' || n || ' ' || got, 'null'));
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    select count(*) into n from public.search_medicines('manuvex 018') x where x.id = mhand and x.source = 'pharmacy';
    got := public.get_pharmacy_medicine_level(ph, mhand) ->> 'level';  -- 025: one medicine at a time, no table read
    names := array_append(names, 'citizen: found at once in the search (026), level readable for this pharmacy'::text); oks := array_append(oks, coalesce(n = 1 and got in ('available', 'low'), false)); details := array_append(details, coalesce(n || ' / ' || coalesce(got, 'absent'), 'null'));
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_a, true);

    -- ------------------------------------------------------------------ bad batches: nothing saved
    imp := public.start_stock_import(ph, 'replace', null, 1);
    begin perform public.import_stock_batch(imp, 1, jsonb_build_array(jsonb_build_object('medicine_id', m500, 'quantity', 1), jsonb_build_object('medicine_id', msyr, 'quantity', -1))); got := 'no error'; got2 := null;
    exception when others then got := sqlerrm; get stacked diagnostics got2 = pg_exception_detail; end;
    select count(*) into n from public.inventory where pharmacy_id = ph and medicine_id = m500;
    names := array_append(names, 'quantity -1: refused at row 2, nothing saved'::text); oks := array_append(oks, coalesce(got = 'invalid_quantity' and got2 = 'row 2' and n = 0, false)); details := array_append(details, coalesce(got || ' ' || coalesce(got2, ''), 'null'));
    begin perform public.import_stock_batch(imp, 1, jsonb_build_array(jsonb_build_object('medicine_id', m500, 'quantity', 1), jsonb_build_object('medicine_id', m500, 'quantity', 1))); got := 'no error'; got2 := null;
    exception when others then got := sqlerrm; get stacked diagnostics got2 = pg_exception_detail; end;
    select count(*) into n from public.inventory where pharmacy_id = ph and medicine_id = m500;
    names := array_append(names, 'same medicine twice: refused at row 2, nothing saved'::text); oks := array_append(oks, coalesce(got = 'duplicate_row' and got2 = 'row 2' and n = 0, false)); details := array_append(details, coalesce(got || ' ' || coalesce(got2, ''), 'null'));
    begin perform public.import_stock_batch(imp, 1, jsonb_build_array(jsonb_build_object('medicine_id', m500, 'quantity', 1), jsonb_build_object('medicine_id', gen_random_uuid(), 'quantity', 1))); got := 'no error'; got2 := null;
    exception when others then got := sqlerrm; get stacked diagnostics got2 = pg_exception_detail; end;
    select count(*) into n from public.inventory where pharmacy_id = ph and medicine_id = m500;
    names := array_append(names, 'unknown medicine: refused at row 2, nothing saved'::text); oks := array_append(oks, coalesce(got = 'medicine_not_found' and got2 = 'row 2' and n = 0, false)); details := array_append(details, coalesce(got || ' ' || coalesce(got2, ''), 'null'));
    begin perform public.import_stock_batch(imp, 1, jsonb_build_array(jsonb_build_object('medicine_id', m500, 'quantity', 1), jsonb_build_object('medicine_id', 'abc', 'quantity', 1))); got := 'no error'; got2 := null;
    exception when others then got := sqlerrm; get stacked diagnostics got2 = pg_exception_detail; end;
    select count(*) into n from public.inventory where pharmacy_id = ph and medicine_id = m500;
    names := array_append(names, 'bad medicine id: refused at row 2, nothing saved'::text); oks := array_append(oks, coalesce(got = 'medicine_not_found' and got2 = 'row 2' and n = 0, false)); details := array_append(details, coalesce(got || ' ' || coalesce(got2, ''), 'null'));
    begin perform public.import_stock_batch(imp, 1, jsonb_build_array(jsonb_build_object('medicine_id', m500, 'quantity', 1), jsonb_build_object('name', ' ', 'quantity', 1))); got := 'no error'; got2 := null;
    exception when others then got := sqlerrm; get stacked diagnostics got2 = pg_exception_detail; end;
    select count(*) into n from public.inventory where pharmacy_id = ph and medicine_id = m500;
    names := array_append(names, 'empty name: refused at row 2, nothing saved'::text); oks := array_append(oks, coalesce(got = 'invalid_medicine_name' and got2 = 'row 2' and n = 0, false)); details := array_append(details, coalesce(got || ' ' || coalesce(got2, ''), 'null'));
    begin perform public.import_stock_batch(imp, 1, jsonb_build_array(jsonb_build_object('medicine_id', m500, 'quantity', 1), jsonb_build_object('medicine_id', msyr, 'quantity', '1.5'))); got := 'no error'; got2 := null;
    exception when others then got := sqlerrm; get stacked diagnostics got2 = pg_exception_detail; end;
    select count(*) into n from public.inventory where pharmacy_id = ph and medicine_id = m500;
    names := array_append(names, 'quantity 1.5: refused at row 2, nothing saved'::text); oks := array_append(oks, coalesce(got = 'invalid_quantity' and n = 0 and got2 = 'row 2', false)); details := array_append(details, coalesce(got || ' ' || coalesce(got2, ''), 'null'));
    begin perform public.import_stock_batch(imp, 1, jsonb_build_array(jsonb_build_object('medicine_id', m500, 'quantity', 1), jsonb_build_object('medicine_id', msyr, 'quantity', 100001))); got := 'no error'; got2 := null;
    exception when others then got := sqlerrm; get stacked diagnostics got2 = pg_exception_detail; end;
    select count(*) into n from public.inventory where pharmacy_id = ph and medicine_id = m500;
    names := array_append(names, 'quantity 100001: refused at row 2, nothing saved'::text); oks := array_append(oks, coalesce(got = 'invalid_quantity' and n = 0 and got2 = 'row 2', false)); details := array_append(details, coalesce(got || ' ' || coalesce(got2, ''), 'null'));
    begin perform public.import_stock_batch(imp, 1, jsonb_build_array(jsonb_build_object('medicine_id', m500, 'quantity', 1), jsonb_build_object('medicine_id', msyr, 'quantity', 1, 'barcode', 'a b'))); got := 'no error'; got2 := null;
    exception when others then got := sqlerrm; get stacked diagnostics got2 = pg_exception_detail; end;
    select count(*) into n from public.inventory where pharmacy_id = ph and medicine_id = m500;
    names := array_append(names, 'invalid barcode: refused at row 2, nothing saved'::text); oks := array_append(oks, coalesce(got = 'invalid_barcode' and n = 0 and got2 = 'row 2', false)); details := array_append(details, coalesce(got || ' ' || coalesce(got2, ''), 'null'));
    begin perform public.import_stock_batch(imp, 1, jsonb_build_array(jsonb_build_object('medicine_id', m500, 'quantity', 1), '5'::jsonb)); got := 'no error'; got2 := null;
    exception when others then got := sqlerrm; get stacked diagnostics got2 = pg_exception_detail; end;
    select count(*) into n from public.inventory where pharmacy_id = ph and medicine_id = m500;
    names := array_append(names, 'row that is not an object: refused at row 2, nothing saved'::text); oks := array_append(oks, coalesce(got = 'import_invalid_row' and n = 0 and got2 = 'row 2', false)); details := array_append(details, coalesce(got || ' ' || coalesce(got2, ''), 'null'));
    begin perform public.import_stock_batch(imp, 1, '[]'::jsonb); got := 'no error'; got2 := null;
    exception when others then got := sqlerrm; get stacked diagnostics got2 = pg_exception_detail; end;
    select count(*) into n from public.inventory where pharmacy_id = ph and medicine_id = m500;
    names := array_append(names, 'empty batch refused'::text); oks := array_append(oks, coalesce(got = 'import_empty' and n = 0, false)); details := array_append(details, coalesce(got || ' ' || coalesce(got2, ''), 'null'));
    begin perform public.import_stock_batch(imp, 1, (select jsonb_agg(jsonb_build_object('name', 'Row ' || i, 'quantity', 1)) from generate_series(1, 501) as i)); got := 'no error'; got2 := null;
    exception when others then got := sqlerrm; get stacked diagnostics got2 = pg_exception_detail; end;
    select count(*) into n from public.inventory where pharmacy_id = ph and medicine_id = m500;
    names := array_append(names, 'more than 500 rows in a batch refused'::text); oks := array_append(oks, coalesce(got = 'import_too_many_rows' and n = 0, false)); details := array_append(details, coalesce(got || ' ' || coalesce(got2, ''), 'null'));
    begin perform public.import_stock_batch(imp, 2, '[{"name":"xx","quantity":1}]'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'batch number out of range'::text); oks := array_append(oks, coalesce(got = 'invalid_batch', false)); details := array_append(details, coalesce(got, 'null'));
    begin perform public.start_stock_import(ph, 'merge', null, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'unknown mode refused'::text); oks := array_append(oks, coalesce(got = 'invalid_mode', false)); details := array_append(details, coalesce(got, 'null'));
    perform public.import_stock_batch(imp, 1, jsonb_build_array(jsonb_build_object('medicine_id', m500, 'quantity', 1, 'barcode', '6110180000012')));
    select barcode into got from public.medicines where id = m500;
    names := array_append(names, 'barcode already used by another medicine: not stolen'::text); oks := array_append(oks, coalesce(got is null, false)); details := array_append(details, coalesce('barcode = ' || coalesce(got, 'null'), 'null'));

    imp2 := public.start_stock_import(ph, 'add', null, 1);
    begin perform public.import_stock_batch(imp2, 1, jsonb_build_array(jsonb_build_object('medicine_id', m500, 'quantity', 100000))); got := 'no error'; exception when others then got := sqlerrm; end;
    select quantity into q from public.inventory where pharmacy_id = ph and medicine_id = m500;
    names := array_append(names, 'add: total above 100000 refused'::text); oks := array_append(oks, coalesce(got = 'invalid_quantity' and q = 1, false)); details := array_append(details, coalesce(got || ', quantity = ' || q, 'null'));
    perform public.import_stock_batch(imp2, 1, jsonb_build_array(jsonb_build_object('name', 'Zerovan 018', 'dci', 'Zerovanine', 'form', 'Sirop', 'quantity', 0)));
    select s.level || ' ' || m.dci into got from public.availability s join public.medicines m on m.id = s.medicine_id where s.pharmacy_id = ph and m.name = 'Zerovan 018';
    names := array_append(names, 'imported with quantity 0: in the list, unavailable for citizens'::text); oks := array_append(oks, coalesce(got = 'out Zerovanine', false)); details := array_append(details, coalesce(got, 'null'));

    -- ------------------------------------------------------------------ barcode linked to a reviewed medicine
    j := public.link_barcode(ph, msyr, ' 6110 1800 00081 ');
    select coalesce(barcode, 'no shared barcode') into got from public.medicines where id = msyr;
    names := array_append(names, 'barcode linked to a reviewed medicine: nothing written in the shared catalog'::text); oks := array_append(oks, coalesce(got = 'no shared barcode' and j ->> 'barcode' = '6110180000081', false)); details := array_append(details, coalesce(got || ' ' || j::text, 'null'));
    perform public.set_stock(ph, msyr, 4);
    j := public.sell_medicine(p_pharmacy_id => ph, p_barcode => '6110180000081');
    select barcode into got from public.pharmacy_catalog(ph) x where x.id = msyr;
    names := array_append(names, 'it works here: scan, sale, stock list'::text); oks := array_append(oks, coalesce((public.find_pharmacy_medicine(ph, '6110180000081') ->> 'id')::uuid = msyr and (j ->> 'quantity')::int = 3 and got = '6110180000081', false)); details := array_append(details, coalesce(j::text || ' ' || coalesce(got, 'null'), 'null'));
    begin perform public.link_barcode(ph, mplain, '6110180000081'); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.link_barcode(ph, mplain, '6110180000012'); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    names := array_append(names, 'code already used here, or in the shared catalog: refused'::text); oks := array_append(oks, coalesce(got = 'barcode_taken' and got2 = 'barcode_taken', false)); details := array_append(details, coalesce(got || ' / ' || got2, 'null'));
    perform set_config('request.jwt.claims', as_b, true);
    got := coalesce(public.find_pharmacy_medicine(ph2, '6110180000081') ->> 'name', 'unknown');
    perform public.link_barcode(ph2, mplain, '6110180000081');
    names := array_append(names, 'the other pharmacy: not recognised, and free to link it itself'::text); oks := array_append(oks, coalesce(got = 'unknown' and (public.find_pharmacy_medicine(ph2, '6110180000081') ->> 'id')::uuid = mplain, false)); details := array_append(details, coalesce(got, 'null'));
    perform set_config('role', 'postgres', true);
    select count(*) into n from public.pharmacy_barcodes b join public.medicines m on m.id = b.medicine_id
    where m.barcode is null and b.barcode = '6110180000081' and m.id in (msyr, mplain);
    names := array_append(names, 'both proposals wait for the review'::text); oks := array_append(oks, coalesce(n = 2, false)); details := array_append(details, coalesce(n::text, 'null'));
    perform private.approve_medicine(msyr, p_barcode => '6110180000081');
    select name || ' ' || verified || ' ' || barcode into got from public.medicines where id = msyr;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'review: the barcode becomes shared, name unchanged, wins in every pharmacy'::text); oks := array_append(oks, coalesce(got = 'Zorbaline true 6110180000081' and (public.find_pharmacy_medicine(ph2, '6110180000081') ->> 'id')::uuid = msyr, false)); details := array_append(details, coalesce(got, 'null'));
    perform set_config('request.jwt.claims', as_a, true);

    -- ------------------------------------------------------------------ saved columns
    perform public.save_import_layout(ph, 'designation|qte', '{"name":0,"quantity":1}');
    perform public.save_import_layout(ph, 'designation|qte', '{"name":0,"quantity":2}');
    j := public.get_import_layouts(ph);
    names := array_append(names, 'columns saved, then replaced'::text); oks := array_append(oks, coalesce(j = '{"designation|qte":{"name":0,"quantity":2}}'::jsonb, false)); details := array_append(details, coalesce(j::text, 'null'));
    for n in 1..25 loop perform public.save_import_layout(ph, 'sig' || n, '{"name":0}'); end loop;
    perform set_config('role', 'postgres', true);
    select count(*) into n from public.stock_import_layouts where pharmacy_id = ph;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, '20 layouts kept at most'::text); oks := array_append(oks, coalesce(n = 20, false)); details := array_append(details, coalesce(n::text, 'null'));

    -- ------------------------------------------------------------------ access
    perform set_config('request.jwt.claims', as_w, true);
    got2 := '';
    begin perform public.match_import_rows(ph, '[{"name":"xx"}]'); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'not_owner' then got2 := got2 || 'match: ' || got || '; '; end if;
    begin perform public.start_stock_import(ph, 'add', null, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'not_owner' then got2 := got2 || 'start: ' || got || '; '; end if;
    begin perform public.import_stock_batch(imp, 1, '[{"name":"xx","quantity":1}]'); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'not_owner' then got2 := got2 || 'batch: ' || got || '; '; end if;
    begin perform public.last_stock_import(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'not_owner' then got2 := got2 || 'last: ' || got || '; '; end if;
    begin perform public.undo_stock_import(imp); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'not_owner' then got2 := got2 || 'undo: ' || got || '; '; end if;
    begin perform public.get_import_layouts(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'not_owner' then got2 := got2 || 'get layouts: ' || got || '; '; end if;
    begin perform public.save_import_layout(ph, 'sig25', '{}'); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'not_owner' then got2 := got2 || 'save layout: ' || got || '; '; end if;
    names := array_append(names, 'worker: refused by the 7 owner functions'::text); oks := array_append(oks, coalesce(got2 = '', false)); details := array_append(details, coalesce(case when got2 = '' then 'not_owner' else got2 end, 'null'));
    perform set_config('request.jwt.claims', as_b, true);
    got2 := '';
    begin perform public.match_import_rows(ph, '[{"name":"xx"}]'); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'not_owner' then got2 := got2 || 'match: ' || got || '; '; end if;
    begin perform public.start_stock_import(ph, 'add', null, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'not_owner' then got2 := got2 || 'start: ' || got || '; '; end if;
    begin perform public.import_stock_batch(imp, 1, '[{"name":"xx","quantity":1}]'); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'not_owner' then got2 := got2 || 'batch: ' || got || '; '; end if;
    begin perform public.last_stock_import(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'not_owner' then got2 := got2 || 'last: ' || got || '; '; end if;
    begin perform public.undo_stock_import(imp); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'not_owner' then got2 := got2 || 'undo: ' || got || '; '; end if;
    begin perform public.get_import_layouts(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'not_owner' then got2 := got2 || 'get layouts: ' || got || '; '; end if;
    begin perform public.save_import_layout(ph, 'sig25', '{}'); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'not_owner' then got2 := got2 || 'save layout: ' || got || '; '; end if;
    names := array_append(names, 'other owner: refused by the 7 owner functions'::text); oks := array_append(oks, coalesce(got2 = '', false)); details := array_append(details, coalesce(case when got2 = '' then 'not_owner' else got2 end, 'null'));
    perform set_config('request.jwt.claims', as_c, true);
    got2 := '';
    begin perform public.match_import_rows(ph, '[{"name":"xx"}]'); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'anonymous_not_allowed' then got2 := got2 || 'match: ' || got || '; '; end if;
    begin perform public.start_stock_import(ph, 'add', null, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'anonymous_not_allowed' then got2 := got2 || 'start: ' || got || '; '; end if;
    begin perform public.import_stock_batch(imp, 1, '[{"name":"xx","quantity":1}]'); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'anonymous_not_allowed' then got2 := got2 || 'batch: ' || got || '; '; end if;
    begin perform public.last_stock_import(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'anonymous_not_allowed' then got2 := got2 || 'last: ' || got || '; '; end if;
    begin perform public.undo_stock_import(imp); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'anonymous_not_allowed' then got2 := got2 || 'undo: ' || got || '; '; end if;
    begin perform public.get_import_layouts(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'anonymous_not_allowed' then got2 := got2 || 'get layouts: ' || got || '; '; end if;
    begin perform public.save_import_layout(ph, 'sig25', '{}'); got := 'no error'; exception when others then got := sqlerrm; end;
    if got <> 'anonymous_not_allowed' then got2 := got2 || 'save layout: ' || got || '; '; end if;
    names := array_append(names, 'anonymous citizen: refused by the 7 owner functions'::text); oks := array_append(oks, coalesce(got2 = '', false)); details := array_append(details, coalesce(case when got2 = '' then 'anonymous_not_allowed' else got2 end, 'null'));
    got2 := '';
    perform set_config('request.jwt.claims', as_b, true);
    begin perform public.pharmacy_catalog(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    got2 := got2 || got || ' ';
    begin perform public.find_pharmacy_medicine(ph, 'xxxx'); got := 'no error'; exception when others then got := sqlerrm; end;
    got2 := got2 || got || ' ';
    perform set_config('request.jwt.claims', as_c, true);
    begin perform public.pharmacy_catalog(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    got2 := got2 || got || ' ';
    begin perform public.find_pharmacy_medicine(ph, 'xxxx'); got := 'no error'; exception when others then got := sqlerrm; end;
    got2 := got2 || got;
    names := array_append(names, 'catalog and scan: other pharmacy and anonymous refused'::text); oks := array_append(oks, coalesce(got2 = 'not_member not_member anonymous_not_allowed anonymous_not_allowed', false)); details := array_append(details, coalesce(got2, 'null'));
    perform set_config('request.jwt.claims', as_a, true);
    got2 := '';
    begin perform 1 from public.stock_imports; got2 := got2 || 'stock_imports readable; '; exception when insufficient_privilege then null; end;
    begin perform 1 from public.stock_import_items; got2 := got2 || 'stock_import_items readable; '; exception when insufficient_privilege then null; end;
    begin perform 1 from public.pharmacy_barcodes; got2 := got2 || 'pharmacy_barcodes readable; '; exception when insufficient_privilege then null; end;
    begin perform 1 from public.stock_import_layouts; got2 := got2 || 'stock_import_layouts readable; '; exception when insufficient_privilege then null; end;
    names := array_append(names, 'journal tables unreadable by clients'::text); oks := array_append(oks, coalesce(got2 = '', false)); details := array_append(details, coalesce(case when got2 = '' then 'permission denied' else got2 end, 'null'));
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    begin perform public.match_import_rows(ph, '[{"name":"xx"}]'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'not signed in: refused'::text); oks := array_append(oks, coalesce(got like 'permission denied%', false)); details := array_append(details, coalesce(got, 'null'));
    perform set_config('role', 'postgres', true);
    select string_agg(p.proname, ', ') into got from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where s.nspname = 'public' and p.prokind = 'f' and has_function_privilege('authenticated', p.oid, 'execute')
      and p.proname in ('match_import_rows', 'start_stock_import', 'import_stock_batch', 'pharmacy_catalog', 'find_pharmacy_medicine', 'last_stock_import', 'undo_stock_import', 'get_import_layouts', 'save_import_layout')
      and p.prosrc not like '%private.assert_not_anonymous%';
    select count(*) into n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where s.nspname = 'public' and p.prosrc like '%private.assert_not_anonymous%'
      and p.proname in ('match_import_rows', 'start_stock_import', 'import_stock_batch', 'pharmacy_catalog', 'find_pharmacy_medicine', 'last_stock_import', 'undo_stock_import', 'get_import_layouts', 'save_import_layout');
    names := array_append(names, 'every new function has the anonymous guard (9 checked)'::text); oks := array_append(oks, coalesce(got is null and n = 9, false)); details := array_append(details, coalesce(coalesce(got, 'all guarded'), 'null'));

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text); oks := array_append(oks, false);
      details := array_append(details, sqlstate || ' ' || sqlerrm || ' — after: ' || coalesce(names[cardinality(names) - 1], 'start'));
    end if;
  end;
  return query
    select t.t_name, case when t.t_ok then 'نجح' else 'فشل' end, t.t_detail
    from unnest(names, oks, details) with ordinality as t(t_name, t_ok, t_detail, t_i)
    order by t.t_i;
end;
$fn$;

select * from pg_temp.test_018();
