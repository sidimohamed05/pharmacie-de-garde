-- Dawaï — test of 063_gti_dues_ledger. Paste into the SQL Editor (after 063) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_063()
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
  as_o text; as_w text; as_v text;
  a uuid; m1 uuid; m2 uuid; s1 uuid; s2 uuid; c1 uuid;
  i1 uuid := gen_random_uuid(); i2 uuid := gen_random_uuid();
  y1 uuid := gen_random_uuid(); y2 uuid := gen_random_uuid(); y3 uuid := gen_random_uuid(); y4 uuid := gen_random_uuid();
  j jsonb; rows1 jsonb; rows2 jsonb; got text; n int; q numeric;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't063.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 063"}'),
      (w, 't063.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 063"}'),
      (v, 't063.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 063","account_kind":"viewer"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 063', 'ksar', o) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, o, 'owner', 'active'), (a, w, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    insert into public.medicines (name, verified) values ('TEST063 A', true) returning id into m1;
    insert into public.medicines (name, verified) values ('TEST063 B', true) returning id into m2;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, m1, 10, 100);
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);

    -- A supplier and an approved invoice already in Dawaï (500, 10 days ago).
    step := 'existing invoice';
    s1 := public.save_supplier(a, null, 'Grossiste Alpha');
    perform public.save_purchase_draft(a, jsonb_build_object('id', i1, 'supplier_id', s1, 'ref', 'F-1', 'date', today - 10, 'terms', 'credit',
      'due_date', today + 3, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m2, 'quantity', 5, 'cost_total', 500, 'sale_price', 150))));
    perform public.approve_purchase(a, i1, 1);

    rows1 := jsonb_build_array(
      jsonb_build_object('party', 'GROSSISTE  ALPHA', 'code', '1/26', 'amount', '500', 'due', (today - 9)::text, 'user', 'u'),
      jsonb_build_object('party', 'Grossiste Alpha', 'code', '2/26', 'amount', '1000.5', 'due', (today - 40)::text),
      jsonb_build_object('party', 'Grossiste Alpha', 'code', '3/26', 'amount', '200', 'due', (today + 5)::text),
      jsonb_build_object('party', 'Assurance Beta', 'code', '4/26', 'amount', '300', 'due', (today - 2)::text),
      jsonb_build_object('party', 'Fr cash', 'code', '5/26', 'amount', '50', 'due', today::text),
      -- the same (party, code) twice: the last one; a line without a date is left out
      jsonb_build_object('party', 'Assurance Beta', 'code', '4/26', 'amount', '350', 'due', (today - 2)::text),
      jsonb_build_object('party', 'Assurance Beta', 'code', '6/26', 'amount', '10', 'due', '2026-02-31'));

    step := 'rights';
    perform set_config('request.jwt.claims', as_w, true);
    got := '';
    begin perform public.gti_preview(a, rows1); got := got || 'preview:OK '; exception when others then got := got || 'preview:' || sqlerrm || ' '; end;
    begin perform public.gti_apply(a, y1, 'f', rows1); got := got || 'apply:OK '; exception when others then got := got || 'apply:' || sqlerrm || ' '; end;
    begin perform public.party_summary(a); got := got || 'summary:OK '; exception when others then got := got || 'summary:' || sqlerrm || ' '; end;
    begin perform public.party_transactions(a); got := got || 'journal:OK '; exception when others then got := got || 'journal:' || sqlerrm || ' '; end;
    begin perform public.supplier_price_memory(a, array[m2]); got := got || 'price:OK'; exception when others then got := got || 'price:' || sqlerrm; end;
    names := array_append(names, 'worker: no upload, no journal, no purchase price'::text);
    oks := array_append(oks, got = 'preview:not_owner apply:not_owner summary:not_owner journal:not_owner price:not_owner');
    details := array_append(details, got);
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.gti_apply(a, y1, 'f', rows1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'viewer cannot upload'::text); oks := array_append(oks, got = 'viewer_read_only'); details := array_append(details, got);

    step := 'preview';
    perform set_config('request.jwt.claims', as_o, true);
    j := public.gti_preview(a, rows1);
    names := array_append(names, 'preview: 5 lines, 2 left out, 3 names, alpha suggested supplier'::text);
    oks := array_append(oks, (j ->> 'lines')::int = 5 and (j ->> 'left_out')::int = 2 and jsonb_array_length(j -> 'parties') = 3
      and (select e ->> 'suggestion' from jsonb_array_elements(j -> 'parties') e where e ->> 'name' ilike 'grossiste%') = 'supplier'
      and (select (e ->> 'new')::int from jsonb_array_elements(j -> 'parties') e where e ->> 'name' ilike 'grossiste%') = 3);
    details := array_append(details, j::text);
    begin perform public.gti_apply(a, y1, 'f', rows1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a name without class stops the upload'::text); oks := array_append(oks, got = 'gti_unclassified'); details := array_append(details, got);

    step := 'first upload';
    j := public.gti_apply(a, y1, 'SuiviPai.xlsx', rows1, jsonb_build_array(
      jsonb_build_object('key', (select e ->> 'key' from jsonb_array_elements(public.gti_preview(a, rows1) -> 'parties') e where e ->> 'name' ilike 'grossiste%'), 'kind', 'supplier'),
      jsonb_build_object('key', (select e ->> 'key' from jsonb_array_elements(public.gti_preview(a, rows1) -> 'parties') e where e ->> 'name' ilike 'assurance%'), 'kind', 'customer'),
      jsonb_build_object('key', (select e ->> 'key' from jsonb_array_elements(public.gti_preview(a, rows1) -> 'parties') e where e ->> 'name' ilike 'fr%'), 'kind', 'ignore')));
    names := array_append(names, 'upload: 4 new, 1 ignored, 1 customer created, 1 linked'::text);
    oks := array_append(oks, (j ->> 'new')::int = 4 and (j ->> 'ignored')::int = 1 and (j ->> 'customers_created')::int = 1
      and (j ->> 'suppliers_created')::int = 0 and (j ->> 'linked')::int = 1);
    details := array_append(details, j::text);
    c1 := (select (e ->> 'id')::uuid from jsonb_array_elements(public.list_customers(a)) e where e ->> 'name' = 'Assurance Beta');
    j := public.party_summary(a);
    names := array_append(names, 'without opening balance GTI is history: owed 500, 2 parties to complete'::text);
    oks := array_append(oks, (j ->> 'owed_suppliers')::numeric = 500 and (j ->> 'owed_by_customers')::numeric = 0
      and (j ->> 'missing_opening')::int = 2 and (j ->> 'due_soon')::numeric = 500);
    details := array_append(details, j::text);
    j := public.gti_preview(a, rows1);
    names := array_append(names, 'classes are remembered and nothing is new'::text);
    oks := array_append(oks, not exists (select 1 from jsonb_array_elements(j -> 'parties') e where (e ->> 'kind') is null or ((e ->> 'kind') <> 'ignore' and (e ->> 'new')::int > 0)));
    details := array_append(details, j::text);
    j := public.gti_apply(a, y1, 'SuiviPai.xlsx', rows1);
    names := array_append(names, 'the same upload sent twice is applied once'::text); oks := array_append(oks, (j ->> 'replayed')::boolean); details := array_append(details, j::text);
    j := public.gti_apply(a, y2, 'SuiviPai.xlsx', rows1);
    names := array_append(names, 'the same file again: 0 new, 4 unchanged'::text);
    oks := array_append(oks, (j ->> 'new')::int = 0 and (j ->> 'updated')::int = 0 and (j ->> 'unchanged')::int = 4); details := array_append(details, j::text);
    j := public.party_transactions(a, null, null, null, null, null, 100);
    names := array_append(names, 'journal: 1 Dawaï invoice + 3 GTI lines (the linked one once)'::text);
    oks := array_append(oks, (j ->> 'total_count')::int = 4); details := array_append(details, j::text);

    step := 'opening balances';
    perform public.set_supplier_opening(a, s1, 2000, today);
    j := public.supplier_statement(a, s1);
    -- (064) by the date of the invoice: everything dated before the balance is inside it, Dawaï invoices too.
    names := array_append(names, 'a balance typed today holds everything dated up to it: 2000 + the later 200'::text);
    oks := array_append(oks, (j ->> 'balance')::numeric = 2200 and (j ->> 'has_opening')::boolean); details := array_append(details, j::text);
    -- A balance as of 60 days ago: the lines known today but newer than that date are added.
    perform public.set_supplier_opening(a, s1, 100, today - 60);
    j := public.supplier_statement(a, s1);
    names := array_append(names, 'an older balance: 100 + 1000.5 + 200 + 500'::text);
    oks := array_append(oks, (j ->> 'balance')::numeric = 1800.5); details := array_append(details, j::text);
    perform public.set_supplier_opening(a, s1, 100, today - 20);
    j := public.supplier_statement(a, s1);
    names := array_append(names, 'lines older than the balance are kept, outside the debt'::text);
    oks := array_append(oks, (j ->> 'balance')::numeric = 800
      and exists (select 1 from jsonb_array_elements(j -> 'rows') e where e ->> 'ref' = '2/26' and not (e ->> 'counted')::boolean));
    details := array_append(details, j::text);
    j := public.party_summary(a);
    names := array_append(names, 'due within 7 days: invoice 500 + GTI 200'::text);
    oks := array_append(oks, (j ->> 'due_soon')::numeric = 700 and (j ->> 'owed_suppliers')::numeric = 800); details := array_append(details, j::text);

    step := 'pay supplier';
    perform public.pay_supplier(a, gen_random_uuid(), s1, 250, 'cash');
    j := public.supplier_statement(a, s1);
    names := array_append(names, 'a payment without invoice pays balance and GTI first'::text);
    oks := array_append(oks, (j ->> 'balance')::numeric = 550); details := array_append(details, j::text);
    begin perform public.set_supplier_opening(a, s1, 0, null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'removing the balance below what was paid refused'::text); oks := array_append(oks, got = 'opening_below_paid'); details := array_append(details, got);

    step := 'update';
    rows2 := jsonb_build_array(
      jsonb_build_object('party', 'Grossiste Alpha', 'code', '3/26', 'amount', '220', 'due', (today + 5)::text),
      jsonb_build_object('party', 'Grossiste Alpha', 'code', '7/26', 'amount', '900', 'due', (today + 30)::text),
      jsonb_build_object('party', 'Nouveau Gamma', 'code', '8/26', 'amount', '40', 'due', today::text));
    j := public.gti_apply(a, y3, 'f2.xlsx', rows2, (select jsonb_agg(jsonb_build_object('key', e ->> 'key', 'kind', 'supplier'))
      from jsonb_array_elements(public.gti_preview(a, rows2) -> 'parties') e where (e ->> 'kind') is null));
    q := (public.supplier_statement(a, s1) ->> 'balance')::numeric;
    names := array_append(names, 'second file: 2 new, 1 updated, debt 550 + 20 + 900'::text);
    oks := array_append(oks, (j ->> 'new')::int = 2 and (j ->> 'updated')::int = 1 and (j ->> 'suppliers_created')::int = 1 and q = 1470);
    details := array_append(details, j::text || ' ' || q);

    step := 'undo';
    begin perform public.gti_undo(a, y2); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'only the last upload is undone'::text); oks := array_append(oks, got = 'nothing_to_undo'); details := array_append(details, got);
    j := public.gti_undo(a, y3);
    q := (public.supplier_statement(a, s1) ->> 'balance')::numeric;
    names := array_append(names, 'undo: 2 removed, 1 restored, new supplier gone, debt back to 550'::text);
    oks := array_append(oks, (j ->> 'removed')::int = 2 and (j ->> 'restored')::int = 1 and q = 550
      and not exists (select 1 from jsonb_array_elements(public.list_suppliers(a)) e where e ->> 'name' = 'Nouveau Gamma')
      and not (public.gti_last(a) ->> 'can_undo')::boolean);
    details := array_append(details, j::text || ' ' || q);
    begin perform public.gti_undo(a, y3); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'undone once'::text); oks := array_append(oks, got = 'nothing_to_undo'); details := array_append(details, got);

    step := 'later entries are linked';
    -- A GTI line first, the invoice typed in Dawaï after: counted once.
    perform public.gti_apply(a, y4, 'f3.xlsx', jsonb_build_array(
      jsonb_build_object('party', 'Grossiste Alpha', 'code', '9/26', 'amount', '600', 'due', today::text)));
    perform public.save_purchase_draft(a, jsonb_build_object('id', i2, 'supplier_id', s1, 'ref', 'F-2', 'date', today, 'terms', 'credit',
      'due_date', today + 30, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m2, 'quantity', 4, 'cost_total', 600, 'sale_price', 200))));
    perform public.approve_purchase(a, i2, 1);
    q := (public.supplier_statement(a, s1) ->> 'balance')::numeric;
    names := array_append(names, 'the invoice entered after GTI is not counted twice'::text);
    oks := array_append(oks, q = 1150); details := array_append(details, q::text);
    -- The customer: a balance of yesterday, a GTI line of today, then the credit sale of the same amount.
    perform public.set_customer_opening(a, c1, 0, today - 1);
    perform public.gti_apply(a, gen_random_uuid(), 'f4.xlsx', jsonb_build_array(
      jsonb_build_object('party', 'Assurance Beta', 'code', '10/26', 'amount', '100', 'due', today::text)));
    q := (public.customer_statement(a, c1) ->> 'balance')::numeric;
    names := array_append(names, 'customer: balance 0 yesterday + new line 100'::text); oks := array_append(oks, q = 100); details := array_append(details, q::text);
    perform public.sell_cart(a, gen_random_uuid(), jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0,
      jsonb_build_array(jsonb_build_object('method', 'credit', 'amount', 100, 'customer_id', c1)));
    q := (public.customer_statement(a, c1) ->> 'balance')::numeric;
    names := array_append(names, 'the credit sale that is that line is counted once'::text); oks := array_append(oks, q = 100); details := array_append(details, q::text);
    n := (select quantity from public.inventory where pharmacy_id = a and medicine_id = m2);
    names := array_append(names, 'GTI lines never move the stock (5 + 4 boxes of the invoices)'::text); oks := array_append(oks, n = 9); details := array_append(details, n::text);

    step := 'price memory';
    j := public.supplier_price_memory(a, array[m2, m1], s1);
    names := array_append(names, 'last price from the supplier: 600 / 4'::text);
    oks := array_append(oks, (j -> m2::text -> 'same' ->> 'unit_cost')::numeric = 150 and j -> m2::text -> 'last' ->> 'supplier' = 'Grossiste Alpha'
      and not j ? m1::text);
    details := array_append(details, j::text);
    begin perform public.delete_supplier(a, s1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a supplier with lines is not deleted'::text); oks := array_append(oks, got <> 'no error'); details := array_append(details, got);

    step := 'viewer reads';
    perform set_config('request.jwt.claims', as_v, true);
    names := array_append(names, 'viewer reads the journal and the summary'::text);
    oks := array_append(oks, (public.party_transactions(a, today, today, array['sale'], 'customer') ->> 'total_count')::int = 1
      and (public.party_summary(a) ->> 'owed_by_customers')::numeric = 100 and public.gti_last(a) is not null);
    details := array_append(details, 'ok'::text);

    perform set_config('role', 'postgres', true);
    select count(*) into n from pg_class c where c.relnamespace = 'private'::regnamespace
      and c.relname in ('gti_parties', 'gti_syncs', 'gti_invoices', 'gti_undo') and c.relrowsecurity;
    names := array_append(names, 'row level security on the four tables'::text); oks := array_append(oks, n = 4); details := array_append(details, n::text);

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

select * from pg_temp.test_063();
