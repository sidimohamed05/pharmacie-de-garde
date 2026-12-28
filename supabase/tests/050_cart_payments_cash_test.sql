-- Dawaï — test of 050_cart_payments_cash. Paste into the SQL Editor (after 050) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_050()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid();     -- owner
  w uuid := gen_random_uuid();     -- worker
  v uuid := gen_random_uuid();     -- viewer
  x uuid := gen_random_uuid();     -- stranger
  as_o text; as_w text; as_v text; as_x text;
  a uuid; m1 uuid; m2 uuid; m3 uuid; m4 uuid; mp uuid;
  k1 uuid := gen_random_uuid(); k2 uuid := gen_random_uuid(); k3 uuid := gen_random_uuid(); k4 uuid := gen_random_uuid();
  ck uuid := gen_random_uuid();
  j jsonb; j2 jsonb; rows jsonb; got text; n int; q numeric; s1 uuid; s2 uuid; res uuid;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
  d_old date := (now() + interval '200 days')::date; d_new date := (now() + interval '500 days')::date;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't050.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 050"}'),
      (w, 't050.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 050"}'),
      (v, 't050.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 050","account_kind":"viewer"}'),
      (x, 't050.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 050"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 050', 'ksar', o) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, o, 'owner', 'active'), (a, w, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days' where pharmacy_id = a;
    insert into public.medicines (name, verified) values ('TEST050 A', true) returning id into m1;
    insert into public.medicines (name, verified) values ('TEST050 B', true) returning id into m2;
    insert into public.medicines (name, verified) values ('TEST050 C SANS PRIX', true) returning id into m3;
    insert into public.medicines (name, verified, proposed_by) values ('TEST050 D IMPORT', false, a) returning id into m4;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, m1, 20, 100), (a, m2, 10, 250), (a, m3, 5, null);
    insert into private.stock_batches (pharmacy_id, medicine_id, quantity, expires_on, unit_cost) values (a, m1, 20, d_old, 60);
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;

    -- ------------------------------------------------------------------ A. settings
    step := 'settings';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    j := public.get_sale_settings(a);
    names := array_append(names, 'default: a worker may not change prices; only cash is accepted'::text);
    oks := array_append(oks, not (j ->> 'can_edit_price')::boolean and jsonb_array_length(j -> 'methods') = 6
      and (select count(*) from jsonb_array_elements(j -> 'methods') e where (e.value ->> 'enabled')::boolean) = 1);
    details := array_append(details, j ->> 'can_edit_price');
    begin perform public.set_sale_settings(a, true, 100, null); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a worker cannot change the settings'::text);
    oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    perform public.set_sale_settings(a, false, 0, '[{"code":"bankily","enabled":true,"merchant_code":" 12345 "}]');
    perform set_config('request.jwt.claims', as_w, true);
    j := public.get_sale_settings(a);
    names := array_append(names, 'the seller sees the merchant code of an accepted method'::text);
    oks := array_append(oks, exists (select 1 from jsonb_array_elements(j -> 'methods') e
      where e.value ->> 'code' = 'bankily' and (e.value ->> 'enabled')::boolean and e.value ->> 'merchant_code' = '12345'));
    details := array_append(details, 'bankily');

    -- ------------------------------------------------------------------ B. the cart
    step := 'cart';
    rows := jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 2), jsonb_build_object('medicine_id', m2, 'quantity', 1));
    j := public.sell_cart(a, k1, rows, 0, '[{"method":"cash","amount":450}]', 500);
    j2 := public.sell_cart(a, k1, rows, 0, '[{"method":"cash","amount":450}]', 500);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'two medicines in one sale: total 450, change 50'::text);
    oks := array_append(oks, (j ->> 'total')::numeric = 450 and (j ->> 'change')::numeric = 50); details := array_append(details, j::text);
    names := array_append(names, 'the same ticket sent twice is recorded once'::text);
    select count(*) into n from private.sales where cart_id = k1;
    oks := array_append(oks, (j2 ->> 'replayed')::boolean and n = 2 and (j2 ->> 'change')::numeric = 50
      and (select quantity from public.inventory where pharmacy_id = a and medicine_id = m1) = 18);
    details := array_append(details, n::text);
    names := array_append(names, 'each line keeps its registered price, its cost and its expiry date'::text);
    oks := array_append(oks, exists (select 1 from private.sales where cart_id = k1 and medicine_id = m1
        and list_price = 100 and unit_price = 100 and amount = 200 and discount = 0 and unit_cost = 60 and expires_on = d_old and price_by is null)
      and exists (select 1 from private.sales where cart_id = k1 and medicine_id = m2 and expires_on is null));
    details := array_append(details, 'lines');

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.sell_cart(a, k2, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1, 'unit_price', 90)), 0,
      '[{"method":"cash","amount":90}]'); raise exception 'accepted'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker without the right: another price accepted (074)'::text);
    oks := array_append(oks, got = 'accepted'); details := array_append(details, got);
    begin perform public.sell_cart(a, k2, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 10,
      '[{"method":"cash","amount":90}]'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker without the right: a discount on the total refused'::text);
    oks := array_append(oks, got = 'price_not_allowed'); details := array_append(details, got);
    begin perform public.sell_cart(a, k2, jsonb_build_array(jsonb_build_object('medicine_id', m3, 'quantity', 1)), 0,
      '[{"method":"cash","amount":10}]'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a medicine without a price asks for one'::text);
    oks := array_append(oks, got = 'price_required'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    perform public.set_sale_settings(a, true, 10, null);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.sell_cart(a, k2, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 20,
      '[{"method":"cash","amount":80}]'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker limited to 10 %: 20 % refused'::text);
    oks := array_append(oks, got = 'discount_too_high'); details := array_append(details, got);
    begin perform public.sell_cart(a, k2, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1, 'unit_price', 120)), 0,
      '[{"method":"cash","amount":120}]'); raise exception 'accepted'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker: above the registered price accepted (074)'::text);
    oks := array_append(oks, got = 'accepted'); details := array_append(details, got);
    begin perform public.sell_cart(a, k2, rows, 0, '[{"method":"cash","amount":400}]'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'payments must add up to the total'::text);
    oks := array_append(oks, got = 'payment_mismatch'); details := array_append(details, got);
    begin perform public.sell_cart(a, k2, rows, 0, '[{"method":"sedad","amount":450}]'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a method the pharmacy does not accept is refused'::text);
    oks := array_append(oks, got = 'method_not_enabled'); details := array_append(details, got);
    begin perform public.sell_cart(a, k2, jsonb_build_array(jsonb_build_object('medicine_id', m2, 'quantity', 99)), 0,
      '[{"method":"cash","amount":1}]'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'not enough boxes: refused'::text);
    oks := array_append(oks, got = 'insufficient_stock'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'a refused sale writes nothing (stock, ticket, price)'::text);
    oks := array_append(oks, not exists (select 1 from private.sale_tickets where id = k2)
      and (select quantity from public.inventory where pharmacy_id = a and medicine_id = m1) = 18
      and (select sale_price from public.inventory where pharmacy_id = a and medicine_id = m3) is null);
    details := array_append(details, 'rollback');

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    select count(*), coalesce(sum(c.quantity), 0) into n, q from public.sell_catalog(a) c;
    names := array_append(names, 'the selling list: every stocked medicine with price, boxes and barcodes'::text);
    oks := array_append(oks, n = 3 and q = 32); details := array_append(details, n || ' / ' || q);
    perform set_config('role', 'postgres', true);

    -- Mixed payment, a new price, 10 %: list 200 + 250 + 2 x 50 = 550, paid 500.
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    j := public.sell_cart(a, k2, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 2, 'unit_price', 90),
        jsonb_build_object('medicine_id', m2, 'quantity', 1), jsonb_build_object('medicine_id', m3, 'quantity', 2, 'unit_price', 50)),
      30, '[{"method":"cash","amount":300},{"method":"bankily","amount":200,"reference":"TX-1"}]');
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'mixed payment with a line price and a discount on the total'::text);
    oks := array_append(oks, (j ->> 'total')::numeric = 500 and (select sum(amount) from private.sales where cart_id = k2) = 500
      and (select sum(discount) from private.sales where cart_id = k2) = 50
      and (select sum(cart_discount) from private.sales where cart_id = k2) = 30
      and (select bool_and(price_by = w) from private.sales where cart_id = k2)
      and (select count(*) from private.sale_payments where ticket_id = k2) = 2);
    details := array_append(details, (select string_agg(amount::text, ' + ' order by amount) from private.sales where cart_id = k2));
    names := array_append(names, 'the price typed for a medicine without one is kept; the others are unchanged'::text);
    oks := array_append(oks, (select sale_price from public.inventory where pharmacy_id = a and medicine_id = m3) = 50
      and (select sale_price from public.inventory where pharmacy_id = a and medicine_id = m1) = 100);
    details := array_append(details, 'inventory');
    select coalesce(sum(revenue), 0) into q from private.sales_daily where pharmacy_id = a and day = today;
    names := array_append(names, 'statistics count what was paid (450 + 500)'::text);
    oks := array_append(oks, q = 950); details := array_append(details, q::text);

    -- ------------------------------------------------------------------ C. who may, offline
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.sell_cart(a, k3, rows, 0, '[{"method":"cash","amount":450}]'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a viewer cannot sell'::text);
    oks := array_append(oks, got = 'viewer_read_only'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.sale_tickets(a, today, today); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a stranger reads nothing'::text);
    oks := array_append(oks, got = 'not_member'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.sell_cart(a, k3, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0,
      '[{"method":"cash","amount":100}]', null, now() - interval '1 day');
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'a sale made offline keeps the hour it was made'::text);
    oks := array_append(oks, (select sold_at from private.sale_tickets where id = k3) < now() - interval '23 hours'
      and (select sold_at from private.sales where cart_id = k3) < now() - interval '23 hours');
    details := array_append(details, 'sold_at');

    -- A sale of the older app: its own cash ticket.
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_medicine(a, null, 1, m2);
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.sales s join private.sale_payments p on p.ticket_id = s.cart_id
      where s.pharmacy_id = a and s.medicine_id = m2 and p.method = 'cash' and p.amount = 250 and s.cart_id not in (k1, k2);
    names := array_append(names, 'sell_medicine (older app) makes a cash ticket'::text);
    oks := array_append(oks, n = 1); details := array_append(details, n::text);

    -- ------------------------------------------------------------------ D. log, totals, closing
    step := 'log';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.sale_tickets(a, today - 1, today);
    names := array_append(names, 'owner: 4 tickets with their lines, payments and cost'::text);
    oks := array_append(oks, (j ->> 'total_count')::int = 4 and exists (select 1 from jsonb_array_elements(j -> 'tickets') t
      where (t.value ->> 'id')::uuid = k2 and jsonb_array_length(t.value -> 'lines') = 3 and jsonb_array_length(t.value -> 'payments') = 2
        and (t.value ->> 'discount')::numeric = 50
        and exists (select 1 from jsonb_array_elements(t.value -> 'lines') l where l.value ->> 'unit_cost' is not null)));
    details := array_append(details, j ->> 'total_count');
    perform set_config('request.jwt.claims', as_w, true);
    j := public.sale_tickets(a, today - 1, today);
    names := array_append(names, 'worker: only his 3 tickets, never a purchase price or a profit'::text);
    oks := array_append(oks, (j ->> 'total_count')::int = 3 and not exists (
      select 1 from jsonb_array_elements(j -> 'tickets') t, jsonb_array_elements(t.value -> 'lines') l
      where l.value ->> 'unit_cost' is not null or l.value ->> 'profit' is not null));
    details := array_append(details, j ->> 'total_count');
    j := public.sale_tickets(a, today - 1, today, null, 'SANS PRIX');
    names := array_append(names, 'search by medicine: the whole ticket that has it'::text);
    oks := array_append(oks, (j ->> 'total_count')::int = 1 and jsonb_array_length(j -> 'tickets' -> 0 -> 'lines') = 3);
    details := array_append(details, j ->> 'total_count');
    perform set_config('request.jwt.claims', as_v, true);
    j := public.payment_summary(a, today, today);
    names := array_append(names, 'viewer reads today: cash 1000, bankily 200, 3 operations, discounts 50'::text);
    oks := array_append(oks, (j ->> 'total')::numeric = 1200 and (j ->> 'operations')::int = 3 and (j ->> 'discounts')::numeric = 50
      and exists (select 1 from jsonb_array_elements(j -> 'methods') m where m.value ->> 'method' = 'cash' and (m.value ->> 'amount')::numeric = 1000)
      and exists (select 1 from jsonb_array_elements(j -> 'methods') m where m.value ->> 'method' = 'bankily' and (m.value ->> 'amount')::numeric = 200));
    details := array_append(details, (j -> 'methods')::text);
    j := public.payment_summary(a, today - 1, today, 'month');
    names := array_append(names, 'by month: the same money grouped'::text);
    oks := array_append(oks, (j ->> 'total')::numeric = 1300 and jsonb_array_length(j -> 'periods') between 1 and 2);
    details := array_append(details, j ->> 'total');
    begin perform public.close_cash(a, today, '[{"method":"cash","counted":1000},{"method":"bankily","counted":200}]'); got := 'ok';
    exception when others then got := sqlerrm; end;
    names := array_append(names, 'a viewer cannot close the till'::text);
    oks := array_append(oks, got = 'viewer_read_only'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_w, true);
    j := public.cash_day(a, today);
    names := array_append(names, 'worker: the till expects his own sales only (cash 1000, bankily 200)'::text);
    oks := array_append(oks, (j ->> 'own_only')::boolean and jsonb_array_length(j -> 'expected') = 2);
    details := array_append(details, (j -> 'expected')::text);
    begin perform public.close_cash(a, today, '[{"method":"bankily","counted":200}]'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'closing without the expected cash is refused'::text);
    oks := array_append(oks, got = 'invalid_closing'); details := array_append(details, got);
    perform public.close_cash(a, today, '[{"method":"cash","counted":990},{"method":"bankily","counted":200}]', 'manque 10', ck);
    perform public.close_cash(a, today, '[{"method":"cash","counted":990},{"method":"bankily","counted":200}]', 'manque 10', ck);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.cash_day(a, today);
    names := array_append(names, 'the difference is recorded once (-10) and the owner reads it'::text);
    oks := array_append(oks, jsonb_array_length(j -> 'closes') = 1
      and exists (select 1 from jsonb_array_elements(j -> 'closes' -> 0 -> 'lines') l
                  where l.value ->> 'method' = 'cash' and (l.value ->> 'difference')::numeric = -10));
    details := array_append(details, (j -> 'closes' -> 0 -> 'lines')::text);

    -- ------------------------------------------------------------------ E. undo of an import
    step := 'import';
    perform set_config('role', 'postgres', true);
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, m4, 8, 70);
    insert into private.stock_batches (pharmacy_id, medicine_id, quantity, expires_on, created_at)
    values (a, m4, 8, d_old, now() - interval '1 minute');
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    rows := jsonb_build_array(
      jsonb_build_object('key', 'n:TEST050 D IMPORT', 'name', 'TEST050 D IMPORT', 'label', 'TEST050 D IMPORT', 'medicine_id', m4,
        'stock', 30, 'price', 75, 'batches', jsonb_build_array(jsonb_build_object('expires_on', d_new, 'quantity', 30))),
      jsonb_build_object('key', 'n:TEST050 NOUVEAU', 'name', 'TEST050 NOUVEAU', 'label', 'TEST050 NOUVEAU', 'stock', 9, 'price', 40,
        'barcodes', jsonb_build_array('6111000050001')),
      jsonb_build_object('key', 'n:TEST050 VENDU', 'name', 'TEST050 VENDU', 'label', 'TEST050 VENDU', 'stock', 6, 'price', 20));
    s1 := (public.bgte_start_sync(a, 't050.xlsx', false, false) ->> 'sync_id')::uuid;
    perform public.bgte_sync_chunk(s1, rows, 0);
    perform public.bgte_finish_sync(s1, false, false);
    perform set_config('role', 'postgres', true);
    select medicine_id into mp from private.bgte_links where pharmacy_id = a and bgte_key = 'n:TEST050 VENDU';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    -- After the upload: 2 boxes of D and 1 of the new « VENDU » are sold.
    perform public.sell_cart(a, k4, jsonb_build_array(jsonb_build_object('medicine_id', m4, 'quantity', 2),
      jsonb_build_object('medicine_id', mp, 'quantity', 1)), 0, '[{"method":"cash","amount":170}]');
    j := public.last_import(a);
    names := array_append(names, 'the owner sees the last upload and may undo it'::text);
    oks := array_append(oks, (j ->> 'sync_id')::uuid = s1 and (j ->> 'can_undo')::boolean); details := array_append(details, j::text);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.undo_last_import(a, s1); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a worker cannot undo'::text);
    oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.undo_last_import(a, s1);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'undo: 1 removed, 1 restored, 1 sold item kept'::text);
    oks := array_append(oks, (j ->> 'removed')::int = 1 and (j ->> 'restored')::int = 1 and (j ->> 'kept')::int = 1);
    details := array_append(details, j::text);
    names := array_append(names, 'quantity and price back, the sale since kept (8 - 2 = 6, price 70)'::text);
    oks := array_append(oks, (select quantity = 6 and sale_price = 70 from public.inventory where pharmacy_id = a and medicine_id = m4));
    details := array_append(details, (select quantity || ' @ ' || sale_price from public.inventory where pharmacy_id = a and medicine_id = m4));
    names := array_append(names, 'the previous expiry date is back, never more dated boxes than boxes'::text);
    oks := array_append(oks, (select count(*) = 1 and sum(quantity) = 6 and min(expires_on) = d_old
                              from private.stock_batches where pharmacy_id = a and medicine_id = m4));
    details := array_append(details, (select string_agg(quantity || ' ' || expires_on, ', ') from private.stock_batches where pharmacy_id = a and medicine_id = m4));
    names := array_append(names, 'the item created and not sold is gone (stock, barcode, product)'::text);
    oks := array_append(oks, not exists (select 1 from public.medicines where name = 'TEST050 NOUVEAU')
      and not exists (select 1 from public.pharmacy_barcodes where pharmacy_id = a and barcode = '6111000050001'));
    details := array_append(details, 'removed');
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.undo_last_import(a, s1); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'an upload is undone once'::text);
    oks := array_append(oks, got = 'already_undone'); details := array_append(details, got);
    s2 := (public.bgte_start_sync(a, 'old.csv', false, false) ->> 'sync_id')::uuid;
    perform public.bgte_sync_chunk(s2, jsonb_build_array(rows -> 0), 0);
    perform public.bgte_finish_sync(s2, false, false);
    perform set_config('role', 'postgres', true);
    update private.bgte_syncs set started_at = now() - interval '25 hours' where id = s2;
    update private.bgte_syncs set started_at = now() - interval '26 hours' where id = s1;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.undo_last_import(a, s2); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'after 24 hours: refused'::text);
    oks := array_append(oks, got = 'undo_expired'); details := array_append(details, got);

    -- ------------------------------------------------------------------ F. privileges
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'new tables: RLS on, no client privilege; anon cannot call the new functions'::text);
    oks := array_append(oks,
      (select bool_and(c.relrowsecurity and not has_table_privilege('authenticated', c.oid, 'select')
                       and not has_table_privilege('anon', c.oid, 'select'))
       from pg_class c join pg_namespace ns on ns.oid = c.relnamespace
       where ns.nspname = 'private' and c.relname in ('payment_methods', 'sale_settings', 'pharmacy_payment_methods', 'sale_tickets',
                                                      'sale_payments', 'cash_closes', 'cash_close_lines', 'import_undo_batches'))
      and not has_function_privilege('anon', 'public.sell_cart(uuid,uuid,jsonb,numeric,jsonb,numeric,timestamptz)', 'execute')
      and not has_function_privilege('anon', 'public.undo_last_import(uuid,uuid)', 'execute')
      and not has_function_privilege('authenticated', 'private.sell_cart(uuid,uuid,jsonb,numeric,jsonb,numeric,timestamptz)', 'execute'));
    details := array_append(details, 'privileges');

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
      oks := array_append(oks, false);
      details := array_append(details, format('SQLSTATE %s: %s (step: %s, after: %s)', sqlstate, sqlerrm, step,
        coalesce(names[array_length(names, 1) - 1], 'setup')));
    end if;
  end;

  perform set_config('role', 'postgres', true);
  return query
    select t.t_name, case when t.t_ok then 'نجح' else 'فشل' end, t.t_detail
    from unnest(names, oks, details) as t(t_name, t_ok, t_detail);
end;
$fn$;

select * from pg_temp.test_050();
