-- Dawaï — test of 078_add_sale_item. Paste into the SQL Editor (after 078) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_078()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid(); w uuid := gen_random_uuid(); w2 uuid := gen_random_uuid(); v uuid := gen_random_uuid();
  as_o text; as_w text; as_w2 text; as_v text;
  a uuid; s1 uuid; m1 uuid; m2 uuid; m3 uuid; cust uuid;
  i1 uuid := gen_random_uuid();
  t1 uuid := gen_random_uuid(); t2 uuid := gen_random_uuid(); t3 uuid := gen_random_uuid(); t4 uuid := gen_random_uuid();
  t5 uuid := gen_random_uuid(); t6 uuid := gen_random_uuid();
  l1 uuid; l2 uuid; j jsonb; got text; q numeric; q2 numeric;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't078.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"O 078"}'),
      (w, 't078.w@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W 078"}'),
      (w2, 't078.w2@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W2 078"}'),
      (v, 't078.v@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"V 078","account_kind":"viewer"}');
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 078', 'ksar', o, 18.1, -15.97) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status)
    values (a, o, 'owner', 'active'), (a, w, 'worker', 'active'), (a, w2, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    insert into public.medicines (name, form, verified) values ('TESTAJOUT UN', null, true) returning id into m1;
    insert into public.medicines (name, form, verified) values ('TESTAJOUT DEUX', null, true) returning id into m2;
    insert into public.medicines (name, form, verified) values ('TESTAJOUT VIDE', null, true) returning id into m3;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, m3, 0, 10);
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w2 := json_build_object('sub', w2, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    s1 := public.save_supplier(a, null, 'ZZZ FOURNISSEUR 078');
    -- 100 boxes of each, bought 50 and 20 a box, sold 100 and 40.
    perform public.save_purchase_draft(a, jsonb_build_object('id', i1, 'supplier_id', s1, 'ref', 'P-1', 'date', today, 'terms', 'credit',
      'due_date', today + 30, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m1, 'quantity', 100, 'cost_total', 5000, 'sale_price', 100),
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m2, 'quantity', 100, 'cost_total', 2000, 'sale_price', 40))));
    perform public.approve_purchase(a, i1, 1, 'cash');

    step := 'a cash sale';
    perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_cart(a, t1, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 2)), 0,
                             '[{"method":"cash","amount":200}]', 200);

    perform set_config('request.jwt.claims', as_w2, true);
    begin perform public.add_sale_item(a, gen_random_uuid(), t1, m2, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'another worker may not add to the sale'::text); oks := array_append(oks, got = 'not_your_sale'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.add_sale_item(a, gen_random_uuid(), t1, m2, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a viewer may not'::text); oks := array_append(oks, got = 'viewer_read_only'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.add_sale_item(a, gen_random_uuid(), t1, m2, 101); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'more than 100 boxes is refused'::text); oks := array_append(oks, got = 'invalid_quantity'); details := array_append(details, got);
    j := public.add_sale_item(a, t6, t1, m2, 3);
    names := array_append(names, 'the seller adds 3 boxes at the registered price: 320'::text);
    oks := array_append(oks, (j ->> 'added')::boolean and (j ->> 'total')::numeric = 320); details := array_append(details, j::text);
    j := public.add_sale_item(a, t6, t1, m2, 3);
    names := array_append(names, 'sent twice, added once'::text); oks := array_append(oks, not (j ->> 'added')::boolean and (j ->> 'total')::numeric = 320); details := array_append(details, j::text);

    perform set_config('role', 'postgres', true);
    select quantity into q from public.inventory where pharmacy_id = a and medicine_id = m2;
    names := array_append(names, 'the stock loses exactly 3'::text); oks := array_append(oks, q = 97); details := array_append(details, q::text);
    select sum(revenue) into q from private.sales_daily_net where pharmacy_id = a and day = today;
    select sum(revenue) into q2 from private.sales_hourly_net where pharmacy_id = a and day = today;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'daily and hourly net: 320'::text); oks := array_append(oks, q = 320 and q2 = 320); details := array_append(details, q || ' / ' || q2);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.pharmacy_stats(a, today, today);
    names := array_append(names, 'statistics: revenue 320, profit 160'::text);
    oks := array_append(oks, (j -> 'totals' ->> 'revenue')::numeric = 320 and (j -> 'profit' ->> 'profit')::numeric = 160);
    details := array_append(details, (j -> 'totals')::text || (j -> 'profit')::text);
    j := public.sale_tickets(a, today, today) -> 'tickets' -> 0;
    names := array_append(names, 'the log: two lines, cash 320, the addition with its author'::text);
    oks := array_append(oks, jsonb_array_length(j -> 'lines') = 2 and (j -> 'payments' -> 0 ->> 'amount')::numeric = 320
      and j ->> 'cash_received' is null and jsonb_array_length(j -> 'additions') = 1
      and j -> 'additions' -> 0 ->> 'by' = 'W 078' and (j -> 'additions' -> 0 ->> 'quantity')::int = 3);
    details := array_append(details, j::text);
    perform public.add_sale_item(a, gen_random_uuid(), t1, m2, 1, 45);
    j := public.sale_tickets(a, today, today) -> 'tickets' -> 0;
    names := array_append(names, 'the owner adds to any sale, at his price, the same medicine as another line: 365'::text);
    oks := array_append(oks, (j ->> 'total')::numeric = 365 and jsonb_array_length(j -> 'lines') = 3); details := array_append(details, j ->> 'total');

    step := 'returns';
    perform public.return_sale(a, gen_random_uuid(), t1);
    perform set_config('role', 'postgres', true);
    select quantity into q from public.inventory where pharmacy_id = a and medicine_id = m2;
    select sum(revenue) into q2 from private.sales_daily_net where pharmacy_id = a and day = today;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'cancelling the whole sale gives the added boxes back too'::text); oks := array_append(oks, q = 100 and q2 = 0); details := array_append(details, q || ' / ' || q2);
    begin perform public.add_sale_item(a, gen_random_uuid(), t1, m2, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a cancelled sale is refused'::text); oks := array_append(oks, got = 'sale_cancelled'); details := array_append(details, got);

    step := 'credit';
    cust := public.save_customer(a, null, 'Client 078');
    perform public.sell_cart(a, t2, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 2)), 0,
      jsonb_build_array(jsonb_build_object('method', 'credit', 'amount', 150, 'customer_id', cust),
                        jsonb_build_object('method', 'cash', 'amount', 50)));
    perform public.add_sale_item(a, gen_random_uuid(), t2, m2, 2);
    q := (public.customer_statement(a, cust) ->> 'balance')::numeric;
    names := array_append(names, 'added to a credit sale: the debt goes from 150 to 230'::text); oks := array_append(oks, q = 230); details := array_append(details, q::text);

    step := 'stock';
    begin perform public.add_sale_item(a, gen_random_uuid(), t2, m3, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a medicine with no box left is refused'::text); oks := array_append(oks, got = 'insufficient_stock'); details := array_append(details, got);
    begin perform public.add_sale_item(a, gen_random_uuid(), t2, gen_random_uuid(), 1); got := 'no error'; exception when others then got := sqlerrm; end;
    q := (public.customer_statement(a, cust) ->> 'balance')::numeric;
    names := array_append(names, 'a medicine not in the stock list is refused, nothing moves'::text); oks := array_append(oks, got = 'not_in_stock_list' and q = 230); details := array_append(details, got || ' ' || q);

    perform set_config('role', 'postgres', true);
    update private.customers set opening_date = today, opening_set_at = now() + interval '1 second' where id = cust;
    perform set_config('role', 'authenticated', true);
    begin perform public.add_sale_item(a, gen_random_uuid(), t2, m2, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    select quantity into q from public.inventory where pharmacy_id = a and medicine_id = m2;
    update private.customers set opening_date = null, opening_set_at = null where id = cust;
    insert into private.sale_location_settings (pharmacy_id, enabled, radius_m) values (a, true, 100);
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'a sale older than the customer opening balance is refused, stock untouched'::text);
    oks := array_append(oks, got = 'debt_not_counted' and q = 98); details := array_append(details, got || ' ' || q);
    begin perform public.add_sale_item(a, gen_random_uuid(), t2, m2, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'where selling needs the position, adding needs it too'::text); oks := array_append(oks, got = 'sale_location_required'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    delete from private.sale_location_settings where pharmacy_id = a;
    perform set_config('role', 'authenticated', true);

    step := 'invoice';
    perform public.sell_cart(a, t3, jsonb_build_array(jsonb_build_object('medicine_id', m2, 'quantity', 1)), 0, '[{"method":"cash","amount":40}]');
    perform public.create_sale_invoice(a, t3);
    begin perform public.add_sale_item(a, gen_random_uuid(), t3, m1, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a sale with an issued invoice is refused'::text); oks := array_append(oks, got = 'sale_invoiced'); details := array_append(details, got);

    step := 'closed day';
    perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_cart(a, t4, jsonb_build_array(jsonb_build_object('medicine_id', m2, 'quantity', 1)), 0, '[{"method":"cash","amount":40}]');
    perform set_config('request.jwt.claims', as_o, true);
    perform public.close_cash(a, today, jsonb_build_array(jsonb_build_object('method', 'cash', 'counted', 500)));
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.add_sale_item(a, gen_random_uuid(), t4, m2, 1, null, true); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'closed day: the worker is refused'::text); oks := array_append(oks, got = 'day_closed'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.add_sale_item(a, gen_random_uuid(), t4, m2, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'closed day: the owner is asked to confirm'::text); oks := array_append(oks, got = 'day_closed_confirm'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    select l.expected into q from private.cash_close_lines l join private.cash_closes c on c.id = l.close_id where c.pharmacy_id = a and l.method = 'cash';
    perform set_config('role', 'authenticated', true);
    j := public.add_sale_item(a, gen_random_uuid(), t4, m2, 1, null, true);
    perform set_config('role', 'postgres', true);
    select l.expected into q2 from private.cash_close_lines l join private.cash_closes c on c.id = l.close_id where c.pharmacy_id = a and l.method = 'cash';
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'confirmed: what the closing expected rises by 40'::text);
    oks := array_append(oks, q2 - q = 40 and (j ->> 'closes')::int = 1); details := array_append(details, q || ' -> ' || q2);

    step := 'rights';
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
    begin perform public.add_sale_item(a, gen_random_uuid(), t4, m2, 1); got := 'no error'; exception when others then got := sqlstate; end;
    names := array_append(names, 'anon cannot call it'::text); oks := array_append(oks, got = '42501'); details := array_append(details, got);

    raise exception 'rollback_test';
  exception
    when others then
      if sqlerrm <> 'rollback_test' then
        names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
        oks := array_append(oks, false);
        details := array_append(details, format('SQLSTATE %s: %s (after: %s)', sqlstate, sqlerrm, coalesce(names[array_length(names, 1)], step)));
      end if;
  end;
  return query
    select u.n, case when u.ok then 'نجح' else 'فشل' end, u.d
    from unnest(names, oks, details) as u(n, ok, d);
end;
$fn$;
select * from pg_temp.test_078();
