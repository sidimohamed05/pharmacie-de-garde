-- Dawaï — test of 067_returns_and_cancellations. Paste into the SQL Editor (after 067) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_067()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid(); w uuid := gen_random_uuid(); v uuid := gen_random_uuid(); x uuid := gen_random_uuid(); c uuid := gen_random_uuid();
  as_o text; as_w text; as_v text; as_x text;
  a uuid; s1 uuid; m1 uuid; m2 uuid; m3 uuid; cust uuid;
  i1 uuid := gen_random_uuid(); i2 uuid := gen_random_uuid(); i3 uuid := gen_random_uuid();
  t1 uuid := gen_random_uuid(); t2 uuid := gen_random_uuid(); t3 uuid; t4 uuid; t5 uuid; t6 uuid; t7 uuid; t8 uuid; res uuid;
  k uuid := gen_random_uuid();
  l1 uuid; j jsonb; got text; n int; q numeric; q2 numeric;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
  e1 date; e2 date;
begin
  e1 := today + 100;
  e2 := today + 200;
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't067.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"O 067"}'),
      (w, 't067.w@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W 067"}'),
      (v, 't067.v@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"V 067","account_kind":"viewer"}'),
      (x, 't067.x@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"X 067"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 067', 'ksar', o, 18.1, -15.97) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, o, 'owner', 'active'), (a, w, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    insert into public.medicines (name, form, verified) values ('TESTRETOUR UN', null, true) returning id into m1;
    insert into public.medicines (name, form, verified) values ('TESTRETOUR DEUX', null, true) returning id into m2;
    insert into public.medicines (name, form, verified) values ('TESTRETOUR TROIS', null, true) returning id into m3;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    s1 := public.save_supplier(a, null, 'ZZZ FOURNISSEUR 067');
    -- A cash invoice: two dated batches of the first item (50 and 60 a box), boxes without a date of the second.
    perform public.save_purchase_draft(a, jsonb_build_object('id', i1, 'supplier_id', s1, 'ref', 'R-1', 'date', today, 'terms', 'cash',
      'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m1, 'quantity', 5, 'cost_total', 250, 'sale_price', 100, 'expires_on', e1, 'batch_no', 'A'),
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m1, 'quantity', 5, 'cost_total', 300, 'sale_price', 100, 'expires_on', e2, 'batch_no', 'B'),
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m2, 'quantity', 10, 'cost_total', 200, 'sale_price', 40))));
    perform public.approve_purchase(a, i1, 1, 'cash');

    step := 'partial return';
    perform public.sell_cart(a, t1, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 7),
                                                      jsonb_build_object('medicine_id', m2, 'quantity', 2)), 30,
                             '[{"method":"cash","amount":750}]');
    select (l ->> 'sale_id')::uuid into l1 from jsonb_array_elements(public.sale_tickets(a, today, today) -> 'tickets' -> 0 -> 'lines') l
    where (l ->> 'medicine_id')::uuid = m1;
    begin perform public.return_sale(a, gen_random_uuid(), t1, jsonb_build_array(jsonb_build_object('sale_id', l1, 'quantity', 8)));
          got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'more than was sold is refused'::text); oks := array_append(oks, got = 'invalid_quantity'); details := array_append(details, got);
    j := public.return_sale(a, k, t1, jsonb_build_array(jsonb_build_object('sale_id', l1, 'quantity', 3)), 'changed_mind');
    names := array_append(names, '3 of 7 boxes: what was paid for them (288.46), in cash'::text);
    oks := array_append(oks, (j ->> 'total')::numeric = 288.46 and j -> 'refunds' -> 0 ->> 'method' = 'cash'); details := array_append(details, j::text);
    perform set_config('role', 'postgres', true);
    got := (select string_agg(batch_no || ':' || quantity, ',' order by batch_no) from private.stock_batches where pharmacy_id = a and medicine_id = m1);
    n := (select quantity from public.inventory where pharmacy_id = a and medicine_id = m1);
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'the boxes go back to the batches they left, last taken first'::text);
    oks := array_append(oks, got = 'A:1,B:5' and n = 6); details := array_append(details, got || ' / ' || n);
    j := public.return_sale(a, k, t1, jsonb_build_array(jsonb_build_object('sale_id', l1, 'quantity', 3)), 'changed_mind');
    names := array_append(names, 'sent twice, returned once'::text);
    oks := array_append(oks, (j ->> 'replayed')::boolean and (select quantity from public.inventory where pharmacy_id = a and medicine_id = m1) = 6);
    details := array_append(details, j::text);
    begin perform public.change_sale_payments(a, t1, '[{"method":"cash","amount":750}]'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the payment of a returned sale is not rewritten'::text); oks := array_append(oks, got = 'sale_returned'); details := array_append(details, got);
    j := public.sale_tickets(a, today, today) -> 'tickets' -> 0;
    names := array_append(names, 'the log: the sale stays, marked partly returned, with the return under it'::text);
    oks := array_append(oks, j ->> 'returned' = 'partial' and jsonb_array_length(j -> 'returns') = 1 and (j ->> 'total')::numeric = 750
      and (j ->> 'can_return')::boolean);
    details := array_append(details, j::text);

    step := 'cancellation of the rest';
    j := public.return_sale(a, gen_random_uuid(), t1);
    names := array_append(names, 'cancelling the rest gives back exactly the rest'::text);
    oks := array_append(oks, (j ->> 'total')::numeric = 461.54); details := array_append(details, j::text);
    perform set_config('role', 'postgres', true);
    got := (select string_agg(batch_no || ':' || quantity, ',' order by batch_no) from private.stock_batches where pharmacy_id = a and medicine_id = m1);
    n := (select quantity from public.inventory where pharmacy_id = a and medicine_id = m2);
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'everything is back in stock'::text); oks := array_append(oks, got = 'A:5,B:5' and n = 10); details := array_append(details, got || ' / ' || n);
    begin perform public.return_sale(a, gen_random_uuid(), t1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'nothing is returned twice'::text); oks := array_append(oks, got = 'already_returned'); details := array_append(details, got);
    j := public.pharmacy_stats(a, today, today);
    names := array_append(names, 'statistics: net 0, profit 0, returns on their own line'::text);
    oks := array_append(oks, (j -> 'totals' ->> 'revenue')::numeric = 0 and (j -> 'totals' ->> 'boxes')::int = 0
      and (j -> 'profit' ->> 'profit')::numeric = 0 and (j -> 'returns' ->> 'amount')::numeric = 750 and (j -> 'returns' ->> 'count')::int = 2
      and jsonb_array_length(j -> 'top_by_boxes') = 0);
    details := array_append(details, (j -> 'totals')::text || (j -> 'returns')::text || (j -> 'profit')::text);
    j := public.sales_log_totals(a, today, today);
    names := array_append(names, 'log totals: net 0, returns 750, cash 0'::text);
    oks := array_append(oks, (j ->> 'total')::numeric = 0 and (j -> 'returns' ->> 'amount')::numeric = 750
      and (j -> 'methods' -> 0 ->> 'amount')::numeric = 0 and (j ->> 'operations')::int = 1 and (j ->> 'discounts')::numeric = 0);
    details := array_append(details, j::text);
    j := public.cash_day(a, today);
    names := array_append(names, 'till: the sale and its return cancel out (the cash invoice stays)'::text);
    oks := array_append(oks, (j ->> 'returns_total')::numeric = 750 and (j ->> 'returns_cash')::numeric = 750
      and (select (e ->> 'amount')::numeric from jsonb_array_elements(j -> 'expected') e where e ->> 'method' = 'cash') = -750);
    details := array_append(details, j::text);
    select count(*), sum(p.quantity) into n, q from public.pharmacy_sales(a, today, today) p where p.source = 'return';
    names := array_append(names, 'export: the returns are negative lines'::text);
    oks := array_append(oks, n = 3 and q = -9 and (select sum(p.amount) from public.pharmacy_sales(a, today, today) p) = 0);
    details := array_append(details, n || ' / ' || q);

    step := 'another day';
    perform public.sell_cart(a, t2, jsonb_build_array(jsonb_build_object('medicine_id', m2, 'quantity', 2)), 0,
                             '[{"method":"cash","amount":80}]', null, now() - interval '2 days');
    perform public.return_sale(a, gen_random_uuid(), t2);
    j := public.pharmacy_stats(a, today - 2, today - 2);
    q := (j -> 'totals' ->> 'revenue')::numeric;
    q2 := (public.pharmacy_stats(a, today, today) -> 'totals' ->> 'revenue')::numeric;
    names := array_append(names, 'deducted the day of the return, not the day of the sale'::text);
    oks := array_append(oks, q = 80 and q2 = -80); details := array_append(details, q || ' / ' || q2);
    j := public.sale_tickets(a, today, today);
    names := array_append(names, 'today''s log shows the older sale given back today'::text);
    oks := array_append(oks, exists (select 1 from jsonb_array_elements(j -> 'tickets') e where (e ->> 'id')::uuid = t2 and e ->> 'returned' = 'full'));
    details := array_append(details, j ->> 'total_count');

    step := 'credit';
    cust := public.save_customer(a, null, 'Client 067');
    t3 := gen_random_uuid();
    perform public.sell_cart(a, t3, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1),
                                                      jsonb_build_object('medicine_id', m2, 'quantity', 1)), 0,
      jsonb_build_array(jsonb_build_object('method', 'credit', 'amount', 100, 'customer_id', cust),
                        jsonb_build_object('method', 'cash', 'amount', 40)));
    j := public.return_sale(a, gen_random_uuid(), t3);
    q := (public.customer_statement(a, cust) ->> 'balance')::numeric;
    names := array_append(names, 'a sale on credit lowers the debt first (100), the rest in cash (40)'::text);
    oks := array_append(oks, q = 0 and exists (select 1 from jsonb_array_elements(j -> 'refunds') e where e ->> 'method' = 'credit' and (e ->> 'amount')::numeric = 100)
      and exists (select 1 from jsonb_array_elements(j -> 'refunds') e where e ->> 'method' = 'cash' and (e ->> 'amount')::numeric = 40));
    details := array_append(details, j::text || ' balance ' || q);
    names := array_append(names, 'the customer statement and the money journal have the return'::text);
    oks := array_append(oks, exists (select 1 from jsonb_array_elements(public.customer_statement(a, cust) -> 'rows') e where e ->> 'kind' = 'return')
      and exists (select 1 from jsonb_array_elements(public.party_transactions(a) -> 'rows') e where e ->> 'kind' = 'return' and e ->> 'side' = 'customer'));
    details := array_append(details, (public.customer_statement(a, cust) -> 'rows')::text);
    t4 := gen_random_uuid();
    perform public.sell_cart(a, t4, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0,
      jsonb_build_array(jsonb_build_object('method', 'credit', 'amount', 100, 'customer_id', cust)));
    perform public.pay_customer(a, gen_random_uuid(), cust, 100, 'cash');
    j := public.return_sale(a, gen_random_uuid(), t4);
    names := array_append(names, 'a debt already paid: the money is given back, the balance stays 0'::text);
    oks := array_append(oks, j -> 'refunds' -> 0 ->> 'method' = 'cash' and (public.customer_statement(a, cust) ->> 'balance')::numeric = 0);
    details := array_append(details, j::text);

    step := 'permissions';
    t5 := gen_random_uuid();
    perform public.sell_cart(a, t5, jsonb_build_array(jsonb_build_object('medicine_id', m2, 'quantity', 1)), 0, '[{"method":"cash","amount":40}]');
    perform set_config('request.jwt.claims', as_w, true);
    t6 := gen_random_uuid();
    perform public.sell_cart(a, t6, jsonb_build_array(jsonb_build_object('medicine_id', m2, 'quantity', 1)), 0, '[{"method":"cash","amount":40}]');
    begin perform public.return_sale(a, gen_random_uuid(), t6); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a worker may not return unless allowed'::text); oks := array_append(oks, got = 'return_not_allowed'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    perform public.set_return_settings(a, true, 24);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.return_sale(a, gen_random_uuid(), t5); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.set_return_settings(a, true, 700); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    names := array_append(names, 'allowed: not another seller''s sale, nor the setting'::text);
    oks := array_append(oks, got = 'not_your_sale not_owner'); details := array_append(details, got);
    t7 := gen_random_uuid();
    perform public.sell_cart(a, t7, jsonb_build_array(jsonb_build_object('medicine_id', m2, 'quantity', 1)), 0,
                             '[{"method":"cash","amount":40}]', null, now() - interval '3 days');
    begin perform public.return_sale(a, gen_random_uuid(), t7); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'after the delay: too late'::text); oks := array_append(oks, got = 'return_too_late'); details := array_append(details, got);
    perform public.return_sale(a, gen_random_uuid(), t6);
    names := array_append(names, 'his own recent sale: accepted'::text);
    oks := array_append(oks, (public.sale_tickets(a, today, today, null, null, 200) -> 'tickets') @> jsonb_build_array(jsonb_build_object('id', t6, 'returned', 'full')));
    details := array_append(details, t6::text);
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.return_sale(a, gen_random_uuid(), t5); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.return_sale(a, gen_random_uuid(), t5); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    names := array_append(names, 'the viewer and a stranger: nothing'::text);
    oks := array_append(oks, got = 'viewer_read_only not_member'); details := array_append(details, got);

    step := 'closed day';
    perform set_config('request.jwt.claims', as_o, true);
    perform public.close_cash(a, today, '[{"method":"cash","counted":0}]');
    perform set_config('request.jwt.claims', as_w, true);
    t8 := gen_random_uuid();
    perform public.sell_cart(a, t8, jsonb_build_array(jsonb_build_object('medicine_id', m2, 'quantity', 1)), 0, '[{"method":"cash","amount":40}]');
    begin perform public.return_sale(a, gen_random_uuid(), t8, null, null, null, true); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a closed day: not the worker'::text); oks := array_append(oks, got = 'day_closed'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.return_sale(a, gen_random_uuid(), t5); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a closed day: the manager confirms first'::text); oks := array_append(oks, got = 'day_closed_confirm'); details := array_append(details, got);
    select (l ->> 'expected')::numeric into q from jsonb_array_elements(public.cash_day(a, today) -> 'closes' -> 0 -> 'lines') l where l ->> 'method' = 'cash';
    j := public.return_sale(a, gen_random_uuid(), t5, null, 'other', null, true);
    select (l ->> 'expected')::numeric into q2 from jsonb_array_elements(public.cash_day(a, today) -> 'closes' -> 0 -> 'lines') l where l ->> 'method' = 'cash';
    names := array_append(names, 'the closing expects 40 less and says which sale'::text);
    oks := array_append(oks, q2 = q - 40 and (j ->> 'closes')::int = 1 and (public.cash_day(a, today) -> 'closes' -> 0 -> 'returned_ids') ? t5::text);
    details := array_append(details, q || ' -> ' || q2);

    step := 'electronic refund';
    perform public.set_sale_settings(a, false, 0, '[{"code":"bankily","enabled":true}]');
    t5 := gen_random_uuid();
    perform public.sell_cart(a, t5, jsonb_build_array(jsonb_build_object('medicine_id', m2, 'quantity', 1)), 0,
                             '[{"method":"bankily","amount":40}]', null, now() - interval '1 day');
    j := public.return_sale(a, gen_random_uuid(), t5, null, null, null, true);
    select (l ->> 'counted')::numeric - (l ->> 'expected')::numeric into q
    from jsonb_array_elements(public.cash_day(a, today) -> 'closes' -> 0 -> 'lines') l where l ->> 'method' = 'bankily';
    names := array_append(names, 'Bankily given back after the closing: below zero, no false difference'::text);
    oks := array_append(oks, j -> 'refunds' -> 0 ->> 'method' = 'bankily' and q = 0); details := array_append(details, j::text || ' ' || coalesce(q::text, 'no line'));
    perform public.close_cash(a, today, '[{"method":"cash","counted":0}]');
    names := array_append(names, 'a new closing with more given back than sold is accepted'::text); oks := array_append(oks, true); details := array_append(details, 'ok'::text);

    step := 'reservation';
    perform set_config('role', 'postgres', true);
    insert into public.reservations (code, user_id, pharmacy_id, medicine_id, quantity, customer_name, customer_phone, status, accepted_at, expires_at)
    values ('DW-T067', c, a, m2, 2, 'Client', '+22222000067', 'accepted', now(), now() + interval '30 minutes') returning id into res;
    perform set_config('role', 'authenticated', true);
    n := (select quantity from public.inventory where pharmacy_id = a and medicine_id = m2);
    perform public.collect_reservation(res, 'cash', null, 'sql test');
    select (e ->> 'id')::uuid into t6 from jsonb_array_elements(public.sale_tickets(a, today, today, null, null, 200) -> 'tickets') e
    where e ->> 'source' = 'reservation';
    perform public.return_sale(a, gen_random_uuid(), t6, null, null, null, true);
    select d.status, (d.returned_at is not null)::integer into got, n from public.reservation_details d where d.id = res;
    names := array_append(names, 'a returned reservation stays collected, marked returned, stock back'::text);
    oks := array_append(oks, got = 'collected' and n = 1);
    details := array_append(details, got);

    step := 'cancel an invoice';
    -- Another supplier invoice on credit: 4 more boxes of batch B at 80, the sale price raised to 120.
    perform public.save_purchase_draft(a, jsonb_build_object('id', i2, 'supplier_id', s1, 'ref', 'R-2', 'date', today, 'terms', 'credit',
      'due_date', today + 30, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m1, 'quantity', 4, 'free_quantity', 1, 'cost_total', 320,
                           'sale_price', 120, 'expires_on', e2, 'batch_no', 'B'))));
    n := (select quantity from public.inventory where pharmacy_id = a and medicine_id = m1);
    q := (public.supplier_statement(a, s1) ->> 'balance')::numeric;
    perform public.approve_purchase(a, i2, 1);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.cancel_purchase(a, i2, 'erreur de saisie'); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.cancel_purchase(a, i2, ' '); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    names := array_append(names, 'cancelling an invoice: not a worker, a reason is required'::text);
    oks := array_append(oks, got = 'not_owner reason_required'); details := array_append(details, got);
    j := public.cancel_purchase(a, i2, 'erreur de saisie');
    q2 := (public.supplier_statement(a, s1) ->> 'balance')::numeric;
    names := array_append(names, 'the boxes (free ones too) leave, the debt is as before'::text);
    oks := array_append(oks, (select quantity from public.inventory where pharmacy_id = a and medicine_id = m1) = n and q2 = q);
    details := array_append(details, j::text || ' ' || q || ' / ' || q2);
    perform set_config('role', 'postgres', true);
    got := (select sale_price || ' ' || (select unit_cost from private.inventory_costs where pharmacy_id = a and medicine_id = m1)
            from public.inventory where pharmacy_id = a and medicine_id = m1);
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'the previous sale and purchase prices are back'::text); oks := array_append(oks, got = '100.00 60.00'); details := array_append(details, got);
    j := public.get_purchase(a, i2);
    names := array_append(names, 'the invoice stays, marked cancelled, with who and why'::text);
    oks := array_append(oks, j ->> 'status' = 'cancelled' and j ->> 'cancel_reason' = 'erreur de saisie' and j ->> 'cancelled_by' = 'O 067');
    details := array_append(details, j::text);
    begin perform public.cancel_purchase(a, i2, 'encore'); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.save_purchase_draft(a, jsonb_build_object('id', gen_random_uuid(), 'supplier_id', s1, 'ref', 'r-2', 'date', today,
            'terms', 'cash', 'version', 0, 'lines', '[]'::jsonb)); got := got || ' no error';
          exception when others then got := got || ' ' || sqlerrm; end;
    names := array_append(names, 'not twice, and its number is not used again'::text);
    oks := array_append(oks, got = 'already_cancelled duplicate_invoice'); details := array_append(details, got);

    step := 'cancel a cash invoice';
    perform public.save_purchase_draft(a, jsonb_build_object('id', i3, 'supplier_id', s1, 'ref', 'R-3', 'date', today, 'terms', 'cash',
      'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m3, 'quantity', 5, 'cost_total', 50, 'sale_price', 20, 'expires_on', e1))));
    select (e ->> 'amount')::numeric into q from jsonb_array_elements(public.cash_day(a, today) -> 'expected') e where e ->> 'method' = 'cash';
    perform public.approve_purchase(a, i3, 1, 'cash');
    perform public.sell_cart(a, gen_random_uuid(), jsonb_build_array(jsonb_build_object('medicine_id', m3, 'quantity', 2)), 0,
                             '[{"method":"bankily","amount":40}]');
    begin perform public.cancel_purchase(a, i3, 'erreur'); got := 'no error';
    exception when others then get stacked diagnostics got = pg_exception_detail; got := sqlerrm || ' ' || got; end;
    names := array_append(names, 'part sold: refused, saying how many'::text);
    oks := array_append(oks, got like 'boxes_sold %"missing": 2%'); details := array_append(details, got);
    select (e ->> 'id')::uuid into t7 from jsonb_array_elements(public.sale_tickets(a, today, today, null, 'TROIS') -> 'tickets') e;
    perform public.return_sale(a, gen_random_uuid(), t7, null, null, null, true);
    j := public.cancel_purchase(a, i3, 'erreur');
    select (e ->> 'amount')::numeric into q2 from jsonb_array_elements(public.cash_day(a, today) -> 'expected') e where e ->> 'method' = 'cash';
    names := array_append(names, 'after the sale is cancelled: accepted, the cash comes back'::text);
    oks := array_append(oks, (j ->> 'cash_back')::numeric = 50 and q2 = q
      and (select quantity from public.inventory where pharmacy_id = a and medicine_id = m3) = 0);
    details := array_append(details, j::text || ' ' || q || ' / ' || q2);
    names := array_append(names, 'the cancelled invoice and its payment are out of the statement'::text);
    oks := array_append(oks, not exists (select 1 from jsonb_array_elements(public.supplier_statement(a, s1) -> 'rows') e
                                         where e ->> 'ref' in ('R-2', 'R-3')));
    details := array_append(details, (public.supplier_statement(a, s1) -> 'rows')::text);

    step := 'row level security';
    perform set_config('role', 'postgres', true);
    select count(*) into n from pg_class where relnamespace = 'private'::regnamespace and relrowsecurity
      and relname in ('sale_batches', 'sale_returns', 'sale_return_lines', 'sale_return_refunds', 'purchase_price_changes');
    names := array_append(names, 'row level security on the 5 new tables'::text); oks := array_append(oks, n = 5); details := array_append(details, n::text);
    names := array_append(names, 'no client reads them or the views'::text);
    oks := array_append(oks, not has_table_privilege('authenticated', 'private.sale_returns', 'select')
      and not has_table_privilege('authenticated', 'private.sales_daily_net', 'select')
      and not has_function_privilege('anon', 'public.return_sale(uuid,uuid,uuid,jsonb,text,text,boolean)', 'execute'));
    details := array_append(details, ''::text);

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'unexpected error'::text);
      oks := array_append(oks, false);
      details := array_append(details, sqlstate || ' ' || sqlerrm || ' @ ' || step);
    end if;
  end;
  return query
    select x.n, case when x.ok then 'نجح' else 'فشل' end, x.d
    from unnest(names, oks, details) as x(n, ok, d);
end;
$fn$;

select * from pg_temp.test_067();
