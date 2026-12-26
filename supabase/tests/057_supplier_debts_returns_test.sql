-- Dawaï — test of 057_supplier_debts_returns. Paste into the SQL Editor (after 057) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_057()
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
  as_o text; as_w text; as_v text;
  a uuid; m1 uuid; m2 uuid; s1 uuid;
  i1 uuid := gen_random_uuid(); i2 uuid := gen_random_uuid();
  l1 uuid := gen_random_uuid(); l2 uuid := gen_random_uuid(); l3 uuid := gen_random_uuid();
  p1 uuid := gen_random_uuid(); r1 uuid := gen_random_uuid(); r2 uuid := gen_random_uuid();
  j jsonb; got text; n int; q numeric;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't057.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 057"}'),
      (w, 't057.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 057"}'),
      (v, 't057.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 057","account_kind":"viewer"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 057', 'ksar', o) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, o, 'owner', 'active'), (a, w, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    insert into public.medicines (name, verified) values ('TEST057 A', true) returning id into m1;
    insert into public.medicines (name, verified) values ('TEST057 B', true) returning id into m2;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);

    step := 'invoices';
    s1 := public.save_supplier(a, null, 'Fournisseur 057');
    -- Invoice 1 (credit, due in 3 days): A x10 = 1000 dated, B x3 = 100 undated, discount 110 -> A 900, B 90.
    perform public.save_purchase_draft(a, jsonb_build_object('id', i1, 'supplier_id', s1, 'ref', '1', 'date', today, 'terms', 'credit',
      'due_date', today + 3, 'discount', 110, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', l1, 'medicine_id', m1, 'quantity', 10, 'cost_total', 1000, 'sale_price', 150, 'expires_on', today + 300, 'batch_no', 'X1'),
        jsonb_build_object('id', l2, 'medicine_id', m2, 'quantity', 3, 'cost_total', 100, 'sale_price', 50))));
    perform public.approve_purchase(a, i1, 1);
    -- Invoice 2 (credit, due in 30 days): A x2 = 300.
    perform public.save_purchase_draft(a, jsonb_build_object('id', i2, 'supplier_id', s1, 'ref', '2', 'date', today, 'terms', 'credit',
      'due_date', today + 30, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', l3, 'medicine_id', m1, 'quantity', 2, 'cost_total', 300, 'sale_price', 200, 'expires_on', today + 500))));
    perform public.approve_purchase(a, i2, 1);

    j := public.purchase_alerts(a);
    names := array_append(names, 'alert: only the invoice due within 7 days (990)'::text);
    oks := array_append(oks, (j ->> 'count')::int = 1 and (j ->> 'total')::numeric = 990 and (j ->> 'overdue')::int = 0);
    details := array_append(details, j::text);

    step := 'rights';
    perform set_config('request.jwt.claims', as_w, true);
    got := '';
    begin perform public.pay_supplier(a, gen_random_uuid(), s1, 10, 'cash'); got := got || 'pay:OK ';
    exception when others then got := got || 'pay:' || sqlerrm || ' '; end;
    begin perform public.return_purchase(a, gen_random_uuid(), i1, jsonb_build_array(jsonb_build_object('line_id', l1, 'quantity', 1)));
      got := got || 'return:OK '; exception when others then got := got || 'return:' || sqlerrm || ' '; end;
    begin perform public.purchase_alerts(a); got := got || 'alerts:OK '; exception when others then got := got || 'alerts:' || sqlerrm || ' '; end;
    begin perform public.purchase_stats(a, today, today); got := got || 'stats:OK'; exception when others then got := got || 'stats:' || sqlerrm; end;
    names := array_append(names, 'worker: no payment, no return, no debt, no figures'::text);
    oks := array_append(oks, got = 'pay:not_owner return:not_owner alerts:not_owner stats:not_owner'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.pay_supplier(a, gen_random_uuid(), s1, 10, 'cash'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'viewer reads the alert, cannot pay'::text);
    oks := array_append(oks, got = 'viewer_read_only' and (public.purchase_alerts(a) ->> 'count')::int = 1);
    details := array_append(details, got);

    step := 'payments';
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.pay_supplier(a, gen_random_uuid(), s1, 1291, 'cash'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'paying more than the debt (1290) refused'::text); oks := array_append(oks, got = 'amount_too_high'); details := array_append(details, got);
    begin perform public.pay_supplier(a, gen_random_uuid(), s1, 10, 'cheque'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'unknown method refused'::text); oks := array_append(oks, got = 'invalid_payment'); details := array_append(details, got);

    j := public.pay_supplier(a, p1, s1, 1100, 'cash');
    perform set_config('role', 'postgres', true);
    names := array_append(names, '1100 on the supplier: the earliest due first (990), then 110'::text);
    oks := array_append(oks, private.invoice_outstanding(i1) = 0 and private.invoice_outstanding(i2) = 190);
    details := array_append(details, format('%s / %s', private.invoice_outstanding(i1), private.invoice_outstanding(i2)));
    perform set_config('role', 'authenticated', true);
    j := public.pay_supplier(a, p1, s1, 1100, 'cash');
    names := array_append(names, 'the same payment sent twice is recorded once'::text);
    oks := array_append(oks, (j ->> 'replayed')::boolean and (public.get_purchase(a, i2) ->> 'outstanding')::numeric = 190);
    details := array_append(details, j::text);
    j := public.pay_supplier(a, gen_random_uuid(), s1, 90, 'masrvi', i2, 'TX-1');
    names := array_append(names, 'part of one invoice with another method'::text);
    oks := array_append(oks, (j ->> 'remaining')::numeric = 100); details := array_append(details, j::text);

    step := 'till';
    j := public.cash_day(a, today);
    names := array_append(names, 'the till: cash paid to the supplier goes out, Masrvi does not touch it'::text);
    oks := array_append(oks, (j ->> 'supplier_cash_out')::numeric = 1100
      and (select (e.value ->> 'amount')::numeric from jsonb_array_elements(j -> 'expected') e where e.value ->> 'method' = 'cash') = -1100
      and not exists (select 1 from jsonb_array_elements(j -> 'expected') e where e.value ->> 'method' = 'masrvi'));
    details := array_append(details, j::text);

    step := 'return';
    begin
      perform public.return_purchase(a, gen_random_uuid(), i1, jsonb_build_array(jsonb_build_object('line_id', l1, 'quantity', 11)));
      got := 'no error';
    exception when others then got := sqlerrm; end;
    names := array_append(names, 'returning more than bought refused'::text); oks := array_append(oks, got = 'invalid_quantity'); details := array_append(details, got);

    -- Invoice 1 is fully paid: the value comes back as money. A: 900 * 4/10 = 360.
    j := public.return_purchase(a, r1, i1, jsonb_build_array(jsonb_build_object('line_id', l1, 'quantity', 4)), 'cash', 'abîmé');
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'return on a paid invoice: 360 back in cash, no debt change'::text);
    oks := array_append(oks, (j ->> 'refund_amount')::numeric = 360 and (j ->> 'debt_reduction')::numeric = 0);
    details := array_append(details, j::text);
    names := array_append(names, 'the boxes left the same batch (lot X1: 10 -> 6), the other batch untouched'::text);
    oks := array_append(oks, (select quantity from private.stock_batches where pharmacy_id = a and medicine_id = m1 and batch_no = 'X1') = 6
      and (select quantity from private.stock_batches where pharmacy_id = a and medicine_id = m1 and batch_no is null) = 2
      and (select quantity from public.inventory where pharmacy_id = a and medicine_id = m1) = 8);
    details := array_append(details, coalesce((select string_agg(format('%s:%s', coalesce(batch_no, '-'), quantity), ',') from private.stock_batches
                                                where pharmacy_id = a and medicine_id = m1), 'none'));
    perform set_config('role', 'authenticated', true);
    j := public.return_purchase(a, r1, i1, jsonb_build_array(jsonb_build_object('line_id', l1, 'quantity', 4)));
    names := array_append(names, 'the same return sent twice is recorded once'::text);
    oks := array_append(oks, (j ->> 'replayed')::boolean); details := array_append(details, j::text);

    -- Invoice 2 owes 100: returning 1 of 2 (150) lowers the debt by 100 and 50 comes back.
    j := public.return_purchase(a, r2, i2, jsonb_build_array(jsonb_build_object('line_id', l3, 'quantity', 1)), 'bankily');
    names := array_append(names, 'return above what is owed: debt first (100), the rest refunded (50)'::text);
    oks := array_append(oks, (j ->> 'debt_reduction')::numeric = 100 and (j ->> 'refund_amount')::numeric = 50
      and (public.get_purchase(a, i2) ->> 'outstanding')::numeric = 0);
    details := array_append(details, j::text);

    -- Sell 2 of B (undated): only 1 left to return.
    perform public.sell_cart(a, gen_random_uuid(), jsonb_build_array(jsonb_build_object('medicine_id', m2, 'quantity', 2)), 0,
      '[{"method":"cash","amount":100}]');
    begin
      perform public.return_purchase(a, gen_random_uuid(), i1, jsonb_build_array(jsonb_build_object('line_id', l2, 'quantity', 2)));
      got := 'no error';
    exception when others then got := sqlerrm; end;
    names := array_append(names, 'boxes already sold cannot be returned'::text); oks := array_append(oks, got = 'insufficient_stock'); details := array_append(details, got);

    j := public.cash_day(a, today);
    names := array_append(names, 'the till: sale 100 - paid 1100 + refund 360 = -640'::text);
    oks := array_append(oks, (select (e.value ->> 'amount')::numeric from jsonb_array_elements(j -> 'expected') e where e.value ->> 'method' = 'cash') = -640
      and (j ->> 'supplier_cash_in')::numeric = 360);
    details := array_append(details, (j -> 'expected')::text);
    perform public.close_cash(a, today, '[{"method":"cash","counted":0}]');
    j := public.cash_day(a, today);
    names := array_append(names, 'the day can be closed'::text);
    oks := array_append(oks, jsonb_array_length(j -> 'closes') = 1); details := array_append(details, (j -> 'closes')::text);

    step := 'figures';
    j := public.purchase_stats(a, today, today);
    -- purchases 990 + 300; returns 360 + 150; debt 0; stock: A 6 x 90 + 1 x 150 = 690, B 1 x 30
    names := array_append(names, 'figures: purchases, returns, debt, top supplier'::text);
    oks := array_append(oks, (j ->> 'purchases')::numeric = 1290 and (j ->> 'invoices')::int = 2 and (j ->> 'returns')::numeric = 510
      and (j ->> 'debt')::numeric = 0 and j -> 'top_suppliers' -> 0 ->> 'name' = 'Fournisseur 057');
    details := array_append(details, j::text);
    names := array_append(names, 'stock value at purchase price'::text);
    oks := array_append(oks, (j ->> 'stock_value')::numeric = 720 and (j ->> 'unpriced_boxes')::int = 0);
    details := array_append(details, format('%s / %s', j ->> 'stock_value', j ->> 'unpriced_boxes'));
    perform set_config('request.jwt.claims', as_v, true);
    names := array_append(names, 'viewer reads the figures'::text);
    oks := array_append(oks, (public.purchase_stats(a, today, today) ->> 'purchases')::numeric = 1290);
    details := array_append(details, '-'::text);

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
      oks := array_append(oks, false);
      details := array_append(details, format('SQLSTATE %s: %s (step: %s, after: %s)', sqlstate, sqlerrm, step,
        coalesce(names[array_length(names, 1)], 'setup')));
    end if;
  end;
  return query
    select t.t_name, case when t.t_ok then 'نجح' else 'فشل' end, t.t_detail
    from unnest(names, oks, details) with ordinality as t(t_name, t_ok, t_detail, t_i)
    order by t.t_i;
end;
$fn$;

select * from pg_temp.test_057();
