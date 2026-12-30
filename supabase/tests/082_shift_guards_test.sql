-- Dawaï — test of 082_shift_guards. Paste into the SQL Editor (after 082) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_082()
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
  l1 uuid; l2 uuid; l3 uuid; c1 uuid; cur integer; other integer;
  real_today text;                                   -- 088: the definition put back after each use
  as_day_d text;
  j jsonb; j2 jsonb; k uuid; got text; q numeric; q2 numeric;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
  -- The last weekday before today (a sale sent late may be 7 days old at most). Nouakchott = UTC.
  d date;
  t0 timestamptz;
begin
  begin
    -- After 085 a worker's window is 3 days: on a Sunday or a Monday, d (a Friday) is outside it.
    d := today - 1;
    while extract(isodow from d) > 5 loop d := d - 1; end loop;
    t0 := d::timestamp at time zone 'Africa/Nouakchott';
    -- 088 refuses a correction on a past day. To correct the sales of d as on that day, private.today_nkc() answers d
    -- for those steps only, and is put back after them. All of it is rolled back with the test.
    real_today := pg_get_functiondef('private.today_nkc()'::regprocedure);
    as_day_d := format('create or replace function private.today_nkc() returns date language sql stable set search_path = '''' as $q$ select date %L $q$', d);
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't082.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"O 082"}'),
      (w, 't082.w@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W 082"}'),
      (v, 't082.v@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"V 082","account_kind":"viewer"}');
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 082', 'ksar', o, 18.1, -15.97) returning id into a;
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
    s1 := public.save_supplier(a, null, 'ZZZ FOURNISSEUR 082');
    -- 100 boxes bought 50, sold 100.
    perform public.save_purchase_draft(a, jsonb_build_object('id', i1, 'supplier_id', s1, 'ref', 'P-1', 'date', d, 'terms', 'credit',
      'due_date', today + 30, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m1, 'quantity', 100, 'cost_total', 5000, 'sale_price', 100))));
    perform public.approve_purchase(a, i1, 1, 'cash');
    cust := public.save_customer(a, null, 'Client 082');

    perform public.set_return_settings(a, true, 720);

    step := 'three sales of the worker';
    -- 09:00 first shift, 17:00 second, 16:02 before a change confirmed at 16:05 (first).
    perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_cart(a, t1, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 2)), 0,
                             '[{"method":"cash","amount":200}]', null, t0 + interval '9 hours');
    perform public.sell_cart(a, t2, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 2)), 0,
                             '[{"method":"cash","amount":200}]', null, t0 + interval '17 hours');
    perform public.sell_cart(a, t3, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0,
                             '[{"method":"cash","amount":100}]', null, t0 + interval '16:02');
    perform set_config('role', 'postgres', true);
    insert into private.shift_marks (pharmacy_id, day, shift_no, scheduled_end, ended_at) values (a, d, 1, t0 + interval '16 hours', t0 + interval '16:05');
    select id into l1 from private.sales where pharmacy_id = a and cart_id = t1;
    select id into l2 from private.sales where pharmacy_id = a and cart_id = t2;
    select id into l3 from private.sales where pharmacy_id = a and cart_id = t3;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    c1 := gen_random_uuid();
    perform public.close_shift(a, d, 1, '[{"method":"cash","counted":300}]', null, c1);

    step := 'the log';
    j := public.sale_tickets(a, d, d) -> 'tickets';
    select string_agg((e ->> 'day_closed'), ',' order by case (e ->> 'id')::uuid when t1 then 1 when t3 then 2 else 3 end) into got
    from jsonb_array_elements(j) e;
    names := array_append(names, 'shift 1 closed: its two sales are marked, not the one of shift 2'::text); oks := array_append(oks, got = 'true,true,false'); details := array_append(details, got);

    step := 'the worker';
    perform set_config('role', 'postgres', true);
    execute as_day_d;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.change_sale_price(a, l1, 100, 90); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'price of a sale of the closed shift: refused'::text); oks := array_append(oks, got = 'day_closed'); details := array_append(details, got);
    begin perform public.change_sale_price(a, l3, 100, 90); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'sold before the confirmed change: still the closed shift'::text); oks := array_append(oks, got = 'day_closed'); details := array_append(details, got);
    begin perform public.add_sale_item(a, gen_random_uuid(), t1, m1, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'adding to a sale of the closed shift: refused'::text); oks := array_append(oks, got = 'day_closed'); details := array_append(details, got);
    begin perform public.return_sale(a, gen_random_uuid(), t1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'returning a sale of the closed shift: refused'::text); oks := array_append(oks, got = 'day_closed'); details := array_append(details, got);
    j := public.change_sale_price(a, l2, 100, 110);
    names := array_append(names, 'price of a sale of the open shift: accepted'::text); oks := array_append(oks, (j ->> 'total')::numeric = 220 and (j ->> 'closes')::int = 0); details := array_append(details, j::text);
    j := public.add_sale_item(a, gen_random_uuid(), t2, m1, 1);
    names := array_append(names, 'adding to it: accepted'::text); oks := array_append(oks, (j ->> 'total')::numeric = 320 and (j ->> 'closes')::int = 0); details := array_append(details, j::text);

    step := 'the owner';
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.change_sale_price(a, l1, 100, 90); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'closed shift: asked to confirm'::text); oks := array_append(oks, got = 'day_closed_confirm'); details := array_append(details, got);
    j := public.change_sale_price(a, l1, 100, 90, true);
    q := (public.shift_cash(a, d, 1) -> 'closes' -> 0 -> 'lines' -> 0 ->> 'expected')::numeric;
    names := array_append(names, 'confirmed: that shift''s closing follows (300 to 280)'::text); oks := array_append(oks, (j ->> 'closes')::int = 1 and q = 280); details := array_append(details, j::text || ' ' || q);
    begin perform public.change_sale_payments(a, t2, '[{"method":"bankily","amount":320}]'); got := 'no error'; exception when others then got := sqlerrm; end;
    q := (public.shift_cash(a, d, 1) -> 'closes' -> 0 -> 'lines' -> 0 ->> 'expected')::numeric;
    names := array_append(names, 'payment of the open shift changes without a confirmation, shift 1 untouched'::text); oks := array_append(oks, got = 'no error' and q = 280); details := array_append(details, got || ' ' || q);
    begin perform public.change_sale_payments(a, t1, '[{"method":"bankily","amount":180}]'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'payment of the closed shift asks to confirm'::text); oks := array_append(oks, got = 'day_closed_confirm'); details := array_append(details, got);

    perform set_config('role', 'postgres', true);
    execute real_today;
    perform set_config('role', 'authenticated', true);
    step := 'money moving now';
    -- Today: a closing of the shift open now, and one of another shift number.
    perform set_config('role', 'postgres', true);
    select s.shift_no into cur from private.shift_of(a, now()) s;
    other := case when cur = 3 then 2 else cur + 1 end;
    insert into private.cash_closes (id, pharmacy_id, day, closed_by, own_only, shift_no) values (gen_random_uuid(), a, today, o, false, other);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    j := public.sale_tickets(a, d, d) -> 'tickets';
    select e ->> 'return_refusal' into got from jsonb_array_elements(j) e where (e ->> 'id')::uuid = t2;
    names := array_append(names, 'another shift of today closed: the return stays allowed'::text); oks := array_append(oks, got is null or (d < today - 2 and got = 'return_too_late')); details := array_append(details, coalesce(got, 'allowed'));
    perform set_config('role', 'postgres', true);
    insert into private.cash_closes (id, pharmacy_id, day, closed_by, own_only, shift_no) values (gen_random_uuid(), a, today, o, false, cur);
    perform set_config('role', 'authenticated', true);
    begin perform public.return_sale(a, gen_random_uuid(), t2); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the shift open now closed: the worker''s return is refused'::text); oks := array_append(oks, got = case when d < today - 2 then 'return_too_late' else 'day_closed' end); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.return_sale(a, gen_random_uuid(), t3, null, null, null, true);
    perform set_config('role', 'postgres', true);
    select string_agg(c.shift_no || ':' || coalesce((select sum(l.expected) from private.cash_close_lines l where l.close_id = c.id), 0)::int, ' ' order by c.shift_no = cur desc) into got
    from private.cash_closes c where c.pharmacy_id = a and c.day = today;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'a return moves the closing of the shift open now only'::text);
    oks := array_append(oks, got = cur || ':-100 ' || other || ':0'); details := array_append(details, got);

    step := 'the whole day';
    perform public.close_cash(a, d, '[{"method":"cash","counted":0}]');
    perform set_config('role', 'postgres', true);
    execute as_day_d;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.change_sale_price(a, l2, 110, 120); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a closing of the whole day still locks every shift'::text); oks := array_append(oks, got = 'day_closed'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    execute real_today;
    perform set_config('role', 'authenticated', true);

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
select * from pg_temp.test_082();
