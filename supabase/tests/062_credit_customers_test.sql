-- Dawaï — test of 062_credit_customers. Paste into the SQL Editor (after 062) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_062()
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
  o2 uuid := gen_random_uuid();    -- owner of another pharmacy
  as_o text; as_w text; as_v text; as_o2 text;
  a uuid; b uuid; m1 uuid; s1 uuid; c1 uuid; c2 uuid; cb uuid;
  t1 uuid := gen_random_uuid(); t2 uuid := gen_random_uuid(); t3 uuid := gen_random_uuid();
  p1 uuid := gen_random_uuid(); k uuid := gen_random_uuid();
  j jsonb; got text; n int; q numeric;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't062.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 062"}'),
      (w, 't062.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 062"}'),
      (v, 't062.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 062","account_kind":"viewer"}'),
      (o2, 't062.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 062"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 062', 'ksar', o) returning id into a;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 062 B', 'ksar', o2) returning id into b;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, w, 'worker', 'active'), (b, o2, 'owner', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null
      where pharmacy_id in (a, b);
    insert into public.medicines (name, verified) values ('TEST062 A', true) returning id into m1;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, m1, 100, 100);
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_o2 := json_build_object('sub', o2, 'role', 'authenticated', 'is_anonymous', false)::text;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o2, true);
    cb := public.save_customer(b, null, 'Client B 062');

    step := 'customers';
    perform set_config('request.jwt.claims', as_o, true);
    c1 := public.save_customer(a, null, 'Client Un 062', '+22222000000', 'doctor', 1000, 'note');
    begin perform public.save_customer(a, null, '  client un 062 '); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'same name twice refused'::text); oks := array_append(oks, got = 'customer_exists'); details := array_append(details, got);

    step := 'worker without permission';
    perform set_config('request.jwt.claims', as_w, true);
    got := '';
    begin perform public.list_customers(a); got := got || 'list:OK '; exception when others then got := got || 'list:' || sqlerrm || ' '; end;
    begin perform public.save_customer(a, null, 'Worker add'); got := got || 'add:OK '; exception when others then got := got || 'add:' || sqlerrm || ' '; end;
    begin perform public.sell_cart(a, gen_random_uuid(), jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0,
      jsonb_build_array(jsonb_build_object('method', 'credit', 'amount', 100, 'customer_id', c1)));
      got := got || 'sale:OK'; exception when others then got := got || 'sale:' || sqlerrm; end;
    names := array_append(names, 'worker not allowed: no customer, no sale on credit'::text);
    oks := array_append(oks, got = 'list:credit_not_allowed add:credit_not_allowed sale:method_not_enabled'); details := array_append(details, got);
    begin perform public.set_credit_settings(a, true); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker cannot allow himself'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);

    -- An app not updated sends « credit » back with the other methods: that must not open it to workers.
    step := 'old app settings';
    perform set_config('request.jwt.claims', as_o, true);
    perform public.set_sale_settings(a, false, 0, '[{"code":"credit","enabled":true,"merchant_code":""},{"code":"bankily","enabled":true,"merchant_code":"1"}]'::jsonb);
    perform set_config('request.jwt.claims', as_w, true);
    j := public.get_sale_settings(a);
    names := array_append(names, 'credit is not switched on as a method'::text);
    oks := array_append(oks, (select (e ->> 'enabled')::boolean from jsonb_array_elements(j -> 'methods') e where e ->> 'code' = 'credit') = false
                             and (j ->> 'worker_can_credit')::boolean = false);
    details := array_append(details, j::text);

    step := 'sale on credit';
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.sell_cart(a, gen_random_uuid(), jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0,
      '[{"method":"credit","amount":100}]'::jsonb); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'credit without a customer refused'::text); oks := array_append(oks, got = 'customer_required'); details := array_append(details, got);
    begin perform public.sell_cart(a, gen_random_uuid(), jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0,
      jsonb_build_array(jsonb_build_object('method', 'credit', 'amount', 100, 'customer_id', cb))); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'customer of another pharmacy refused'::text); oks := array_append(oks, got = 'customer_not_found'); details := array_append(details, got);
    -- 8 boxes = 800: 500 cash, 300 on credit.
    perform public.sell_cart(a, t1, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 8)), 0,
      jsonb_build_array(jsonb_build_object('method', 'cash', 'amount', 500), jsonb_build_object('method', 'credit', 'amount', 300, 'customer_id', c1)));
    select (e ->> 'balance')::numeric into q from jsonb_array_elements(public.list_customers(a)) e where e ->> 'id' = c1::text;
    names := array_append(names, 'mixed sale: 300 owed'::text); oks := array_append(oks, q = 300); details := array_append(details, q::text);
    j := public.cash_day(a, today);
    names := array_append(names, 'drawer: cash 500, credit apart'::text);
    oks := array_append(oks, (select (e ->> 'amount')::numeric from jsonb_array_elements(j -> 'expected') e where e ->> 'method' = 'cash') = 500
                             and (select (e ->> 'amount')::numeric from jsonb_array_elements(j -> 'expected') e where e ->> 'method' = 'credit') = 300);
    details := array_append(details, (j -> 'expected')::text);
    j := public.sale_tickets(a, today, today);
    got := (select e ->> 'customer' from jsonb_array_elements(j -> 'tickets' -> 0 -> 'payments') e where e ->> 'method' = 'credit');
    names := array_append(names, 'the log names the customer'::text); oks := array_append(oks, got = 'Client Un 062'); details := array_append(details, coalesce(got, 'null'));
    j := public.sales_log_totals(a, today, today);
    names := array_append(names, 'totals: credit is a method, the sale is revenue'::text);
    oks := array_append(oks, (j ->> 'total')::numeric = 800
      and (select (e ->> 'amount')::numeric from jsonb_array_elements(j -> 'methods') e where e ->> 'method' = 'credit') = 300);
    details := array_append(details, (j -> 'methods')::text);

    step := 'worker allowed';
    perform public.set_credit_settings(a, true);
    perform set_config('request.jwt.claims', as_w, true);
    c2 := public.save_customer(a, null, 'Client Deux 062');
    perform public.sell_cart(a, t2, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 2)), 0,
      jsonb_build_array(jsonb_build_object('method', 'credit', 'amount', 200, 'customer_id', c2)));
    names := array_append(names, 'allowed worker adds a customer and sells on credit'::text);
    oks := array_append(oks, c2 is not null); details := array_append(details, coalesce(c2::text, 'null'));
    got := '';
    begin perform public.save_customer(a, c2, 'Renamed'); got := got || 'edit:OK '; exception when others then got := got || 'edit:' || sqlerrm || ' '; end;
    begin perform public.set_customer_opening(a, c2, 10, today); got := got || 'opening:OK '; exception when others then got := got || 'opening:' || sqlerrm || ' '; end;
    begin perform public.list_suppliers(a); got := got || 'suppliers:OK ' ; exception when others then got := got || 'suppliers:' || sqlerrm || ' '; end;
    names := array_append(names, 'worker: no change, no opening balance'::text);
    oks := array_append(oks, got like 'edit:not_owner opening:not_owner%'); details := array_append(details, got);
    names := array_append(names, 'worker sees no supplier debt'::text);
    begin
      j := public.list_suppliers(a);
      oks := array_append(oks, not exists (select 1 from jsonb_array_elements(j) e where (e ->> 'debt') is not null));
    exception when others then oks := array_append(oks, true); end;
    details := array_append(details, got);

    step := 'payments';
    begin perform public.pay_customer(a, gen_random_uuid(), c1, 100, 'credit'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a debt is not paid with credit'::text); oks := array_append(oks, got = 'invalid_payment'); details := array_append(details, got);
    begin perform public.pay_customer(a, gen_random_uuid(), c1, 301, 'cash'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'more than the debt refused'::text); oks := array_append(oks, got = 'amount_too_high'); details := array_append(details, got);
    perform public.pay_customer(a, p1, c1, 100, 'cash');
    j := public.pay_customer(a, p1, c1, 100, 'cash');
    select (e ->> 'balance')::numeric into q from jsonb_array_elements(public.list_customers(a)) e where e ->> 'id' = c1::text;
    names := array_append(names, 'paid once even if sent twice'::text);
    oks := array_append(oks, q = 200 and (j ->> 'replayed')::boolean); details := array_append(details, q::text);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.cash_day(a, today);
    names := array_append(names, 'the cash of a customer enters the drawer (500 + 100)'::text);
    oks := array_append(oks, (select (e ->> 'amount')::numeric from jsonb_array_elements(j -> 'expected') e where e ->> 'method' = 'cash') = 600
                             and (j ->> 'customer_cash_in')::numeric = 100);
    details := array_append(details, j::text);
    begin perform public.pay_supplier(a, gen_random_uuid(), public.save_supplier(a, null, 'Fournisseur 062'), 10, 'credit');
      got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a supplier is not paid with credit'::text); oks := array_append(oks, got = 'invalid_payment'); details := array_append(details, got);

    step := 'opening and statement';
    perform public.set_customer_opening(a, c1, 1000, today - 10);
    j := public.customer_statement(a, c1);
    names := array_append(names, 'statement: opening 1000, sale 300, payment 100, balance 1200'::text);
    oks := array_append(oks, (j ->> 'balance')::numeric = 1200 and jsonb_array_length(j -> 'rows') = 2
      and (j -> 'rows' -> 0 ->> 'balance')::numeric = 1300 and (j -> 'rows' -> 1 ->> 'balance')::numeric = 1200
      and j -> 'rows' -> 0 ->> 'details' = 'TEST062 A × 8');
    details := array_append(details, j::text);

    step := 'change of payment';
    perform public.sell_cart(a, t3, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0, '[{"method":"cash","amount":100}]'::jsonb);
    perform public.change_sale_payments(a, t3, jsonb_build_array(jsonb_build_object('method', 'credit', 'amount', 100, 'customer_id', c2)));
    select (e ->> 'balance')::numeric into q from jsonb_array_elements(public.list_customers(a)) e where e ->> 'id' = c2::text;
    names := array_append(names, 'cash corrected to credit'::text); oks := array_append(oks, q = 300); details := array_append(details, q::text);
    begin perform public.change_sale_payments(a, t3, '[{"method":"credit","amount":100}]'::jsonb); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'corrected to credit without a customer refused'::text); oks := array_append(oks, got = 'customer_required'); details := array_append(details, got);
    perform public.change_sale_payments(a, t3, jsonb_build_array(jsonb_build_object('method', 'credit', 'amount', 100, 'customer_id', c1)));
    select (e ->> 'balance')::numeric into q from jsonb_array_elements(public.list_customers(a)) e where e ->> 'id' = c2::text;
    names := array_append(names, 'the debt moves to the other customer'::text); oks := array_append(oks, q = 200); details := array_append(details, q::text);
    perform public.change_sale_payments(a, t3, '[{"method":"cash","amount":100}]'::jsonb);
    select (e ->> 'balance')::numeric into q from jsonb_array_elements(public.list_customers(a)) e where e ->> 'id' = c1::text;
    names := array_append(names, 'credit corrected back to cash'::text); oks := array_append(oks, q = 1200); details := array_append(details, q::text);

    step := 'closing';
    perform public.close_cash(a, today, '[{"method":"cash","counted":700},{"method":"credit","counted":0}]'::jsonb, null, k);
    j := public.cash_day(a, today);
    got := (select e::text from jsonb_array_elements(j -> 'closes' -> 0 -> 'lines') e where e ->> 'method' = 'credit');
    names := array_append(names, 'closing: credit counts itself, no difference'::text);
    oks := array_append(oks, (select (e ->> 'difference')::numeric from jsonb_array_elements(j -> 'closes' -> 0 -> 'lines') e where e ->> 'method' = 'credit') = 0
      and (select (e ->> 'difference')::numeric from jsonb_array_elements(j -> 'closes' -> 0 -> 'lines') e where e ->> 'method' = 'cash') = 0);
    details := array_append(details, coalesce(got, 'null'));

    step := 'viewer and archive';
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.pay_customer(a, gen_random_uuid(), c1, 1, 'cash'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'viewer reads the accounts, records nothing'::text);
    oks := array_append(oks, got = 'viewer_read_only' and jsonb_array_length(public.list_customers(a)) = 2
                             and (public.customer_statement(a, c2) ->> 'balance')::numeric = 200);
    details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.delete_customer(a, c1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a customer with movements is not deleted'::text); oks := array_append(oks, got = 'customer_has_movements'); details := array_append(details, got);
    perform public.archive_customer(a, c2, true);
    begin perform public.sell_cart(a, gen_random_uuid(), jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0,
      jsonb_build_array(jsonb_build_object('method', 'credit', 'amount', 100, 'customer_id', c2))); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'no new credit for an archived customer'::text); oks := array_append(oks, got = 'customer_not_found'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o2, true);
    begin perform public.customer_statement(b, c1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'another pharmacy reads nothing'::text); oks := array_append(oks, got = 'customer_not_found'); details := array_append(details, got);
    begin execute 'select count(*) from private.customers' into n; got := n::text; exception when others then got := 'denied'; end;
    names := array_append(names, 'no direct read of the table'::text); oks := array_append(oks, got = 'denied'); details := array_append(details, got);

    perform set_config('role', 'postgres', true);
    select count(*) into n from pg_class c where c.relnamespace = 'private'::regnamespace
      and c.relname in ('customers', 'customer_payments') and c.relrowsecurity;
    names := array_append(names, 'row level security on the two tables'::text); oks := array_append(oks, n = 2); details := array_append(details, n::text);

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

select * from pg_temp.test_062();
