-- Dawaï — test of 071_sale_invoices. Paste into the SQL Editor (after 071) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح » (24 rows).
-- One session cannot press twice at once: real concurrency is tested by supabase/tests/local/invoice_concurrency.sh.
create or replace function pg_temp.test_071()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid(); w uuid := gen_random_uuid(); v uuid := gen_random_uuid(); x uuid := gen_random_uuid();
  as_o text; as_w text; as_v text; as_x text;
  a uuid; b uuid; m1 uuid; m2 uuid; cust uuid;
  t1 uuid := gen_random_uuid(); t2 uuid := gen_random_uuid(); t3 uuid := gen_random_uuid();
  t4 uuid := gen_random_uuid(); t5 uuid := gen_random_uuid(); t6 uuid := gen_random_uuid();
  bx uuid := gen_random_uuid();
  l1 uuid; j jsonb; k jsonb; got text; n int; q int; before jsonb; after jsonb; keys uuid[] := '{}'; nums int[];
  y text := extract(year from (now() at time zone 'Africa/Nouakchott'))::int::text;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't071.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 071"}'),
      (w, 't071.w@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 071"}'),
      (v, 't071.v@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 071","account_kind":"viewer"}'),
      (x, 't071.x@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 071"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 071', 'ksar', o) returning id into a;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 071 B', 'ksar', x) returning id into b;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, w, 'worker', 'active'), (b, x, 'owner', 'active')
    on conflict (pharmacy_id, user_id) do nothing;
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id in (a, b);
    insert into public.medicines (name, form, barcode, verified) values ('TEST071 ALPHA', 'Cp', '6007100000013', true) returning id into m1;
    insert into public.medicines (name, verified) values ('TEST071 BETA', true) returning id into m2;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values
      (a, m1, 500, 100), (a, m2, 500, 40), (b, m1, 50, 100);
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);

    step := 'settings';
    j := public.get_invoice_settings(a);
    names := array_append(names, 'before saving: the pharmacy name, saved = false'::text);
    oks := array_append(oks, j ->> 'name' = 'Test 071' and not (j ->> 'saved')::boolean); details := array_append(details, j::text);
    perform public.set_invoice_settings(a, ' Pharmacie Test ', '01234567', array['22 45 67 89', '', '+222 36 00 00 00'],
                                        'BMCI', '00011-0002', 'data:image/png;base64,iVBORw0KGgo=');
    perform set_config('request.jwt.claims', as_w, true);
    j := public.get_invoice_settings(a);
    names := array_append(names, 'the worker reads what the owner saved, two phones'::text);
    oks := array_append(oks, j ->> 'name' = 'Pharmacie Test' and j ->> 'nif' = '01234567' and jsonb_array_length(j -> 'phones') = 2
      and j ->> 'bank_account' = '00011-0002' and j ->> 'logo' like 'data:image/png%');
    details := array_append(details, j::text);
    begin perform public.set_invoice_settings(a, 'X', null, '{}', null, null, null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a worker does not change the header'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.set_invoice_settings(a, 'X', null, '{}', null, null, 'https://example.com/logo.png'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a logo that is not an image is refused'::text); oks := array_append(oks, got = 'invalid_input'); details := array_append(details, got);

    step := 'sales';
    perform public.sell_cart(a, t1, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 3),
                                                      jsonb_build_object('medicine_id', m2, 'quantity', 2)), 30,
                             '[{"method":"cash","amount":350}]');
    perform public.sell_cart(a, t2, jsonb_build_array(jsonb_build_object('medicine_id', m2, 'quantity', 1)), 0, '[{"method":"cash","amount":40}]');
    perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_cart(a, t3, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0, '[{"method":"cash","amount":100}]');
    perform set_config('role', 'postgres', true);
    select jsonb_build_object('stock', (select jsonb_agg(quantity order by medicine_id) from public.inventory where pharmacy_id = a),
                              'sales', (select jsonb_agg(to_jsonb(s) order by s.id) from private.sales s where s.pharmacy_id = a),
                              'payments', (select jsonb_agg(to_jsonb(p) order by p.id) from private.sale_payments p
                                           join private.sale_tickets t on t.id = p.ticket_id where t.pharmacy_id = a))
    into before;
    n := (select count(*) from private.sale_invoice_counters where pharmacy_id = a);
    perform set_config('role', 'authenticated', true);

    step := 'first invoice';
    perform set_config('request.jwt.claims', as_o, true);
    j := public.sale_invoice(a, t1);
    names := array_append(names, 'a sale alone has no invoice and no number is taken'::text);
    oks := array_append(oks, j is null and n = 0); details := array_append(details, coalesce(j::text, 'null') || ' / counters ' || n);
    j := public.create_sale_invoice(a, t1);
    names := array_append(names, 'first invoice: FAC-year-0001, Client cash'::text);
    oks := array_append(oks, j ->> 'number' = 'FAC-' || y || '-0001' and j ->> 'customer' is null); details := array_append(details, j ->> 'number');
    names := array_append(names, 'lines and totals: 380, discount 30, net 350, code of the medicine'::text);
    oks := array_append(oks, jsonb_array_length(j -> 'lines') = 2 and (j ->> 'subtotal')::numeric = 380 and (j ->> 'discount')::numeric = 30
      and (j ->> 'total')::numeric = 350 and j -> 'lines' -> 0 ->> 'code' = '6007100000013' and j -> 'lines' -> 0 ->> 'name' = 'TEST071 ALPHA Cp'
      and (j -> 'lines' -> 0 ->> 'subtotal')::numeric = 300);
    details := array_append(details, j::text);
    k := public.create_sale_invoice(a, t1, 'Somebody else');
    names := array_append(names, 'asked again: the same invoice, unchanged'::text);
    oks := array_append(oks, k = j and public.sale_invoice(a, t1) = j); details := array_append(details, k ->> 'number');
    perform public.set_invoice_settings(a, 'New name', null, '{}', null, null, null);
    k := public.sale_invoice(a, t1);
    names := array_append(names, 'the header of an issued invoice does not change'::text);
    oks := array_append(oks, k -> 'header' ->> 'name' = 'Pharmacie Test' and k -> 'header' ->> 'nif' = '01234567'); details := array_append(details, (k -> 'header')::text);

    step := 'worker';
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.create_sale_invoice(a, t2); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a worker gets no invoice of somebody else''s sale'::text); oks := array_append(oks, got = 'sale_not_found'); details := array_append(details, got);
    j := public.create_sale_invoice(a, t3, '  Mohamed Ould Ahmed ');
    names := array_append(names, 'the worker invoices his own sale, with a customer name: 0002'::text);
    oks := array_append(oks, j ->> 'number' = 'FAC-' || y || '-0002' and j ->> 'customer' = 'Mohamed Ould Ahmed'); details := array_append(details, j::text);

    step := 'viewer and stranger';
    perform set_config('request.jwt.claims', as_v, true);
    j := public.sale_invoice(a, t1);
    begin perform public.create_sale_invoice(a, t2); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the viewer reads an invoice but issues none'::text);
    oks := array_append(oks, j ->> 'number' = 'FAC-' || y || '-0001' and got = 'viewer_read_only'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.sale_invoice(a, t1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a stranger reads nothing'::text); oks := array_append(oks, got = 'not_member'); details := array_append(details, got);
    begin perform public.create_sale_invoice(b, t2); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'another pharmacy cannot invoice this sale'::text); oks := array_append(oks, got = 'sale_not_found'); details := array_append(details, got);
    perform public.sell_cart(b, bx, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0, '[{"method":"cash","amount":100}]');
    got := public.create_sale_invoice(b, bx) ->> 'number';
    names := array_append(names, 'each pharmacy counts on its own'::text); oks := array_append(oks, got = 'FAC-' || y || '-0001'); details := array_append(details, got);

    step := 'nothing else changed';
    perform set_config('role', 'postgres', true);
    select jsonb_build_object('stock', (select jsonb_agg(quantity order by medicine_id) from public.inventory where pharmacy_id = a),
                              'sales', (select jsonb_agg(to_jsonb(s) order by s.id) from private.sales s where s.pharmacy_id = a),
                              'payments', (select jsonb_agg(to_jsonb(p) order by p.id) from private.sale_payments p
                                           join private.sale_tickets t on t.id = p.ticket_id where t.pharmacy_id = a))
    into after;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'invoices change no stock, sale or payment'::text); oks := array_append(oks, before = after); details := array_append(details, 'compared'::text);

    step := 'returns';
    perform set_config('request.jwt.claims', as_o, true);
    select (l ->> 'sale_id')::uuid into l1
    from jsonb_array_elements(public.sale_tickets(a, (now() at time zone 'Africa/Nouakchott')::date, (now() at time zone 'Africa/Nouakchott')::date) -> 'tickets') e,
         jsonb_array_elements(e -> 'lines') l
    where (e ->> 'id')::uuid = t1 and (l ->> 'medicine_id')::uuid = m1;
    perform public.sell_cart(a, t4, jsonb_build_array(jsonb_build_object('medicine_id', m2, 'quantity', 1)), 0, '[{"method":"cash","amount":40}]');
    perform public.return_sale(a, gen_random_uuid(), t4);
    begin perform public.create_sale_invoice(a, t4); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a cancelled sale gets no invoice'::text); oks := array_append(oks, got = 'sale_returned'); details := array_append(details, got);
    -- A transaction's clock does not move: the return below is pushed after the issue of the invoice.
    perform set_config('role', 'postgres', true);
    update private.sale_invoices set issued_at = issued_at - interval '1 minute' where pharmacy_id = a and sale_key = t1;
    perform set_config('role', 'authenticated', true);
    perform public.return_sale(a, gen_random_uuid(), t1, jsonb_build_array(jsonb_build_object('sale_id', l1, 'quantity', 1)));
    j := public.sale_invoice(a, t1);
    names := array_append(names, 'a later return keeps the invoice and marks it'::text);
    oks := array_append(oks, (j ->> 'total')::numeric = 350 and j ->> 'returned' = 'partial'); details := array_append(details, j::text);

    step := 'credit customer';
    cust := public.save_customer(a, null, 'Client 071');
    perform public.sell_cart(a, t5, jsonb_build_array(jsonb_build_object('medicine_id', m2, 'quantity', 1)), 0,
                             jsonb_build_array(jsonb_build_object('method', 'credit', 'amount', 40, 'customer_id', cust)));
    j := public.create_sale_invoice(a, t5);
    names := array_append(names, 'the customer of a sale on credit is named: 0003'::text);
    oks := array_append(oks, j ->> 'customer' = 'Client 071' and j ->> 'number' = 'FAC-' || y || '-0003'); details := array_append(details, j::text);

    step := 'a failure gives the number back';
    perform public.sell_cart(a, t6, jsonb_build_array(jsonb_build_object('medicine_id', m2, 'quantity', 1)), 0, '[{"method":"cash","amount":40}]');
    begin
      perform public.create_sale_invoice(a, t6);
      raise exception 'undo_me';
    exception when others then
      if sqlerrm <> 'undo_me' then raise; end if;
    end;
    got := public.create_sale_invoice(a, t6) ->> 'number';
    names := array_append(names, 'a call that fails leaves no hole: 0004'::text); oks := array_append(oks, got = 'FAC-' || y || '-0004'); details := array_append(details, got);

    step := 'many';
    for i in 1 .. 30 loop
      keys := array_append(keys, gen_random_uuid());
      perform public.sell_cart(a, keys[i], jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0, '[{"method":"cash","amount":100}]');
      perform public.create_sale_invoice(a, keys[i]);
      perform public.create_sale_invoice(a, keys[i]);
    end loop;
    perform set_config('role', 'postgres', true);
    select array_agg(seq order by seq), count(distinct number) into nums, q from private.sale_invoices where pharmacy_id = a;
    names := array_append(names, '30 more sales pressed twice each: 34 numbers, 1 to 34, no double, no hole'::text);
    oks := array_append(oks, q = 34 and nums = array(select generate_series(1, 34))
      and (select last from private.sale_invoice_counters where pharmacy_id = a) = 34);
    details := array_append(details, nums::text);
    names := array_append(names, 'the database itself refuses a number twice'::text);
    begin
      update private.sale_invoices set seq = 1 where pharmacy_id = a and seq = 2;
      got := 'no error';
    exception when unique_violation then got := 'unique_violation'; end;
    oks := array_append(oks, got = 'unique_violation'); details := array_append(details, got);
    names := array_append(names, 'no direct access to the tables, none for anon'::text);
    oks := array_append(oks, not has_table_privilege('authenticated', 'private.sale_invoices', 'select')
      and not has_table_privilege('authenticated', 'private.sale_invoice_counters', 'update')
      and not has_table_privilege('authenticated', 'private.invoice_settings', 'select')
      and not has_function_privilege('anon', 'public.create_sale_invoice(uuid, uuid, text)', 'execute')
      and not has_function_privilege('anon', 'public.sale_invoice(uuid, uuid)', 'execute'));
    details := array_append(details, 'privileges'::text);

    step := 'locked';
    update private.subscriptions set ends_at = now() - interval '100 days' where pharmacy_id = a;
    perform set_config('role', 'authenticated', true);
    begin perform public.create_sale_invoice(a, t2); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'an expired subscription issues nothing'::text); oks := array_append(oks, got = 'subscription_inactive'); details := array_append(details, got);

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'the test ran to the end'::text);
      oks := array_append(oks, false);
      details := array_append(details, format('%s %s (after: %s)', sqlstate, sqlerrm, step));
    end if;
  end;
  return query
    select n_, case when ok_ then 'نجح'::text else 'فشل'::text end, d_
    from unnest(names, oks, details) with ordinality as u(n_, ok_, d_, i) order by i;
end;
$fn$;
select * from pg_temp.test_071();
