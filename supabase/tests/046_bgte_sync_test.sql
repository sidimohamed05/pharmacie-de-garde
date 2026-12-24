-- Dawaï — test of 046_bgte_sync. Paste into the SQL Editor (after 046) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_046()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  adm uuid := gen_random_uuid();   -- supervisor
  o uuid := gen_random_uuid();     -- owner of A
  k uuid := gen_random_uuid();     -- co-owner of A
  w uuid := gen_random_uuid();     -- worker of A
  v uuid := gen_random_uuid();     -- viewer account linked to A
  x uuid := gen_random_uuid();     -- pharmacist outside every pharmacy
  c uuid := gen_random_uuid();     -- citizen (anonymous session)
  o2 uuid := gen_random_uuid();    -- owner of B (locked subscription)
  o3 uuid := gen_random_uuid();    -- owner of C (mass-zero guard)
  as_adm text; as_o text; as_k text; as_w text; as_v text; as_x text; as_c text; as_o2 text; as_o3 text;
  a uuid; b uuid; cc uuid;
  m1 uuid; m2 uuid; m3 uuid; m4 uuid; mh uuid; mbulk uuid;
  s1 uuid; s2 uuid; s3 uuid; s4 uuid; s5 uuid;
  j jsonb; j2 jsonb;
  n int; n2 int;
  got text;
  p1 numeric; p2 numeric; p3 numeric;
  r jsonb;
begin
  begin
    update private.subscription_settings set trial_days = 90;
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (adm, 't046.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Admin 046"}'),
      (o, 't046.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 046"}'),
      (k, 't046.co@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Co 046"}'),
      (w, 't046.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 046"}'),
      (v, 't046.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 046","account_kind":"viewer"}'),
      (x, 't046.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 046"}'),
      (o2, 't046.owner2@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner2 046"}'),
      (o3, 't046.owner3@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner3 046"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    insert into private.admins (user_id) values (adm);
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 046 A', 'ksar', o) returning id into a;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 046 B', 'arafat', o2) returning id into b;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 046 C', 'riyad', o3) returning id into cc;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, k, 'co_owner', 'active'), (a, w, 'worker', 'active'), (b, o2, 'owner', 'active'), (cc, o3, 'owner', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'admin');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days' where pharmacy_id in (a, cc);
    update private.subscriptions set plan = 'paid', ends_at = now() - interval '60 days' where pharmacy_id = b;
    insert into public.medicines (name, form, dci) values ('Test046 Alphamol 500', 'Cp 500mg B/16', 'paracetamol') returning id into m1;
    insert into public.medicines (name, form, dci) values ('Test046 Betadol 400', 'Cp 400mg B/30', 'ibuprofene') returning id into m2;
    insert into public.medicines (name, form, dci) values ('Test046 Gammacil', 'Sp 125mg/5ml Fl/100ml', 'amoxicilline') returning id into m3;
    insert into public.medicines (name, form, dci) values ('Test046 Deltavit', 'Cp B/30', 'vitamine') returning id into m4;
    insert into public.medicines (name, form, verified, proposed_by, hidden_at) values ('Test046 Cachee', 'cp', false, b, now()) returning id into mh;
    as_adm := json_build_object('sub', adm, 'role', 'authenticated', 'is_anonymous', false, 'aal', 'aal1')::text;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_k := json_build_object('sub', k, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text;
    as_o2 := json_build_object('sub', o2, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_o3 := json_build_object('sub', o3, 'role', 'authenticated', 'is_anonymous', false)::text;

    -- ------------------------------------------------------------------ A. the margin rule (1999 / 2000 / 2001)
    perform set_config('role', 'postgres', true);
    p1 := private.suggest_sale_price(a, 1999);
    p2 := private.suggest_sale_price(a, 2000);
    p3 := private.suggest_sale_price(a, 2001);
    names := array_append(names, 'rule: 1999 -> x1.25 rounded up to 5 (2498.75 -> 2500)'::text);
    oks := array_append(oks, p1 = 2500); details := array_append(details, coalesce(p1::text, 'null'));
    names := array_append(names, 'rule: 2000 -> x1.15 (2300, exactly on the threshold)'::text);
    oks := array_append(oks, p2 = 2300); details := array_append(details, coalesce(p2::text, 'null'));
    names := array_append(names, 'rule: 2001 -> x1.15 rounded up to 5 (2301.15 -> 2305)'::text);
    oks := array_append(oks, p3 = 2305); details := array_append(details, coalesce(p3::text, 'null'));
    names := array_append(names, 'rule: small prices and rounding up (100 -> 125, 101 -> 130, 1000 -> 1250); no price -> null'::text);
    oks := array_append(oks, private.suggest_sale_price(a, 100) = 125 and private.suggest_sale_price(a, 101) = 130 and private.suggest_sale_price(a, 1000) = 1250
                        and private.suggest_sale_price(a, 0) is null and private.suggest_sale_price(a, null) is null and private.suggest_sale_price(a, -5) is null);
    details := array_append(details, concat_ws(' / ', private.suggest_sale_price(a, 100), private.suggest_sale_price(a, 101), private.suggest_sale_price(a, 1000)));

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.set_pharmacy_pricing(a, 30, null);
    names := array_append(names, 'owner sets the pharmacy''s own low rate (30), the high rate stays global'::text);
    oks := array_append(oks, (j ->> 'low_rate')::numeric = 30 and (j ->> 'high_rate')::numeric = 15 and (j ->> 'custom')::boolean); details := array_append(details, j::text);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'the pharmacy''s rate is used (1000 -> 1300) and other pharmacies keep the global one (1000 -> 1250)'::text);
    oks := array_append(oks, private.suggest_sale_price(a, 1000) = 1300 and private.suggest_sale_price(cc, 1000) = 1250); details := array_append(details, 'rates');
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.set_pharmacy_pricing(a, 10, 10); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a worker cannot change the rates'::text);
    oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);
    j := public.get_pricing_rules(a);
    names := array_append(names, 'a worker reads the rules (to fill the price form)'::text);
    oks := array_append(oks, (j ->> 'low_rate')::numeric = 30 and (j ->> 'threshold')::numeric = 2000 and (j ->> 'rounding')::numeric = 5); details := array_append(details, j::text);
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.get_pricing_rules(a); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a stranger does not read another pharmacy''s rules'::text);
    oks := array_append(oks, got = 'not_member'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.set_pharmacy_pricing(a, 600, null); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a rate above 500 % is refused'::text);
    oks := array_append(oks, got = 'invalid_rate'); details := array_append(details, got);
    j := public.set_pharmacy_pricing(a, null, null);
    names := array_append(names, 'null / null brings the pharmacy back to the global rates'::text);
    oks := array_append(oks, (j ->> 'low_rate')::numeric = 25 and not (j ->> 'custom')::boolean); details := array_append(details, j::text);
    begin perform public.admin_set_pricing(3000, 20, 10, 10); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'an owner cannot change the global rule'::text);
    oks := array_append(oks, got = 'not_admin'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_adm, true);
    j := public.admin_set_pricing(3000, 20, 10, 10);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'the supervisor changes the global rule (3000 / 20 % / 10 % / step 10) and it is journaled'::text);
    oks := array_append(oks, private.suggest_sale_price(cc, 2999) = 3600 and private.suggest_sale_price(cc, 3000) = 3300
                        and exists (select 1 from private.admin_log where action = 'pricing_defaults')); details := array_append(details, j::text);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_adm, true);
    j := public.admin_set_pricing(2000, 25, 15, 5);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'the global rule is restored (2000 / 25 / 15 / 5)'::text);
    oks := array_append(oks, private.suggest_sale_price(cc, 1999) = 2500); details := array_append(details, 'restored');

    -- ------------------------------------------------------------------ B. who may upload
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.bgte_start_sync(a, 'f.xlsx', true, true); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a worker cannot upload'::text);
    oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.bgte_start_sync(a, 'f.xlsx', true, true); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a viewer cannot upload'::text);
    oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.bgte_start_sync(a, 'f.xlsx', true, true); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a pharmacist of another pharmacy cannot upload'::text);
    oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_c, true);
    begin perform public.bgte_start_sync(a, 'f.xlsx', true, true); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a citizen (anonymous session) cannot upload'::text);
    oks := array_append(oks, got <> 'ok'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o2, true);
    begin perform public.bgte_start_sync(b, 'f.xlsx', true, true); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the subscription lock applies to the owner'::text);
    oks := array_append(oks, got = 'subscription_inactive'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_adm, true);
    begin perform public.bgte_start_sync(b, 'f.xlsx', true, true); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'and to the supervisor acting on behalf'::text);
    oks := array_append(oks, got = 'subscription_inactive'); details := array_append(details, got);

    -- ------------------------------------------------------------------ C. matching
    perform set_config('role', 'postgres', true);
    insert into private.barcode_codes (code, medicine_id, status, source) values ('6111000046014', m2, 'official', 'registry');
    insert into private.barcode_codes (code, medicine_id, status, source) values ('3400900460141', m4, 'confirmed', 'bdpm');
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.bgte_match(a, jsonb_build_array(
      jsonb_build_object('i', 1, 'key', 'k-bar', 'barcode', '6111000046014', 'cip13', '[]'::jsonb, 'name', 'qqqq zzzz'),
      jsonb_build_object('i', 2, 'key', 'k-cip', 'barcode', null, 'cip13', jsonb_build_array('3400900460141'), 'name', 'qqqq zzzz'),
      jsonb_build_object('i', 3, 'key', 'k-name', 'barcode', null, 'cip13', '[]'::jsonb, 'name', 'TEST046 ALPHAMOL 500MG CP B/16'),
      jsonb_build_object('i', 4, 'key', 'k-none', 'barcode', null, 'cip13', '[]'::jsonb, 'name', 'qqqq zzzz wwww')));
    names := array_append(names, 'match: the barcode dictionary finds the medicine'::text);
    oks := array_append(oks, j -> 0 ->> 'status' = 'barcode' and (j -> 0 ->> 'medicine_id')::uuid = m2); details := array_append(details, (j -> 0)::text);
    names := array_append(names, 'match: a CIP13 derived from a CIP7 finds the medicine through the dictionary'::text);
    oks := array_append(oks, j -> 1 ->> 'status' = 'cip' and (j -> 1 ->> 'medicine_id')::uuid = m4); details := array_append(details, (j -> 1)::text);
    names := array_append(names, 'match: the name finds it (auto or suggested, never silently wrong)'::text);
    oks := array_append(oks, (j -> 2 ->> 'status') in ('name', 'suggested') and (j -> 2 -> 'candidates' -> 0 ->> 'id')::uuid = m1); details := array_append(details, (j -> 2)::text);
    j2 := public.bgte_match(a, jsonb_build_array(
      jsonb_build_object('i', 7, 'key', 'k-lo', 'barcode', '6111000046014', 'cip13', '[]'::jsonb, 'name', 'TEST046 ALPHAMOL 500MG CP B/16', 'link_only', true)));
    names := array_append(names, 'match: link_only looks only at saved links (no dictionary, no name) and keeps its own row number'::text);
    oks := array_append(oks, j2 -> 0 ->> 'status' = 'none' and (j2 -> 0 ->> 'i')::int = 7); details := array_append(details, (j2 -> 0)::text);
    names := array_append(names, 'match: nothing found -> none'::text);
    oks := array_append(oks, j -> 3 ->> 'status' = 'none'); details := array_append(details, (j -> 3)::text);

    -- ------------------------------------------------------------------ D. first upload: preview writes nothing, apply imports
    j := public.bgte_start_sync(a, 'export.xlsx', true, true);
    s1 := (j ->> 'sync_id')::uuid;
    j2 := public.bgte_sync_chunk(s1, jsonb_build_array(
      jsonb_build_object('key', 'k1', 'medicine_id', m1, 'stock', 10, 'pump', 1000, 'price', 1300, 'label', 'ALPHAMOL'),
      jsonb_build_object('key', 'k2', 'medicine_id', m2, 'stock', 0, 'pump', 500, 'price', 700),
      jsonb_build_object('key', 'k3', 'medicine_id', m3, 'stock', 4, 'pump', 2000, 'price', null),
      jsonb_build_object('key', 'k4', 'ignore', true, 'label', 'JUNK')));
    j := public.bgte_finish_sync(s1);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'preview: 2 new, 1 skipped (Stock 0 and not stocked), 1 ignored, prices above the rule counted (2), 1 price taken from the rule'::text);
    oks := array_append(oks, (j2 ->> 'created')::int = 2 and (j2 ->> 'skipped')::int = 1 and (j2 ->> 'ignored')::int = 1 and (j2 ->> 'off_rule')::int = 2 and (j2 ->> 'above_rule')::int = 2 and (j2 ->> 'rule_priced')::int = 1); details := array_append(details, j2::text);
    names := array_append(names, 'preview writes nothing (no stock, no link, no sync left)'::text);
    oks := array_append(oks, (select count(*) from public.inventory where pharmacy_id = a) = 0 and (select count(*) from private.bgte_links where pharmacy_id = a) = 0
                        and (select count(*) from private.bgte_syncs where pharmacy_id = a) = 0 and (j ->> 'missing')::int = 0); details := array_append(details, j::text);

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.bgte_start_sync(a, 'export.xlsx', true, false);
    s2 := (j ->> 'sync_id')::uuid;
    names := array_append(names, 'first upload is flagged first_sync'::text);
    oks := array_append(oks, (j ->> 'first_sync')::boolean); details := array_append(details, j::text);
    j2 := public.bgte_sync_chunk(s2, jsonb_build_array(
      jsonb_build_object('key', 'k1', 'medicine_id', m1, 'stock', 10, 'pump', 1000, 'price', 1300, 'label', 'ALPHAMOL'),
      jsonb_build_object('key', 'k2', 'medicine_id', m2, 'stock', 0, 'pump', 500, 'price', 700),
      jsonb_build_object('key', 'k3', 'medicine_id', m3, 'stock', 4, 'pump', 2000, 'price', null),
      jsonb_build_object('key', 'k4', 'ignore', true, 'label', 'JUNK')));
    j := public.bgte_finish_sync(s2);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'apply: quantity = file value, sale price from the file (1300), purchase price kept'::text);
    oks := array_append(oks, (select quantity from public.inventory where pharmacy_id = a and medicine_id = m1) = 10
                        and (select sale_price from public.inventory where pharmacy_id = a and medicine_id = m1) = 1300
                        and (select unit_cost from private.inventory_costs where pharmacy_id = a and medicine_id = m1) = 1000); details := array_append(details, 'm1');
    names := array_append(names, 'apply: an item without a sale price takes the rule''s (2000 -> 2300)'::text);
    oks := array_append(oks, (select sale_price from public.inventory where pharmacy_id = a and medicine_id = m3) = 2300 and (select quantity from public.inventory where pharmacy_id = a and medicine_id = m3) = 4); details := array_append(details, 'm3');
    names := array_append(names, 'apply: Stock 0 not stocked = not created; the link is kept; the ignored item is remembered'::text);
    oks := array_append(oks, not exists (select 1 from public.inventory where pharmacy_id = a and medicine_id = m2)
                        and (select count(*) from private.bgte_links where pharmacy_id = a and medicine_id is not null) = 3
                        and (select count(*) from private.bgte_links where pharmacy_id = a and medicine_id is null) = 1); details := array_append(details, 'links');
    names := array_append(names, 'apply: the sync log has who / counts, and the adjustment lines carry before / after'::text);
    oks := array_append(oks, (select created_n = 2 and skipped_n = 1 and ignored_n = 1 and status = 'done' and user_id = o and not on_behalf from private.bgte_syncs where id = s2)
                        and (select count(*) from private.bgte_sync_items where sync_id = s2 and kind = 'new') = 2); details := array_append(details, 'log');
    names := array_append(names, 'availability for citizens follows (m1 = available)'::text);
    oks := array_append(oks, (select level from public.availability where pharmacy_id = a and medicine_id = m1) = 'available'); details := array_append(details, 'availability');
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.bgte_match(a, jsonb_build_array(
      jsonb_build_object('i', 1, 'key', 'k1', 'barcode', null, 'cip13', '[]'::jsonb, 'name', 'whatever'),
      jsonb_build_object('i', 2, 'key', 'k4', 'barcode', null, 'cip13', '[]'::jsonb, 'name', 'whatever')));
    names := array_append(names, 'second matching: the saved link and the ignored item are not asked again'::text);
    oks := array_append(oks, j -> 0 ->> 'status' = 'linked' and (j -> 0 ->> 'medicine_id')::uuid = m1 and j -> 1 ->> 'status' = 'ignored'); details := array_append(details, j::text);

    -- ------------------------------------------------------------------ E. second upload: update, no duplicate; the one that disappears goes to 0
    perform set_config('role', 'postgres', true);
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, m4, 9, 50);   -- added by hand, never in BGTE
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_k, true);
    j := public.bgte_start_sync(a, 'export2.xlsx', true, true);
    s3 := (j ->> 'sync_id')::uuid;
    j2 := public.bgte_sync_chunk(s3, jsonb_build_array(
      jsonb_build_object('key', 'k1', 'medicine_id', m1, 'stock', 7, 'pump', 1000, 'price', 1300),
      jsonb_build_object('key', 'k2', 'medicine_id', m2, 'stock', 5, 'pump', 500, 'price', 700)));
    j := public.bgte_finish_sync(s3);
    names := array_append(names, 'co-owner uploads; preview of the 2nd file: 1 changed, 1 new, and the item missing from the file (k3) is announced'::text);
    oks := array_append(oks, (j2 ->> 'changed')::int = 1 and (j2 ->> 'created')::int = 1 and (j ->> 'missing')::int = 1 and not (j ->> 'too_many')::boolean); details := array_append(details, j2::text || ' ' || j::text);
    j := public.bgte_start_sync(a, 'export2.xlsx', true, false);
    s4 := (j ->> 'sync_id')::uuid;
    names := array_append(names, 'second upload is not first_sync'::text);
    oks := array_append(oks, not (j ->> 'first_sync')::boolean); details := array_append(details, j::text);
    j2 := public.bgte_sync_chunk(s4, jsonb_build_array(
      jsonb_build_object('key', 'k1', 'medicine_id', m1, 'stock', 7, 'pump', 1000, 'price', 1300),
      jsonb_build_object('key', 'k2', 'medicine_id', m2, 'stock', 5, 'pump', 500, 'price', 700)));
    j := public.bgte_finish_sync(s4);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'second upload: quantity SET to 7 (not added: 10 + 7), no duplicate row, m2 appears'::text);
    oks := array_append(oks, (select quantity from public.inventory where pharmacy_id = a and medicine_id = m1) = 7
                        and (select quantity from public.inventory where pharmacy_id = a and medicine_id = m2) = 5
                        and (select count(*) from public.inventory where pharmacy_id = a) = 4); details := array_append(details, 'rows');
    names := array_append(names, 'the item that disappeared is 0, not deleted; the item added by hand is untouched'::text);
    oks := array_append(oks, (select quantity from public.inventory where pharmacy_id = a and medicine_id = m3) = 0
                        and (select quantity from public.inventory where pharmacy_id = a and medicine_id = m4) = 9 and (j ->> 'zeroed')::int = 1); details := array_append(details, j::text);
    names := array_append(names, 'availability of the zeroed item is « out »'::text);
    oks := array_append(oks, (select level from public.availability where pharmacy_id = a and medicine_id = m3) = 'out'); details := array_append(details, 'availability');

    -- same file a third time: nothing changes
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.bgte_start_sync(a, 'export2.xlsx', true, false);
    s5 := (j ->> 'sync_id')::uuid;
    j2 := public.bgte_sync_chunk(s5, jsonb_build_array(
      jsonb_build_object('key', 'k1', 'medicine_id', m1, 'stock', 7, 'pump', 1000, 'price', 1300),
      jsonb_build_object('key', 'k2', 'medicine_id', m2, 'stock', 5, 'pump', 500, 'price', 700),
      jsonb_build_object('key', 'k3', 'medicine_id', m3, 'stock', 0, 'pump', 2000, 'price', 2300)));
    j := public.bgte_finish_sync(s5);
    names := array_append(names, 'the same file again: everything unchanged, nothing zeroed again'::text);
    oks := array_append(oks, (j2 ->> 'changed')::int = 0 and (j2 ->> 'created')::int = 0 and (j2 ->> 'unchanged')::int = 3 and (j ->> 'zeroed')::int = 0); details := array_append(details, j2::text);

    -- guards inside a chunk
    j := public.bgte_start_sync(a, 'bad.xlsx', true, false);
    s1 := (j ->> 'sync_id')::uuid;
    begin perform public.bgte_sync_chunk(s1, jsonb_build_array(jsonb_build_object('key', 'z', 'medicine_id', m1, 'stock', 100001))); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a quantity above 100000 is refused'::text);
    oks := array_append(oks, got = 'invalid_quantity'); details := array_append(details, got);
    begin perform public.bgte_sync_chunk(s1, jsonb_build_array(jsonb_build_object('key', 'z', 'medicine_id', gen_random_uuid(), 'stock', 1))); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'an unknown medicine is refused'::text);
    oks := array_append(oks, got = 'medicine_not_found'); details := array_append(details, got);
    begin perform public.bgte_sync_chunk(s1, jsonb_build_array(jsonb_build_object('key', 'z', 'medicine_id', mh, 'stock', 1))); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a hidden medicine of another pharmacy is refused'::text);
    oks := array_append(oks, got = 'medicine_not_found'); details := array_append(details, got);
    j2 := public.bgte_sync_chunk(s1, jsonb_build_array(
      jsonb_build_object('key', 'd1', 'medicine_id', m4, 'stock', 3),
      jsonb_build_object('key', 'd2', 'medicine_id', m4, 'stock', 6)));
    names := array_append(names, 'two BGTE items on the same medicine in one file: the second is reported as a duplicate, not applied twice'::text);
    oks := array_append(oks, (j2 ->> 'duplicate')::int = 1 and (j2 ->> 'changed')::int = 1); details := array_append(details, j2::text);
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.bgte_sync_chunk(s1, jsonb_build_array(jsonb_build_object('key', 'q', 'medicine_id', m4, 'stock', 1))); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'another person cannot push rows into someone else''s upload'::text);
    oks := array_append(oks, got in ('not_owner', 'sync_not_found')); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.bgte_sync_chunk(s1, jsonb_build_array(jsonb_build_object('key', 'q', 'medicine_id', m4, 'stock', 1)));
          perform public.bgte_finish_sync(s1);
          perform public.bgte_sync_chunk(s1, jsonb_build_array(jsonb_build_object('key', 'q', 'medicine_id', m4, 'stock', 1))); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a closed upload accepts nothing more'::text);
    oks := array_append(oks, got = 'sync_closed'); details := array_append(details, got);

    -- ------------------------------------------------------------------ F. a wrong file must not empty the pharmacy
    perform set_config('role', 'postgres', true);
    insert into public.medicines (name, form) select 'Test046 Bulk ' || g, 'cp' from generate_series(1, 30) g;
    insert into public.inventory (pharmacy_id, medicine_id, quantity) select cc, id, 5 from public.medicines where name like 'Test046 Bulk %';
    insert into private.bgte_links (pharmacy_id, bgte_key, medicine_id) select cc, 'b-' || id::text, id from public.medicines where name like 'Test046 Bulk %';
    select id into mbulk from public.medicines where name = 'Test046 Bulk 1';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o3, true);
    j := public.bgte_start_sync(cc, 'tiny.xlsx', true, false);
    s1 := (j ->> 'sync_id')::uuid;
    perform public.bgte_sync_chunk(s1, jsonb_build_array(jsonb_build_object('key', 'b-' || mbulk::text, 'medicine_id', mbulk, 'stock', 5)));
    begin perform public.bgte_finish_sync(s1); got := 'ok'; exception when others then got := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'a file that would zero most of the pharmacy is refused (too_many_missing), nothing zeroed'::text);
    oks := array_append(oks, got = 'too_many_missing' and (select count(*) from public.inventory where pharmacy_id = cc and quantity = 0) = 0); details := array_append(details, got);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o3, true);
    j := public.bgte_finish_sync(s1, true);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'once the owner confirms, the 29 missing items go to 0'::text);
    oks := array_append(oks, (j ->> 'zeroed')::int = 29 and (select count(*) from public.inventory where pharmacy_id = cc and quantity = 0) = 29); details := array_append(details, j::text);

    -- ------------------------------------------------------------------ G. supervisor on behalf, log, layout
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_adm, true);
    j := public.bgte_start_sync(a, 'by-admin.xlsx', true, false);
    s1 := (j ->> 'sync_id')::uuid;
    perform public.bgte_sync_chunk(s1, jsonb_build_array(
      jsonb_build_object('key', 'k1', 'medicine_id', m1, 'stock', 12, 'pump', 1000, 'price', 1300),
      jsonb_build_object('key', 'k2', 'medicine_id', m2, 'stock', 5, 'pump', 500, 'price', 700),
      jsonb_build_object('key', 'k3', 'medicine_id', m3, 'stock', 0)));
    j := public.bgte_finish_sync(s1);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'supervisor uploads on behalf of a pharmacy: stock set, log says on_behalf'::text);
    oks := array_append(oks, (select quantity from public.inventory where pharmacy_id = a and medicine_id = m1) = 12
                        and (select on_behalf and user_id = adm from private.bgte_syncs where id = s1)); details := array_append(details, j::text);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.bgte_sync_log(a, 10);
    names := array_append(names, 'the owner reads the log: 4 finished uploads (3 by the owners + the supervisor), newest first'::text);
    oks := array_append(oks, jsonb_array_length(j) = 4 and (j -> 0 ->> 'on_behalf')::boolean); details := array_append(details, jsonb_array_length(j)::text);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.bgte_sync_log(a, 10); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a worker does not read the log'::text);
    oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    perform public.bgte_save_layout(a, '{"code":1,"name":7,"stock":14}'::jsonb);
    j := public.bgte_get_layout(a);
    names := array_append(names, 'the hand-made column mapping is saved for the pharmacy'::text);
    oks := array_append(oks, (j ->> 'name')::int = 7); details := array_append(details, j::text);
    j := public.bgte_summary(a);
    names := array_append(names, 'summary: links counted'::text);
    oks := array_append(oks, (j ->> 'links')::int = 4 and (j ->> 'ignored')::int = 1); details := array_append(details, j::text);

    -- ------------------------------------------------------------------ H. closed doors
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'the new functions are closed to anon, open to authenticated; private tables have no client privilege'::text);
    oks := array_append(oks, not has_function_privilege('anon', 'public.bgte_match(uuid,jsonb)', 'execute')
                        and not has_function_privilege('anon', 'public.bgte_sync_chunk(uuid,jsonb)', 'execute')
                        and not has_function_privilege('anon', 'public.admin_set_pricing(numeric,numeric,numeric,numeric)', 'execute')
                        and has_function_privilege('authenticated', 'public.bgte_start_sync(uuid,text,boolean,boolean)', 'execute')
                        and not has_table_privilege('authenticated', 'private.bgte_links', 'select')
                        and not has_table_privilege('authenticated', 'private.inventory_costs', 'select')
                        and not has_table_privilege('anon', 'private.pricing_settings', 'select')); details := array_append(details, 'privileges');
    names := array_append(names, 'RLS is on for the 8 new tables'::text);
    oks := array_append(oks, (select count(*) from pg_class where relrowsecurity and oid in (
      'private.pricing_settings'::regclass, 'private.pharmacy_pricing'::regclass, 'private.bgte_links'::regclass, 'private.bgte_layouts'::regclass,
      'private.bgte_syncs'::regclass, 'private.bgte_sync_seen'::regclass, 'private.bgte_sync_items'::regclass, 'private.inventory_costs'::regclass)) = 8); details := array_append(details, 'rls');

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

select * from pg_temp.test_046();
