-- Dawaï — test of 055_sales_log_matched. Paste into the SQL Editor (after 055) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_055()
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
  a uuid; m1 uuid; m2 uuid; k4 uuid;
  k1 uuid := gen_random_uuid(); k2 uuid := gen_random_uuid(); k3 uuid := gen_random_uuid();
  j jsonb; t jsonb; got text; n int; q numeric; q2 numeric;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
  cl uuid := gen_random_uuid(); cl2 uuid := gen_random_uuid();
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't055.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 055"}'),
      (c, 't055.co@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Co 055"}'),
      (w, 't055.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 055"}'),
      (w2, 't055.worker2@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker2 055"}'),
      (v, 't055.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 055","account_kind":"viewer"}'),
      (x, 't055.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 055"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 055', 'ksar', o) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, c, 'co_owner', 'active'), (a, w, 'worker', 'active'), (a, w2, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days' where pharmacy_id = a;
    insert into public.medicines (name, verified) values ('TEST055 A', true) returning id into m1;
    insert into public.medicines (name, verified) values ('TEST055 B', true) returning id into m2;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, m1, 20, 100), (a, m2, 20, 50);
    insert into private.stock_batches (pharmacy_id, medicine_id, quantity, expires_on, unit_cost) values (a, m1, 20, today + 300, 60);
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w2 := json_build_object('sub', w2, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;

    -- Today: worker k1 = A x2 (200 cash), k2 = A x1 + B x1 (150: 100 Bankily + 50 cash, 10 off -> 140);
    -- other worker k3 = B x1 (50 Masrvi). Yesterday: a sale without a connection, k4 = A x1 (100 cash).
    step := 'sales';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    perform public.set_sale_settings(a, true, 20, '[{"code":"bankily","enabled":true},{"code":"masrvi","enabled":true}]');
    perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_cart(a, k1, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 2)), 0, '[{"method":"cash","amount":200}]');
    perform public.sell_cart(a, k2, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1),
      jsonb_build_object('medicine_id', m2, 'quantity', 1)), 10, '[{"method":"bankily","amount":100},{"method":"cash","amount":40}]');
    k4 := gen_random_uuid();
    perform public.sell_cart(a, k4, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0,
      '[{"method":"cash","amount":100}]', null, (today - 1)::timestamp at time zone 'Africa/Nouakchott' + interval '12 hours');
    perform set_config('request.jwt.claims', as_w2, true);
    perform public.sell_cart(a, k3, jsonb_build_array(jsonb_build_object('medicine_id', m2, 'quantity', 1)), 0, '[{"method":"masrvi","amount":50}]');

    step := 'matched';
    perform set_config('request.jwt.claims', as_o, true);
    j := public.sales_log_totals(a, today - 1, today);
    names := array_append(names, 'no medicine name: nothing matched, totals as before'::text);
    oks := array_append(oks, j -> 'matched' = 'null'::jsonb and (j ->> 'operations')::int = 4 and (j ->> 'total')::numeric = 490);
    details := array_append(details, j::text);
    t := public.sale_tickets(a, today - 1, today, null, null, 500, 0);
    j := public.sales_log_totals(a, today - 1, today, null, ' test055 a ');
    names := array_append(names, 'one medicine: 1 name, 4 boxes; the totals still count whole sales'::text);
    oks := array_append(oks, (j -> 'matched' ->> 'medicines')::int = 1 and (j -> 'matched' ->> 'boxes')::int = 4
      and (j ->> 'operations')::int = 3 and (j ->> 'total')::numeric = 440);
    details := array_append(details, j::text);
    select coalesce(sum((l.value ->> 'amount')::numeric), 0), coalesce(sum((l.value ->> 'profit')::numeric), 0) into q, q2
    from jsonb_array_elements(t -> 'tickets') r, jsonb_array_elements(r.value -> 'lines') l
    where l.value ->> 'name' = 'TEST055 A';
    names := array_append(names, 'its amount and profit are those of its own lines'::text);
    oks := array_append(oks, (j -> 'matched' ->> 'amount')::numeric = q and (j -> 'matched' ->> 'profit')::numeric = q2
      and q < 440);
    details := array_append(details, format('%s / amount %s, profit %s', j -> 'matched', q, q2));
    j := public.sales_log_totals(a, today - 1, today, null, 'test055 b');
    names := array_append(names, 'no purchase price: boxes and amount, profit unknown'::text);
    oks := array_append(oks, (j -> 'matched' ->> 'boxes')::int = 2 and (j -> 'matched' ->> 'amount')::numeric > 0
      and j -> 'matched' -> 'profit' = 'null'::jsonb);
    details := array_append(details, (j -> 'matched')::text);
    j := public.sales_log_totals(a, today - 1, today, null, 'test055');
    names := array_append(names, 'a name matching two medicines: both, the whole 490'::text);
    oks := array_append(oks, (j -> 'matched' ->> 'medicines')::int = 2 and (j -> 'matched' ->> 'boxes')::int = 6
      and (j -> 'matched' ->> 'amount')::numeric = 490);
    details := array_append(details, (j -> 'matched')::text);
    j := public.sales_log_totals(a, today - 1, today, w2, 'test055 b');
    names := array_append(names, 'seller filter applies'::text);
    oks := array_append(oks, (j -> 'matched' ->> 'boxes')::int = 1 and (j -> 'matched' ->> 'amount')::numeric = 50);
    details := array_append(details, (j -> 'matched')::text);
    j := public.sales_log_totals(a, today - 1, today, null, 'test055 a', array[k1]);
    names := array_append(names, 'only the listed sales'::text);
    oks := array_append(oks, (j -> 'matched' ->> 'boxes')::int = 2 and (j -> 'matched' ->> 'amount')::numeric = 200);
    details := array_append(details, (j -> 'matched')::text);
    j := public.sales_log_totals(a, today - 9, today - 8, null, 'test055');
    names := array_append(names, 'an empty period gives zeros'::text);
    oks := array_append(oks, (j -> 'matched' ->> 'boxes')::int = 0 and (j -> 'matched' ->> 'amount')::numeric = 0);
    details := array_append(details, (j -> 'matched')::text);

    step := 'rights';
    perform set_config('request.jwt.claims', as_w, true);
    j := public.sales_log_totals(a, today - 1, today, w2, 'test055 a');
    names := array_append(names, 'a worker: his own boxes, no profit'::text);
    oks := array_append(oks, (j -> 'matched' ->> 'boxes')::int = 4 and j -> 'matched' -> 'profit' = 'null'::jsonb);
    details := array_append(details, (j -> 'matched')::text);
    perform set_config('request.jwt.claims', as_v, true);
    j := public.sales_log_totals(a, today - 1, today, null, 'test055 a');
    names := array_append(names, 'the viewer sees the profit'::text);
    oks := array_append(oks, j -> 'matched' -> 'profit' <> 'null'::jsonb); details := array_append(details, (j -> 'matched')::text);
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.sales_log_totals(a, today, today, null, 'test055'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a stranger is refused'::text);
    oks := array_append(oks, got = 'not_member'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'not callable without an account'::text);
    oks := array_append(oks, not has_function_privilege('anon', 'public.sales_log_totals(uuid,date,date,uuid,text,uuid[])', 'execute'));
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

select * from pg_temp.test_055();
