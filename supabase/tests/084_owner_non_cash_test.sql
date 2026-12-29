-- Dawaï — test of 084_owner_non_cash. Paste into the SQL Editor (after 084) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_084()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid(); w uuid := gen_random_uuid(); v uuid := gen_random_uuid();
  as_o text; as_w text; as_v text;
  a uuid; s1 uuid; m1 uuid; i1 uuid := gen_random_uuid();
  k1 uuid := gen_random_uuid(); k2 uuid := gen_random_uuid(); k3 uuid := gen_random_uuid();
  j jsonb; got text; q integer;
  d0 jsonb; d1 jsonb;          -- the money of the day, before and after
  today date := (now() at time zone 'Africa/Nouakchott')::date;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't084.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"O 084"}'),
      (w, 't084.w@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W 084"}'),
      (v, 't084.v@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"V 084","account_kind":"viewer"}');
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 084', 'ksar', o, 18.1, -15.97) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, o, 'owner', 'active'), (a, w, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    -- Two shifts today, so the exclusion is checked shift by shift too.
    insert into private.shift_settings (pharmacy_id, effective_from, starts) values (a, today, array['00:00', '12:00']::time[]);
    insert into public.medicines (name, form, verified) values ('TESTSANSCAISSE UN', null, true) returning id into m1;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    s1 := public.save_supplier(a, null, 'ZZZ FOURNISSEUR 084');
    -- 100 boxes bought 50 on credit (owed: 5000), sold 100. One box sold, 100 paid to the supplier in cash.
    perform public.save_purchase_draft(a, jsonb_build_object('id', i1, 'supplier_id', s1, 'ref', 'P-1', 'date', today, 'terms', 'credit',
      'due_date', today + 30, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m1, 'quantity', 100, 'cost_total', 5000, 'sale_price', 100,
                           'expires_on', today + 400))));
    perform public.approve_purchase(a, i1, 1, 'cash');
    perform public.sell_cart(a, gen_random_uuid(), jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0,
                             '[{"method":"cash","amount":100}]');
    perform public.pay_supplier(a, k1, s1, 100, 'cash');

    d0 := jsonb_build_object(
      'day', public.cash_day(a, today) -> 'expected', 'out', public.cash_day(a, today) -> 'supplier_cash_out',
      'shift1', public.shift_cash(a, today, 1) -> 'expected', 'shift2', public.shift_cash(a, today, 2) -> 'expected',
      'report', (select jsonb_agg(e - 'from_at' - 'to_at') from jsonb_array_elements(public.shift_report(a, today) -> 'shifts') e),
      'paid', public.purchase_stats(a, today, today) -> 'paid', 'stats', public.pharmacy_stats(a, today, today),
      'log', public.sales_log_totals(a, today, today));
    names := array_append(names, 'before: cash expected 0 (100 sold, 100 paid to the supplier), owed 4900'::text);
    oks := array_append(oks, (d0 ->> 'out')::numeric = 100 and (d0 ->> 'paid')::numeric = 100
      and (public.supplier_statement(a, s1) ->> 'balance')::numeric = 4900);
    details := array_append(details, d0::text);

    step := 'a settlement';
    begin perform public.settle_supplier(a, k2, s1, 900, null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'refused without a reason'::text); oks := array_append(oks, got = 'reason_required'); details := array_append(details, got);
    begin perform public.settle_supplier(a, k2, s1, 9000, 'credit_note'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'refused above what is owed'::text); oks := array_append(oks, got = 'amount_too_high'); details := array_append(details, got);
    perform public.settle_supplier(a, k2, s1, 900, 'credit_note', 'avoir 12');
    j := public.settle_supplier(a, k2, s1, 900, 'credit_note', 'avoir 12');
    names := array_append(names, 'sent twice: recorded once, the debt goes from 4900 to 4000'::text);
    oks := array_append(oks, (j ->> 'replayed')::boolean and (public.supplier_statement(a, s1) ->> 'balance')::numeric = 4000
      and (public.get_purchase(a, i1) ->> 'outstanding')::numeric = 4000);
    details := array_append(details, public.supplier_statement(a, s1) ->> 'balance');
    d1 := jsonb_build_object(
      'day', public.cash_day(a, today) -> 'expected', 'out', public.cash_day(a, today) -> 'supplier_cash_out',
      'shift1', public.shift_cash(a, today, 1) -> 'expected', 'shift2', public.shift_cash(a, today, 2) -> 'expected',
      'report', (select jsonb_agg(e - 'from_at' - 'to_at') from jsonb_array_elements(public.shift_report(a, today) -> 'shifts') e),
      'paid', public.purchase_stats(a, today, today) -> 'paid', 'stats', public.pharmacy_stats(a, today, today),
      'log', public.sales_log_totals(a, today, today));
    names := array_append(names, 'the day is unchanged: expected, supplier cash out, paid'::text);
    oks := array_append(oks, d1 -> 'day' = d0 -> 'day' and d1 -> 'out' = d0 -> 'out' and d1 -> 'paid' = d0 -> 'paid');
    details := array_append(details, d1::text);
    names := array_append(names, 'each shift and the report are unchanged'::text);
    oks := array_append(oks, d1 -> 'shift1' = d0 -> 'shift1' and d1 -> 'shift2' = d0 -> 'shift2' and d1 -> 'report' = d0 -> 'report');
    details := array_append(details, (d1 -> 'report')::text);
    j := (select e from jsonb_array_elements(public.supplier_statement(a, s1) -> 'rows') e where e ->> 'settle_reason' is not null);
    names := array_append(names, 'the statement marks it: no method, the reason, the note, 900 in credit'::text);
    oks := array_append(oks, j ->> 'settle_reason' = 'credit_note' and j ->> 'settle_note' = 'avoir 12' and j ->> 'method' is null
      and (j ->> 'credit')::numeric = 900);
    details := array_append(details, coalesce(j::text, 'null'));
    j := (select e from jsonb_array_elements(public.party_transactions(a) -> 'rows') e where e ->> 'settle_reason' is not null);
    names := array_append(names, 'the money journal too, with who and when'::text);
    oks := array_append(oks, j ->> 'settle_reason' = 'credit_note' and j ->> 'by' = 'O 084' and j ->> 'at' is not null
      and (j ->> 'amount')::numeric = 900 and j ->> 'note' = 'avoir 12');
    details := array_append(details, coalesce(j::text, 'null'));
    j := public.get_purchase(a, i1) -> 'payments';
    names := array_append(names, 'and the invoice'::text);
    oks := array_append(oks, exists (select 1 from jsonb_array_elements(j) e where e ->> 'settle_reason' = 'credit_note' and e ->> 'method' is null));
    details := array_append(details, j::text);
    perform public.settle_supplier(a, k1, s1, 100, 'correction');
    names := array_append(names, 'the key of a cash payment never turns it into a settlement'::text);
    oks := array_append(oks, public.cash_day(a, today) -> 'supplier_cash_out' = d0 -> 'out'
      and (public.supplier_statement(a, s1) ->> 'balance')::numeric = 4000);
    details := array_append(details, (public.cash_day(a, today) -> 'supplier_cash_out')::text);

    step := 'a withdrawal';
    begin perform public.withdraw_stock(a, k3, m1, 5, ''); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'refused without a reason'::text); oks := array_append(oks, got = 'reason_required'); details := array_append(details, got);
    begin perform public.withdraw_stock(a, k3, m1, 100, 'personal_use'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'refused above the stock (99)'::text); oks := array_append(oks, got = 'insufficient_stock'); details := array_append(details, got);
    q := public.withdraw_stock(a, k3, m1, 5, 'personal_use', 'maison');
    q := public.withdraw_stock(a, k3, m1, 5, 'personal_use', 'maison');
    names := array_append(names, 'sent twice: the stock goes from 99 to 94 once'::text); oks := array_append(oks, q = 94); details := array_append(details, q::text);
    select sum(b.quantity) into q from public.medicine_batches(a, m1) b;
    names := array_append(names, 'the boxes left their batch'::text); oks := array_append(oks, q = 94); details := array_append(details, q::text);
    d1 := jsonb_build_object(
      'day', public.cash_day(a, today) -> 'expected', 'out', public.cash_day(a, today) -> 'supplier_cash_out',
      'shift1', public.shift_cash(a, today, 1) -> 'expected', 'shift2', public.shift_cash(a, today, 2) -> 'expected',
      'report', (select jsonb_agg(e - 'from_at' - 'to_at') from jsonb_array_elements(public.shift_report(a, today) -> 'shifts') e),
      'paid', public.purchase_stats(a, today, today) -> 'paid', 'stats', public.pharmacy_stats(a, today, today),
      'log', public.sales_log_totals(a, today, today));
    names := array_append(names, 'no sale, revenue, profit or cash: the day, the statistics and the shifts as before'::text);
    oks := array_append(oks, d1 = d0); details := array_append(details, d1::text);
    j := public.list_stock_withdrawals(a);
    names := array_append(names, 'the log: medicine, quantity, reason, who, when'::text);
    oks := array_append(oks, (j ->> 'total_count')::int = 1 and j -> 'rows' -> 0 ->> 'name' = 'TESTSANSCAISSE UN'
      and (j -> 'rows' -> 0 ->> 'quantity')::int = 5 and j -> 'rows' -> 0 ->> 'reason' = 'personal_use'
      and j -> 'rows' -> 0 ->> 'by' = 'O 084' and j -> 'rows' -> 0 ->> 'at' is not null);
    details := array_append(details, j::text);

    step := 'a worker';
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.settle_supplier(a, gen_random_uuid(), s1, 10, 'owner_money'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a worker cannot settle'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);
    begin perform public.withdraw_stock(a, gen_random_uuid(), m1, 1, 'owner_withdrawal'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a worker cannot withdraw'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);
    begin perform public.list_stock_withdrawals(a); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'nor read the log'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);

    step := 'a viewer';
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.settle_supplier(a, gen_random_uuid(), s1, 10, 'owner_money'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a viewer cannot settle'::text); oks := array_append(oks, got = 'viewer_read_only'); details := array_append(details, got);
    begin perform public.withdraw_stock(a, gen_random_uuid(), m1, 1, 'owner_withdrawal'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a viewer cannot withdraw'::text); oks := array_append(oks, got = 'viewer_read_only'); details := array_append(details, got);
    j := public.list_stock_withdrawals(a);
    names := array_append(names, 'a viewer reads the log'::text); oks := array_append(oks, (j ->> 'total_count')::int = 1); details := array_append(details, j::text);

    step := 'rights';
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
    begin perform public.settle_supplier(a, gen_random_uuid(), s1, 10, 'owner_money'); got := 'no error'; exception when others then got := sqlstate; end;
    names := array_append(names, 'anon cannot settle'::text); oks := array_append(oks, got = '42501'); details := array_append(details, got);
    begin perform public.withdraw_stock(a, gen_random_uuid(), m1, 1, 'owner_withdrawal'); got := 'no error'; exception when others then got := sqlstate; end;
    names := array_append(names, 'anon cannot withdraw'::text); oks := array_append(oks, got = '42501'); details := array_append(details, got);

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
select * from pg_temp.test_084();
