-- Dawaï — test of 056_suppliers_purchases. Paste into the SQL Editor (after 056, 057 and 058 are also fine) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_056()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid();     -- owner
  w uuid := gen_random_uuid();     -- worker
  v uuid := gen_random_uuid();     -- viewer
  x uuid := gen_random_uuid();     -- owner of another pharmacy
  as_o text; as_w text; as_v text; as_x text;
  a uuid; b uuid; m1 uuid; m2 uuid;
  s1 uuid; s2 uuid; s3 uuid;
  i1 uuid := gen_random_uuid(); i2 uuid := gen_random_uuid(); i3 uuid := gen_random_uuid();
  l1 uuid := gen_random_uuid(); l2 uuid := gen_random_uuid(); l3 uuid := gen_random_uuid(); l4 uuid := gen_random_uuid();
  doc jsonb; j jsonb; got text; n int; q numeric;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't056.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 056"}'),
      (w, 't056.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 056"}'),
      (v, 't056.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 056","account_kind":"viewer"}'),
      (x, 't056.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 056"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 056', 'ksar', o) returning id into a;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 056 B', 'ksar', x) returning id into b;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, w, 'worker', 'active'), (b, x, 'owner', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null
    where pharmacy_id in (a, b);
    insert into public.medicines (name, form, verified) values ('TEST056 ALPHA', 'Cp', true) returning id into m1;
    insert into public.medicines (name, verified) values ('TEST056 BETA', true) returning id into m2;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, m2, 5, 120);
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    perform set_config('role', 'authenticated', true);

    -- ------------------------------------------------------------------ suppliers
    step := 'suppliers';
    perform set_config('request.jwt.claims', as_o, true);
    s1 := public.save_supplier(a, null, '  Grossiste   Étoile ', '22334455', 'Ksar', 'MR13-0001', 'note');
    names := array_append(names, 'owner adds a supplier'::text); oks := array_append(oks, s1 is not null); details := array_append(details, s1::text);

    begin perform public.save_supplier(a, null, 'grossiste etoile'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'same name (case, accents, spaces) refused'::text); oks := array_append(oks, got = 'supplier_exists'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_x, true);
    s3 := public.save_supplier(b, null, 'Grossiste Étoile');
    names := array_append(names, 'another pharmacy may use the same name'::text); oks := array_append(oks, s3 is not null and s3 <> s1); details := array_append(details, s3::text);

    perform set_config('request.jwt.claims', as_w, true);
    s2 := public.save_supplier(a, null, 'Comptoir 056', null, null, 'SECRET-IBAN');
    begin perform public.save_supplier(a, s2, 'Comptoir 056 bis'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker adds a supplier but cannot change one'::text); oks := array_append(oks, s2 is not null and got = 'not_owner'); details := array_append(details, got);

    j := public.list_suppliers(a);
    names := array_append(names, 'worker: names only, no total, no debt, no bank account'::text);
    oks := array_append(oks, jsonb_array_length(j) = 2 and not exists (
      select 1 from jsonb_array_elements(j) e where e.value -> 'debt' <> 'null'::jsonb or e.value -> 'purchases_total' <> 'null'::jsonb
                                                  or e.value -> 'bank_account' <> 'null'::jsonb));
    details := array_append(details, j::text);

    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.save_supplier(a, null, 'Viewer supplier'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'viewer cannot write'::text); oks := array_append(oks, got = 'viewer_read_only'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.list_suppliers(a); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'another owner reads nothing of A'::text); oks := array_append(oks, got = 'not_member'); details := array_append(details, got);

    -- ------------------------------------------------------------------ a draft typed by the owner
    step := 'draft';
    perform set_config('request.jwt.claims', as_o, true);
    -- 10 x ALPHA bought 4000 (sale 500), 4 x a new product bought 100 x 4 (sale left to the rule), discount 440
    doc := jsonb_build_object('id', i1, 'supplier_id', s1, 'ref', ' FA-001 ', 'date', today, 'terms', 'credit', 'due_date', today + 5,
      'discount', 440, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', l1, 'medicine_id', m1, 'quantity', 10, 'cost_total', 4000, 'sale_price', 500,
                           'expires_on', today + 400, 'batch_no', 'LOT-A', 'barcode', '6001234567894'),
        jsonb_build_object('id', l2, 'new_name', 'TEST056 NOUVEAU', 'new_form', 'Sirop', 'quantity', 4, 'cost_total', 400)));
    n := public.save_purchase_draft(a, doc);
    j := public.get_purchase(a, i1);
    names := array_append(names, 'draft saved: version 1, two lines, nothing in the stock yet'::text);
    oks := array_append(oks, n = 1 and j ->> 'status' = 'draft' and jsonb_array_length(j -> 'lines') = 2
      and not exists (select 1 from public.inventory where pharmacy_id = a and medicine_id = m1));
    details := array_append(details, j::text);

    begin perform public.save_purchase_draft(a, doc); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'saving with an old version refused'::text); oks := array_append(oks, got = 'draft_conflict'); details := array_append(details, got);

    begin
      perform public.save_purchase_draft(a, jsonb_build_object('id', i2, 'supplier_id', s1, 'ref', 'fa - 001', 'date', today, 'terms', 'cash',
        'version', 0, 'lines', '[]'::jsonb)); got := 'no error';
    exception when others then got := sqlerrm; end;
    names := array_append(names, 'same supplier and same invoice number refused'::text); oks := array_append(oks, got = 'duplicate_invoice'); details := array_append(details, got);

    begin
      perform public.save_purchase_draft(a, jsonb_build_object('id', i2, 'supplier_id', s1, 'ref', 'FA-002', 'date', today, 'terms', 'credit',
        'version', 0, 'lines', '[]'::jsonb)); got := 'no error';
    exception when others then got := sqlerrm; end;
    names := array_append(names, 'credit without a due date refused'::text); oks := array_append(oks, got = 'due_date_required'); details := array_append(details, got);

    begin perform public.delete_supplier(a, s1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a supplier with an invoice cannot be deleted'::text); oks := array_append(oks, got = 'supplier_has_invoices'); details := array_append(details, got);

    -- ------------------------------------------------------------------ the worker on the draft
    step := 'worker';
    perform set_config('request.jwt.claims', as_w, true);
    j := public.get_purchase(a, i1);
    names := array_append(names, 'worker reads the draft without any purchase price or discount'::text);
    oks := array_append(oks, j -> 'discount' = 'null'::jsonb and j -> 'payments' = 'null'::jsonb and not exists (
      select 1 from jsonb_array_elements(j -> 'lines') e where e.value -> 'cost_total' <> 'null'::jsonb));
    details := array_append(details, j::text);

    n := public.save_purchase_draft(a, jsonb_set(jsonb_set(jsonb_set(doc, '{version}', '1'), '{discount}', '0'),
                                                 '{lines,0,cost_total}', '1'));
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'worker saves: the manager''s purchase price and discount are kept'::text);
    oks := array_append(oks, n = 2 and (select cost_total from private.purchase_lines where id = l1) = 4000
      and (select discount from private.purchase_invoices where id = i1) = 440);
    details := array_append(details, n::text);
    perform set_config('role', 'authenticated', true);

    begin perform public.approve_purchase(a, i1, 2); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker cannot approve'::text); oks := array_append(oks, got = 'not_allowed'); details := array_append(details, got);

    begin perform public.set_purchase_settings(a, true); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker cannot give himself the right'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);

    -- ------------------------------------------------------------------ approval by the owner
    step := 'approval';
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.approve_purchase(a, i1, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'approving an older version refused'::text); oks := array_append(oks, got = 'draft_conflict'); details := array_append(details, got);

    j := public.approve_purchase(a, i1, 2);
    names := array_append(names, 'approved: 2 lines, 14 boxes, 1 new product'::text);
    oks := array_append(oks, (j ->> 'lines')::int = 2 and (j ->> 'boxes')::int = 14 and (j ->> 'new_products')::int = 1);
    details := array_append(details, j::text);

    perform set_config('role', 'postgres', true);
    select medicine_id into m1 from private.purchase_lines where id = l1;
    -- discount 440 on 4400: 10 % of each line. ALPHA 3600 / 10 = 360; new product 360 / 4 = 90
    names := array_append(names, 'stock and dated batch: 10 boxes, lot, date, purchase price after the discount'::text);
    oks := array_append(oks, (select quantity from public.inventory where pharmacy_id = a and medicine_id = m1) = 10
      and exists (select 1 from private.stock_batches where pharmacy_id = a and medicine_id = m1 and quantity = 10
                  and batch_no = 'LOT-A' and expires_on = today + 400 and unit_cost = 360));
    details := array_append(details, coalesce((select string_agg(format('%s@%s', quantity, unit_cost), ',') from private.stock_batches where pharmacy_id = a), 'none'));

    names := array_append(names, 'sale price written is kept; last purchase price recorded'::text);
    oks := array_append(oks, (select sale_price from public.inventory where pharmacy_id = a and medicine_id = m1) = 500
      and (select unit_cost from private.inventory_costs where pharmacy_id = a and medicine_id = m1) = 360);
    details := array_append(details, coalesce((select sale_price::text from public.inventory where pharmacy_id = a and medicine_id = m1), 'null'));

    select i.sale_price into q from public.inventory i join public.medicines m on m.id = i.medicine_id
    where i.pharmacy_id = a and m.name = 'TEST056 NOUVEAU';
    names := array_append(names, 'no sale price written: the margin rule (90 + 25 % = 112.5 -> 113, nearest ouguiya)'::text);
    oks := array_append(oks, q = 113); details := array_append(details, coalesce(q::text, 'null'));

    names := array_append(names, 'the invoice keeps the source of each item and the totals'::text);
    oks := array_append(oks, (select total from private.purchase_invoices where id = i1) = 3960
      and (select sum(net_total) from private.purchase_lines where invoice_id = i1) = 3960
      and not exists (select 1 from private.purchase_lines where invoice_id = i1 and medicine_id is null));
    details := array_append(details, (select total::text from private.purchase_invoices where id = i1));

    names := array_append(names, 'the barcode entered the shared dictionary'::text);
    oks := array_append(oks, exists (select 1 from private.barcode_votes where code = '6001234567894' and pharmacy_id = a and medicine_id = m1));
    details := array_append(details, coalesce((select status from private.barcode_codes where code = '6001234567894'), 'absent'));
    perform set_config('role', 'authenticated', true);

    begin perform public.approve_purchase(a, i1, 3); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'approved once only'::text); oks := array_append(oks, got = 'already_approved'); details := array_append(details, got);

    begin perform public.save_purchase_draft(a, jsonb_set(doc, '{version}', '3')); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'an approved invoice cannot be changed'::text); oks := array_append(oks, got = 'already_approved'); details := array_append(details, got);

    begin perform public.delete_purchase_draft(a, i1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'an approved invoice cannot be deleted'::text); oks := array_append(oks, got = 'already_approved'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_w, true);
    j := public.get_purchase(a, i1);
    names := array_append(names, 'worker: approved invoice without purchase price, total or debt'::text);
    oks := array_append(oks, j -> 'total' = 'null'::jsonb and j -> 'outstanding' = 'null'::jsonb and j -> 'payments' = 'null'::jsonb
      and not exists (select 1 from jsonb_array_elements(j -> 'lines') e
                      where e.value -> 'cost_total' <> 'null'::jsonb or e.value -> 'net_total' <> 'null'::jsonb));
    details := array_append(details, j::text);

    perform set_config('request.jwt.claims', as_v, true);
    j := public.get_purchase(a, i1);
    names := array_append(names, 'viewer reads the amounts and the debt'::text);
    oks := array_append(oks, (j ->> 'total')::numeric = 3960 and (j ->> 'outstanding')::numeric = 3960);
    details := array_append(details, j::text);
    begin perform public.approve_purchase(a, i1, 3); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'viewer cannot approve'::text); oks := array_append(oks, got = 'viewer_read_only'); details := array_append(details, got);

    -- ------------------------------------------------------------------ a worker allowed to approve; cash invoice
    step := 'worker approves';
    perform set_config('request.jwt.claims', as_o, true);
    perform public.set_purchase_settings(a, true);
    perform set_config('request.jwt.claims', as_w, true);
    perform public.save_purchase_draft(a, jsonb_build_object('id', i2, 'supplier_id', s2, 'ref', '77', 'date', today, 'terms', 'cash',
      'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', l3, 'medicine_id', m2, 'quantity', 3, 'cost_total', 100, 'sale_price', 130))));
    j := public.approve_purchase(a, i2, 1, 'bankily');
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'allowed worker: price typed, approved; 5 + 3 boxes without a date, price updated'::text);
    oks := array_append(oks, (select quantity from public.inventory where pharmacy_id = a and medicine_id = m2) = 8
      and (select sale_price from public.inventory where pharmacy_id = a and medicine_id = m2) = 130
      and (select unit_cost from private.inventory_costs where pharmacy_id = a and medicine_id = m2) = 33.33);
    details := array_append(details, j::text);
    names := array_append(names, 'cash invoice: paid at approval with the method chosen'::text);
    oks := array_append(oks, exists (select 1 from private.supplier_payments where invoice_id = i2 and method = 'bankily' and amount = 100)
      and private.invoice_outstanding(i2) = 0);
    details := array_append(details, private.invoice_outstanding(i2)::text);
    perform set_config('role', 'authenticated', true);

    -- ------------------------------------------------------------------ errors of the approval
    step := 'approval errors';
    perform set_config('request.jwt.claims', as_o, true);
    perform public.save_purchase_draft(a, jsonb_build_object('id', i3, 'supplier_id', s2, 'ref', '78', 'date', today, 'terms', 'cash',
      'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', l4, 'medicine_id', m2, 'quantity', 2, 'cost_total', '', 'expires_on', today - 1))));
    begin perform public.approve_purchase(a, i3, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a line without a purchase price refuses the approval'::text); oks := array_append(oks, got = 'cost_required'); details := array_append(details, got);

    perform public.save_purchase_draft(a, jsonb_build_object('id', i3, 'supplier_id', s2, 'ref', '78', 'date', today, 'terms', 'cash',
      'version', 1, 'lines', jsonb_build_array(
        jsonb_build_object('id', l4, 'medicine_id', m2, 'quantity', 2, 'cost_total', 10, 'expires_on', today - 1))));
    begin perform public.approve_purchase(a, i3, 2); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'an expired box refuses the approval; nothing added'::text);
    oks := array_append(oks, got = 'expiry_in_past'); details := array_append(details, got);
    perform public.delete_purchase_draft(a, i3);
    names := array_append(names, 'a draft can be deleted'::text);
    oks := array_append(oks, (public.list_purchases(a) ->> 'total_count')::int = 2); details := array_append(details, public.list_purchases(a) ->> 'total_count');

    -- ------------------------------------------------------------------ supplier list, archive, file rows
    step := 'lists';
    j := public.list_suppliers(a);
    names := array_append(names, 'owner: purchases, debt and last invoice of each supplier'::text);
    oks := array_append(oks, exists (select 1 from jsonb_array_elements(j) e where e.value ->> 'id' = s1::text
      and (e.value ->> 'purchases_total')::numeric = 3960 and (e.value ->> 'debt')::numeric = 3960
      and e.value -> 'last_invoice' ->> 'ref' = 'FA-001'));
    details := array_append(details, j::text);

    perform public.archive_supplier(a, s2, true);
    begin
      perform public.save_purchase_draft(a, jsonb_build_object('id', gen_random_uuid(), 'supplier_id', s2, 'ref', '79', 'date', today,
        'terms', 'cash', 'version', 0, 'lines', '[]'::jsonb)); got := 'no error';
    exception when others then got := sqlerrm; end;
    names := array_append(names, 'no new invoice for an archived supplier'::text); oks := array_append(oks, got = 'supplier_archived'); details := array_append(details, got);

    j := public.match_purchase_rows(a, jsonb_build_array(
      jsonb_build_object('name', 'whatever', 'codes', jsonb_build_array('6001234567894')),
      jsonb_build_object('name', 'test056  beta', 'codes', '[]'::jsonb),
      jsonb_build_object('name', 'TEST056 BET', 'codes', '[]'::jsonb)));
    names := array_append(names, 'file rows: matched by code, by exact name, never by a resemblance'::text);
    oks := array_append(oks, j -> 0 ->> 'medicine_id' = m1::text and j -> 1 ->> 'medicine_id' = m2::text
      and j -> 2 -> 'medicine_id' = 'null'::jsonb);
    details := array_append(details, j::text);

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
      oks := array_append(oks, false);
      details := array_append(details, format('SQLSTATE %s: %s (step: %s, after: %s)', sqlstate, sqlerrm, step,
        coalesce(names[array_length(names, 1)], 'setup')));
    end if;
  end;
  return query
    select t.t_name, case when t.t_ok then 'نجح' else 'فشل' end, t.t_detail
    from unnest(names, oks, details) with ordinality as t(t_name, t_ok, t_detail, t_i)
    order by t.t_i;
end;
$fn$;

select * from pg_temp.test_056();
