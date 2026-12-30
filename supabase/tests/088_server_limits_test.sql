-- Dawaï — test of 088_server_limits. Paste into the SQL Editor (after 088) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_088()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid(); k uuid := gen_random_uuid(); w uuid := gen_random_uuid(); c uuid := gen_random_uuid();
  as_o text; as_k text; as_w text;
  a uuid; s1 uuid; m1 uuid; r1 uuid; i1 uuid := gen_random_uuid();
  old1 uuid := gen_random_uuid(); old2 uuid := gen_random_uuid(); old3 uuid := gen_random_uuid();
  two1 uuid := gen_random_uuid(); two2 uuid := gen_random_uuid(); clo uuid := gen_random_uuid(); now1 uuid := gen_random_uuid();
  l_old uuid; l_now uuid; j jsonb; got text; before text; after text;
  who text[]; u text; u_claims text;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
  yesterday_noon timestamptz; two_ago timestamptz; three_ago timestamptz;
  one jsonb;
begin
  begin
    yesterday_noon := ((today - 1)::timestamp + interval '12 hours') at time zone 'Africa/Nouakchott';
    two_ago := ((today - 2)::timestamp + interval '1 minute') at time zone 'Africa/Nouakchott';
    three_ago := ((today - 3)::timestamp + interval '23 hours') at time zone 'Africa/Nouakchott';
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't088.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"O 088"}'),
      (k, 't088.k@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"K 088"}'),
      (w, 't088.w@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W 088"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 088', 'ksar', o, 18.1, -15.97) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status)
    values (a, o, 'owner', 'active'), (a, k, 'co_owner', 'active'), (a, w, 'worker', 'active');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_k := json_build_object('sub', k, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    insert into public.medicines (name, form, verified) values ('TESTLIMITE UN', null, true) returning id into m1;
    insert into private.pharmacy_payment_methods (pharmacy_id, method, enabled) values (a, 'bankily', true);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    s1 := public.save_supplier(a, null, 'ZZZ FOURNISSEUR 088');
    perform public.save_purchase_draft(a, jsonb_build_object('id', i1, 'supplier_id', s1, 'ref', 'P-1', 'date', today - 3, 'terms', 'credit',
      'due_date', today + 30, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m1, 'quantity', 100, 'cost_total', 5000, 'sale_price', 100))));
    perform public.approve_purchase(a, i1, 1, 'cash');
    perform public.set_return_settings(a, true, 72);
    one := jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1));

    step := 'sales of the worker: yesterday, 2 and 3 days ago, today';
    perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_cart(a, old1, one, 0, '[{"method":"cash","amount":100}]', null, yesterday_noon);
    perform public.sell_cart(a, two1, one, 0, '[{"method":"cash","amount":100}]', null, two_ago);
    perform public.sell_cart(a, two2, one, 0, '[{"method":"cash","amount":100}]', null, two_ago);
    perform public.sell_cart(a, clo, one, 0, '[{"method":"cash","amount":100}]', null, two_ago);
    perform public.sell_cart(a, old2, one, 0, '[{"method":"cash","amount":100}]', null, three_ago);
    perform public.sell_cart(a, old3, one, 0, '[{"method":"cash","amount":100}]', null, three_ago);
    perform public.sell_cart(a, now1, one, 0, '[{"method":"cash","amount":100}]');
    perform set_config('role', 'postgres', true);
    select s.id into l_old from private.sales s where s.cart_id = old1;
    select s.id into l_now from private.sales s where s.cart_id = now1;
    select format('%s %s %s', sum(t.total), count(*), (select sum(s.quantity) from private.sales s where s.pharmacy_id = a))
    into before from private.sale_tickets t where t.pharmacy_id = a;
    perform set_config('role', 'authenticated', true);

    step := 'today only, every role';
    foreach u in array array['worker', 'owner', 'co-owner'] loop
      u_claims := case u when 'worker' then as_w when 'owner' then as_o else as_k end;
      perform set_config('request.jwt.claims', u_claims, true);
      begin perform public.change_sale_price(a, l_old, 100, 90); got := 'no error'; exception when others then got := sqlerrm; end;
      names := array_append(names, u || ': the price of yesterday''s sale is refused'); oks := array_append(oks, got = 'sale_not_today'); details := array_append(details, got);
      begin perform public.add_sale_item(a, gen_random_uuid(), old1, m1, 1); got := 'no error'; exception when others then got := sqlerrm; end;
      names := array_append(names, u || ': a line added to yesterday''s sale is refused'); oks := array_append(oks, got = 'sale_not_today'); details := array_append(details, got);
      begin perform public.change_sale_payments(a, old1, '[{"method":"bankily","amount":100}]', true); got := 'no error'; exception when others then got := sqlerrm; end;
      names := array_append(names, u || ': the payment of yesterday''s sale is refused'); oks := array_append(oks, got = 'sale_not_today'); details := array_append(details, got);
    end loop;
    perform set_config('role', 'postgres', true);
    select format('%s %s %s', sum(t.total), count(*), (select sum(s.quantity) from private.sales s where s.pharmacy_id = a))
    into after from private.sale_tickets t where t.pharmacy_id = a;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'refused corrections changed nothing'::text); oks := array_append(oks, after = before); details := array_append(details, before || ' -> ' || after);

    step := 'the flags of the sales log';
    perform set_config('request.jwt.claims', as_o, true);
    select e into j from jsonb_array_elements(public.sale_tickets(a, today - 3, today) -> 'tickets') e where (e ->> 'id')::uuid = old1;
    names := array_append(names, 'owner, yesterday: no correction offered, the return still is'::text);
    oks := array_append(oks, not (j ->> 'can_change_payment')::boolean and j ->> 'price_refusal' = 'sale_not_today' and (j ->> 'can_return')::boolean);
    details := array_append(details, format('%s / %s / %s', j ->> 'can_change_payment', j ->> 'price_refusal', j ->> 'can_return'));
    select e into j from jsonb_array_elements(public.sale_tickets(a, today - 3, today) -> 'tickets') e where (e ->> 'id')::uuid = old2;
    names := array_append(names, 'owner, 3 days ago: no return offered'::text);
    oks := array_append(oks, not (j ->> 'can_return')::boolean); details := array_append(details, j ->> 'can_return');

    step := 'today''s sale';
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.change_sale_price(a, l_now, 100, 110); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker, today: the price changes'::text); oks := array_append(oks, got = 'no error'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_k, true);
    begin perform public.add_sale_item(a, gen_random_uuid(), now1, m1, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'co-owner, today: a line is added'::text); oks := array_append(oks, got = 'no error'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.change_sale_payments(a, now1, '[{"method":"bankily","amount":210}]'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'owner, today: the payment changes'::text); oks := array_append(oks, got = 'no error'); details := array_append(details, got);

    step := 'the return window';
    foreach u in array array['worker', 'owner', 'co-owner'] loop
      u_claims := case u when 'worker' then as_w when 'owner' then as_o else as_k end;
      perform set_config('request.jwt.claims', u_claims, true);
      begin perform public.return_sale(a, gen_random_uuid(), old2, null, null, null, true); got := 'no error'; exception when others then got := sqlerrm; end;
      names := array_append(names, u || ': a sale of 3 days ago is too late'); oks := array_append(oks, got = 'return_too_late'); details := array_append(details, got);
    end loop;
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.return_sale(a, gen_random_uuid(), two1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'owner: a sale of 2 days ago is accepted'::text); oks := array_append(oks, got = 'no error'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_k, true);
    begin perform public.return_sale(a, gen_random_uuid(), two2); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'co-owner: a sale of 2 days ago is accepted'::text); oks := array_append(oks, got = 'no error'); details := array_append(details, got);

    step := 'a closed till';
    perform set_config('request.jwt.claims', as_o, true);
    perform public.close_cash(a, today - 2, '[{"method":"cash","counted":100}]');
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.return_sale(a, gen_random_uuid(), clo, null, null, null, true); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'closed day: the worker is refused'::text); oks := array_append(oks, got = 'day_closed'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.return_sale(a, gen_random_uuid(), clo); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'closed day: the owner is asked to confirm'::text); oks := array_append(oks, got = 'day_closed_confirm'); details := array_append(details, got);
    begin perform public.return_sale(a, gen_random_uuid(), clo, null, null, null, true); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'closed day: confirmed, accepted'::text); oks := array_append(oks, got = 'no error'); details := array_append(details, got);

    step := 'reservation hand-over';
    who := array['anon', 'authenticated'];
    foreach u in array who loop
      got := format('%s / %s',
        has_function_privilege(u, 'public.mark_reservation_collected(uuid)', 'execute'),
        has_function_privilege(u, 'public.mark_reservation_collected_here(uuid,jsonb,text)', 'execute'));
      names := array_append(names, u || ': the two old hand-over functions are closed'); oks := array_append(oks, got = 'f / f'); details := array_append(details, got);
    end loop;
    perform set_config('role', 'postgres', true);
    insert into public.reservations (code, pharmacy_id, medicine_id, quantity, user_id, customer_name, customer_phone, status, accepted_at, expires_at)
    values ('DW-T88A', a, m1, 1, c, 'Client A', '+22222000001', 'accepted', now(), now() + interval '40 minutes') returning id into r1;
    select coalesce(string_agg(p.proname, ', ' order by p.proname), '') into got
    from pg_proc p
    where p.pronamespace = 'public'::regnamespace and has_function_privilege('authenticated', p.oid, 'execute')
      and p.prosrc ~ '(mark_reservation_collected|collect_reservation_located)';
    names := array_append(names, 'collect_reservation is the only public way left'::text); oks := array_append(oks, got = 'collect_reservation'); details := array_append(details, got);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.mark_reservation_collected(r1); got := 'no error'; exception when others then got := sqlstate; end;
    names := array_append(names, 'calling the old one is denied'::text); oks := array_append(oks, got = '42501'); details := array_append(details, got);
    begin perform public.mark_reservation_collected_here(r1); got := 'no error'; exception when others then got := sqlstate; end;
    names := array_append(names, 'calling the old one with a position is denied'::text); oks := array_append(oks, got = '42501'); details := array_append(details, got);
    begin j := public.collect_reservation(r1, 'cash', 'DW-T88A'); got := j ->> 'paid'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'collect_reservation with the code hands over'::text); oks := array_append(oks, got = 'true'); details := array_append(details, got);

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
    select u2.n, case when u2.ok then 'نجح' else 'فشل' end, u2.d
    from unnest(names, oks, details) as u2(n, ok, d);
end;
$fn$;
select * from pg_temp.test_088();
