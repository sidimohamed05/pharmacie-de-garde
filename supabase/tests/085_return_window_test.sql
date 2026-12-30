-- Dawaï — test of 085_return_window. Paste into the SQL Editor (after 085) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_085()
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
  t0 uuid := gen_random_uuid(); t2 uuid := gen_random_uuid(); t3 uuid := gen_random_uuid(); tc uuid := gen_random_uuid();
  j jsonb; got text; q numeric;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
  d date;
begin
  begin
    d := today - 3;
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't085.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"O 085"}'),
      (w, 't085.w@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W 085"}'),
      (v, 't085.v@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"V 085","account_kind":"viewer"}');
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 085', 'ksar', o, 18.1, -15.97) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, o, 'owner', 'active'), (a, w, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    insert into public.medicines (name, form, verified) values ('TESTRETOUR UN', null, true) returning id into m1;
    insert into private.pharmacy_payment_methods (pharmacy_id, method, enabled) values (a, 'bankily', true);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    s1 := public.save_supplier(a, null, 'ZZZ FOURNISSEUR 085');
    -- 100 boxes bought 50, sold 100.
    perform public.save_purchase_draft(a, jsonb_build_object('id', i1, 'supplier_id', s1, 'ref', 'P-1', 'date', d, 'terms', 'credit',
      'due_date', today + 30, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m1, 'quantity', 100, 'cost_total', 5000, 'sale_price', 100))));
    perform public.approve_purchase(a, i1, 1, 'cash');
    cust := public.save_customer(a, null, 'Client 082');

    perform public.set_return_settings(a, true, 720);

    step := 'sales of the worker: today, 2 days ago (twice), 3 days ago';
    perform public.set_return_settings(a, true, 1);
    perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_cart(a, t0, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0,
                             '[{"method":"cash","amount":100}]');
    perform public.sell_cart(a, t2, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 2)), 0,
                             '[{"method":"cash","amount":200}]', null, ((today - 2)::timestamp + interval '1 minute') at time zone 'Africa/Nouakchott');
    perform public.sell_cart(a, t3, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0,
                             '[{"method":"cash","amount":100}]', null, ((today - 3)::timestamp + interval '23 hours') at time zone 'Africa/Nouakchott');
    perform public.sell_cart(a, tc, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0,
                             '[{"method":"cash","amount":100}]', null, ((today - 2)::timestamp + interval '12 hours') at time zone 'Africa/Nouakchott');

    step := 'the window';
    begin perform public.return_sale(a, gen_random_uuid(), t3); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker, sold 3 days ago: too late'::text); oks := array_append(oks, got = 'return_too_late'); details := array_append(details, got);
    begin perform public.return_sale(a, gen_random_uuid(), t2); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker, sold 2 days ago: accepted, whatever the hours of the setting'::text); oks := array_append(oks, got = 'no error'); details := array_append(details, got);
    begin perform public.return_sale(a, gen_random_uuid(), t0); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker, sold today: accepted'::text); oks := array_append(oks, got = 'no error'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.return_sale(a, gen_random_uuid(), t3); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'owner, sold 3 days ago: too late as well (088)'::text); oks := array_append(oks, got = 'return_too_late'); details := array_append(details, got);

    step := 'a closed past day';
    perform public.close_cash(a, today - 2, '[{"method":"cash","counted":300}]');
    select string_agg(e -> 'lines' -> 0 ->> 'expected', ',') into got from jsonb_array_elements(public.cash_day(a, today - 2) -> 'closes') e;
    q := got::numeric;
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.return_sale(a, gen_random_uuid(), tc); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'closed day: the worker is still refused'::text); oks := array_append(oks, got = 'day_closed'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.return_sale(a, gen_random_uuid(), tc); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'closed day: the owner is asked to confirm'::text); oks := array_append(oks, got = 'day_closed_confirm'); details := array_append(details, got);
    j := public.return_sale(a, gen_random_uuid(), tc, null, null, null, true);
    select string_agg(e -> 'lines' -> 0 ->> 'expected', ',') into got from jsonb_array_elements(public.cash_day(a, today - 2) -> 'closes') e;
    names := array_append(names, 'confirmed: the closing of that past day does not move'::text); oks := array_append(oks, got::numeric = q); details := array_append(details, q || ' -> ' || got);
    perform set_config('role', 'postgres', true);
    select count(*)::text into got from private.sale_returns r where r.pharmacy_id = a and r.sale_key = tc and (r.created_at at time zone 'Africa/Nouakchott')::date = today;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'the reverse operation is dated today'::text); oks := array_append(oks, got = '1'); details := array_append(details, got);

    step := 'the viewer';
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.return_sale(a, gen_random_uuid(), t2); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the viewer returns nothing'::text); oks := array_append(oks, got = 'viewer_read_only'); details := array_append(details, got);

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
select * from pg_temp.test_085();
