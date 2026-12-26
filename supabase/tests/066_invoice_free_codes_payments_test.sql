-- Dawaï — test of 066_invoice_free_codes_payments. Paste into the SQL Editor (after 066) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_066()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o1 uuid := gen_random_uuid(); o2 uuid := gen_random_uuid(); w uuid := gen_random_uuid(); adm uuid := gen_random_uuid();
  as_o1 text; as_o2 text; as_w text; as_adm text;
  a uuid; b uuid; d uuid; s1 uuid; s2 uuid; m1 uuid; m2 uuid; m3 uuid;
  i1 uuid := gen_random_uuid(); i2 uuid := gen_random_uuid(); i3 uuid := gen_random_uuid(); k uuid := gen_random_uuid();
  j jsonb; got text; n int; q numeric;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o1, 't066.a@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"A 066"}'),
      (o2, 't066.b@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"B 066"}'),
      (w, 't066.w@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W 066"}'),
      (adm, 't066.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Admin 066"}');
    insert into private.admins (user_id) values (adm);
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 066 A', 'ksar', o1, 18.1, -15.97) returning id into a;
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 066 B', 'ksar', o2, 20.9, -17.03) returning id into b;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o1, 'owner', 'active'), (b, o2, 'owner', 'active'), (a, w, 'worker', 'active');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id in (a, b);
    insert into public.medicines (name, form, verified) values ('TESTSEIZE 5 MG', null, true) returning id into m1;
    insert into public.medicines (name, form, verified) values ('TESTMARQUE', '10 MG', true) returning id into m2;
    insert into public.medicines (name, form, verified) values ('TESTAUTRE', null, true) returning id into m3;
    as_o1 := json_build_object('sub', o1, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_o2 := json_build_object('sub', o2, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_adm := json_build_object('sub', adm, 'role', 'authenticated', 'is_anonymous', false)::text;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_adm, true);
    d := public.admin_save_supplier_directory(null, '{"name":"YYY GROSSISTE TEST","return_hours_nktt":48,"return_hours_interior":168}');
    perform set_config('request.jwt.claims', as_o1, true);
    s1 := public.save_supplier(a, null, 'YYY GROSSISTE TEST');

    step := 'free boxes';
    -- 10 paid + 2 free for 600: 12 boxes at 50.
    perform public.save_purchase_draft(a, jsonb_build_object('id', i1, 'supplier_id', s1, 'ref', 'F-1', 'date', today - 1, 'terms', 'credit',
      'due_date', today + 30, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m1, 'quantity', 12, 'free_quantity', 2, 'cost_total', 600,
                           'sale_price', 70, 'public_price', 75, 'supplier_code', ' ab-1 '),
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m3, 'quantity', 1, 'cost_total', 40, 'sale_price', 60,
                           'supplier_code', '34009000066'))));
    begin perform public.save_purchase_draft(a, jsonb_build_object('id', gen_random_uuid(), 'supplier_id', s1, 'ref', 'F-X', 'date', today,
            'terms', 'cash', 'version', 0, 'lines', jsonb_build_array(
              jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m1, 'quantity', 2, 'free_quantity', 3, 'cost_total', 1))));
          got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'more free than the line holds is refused'::text); oks := array_append(oks, got = 'invalid_quantity'); details := array_append(details, got);
    perform public.approve_purchase(a, i1, 1);
    j := public.get_purchase(a, i1);
    n := (select quantity from public.inventory where pharmacy_id = a and medicine_id = m1);
    names := array_append(names, 'the stock takes paid + free'::text); oks := array_append(oks, n = 12); details := array_append(details, n::text);
    names := array_append(names, 'the line keeps free, code (cleaned) and public price; total 640'::text);
    oks := array_append(oks, (j -> 'lines' -> 0 ->> 'free_quantity')::int = 2 and j -> 'lines' -> 0 ->> 'supplier_code' = 'AB-1'
      and (j -> 'lines' -> 0 ->> 'public_price')::numeric = 75 and (j ->> 'total')::numeric = 640);
    details := array_append(details, j::text);
    perform set_config('role', 'postgres', true);
    select unit_cost into q from private.inventory_costs where pharmacy_id = a and medicine_id = m1;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'the cost of a box is the amount over paid + free: 50'::text); oks := array_append(oks, q = 50); details := array_append(details, q::text);
    names := array_append(names, 'return delay in Nouakchott: 48 h after the invoice date'::text);
    oks := array_append(oks, (j ->> 'return_hours')::int = 48 and (j ->> 'return_until')::date = today + 1); details := array_append(details, j ->> 'return_until');

    step := 'codes are shared';
    perform set_config('request.jwt.claims', as_o2, true);
    s2 := public.save_supplier(b, null, 'yyy grossiste test');
    j := public.match_purchase_rows(b, jsonb_build_array(jsonb_build_object('name', 'libellé inconnu', 'codes', '[]'::jsonb, 'supplier_code', 'ab-1')), s2);
    names := array_append(names, 'another pharmacy, same supplier: the code proposes the medicine'::text);
    oks := array_append(oks, (j -> 0 ->> 'medicine_id')::uuid = m1); details := array_append(details, j::text);
    j := public.match_purchase_rows(b, jsonb_build_array(jsonb_build_object('name', 'libellé inconnu', 'codes', '[]'::jsonb, 'supplier_code', 'ab-1')));
    names := array_append(names, 'without the supplier a code says nothing'::text); oks := array_append(oks, j -> 0 ->> 'medicine_id' is null); details := array_append(details, j::text);
    j := public.match_purchase_rows(b, jsonb_build_array(
      jsonb_build_object('name', 'GENERIQUE 10 MG (Testmarque)', 'codes', '[]'::jsonb),
      jsonb_build_object('name', 'TESTSEIZE 5 MG (Quelconque)', 'codes', '[]'::jsonb),
      jsonb_build_object('name', 'GENERIQUE (Inexistant)', 'codes', '[]'::jsonb)), s2);
    names := array_append(names, 'the name in brackets (with the strength) and the name outside them are used'::text);
    oks := array_append(oks, (j -> 0 ->> 'medicine_id')::uuid = m2 and (j -> 1 ->> 'medicine_id')::uuid = m1 and j -> 2 ->> 'medicine_id' is null);
    details := array_append(details, j::text);
    begin perform public.match_purchase_rows(b, '[]'::jsonb, s1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'another pharmacy''s supplier is refused'::text); oks := array_append(oks, got = 'supplier_not_found'); details := array_append(details, got);
    perform public.save_purchase_draft(b, jsonb_build_object('id', i2, 'supplier_id', s2, 'ref', 'B-1', 'date', today, 'terms', 'cash', 'version', 0,
      'lines', jsonb_build_array(jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m2, 'quantity', 1, 'cost_total', 10, 'sale_price', 20))));
    perform public.approve_purchase(b, i2, 1, 'cash');
    j := public.get_purchase(b, i2);
    names := array_append(names, 'inland: the inland delay'::text); oks := array_append(oks, (j ->> 'return_hours')::int = 168); details := array_append(details, j ->> 'return_hours');

    step := 'one payment over chosen invoices';
    perform set_config('request.jwt.claims', as_o1, true);
    -- A: i1 (640, due in 30 days), then 100 due in 10 days and 200 due in 20 days; an opening balance of 500 before them.
    perform public.set_supplier_opening(a, s1, 500, today - 5);
    i2 := gen_random_uuid();
    perform public.save_purchase_draft(a, jsonb_build_object('id', i2, 'supplier_id', s1, 'ref', 'F-2', 'date', today, 'terms', 'credit',
      'due_date', today + 10, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m1, 'quantity', 1, 'cost_total', 100, 'sale_price', 120))));
    perform public.approve_purchase(a, i2, 1);
    perform public.save_purchase_draft(a, jsonb_build_object('id', i3, 'supplier_id', s1, 'ref', 'F-3', 'date', today, 'terms', 'credit',
      'due_date', today + 20, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m1, 'quantity', 1, 'cost_total', 200, 'sale_price', 220))));
    perform public.approve_purchase(a, i3, 1);
    j := public.pay_supplier(a, k, s1, 250, 'cash', null, 'R-9', array[i3, i1]);
    names := array_append(names, 'the chosen ones, oldest due first: F-3 paid, 50 on F-1; F-2 and the balance untouched'::text);
    oks := array_append(oks, (j ->> 'invoices')::int = 2 and (public.get_purchase(a, i3) ->> 'outstanding')::numeric = 0
      and (public.get_purchase(a, i1) ->> 'outstanding')::numeric = 590 and (public.get_purchase(a, i2) ->> 'outstanding')::numeric = 100
      and (public.supplier_statement(a, s1) ->> 'balance')::numeric = 500 + 640 + 100 + 200 - 250);
    details := array_append(details, j::text || ' ' || (public.supplier_statement(a, s1) ->> 'balance'));
    j := public.pay_supplier(a, k, s1, 250, 'cash', null, 'R-9', array[i3, i1]);
    names := array_append(names, 'sent twice, paid once'::text); oks := array_append(oks, (j ->> 'replayed')::boolean); details := array_append(details, j::text);
    begin perform public.pay_supplier(a, gen_random_uuid(), s1, 101, 'cash', null, null, array[i2]); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.pay_supplier(a, gen_random_uuid(), s1, 1, 'cash', null, null, array[gen_random_uuid()]); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    names := array_append(names, 'more than the chosen ones, or a foreign one, refused'::text);
    oks := array_append(oks, got = 'amount_too_high invoice_not_found'); details := array_append(details, got);
    j := public.supplier_statement(a, s1);
    names := array_append(names, 'the statement gives the payment key for its receipt'::text);
    oks := array_append(oks, exists (select 1 from jsonb_array_elements(j -> 'rows') e where (e ->> 'payment_key')::uuid = k));
    details := array_append(details, k::text);

    step := 'receipt';
    perform set_config('role', 'postgres', true);
    perform set_config('request.jwt.claims', as_o1, true);
    got := private.invoice_file_allowed(a::text || '/' || k::text || '/' || gen_random_uuid()::text || '.jpg', 'add')::text;
    perform set_config('request.jwt.claims', as_w, true);
    got := got || ' ' || private.invoice_file_allowed(a::text || '/' || k::text || '/' || gen_random_uuid()::text || '.jpg', 'read')::text;
    perform set_config('request.jwt.claims', as_o2, true);
    got := got || ' ' || private.invoice_file_allowed(a::text || '/' || k::text || '/' || gen_random_uuid()::text || '.jpg', 'read')::text;
    names := array_append(names, 'receipt photo: the owner adds it; a worker and another pharmacy see nothing'::text);
    oks := array_append(oks, got = 'true false false'); details := array_append(details, got);
    select count(*) into n from pg_class c where c.relnamespace = 'private'::regnamespace and c.relname = 'supplier_codes' and c.relrowsecurity;
    names := array_append(names, 'row level security on supplier_codes'::text); oks := array_append(oks, n = 1); details := array_append(details, n::text);

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'unexpected error'::text);
      oks := array_append(oks, false);
      details := array_append(details, sqlstate || ' ' || sqlerrm || ' @ ' || step);
    end if;
  end;
  return query
    select x.n, case when x.ok then 'نجح' else 'فشل' end, x.d
    from unnest(names, oks, details) as x(n, ok, d);
end;
$fn$;

select * from pg_temp.test_066();
