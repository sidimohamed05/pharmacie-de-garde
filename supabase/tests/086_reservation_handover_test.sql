-- Dawaï — test of 086_reservation_handover. Paste into the SQL Editor (after 086) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_086()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid(); w uuid := gen_random_uuid(); v uuid := gen_random_uuid(); x uuid := gen_random_uuid();
  c uuid := gen_random_uuid();
  as_o text; as_w text; as_v text; as_x text;
  a uuid; s1 uuid; m1 uuid; i1 uuid := gen_random_uuid(); r1 uuid; r2 uuid;
  j jsonb; got text; n integer;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't086.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"O 086"}'),
      (w, 't086.w@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W 086"}'),
      (v, 't086.v@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"V 086","account_kind":"viewer"}'),
      (x, 't086.x@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"X 086"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 086', 'ksar', o, 18.1, -15.97) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, o, 'owner', 'active'), (a, w, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    insert into public.medicines (name, form, verified) values ('TESTRESERVE UN', null, true) returning id into m1;
    insert into private.pharmacy_payment_methods (pharmacy_id, method, enabled) values (a, 'bankily', true);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    s1 := public.save_supplier(a, null, 'ZZZ FOURNISSEUR 086');
    perform public.save_purchase_draft(a, jsonb_build_object('id', i1, 'supplier_id', s1, 'ref', 'P-1', 'date', today, 'terms', 'credit',
      'due_date', today + 30, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m1, 'quantity', 10, 'cost_total', 500, 'sale_price', 100))));
    perform public.approve_purchase(a, i1, 1, 'cash');
    perform set_config('role', 'postgres', true);
    insert into public.reservations (code, pharmacy_id, medicine_id, quantity, user_id, customer_name, customer_phone, status, accepted_at, expires_at)
    values ('DW-T86A', a, m1, 2, c, 'Client A', '+22222000001', 'accepted', now(), now() + interval '40 minutes') returning id into r1;
    insert into public.reservations (code, pharmacy_id, medicine_id, quantity, user_id, customer_name, customer_phone, status, accepted_at, expires_at)
    values ('DW-T86B', a, m1, 1, c, 'Client B', '+22222000002', 'accepted', now(), now() + interval '40 minutes') returning id into r2;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);

    step := 'refusals';
    begin perform public.collect_reservation(r1, 'cash', 'DW-T86B'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a wrong code is refused'::text); oks := array_append(oks, got = 'wrong_code'); details := array_append(details, got);
    begin perform public.collect_reservation(r1, 'cash'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'no code and no reason: refused'::text); oks := array_append(oks, got = 'wrong_code'); details := array_append(details, got);
    begin perform public.collect_reservation(r1, 'cash', null, ' a '); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a reason of one letter is refused'::text); oks := array_append(oks, got = 'invalid_reason'); details := array_append(details, got);
    begin perform public.collect_reservation(r1, 'sedad', 'DW-T86A'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a method the pharmacy did not enable is refused'::text); oks := array_append(oks, got = 'method_not_enabled'); details := array_append(details, got);
    begin perform public.collect_reservation(r1, 'credit', 'DW-T86A'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'credit is refused'::text); oks := array_append(oks, got = 'method_not_enabled'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.collect_reservation(r1, 'cash', 'DW-T86A'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the viewer hands nothing over'::text); oks := array_append(oks, got = 'viewer_read_only'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.collect_reservation(r1, 'cash', 'DW-T86A'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a stranger is refused'::text); oks := array_append(oks, got = 'not_member'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.sales y where y.pharmacy_id = a;
    select status into got from public.reservations where id = r1;
    names := array_append(names, 'refused attempts changed nothing'::text); oks := array_append(oks, n = 0 and got = 'accepted'); details := array_append(details, n || ' sales, ' || got);
    perform set_config('role', 'authenticated', true);

    step := 'with the code, by bankily';
    perform set_config('request.jwt.claims', as_w, true);
    j := public.collect_reservation(r1, 'bankily', 'dw t86a');
    names := array_append(names, 'the code (any spelling) hands over'::text); oks := array_append(oks, (j ->> 'paid')::boolean and (j ->> 'quantity')::int = 8); details := array_append(details, j::text);
    perform set_config('role', 'postgres', true);
    select string_agg(format('%s %s %s %s', y.method, y.amount, t.source, t.sold_by = w), ', ') into got
    from private.sales s join private.sale_tickets t on t.id = s.cart_id join private.sale_payments y on y.ticket_id = t.id
    where s.reservation_id = r1 and s.pharmacy_id = a;
    names := array_append(names, 'one reservation sale, paid by bankily, by the worker'::text); oks := array_append(oks, got = 'bankily 200.00 reservation t'); details := array_append(details, got);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    got := (public.cash_day(a, today) -> 'expected')::text;
    names := array_append(names, 'the till of today expects it under bankily'::text); oks := array_append(oks, got like '%"bankily"%' and got not like '%"cash"%'); details := array_append(details, got);

    step := 'without the code';
    perform set_config('request.jwt.claims', as_w, true);
    j := public.collect_reservation(r2, 'cash', null, 'phone battery empty');
    names := array_append(names, 'the worker hands over without code, with a reason'::text); oks := array_append(oks, (j ->> 'paid')::boolean); details := array_append(details, j::text);
    j := public.reservation_handovers(a);
    select string_agg(format('%s %s', e -> 'methods' ->> 0, coalesce(e ->> 'no_code', '-')), ', ' order by e -> 'methods' ->> 0) into got from jsonb_array_elements(j) e;
    names := array_append(names, 'the worker sees the methods, not the mark'::text); oks := array_append(oks, got = 'bankily -, cash -'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.reservation_handovers(a);
    select string_agg(format('%s / %s / %s', e -> 'no_code' ->> 'reason', e -> 'no_code' ->> 'by', (e -> 'no_code' ->> 'at') is not null), ', ') into got
    from jsonb_array_elements(j) e where jsonb_typeof(e -> 'no_code') = 'object';
    names := array_append(names, 'the owner sees the reason, who and when'::text); oks := array_append(oks, got = 'phone battery empty / W 086 / t'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_v, true);
    j := public.reservation_handovers(a);
    select count(*) into n from jsonb_array_elements(j) e where jsonb_typeof(e -> 'no_code') = 'object';
    names := array_append(names, 'the viewer sees the mark too'::text); oks := array_append(oks, n = 1); details := array_append(details, n::text);
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.reservation_handovers(a); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a stranger reads nothing'::text); oks := array_append(oks, got = 'not_member'); details := array_append(details, got);

    step := 'rights';
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'anon cannot call, the table is private'::text);
    oks := array_append(oks, not has_function_privilege('anon', 'public.collect_reservation(uuid,text,text,text,jsonb,text)', 'execute')
      and not has_function_privilege('anon', 'public.reservation_handovers(uuid)', 'execute')
      and not has_table_privilege('authenticated', 'private.reservation_handovers', 'select'));
    details := array_append(details, ''::text);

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
select * from pg_temp.test_086();
