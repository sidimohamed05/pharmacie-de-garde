-- Dawaï — test of 049_import_registry_account. Paste into the SQL Editor (after 049) and run.
-- Everything it creates is rolled back (the registry « emptied » here too); only the result table is returned.
-- Expected: every row « نجح ».
create or replace function pg_temp.test_049()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  adm uuid := gen_random_uuid();
  o uuid := gen_random_uuid();     -- owner
  w uuid := gen_random_uuid();     -- worker
  c uuid := gen_random_uuid();     -- citizen (anonymous session)
  as_adm text; as_o text; as_w text; as_c text;
  a uuid; m0 uuid; m1 uuid; mp uuid; mreg uuid; mfree uuid; rel uuid;
  s1 uuid; s2 uuid;
  j jsonb; j2 jsonb; rows jsonb;
  n int; n2 int; got text; d date; future date := (now() + interval '400 days')::date; past date := (now() - interval '40 days')::date;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (adm, 't049.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Admin 049"}'),
      (o, 't049.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 049"}'),
      (w, 't049.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 049"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    insert into private.admins (user_id) values (adm);
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 049', 'ksar', o) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, o, 'owner', 'active'), (a, w, 'worker', 'active');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days' where pharmacy_id = a;
    insert into public.medicines (name, verified, proposed_by) values ('TEST049  Sirop   Ancien', false, a) returning id into m0;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, m0, 1, 100);
    as_adm := json_build_object('sub', adm, 'role', 'authenticated', 'is_anonymous', false, 'aal', 'aal2')::text;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text;

    -- ------------------------------------------------------------------ A. the importer
    names := array_append(names, 'item key = the name, upper case, single spaces'::text);
    oks := array_append(oks, private.import_key(E'  Doliprane\u00a0 500  mg ') = 'n:DOLIPRANE 500 MG');
    details := array_append(details, private.import_key(E'  Doliprane\u00a0 500  mg '));

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.bgte_match(a, jsonb_build_array(jsonb_build_object('i', 1, 'key', 'n:TEST049 SIROP ANCIEN', 'name', 'test049 sirop ancien', 'cip13', '[]'::jsonb)));
    names := array_append(names, 'an item already in the stock is recognised by its name (no second copy)'::text);
    oks := array_append(oks, j -> 0 ->> 'status' = 'name' and (j -> 0 ->> 'medicine_id')::uuid = m0); details := array_append(details, j::text);

    rows := jsonb_build_array(
      jsonb_build_object('key', 'n:TEST049 SIROP ANCIEN', 'name', 'TEST049 SIROP ANCIEN', 'label', 'TEST049 SIROP ANCIEN', 'medicine_id', m0, 'stock', 4, 'price', 100),
      jsonb_build_object('key', 'n:TEST049 CREME', 'name', 'TEST049 CREME', 'label', 'TEST049 CREME', 'stock', 10, 'pump', 50, 'price', 80,
        'barcodes', jsonb_build_array('6111000049001', '6111000049002'),
        'batches', jsonb_build_array(jsonb_build_object('expires_on', past, 'quantity', 3), jsonb_build_object('expires_on', future, 'quantity', 5))),
      jsonb_build_object('key', 'n:TEST049 SANS PRIX', 'name', 'TEST049 SANS PRIX', 'label', 'TEST049 SANS PRIX', 'stock', 0));
    j := public.bgte_start_sync(a, 't049.xlsx', false, true);
    s1 := (j ->> 'sync_id')::uuid;
    j := public.bgte_sync_chunk(s1, rows, 0);
    perform public.bgte_finish_sync(s1);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'preview: 3 items, nothing written'::text);
    oks := array_append(oks, (j ->> 'private')::int = 2 and (j ->> 'created')::int = 2
      and not exists (select 1 from public.medicines where name = 'TEST049 CREME')
      and (select quantity from public.inventory where pharmacy_id = a and medicine_id = m0) = 1);
    details := array_append(details, (j - 'changes')::text);

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.bgte_start_sync(a, 't049.xlsx', false, false);
    s2 := (j ->> 'sync_id')::uuid;
    j := public.bgte_sync_chunk(s2, rows, 0);
    j2 := public.bgte_sync_chunk(s2, rows, 0);   -- the answer was lost: sent again
    perform set_config('role', 'postgres', true);
    select medicine_id into m1 from private.bgte_links where pharmacy_id = a and bgte_key = 'n:TEST049 CREME';
    select created_n into n from private.bgte_syncs where id = s2;
    names := array_append(names, 'a chunk sent twice is applied once (resume)'::text);
    oks := array_append(oks, (j2 ->> 'created') = (j ->> 'created') and n = 2); details := array_append(details, n::text);
    names := array_append(names, 'every item enters, also without price and with Stock 0'::text);
    select count(*) into n from private.bgte_links l join public.inventory i on i.pharmacy_id = l.pharmacy_id and i.medicine_id = l.medicine_id
      where l.pharmacy_id = a;
    oks := array_append(oks, n = 3); details := array_append(details, n::text);
    select count(*) into n from public.pharmacy_barcodes where pharmacy_id = a and medicine_id = m1;
    names := array_append(names, 'all the barcodes of an item are kept and each one finds it'::text);
    oks := array_append(oks, n = 2 and private.barcode_medicine(a, '6111000049001') = m1 and private.barcode_medicine(a, '6111000049002') = m1);
    details := array_append(details, n::text);
    select count(*), coalesce(sum(quantity), 0) into n, n2 from private.stock_batches where pharmacy_id = a and medicine_id = m1;
    names := array_append(names, 'expiry dates of the file become batches (also a past one), with the purchase price'::text);
    oks := array_append(oks, n = 2 and n2 = 8 and (select bool_and(unit_cost = 50) from private.stock_batches where pharmacy_id = a and medicine_id = m1));
    details := array_append(details, n || ' / ' || n2);
    names := array_append(names, 'the expired boxes are not offered to citizens (10 boxes, 7 sellable)'::text);
    oks := array_append(oks, private.sellable_quantity(a, m1, 10) = 7
      and (select level from public.availability where pharmacy_id = a and medicine_id = m1) = 'available');
    details := array_append(details, private.sellable_quantity(a, m1, 10)::text);

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    begin
      perform public.bgte_sync_chunk(s2, jsonb_build_array(jsonb_build_object('key', 'n:Z', 'name', 'TEST049 Z', 'stock', 2,
        'batches', jsonb_build_array(jsonb_build_object('expires_on', future, 'quantity', 3)))), 1);
      got := 'ok';
    exception when others then got := sqlerrm; end;
    names := array_append(names, 'more dated boxes than the stock: refused'::text);
    oks := array_append(oks, got = 'invalid_quantity'); details := array_append(details, got);
    perform public.bgte_finish_sync(s2);
    -- A partial file: only one item, what disappeared is kept when asked.
    j := public.bgte_start_sync(a, 'part.csv', false, false);
    s1 := (j ->> 'sync_id')::uuid;
    perform public.bgte_sync_chunk(s1, jsonb_build_array(rows -> 0), 0);
    j := public.bgte_finish_sync(s1, false, false);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'a partial file with « keep the others » zeroes nothing'::text);
    oks := array_append(oks, (j ->> 'zeroed')::int = 0 and (select quantity from public.inventory where pharmacy_id = a and medicine_id = m1) = 10);
    details := array_append(details, j::text);

    -- ------------------------------------------------------------------ B. optional dates, sales log
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.add_stock_batch(a, m0, 6, null, null, null, 42);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'boxes received without a date: undated, the purchase price is kept'::text);
    oks := array_append(oks, (j ->> 'quantity')::int = 10 and not exists (select 1 from private.stock_batches where pharmacy_id = a and medicine_id = m0)
      and (select unit_cost from private.inventory_costs where pharmacy_id = a and medicine_id = m0) = 42);
    details := array_append(details, j::text);

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.add_medicine(a, 'TEST049 NOUVEAU SANS DATE', null, null, null, 5, 90, null, null, 60);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'a medicine added without a date keeps its purchase price'::text);
    oks := array_append(oks, (select unit_cost from private.inventory_costs where pharmacy_id = a and medicine_id = (j ->> 'id')::uuid) = 60);
    details := array_append(details, j::text);

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    perform public.date_stock_boxes(a, m0, 4, future);
    begin perform public.date_stock_boxes(a, m0, 7, future); got := 'ok'; exception when others then got := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'undated boxes are dated later (by a worker), never more than the undated ones'::text);
    oks := array_append(oks, got = 'invalid_quantity' and (select quantity from private.stock_batches where pharmacy_id = a and medicine_id = m0) = 4
      and (select quantity from public.inventory where pharmacy_id = a and medicine_id = m0) = 10);
    details := array_append(details, got);

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_medicine(p_pharmacy_id => a, p_quantity => 1, p_medicine_id => m0);
    select s.sale_id, s.expires_on into s1, d from public.sale_expiries(a,
      array(select t.sale_id from public.pharmacy_transactions(a, (now() - interval '1 day')::date, now()::date) t)) s limit 1;
    names := array_append(names, 'the sales log knows the expiry date of the box sold'::text);
    oks := array_append(oks, d = future); details := array_append(details, coalesce(d::text, 'null'));

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    select count(*) into n from public.stock_costs(a);
    perform set_config('request.jwt.claims', as_w, true);
    select count(*) into n2 from public.stock_costs(a);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'purchase prices of the stock: the owner reads them, a worker gets nothing'::text);
    oks := array_append(oks, n > 0 and n2 = 0); details := array_append(details, n || ' / ' || n2);
    perform set_config('role', 'authenticated', true);

    -- ------------------------------------------------------------------ C. registry: approve all, empty
    perform set_config('request.jwt.claims', as_adm, true);
    rel := public.start_registry_release('Test 049', current_date, 't049.csv', 3);
    perform public.upload_registry_lines(rel, jsonb_build_array(
      jsonb_build_object('n', '1', 'nom', 'TEST049REG ALPHA', 'dci', 'alpha', 'forme', 'Cp B/10', 'titulaire', 'Lab', 'source', 'x', 'prix_public_mru', '120'),
      jsonb_build_object('n', '2', 'nom', 'TEST049REG SANSPRIX', 'dci', 'beta', 'forme', 'Cp B/10', 'titulaire', 'Lab', 'source', 'x', 'prix_public_mru', ''),
      jsonb_build_object('n', '3', 'nom', 'TEST049REG ALPHA', 'dci', 'alpha', 'forme', 'Cp B/10', 'titulaire', 'Lab', 'source', 'x', 'prix_public_mru', '130')));
    perform public.approve_all_registry(rel);
    perform set_config('role', 'postgres', true);
    select id into mreg from public.medicines where name = 'TEST049REG ALPHA';
    select id into mfree from public.medicines where name = 'TEST049REG SANSPRIX';
    names := array_append(names, 'approve all: a line without a price is accepted, two prices for one medicine keep one'::text);
    oks := array_append(oks, mreg is not null and mfree is not null and (select official_price is null and verified from public.medicines where id = mfree)
      and (select count(*) from public.medicines where name = 'TEST049REG ALPHA') = 1);
    details := array_append(details, concat_ws(' / ', mreg, mfree));

    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, mreg, 9, 150);
    insert into private.stock_batches (pharmacy_id, medicine_id, quantity, expires_on) values (a, mreg, 2, future);
    update public.medicines set barcode = '6111000049999' where id = mreg;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.clear_registry('DELETE'); got := 'ok'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_adm, true);
    begin perform public.clear_registry('oui'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'emptying the registry: supervisor only, with the confirmation word'::text);
    oks := array_append(oks, got = 'not_admin / confirmation_required'); details := array_append(details, got);
    j := public.clear_registry('DELETE');
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'a stocked registry medicine becomes a pharmacy product: same quantity, price, batches, barcode'::text);
    oks := array_append(oks, (select not verified and official_price is null and registry_status is null and hidden_at is null from public.medicines where id = mreg)
      and (select quantity = 9 and sale_price = 150 from public.inventory where pharmacy_id = a and medicine_id = mreg)
      and (select quantity from private.stock_batches where pharmacy_id = a and medicine_id = mreg) = 2
      and exists (select 1 from private.private_products where medicine_id = mreg)
      and private.barcode_medicine(a, '6111000049999') = mreg);
    details := array_append(details, j::text);
    names := array_append(names, 'the unused registry medicines and the editions are gone'::text);
    oks := array_append(oks, not exists (select 1 from public.medicines where id = mfree or registry_status is not null)
      and not exists (select 1 from public.registry_releases));
    details := array_append(details, j::text);

    -- ------------------------------------------------------------------ D. account deletion
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.delete_my_account('حذف'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the primary owner cannot delete the account'::text);
    oks := array_append(oks, got = 'owner_must_transfer'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.delete_my_account('oui'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'without the word: refused'::text);
    oks := array_append(oks, got = 'confirmation_required'); details := array_append(details, got);
    perform public.delete_my_account('حذف');
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.sales where pharmacy_id = a and sold_by is null;
    names := array_append(names, 'worker deleted: account and membership gone, the sale stays in the log without a name'::text);
    oks := array_append(oks, n = 1 and not exists (select 1 from auth.users where id = w)
      and not exists (select 1 from public.pharmacy_members where user_id = w));
    details := array_append(details, n::text);

    insert into public.reservations (code, user_id, pharmacy_id, medicine_id, quantity, customer_name, customer_phone)
    values ('DW-T049', c, a, m0, 1, 'Client 049', '+22222000000');
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_c, true);
    perform public.delete_my_account('SUPPRIMER');
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'citizen deleted: the reservations are deleted'::text);
    oks := array_append(oks, not exists (select 1 from public.reservations where code = 'DW-T049') and not exists (select 1 from auth.users where id = c));
    details := array_append(details, 'ok');

    names := array_append(names, 'new private table has RLS and no client access; anon cannot call the new functions'::text);
    oks := array_append(oks, (select relrowsecurity from pg_class where oid = 'private.import_chunks'::regclass)
      and not has_table_privilege('authenticated', 'private.import_chunks', 'select')
      and not has_function_privilege('anon', 'public.delete_my_account(text)', 'execute')
      and not has_function_privilege('anon', 'public.clear_registry(text,uuid)', 'execute')
      and not has_function_privilege('anon', 'public.approve_all_registry(uuid)', 'execute'));
    details := array_append(details, 'privileges');

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
      oks := array_append(oks, false);
      details := array_append(details, format('SQLSTATE %s: %s (after: %s)', sqlstate, sqlerrm,
        coalesce(names[array_length(names, 1)], 'setup')));
    end if;
  end;

  perform set_config('role', 'postgres', true);
  return query
    select t.t_name, case when t.t_ok then 'نجح' else 'فشل' end, t.t_detail
    from unnest(names, oks, details) as t(t_name, t_ok, t_detail);
end;
$fn$;

select * from pg_temp.test_049();
