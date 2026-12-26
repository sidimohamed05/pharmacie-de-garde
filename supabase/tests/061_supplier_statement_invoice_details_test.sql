-- Dawaï — test of 061_supplier_statement_invoice_details. Paste into the SQL Editor (after 061) and run.
-- Everything it creates or changes is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_061()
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
  x uuid := gen_random_uuid();     -- owner of another pharmacy
  as_o text; as_w text; as_v text; as_x text;
  a uuid; b uuid; m1 uuid; m2 uuid;
  s1 uuid; s2 uuid;
  i1 uuid := gen_random_uuid(); i2 uuid := gen_random_uuid();
  l1 uuid := gen_random_uuid(); l2 uuid := gen_random_uuid(); l3 uuid := gen_random_uuid();
  f1 text; doc jsonb; j jsonb; r jsonb; got text; n int; q numeric; q2 numeric;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't061.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 061"}'),
      (w, 't061.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 061"}'),
      (v, 't061.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 061","account_kind":"viewer"}'),
      (x, 't061.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 061"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 061', 'ksar', o) returning id into a;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 061 B', 'ksar', x) returning id into b;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, w, 'worker', 'active'), (b, x, 'owner', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null
    where pharmacy_id in (a, b);
    insert into public.medicines (name, verified) values ('TEST061 ALPHA', true) returning id into m1;
    insert into public.medicines (name, verified) values ('TEST061 BETA', true) returning id into m2;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, m2, 5, 2345);
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;

    -- ------------------------------------------------------------------ margin rule
    step := 'rule';
    select to_jsonb(s) into j from private.pricing_settings s;
    names := array_append(names, 'general rule is now 200, nearest ouguiya'::text);
    oks := array_append(oks, (j ->> 'threshold')::numeric = 200 and j ->> 'rounding_mode' = 'nearest'); details := array_append(details, j::text);
    update private.pricing_settings set low_rate = 25, high_rate = 15 where true;

    got := concat_ws(' ', private.suggest_sale_price(a, 100), private.suggest_sale_price(a, 199.99), private.suggest_sale_price(a, 200),
                     private.suggest_sale_price(a, 280.94), private.suggest_sale_price(a, 0.2), coalesce(private.suggest_sale_price(a, null)::text, 'null'));
    names := array_append(names, '25% under 200, 15% from 200, nearest: 100→125, 199.99→250, 200→230, 280.94→323, 0.2→1'::text);
    oks := array_append(oks, got = '125 250 230 323 1 null'); details := array_append(details, got);

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.set_pharmacy_pricing(a, null, null, null, 'up5');
    q := (j ->> 'rounding')::numeric;
    perform set_config('role', 'postgres', true);
    got := concat_ws(' ', private.suggest_sale_price(a, 280.94), private.suggest_sale_price(b, 280.94), q);
    names := array_append(names, 'a pharmacy rounds up to 5 (325); the others keep the nearest (323)'::text);
    oks := array_append(oks, got = '325 323 5'); details := array_append(details, got);

    perform set_config('role', 'authenticated', true);
    j := public.set_pharmacy_pricing(a, 30, 20, 300, 'none');
    perform set_config('role', 'postgres', true);
    got := concat_ws(' ', trim_scale(private.suggest_sale_price(a, 280.94)), trim_scale(private.suggest_sale_price(a, 300.01)));
    names := array_append(names, 'own threshold 300, 30/20, no rounding: 280.94→365.23, 300.01→360.02'::text);
    oks := array_append(oks, got = '365.23 360.02' and (j ->> 'custom')::boolean and (j ->> 'default_threshold')::numeric = 200); details := array_append(details, got);

    perform set_config('role', 'authenticated', true);
    begin perform public.set_pharmacy_pricing(a, null, null, null, 'up7'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'unknown rounding method refused'::text); oks := array_append(oks, got = 'invalid_rate'); details := array_append(details, got);
    j := public.set_pharmacy_pricing(a, null, null);
    names := array_append(names, 'back to the general rule'::text);
    oks := array_append(oks, not (j ->> 'custom')::boolean and (j ->> 'threshold')::numeric = 200 and j ->> 'rounding_mode' = 'nearest'); details := array_append(details, j::text);
    begin perform public.admin_set_pricing(200, 25, 15, 'nearest'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the general rule stays the supervisor''s'::text); oks := array_append(oks, got = 'not_admin'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    select sale_price into q from public.inventory where pharmacy_id = a and medicine_id = m2;
    names := array_append(names, 'current stock prices are not touched'::text); oks := array_append(oks, q = 2345); details := array_append(details, q::text);
    perform set_config('role', 'authenticated', true);

    -- ------------------------------------------------------------------ supplier
    step := 'supplier';
    s1 := public.save_supplier(a, null, 'ESMV 061', '22000001', null, null, null, '0176', 'Ahmed', array['33000002', ' ', '44000003'], 'credit', 30);
    j := public.list_suppliers(a) -> 0;
    names := array_append(names, 'customer number, representative, phones, credit 30 days'::text);
    oks := array_append(oks, j ->> 'customer_no' = '0176' and j ->> 'rep_name' = 'Ahmed' and j -> 'other_phones' = '["33000002","44000003"]'::jsonb
                             and j ->> 'terms' = 'credit' and (j ->> 'credit_days')::int = 30);
    details := array_append(details, j::text);
    perform public.save_supplier(a, s1, 'ESMV 061', '22000001');
    j := public.list_suppliers(a) -> 0;
    names := array_append(names, 'an app not yet updated changes the supplier without erasing the new fields'::text);
    oks := array_append(oks, j ->> 'customer_no' = '0176' and jsonb_array_length(j -> 'other_phones') = 2 and j ->> 'terms' = 'credit'); details := array_append(details, j::text);
    begin perform public.save_supplier(a, s1, 'ESMV 061', p_terms => 'credit'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'credit without a number of days refused'::text); oks := array_append(oks, got = 'invalid_terms'); details := array_append(details, got);

    -- ------------------------------------------------------------------ opening balance
    step := 'opening';
    perform public.set_supplier_opening(a, s1, 889065.48, today - 30);
    j := public.list_suppliers(a) -> 0;
    names := array_append(names, 'opening balance 889 065.48 is owed'::text);
    oks := array_append(oks, (j ->> 'debt')::numeric = 889065.48 and (j ->> 'opening_balance')::numeric = 889065.48); details := array_append(details, j ->> 'debt');
    begin perform public.set_supplier_opening(a, s1, 10, today + 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a future date refused'::text); oks := array_append(oks, got = 'invalid_date'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.set_supplier_opening(a, s1, 1, today); got := 'no error'; exception when others then got := sqlerrm; end;
    j := public.list_suppliers(a) -> 0;
    names := array_append(names, 'worker: cannot set it, sees neither it nor the debt'::text);
    oks := array_append(oks, got = 'not_owner' and j -> 'opening_balance' = 'null'::jsonb and j -> 'debt' = 'null'::jsonb); details := array_append(details, got);

    -- ------------------------------------------------------------------ invoice: line discounts, reference
    step := 'draft';
    perform set_config('request.jwt.claims', as_o, true);
    -- 10 x 280.94 = 2809.40, remise 5% (140.47) -> 2668.93; 4 x 150.25 = 601.00, remise 1.50 -> 599.50
    doc := jsonb_build_object('id', i1, 'supplier_id', s1, 'ref', 'F-061', 'reference', ' BL 77 ', 'date', today, 'terms', 'credit',
      'due_date', today + 30, 'discount', 0, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', l1, 'medicine_id', m1, 'quantity', 10, 'cost_total', 2809.40, 'discount_kind', 'percent', 'discount_value', 5),
        jsonb_build_object('id', l2, 'medicine_id', m2, 'quantity', 4, 'cost_total', 601.00, 'discount_kind', 'amount', 'discount_value', 1.50)));
    n := public.save_purchase_draft(a, doc);
    j := public.get_purchase(a, i1);
    names := array_append(names, 'line discounts: percent and amount, to 2 decimals'::text);
    oks := array_append(oks, (j -> 'lines' -> 0 ->> 'cost_total')::numeric = 2668.93 and (j -> 'lines' -> 1 ->> 'cost_total')::numeric = 599.50
                             and (j -> 'lines' -> 0 ->> 'gross_total')::numeric = 2809.40 and j -> 'lines' -> 0 ->> 'discount_kind' = 'percent');
    details := array_append(details, (j -> 'lines')::text);
    names := array_append(names, 'reference, entry date and who entered it'::text);
    oks := array_append(oks, j ->> 'reference' = 'BL 77' and j ->> 'created_at' is not null and j ->> 'created_by' = 'Owner 061'); details := array_append(details, concat_ws(' / ', j ->> 'reference', j ->> 'created_by'));
    begin
      perform public.save_purchase_draft(a, jsonb_set(jsonb_set(doc, '{version}', to_jsonb(n)), '{lines,1,discount_value}', '601.01'));
      got := 'no error';
    exception when others then got := sqlerrm; end;
    names := array_append(names, 'a discount above the line refused'::text); oks := array_append(oks, got = 'invalid_discount'); details := array_append(details, got);

    -- a worker without approval saves the draft again: prices, discounts and reference stay
    perform set_config('request.jwt.claims', as_w, true);
    doc := jsonb_set(doc, '{version}', to_jsonb(n)) - 'reference';
    doc := jsonb_set(doc, '{lines}', jsonb_build_array(
      jsonb_build_object('id', l1, 'medicine_id', m1, 'quantity', 10),
      jsonb_build_object('id', l2, 'medicine_id', m2, 'quantity', 4)));
    n := public.save_purchase_draft(a, doc);
    j := public.get_purchase(a, i1);
    names := array_append(names, 'worker: sees no price and no discount'::text);
    oks := array_append(oks, j -> 'lines' -> 0 -> 'gross_total' = 'null'::jsonb and j -> 'lines' -> 0 -> 'discount_value' = 'null'::jsonb); details := array_append(details, (j -> 'lines' -> 0)::text);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.get_purchase(a, i1);
    names := array_append(names, 'what the manager typed was kept'::text);
    oks := array_append(oks, (j -> 'lines' -> 0 ->> 'cost_total')::numeric = 2668.93 and (j -> 'lines' -> 0 ->> 'discount_value')::numeric = 5 and j ->> 'reference' = 'BL 77');
    details := array_append(details, (j -> 'lines' -> 0)::text);
    perform public.approve_purchase(a, i1, n, null);
    j := public.get_purchase(a, i1);
    perform set_config('role', 'postgres', true);
    select sale_price into q from public.inventory where pharmacy_id = a and medicine_id = m1;
    select unit_cost into q2 from private.inventory_costs where pharmacy_id = a and medicine_id = m1;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'approved: total 3268.43, unit cost 266.89, suggested price 307 (15%, nearest)'::text);
    oks := array_append(oks, (j ->> 'total')::numeric = 3268.43 and q2 = 266.89 and q = 307); details := array_append(details, concat_ws(' / ', j ->> 'total', q2, q));

    -- ------------------------------------------------------------------ payments, return, statement
    step := 'statement';
    perform public.pay_supplier(a, gen_random_uuid(), s1, 89065.48, 'cash');
    r := public.supplier_statement(a, s1);
    names := array_append(names, 'a payment on the supplier pays the opening balance first'::text);
    oks := array_append(oks, (r ->> 'balance')::numeric = 803268.43 and (public.get_purchase(a, i1) ->> 'outstanding')::numeric = 3268.43);
    details := array_append(details, r ->> 'balance');
    begin perform public.set_supplier_opening(a, s1, 1000, today - 30); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the opening balance cannot go under what was paid on it'::text); oks := array_append(oks, got = 'opening_below_paid'); details := array_append(details, got);

    -- 800 000 (rest of the opening) + 1 000 of the invoice, in one payment
    perform public.pay_supplier(a, gen_random_uuid(), s1, 801000, 'cash');
    names := array_append(names, 'the rest goes to the invoice'::text);
    q := (public.get_purchase(a, i1) ->> 'outstanding')::numeric;
    oks := array_append(oks, q = 2268.43); details := array_append(details, q::text);
    perform public.return_purchase(a, gen_random_uuid(), i1, jsonb_build_array(jsonb_build_object('line_id', l1, 'quantity', 1)));
    r := public.supplier_statement(a, s1);
    select string_agg(concat_ws(':', e.value ->> 'kind', e.value ->> 'balance'), ' ' order by e.ord) into got
    from jsonb_array_elements(r -> 'rows') with ordinality as e(value, ord);
    names := array_append(names, 'statement: invoice, two payments (one line each), return, running balance'::text);
    oks := array_append(oks, got = 'invoice:892333.91 payment:803268.43 payment:2268.43 return:2001.54'
                             and (r ->> 'balance')::numeric = 2001.54 and (r ->> 'opening_balance')::numeric = 889065.48);
    details := array_append(details, got);
    j := public.list_suppliers(a) -> 0;
    names := array_append(names, 'the supplier list shows the same balance'::text);
    oks := array_append(oks, (j ->> 'debt')::numeric = 2001.54); details := array_append(details, j ->> 'debt');
    j := public.purchase_stats(a, today - 7, today);
    names := array_append(names, 'so do the statistics'::text); oks := array_append(oks, (j ->> 'debt')::numeric = 2001.54); details := array_append(details, j ->> 'debt');

    perform set_config('request.jwt.claims', as_v, true);
    r := public.supplier_statement(a, s1);
    names := array_append(names, 'viewer reads the statement'::text); oks := array_append(oks, jsonb_array_length(r -> 'rows') = 4); details := array_append(details, (r ->> 'balance'));
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.supplier_statement(a, s1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker: no statement'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.supplier_statement(a, s1); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.supplier_statement(b, s1); got := got || ' / no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'another pharmacy reads nothing'::text); oks := array_append(oks, got = 'not_owner / supplier_not_found'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_o, true);
    s2 := public.save_supplier(a, null, 'SOMAPHAR 061');
    perform public.set_supplier_opening(a, s2, 500, today);
    perform public.pay_supplier(a, gen_random_uuid(), s2, 100, 'cash');
    begin perform public.delete_supplier(a, s2); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a supplier with a payment is not deleted'::text); oks := array_append(oks, got = 'supplier_has_payments'); details := array_append(details, got);

    -- ------------------------------------------------------------------ photos: who may read / add / remove
    step := 'photos';
    f1 := a::text || '/' || i1::text || '/' || gen_random_uuid()::text || '.jpg';
    perform public.save_purchase_draft(a, jsonb_build_object('id', i2, 'supplier_id', s2, 'ref', 'D-061', 'date', today, 'terms', 'cash',
      'version', 0, 'lines', '[]'::jsonb));
    got := concat_ws(' ', private.invoice_file_allowed(f1, 'read'), private.invoice_file_allowed(f1, 'add'), private.invoice_file_allowed(f1, 'remove'));
    names := array_append(names, 'photos: the owner reads, adds, removes'::text); oks := array_append(oks, got = 't t t'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_v, true);
    got := concat_ws(' ', private.invoice_file_allowed(f1, 'read'), private.invoice_file_allowed(f1, 'add'), private.invoice_file_allowed(f1, 'remove'));
    names := array_append(names, 'the viewer only reads'::text); oks := array_append(oks, got = 't f f'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_w, true);
    got := concat_ws(' ', private.invoice_file_allowed(f1, 'read'), private.invoice_file_allowed(f1, 'add'), private.invoice_file_allowed(f1, 'remove'));
    names := array_append(names, 'a worker not allowed to approve: nothing'::text); oks := array_append(oks, got = 'f f f'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    perform public.set_purchase_settings(a, true);
    perform set_config('request.jwt.claims', as_w, true);
    got := concat_ws(' ', private.invoice_file_allowed(f1, 'read'), private.invoice_file_allowed(f1, 'add'), private.invoice_file_allowed(f1, 'remove'),
                     private.invoice_file_allowed(a::text || '/' || i2::text || '/' || gen_random_uuid()::text || '.jpg', 'remove'));
    names := array_append(names, 'an allowed worker reads and adds; removes on a draft only'::text); oks := array_append(oks, got = 't t f t'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_x, true);
    got := concat_ws(' ', private.invoice_file_allowed(f1, 'read'), private.invoice_file_allowed(f1, 'add'),
                     private.invoice_file_allowed(b::text || '/' || i1::text || '/' || gen_random_uuid()::text || '.jpg', 'add'),
                     private.invoice_file_allowed('x/y/z.jpg', 'read'));
    names := array_append(names, 'another pharmacy, a foreign invoice, a bad path: refused'::text); oks := array_append(oks, got = 'f f f f'); details := array_append(details, got);

    perform set_config('role', 'postgres', true);
    select count(*) into n from storage.buckets where id = 'purchase-invoices' and not public;
    select count(*) into q from pg_policies where schemaname = 'storage' and policyname like 'purchase_invoices_%';
    names := array_append(names, 'private bucket, three policies'::text); oks := array_append(oks, n = 1 and q = 3); details := array_append(details, concat_ws(' ', n, q));
    names := array_append(names, 'anon calls none of the new functions'::text);
    oks := array_append(oks, not has_function_privilege('anon', 'public.supplier_statement(uuid,uuid)', 'execute')
                             and not has_function_privilege('anon', 'public.set_supplier_opening(uuid,uuid,numeric,date)', 'execute')
                             and not has_function_privilege('anon', 'public.set_pharmacy_pricing(uuid,numeric,numeric,numeric,text)', 'execute'));
    details := array_append(details, 'privileges'::text);

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'unexpected error'::text);
      oks := array_append(oks, false);
      details := array_append(details, sqlstate || ' ' || sqlerrm || ' (step: ' || step || ')');
    end if;
  end;
  return query
    select n_, case when o_ then 'نجح'::text else 'فشل'::text end, d_
    from unnest(names, oks, details) as t(n_, o_, d_);
end;
$fn$;
select * from pg_temp.test_061();
