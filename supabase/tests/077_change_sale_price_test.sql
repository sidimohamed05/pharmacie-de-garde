-- Dawaï — test of 077_change_sale_price. Paste into the SQL Editor (after 077) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_077()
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
  a uuid; s1 uuid; m1 uuid; m2 uuid; cust uuid;
  i1 uuid := gen_random_uuid();
  t1 uuid := gen_random_uuid(); t2 uuid := gen_random_uuid(); t3 uuid := gen_random_uuid(); t4 uuid := gen_random_uuid();
  t5 uuid := gen_random_uuid(); t6 uuid := gen_random_uuid();
  l1 uuid; l2 uuid; j jsonb; got text; q numeric; q2 numeric;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't077.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"O 077"}'),
      (w, 't077.w@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W 077"}'),
      (w2, 't077.w2@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W2 077"}'),
      (v, 't077.v@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"V 077","account_kind":"viewer"}');
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 077', 'ksar', o, 18.1, -15.97) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status)
    values (a, o, 'owner', 'active'), (a, w, 'worker', 'active'), (a, w2, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    insert into public.medicines (name, form, verified) values ('TESTPRIX UN', null, true) returning id into m1;
    insert into public.medicines (name, form, verified) values ('TESTPRIX DEUX', null, true) returning id into m2;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w2 := json_build_object('sub', w2, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    s1 := public.save_supplier(a, null, 'ZZZ FOURNISSEUR 077');
    -- 100 boxes of each, bought 50 and 20 a box, sold 100 and 40.
    perform public.save_purchase_draft(a, jsonb_build_object('id', i1, 'supplier_id', s1, 'ref', 'P-1', 'date', today, 'terms', 'credit',
      'due_date', today + 30, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m1, 'quantity', 100, 'cost_total', 5000, 'sale_price', 100),
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m2, 'quantity', 100, 'cost_total', 2000, 'sale_price', 40))));
    perform public.approve_purchase(a, i1, 1, 'cash');

    step := 'a cash sale';
    perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_cart(a, t1, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 2),
                                                      jsonb_build_object('medicine_id', m2, 'quantity', 1)), 0,
                             '[{"method":"cash","amount":240}]', 250);
    perform set_config('request.jwt.claims', as_o, true);
    select (l ->> 'sale_id')::uuid into l1 from jsonb_array_elements(public.sale_tickets(a, today, today) -> 'tickets' -> 0 -> 'lines') l
    where (l ->> 'medicine_id')::uuid = m1;
    select (l ->> 'sale_id')::uuid into l2 from jsonb_array_elements(public.sale_tickets(a, today, today) -> 'tickets' -> 0 -> 'lines') l
    where (l ->> 'medicine_id')::uuid = m2;

    perform set_config('request.jwt.claims', as_w2, true);
    begin perform public.change_sale_price(a, l1, 100, 90); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'another worker may not change the price'::text); oks := array_append(oks, got = 'not_your_sale'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.change_sale_price(a, l1, 100, 90); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a viewer may not'::text); oks := array_append(oks, got = 'viewer_read_only'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.change_sale_price(a, l1, 100, 0); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a price of 0 is refused'::text); oks := array_append(oks, got = 'invalid_price'); details := array_append(details, got);
    begin perform public.change_sale_price(a, l1, 99, 90); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a price changed meanwhile is refused'::text); oks := array_append(oks, got = 'price_changed'); details := array_append(details, got);
    j := public.change_sale_price(a, l1, 100, 120);
    names := array_append(names, 'the seller raises 100 to 120: the sale is 280'::text);
    oks := array_append(oks, (j ->> 'changed')::boolean and (j ->> 'total')::numeric = 280); details := array_append(details, j::text);
    j := public.change_sale_price(a, l1, 100, 120);
    names := array_append(names, 'sent twice, changed once'::text); oks := array_append(oks, not (j ->> 'changed')::boolean); details := array_append(details, j::text);

    perform set_config('request.jwt.claims', as_o, true);
    j := public.sale_tickets(a, today, today) -> 'tickets' -> 0;
    names := array_append(names, 'the log: line, total, cash, history, no money handed over any more'::text);
    oks := array_append(oks, (j ->> 'total')::numeric = 280 and j -> 'payments' -> 0 ->> 'amount' = '280.00' and j ->> 'cash_received' is null
      and jsonb_array_length(j -> 'price_changes') = 1 and (j -> 'price_changes' -> 0 ->> 'old')::numeric = 100
      and j -> 'price_changes' -> 0 ->> 'by' = 'W 077' and j ->> 'price_refusal' is null);
    details := array_append(details, j::text);
    j := public.pharmacy_stats(a, today, today);
    names := array_append(names, 'statistics of the day: revenue 280, profit 160'::text);
    oks := array_append(oks, (j -> 'totals' ->> 'revenue')::numeric = 280 and (j -> 'profit' ->> 'profit')::numeric = 160);
    details := array_append(details, (j -> 'totals')::text || (j -> 'profit')::text);
    perform set_config('role', 'postgres', true);
    select sum(revenue) into q from private.sales_daily_net where pharmacy_id = a and day = today;
    select sum(revenue) into q2 from private.sales_hourly_net where pharmacy_id = a and day = today;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'daily and hourly net follow'::text); oks := array_append(oks, q = 280 and q2 = 280); details := array_append(details, q || ' / ' || q2);
    j := public.change_sale_price(a, l2, 40, 30);
    names := array_append(names, 'the owner lowers any sale: 270'::text); oks := array_append(oks, (j ->> 'total')::numeric = 270); details := array_append(details, j::text);

    step := 'returns';
    perform public.return_sale(a, gen_random_uuid(), t1, jsonb_build_array(jsonb_build_object('sale_id', l1, 'quantity', 1)));
    begin perform public.change_sale_price(a, l1, 120, 110); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a line with a box given back is refused'::text); oks := array_append(oks, got = 'line_returned'); details := array_append(details, got);
    j := public.change_sale_price(a, l2, 30, 35);
    names := array_append(names, 'the other line of that sale may still change'::text); oks := array_append(oks, (j ->> 'total')::numeric = 275); details := array_append(details, j::text);
    perform public.return_sale(a, gen_random_uuid(), t1);
    begin perform public.change_sale_price(a, l2, 35, 40); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a cancelled sale is refused'::text); oks := array_append(oks, got = 'line_returned'); details := array_append(details, got);
    j := public.sales_log_totals(a, today, today);
    names := array_append(names, 'cancelled after changes: the day nets to 0'::text); oks := array_append(oks, (j ->> 'total')::numeric = 0); details := array_append(details, j::text);

    step := 'credit';
    cust := public.save_customer(a, null, 'Client 077');
    perform public.sell_cart(a, t2, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 2)), 0,
      jsonb_build_array(jsonb_build_object('method', 'credit', 'amount', 150, 'customer_id', cust),
                        jsonb_build_object('method', 'cash', 'amount', 50)));
    select (l ->> 'sale_id')::uuid into l1 from jsonb_array_elements(public.sale_tickets(a, today, today) -> 'tickets') e,
      jsonb_array_elements(e -> 'lines') l where (e ->> 'id')::uuid = t2;
    perform public.change_sale_price(a, l1, 100, 110);
    q := (public.customer_statement(a, cust) ->> 'balance')::numeric;
    names := array_append(names, 'raised on a credit sale: the debt goes from 150 to 170'::text); oks := array_append(oks, q = 170); details := array_append(details, q::text);
    perform public.change_sale_price(a, l1, 110, 70);
    q := (public.customer_statement(a, cust) ->> 'balance')::numeric;
    names := array_append(names, 'lowered: the difference comes off the debt first (90)'::text); oks := array_append(oks, q = 90); details := array_append(details, q::text);
    perform public.pay_customer(a, gen_random_uuid(), cust, 60, 'cash');
    begin perform public.change_sale_price(a, l1, 70, 30); got := 'no error'; exception when others then got := sqlerrm; end;
    q := (public.customer_statement(a, cust) ->> 'balance')::numeric;
    names := array_append(names, 'partly paid: lowering below what was paid is refused, nothing moves'::text);
    oks := array_append(oks, got = 'debt_already_paid' and q = 30); details := array_append(details, got || ' ' || q);
    perform public.change_sale_price(a, l1, 70, 55);
    q := (public.customer_statement(a, cust) ->> 'balance')::numeric;
    names := array_append(names, 'partly paid: lowering within what is still owed is accepted (0)'::text); oks := array_append(oks, q = 0); details := array_append(details, q::text);

    step := 'invoice';
    perform public.sell_cart(a, t3, jsonb_build_array(jsonb_build_object('medicine_id', m2, 'quantity', 1)), 0, '[{"method":"cash","amount":40}]');
    perform public.create_sale_invoice(a, t3);
    select (l ->> 'sale_id')::uuid into l1 from jsonb_array_elements(public.sale_tickets(a, today, today) -> 'tickets') e,
      jsonb_array_elements(e -> 'lines') l where (e ->> 'id')::uuid = t3;
    begin perform public.change_sale_price(a, l1, 40, 45); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a sale with an issued invoice is refused'::text); oks := array_append(oks, got = 'sale_invoiced'); details := array_append(details, got);

    step := 'closed day';
    perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_cart(a, t4, jsonb_build_array(jsonb_build_object('medicine_id', m2, 'quantity', 1)), 0, '[{"method":"cash","amount":40}]');
    select (l ->> 'sale_id')::uuid into l1 from jsonb_array_elements(public.sale_tickets(a, today, today) -> 'tickets') e,
      jsonb_array_elements(e -> 'lines') l where (e ->> 'id')::uuid = t4;
    perform set_config('request.jwt.claims', as_o, true);
    perform public.close_cash(a, today, jsonb_build_array(jsonb_build_object('method', 'cash', 'counted', 500)));
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.change_sale_price(a, l1, 40, 45, true); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'closed day: the worker is refused'::text); oks := array_append(oks, got = 'day_closed'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.change_sale_price(a, l1, 40, 45); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'closed day: the owner is asked to confirm'::text); oks := array_append(oks, got = 'day_closed_confirm'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    select l.expected into q from private.cash_close_lines l join private.cash_closes c on c.id = l.close_id where c.pharmacy_id = a and l.method = 'cash';
    perform set_config('role', 'authenticated', true);
    j := public.change_sale_price(a, l1, 40, 45, true);
    perform set_config('role', 'postgres', true);
    select l.expected into q2 from private.cash_close_lines l join private.cash_closes c on c.id = l.close_id where c.pharmacy_id = a and l.method = 'cash';
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'confirmed: what the closing expected rises by 5'::text);
    oks := array_append(oks, q2 - q = 5 and (j ->> 'closes')::int = 1); details := array_append(details, q || ' -> ' || q2);

    step := 'rights';
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
    begin perform public.change_sale_price(a, l1, 45, 50); got := 'no error'; exception when others then got := sqlstate; end;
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
select * from pg_temp.test_077();
