-- Dawaï — test of 045_barcode_dictionary. Paste into the SQL Editor (after 045) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_045()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  adm uuid := gen_random_uuid();   -- supervisor
  o uuid := gen_random_uuid();     -- owner of A
  w uuid := gen_random_uuid();     -- worker of A
  k uuid := gen_random_uuid();     -- co-owner of A
  o2 uuid := gen_random_uuid();    -- owner of B
  o3 uuid := gen_random_uuid();    -- owner of C
  o4 uuid := gen_random_uuid();    -- owner of D (nothing linked there)
  v uuid := gen_random_uuid();     -- viewer account linked to A
  x uuid := gen_random_uuid();     -- pharmacist outside every pharmacy
  c uuid := gen_random_uuid();     -- citizen (anonymous session)
  as_adm text; as_o text; as_w text; as_k text; as_o2 text; as_o3 text; as_o4 text; as_v text; as_x text; as_c text;
  a uuid; b uuid; cc uuid; dd uuid;
  m1 uuid; m2 uuid; mhand uuid; mreg uuid; mhid uuid;
  j jsonb; j2 jsonb;
  n int; n2 int;
  got text;
begin
  begin
    update private.subscription_settings set trial_days = 90;
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (adm, 't045b.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Admin 045"}'),
      (o, 't045b.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 045"}'),
      (w, 't045b.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 045"}'),
      (k, 't045b.co@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Co 045"}'),
      (o2, 't045b.owner2@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner2 045"}'),
      (o3, 't045b.owner3@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner3 045"}'),
      (o4, 't045b.owner4@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner4 045"}'),
      (v, 't045b.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 045","account_kind":"viewer"}'),
      (x, 't045b.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 045"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    insert into private.admins (user_id) values (adm);
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 045 A', 'ksar', o) returning id into a;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 045 B', 'arafat', o2) returning id into b;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 045 C', 'riyad', o3) returning id into cc;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 045 D', 'sebkha', o4) returning id into dd;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, w, 'worker', 'active'), (a, k, 'co_owner', 'active'),
      (b, o2, 'owner', 'active'), (cc, o3, 'owner', 'active'), (dd, o4, 'owner', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'admin');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days' where pharmacy_id in (a, b, cc, dd);
    insert into public.medicines (name, form, dci) values ('Test045 Paracetamol 500', 'cp B/16', 'paracetamol') returning id into m1;
    insert into public.medicines (name, form, dci) values ('Test045 Ibuprofene 400', 'cp B/30', 'ibuprofene') returning id into m2;
    insert into public.medicines (name, form, verified, proposed_by) values ('Test045 Maison', 'sirop', false, a) returning id into mhand;
    insert into public.medicines (name, form) values ('Test045 Registre', 'sirop') returning id into mreg;
    insert into public.medicines (name, form, verified, proposed_by, hidden_at) values ('Test045 Cachee', 'cp', false, b, now()) returning id into mhid;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (cc, m1, 5, 10);
    as_adm := json_build_object('sub', adm, 'role', 'authenticated', 'is_anonymous', false, 'aal', 'aal1')::text;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_k := json_build_object('sub', k, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_o2 := json_build_object('sub', o2, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_o3 := json_build_object('sub', o3, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_o4 := json_build_object('sub', o4, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text;


    -- ------------------------------------------------------------------ A. normalization (the one rule)
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'normalize: spaces and case are ignored, a plain EAN-13 is kept'::text);
    oks := array_append(oks, private.normalize_barcode(' 340 0930 012345 ') = '3400930012345' and private.normalize_barcode('abc-123') = 'ABC-123'); details := array_append(details, private.normalize_barcode(' 340 0930 012345 '));
    names := array_append(names, 'normalize: GS1 DataMatrix (01 GTIN-14 + expiry + batch) gives the CIP13, with or without separators and brackets'::text);
    oks := array_append(oks, private.normalize_barcode('0103400930012345' || '17261231' || '10LOT1') = '3400930012345' and private.normalize_barcode('0103400930012345' || '17261231' || '10LOT1' || chr(29) || '21SER9') = '3400930012345' and private.normalize_barcode('(01)03400930012345(17)261231(10)LOT1') = '3400930012345' and private.normalize_barcode(']d2' || '0103400930012345' || '17261231') = '3400930012345'); details := array_append(details, private.normalize_barcode('0103400930012345' || '17261231' || '10LOT1'));
    names := array_append(names, 'normalize: GTIN-14 with a leading 0 -> EAN-13, UPC-A -> EAN-13, a real GTIN-14 (indicator 1) is kept'::text);
    oks := array_append(oks, private.normalize_barcode('03400930012345') = '3400930012345' and private.normalize_barcode('036000291452') = '0036000291452' and private.normalize_barcode('13400930012345') = '13400930012345'); details := array_append(details, 'zeros');
    names := array_append(names, 'normalize: too short or illegal characters -> null'::text);
    oks := array_append(oks, private.normalize_barcode('ab') is null and private.normalize_barcode('12') is null and private.normalize_barcode('12*45') is null and private.normalize_barcode(null) is null); details := array_append(details, 'invalid');

    -- ------------------------------------------------------------------ B. the life of a code: suggested -> confirmed -> disputed -> official -> deleted
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.set_barcode_link(a, '3400930012345', m1);
    names := array_append(names, 'pharmacy A links a code: suggested, 1 pharmacy'::text);
    oks := array_append(oks, j ->> 'status' = 'suggested' and (j ->> 'pharmacies')::int = 1); details := array_append(details, j::text);
    j := public.resolve_barcode(a, ' 340 0930 012345 ');
    names := array_append(names, 'A scans it again: its own link opens (state mine, the medicine)'::text);
    oks := array_append(oks, j ->> 'state' = 'mine' and j #>> '{medicine,id}' = m1::text); details := array_append(details, j::text);
    perform set_config('request.jwt.claims', as_o2, true);
    j := public.resolve_barcode(b, '03400930012345');
    names := array_append(names, 'B scans the same box (GTIN-14 form): a proposal from another pharmacy is shown to be confirmed, not used'::text);
    oks := array_append(oks, j ->> 'state' = 'suggested' and j #>> '{medicine,id}' = m1::text and (j ->> 'pharmacies')::int = 1); details := array_append(details, j::text);
    perform set_config('request.jwt.claims', as_o3, true);
    begin perform public.sell_medicine(cc, '3400930012345', 1); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'C cannot SELL on a lone suggestion (barcode_unknown)'::text);
    oks := array_append(oks, got = 'barcode_unknown'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_c, true);
    j := public.find_medicine_by_barcode('3400930012345');
    names := array_append(names, 'citizen: a lone suggestion is not shown'::text);
    oks := array_append(oks, j is null); details := array_append(details, coalesce(j::text, 'null'));
    perform set_config('request.jwt.claims', as_w, true);
    j := public.set_barcode_link(a, '3400930012345', m1);
    names := array_append(names, 'a second person of the SAME pharmacy does not confirm (still 1 pharmacy)'::text);
    oks := array_append(oks, j ->> 'status' = 'suggested' and (j ->> 'pharmacies')::int = 1); details := array_append(details, j::text);
    perform set_config('request.jwt.claims', as_o2, true);
    j := public.set_barcode_link(b, '3400930012345', m1);
    names := array_append(names, 'B says « yes, this is it »: confirmed by 2 pharmacies'::text);
    oks := array_append(oks, j ->> 'status' = 'confirmed' and (j ->> 'pharmacies')::int = 2); details := array_append(details, j::text);
    perform set_config('request.jwt.claims', as_o4, true);
    j := public.resolve_barcode(dd, '3400930012345');
    names := array_append(names, 'D (never linked): confirmed code opens at once'::text);
    oks := array_append(oks, j ->> 'state' = 'confirmed' and j #>> '{medicine,id}' = m1::text and (j ->> 'pharmacies')::int = 2); details := array_append(details, j::text);
    perform set_config('request.jwt.claims', as_o3, true);
    j := public.find_medicine_by_barcode('3400930012345');
    perform set_config('request.jwt.claims', as_c, true);
    j2 := public.find_medicine_by_barcode('0103400930012345' || '17261231' || '10LOT1');
    names := array_append(names, 'citizen (anonymous session): a confirmed code finds the medicine, also from a DataMatrix text'::text);
    oks := array_append(oks, j2 ->> 'id' = m1::text and j2 ->> 'name' = 'Test045 Paracetamol 500'); details := array_append(details, coalesce(j2::text, 'null'));
    perform set_config('request.jwt.claims', as_o3, true);
    begin perform public.sell_medicine(cc, '3400930012345', 1); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'C sells by the confirmed code (never linked it): sale accepted'::text);
    oks := array_append(oks, got = 'ok' and (select quantity from public.inventory where pharmacy_id = cc and medicine_id = m1) = 4); details := array_append(details, got);
    j := public.find_pharmacy_medicine(cc, '3400930012345');
    names := array_append(names, 'C: find_pharmacy_medicine finds it through the dictionary'::text);
    oks := array_append(oks, j ->> 'id' = m1::text); details := array_append(details, coalesce(j::text, 'null'));
    j := public.set_barcode_link(cc, '3400930012345', m2);
    names := array_append(names, 'C says « no, another medicine »: the code becomes disputed'::text);
    oks := array_append(oks, j ->> 'status' = 'disputed'); details := array_append(details, j::text);
    j := public.resolve_barcode(cc, '3400930012345');
    perform set_config('request.jwt.claims', as_o, true);
    j2 := public.resolve_barcode(a, '3400930012345');
    names := array_append(names, 'disputed: each pharmacy that pinned a medicine keeps its own (C: ibuprofen, A: paracetamol)'::text);
    oks := array_append(oks, j ->> 'state' = 'mine' and j #>> '{medicine,id}' = m2::text and j2 ->> 'state' = 'mine' and j2 #>> '{medicine,id}' = m1::text); details := array_append(details, j::text);
    perform set_config('request.jwt.claims', as_o4, true);
    j := public.resolve_barcode(dd, '3400930012345');
    names := array_append(names, 'disputed: a pharmacy with no pin gets the candidates (2 medicines, counts 2 and 1)'::text);
    oks := array_append(oks, j ->> 'state' = 'disputed' and jsonb_array_length(j -> 'candidates') = 2 and (j #>> '{candidates,0,pharmacies}')::int = 2 and (j #>> '{candidates,1,pharmacies}')::int = 1); details := array_append(details, j::text);
    perform set_config('request.jwt.claims', as_c, true);
    j := public.find_medicine_by_barcode('3400930012345');
    names := array_append(names, 'citizen: a disputed code is not shown'::text);
    oks := array_append(oks, j is null); details := array_append(details, coalesce(j::text, 'null'));
    perform set_config('request.jwt.claims', as_o3, true);
    begin perform public.sell_medicine(cc, '3400930012345', 1); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a disputed code is used only by the pharmacy that pinned it (C sells its own pin, ibuprofen is not in its stock)'::text);
    oks := array_append(oks, got = 'not_in_stock_list'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_adm, true);
    select count(*), max(total_count) into n, n2 from public.admin_barcodes('disputed');
    j := public.admin_barcode_detail('3400930012345');
    names := array_append(names, 'supervisor: the disputed code is listed (list + detail with 3 votes)'::text);
    oks := array_append(oks, n >= 1 and jsonb_array_length(j -> 'votes') = 3 and j ->> 'status' = 'disputed'); details := array_append(details, n::text || ' / ' || (j -> 'votes')::text);
    j2 := public.admin_barcode_counts();
    names := array_append(names, 'supervisor: counts per status'::text);
    oks := array_append(oks, (j2 ->> 'disputed')::int >= 1); details := array_append(details, j2::text);
    begin perform public.admin_set_barcode('3400930012345', m1, 'verified on the box'); got := 'ok'; exception when others then got := sqlerrm; end;
    j := public.admin_barcode_detail('3400930012345');
    names := array_append(names, 'supervisor decides: official (source admin), journal written'::text);
    oks := array_append(oks, got = 'ok' and j ->> 'status' = 'official' and j ->> 'source' = 'admin' and (j ->> 'decided_at') is not null); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o3, true);
    begin perform public.set_barcode_link(cc, '3400930012345', m2); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'nobody overrides an official code (barcode_official)'::text);
    oks := array_append(oks, got = 'barcode_official'); details := array_append(details, got);
    begin perform public.set_barcode_link(cc, '3400930012345', m1); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the same medicine on an official code is accepted'::text);
    oks := array_append(oks, got = 'ok'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o4, true);
    j := public.resolve_barcode(dd, '3400930012345');
    names := array_append(names, 'official: opens at once for everybody'::text);
    oks := array_append(oks, j ->> 'state' = 'official'); details := array_append(details, j::text);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.admin_set_barcode('3400930012345', m2, 'x'); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.admin_delete_barcode('3400930012345'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.admin_barcodes(); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'an owner is not a supervisor (not_admin x3)'::text);
    oks := array_append(oks, got = 'not_admin / not_admin / not_admin'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_adm, true);
    begin perform public.admin_delete_barcode('3400930012345', 'wrong box'); got := 'ok'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_o4, true);
    j := public.resolve_barcode(dd, '3400930012345');
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'supervisor deletes the code: unknown again, votes gone, journal kept'::text);
    oks := array_append(oks, got = 'ok' and j ->> 'state' = 'unknown' and not exists (select 1 from private.barcode_votes where code = '3400930012345') and exists (select 1 from private.barcode_log where code = '3400930012345' and action = 'admin_delete') and exists (select 1 from private.barcode_log where code = '3400930012345' and action = 'status')); details := array_append(details, got);
    perform set_config('role', 'authenticated', true);

    -- ------------------------------------------------------------------ C. who may write
    perform set_config('request.jwt.claims', as_k, true);
    j := public.set_barcode_link(a, '6111000000017', m1);
    names := array_append(names, 'co-owner links a code'::text);
    oks := array_append(oks, j ->> 'status' = 'suggested'); details := array_append(details, j::text);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.set_barcode_link(a, '6111000000024', m2); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker links a code'::text);
    oks := array_append(oks, got = 'ok'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.set_barcode_link(a, '6111000000031', m1); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.resolve_barcode(a, '6111000000017'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'viewer account: cannot write or scan for the pharmacy (viewer_read_only)'::text);
    oks := array_append(oks, got = 'viewer_read_only / viewer_read_only'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.set_barcode_link(a, '6111000000031', m1); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.resolve_barcode(a, '6111000000017'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'a pharmacist who is not in the pharmacy: refused (not_member)'::text);
    oks := array_append(oks, got = 'not_member / not_member'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_c, true);
    begin perform public.set_barcode_link(a, '6111000000031', m1); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.resolve_barcode(a, '6111000000017'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.admin_barcode_counts(); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'citizen (anonymous): cannot write, scan for a pharmacy or read the supervisor lists'::text);
    oks := array_append(oks, got like 'anonymous_not_allowed%' or got = 'anonymous_not_allowed / anonymous_not_allowed / anonymous_not_allowed'); details := array_append(details, got);
    begin select count(*) from private.barcode_codes; got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'citizen: the dictionary tables are closed to clients (permission denied)'::text);
    oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.set_barcode_link(a, 'ab', m1); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.set_barcode_link(a, '6111000000048', gen_random_uuid()); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.set_barcode_link(a, '6111000000048', mhid); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'invalid code, unknown medicine, a medicine hidden by a supervisor: refused'::text);
    oks := array_append(oks, got = 'invalid_barcode / medicine_not_found / medicine_not_found'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    insert into private.barcode_log (code, action, pharmacy_id) select '999999' || g, 'link', a from generate_series(1, 300) g;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.set_barcode_link(a, '6111000000055', m1); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'limit: 300 links a day per pharmacy (daily_limit_reached)'::text);
    oks := array_append(oks, got = 'daily_limit_reached'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    delete from private.barcode_log where code like '999999%';
    perform set_config('role', 'authenticated', true);

    -- ------------------------------------------------------------------ D. legacy paths keep working
    perform set_config('role', 'postgres', true);
    insert into public.pharmacy_barcodes (pharmacy_id, barcode, medicine_id) values (a, 'LEGACY-1', m1);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.resolve_barcode(a, 'legacy-1');
    names := array_append(names, 'a code linked by the old way (pharmacy_barcodes) becomes a vote of that pharmacy'::text);
    oks := array_append(oks, j ->> 'state' = 'mine' and j #>> '{medicine,id}' = m1::text); details := array_append(details, j::text);
    perform set_config('role', 'postgres', true);
    insert into public.pharmacy_barcodes (pharmacy_id, barcode, medicine_id) values (b, 'LEGACY-1', m1);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o4, true);
    j := public.resolve_barcode(dd, 'LEGACY-1');
    names := array_append(names, 'two pharmacies with the same legacy link: the dictionary confirms it'::text);
    oks := array_append(oks, j ->> 'state' = 'confirmed'); details := array_append(details, j::text);
    perform set_config('role', 'postgres', true);
    update public.medicines set barcode = '3400930099991' where id = m2;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o3, true);
    j := public.find_pharmacy_medicine(cc, '3400930099991');
    names := array_append(names, 'a code only in medicines.barcode (set after 045) still works through the legacy lookup'::text);
    oks := array_append(oks, j ->> 'id' = m2::text); details := array_append(details, coalesce(j::text, 'null'));
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'a reviewed medicine that gets a shared barcode becomes an official code (trigger)'::text);
    oks := array_append(oks, (select status || source from private.barcode_codes where code = '3400930099991') = 'officialregistry'); details := array_append(details, 'trigger'::text);
    update public.medicines set barcode = null where id = m2;
    names := array_append(names, 'removing that shared barcode removes the dictionary row'::text);
    oks := array_append(oks, not exists (select 1 from private.barcode_codes where code = '3400930099991')); details := array_append(details, 'trigger'::text);
    delete from public.pharmacy_barcodes where pharmacy_id = a and barcode = 'LEGACY-1';
    names := array_append(names, 'undoing an old-style link (delete in pharmacy_barcodes) removes the pharmacy vote'::text);
    oks := array_append(oks, not exists (select 1 from private.barcode_votes where code = 'LEGACY-1' and pharmacy_id = a)
                             and (select status from private.barcode_codes where code = 'LEGACY-1') = 'suggested'); details := array_append(details, 'trigger'::text);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o2, true);
    j := public.match_import_rows(b, '[{"name":"zzz","barcode":"LEGACY-1"}]');
    names := array_append(names, 'import: a code known by the dictionary matches its medicine'::text);
    oks := array_append(oks, j::text like '%' || m1::text || '%'); details := array_append(details, left(j::text, 200));

    -- ------------------------------------------------------------------ E. merge of two medicines: the dictionary follows
    perform set_config('request.jwt.claims', as_o, true);
    perform public.set_barcode_link(a, '6111000000062', mhand);
    perform set_config('request.jwt.claims', as_o2, true);
    j := public.set_barcode_link(b, '6111000000062', mreg);
    perform set_config('request.jwt.claims', as_adm, true);
    begin perform public.merge_medicine(mhand, mreg); got := 'ok'; exception when others then got := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'before the merge the code was disputed; after it, both pharmacies name the same medicine: confirmed'::text);
    oks := array_append(oks, j ->> 'status' = 'disputed' and got = 'ok' and (select status from private.barcode_codes where code = '6111000000062') = 'confirmed' and (select medicine_id from private.barcode_codes where code = '6111000000062') = mreg); details := array_append(details, got || ' / ' || coalesce((select status from private.barcode_codes where code = '6111000000062'), 'gone'));

    -- ------------------------------------------------------------------ F. closed doors
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'the new functions are closed to anon; only the citizen lookup is open to anon'::text);
    oks := array_append(oks, not has_function_privilege('anon', 'public.resolve_barcode(uuid,text)', 'execute') and not has_function_privilege('anon', 'public.set_barcode_link(uuid,text,uuid)', 'execute') and not has_function_privilege('anon', 'public.admin_set_barcode(text,uuid,text)', 'execute') and has_function_privilege('anon', 'public.find_medicine_by_barcode(text)', 'execute') and has_function_privilege('authenticated', 'public.resolve_barcode(uuid,text)', 'execute') and not has_table_privilege('authenticated', 'private.barcode_votes', 'select') and not has_table_privilege('anon', 'private.barcode_codes', 'select')); details := array_append(details, 'privileges');
    names := array_append(names, 'RLS is on for the three tables'::text);
    oks := array_append(oks, (select count(*) from pg_class where oid in ('private.barcode_codes'::regclass, 'private.barcode_votes'::regclass, 'private.barcode_log'::regclass) and relrowsecurity) = 3); details := array_append(details, 'rls');

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
      oks := array_append(oks, false);
      details := array_append(details, format('SQLSTATE %s: %s (after: %s)', sqlstate, sqlerrm,
        coalesce(names[array_length(names, 1)], 'setup')));
    end if;
  end;

  return query
    select t.t_name, case when t.t_ok then 'نجح' else 'فشل' end, t.t_detail
    from unnest(names, oks, details) with ordinality as t(t_name, t_ok, t_detail, t_i)
    order by t.t_i;
end;
$fn$;

select * from pg_temp.test_045();
