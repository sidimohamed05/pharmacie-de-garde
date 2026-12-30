-- Dawaï — test of 052_change_payment. Paste into the SQL Editor (after 052 and 053) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_052()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid();     -- owner
  c uuid := gen_random_uuid();     -- co-owner
  w uuid := gen_random_uuid();     -- worker
  w2 uuid := gen_random_uuid();    -- another worker
  v uuid := gen_random_uuid();     -- viewer
  x uuid := gen_random_uuid();     -- stranger
  as_o text; as_c text; as_w text; as_w2 text; as_v text; as_x text;
  a uuid; m1 uuid;
  k1 uuid := gen_random_uuid(); k2 uuid := gen_random_uuid(); k3 uuid := gen_random_uuid();
  j jsonb; t jsonb; got text; n int; q numeric;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
  cash jsonb := '[{"method":"cash","amount":200}]';
  bank jsonb := '[{"method":"bankily","amount":200,"reference":" TX-9 "}]';
  mixed jsonb := '[{"method":"cash","amount":50},{"method":"bankily","amount":150}]';
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't052.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 052"}'),
      (c, 't052.co@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Co 052"}'),
      (w, 't052.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 052"}'),
      (w2, 't052.worker2@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker2 052"}'),
      (v, 't052.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 052","account_kind":"viewer"}'),
      (x, 't052.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 052"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 052', 'ksar', o) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, c, 'co_owner', 'active'), (a, w, 'worker', 'active'), (a, w2, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days' where pharmacy_id = a;
    insert into public.medicines (name, verified) values ('TEST052 A', true) returning id into m1;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, m1, 20, 100);
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w2 := json_build_object('sub', w2, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;

    -- ------------------------------------------------------------------ A. who may, what is accepted
    step := 'change';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    perform public.set_sale_settings(a, false, 0, '[{"code":"bankily","enabled":true,"merchant_code":"1"}]');
    perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_cart(a, k1, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 2)), 0, cash, 500);

    begin perform public.change_sale_payments(a, k1, '[{"method":"bankily","amount":150}]'); got := 'ok';
    exception when others then got := sqlerrm; end;
    names := array_append(names, 'the parts must add up to the total of the sale'::text);
    oks := array_append(oks, got = 'payment_mismatch'); details := array_append(details, got);
    begin perform public.change_sale_payments(a, k1, '[{"method":"sedad","amount":200}]'); got := 'ok';
    exception when others then got := sqlerrm; end;
    names := array_append(names, 'a method the pharmacy does not accept is refused'::text);
    oks := array_append(oks, got = 'method_not_enabled'); details := array_append(details, got);
    begin perform public.change_sale_payments(a, k1, '[{"method":"cash","amount":100},{"method":"cash","amount":100}]'); got := 'ok';
    exception when others then got := sqlerrm; end;
    names := array_append(names, 'the same method twice is refused'::text);
    oks := array_append(oks, got = 'invalid_payment'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_w2, true);
    begin perform public.change_sale_payments(a, k1, bank); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a worker cannot change another worker''s sale'::text);
    oks := array_append(oks, got = 'not_your_sale'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.change_sale_payments(a, k1, bank); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a viewer changes nothing'::text);
    oks := array_append(oks, got = 'viewer_read_only'); details := array_append(details, got);
    j := public.sale_tickets(a, today, today);
    names := array_append(names, 'the viewer is offered no change'::text);
    oks := array_append(oks, not (j -> 'tickets' -> 0 ->> 'can_change_payment')::boolean);
    details := array_append(details, j -> 'tickets' -> 0 ->> 'can_change_payment');
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.change_sale_payments(a, k1, bank); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a stranger is refused'::text);
    oks := array_append(oks, got = 'not_member'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_w, true);
    j := public.change_sale_payments(a, k1, bank);
    t := public.sale_tickets(a, today, today) -> 'tickets' -> 0;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'his own sale of today: cash becomes Bankily, the total does not move'::text);
    oks := array_append(oks, (j ->> 'changed')::boolean and (t ->> 'total')::numeric = 200
      and jsonb_array_length(t -> 'payments') = 1 and t -> 'payments' -> 0 ->> 'method' = 'bankily'
      and t -> 'payments' -> 0 ->> 'reference' = 'TX-9' and t ->> 'cash_received' is null);
    details := array_append(details, (t -> 'payments')::text);
    names := array_append(names, 'the sale says who changed it, with the old and the new split'::text);
    oks := array_append(oks, t -> 'payment_changes' -> 0 ->> 'by' = 'Worker 052'
      and t -> 'payment_changes' -> 0 -> 'old' -> 0 ->> 'method' = 'cash'
      and t -> 'payment_changes' -> 0 -> 'new' -> 0 ->> 'method' = 'bankily' and (t ->> 'can_change_payment')::boolean);
    details := array_append(details, (t -> 'payment_changes')::text);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    j := public.change_sale_payments(a, k1, '[{"method":"bankily","amount":200,"reference":"TX-9"}]');
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.payment_changes where ticket_id = k1;
    names := array_append(names, 'the same split again: nothing written'::text);
    oks := array_append(oks, not (j ->> 'changed')::boolean and n = 1); details := array_append(details, n::text);

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_c, true);
    perform public.change_sale_payments(a, k1, mixed);
    j := public.payment_summary(a, today, today);
    names := array_append(names, 'co-owner: any sale; the totals per method follow (cash 50, Bankily 150)'::text);
    oks := array_append(oks, (j ->> 'total')::numeric = 200
      and exists (select 1 from jsonb_array_elements(j -> 'methods') m where m.value ->> 'method' = 'cash' and (m.value ->> 'amount')::numeric = 50)
      and exists (select 1 from jsonb_array_elements(j -> 'methods') m where m.value ->> 'method' = 'bankily' and (m.value ->> 'amount')::numeric = 150));
    details := array_append(details, (j -> 'methods')::text);
    j := public.cash_day(a, today);
    names := array_append(names, 'open day: the till expects the new split'::text);
    oks := array_append(oks, exists (select 1 from jsonb_array_elements(j -> 'expected') e
      where e.value ->> 'method' = 'cash' and (e.value ->> 'amount')::numeric = 50));
    details := array_append(details, (j -> 'expected')::text);

    -- A method switched off since stays usable on a sale that already has it.
    perform set_config('request.jwt.claims', as_o, true);
    perform public.set_sale_settings(a, false, 0, '[{"code":"bankily","enabled":false}]');
    begin perform public.change_sale_payments(a, k1, bank); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a method already on the sale may stay after it was switched off'::text);
    oks := array_append(oks, got = 'ok'); details := array_append(details, got);
    perform public.set_sale_settings(a, false, 0, '[{"code":"bankily","enabled":true}]');

    -- ------------------------------------------------------------------ B. the closed day
    step := 'closed';
    perform public.change_sale_payments(a, k1, cash);
    -- The worker said « cash » for 200 but the drawer holds nothing: difference -200.
    perform public.close_cash(a, today, '[{"method":"cash","counted":0}]');
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.change_sale_payments(a, k1, bank); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker after the till is closed: refused'::text);
    oks := array_append(oks, got = 'day_closed'); details := array_append(details, got);
    t := public.sale_tickets(a, today, today) -> 'tickets' -> 0;
    names := array_append(names, 'the worker is offered no change on a closed day'::text);
    oks := array_append(oks, not (t ->> 'can_change_payment')::boolean and (t ->> 'day_closed')::boolean);
    details := array_append(details, t ->> 'can_change_payment');
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.change_sale_payments(a, k1, bank); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'owner on a closed day: asked to confirm first'::text);
    oks := array_append(oks, got = 'day_closed_confirm'); details := array_append(details, got);
    j := public.change_sale_payments(a, k1, bank, true);
    t := public.cash_day(a, today) -> 'closes' -> 0 -> 'lines';
    names := array_append(names, 'confirmed: the closing expects cash 0 and Bankily 200, neither shows a difference (053)'::text);
    oks := array_append(oks, (j ->> 'closes')::int = 1
      and exists (select 1 from jsonb_array_elements(t) l where l.value ->> 'method' = 'cash'
                  and (l.value ->> 'expected')::numeric = 0 and (l.value ->> 'difference')::numeric = 0)
      and exists (select 1 from jsonb_array_elements(t) l where l.value ->> 'method' = 'bankily'
                  and (l.value ->> 'expected')::numeric = 200 and (l.value ->> 'difference')::numeric = 0));
    details := array_append(details, t::text);
    t := public.sale_tickets(a, today, today) -> 'tickets' -> 0;
    names := array_append(names, 'the history marks the change made on a closed day'::text);
    oks := array_append(oks, (t -> 'payment_changes' -> 0 ->> 'closed_day')::boolean);
    details := array_append(details, t -> 'payment_changes' -> 0 ->> 'closed_day');

    -- A sale recorded after the closing is not in it: changing it leaves the closing alone.
    perform public.sell_cart(a, k2, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0,
      '[{"method":"cash","amount":100}]');
    perform set_config('role', 'postgres', true);
    update private.sale_tickets set recorded_at = now() + interval '1 minute' where id = k2;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.change_sale_payments(a, k2, '[{"method":"bankily","amount":100}]', true);
    t := public.cash_day(a, today) -> 'closes' -> 0 -> 'lines';
    names := array_append(names, 'a sale recorded after the closing does not change it'::text);
    oks := array_append(oks, (j ->> 'closes')::int = 0 and exists (select 1 from jsonb_array_elements(t) l
      where l.value ->> 'method' = 'bankily' and (l.value ->> 'expected')::numeric = 200));
    details := array_append(details, t::text);

    -- ------------------------------------------------------------------ C. yesterday, subscription, privileges
    step := 'yesterday';
    perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_cart(a, k3, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 2)), 0, cash, null,
      now() - interval '1 day');
    begin perform public.change_sale_payments(a, k3, bank); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker: yesterday''s sale cannot be changed'::text);
    oks := array_append(oks, got = 'sale_not_today'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.change_sale_payments(a, k3, bank); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'owner: yesterday''s sale cannot be changed either (088)'::text);
    oks := array_append(oks, got = 'sale_not_today'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    select coalesce(sum(revenue), 0) into q from private.sales_daily where pharmacy_id = a;
    names := array_append(names, 'revenue and stock are untouched (500 sold, 15 boxes left)'::text);
    oks := array_append(oks, q = 500 and (select quantity from public.inventory where pharmacy_id = a and medicine_id = m1) = 15);
    details := array_append(details, q::text);
    update private.subscriptions set ends_at = now() - interval '30 days' where pharmacy_id = a;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.change_sale_payments(a, k3, cash); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'locked subscription: refused'::text);
    oks := array_append(oks, got = 'subscription_inactive'); details := array_append(details, got);

    perform set_config('role', 'postgres', true);
    names := array_append(names, 'log table closed to clients; anon cannot call; helpers not callable'::text);
    oks := array_append(oks,
      (select rel.relrowsecurity and not has_table_privilege('authenticated', rel.oid, 'select')
              and not has_table_privilege('anon', rel.oid, 'select')
       from pg_class rel join pg_namespace ns on ns.oid = rel.relnamespace
       where ns.nspname = 'private' and rel.relname = 'payment_changes')
      and not has_function_privilege('anon', 'public.change_sale_payments(uuid,uuid,jsonb,boolean)', 'execute')
      and not has_function_privilege('authenticated', 'private.payment_change_refusal(uuid)', 'execute')
      and not has_function_privilege('authenticated', 'private.ticket_closes(uuid)', 'execute'));
    details := array_append(details, 'privileges');

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
      oks := array_append(oks, false);
      details := array_append(details, format('SQLSTATE %s: %s (step: %s, after: %s)', sqlstate, sqlerrm, step,
        coalesce(names[array_length(names, 1) - 1], 'setup')));
    end if;
  end;

  perform set_config('role', 'postgres', true);
  return query
    select r.t_name, case when r.t_ok then 'نجح' else 'فشل' end, r.t_detail
    from unnest(names, oks, details) as r(t_name, t_ok, t_detail);
end;
$fn$;

select * from pg_temp.test_052();
