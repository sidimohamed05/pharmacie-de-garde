-- Dawaï — test of 081_shift_till. Paste into the SQL Editor (after 081) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_081()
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
  a uuid; s1 uuid; m1 uuid; cust uuid; i1 uuid := gen_random_uuid();
  t1 uuid := gen_random_uuid(); t2 uuid := gen_random_uuid(); t3 uuid := gen_random_uuid();
  j jsonb; j2 jsonb; k uuid; got text; q numeric; q2 numeric;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
  -- The last weekday before today (a sale sent late may be 7 days old at most). Nouakchott = UTC.
  d date;
  t0 timestamptz;
begin
  begin
    d := today - 1;
    while extract(isodow from d) > 5 loop d := d - 1; end loop;
    t0 := d::timestamp at time zone 'Africa/Nouakchott';
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't081.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"O 081"}'),
      (w, 't081.w@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W 081"}'),
      (v, 't081.v@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"V 081","account_kind":"viewer"}');
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 081', 'ksar', o, 18.1, -15.97) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, o, 'owner', 'active'), (a, w, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    insert into private.shift_settings (pharmacy_id, effective_from, starts) values (a, d, array['08:00', '16:00']::time[]);
    insert into public.medicines (name, form, verified) values ('TESTPERIODE UN', null, true) returning id into m1;
    insert into private.pharmacy_payment_methods (pharmacy_id, method, enabled) values (a, 'bankily', true);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    s1 := public.save_supplier(a, null, 'ZZZ FOURNISSEUR 081');
    -- 100 boxes bought 50, sold 100.
    perform public.save_purchase_draft(a, jsonb_build_object('id', i1, 'supplier_id', s1, 'ref', 'P-1', 'date', d, 'terms', 'credit',
      'due_date', today + 30, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m1, 'quantity', 100, 'cost_total', 5000, 'sale_price', 100))));
    perform public.approve_purchase(a, i1, 1, 'cash');
    cust := public.save_customer(a, null, 'Client 081');

    step := 'three sales';
    -- 07:00 and 09:00 are the first shift, 17:00 the second.
    perform public.sell_cart(a, t1, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0,
                             '[{"method":"cash","amount":100}]', null, t0 + interval '7 hours');
    perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_cart(a, t2, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 2)), 0,
                             '[{"method":"cash","amount":200}]', null, t0 + interval '9 hours');
    perform public.sell_cart(a, t3, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 3)), 0,
      jsonb_build_array(jsonb_build_object('method', 'cash', 'amount', 250),
                        jsonb_build_object('method', 'bankily', 'amount', 50)), null, t0 + interval '17 hours');

    perform set_config('request.jwt.claims', as_o, true);
    j := public.shift_report(a, d) -> 'shifts';
    names := array_append(names, 'the report: two shifts, sales 300 and 300, profit 150 and 150'::text);
    oks := array_append(oks, jsonb_array_length(j) = 2
      and (j -> 0 ->> 'sales')::numeric = 300 and (j -> 1 ->> 'sales')::numeric = 300
      and (j -> 0 ->> 'profit')::numeric = 150 and (j -> 1 ->> 'profit')::numeric = 150
      and (j -> 0 ->> 'operations')::int = 2 and (j -> 0 ->> 'cash_expected')::numeric = 300
      and (j -> 1 ->> 'cash_expected')::numeric = 250);
    details := array_append(details, j::text);
    j := public.shift_cash(a, d, 2);
    names := array_append(names, 'the till of shift 2: cash 250, Bankily 50'::text);
    oks := array_append(oks, j -> 'expected' @> '[{"method":"cash","amount":250},{"method":"bankily","amount":50}]'::jsonb);
    details := array_append(details, (j -> 'expected')::text);

    step := 'entries dated that day but typed later';
    perform set_config('role', 'postgres', true);
    insert into private.customer_payments (group_key, pharmacy_id, customer_id, method, amount, day, created_by)
    values (gen_random_uuid(), a, cust, 'cash', 10, d, o);
    perform set_config('role', 'authenticated', true);
    j := public.shift_cash(a, d, 1); j2 := public.shift_cash(a, d, 2);
    names := array_append(names, 'they count in the last shift of their date'::text);
    oks := array_append(oks, (j ->> 'customer_cash_in')::numeric = 0 and (j2 ->> 'customer_cash_in')::numeric = 10);
    details := array_append(details, j2::text);
    select sum((e ->> 'amount')::numeric) into q from jsonb_array_elements((j -> 'expected') || (j2 -> 'expected')) e;
    select sum((e ->> 'amount')::numeric) into q2 from jsonb_array_elements(public.cash_day(a, d) -> 'expected') e;
    names := array_append(names, 'the shifts add up to the day'::text); oks := array_append(oks, q = q2 and q = 610); details := array_append(details, q || ' / ' || q2);

    step := 'closing a shift';
    begin perform public.close_shift(a, d, 3, '[{"method":"cash","counted":1}]'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a shift that does not exist is refused'::text); oks := array_append(oks, got = 'invalid_shift'); details := array_append(details, got);
    begin perform public.close_shift(a, d, 1, '[]'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'cash must be counted'::text); oks := array_append(oks, got = 'invalid_closing'); details := array_append(details, got);
    k := gen_random_uuid();
    perform public.close_shift(a, d, 1, '[{"method":"cash","counted":290}]', 'matin', k);
    perform public.close_shift(a, d, 1, '[{"method":"cash","counted":290}]', 'matin', k);
    j := public.shift_cash(a, d, 1) -> 'closes';
    names := array_append(names, 'shift 1 closed once: expected 300, difference -10'::text);
    oks := array_append(oks, jsonb_array_length(j) = 1 and (j -> 0 ->> 'shift_no')::int = 1
      and j -> 0 -> 'lines' @> '[{"method":"cash","expected":300,"difference":-10}]'::jsonb);
    details := array_append(details, j::text);
    names := array_append(names, 'shift 2 is not closed; the day lists the closing'::text);
    oks := array_append(oks, jsonb_array_length(public.shift_cash(a, d, 2) -> 'closes') = 0
      and jsonb_array_length(public.cash_day(a, d) -> 'closes') = 1);
    details := array_append(details, (public.cash_day(a, d) -> 'closes')::text);
    perform public.close_cash(a, d, '[{"method":"cash","counted":560}]');
    j := public.cash_day(a, d) -> 'closes';
    names := array_append(names, 'closing the whole day still works (shift null)'::text);
    oks := array_append(oks, jsonb_array_length(j) = 2 and exists (select 1 from jsonb_array_elements(j) e where e -> 'shift_no' = 'null'::jsonb
      and e -> 'lines' @> '[{"method":"cash","expected":560}]'::jsonb));
    details := array_append(details, j::text);

    step := 'a return counts when it is made';
    perform public.return_sale(a, gen_random_uuid(), t1, null, null, null, true);
    select sum((e ->> 'returns')::numeric) into q from jsonb_array_elements(public.shift_report(a, today) -> 'shifts') e;
    select sum((e ->> 'returns')::numeric) into q2 from jsonb_array_elements(public.shift_report(a, d) -> 'shifts') e;
    names := array_append(names, 'in today''s shifts, not in those of the sale'::text); oks := array_append(oks, q = 100 and q2 = 0); details := array_append(details, q || ' / ' || q2);

    step := 'a worker';
    perform set_config('request.jwt.claims', as_w, true);
    j := public.shift_report(a, d);
    names := array_append(names, 'the worker: his own sales, no profit'::text);
    oks := array_append(oks, (j ->> 'own_only')::boolean and (j -> 'shifts' -> 0 ->> 'sales')::numeric = 200
      and j -> 'shifts' -> 0 ->> 'profit' is null and jsonb_array_length(public.shift_cash(a, d, 1) -> 'closes') = 0);
    details := array_append(details, j::text);
    perform public.close_shift(a, d, 2, '[{"method":"cash","counted":250}]');
    j := public.shift_cash(a, d, 2) -> 'closes' -> 0;
    names := array_append(names, 'he closes his own sales of shift 2'::text);
    oks := array_append(oks, (j ->> 'own_only')::boolean and j -> 'lines' @> '[{"method":"cash","expected":250}]'::jsonb);
    details := array_append(details, j::text);

    step := 'a viewer';
    perform set_config('request.jwt.claims', as_v, true);
    j := public.shift_report(a, d) -> 'shifts';
    names := array_append(names, 'a viewer reads the report'::text); oks := array_append(oks, jsonb_array_length(j) = 2); details := array_append(details, j::text);
    begin perform public.close_shift(a, d, 1, '[{"method":"cash","counted":1}]'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'and closes nothing'::text); oks := array_append(oks, got = 'viewer_read_only'); details := array_append(details, got);

    step := 'waiting for the confirmation';
    perform set_config('role', 'postgres', true);
    select string_agg(private.shift_pending(a, d, x.s, t0 + x.t)::int::text, '' order by x.n) into got
    from (values (1, 1, interval '15:59'), (2, 1, interval '16:10'), (3, 1, interval '17:00'), (4, 2, interval '16:10')) x(n, s, t);
    names := array_append(names, 'not closable only between the planned end and the end of the delay'::text); oks := array_append(oks, got = '0100'); details := array_append(details, got);
    insert into private.shift_marks (pharmacy_id, day, shift_no, scheduled_end, ended_at) values (a, d, 1, t0 + interval '16 hours', t0 + interval '16:05');
    got := private.shift_pending(a, d, 1, t0 + interval '16:10')::int::text;
    names := array_append(names, 'once confirmed it is closable'::text); oks := array_append(oks, got = '0'); details := array_append(details, got);

    step := 'rights';
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
    begin perform public.shift_report(a, d); got := 'no error'; exception when others then got := sqlstate; end;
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
select * from pg_temp.test_081();
