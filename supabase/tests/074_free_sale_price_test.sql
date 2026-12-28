-- Dawaï — test of 074_free_sale_price. Paste into the SQL Editor (after 074) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: 10 rows, every one « نجح ».
create or replace function pg_temp.test_074()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid();     -- owner
  w uuid := gen_random_uuid();     -- worker, no right on prices
  as_o text; as_w text;
  a uuid; m1 uuid;
  k1 uuid := gen_random_uuid(); k2 uuid := gen_random_uuid(); k3 uuid := gen_random_uuid(); k4 uuid := gen_random_uuid();
  j jsonb; t jsonb; got text; q numeric;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
  d_exp date := (now() + interval '300 days')::date;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't074.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 074"}'),
      (w, 't074.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 074"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 074', 'ksar', o) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, o, 'owner', 'active'), (a, w, 'worker', 'active');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days' where pharmacy_id = a;
    insert into public.medicines (name, verified) values ('TEST074 A', true) returning id into m1;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, m1, 20, 100);
    insert into private.stock_batches (pharmacy_id, medicine_id, quantity, expires_on, unit_cost) values (a, m1, 20, d_exp, 60);
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;

    step := 'sales';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    -- above: 2 x 150 = 300 ; below: 1 x 70
    perform public.sell_cart(a, k1, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 2, 'unit_price', 150)), 0,
      '[{"method":"cash","amount":300}]');
    perform public.sell_cart(a, k2, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1, 'unit_price', 70)), 0,
      '[{"method":"cash","amount":70}]');
    perform set_config('role', 'postgres', true);

    names := array_append(names, 'above the registered price: unit 150, amount 300, discount 0 (not negative)'::text);
    oks := array_append(oks, exists (select 1 from private.sales where cart_id = k1
      and list_price = 100 and unit_price = 150 and amount = 300 and discount = 0));
    details := array_append(details, (select amount || ' / ' || discount from private.sales where cart_id = k1));
    names := array_append(names, 'below the registered price: amount 70, discount 30'::text);
    oks := array_append(oks, exists (select 1 from private.sales where cart_id = k2 and amount = 70 and discount = 30));
    details := array_append(details, (select amount || ' / ' || discount from private.sales where cart_id = k2));
    names := array_append(names, 'stock down by the boxes sold only; the registered price is unchanged'::text);
    oks := array_append(oks, (select quantity = 17 and sale_price = 100 from public.inventory where pharmacy_id = a and medicine_id = m1));
    details := array_append(details, (select quantity || ' / ' || sale_price from public.inventory where pharmacy_id = a and medicine_id = m1));

    step := 'log';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.sale_tickets(a, today, today);
    select e.value into t from jsonb_array_elements(j -> 'tickets') e where (e.value ->> 'id')::uuid = k1;
    names := array_append(names, 'history: paid 150, profit on the price paid (300 - 2 x 60 = 180)'::text);
    oks := array_append(oks, (t ->> 'total')::numeric = 300 and (t -> 'lines' -> 0 ->> 'unit_price')::numeric = 150
      and (t -> 'lines' -> 0 ->> 'profit')::numeric = 180);
    details := array_append(details, t ->> 'total');
    j := public.sales_log_totals(a, today, today);
    names := array_append(names, 'totals: 370 sold, discounts 30 (the raise does not lower them), profit 190'::text);
    oks := array_append(oks, (j ->> 'total')::numeric = 370 and (j ->> 'discounts')::numeric = 30 and (j ->> 'profit')::numeric = 190);
    details := array_append(details, concat_ws(' / ', j ->> 'total', j ->> 'discounts', j ->> 'profit'));
    j := public.create_sale_invoice(a, k1);
    names := array_append(names, 'invoice: PU 150, total 300, no discount'::text);
    oks := array_append(oks, (j ->> 'total')::numeric = 300 and (j ->> 'discount')::numeric = 0
      and (j -> 'lines' -> 0 ->> 'unit_price')::numeric = 150);
    details := array_append(details, j ->> 'total');

    step := 'ticket discount';
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.sell_cart(a, k3, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1, 'unit_price', 150)), 10,
      '[{"method":"cash","amount":140}]'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a discount on the total still needs the owner''s permission'::text);
    oks := array_append(oks, got = 'price_not_allowed'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    perform public.set_sale_settings(a, true, 10, null);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.sell_cart(a, k3, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1, 'unit_price', 150)), 30,
      '[{"method":"cash","amount":120}]'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the largest discount (10 %) still applies to the total'::text);
    oks := array_append(oks, got = 'discount_too_high'); details := array_append(details, got);
    begin perform public.sell_cart(a, k3, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1, 'unit_price', 0)), 0,
      '[{"method":"cash","amount":1}]'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a price of zero is refused'::text);
    oks := array_append(oks, got = 'invalid_price'); details := array_append(details, got);
    perform public.sell_cart(a, k4, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1, 'unit_price', 150)), 15,
      '[{"method":"cash","amount":135}]');
    perform set_config('role', 'postgres', true);
    select discount into q from private.sales where cart_id = k4;
    names := array_append(names, 'above the price with 15 off the total: discount 15, amount 135'::text);
    oks := array_append(oks, q = 15 and (select amount from private.sales where cart_id = k4) = 135);
    details := array_append(details, q::text);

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
    select x.t_name, case when x.t_ok then 'نجح' else 'فشل' end, x.t_detail
    from unnest(names, oks, details) as x(t_name, t_ok, t_detail);
end;
$fn$;

select * from pg_temp.test_074();
