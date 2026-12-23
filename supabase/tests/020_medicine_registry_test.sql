-- Dawaï — test of 020_medicine_registry. Paste into the SQL Editor (after 020) and run.
-- Two small invented editions ("year 1", "year 2"): everything is rolled back, only the result table is
-- returned. It gives the same result before and after the real registry is applied.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_020()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  a uuid := gen_random_uuid();   -- supervisor (and owner of a pharmacy)
  b uuid := gen_random_uuid();   -- ordinary pharmacist
  c uuid := gen_random_uuid();   -- anonymous citizen
  ph uuid;
  mtab uuid; msep uuid; mtwo uuid; mph uuid; msyr uuid; mgone uuid; mren uuid;
  y1 uuid; y2 uuid; y0 uuid;
  j jsonb; j2 jsonb; got text; got2 text; n int; q int;
  as_a text; as_b text; as_c text;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (a, 't020.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Supervisor"}'),
      (b, 't020.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    insert into private.admins (user_id) values (a);
    as_a := json_build_object('sub', a, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_b := json_build_object('sub', b, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text;

    -- ------------------------------------------------------------------ cleaned texts
    names := array_append(names, 'plain: accents, capitals, spaces'::text); oks := array_append(oks, coalesce(private.plain('  GÉLULE   Crème œil ') = 'gelule creme oeil', false)); details := array_append(details, coalesce((private.plain('  GÉLULE   Crème œil '))::text, 'null'));
    names := array_append(names, 'same medicine: "DOLIPRANE 500 CP | Cp 500mg B/16" and "Doliprane Comprimé 500 mg"'::text); oks := array_append(oks, coalesce(private.med_key('DOLIPRANE 500 CP Cp 500mg B/16') = private.med_key('Doliprane Comprimé 500 mg'), false)); details := array_append(details, coalesce((private.med_key('DOLIPRANE 500 CP Cp 500mg B/16'))::text, 'null'));
    names := array_append(names, 'strengths "10/160/12.5mg" and "10 + 20mg" read whole'::text); oks := array_append(oks, coalesce(private.med_key('Zorb 10/160/12.5mg') = private.med_key('Zorb 10mg 160 mg 12,5mg') and private.med_key('Zorb 10 + 20mg') = private.med_key('Zorb 10mg 20mg'), false)); details := array_append(details, coalesce((private.med_key('Zorb 10/160/12.5mg'))::text, 'null'));
    names := array_append(names, 'box: B/30, B/10*10, FL/60ml (not 125mg/5ml), T/15g'::text); oks := array_append(oks, coalesce(private.med_pack('Cp B/30') = '{b30}' and private.med_pack('Cp B/10*10') = '{b100}' and private.med_pack('Sirop 125mg/5ml FL/60ML') = '{v60}' and private.med_pack('Crème T/15g') = '{w15}', false)); details := array_append(details, coalesce((private.med_pack('Cp B/10*10')::text || private.med_pack('Sirop 125mg/5ml FL/60ML')::text || private.med_pack('Crème T/15g')::text)::text, 'null'));

    -- ------------------------------------------------------------------ who may do what
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_b, true);
    got := '';
    begin perform public.start_registry_release('Edition', current_date, 'f', 1); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    begin perform public.upload_registry_lines(gen_random_uuid(), '[]'); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    begin perform public.preview_registry_release(gen_random_uuid()); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    begin perform public.registry_preview_items(gen_random_uuid(), 'new'); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    begin perform public.decide_registry_lines(gen_random_uuid(), '{1}', 'accept'); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    begin perform public.decide_registry_medicine(gen_random_uuid(), gen_random_uuid()); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    begin perform public.apply_registry_release(gen_random_uuid()); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    begin perform public.list_registry_releases(); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    begin perform public.delete_registry_draft(gen_random_uuid()); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    names := array_append(names, 'ordinary pharmacist: the 9 supervisor functions refused'::text); oks := array_append(oks, coalesce(got = repeat(' not_admin', 9), false)); details := array_append(details, coalesce((got)::text, 'null'));
    names := array_append(names, 'is_admin(): false for a pharmacist'::text); oks := array_append(oks, coalesce(not public.is_admin(), false)); details := array_append(details, coalesce((public.is_admin())::text, 'null'));
    perform set_config('request.jwt.claims', as_c, true);
    got := '';
    begin perform public.start_registry_release('Edition', current_date, 'f', 1); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    begin perform public.upload_registry_lines(gen_random_uuid(), '[]'); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    begin perform public.preview_registry_release(gen_random_uuid()); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    begin perform public.registry_preview_items(gen_random_uuid(), 'new'); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    begin perform public.decide_registry_lines(gen_random_uuid(), '{1}', 'accept'); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    begin perform public.decide_registry_medicine(gen_random_uuid(), gen_random_uuid()); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    begin perform public.apply_registry_release(gen_random_uuid()); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    begin perform public.list_registry_releases(); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    begin perform public.delete_registry_draft(gen_random_uuid()); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    names := array_append(names, 'anonymous citizen: refused by the 9 functions'::text); oks := array_append(oks, coalesce(got = repeat(' anonymous_not_allowed', 9), false)); details := array_append(details, coalesce((got)::text, 'null'));
    got := '';
    foreach got2 in array array['private.admins', 'private.registry_lines', 'private.registry_orphans', 'private.medicine_prices'] loop
      begin execute 'select count(*) from ' || got2; got := got || ' ' || got2; exception when insufficient_privilege then null; end;
    end loop;
    begin perform created_by from public.registry_releases; got := got || ' created_by'; exception when insufficient_privilege then null; end;
    names := array_append(names, 'admins, lines, prices and who uploaded: unreadable by clients'::text); oks := array_append(oks, coalesce(got = '', false)); details := array_append(details, coalesce(('readable:' || got)::text, 'null'));

    -- ------------------------------------------------------------------ catalog before year 1 (invented brands)
    perform set_config('role', 'postgres', true);
    insert into public.medicines (name, dci, form, barcode) values ('Zorbaline', 'Zorbine', 'Comprimé 500 mg', '6110200000014') returning id into mtab;
    insert into public.medicines (name, dci, form) values ('Quixotam', 'Quixine', 'Gélule 20 mg') returning id into mtwo;
    insert into public.medicines (name, dci, form) values ('Vexidrol', 'Vexine', 'Crème 1 %') returning id into msep;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_a, true);
    names := array_append(names, 'is_admin(): true for the supervisor'::text); oks := array_append(oks, coalesce(public.is_admin(), false)); details := array_append(details, coalesce((public.is_admin())::text, 'null'));
    ph := (public.create_pharmacy('Pharmacie Test 020', 'ksar', null, '+22222456789', null, 18.1, -15.98, null) ->> 'id')::uuid;
    perform public.set_stock(ph, mtab, 7);
    perform public.set_stock(ph, mtwo, 2);
    mph := (public.add_medicine(ph, 'MANUVEX SP', null, '125MG/5ML FL/60ML', '6110200000021', 3) ->> 'id')::uuid;

    -- ------------------------------------------------------------------ year 1: upload
    y1 := public.start_registry_release('  Test 020 Mars ', current_date + 200, 'mars.pdf', 12);
    n := public.upload_registry_lines(y1, '[
      {"n":1,"nom":"ZORBALINE 500","dci":"Zorbine","forme":"Cp pell 500mg B/16","titulaire":"LAB/ France","source":"Monopole","prix_grossiste":"40","prix_public_mru":"50","prix_devise":"1.2","devise":"EUR","pght":"30","camec":"0","a_verifier":""},
      {"n":2,"nom":"QUIXOTAM","dci":"Quixine","forme":"Gelu 20mg B/14","source":"Hors monopole","prix_public_mru":"80"},
      {"n":3,"nom":"QUIXOTAM","dci":"Quixine","forme":"Gelu 20mg B/28","source":"Hors monopole","prix_public_mru":"150"},
      {"n":4,"nom":"MANUVEX","dci":"Manuvine","forme":"Sirop 125mg/5ml FL/60ml","source":"Hors monopole","prix_public_mru":"90"},
      {"n":5,"nom":"GONEVAR","dci":"Gonine","forme":"Cp 5mg B/30","source":"Hors monopole","prix_public_mru":"20"},
      {"n":6,"nom":"RENAMOL 10","dci":"Renamine","forme":"Cp 10mg B/30","source":"Hors monopole","prix_public_mru":"60"}]');
    n := public.upload_registry_lines(y1, '[
      {"n":7,"nom":"DUPLAX","dci":"Duplaxine","forme":"Cp 1mg B/10","titulaire":"LAB A","source":"Hors monopole","prix_public_mru":"10"},
      {"n":8,"nom":"Duplax","dci":"DUPLAXINE","forme":"CP 1MG  B/10","titulaire":"LAB A","source":"Hors monopole","prix_public_mru":"10"},
      {"n":9,"nom":"CONFLIX","dci":"Conflixine","forme":"Cp 2mg B/10","titulaire":"LAB A","source":"Hors monopole","prix_public_mru":"30"},
      {"n":10,"nom":"CONFLIX","dci":"Conflixine","forme":"Cp 2mg B/10","titulaire":"LAB A","source":"Hors monopole","prix_public_mru":"35"},
      {"n":11,"nom":"CUTTEXT","dci":"Cuttine","forme":"Cp 3mg B/10","source":"Hors monopole","prix_public_mru":"25","a_verifier":"oui: texte coupé"}]');
    begin perform public.preview_registry_release(y1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'preview refused while a line is missing (11 of 12)'::text); oks := array_append(oks, coalesce(n = 11 and got = 'registry_incomplete', false)); details := array_append(details, coalesce((n || ' ' || got)::text, 'null'));
    begin perform public.apply_registry_release(y1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'apply refused before the preview'::text); oks := array_append(oks, coalesce(got = 'registry_not_previewed', false)); details := array_append(details, coalesce((got)::text, 'null'));
    begin perform public.upload_registry_lines(y1, '[{"n":12,"nom":"OK BRAND","prix_public_mru":"12"},{"n":13,"nom":"BAD","prix_public_mru":"12 MRU"}]'); got := 'no error'; exception when others then got := sqlerrm; get stacked diagnostics got2 = pg_exception_detail; end;
    names := array_append(names, 'unreadable price: batch refused, line named'::text); oks := array_append(oks, coalesce(got = 'registry_invalid_line' and got2 = 'line 13', false)); details := array_append(details, coalesce((got || ' ' || got2)::text, 'null'));
    perform public.upload_registry_lines(y1, '[{"n":12,"nom":"NOPRICE","dci":"Nopricine","forme":"Cp 4mg B/10","source":"Monopole","prix_public_mru":""}]');
    n := public.upload_registry_lines(y1, '[{"n":12,"nom":"NOPRICE","dci":"Nopricine","forme":"Cp 4mg B/10","source":"Monopole","prix_public_mru":""}]');
    names := array_append(names, 'same batch sent twice: still 12 lines'::text); oks := array_append(oks, coalesce(n = 12, false)); details := array_append(details, coalesce((n)::text, 'null'));

    -- ------------------------------------------------------------------ year 1: preview
    select count(*) into q from public.medicines;
    j := public.preview_registry_release(y1);
    select count(*) into n from public.medicines;
    names := array_append(names, 'preview: new 5, merged 2, duplicate 1, review 4'::text); oks := array_append(oks, coalesce((j ->> 'new')::int = 5 and (j ->> 'merged')::int = 2 and (j ->> 'duplicate')::int = 1 and (j ->> 'review')::int = 4, false)); details := array_append(details, coalesce((j)::text, 'null'));
    names := array_append(names, 'preview changes nothing in the catalog'::text); oks := array_append(oks, coalesce(n = q and (select official_price is null and name = 'Zorbaline' from public.medicines where id = mtab), false)); details := array_append(details, coalesce((n - q)::text, 'null'));
    j := public.registry_preview_items(y1, 'merged');
    names := array_append(names, 'clearly the same: merged, even when added by hand by a pharmacy'::text); oks := array_append(oks, coalesce((select bool_and((x ->> 'n' = '1' and (x -> 'medicine' ->> 'id')::uuid = mtab) or (x ->> 'n' = '4' and (x -> 'medicine' ->> 'id')::uuid = mph)) from jsonb_array_elements(j -> 'items') x), false)); details := array_append(details, coalesce((j)::text, 'null'));
    j := public.registry_preview_items(y1, 'unmatched', 'quixotam');
    names := array_append(names, 'two boxes possible: not merged alone, both suggested'::text); oks := array_append(oks, coalesce((j ->> 'total')::int = 1 and jsonb_array_length(j -> 'items' -> 0 -> 'suggestions') = 2 and (j -> 'items' -> 0 ->> 'pharmacies')::int >= 1, false)); details := array_append(details, coalesce((j)::text, 'null'));
    j := public.registry_preview_items(y1, 'unmatched', 'vexidrol');
    names := array_append(names, 'not in the registry: listed, without suggestion'::text); oks := array_append(oks, coalesce((j ->> 'total')::int = 1 and j -> 'items' -> 0 -> 'suggestions' = '[]'::jsonb, false)); details := array_append(details, coalesce((j)::text, 'null'));
    j := public.registry_preview_items(y1, 'review');
    select string_agg((x ->> 'n') || ' ' || (x ->> 'reason'), ', ' order by (x ->> 'n')::int) into got from jsonb_array_elements(j -> 'items') x;
    names := array_append(names, 'to review: same medicine at two prices, cut text, no price'::text); oks := array_append(oks, coalesce(got = '9 duplicate, 10 duplicate, 11 to_check, 12 no_price', false)); details := array_append(details, coalesce((got)::text, 'null'));
    j := public.registry_preview_items(y1, 'new', null, 1, 2);
    names := array_append(names, 'lists by pages'::text); oks := array_append(oks, coalesce((j ->> 'total')::int = 5 and jsonb_array_length(j -> 'items') = 2, false)); details := array_append(details, coalesce((j ->> 'total')::text, 'null'));

    -- ------------------------------------------------------------------ year 1: decisions, then apply
    begin perform public.decide_registry_lines(y1, '{9,10}', 'accept'); got := 'no error'; exception when others then got := sqlerrm; end;
    j := public.decide_registry_lines(y1, '{10}', 'accept');
    names := array_append(names, 'one of the two prices accepted: the other is left aside'::text); oks := array_append(oks, coalesce(got = 'registry_same_medicine' and (j ->> 'review')::int = 2 and (j ->> 'skipped')::int = 1 and (j ->> 'new')::int = 6, false)); details := array_append(details, coalesce((got || ' ' || j)::text, 'null'));
    j := public.decide_registry_lines(y1, '{11}', 'accept');
    j := public.decide_registry_medicine(y1, mtwo, 3);
    names := array_append(names, 'supervisor: Quixotam is the box of 28'::text); oks := array_append(oks, coalesce((j ->> 'merged')::int = 3 and (j ->> 'review')::int = 1, false)); details := array_append(details, coalesce((j)::text, 'null'));
    j := public.decide_registry_medicine(y1, msep);
    begin perform public.decide_registry_medicine(y1, msep, 3); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a line already taken cannot be given to another medicine'::text); oks := array_append(oks, coalesce(got = 'registry_line_taken', false)); details := array_append(details, coalesce((got)::text, 'null'));
    j := public.apply_registry_release(y1);
    names := array_append(names, 'applied: 9 lines, 1 still to review'::text); oks := array_append(oks, coalesce((j ->> 'applied')::int = 9 and (j ->> 'review')::int = 1 and j ->> 'applied_at' is not null, false)); details := array_append(details, coalesce((j)::text, 'null'));
    select name || ' | ' || form || ' | ' || official_price || ' | ' || monopoly || ' | ' || registry_status || ' | ' || barcode into got from public.medicines where id = mtab;
    names := array_append(names, 'merged: same id, official name, price, Monopole; shared barcode kept'::text); oks := array_append(oks, coalesce(got = 'ZORBALINE 500 | Cp pell 500mg B/16 | 50.00 | true | in | 6110200000014', false)); details := array_append(details, coalesce((got)::text, 'null'));
    select quantity into q from public.inventory where pharmacy_id = ph and medicine_id = mtab;
    j := public.sell_medicine(p_pharmacy_id => ph, p_barcode => '6110200000014');
    names := array_append(names, 'stock and scan untouched (7, then 6 after a sale)'::text); oks := array_append(oks, coalesce(q = 7 and (j ->> 'quantity')::int = 6, false)); details := array_append(details, coalesce((j)::text, 'null'));
    select verified::text || ' ' || name || ' ' || official_price into got from public.medicines where id = mph;
    names := array_append(names, 'added by hand by a pharmacy: now official, its private barcode works'::text); oks := array_append(oks, coalesce(got = 'true MANUVEX 90.00' and (public.find_pharmacy_medicine(ph, '6110200000021') ->> 'id')::uuid = mph, false)); details := array_append(details, coalesce((got)::text, 'null'));
    select name || ' ' || coalesce(registry_status, 'never') || ' ' || verified into got from public.medicines where id = msep;
    names := array_append(names, 'not in the registry: stays as it was'::text); oks := array_append(oks, coalesce(got = 'Vexidrol never true', false)); details := array_append(details, coalesce((got)::text, 'null'));
    select count(*) into n from public.medicines where name in ('DUPLAX', 'Duplax', 'CONFLIX', 'NOPRICE');
    select official_price into q from public.medicines where name = 'CONFLIX';
    names := array_append(names, 'duplicate once, accepted price kept, undecided line absent'::text); oks := array_append(oks, coalesce(n = 2 and q = 35, false)); details := array_append(details, coalesce((n || ' / ' || q)::text, 'null'));
    j := public.decide_registry_lines(y1, '{12}', 'accept');
    j := public.apply_registry_release(y1);
    names := array_append(names, 'decided later, applied again: only that line is added'::text); oks := array_append(oks, coalesce((j ->> 'applied')::int = 10 and (j ->> 'review')::int = 0 and (select count(*) from public.medicines where name = 'NOPRICE' and official_price is null) = 1, false)); details := array_append(details, coalesce((j)::text, 'null'));
    begin perform public.upload_registry_lines(y1, '[{"n":1,"nom":"CHANGED"}]'); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.delete_registry_draft(y1); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    names := array_append(names, 'applied edition: neither changed nor deleted'::text); oks := array_append(oks, coalesce(got = 'release_applied' and got2 = 'release_not_found', false)); details := array_append(details, coalesce((got || ' / ' || got2)::text, 'null'));

    -- ------------------------------------------------------------------ citizen
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    select string_agg(x.name || ' ' || x.form, ', ') into got from public.search_medicines('zorbaline 500') x;
    select bool_or(x.available) into strict got2 from public.search_medicines('ZORBÀLINE') x where x.id = mtab;
    names := array_append(names, 'search: any case, accents, several words; says if a pharmacy has it'::text); oks := array_append(oks, coalesce(got = 'ZORBALINE 500 Cp pell 500mg B/16' and got2 = 'true', false)); details := array_append(details, coalesce((got || ' ' || got2)::text, 'null'));
    select string_agg(x.name, ', ') into got from public.search_medicines('zorblaine') x where x.id = mtab;
    select count(*) into n from public.search_medicines('manuvine') x where x.id = mph;
    select count(*) into q from public.search_medicines('a') x;
    names := array_append(names, 'search: typing error, active ingredient; one letter = nothing'::text); oks := array_append(oks, coalesce(got = 'ZORBALINE 500' and n = 1 and q = 0, false)); details := array_append(details, coalesce((coalesce(got, 'null') || ' ' || n || ' ' || q)::text, 'null'));
    select count(*) into n from public.search_medicines('%%') x;
    select r.name || ' ' || (r.released_on = current_date + 200) into got from public.medicines m join public.registry_releases r on r.id = m.last_release_id where m.id = mtab;
    names := array_append(names, 'citizen reads the edition of the price; % is not a wildcard'::text); oks := array_append(oks, coalesce(got = 'Test 020 Mars true' and n = 0, false)); details := array_append(details, coalesce((got || ' ' || n)::text, 'null'));
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_a, true);

    -- ------------------------------------------------------------------ import (018): the registry first
    perform public.add_medicine(ph, 'Zorbaline cp', null, '500 mg', null, 1);
    j := public.match_import_rows(ph, '[{"name":"ZORBALINE 500MG CP"},{"name":"quixotam 20mg gel b/14"},{"name":"QUIXOTAM 20 MG GELULE"},{"name":"MANUVEX SIROP 125MG/5ML 60ML"},{"name":"ZORBALINE 500MG CP B/100"}]');
    names := array_append(names, 'import: registry medicine chosen before a pharmacy one'::text); oks := array_append(oks, coalesce(j -> 0 ->> 'status' = 'confirmed' and (j -> 0 -> 'candidates' -> 0 ->> 'id')::uuid = mtab, false)); details := array_append(details, coalesce((j -> 0)::text, 'null'));
    names := array_append(names, 'import: the box decides (B/14)'::text); oks := array_append(oks, coalesce(j -> 1 ->> 'status' = 'confirmed' and j -> 1 -> 'candidates' -> 0 ->> 'form' = 'Gelu 20mg B/14', false)); details := array_append(details, coalesce((j -> 1)::text, 'null'));
    names := array_append(names, 'import: two boxes and none written: to decide'::text); oks := array_append(oks, coalesce(j -> 2 ->> 'status' = 'suggested' and jsonb_array_length(j -> 2 -> 'candidates') = 2, false)); details := array_append(details, coalesce((j -> 2)::text, 'null'));
    names := array_append(names, 'import: syrup with its volume'::text); oks := array_append(oks, coalesce(j -> 3 ->> 'status' = 'confirmed' and (j -> 3 -> 'candidates' -> 0 ->> 'id')::uuid = mph, false)); details := array_append(details, coalesce((j -> 3)::text, 'null'));

    -- ------------------------------------------------------------------ year 2: other numbers, other prices
    select id into msyr from public.medicines where name = 'DUPLAX';
    select id into mgone from public.medicines where name = 'GONEVAR';
    select id into mren from public.medicines where name = 'RENAMOL 10';
    perform public.set_stock(ph, mgone, 4);
    perform public.set_stock(ph, mren, 9);
    y2 := public.start_registry_release('Test 020 an 2', current_date + 300, 'an2.pdf', 7);
    perform public.upload_registry_lines(y2, '[
      {"n":1,"nom":"NEWCOMER","dci":"Newine","forme":"Cp 1mg B/10","source":"Monopole","prix_public_mru":"44"},
      {"n":2,"nom":"Zorbaline  500","dci":"ZORBINE","forme":"CP PELL 500MG B/16","source":"Hors monopole","prix_public_mru":"55"},
      {"n":3,"nom":"QUIXOTAM","dci":"Quixine","forme":"Gelu 20mg B/28","source":"Hors monopole","prix_public_mru":"150"},
      {"n":4,"nom":"DUPLAX","dci":"Duplaxine","forme":"Cp 1 mg  B / 10","source":"Hors monopole","prix_public_mru":"12"},
      {"n":5,"nom":"RENAMOL FORT 10","dci":"Renamine","forme":"Cp 10mg B/30","source":"Hors monopole","prix_public_mru":"61"},
      {"n":6,"nom":"CONFLIX","dci":"Conflixine","forme":"Cp 2mg B/10","source":"Hors monopole","prix_public_mru":"3500"},
      {"n":7,"nom":"MANUVEX","dci":"Manuvine (chlorhydrate)","forme":"Sirop 125mg/5ml FL/60ml","source":"Hors monopole","prix_public_mru":"90"}]');
    j := public.preview_registry_release(y2);
    names := array_append(names, 'year 2: 2 new, 2 prices changed, 2 unchanged, 1 to review'::text); oks := array_append(oks, coalesce((j ->> 'new')::int = 2 and (j ->> 'price_changed')::int = 2 and (j ->> 'unchanged')::int = 2 and (j ->> 'review')::int = 1 and (j ->> 'merged')::int = 0, false)); details := array_append(details, coalesce((j)::text, 'null'));
    j := public.registry_preview_items(y2, 'price_changed');
    names := array_append(names, 'recognised without the line number, with the old price'::text); oks := array_append(oks, coalesce((j -> 'items' -> 0 -> 'medicine' ->> 'id')::uuid = mtab and (j -> 'items' -> 0 ->> 'previous_price')::numeric = 50 and (j -> 'items' -> 0 ->> 'price')::numeric = 55, false)); details := array_append(details, coalesce((j)::text, 'null'));
    names := array_append(names, 'spaces typed differently ("B / 10"): still the same medicine'::text); oks := array_append(oks, coalesce((j -> 'items' -> 1 -> 'medicine' ->> 'id')::uuid = msyr, false)); details := array_append(details, coalesce((j -> 'items' -> 1)::text, 'null'));
    j := public.registry_preview_items(y2, 'review');
    names := array_append(names, 'price 100 times higher: to review before it is shown'::text); oks := array_append(oks, coalesce(j -> 'items' -> 0 ->> 'reason' = 'price_jump' and (j -> 'items' -> 0 ->> 'previous_price')::numeric = 35, false)); details := array_append(details, coalesce((j)::text, 'null'));
    j := public.registry_preview_items(y2, 'left', 'gonevar');
    j2 := public.registry_preview_items(y2, 'left', 'renamol');
    names := array_append(names, 'gone from the registry: listed; renamed: the new name is suggested'::text); oks := array_append(oks, coalesce((j ->> 'total')::int = 1 and j2 -> 'items' -> 0 -> 'suggestions' -> 0 ->> 'name' = 'RENAMOL FORT 10', false)); details := array_append(details, coalesce((j2)::text, 'null'));
    perform public.decide_registry_medicine(y2, mren, 5);
    j := public.apply_registry_release(y2);
    select registry_status || ' ' || official_price into got from public.medicines where id = mgone;
    select quantity into q from public.inventory where pharmacy_id = ph and medicine_id = mgone;
    names := array_append(names, 'gone: never deleted, marked out, last price and stock kept'::text); oks := array_append(oks, coalesce(got = 'out 20.00' and q = 4, false)); details := array_append(details, coalesce((got || ' stock ' || q)::text, 'null'));
    select name || ' ' || official_price into got from public.medicines where id = mren;
    select quantity into q from public.inventory where pharmacy_id = ph and medicine_id = mren;
    names := array_append(names, 'renamed: same id, new name and price, stock kept'::text); oks := array_append(oks, coalesce(got = 'RENAMOL FORT 10 61.00' and q = 9, false)); details := array_append(details, coalesce((got || ' stock ' || q)::text, 'null'));
    select registry_status || ' ' || official_price || ' ' || (last_release_id = y1) into got from public.medicines where name = 'CONFLIX';
    names := array_append(names, 'undecided line: the medicine keeps its old price and edition'::text); oks := array_append(oks, coalesce(got = 'in 35.00 true', false)); details := array_append(details, coalesce((got)::text, 'null'));
    perform set_config('role', 'postgres', true);
    select string_agg(p.public_price::text, ' → ' order by r.released_on) into got
    from private.medicine_prices p join public.registry_releases r on r.id = p.release_id where p.medicine_id = mtab;
    select count(*) into n from private.registry_lines where release_id in (y1, y2);
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'price history and every line of both editions kept'::text); oks := array_append(oks, coalesce(got = '50.00 → 55.00' and n = 19, false)); details := array_append(details, coalesce((got || ' / ' || n)::text, 'null'));
    y0 := public.start_registry_release('Test 020 ancien', current_date + 100, 'old.pdf', 1);
    perform public.upload_registry_lines(y0, '[{"n":1,"nom":"GONEVAR","dci":"Gonine","forme":"Cp 5mg B/30","source":"Hors monopole","prix_public_mru":"1"}]');
    j := public.preview_registry_release(y0);
    begin perform public.apply_registry_release(y0); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'an older edition cannot be applied over a newer one'::text); oks := array_append(oks, coalesce(got = 'registry_older' and (j ->> 'returned')::int + (j ->> 'review')::int = 1, false)); details := array_append(details, coalesce((got || ' ' || j)::text, 'null'));
    perform public.delete_registry_draft(y0);
    j := public.list_registry_releases();
    select string_agg(x ->> 'name', ', ') into got from jsonb_array_elements(j) x where x ->> 'name' like 'Test 020%';
    names := array_append(names, 'draft deleted; editions listed, newest first'::text); oks := array_append(oks, coalesce(got = 'Test 020 an 2, Test 020 Mars', false)); details := array_append(details, coalesce((got)::text, 'null'));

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

select * from pg_temp.test_020();
