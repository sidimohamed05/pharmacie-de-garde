-- Dawaï — test of 070_stock_alert_export. Paste into the SQL Editor (after 070) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح » (12 rows).
create or replace function pg_temp.test_070()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid(); w uuid := gen_random_uuid(); v uuid := gen_random_uuid(); x uuid := gen_random_uuid();
  as_o text; as_w text; as_v text; as_x text;
  a uuid; b uuid; m1 uuid; m2 uuid; m3 uuid; m4 uuid;
  s1 uuid; s2 uuid;
  i1 uuid := gen_random_uuid(); i2 uuid := gen_random_uuid(); i3 uuid := gen_random_uuid(); i4 uuid := gen_random_uuid();
  j jsonb; got text; n int;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't070.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 070"}'),
      (w, 't070.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 070"}'),
      (v, 't070.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 070","account_kind":"viewer"}'),
      (x, 't070.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 070"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 070', 'ksar', o) returning id into a;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 070 B', 'ksar', x) returning id into b;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, w, 'worker', 'active'), (b, x, 'owner', 'active')
    on conflict (pharmacy_id, user_id) do nothing;
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id in (a, b);
    insert into public.medicines (name, form, barcode, verified) values ('TEST070 ALPHA', 'Cp', '6007000000017', true) returning id into m1;
    insert into public.medicines (name, verified) values ('TEST070 BETA', true) returning id into m2;
    insert into public.medicines (name, verified) values ('TEST070 GAMMA', true) returning id into m3;
    insert into public.medicines (name, verified) values ('TEST070 DELTA', true) returning id into m4;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);

    step := 'purchases';
    s1 := public.save_supplier(a, null, 'Grossiste Un 070');
    s2 := public.save_supplier(a, null, 'Grossiste Deux 070');
    -- ALPHA, LOT-A, expires in 30 days, from supplier one (approved).
    perform public.save_purchase_draft(a, jsonb_build_object('id', i1, 'supplier_id', s1, 'ref', 'A-1', 'date', today - 3, 'terms', 'cash', 'version', 0,
      'lines', jsonb_build_array(jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m1, 'quantity', 10, 'cost_total', 1000,
                                                    'sale_price', 150, 'expires_on', today + 30, 'batch_no', 'LOT-A'))));
    perform public.approve_purchase(a, i1, 1);
    -- GAMMA: two approved invoices (supplier one, then supplier two later), sold out afterwards.
    perform public.save_purchase_draft(a, jsonb_build_object('id', i2, 'supplier_id', s1, 'ref', 'A-2', 'date', today - 10, 'terms', 'cash', 'version', 0,
      'lines', jsonb_build_array(jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m3, 'quantity', 2, 'cost_total', 100, 'sale_price', 90))));
    perform public.approve_purchase(a, i2, 1);
    perform public.save_purchase_draft(a, jsonb_build_object('id', i3, 'supplier_id', s2, 'ref', 'B-1', 'date', today - 1, 'terms', 'cash', 'version', 0,
      'lines', jsonb_build_array(jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m3, 'quantity', 3, 'cost_total', 150, 'sale_price', 90))));
    perform public.approve_purchase(a, i3, 1);
    -- A draft (never approved) with the same date and batch as ALPHA: it must not name a supplier.
    perform public.save_purchase_draft(a, jsonb_build_object('id', i4, 'supplier_id', s2, 'ref', 'B-2', 'date', today, 'terms', 'cash', 'version', 0,
      'lines', jsonb_build_array(jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m1, 'quantity', 1, 'cost_total', 100,
                                                    'expires_on', today + 30, 'batch_no', 'LOT-A'))));

    step := 'stock';
    perform set_config('role', 'postgres', true);
    update public.inventory set quantity = 0 where pharmacy_id = a and medicine_id = m3;
    -- BETA: typed by hand, 4 expired + 2 far from expiry + 1 undated. DELTA: in the list with no box, never bought.
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, m2, 7, 50), (a, m4, 0, 60);
    insert into private.stock_batches (pharmacy_id, medicine_id, quantity, expires_on, batch_no) values
      (a, m2, 4, today - 5, null), (a, m2, 2, today + 700, null);
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (b, m4, 0, 60);
    perform set_config('role', 'authenticated', true);

    step := 'rows';
    j := public.stock_alert_export(a);
    names := array_append(names, 'four rows: expired, then soon, then the two that ran out'::text);
    oks := array_append(oks, jsonb_array_length(j) = 4 and
      (select string_agg(e.value ->> 'status', ',' order by e.ordinality) from jsonb_array_elements(j) with ordinality e) = 'expired,soon,out,out');
    details := array_append(details, j::text);
    names := array_append(names, 'expired batch: 4 of the 7 boxes, typed by hand so no supplier'::text);
    oks := array_append(oks, j -> 0 ->> 'name' = 'TEST070 BETA' and (j -> 0 ->> 'quantity')::int = 7 and (j -> 0 ->> 'batch_quantity')::int = 4
      and (j -> 0 ->> 'expires_on')::date = today - 5 and j -> 0 -> 'supplier' = 'null'::jsonb);
    details := array_append(details, (j -> 0)::text);
    names := array_append(names, 'soon batch: barcode, date, supplier of the approved invoice (not the draft)'::text);
    oks := array_append(oks, j -> 1 ->> 'name' = 'TEST070 ALPHA' and (j -> 1 ->> 'barcode') like '%6007000000017%'
      and (j -> 1 ->> 'batch_quantity')::int = 10 and j -> 1 ->> 'batch_no' = 'LOT-A' and j -> 1 ->> 'supplier' = 'Grossiste Un 070');
    details := array_append(details, (j -> 1)::text);
    names := array_append(names, 'ran out, never bought: quantity 0, no date, no supplier'::text);
    oks := array_append(oks, j -> 2 ->> 'name' = 'TEST070 DELTA' and (j -> 2 ->> 'quantity')::int = 0
      and j -> 2 -> 'expires_on' = 'null'::jsonb and j -> 2 -> 'supplier' = 'null'::jsonb);
    details := array_append(details, (j -> 2)::text);
    names := array_append(names, 'ran out: supplier of the latest invoice'::text);
    oks := array_append(oks, j -> 3 ->> 'name' = 'TEST070 GAMMA' and j -> 3 ->> 'supplier' = 'Grossiste Deux 070');
    details := array_append(details, (j -> 3)::text);
    j := public.stock_alert_export(a, 12);
    names := array_append(names, 'a batch 700 days away stays out, even at 12 months'::text);
    oks := array_append(oks, jsonb_array_length(j) = 4); details := array_append(details, jsonb_array_length(j)::text);

    step := 'cancelled invoice';
    -- A purchase is cancelled only while its boxes are still there: give them back, cancel, empty again.
    perform set_config('role', 'postgres', true);
    update public.inventory set quantity = 5 where pharmacy_id = a and medicine_id = m3;
    perform set_config('role', 'authenticated', true);
    perform public.cancel_purchase(a, i3, 'saisie en double');
    perform set_config('role', 'postgres', true);
    update public.inventory set quantity = 0 where pharmacy_id = a and medicine_id = m3;
    perform set_config('role', 'authenticated', true);
    j := public.stock_alert_export(a);
    names := array_append(names, 'a cancelled invoice no longer names the supplier'::text);
    oks := array_append(oks, (select e.value ->> 'supplier' from jsonb_array_elements(j) e where e.value ->> 'name' = 'TEST070 GAMMA') = 'Grossiste Un 070');
    details := array_append(details, j::text);

    step := 'access';
    perform set_config('request.jwt.claims', as_w, true);
    n := jsonb_array_length(public.stock_alert_export(a));
    names := array_append(names, 'worker reads it'::text); oks := array_append(oks, n = 4); details := array_append(details, n::text);
    perform set_config('request.jwt.claims', as_v, true);
    n := jsonb_array_length(public.stock_alert_export(a));
    names := array_append(names, 'viewer reads it'::text); oks := array_append(oks, n = 4); details := array_append(details, n::text);
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.stock_alert_export(a); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'another owner reads nothing of A'::text); oks := array_append(oks, got = 'not_member'); details := array_append(details, got);
    perform set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role', 'authenticated', 'is_anonymous', true)::text, true);
    begin perform public.stock_alert_export(a); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anonymous refused'::text); oks := array_append(oks, got = 'anonymous_not_allowed'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'the public key alone cannot call it'::text);
    oks := array_append(oks, not has_function_privilege('anon', 'public.stock_alert_export(uuid,integer)', 'execute'));
    details := array_append(details, ''::text);

    raise exception 'rollback_test';
  exception when others then
    if sqlerrm <> 'rollback_test' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
      oks := array_append(oks, false);
      details := array_append(details, 'SQLSTATE ' || sqlstate || ': ' || sqlerrm || ' (step: ' || step || ')');
    end if;
  end;
  return query select t.n, case when t.ok then 'نجح' else 'فشل' end, t.d
    from unnest(names, oks, details) with ordinality as t(n, ok, d, i) order by t.i;
end;
$fn$;
select * from pg_temp.test_070();
