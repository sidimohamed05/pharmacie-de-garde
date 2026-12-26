-- Dawaï — test of 064_debt_by_invoice_date. Paste into the SQL Editor (after 064) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_064()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid();
  as_o text;
  a uuid; m uuid; med uuid; s uuid; s2 uuid; c uuid;
  old1 uuid := gen_random_uuid(); same1 uuid := gen_random_uuid(); new1 uuid := gen_random_uuid(); cash1 uuid := gen_random_uuid();
  line1 uuid := gen_random_uuid();
  j jsonb; got text; q numeric; n int;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data)
    values (o, 't064.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 064"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 064', 'ksar', o) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, o, 'owner', 'active');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    insert into public.medicines (name, verified) values ('TEST064 A', true) returning id into m;
    insert into public.medicines (name, verified) values ('TEST064 B', true) returning id into med;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, m, 10, 100);
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);

    -- The balance: 1000, as of 10 days ago.
    step := 'balance';
    s := public.save_supplier(a, null, 'Grossiste Alpha');
    perform public.set_supplier_opening(a, s, 1000, today - 10);

    step := 'the exact case: bought before the balance date, due after it, uploaded later';
    perform public.gti_apply(a, gen_random_uuid(), 'f.xlsx', jsonb_build_array(
      jsonb_build_object('party', 'Grossiste Alpha', 'code', '1/26', 'amount', '300', 'due', (today - 15)::text),
      jsonb_build_object('party', 'Grossiste Alpha', 'code', '2/26', 'amount', '40', 'due', (today - 10)::text)),
      (select jsonb_build_array(jsonb_build_object('key', e ->> 'key', 'kind', 'supplier'))
       from jsonb_array_elements(public.gti_preview(a, jsonb_build_array(jsonb_build_object('party', 'Grossiste Alpha', 'code', '1/26',
         'amount', '300', 'due', (today - 15)::text))) -> 'parties') e));
    q := (public.supplier_statement(a, s) ->> 'balance')::numeric;
    names := array_append(names, 'GTI lines dated before or on the balance date, uploaded after it: debt stays 1000'::text);
    oks := array_append(oks, q = 1000); details := array_append(details, q::text);
    perform public.save_purchase_draft(a, jsonb_build_object('id', old1, 'supplier_id', s, 'ref', 'F-OLD', 'date', today - 15, 'terms', 'credit',
      'due_date', today + 3, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', line1, 'medicine_id', med, 'quantity', 5, 'cost_total', 500, 'sale_price', 150))));
    perform public.approve_purchase(a, old1, 1);
    perform public.save_purchase_draft(a, jsonb_build_object('id', same1, 'supplier_id', s, 'ref', 'F-SAME', 'date', today - 10, 'terms', 'credit',
      'due_date', today + 3, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', med, 'quantity', 1, 'cost_total', 80, 'sale_price', 150))));
    perform public.approve_purchase(a, same1, 1);
    q := (public.supplier_statement(a, s) ->> 'balance')::numeric;
    names := array_append(names, 'Dawaï invoices dated before or on the balance date, entered after it: debt stays 1000'::text);
    oks := array_append(oks, q = 1000); details := array_append(details, q::text);
    perform public.save_purchase_draft(a, jsonb_build_object('id', new1, 'supplier_id', s, 'ref', 'F-NEW', 'date', today - 9, 'terms', 'credit',
      'due_date', today + 3, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', med, 'quantity', 2, 'cost_total', 200, 'sale_price', 150))));
    perform public.approve_purchase(a, new1, 1);
    j := public.supplier_statement(a, s);
    names := array_append(names, 'the day after the balance date is counted: 1200'::text);
    oks := array_append(oks, (j ->> 'balance')::numeric = 1200 and (j ->> 'total_debit')::numeric = 200); details := array_append(details, j ->> 'balance');
    names := array_append(names, 'the old lines stay in the statement, marked as for the record'::text);
    oks := array_append(oks, (select count(*) from jsonb_array_elements(j -> 'rows') e where not (e ->> 'counted')::boolean) = 4
      and jsonb_array_length(j -> 'rows') = 5);
    details := array_append(details, j -> 'rows' #>> '{}');
    j := public.get_purchase(a, old1);
    names := array_append(names, 'an old invoice says it is inside the balance, nothing is owed on it'::text);
    oks := array_append(oks, (j ->> 'in_opening')::boolean and (j ->> 'outstanding')::numeric = 0
      and (public.purchase_alerts(a) ->> 'total')::numeric = 200);
    details := array_append(details, j ->> 'outstanding');

    step := 'cash invoice inside the balance';
    perform public.save_purchase_draft(a, jsonb_build_object('id', cash1, 'supplier_id', s, 'ref', 'F-CASH', 'date', today - 20, 'terms', 'cash',
      'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', med, 'quantity', 1, 'cost_total', 70, 'sale_price', 150))));
    perform public.approve_purchase(a, cash1, 1, 'cash');
    q := (public.supplier_statement(a, s) ->> 'balance')::numeric;
    names := array_append(names, 'an old cash invoice neither raises nor lowers the debt'::text);
    oks := array_append(oks, q = 1200); details := array_append(details, q::text);

    step := 'payment and return';
    perform public.pay_supplier(a, gen_random_uuid(), s, 300, 'cash');
    q := (public.supplier_statement(a, s) ->> 'balance')::numeric;
    names := array_append(names, 'a payment made after lowers the debt: 900'::text); oks := array_append(oks, q = 900); details := array_append(details, q::text);
    j := public.return_purchase(a, gen_random_uuid(), old1, jsonb_build_array(jsonb_build_object('line_id', line1, 'quantity', 1)));
    q := (public.supplier_statement(a, s) ->> 'balance')::numeric;
    names := array_append(names, 'a return of an old invoice lowers the balance, nothing is refunded: 800'::text);
    oks := array_append(oks, q = 800 and (j ->> 'debt_reduction')::numeric = 100 and (j ->> 'refund_amount')::numeric = 0);
    details := array_append(details, q::text || ' ' || j::text);
    names := array_append(names, 'the list and the summary agree: 800'::text);
    oks := array_append(oks, (public.party_summary(a) ->> 'owed_suppliers')::numeric = 800
      and (select (e ->> 'debt')::numeric from jsonb_array_elements(public.list_suppliers(a)) e where e ->> 'name' = 'Grossiste Alpha') = 800);
    details := array_append(details, public.party_summary(a)::text);
    names := array_append(names, 'the journal marks the old invoices as not counted'::text);
    oks := array_append(oks, (select count(*) from jsonb_array_elements(public.party_transactions(a, null, null, array['invoice'], null, null, 100) -> 'rows') e
                              where not (e ->> 'counted')::boolean) = 5);
    details := array_append(details, (public.party_transactions(a) ->> 'total_count'));

    step := 'no balance';
    s2 := public.save_supplier(a, null, 'Grossiste Sans Solde');
    perform public.save_purchase_draft(a, jsonb_build_object('id', gen_random_uuid(), 'supplier_id', s2, 'ref', 'X-1', 'date', today - 400, 'terms', 'credit',
      'due_date', today, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', med, 'quantity', 1, 'cost_total', 90, 'sale_price', 150))));
    perform public.approve_purchase(a, (select (e ->> 'id')::uuid from jsonb_array_elements(public.list_purchases(a, s2) -> 'invoices') e), 1);
    q := (public.supplier_statement(a, s2) ->> 'balance')::numeric;
    names := array_append(names, 'without an opening balance every Dawaï invoice counts'::text); oks := array_append(oks, q = 90); details := array_append(details, q::text);

    step := 'customer';
    c := public.save_customer(a, null, 'Client Beta', '', 'person', null, '');
    perform public.sell_cart(a, gen_random_uuid(), jsonb_build_array(jsonb_build_object('medicine_id', m, 'quantity', 1)), 0,
      jsonb_build_array(jsonb_build_object('method', 'credit', 'amount', 100, 'customer_id', c)));
    perform public.set_customer_opening(a, c, 500, today);
    q := (public.customer_statement(a, c) ->> 'balance')::numeric;
    names := array_append(names, 'a credit sale already made when today''s balance is typed is inside it: 500'::text);
    oks := array_append(oks, q = 500); details := array_append(details, q::text);
    -- One transaction has one now(): the balance and the first sale are moved back, as two requests would be.
    perform set_config('role', 'postgres', true);
    update private.sale_tickets set sold_at = sold_at - interval '1 hour' where pharmacy_id = a;
    update private.customers set opening_set_at = now() - interval '1 minute' where id = c;
    perform set_config('role', 'authenticated', true);
    perform public.sell_cart(a, gen_random_uuid(), jsonb_build_array(jsonb_build_object('medicine_id', m, 'quantity', 1)), 0,
      jsonb_build_array(jsonb_build_object('method', 'credit', 'amount', 100, 'customer_id', c)));
    perform public.pay_customer(a, gen_random_uuid(), c, 50, 'cash');
    j := public.customer_statement(a, c);
    names := array_append(names, 'a sale and a payment made after it count: 550'::text);
    oks := array_append(oks, (j ->> 'balance')::numeric = 550 and (j ->> 'total_debit')::numeric = 100 and (j ->> 'total_credit')::numeric = 50);
    details := array_append(details, j ->> 'balance');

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

select * from pg_temp.test_064();
