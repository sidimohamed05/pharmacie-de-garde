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
  mreg uuid; mreg2 uuid; mp1 uuid; mp2 uuid; mp3 uuid; mp4 uuid; mp5 uuid; mcanon uuid;
  g1 text; g2 text; g3 text; price0 numeric;
  s1 uuid; s2 uuid; s3 uuid; s4 uuid; s5 uuid; s6 uuid;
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

    -- ------------------------------------------------------------------ A. the margin rule (199 / 200 / 201, as of 061)
    perform set_config('role', 'postgres', true);
    p1 := private.suggest_sale_price(a, 199);
    p2 := private.suggest_sale_price(a, 200);
    p3 := private.suggest_sale_price(a, 201);
    names := array_append(names, 'rule: 199 -> x1.25 to the nearest ouguiya (248.75 -> 249)'::text);
    oks := array_append(oks, p1 = 249); details := array_append(details, coalesce(p1::text, 'null'));
    names := array_append(names, 'rule: 200 -> x1.15 (230, exactly on the threshold)'::text);
    oks := array_append(oks, p2 = 230); details := array_append(details, coalesce(p2::text, 'null'));
    names := array_append(names, 'rule: 201 -> x1.15 to the nearest ouguiya (231.15 -> 231)'::text);
    oks := array_append(oks, p3 = 231); details := array_append(details, coalesce(p3::text, 'null'));
    names := array_append(names, 'rule: small prices (100 -> 125, 101 -> 126, 1000 -> 1150); no price -> null'::text);
    oks := array_append(oks, private.suggest_sale_price(a, 100) = 125 and private.suggest_sale_price(a, 101) = 126 and private.suggest_sale_price(a, 1000) = 1150
                        and private.suggest_sale_price(a, 0) is null and private.suggest_sale_price(a, null) is null and private.suggest_sale_price(a, -5) is null);
    details := array_append(details, concat_ws(' / ', private.suggest_sale_price(a, 100), private.suggest_sale_price(a, 101), private.suggest_sale_price(a, 1000)));

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.set_pharmacy_pricing(a, 30, null);
    names := array_append(names, 'owner sets the pharmacy''s own low rate (30), the high rate stays global'::text);
    oks := array_append(oks, (j ->> 'low_rate')::numeric = 30 and (j ->> 'high_rate')::numeric = 15 and (j ->> 'custom')::boolean); details := array_append(details, j::text);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'the pharmacy''s rate is used (100 -> 130) and other pharmacies keep the global one (100 -> 125)'::text);
    oks := array_append(oks, private.suggest_sale_price(a, 100) = 130 and private.suggest_sale_price(cc, 100) = 125); details := array_append(details, 'rates');
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.set_pharmacy_pricing(a, 10, 10); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a worker cannot change the rates'::text);
    oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);
    j := public.get_pricing_rules(a);
    names := array_append(names, 'a worker reads the rules (to fill the price form)'::text);
    oks := array_append(oks, (j ->> 'low_rate')::numeric = 30 and (j ->> 'threshold')::numeric = 200 and j ->> 'rounding_mode' = 'nearest'); details := array_append(details, j::text);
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
    begin perform public.admin_set_pricing(3000, 20, 10, 'up10'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'an owner cannot change the global rule'::text);
    oks := array_append(oks, got = 'not_admin'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_adm, true);
    j := public.admin_set_pricing(3000, 20, 10, 'up10');
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'the supervisor changes the global rule (3000 / 20 % / 10 % / step 10) and it is journaled'::text);
    oks := array_append(oks, private.suggest_sale_price(cc, 2999) = 3600 and private.suggest_sale_price(cc, 3000) = 3300
                        and exists (select 1 from private.admin_log where action = 'pricing_defaults')); details := array_append(details, j::text);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_adm, true);
    j := public.admin_set_pricing(200, 25, 15, 'nearest');
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'the global rule is restored (200 / 25 / 15 / nearest)'::text);
    oks := array_append(oks, private.suggest_sale_price(cc, 199) = 249); details := array_append(details, 'restored');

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
    names := array_append(names, 'summary: links counted (the second item on the same medicine kept as a pharmacy product, nothing lost)'::text);
    oks := array_append(oks, (j ->> 'links')::int = 5 and (j ->> 'ignored')::int = 1); details := array_append(details, j::text);


    -- ------------------------------------------------------------------ I. nobody is asked: the rest becomes pharmacy products
    perform set_config('role', 'postgres', true);
    insert into public.medicines (name, form, official_price, dci, verified) values ('Test046 Referencia Doli', 'Cp 1000mg B/8', 120, 'paracetamol', true) returning id into mreg;
    insert into public.medicines (name, form, official_price, dci, verified) values ('Test046 Referencia Creme', 'Tube 30g', 999, 'solaire', true) returning id into mreg2;
    names := array_append(names, 'the registry price is never a sale price (private.official_sale_price = null even with an official price of 120)'::text);
    oks := array_append(oks, private.official_sale_price(mreg) is null); details := array_append(details, coalesce(private.official_sale_price(mreg)::text, 'null'));
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.bgte_start_sync(a, 'priv.xlsx', true, true);
    s1 := (j ->> 'sync_id')::uuid;
    j2 := public.bgte_sync_chunk(s1, jsonb_build_array(
      jsonb_build_object('key', 'x1', 'name', 'CREME SOLAIRE TEST046', 'barcode', '6111000046999', 'stock', 6, 'pump', 400, 'price', 600),
      jsonb_build_object('key', 'x2', 'name', 'MASQUE TEST046 CHIRURGICAL', 'stock', 20, 'pump', 50),
      jsonb_build_object('key', 'x3', 'name', 'GAZE TEST046', 'stock', 0),
      jsonb_build_object('key', 'x4', 'name', 'x', 'medicine_id', mreg, 'stock', 3, 'pump', 80, 'price', 100)));
    j := public.bgte_finish_sync(s1);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'preview = counts only: 1 linked to the registry, 2 pharmacy products, 3 to create, 1 skipped (Stock 0)'::text);
    oks := array_append(oks, (j2 ->> 'linked')::int = 1 and (j2 ->> 'private')::int = 2 and (j2 ->> 'created')::int = 3 and (j2 ->> 'skipped')::int = 1
                        and (j2 ->> 'changed')::int = 0 and (j2 ->> 'unchanged')::int = 0); details := array_append(details, (j2 - 'changes')::text);
    names := array_append(names, 'preview creates no product and no link'::text);
    oks := array_append(oks, not exists (select 1 from private.private_products where bgte_key in ('x1', 'x2', 'x3'))
                        and not exists (select 1 from private.bgte_links where pharmacy_id = a and bgte_key in ('x1', 'x2', 'x3', 'x4'))); details := array_append(details, 'none');

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.bgte_start_sync(a, 'priv.xlsx', true, false);
    s6 := (j ->> 'sync_id')::uuid;
    j2 := public.bgte_sync_chunk(s6, jsonb_build_array(
      jsonb_build_object('key', 'x1', 'name', 'CREME SOLAIRE TEST046', 'barcode', '6111000046999', 'stock', 6, 'pump', 400, 'price', 600),
      jsonb_build_object('key', 'x2', 'name', 'MASQUE TEST046 CHIRURGICAL', 'stock', 20, 'pump', 50),
      jsonb_build_object('key', 'x3', 'name', 'GAZE TEST046', 'stock', 0),
      jsonb_build_object('key', 'x4', 'name', 'x', 'medicine_id', mreg, 'stock', 3, 'pump', 80, 'price', 100)));
    j := public.bgte_finish_sync(s6);
    perform set_config('role', 'postgres', true);
    select medicine_id into mp1 from private.bgte_links where pharmacy_id = a and bgte_key = 'x1';
    select medicine_id into mp2 from private.bgte_links where pharmacy_id = a and bgte_key = 'x2';
    names := array_append(names, 'apply: everything enters with no question; the unmatched items are pharmacy products (visible since 047, unreviewed, with their code)'::text);
    oks := array_append(oks, mp1 is not null and mp2 is not null
                        and (select not verified and hidden_at is null and name = 'CREME SOLAIRE TEST046' from public.medicines where id = mp1)
                        and (select state = 'pending' and code = '6111000046999' and pharmacy_id = a from private.private_products where medicine_id = mp1)
                        and (select state = 'pending' and code is null from private.private_products where medicine_id = mp2)
                        and not exists (select 1 from private.bgte_links where pharmacy_id = a and bgte_key = 'x3')); details := array_append(details, coalesce(mp1::text, 'null'));
    names := array_append(names, 'the pharmacy product has its name, quantity, and the pharmacy''s own prices (file price 600; none -> its own rule on its own cost: 50 -> 63)'::text);
    oks := array_append(oks, (select quantity = 6 and sale_price = 600 from public.inventory where pharmacy_id = a and medicine_id = mp1)
                        and (select quantity = 20 and sale_price = 63 from public.inventory where pharmacy_id = a and medicine_id = mp2)
                        and (select unit_cost = 400 from private.inventory_costs where pharmacy_id = a and medicine_id = mp1)); details := array_append(details, 'prices');
    names := array_append(names, 'the registry medicine keeps the pharmacy''s file price (100), never the official one (120)'::text);
    oks := array_append(oks, (select quantity = 3 and sale_price = 100 from public.inventory where pharmacy_id = a and medicine_id = mreg)); details := array_append(details, 'registry price not used');

    -- citizens see it at once (047)
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '', true);
    select count(*) into n from public.medicines where id = mp1;
    select count(*) into n2 from public.search_medicines('CREME SOLAIRE TEST046', 20) sm where sm.id = mp1;
    j := public.get_pharmacy_medicine_level(a, mp1);
    names := array_append(names, 'a citizen reads, searches and sees the level of an unreviewed pharmacy product (visible since 047)'::text);
    oks := array_append(oks, n = 1 and n2 = 1 and j ->> 'level' = 'available'); details := array_append(details, concat_ws(' / ', n, n2, j ->> 'level'));
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    select count(*) into n from public.medicines where id = mp1;
    perform set_config('request.jwt.claims', as_o3, true);
    select count(*) into n2 from public.medicines where id = mp1;
    names := array_append(names, 'the pharmacy that has it reads it, and so does another pharmacy (visible since 047)'::text);
    oks := array_append(oks, n = 1 and n2 = 1); details := array_append(details, concat_ws(' / ', n, n2));

    -- the sale: price of the pharmacy, purchase price of the file (Pump) for the undated boxes
    perform set_config('request.jwt.claims', as_o, true);
    perform public.sell_medicine(a, null, 2, mp1);
    j := public.sell_medicine(a, '6111000046999', 1);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'a pharmacy product sells (by choice and by its scanned code); the sale keeps the pharmacy price 600 and the Pump cost 400 (profit known)'::text);
    oks := array_append(oks, (select count(*) = 2 and bool_and(unit_price = 600 and unit_cost = 400) from private.sales where pharmacy_id = a and medicine_id = mp1)
                        and (j ->> 'quantity')::int = 3); details := array_append(details, j::text);

    -- the same product in another pharmacy: one row, stock per pharmacy
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o3, true);
    j := public.bgte_start_sync(cc, 'other.xlsx', true, false);
    s1 := (j ->> 'sync_id')::uuid;
    perform public.bgte_sync_chunk(s1, jsonb_build_array(
      jsonb_build_object('key', 'y1', 'name', 'CREME SOLAIRE TEST046', 'barcode', '6111000046999', 'stock', 4, 'price', 700),
      jsonb_build_object('key', 'y2', 'name', 'MASQUE TEST046 CHIRURGICAL', 'stock', 9, 'price', 80),
      jsonb_build_object('key', 'y3', 'name', 'LOTION TEST046 B', 'barcode', '6111000046555', 'stock', 2, 'price', 150)));
    perform public.bgte_finish_sync(s1, true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.bgte_start_sync(a, 'lotion.xlsx', true, false);
    s1 := (j ->> 'sync_id')::uuid;
    perform public.bgte_sync_chunk(s1, jsonb_build_array(
      jsonb_build_object('key', 'x1', 'name', 'CREME SOLAIRE TEST046', 'barcode', '6111000046999', 'stock', 3, 'pump', 400, 'price', 600),
      jsonb_build_object('key', 'x2', 'name', 'MASQUE TEST046 CHIRURGICAL', 'stock', 20, 'pump', 50),
      jsonb_build_object('key', 'x5', 'name', 'LOTION TEST046 A', 'barcode', '6111000046555', 'stock', 5, 'price', 140),
      jsonb_build_object('key', 'x6', 'name', 'PANSEMENT TEST046', 'stock', 8, 'price', 40)));
    perform public.bgte_finish_sync(s1, true);
    perform set_config('role', 'postgres', true);
    select medicine_id into mp3 from private.bgte_links where pharmacy_id = a and bgte_key = 'x5';
    select medicine_id into mp4 from private.bgte_links where pharmacy_id = a and bgte_key = 'x6';
    names := array_append(names, 'the same name in two pharmacies = one product row (stock and price per pharmacy); same code, other name = two rows'::text);
    oks := array_append(oks, (select medicine_id from private.bgte_links where pharmacy_id = cc and bgte_key = 'y1') = mp1
                        and (select medicine_id from private.bgte_links where pharmacy_id = cc and bgte_key = 'y2') = mp2
                        and (select sale_price from public.inventory where pharmacy_id = cc and medicine_id = mp1) = 700
                        and (select sale_price from public.inventory where pharmacy_id = a and medicine_id = mp1) = 600
                        and (select count(*) from private.private_products where code = '6111000046555') = 2); details := array_append(details, 'shared');
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.bgte_match(a, jsonb_build_array(jsonb_build_object('i', 1, 'key', 'x1', 'barcode', null, 'cip13', '[]'::jsonb, 'name', 'whatever')));
    j2 := public.bgte_start_sync(a, 'again.xlsx', true, true);
    s1 := (j2 ->> 'sync_id')::uuid;
    j2 := public.bgte_sync_chunk(s1, jsonb_build_array(jsonb_build_object('key', 'x1', 'name', 'CREME SOLAIRE TEST046', 'medicine_id', mp1, 'stock', 6, 'price', 600)));
    perform public.bgte_finish_sync(s1);
    names := array_append(names, 'the next upload finds the pharmacy product by its saved link and keeps it a pharmacy product'::text);
    oks := array_append(oks, j -> 0 ->> 'status' = 'linked' and (j -> 0 ->> 'medicine_id')::uuid = mp1 and (j2 ->> 'private')::int = 1 and (j2 ->> 'linked')::int = 0); details := array_append(details, j2::text);

    -- ------------------------------------------------------------------ J. the supervisor's list
    perform set_config('request.jwt.claims', as_adm, true);
    j := public.admin_unregistered_groups(null, 'pending', 30, 0);
    j2 := public.admin_unregistered_counts();
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'supervisor list: grouped by code then by cleaned name, the most pharmacies first'::text);
    oks := array_append(oks, (j ->> 'total')::int >= 5
                        and (j -> 'groups' -> 0 ->> 'pharmacies')::int = 2
                        and (select (g ->> 'pharmacies')::int = 2 and g ->> 'code' = '6111000046999' from jsonb_array_elements(j -> 'groups') g where g ->> 'key' = 'c:6111000046999')
                        and (select (g ->> 'pharmacies')::int = 2 and g ->> 'code' is null from jsonb_array_elements(j -> 'groups') g where g ->> 'label' = 'MASQUE TEST046 CHIRURGICAL')
                        and (select (g ->> 'products')::int = 2 and (g ->> 'pharmacies')::int = 2 from jsonb_array_elements(j -> 'groups') g where g ->> 'key' = 'c:6111000046555')
                        and (select bool_and((g ->> 'pharmacies')::int <= lag_p or lag_p is null)
                            from (select g, (lag((g ->> 'pharmacies')::int) over (order by ord)) as lag_p from jsonb_array_elements(j -> 'groups') with ordinality as t(g, ord)) q)); details := array_append(details, (j ->> 'total'));
    names := array_append(names, 'supervisor counts: pending products and groups'::text);
    oks := array_append(oks, (j2 ->> 'pending_products')::int = (select count(*) from private.private_products where state = 'pending')
                        and (j2 ->> 'pending_groups')::int = (j ->> 'total')::int); details := array_append(details, j2::text);
    perform set_config('role', 'authenticated', true);
    j := public.admin_unregistered_groups('solaire', 'pending', 30, 0);
    j2 := public.admin_unregistered_groups('6111000046555', 'pending', 30, 0);
    n := (public.admin_unregistered_groups('zzzzqq', 'pending', 30, 0) ->> 'total')::int;
    names := array_append(names, 'search by name, by code; nothing for an unknown text'::text);
    oks := array_append(oks, (j ->> 'total')::int = 1 and (j2 ->> 'total')::int = 1 and n = 0); details := array_append(details, concat_ws(' / ', j ->> 'total', j2 ->> 'total', n));
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.admin_unregistered_groups(null, 'pending', 30, 0); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'an owner cannot read the supervisor list'::text);
    oks := array_append(oks, got = 'not_admin'); details := array_append(details, got);
    begin perform public.admin_review_unregistered('c:6111000046999', 'excluded', null); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'an owner cannot review'::text);
    oks := array_append(oks, got = 'not_admin'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_c, true);
    begin perform public.admin_unregistered_counts(); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'an anonymous session cannot reach it'::text);
    oks := array_append(oks, got <> 'ok'); details := array_append(details, got);

    -- ------------------------------------------------------------------ K. decisions
    perform set_config('request.jwt.claims', as_adm, true);
    begin perform public.admin_review_unregistered('c:6111000046999', 'link', mp2); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'link: the target must be a registry medicine'::text);
    perform set_config('role', 'postgres', true);
    oks := array_append(oks, got = 'not_registry_medicine'); details := array_append(details, got);
    perform set_config('role', 'authenticated', true);
    begin perform public.admin_review_unregistered('c:nope', 'link', mreg2); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'unknown group / unknown decision are refused'::text);
    begin perform public.admin_review_unregistered('c:6111000046999', 'maybe', mreg2); got := got || '/' || 'ok'; exception when others then got := got || '/' || sqlerrm; end;
    oks := array_append(oks, got = 'group_not_found/invalid_decision'); details := array_append(details, got);

    j := public.admin_review_unregistered('c:6111000046999', 'link', mreg2);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'link to the registry: the product moves in every pharmacy, each keeps its own price, quantity and purchase price'::text);
    oks := array_append(oks, not exists (select 1 from public.medicines where id = mp1)
                        and (select quantity = 3 and sale_price = 600 from public.inventory where pharmacy_id = a and medicine_id = mreg2)
                        and (select quantity = 4 and sale_price = 700 from public.inventory where pharmacy_id = cc and medicine_id = mreg2)
                        and (select unit_cost = 400 from private.inventory_costs where pharmacy_id = a and medicine_id = mreg2)
                        and (select count(*) from private.bgte_links where medicine_id = mreg2) = 2
                        and (select count(*) from private.sales where pharmacy_id = a and medicine_id = mreg2) = 2
                        and (j ->> 'products')::int = 1 and (j ->> 'pharmacies')::int = 2); details := array_append(details, j::text);
    names := array_append(names, 'link: the code enters the dictionary as confirmed, and the next file matches it by barcode'::text);
    oks := array_append(oks, (select status = 'confirmed' and medicine_id = mreg2 from private.barcode_codes where code = '6111000046999')); details := array_append(details, 'dictionary');
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.bgte_match(a, jsonb_build_array(jsonb_build_object('i', 1, 'key', 'new-key', 'barcode', '6111000046999', 'cip13', '[]'::jsonb, 'name', 'qqq')));
    names := array_append(names, 'a new BGTE item with that code is now tied to the registry medicine'::text);
    oks := array_append(oks, j -> 0 ->> 'status' = 'barcode' and (j -> 0 ->> 'medicine_id')::uuid = mreg2); details := array_append(details, (j -> 0)::text);
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '', true);
    j := public.get_pharmacy_medicine_level(a, mreg2);
    names := array_append(names, 'after the link the citizen sees the level and the PHARMACY price (600), not the official one (999)'::text);
    oks := array_append(oks, j ->> 'level' = 'low' and (j ->> 'sale_price')::numeric = 600); details := array_append(details, j::text);

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_adm, true);
    j := public.admin_review_unregistered('c:6111000046555', 'preparation', null);
    perform set_config('role', 'postgres', true);
    select medicine_id into mcanon from private.private_products where code = '6111000046555';
    names := array_append(names, 'preparation / supply: the two rows of the code become one visible product; stocks are added, prices kept'::text);
    oks := array_append(oks, (select count(*) from private.private_products where code = '6111000046555') = 1
                        and (select state = 'preparation' from private.private_products where medicine_id = mcanon)
                        and (select hidden_at is null and not verified from public.medicines where id = mcanon)
                        and (select quantity = 5 and sale_price = 140 from public.inventory where pharmacy_id = a and medicine_id = mcanon)
                        and (select quantity = 2 and sale_price = 150 from public.inventory where pharmacy_id = cc and medicine_id = mcanon)
                        and (select count(*) from private.bgte_links where medicine_id = mcanon) = 2); details := array_append(details, j::text);
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '', true);
    select count(*) into n from public.search_medicines('LOTION TEST046', 20) sm where sm.id = mcanon;
    j := public.get_pharmacy_medicine_level(a, mcanon);
    names := array_append(names, 'a preparation is visible to citizens (search and level)'::text);
    oks := array_append(oks, n = 1 and j ->> 'level' = 'available'); details := array_append(details, concat_ws(' / ', n, j ->> 'level'));
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o3, true);
    j := public.bgte_start_sync(cc, 'later.xlsx', true, false);
    s1 := (j ->> 'sync_id')::uuid;
    perform public.bgte_sync_chunk(s1, jsonb_build_array(jsonb_build_object('key', 'y9', 'name', 'LOTION TEST046 C', 'barcode', '6111000046555', 'stock', 1, 'price', 160)));
    perform public.bgte_finish_sync(s1, true);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'the decision sticks: a later upload with the same code goes to the same visible product, not to the pending list'::text);
    oks := array_append(oks, (select medicine_id from private.bgte_links where pharmacy_id = cc and bgte_key = 'y9') = mcanon
                        and (select count(*) from private.private_products where code = '6111000046555') = 1); details := array_append(details, 'sticky');

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_adm, true);
    g1 := (select g ->> 'key' from jsonb_array_elements(public.admin_unregistered_groups('PANSEMENT', 'pending', 30, 0) -> 'groups') g limit 1);
    j := public.admin_review_unregistered(g1, 'excluded', null);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'excluded: stays with the pharmacy, hidden from citizens in every pharmacy, leaves the pending list'::text);
    oks := array_append(oks, (select state = 'excluded' and decided_by = adm from private.private_products where medicine_id = mp4)
                        and (select hidden_at is not null from public.medicines where id = mp4)
                        and (select quantity = 8 and sale_price = 40 from public.inventory where pharmacy_id = a and medicine_id = mp4)
                        and (public.admin_unregistered_groups('PANSEMENT', 'pending', 30, 0) ->> 'total')::int = 0
                        and (public.admin_unregistered_groups('PANSEMENT', 'excluded', 30, 0) ->> 'total')::int = 1); details := array_append(details, j::text);
    names := array_append(names, 'every decision is in the journal'::text);
    oks := array_append(oks, (select count(*) from private.admin_log where action in ('private_product_link', 'private_product_preparation', 'private_product_excluded')) = 3); details := array_append(details, 'journal');
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_adm, true);
    j := public.admin_unregistered_counts();
    names := array_append(names, 'the dashboard count of products to review went down (left: the duplicate test''s item and the mask)'::text);
    oks := array_append(oks, (j ->> 'pending_products')::int = 2 and (j ->> 'pending_groups')::int = 2 and (j ->> 'preparation_products')::int = 1 and (j ->> 'excluded_products')::int = 1); details := array_append(details, j::text);

    -- ------------------------------------------------------------------ L. the margin rule never touches current prices; optional recompute
    perform set_config('role', 'postgres', true);
    select sale_price into price0 from public.inventory where pharmacy_id = a and medicine_id = mp2;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_adm, true);
    perform public.admin_set_pricing(200, 40, 15, 'nearest');
    perform set_config('request.jwt.claims', as_k, true);
    j := public.set_pharmacy_pricing(a, 40, 20);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'changing the rule (global, and by the co-owner for the pharmacy) changes no current price'::text);
    oks := array_append(oks, (select sale_price from public.inventory where pharmacy_id = a and medicine_id = mp2) = price0 and price0 = 63
                        and (j ->> 'custom')::boolean); details := array_append(details, concat_ws(' / ', price0, j::text));
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.recompute_prices(a, true); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a worker cannot recompute'::text);
    oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.recompute_prices(a, true);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'recompute preview: counts + examples, nothing changed'::text);
    oks := array_append(oks, not (j ->> 'applied')::boolean and (j ->> 'changed')::int >= 2 and jsonb_array_length(j -> 'sample') >= 2
                        and (select sale_price from public.inventory where pharmacy_id = a and medicine_id = mp2) = 63
                        and not exists (select 1 from private.pricing_log where scope = 'recompute')); details := array_append(details, (j - 'sample')::text);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.recompute_prices(a, false);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'recompute apply: the item with a purchase price of 50 now has 50 x 1.40 = 70; journaled'::text);
    oks := array_append(oks, (j ->> 'applied')::boolean and (select sale_price from public.inventory where pharmacy_id = a and medicine_id = mp2) = 70
                        and exists (select 1 from private.pricing_log where scope = 'recompute' and pharmacy_id = a and user_id = o)); details := array_append(details, (j - 'sample')::text);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_k, true);
    perform public.set_pharmacy_pricing(a, null, null);
    perform set_config('request.jwt.claims', as_adm, true);
    perform public.admin_set_pricing(200, 25, 15, 'nearest');
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'back to the global rule changes no price either; every change is in the pricing log (global, pharmacy, recompute)'::text);
    oks := array_append(oks, (select sale_price from public.inventory where pharmacy_id = a and medicine_id = mp2) = 70
                        and (select count(*) from private.pricing_log where scope = 'global') >= 3
                        and (select count(*) from private.pricing_log where scope = 'pharmacy' and pharmacy_id = a) >= 3
                        and exists (select 1 from private.pricing_log where scope = 'pharmacy' and user_id = k)); details := array_append(details, 'log');

    -- ------------------------------------------------------------------ H. closed doors
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'the new functions are closed to anon, open to authenticated; private tables have no client privilege'::text);
    oks := array_append(oks, not has_function_privilege('anon', 'public.bgte_match(uuid,jsonb)', 'execute')
                        and not has_function_privilege('anon', 'public.bgte_sync_chunk(uuid,jsonb,integer)', 'execute')
                        and not has_function_privilege('anon', 'public.admin_set_pricing(numeric,numeric,numeric,text)', 'execute')
                        and has_function_privilege('authenticated', 'public.bgte_start_sync(uuid,text,boolean,boolean)', 'execute')
                        and not has_table_privilege('authenticated', 'private.bgte_links', 'select')
                        and not has_table_privilege('authenticated', 'private.inventory_costs', 'select')
                        and not has_table_privilege('authenticated', 'private.private_products', 'select')
                        and not has_table_privilege('anon', 'private.pricing_log', 'select')
                        and not has_function_privilege('anon', 'public.admin_review_unregistered(text,text,uuid)', 'execute')
                        and not has_function_privilege('anon', 'public.recompute_prices(uuid,boolean)', 'execute')
                        and not has_table_privilege('anon', 'private.pricing_settings', 'select')); details := array_append(details, 'privileges');
    names := array_append(names, 'RLS is on for the 10 new tables'::text);
    oks := array_append(oks, (select count(*) from pg_class where relrowsecurity and oid in (
      'private.pricing_settings'::regclass, 'private.pharmacy_pricing'::regclass, 'private.bgte_links'::regclass, 'private.bgte_layouts'::regclass,
      'private.bgte_syncs'::regclass, 'private.bgte_sync_seen'::regclass, 'private.bgte_sync_items'::regclass, 'private.inventory_costs'::regclass,
      'private.private_products'::regclass, 'private.pricing_log'::regclass)) = 10); details := array_append(details, 'rls');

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
