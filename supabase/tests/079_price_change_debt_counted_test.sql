-- Dawaï — test of 079_price_change_debt_counted. Paste into the SQL Editor (after 079) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_079()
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
      (o, 't079.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"O 079"}'),
      (w, 't079.w@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W 079"}'),
      (w2, 't079.w2@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W2 079"}'),
      (v, 't079.v@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"V 079","account_kind":"viewer"}');
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 079', 'ksar', o, 18.1, -15.97) returning id into a;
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
    s1 := public.save_supplier(a, null, 'ZZZ FOURNISSEUR 079');
    -- 100 boxes of each, bought 50 and 20 a box, sold 100 and 40.
    perform public.save_purchase_draft(a, jsonb_build_object('id', i1, 'supplier_id', s1, 'ref', 'P-1', 'date', today, 'terms', 'credit',
      'due_date', today + 30, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m1, 'quantity', 100, 'cost_total', 5000, 'sale_price', 100),
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m2, 'quantity', 100, 'cost_total', 2000, 'sale_price', 40))));
    perform public.approve_purchase(a, i1, 1, 'cash');

    step := 'a credit sale';
    cust := public.save_customer(a, null, 'Client 079');
    -- 2 x 100: 150 on credit, 50 in cash.
    perform public.sell_cart(a, t1, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 2)), 0,
      jsonb_build_array(jsonb_build_object('method', 'credit', 'amount', 150, 'customer_id', cust),
                        jsonb_build_object('method', 'cash', 'amount', 50)));
    select (l ->> 'sale_id')::uuid into l1 from jsonb_array_elements(public.sale_tickets(a, today, today) -> 'tickets') e,
      jsonb_array_elements(e -> 'lines') l where (e ->> 'id')::uuid = t1;

    step := 'older than the opening balance';
    perform set_config('role', 'postgres', true);
    update private.customers set opening_balance = 500, opening_date = today, opening_set_at = now() + interval '1 second' where id = cust;
    perform set_config('role', 'authenticated', true);
    j := public.sale_tickets(a, today, today);

    begin perform public.change_sale_price(a, l1, 100, 120); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'raising is refused'::text); oks := array_append(oks, got = 'debt_not_counted'); details := array_append(details, got);
    begin perform public.change_sale_price(a, l1, 100, 80); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'lowering is refused'::text); oks := array_append(oks, got = 'debt_not_counted'); details := array_append(details, got);
    begin perform public.change_sale_price(a, l1, 100, 20); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'lowering past the whole credit part is refused'::text); oks := array_append(oks, got = 'debt_not_counted'); details := array_append(details, got);
    q := (public.customer_statement(a, cust) ->> 'balance')::numeric;
    names := array_append(names, 'the debt stays at the opening balance'::text); oks := array_append(oks, q = 500); details := array_append(details, q::text);
    names := array_append(names, 'the sale, its payments and its history are untouched'::text);
    oks := array_append(oks, public.sale_tickets(a, today, today) = j); details := array_append(details, (public.sale_tickets(a, today, today) -> 'tickets' -> 0)::text);
    perform set_config('role', 'postgres', true);
    select sum(revenue) into q from private.sales_daily_net where pharmacy_id = a and day = today;
    select count(*) into q2 from private.sale_price_changes where pharmacy_id = a;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'daily net and the change log are untouched'::text); oks := array_append(oks, q = 200 and q2 = 0); details := array_append(details, q || ' / ' || q2);

    step := 'a cash sale is not concerned';
    perform public.sell_cart(a, t2, jsonb_build_array(jsonb_build_object('medicine_id', m2, 'quantity', 1)), 0, '[{"method":"cash","amount":40}]');
    select (l ->> 'sale_id')::uuid into l2 from jsonb_array_elements(public.sale_tickets(a, today, today) -> 'tickets') e,
      jsonb_array_elements(e -> 'lines') l where (e ->> 'id')::uuid = t2;
    j := public.change_sale_price(a, l2, 40, 45);
    names := array_append(names, 'a cash sale of the same day still changes'::text); oks := array_append(oks, (j ->> 'total')::numeric = 45); details := array_append(details, j::text);

    step := 'counted again';
    perform set_config('role', 'postgres', true);
    update private.customers set opening_balance = 0, opening_date = null, opening_set_at = null where id = cust;
    perform set_config('role', 'authenticated', true);
    perform public.change_sale_price(a, l1, 100, 120);
    q := (public.customer_statement(a, cust) ->> 'balance')::numeric;
    names := array_append(names, 'a counted sale changes: the debt goes from 150 to 190'::text); oks := array_append(oks, q = 190); details := array_append(details, q::text);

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
select * from pg_temp.test_079();
