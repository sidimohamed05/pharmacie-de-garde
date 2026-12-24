-- Dawaï — test of 036_purchase_cost_profit. Paste into the SQL Editor (after 036) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_036()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner of ph
  w uuid := gen_random_uuid();   -- active worker of ph
  x uuid := gen_random_uuid();   -- owner of another pharmacy
  a uuid := gen_random_uuid();   -- supervisor
  as_o text; as_w text; as_x text; as_a text;
  ph uuid; ph2 uuid;
  m1 uuid; m2 uuid; m3 uuid; m6 uuid; m7 uuid;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
  j jsonb; j2 jsonb;
  imp uuid;
  n int; n2 int;
  got text; got2 text;
  v numeric; v2 numeric;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't036.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 036"}'),
      (w, 't036.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 036"}'),
      (x, 't036.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 036"}'),
      (a, 't036.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Admin 036"}');
    insert into private.admins (user_id) values (a);
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 036', 'ksar', o) returning id into ph;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 036 other', 'arafat', x) returning id into ph2;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (ph, o, 'owner', 'active'), (ph, w, 'worker', 'active'), (ph2, x, 'owner', 'active');
    insert into public.pharmacy_status (pharmacy_id, is_open) values (ph, true)
      on conflict (pharmacy_id) do update set is_open = true;
    insert into public.medicines (name, form, verified) values ('Test036 Alpha', 'Comprimé', true) returning id into m1;
    insert into public.medicines (name, form, verified) values ('Test036 Beta', 'Sirop', true) returning id into m2;
    insert into public.medicines (name, form, verified) values ('Test036 Delta', 'Poudre', true) returning id into m3;
    insert into public.medicines (name, form, official_price, verified) values ('Test036 Gamma', 'Gélule', 70, true) returning id into m6;
    insert into public.medicines (name, form, verified, proposed_by) values ('Test036 Gamma copy', 'Gélule', false, ph) returning id into m7;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_a := json_build_object('sub', a, 'role', 'authenticated', 'is_anonymous', false)::text;

    -- ------------------------------------------------------------------ closed to clients
    got := has_table_privilege('authenticated', 'private.stock_batches', 'select')::text || ' '
        || has_table_privilege('anon', 'private.sales', 'select')::text || ' '
        || has_function_privilege('authenticated', 'private.can_see_profit(uuid)', 'execute')::text || ' '
        || has_function_privilege('anon', 'public.add_stock_batch(uuid, uuid, integer, date, text, numeric, numeric)', 'execute')::text || ' '
        || has_function_privilege('anon', 'public.get_medicine_availability(uuid)', 'execute')::text;
    names := array_append(names, 'tables / helper closed; add_stock_batch not for anon; citizen function open'::text);
    oks := array_append(oks, got = 'false false false false true'); details := array_append(details, got);

    -- ------------------------------------------------------------------ receiving batches with a purchase price
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    perform public.add_stock_batch(ph, m1, 10, today + 60, 'A', 30, 10);          -- owner: 10 boxes at 10, sale price 30
    perform set_config('request.jwt.claims', as_w, true);
    perform public.add_stock_batch(ph, m1, 10, today + 90, 'B', null, 12);        -- worker: 10 boxes at 12
    begin perform public.add_stock_batch(ph, m1, 1, today + 90, 'B', 30, 12); got := 'no error'; exception when others then got := sqlerrm; end;   -- worker may pass the sale price (043); 30 = unchanged, so later rows keep their numbers
    begin perform public.add_stock_batch(ph, m1, 1, today + 90, 'B', null, 0); got := got || ' / no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.add_stock_batch(ph, m1, 1, today + 90, 'B', null, 1.234); got := got || ' / no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.add_stock_batch(ph, m1, 1, today + 90, 'B', null, 5); got := got || ' / no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('role', 'postgres', true);
    select string_agg(b.batch_no || ':' || b.quantity || ':' || coalesce(b.unit_cost::text, '-'), ' ' order by b.expires_on) into got2
    from private.stock_batches b where b.pharmacy_id = ph and b.medicine_id = m1;
    names := array_append(names, 'worker receives a batch with a purchase price and a sale price (043); bad cost refused; outsider refused'::text);
    oks := array_append(oks, got = 'no error / invalid_cost / invalid_cost / not_member' and got2 = 'A:10:10.00 B:11:12.00');
    details := array_append(details, (got || ' | ' || got2)::text);

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    perform public.add_stock_batch(ph, m1, 10, today + 60, 'A', null, 20);        -- same batch again: weighted cost (10x10 + 10x20) / 20 = 15
    perform set_config('role', 'postgres', true);
    select b.unit_cost into v from private.stock_batches b where b.pharmacy_id = ph and b.medicine_id = m1 and b.batch_no = 'A';
    names := array_append(names, 'same batch added again: weighted average cost'::text);
    oks := array_append(oks, v = 15); details := array_append(details, coalesce(v::text, 'null'));

    -- ------------------------------------------------------------------ sales keep the purchase price (FEFO)
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_medicine(ph, null, 4, m1);       -- 4 boxes of A at 15
    perform public.sell_medicine(ph, null, 18, m1);      -- 16 left in A at 15 + 2 of B at 12 = 264 / 18
    perform set_config('role', 'postgres', true);
    select string_agg(s.quantity || '@' || coalesce(s.unit_cost::text, '-'), ' ' order by s.sold_at, s.quantity) into got
    from private.sales s where s.pharmacy_id = ph and s.medicine_id = m1;
    names := array_append(names, 'sale saves the cost of the batch sold; a sale across two batches saves the weighted cost'::text);
    oks := array_append(oks, got = '4@15.0000 18@14.6667'); details := array_append(details, got);

    -- a medicine without date (no batch): sold, but no purchase price
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    perform public.add_medicine(ph, 'Test036 Epsilon', null, 'Sirop', null, 5, 20);
    begin perform public.add_medicine(ph, 'Test036 Zeta', null, 'Sirop', null, 5, 20, null, null, -1); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    select medicine_id into m2 from public.inventory i join public.medicines m on m.id = i.medicine_id where i.pharmacy_id = ph and m.name = 'Test036 Epsilon';
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_medicine(ph, null, 2, m2);
    perform set_config('role', 'postgres', true);
    select s.unit_cost into v from private.sales s where s.pharmacy_id = ph and s.medicine_id = m2;
    names := array_append(names, 'undated stock sold: no purchase price kept; add_medicine refuses a bad cost'::text);
    oks := array_append(oks, v is null and got = 'invalid_cost'); details := array_append(details, (coalesce(v::text, 'null') || ' | ' || got)::text);

    -- ------------------------------------------------------------------ summaries = the sales
    select coalesce(sum(d.cost), 0), coalesce(sum(d.costed_revenue), 0), coalesce(sum(d.costed_count), 0)
    into v, v2, n from private.sales_daily d where d.pharmacy_id = ph;
    select coalesce(sum(round(s.quantity * s.unit_cost, 2)) filter (where s.unit_price is not null and s.unit_cost is not null), 0)
           || ' ' || coalesce(sum(s.amount) filter (where s.unit_price is not null and s.unit_cost is not null), 0)
           || ' ' || count(*) filter (where s.unit_price is not null and s.unit_cost is not null)
    into got from private.sales s where s.pharmacy_id = ph;
    names := array_append(names, 'daily summary (cost, costed revenue, costed sales) = the sales'::text);
    oks := array_append(oks, got = v || ' ' || v2 || ' ' || n and v = 324 and v2 = 660 and n = 2); details := array_append(details, (got || ' | ' || v || ' ' || v2 || ' ' || n)::text);

    -- a rebuild gives the same summary
    perform private.rebuild_sales_summary();
    select coalesce(sum(d.cost), 0), coalesce(sum(d.costed_revenue), 0), coalesce(sum(d.costed_count), 0) into v, v2, n
    from private.sales_daily d where d.pharmacy_id = ph;
    names := array_append(names, 'rebuild_sales_summary: same cost columns'::text);
    oks := array_append(oks, v = 324 and v2 = 660 and n = 2); details := array_append(details, (v || ' ' || v2 || ' ' || n)::text);

    -- ------------------------------------------------------------------ profit: owner only
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    j := public.pharmacy_stats(ph, today - 1, today);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.pharmacy_stats(ph, today - 1, today); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.pharmacy_sales(ph, today - 1, today); got := got || ' / no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.pharmacy_stats(ph, today - 1, today); got := got || ' / no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'stats and CSV: a worker and another pharmacy are refused'::text);
    oks := array_append(oks, got = 'not_owner / not_owner / not_owner'); details := array_append(details, got);

    names := array_append(names, 'profit block: profit 336, margin 50.9 %, 2 sales counted, 1 left out (no purchase price)'::text);
    oks := array_append(oks, (j -> 'profit' ->> 'profit')::numeric = 336 and (j -> 'profit' ->> 'revenue')::numeric = 660
                             and (j -> 'profit' ->> 'cost')::numeric = 324 and (j -> 'profit' ->> 'margin_pct')::numeric = 50.9
                             and (j -> 'profit' ->> 'costed_sales')::int = 2 and (j -> 'profit' ->> 'uncosted_sales')::int = 1);
    details := array_append(details, (j -> 'profit')::text);
    names := array_append(names, 'most profitable: Alpha first; totals still count every priced sale (700)'::text);
    oks := array_append(oks, j -> 'top_by_profit' -> 0 ->> 'name' = 'Test036 Alpha' and (j -> 'top_by_profit' -> 0 ->> 'profit')::numeric = 336
                             and (j -> 'totals' ->> 'revenue')::numeric = 700 and not (j -> 'top_by_boxes' -> 0 ? 'profit'));
    details := array_append(details, (j -> 'top_by_profit')::text);

    -- the single place that decides: owner yes, worker no
    perform set_config('role', 'postgres', true);
    perform set_config('request.jwt.claims', as_o, true); got := private.can_see_profit(ph)::text;
    perform set_config('request.jwt.claims', as_w, true); got := got || ' ' || private.can_see_profit(ph)::text;
    names := array_append(names, 'can_see_profit: owner yes, worker no'::text); oks := array_append(oks, got = 'true false'); details := array_append(details, got);

    -- CSV: cost and profit for the owner
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    select string_agg(coalesce(s.cost::text, '-') || '/' || coalesce(s.profit::text, '-'), ' ' order by s.sold_at, s.quantity) into got
    from public.pharmacy_sales(ph, today - 1, today) s;
    names := array_append(names, 'CSV export: cost and profit per sale, empty when no purchase price'::text);
    oks := array_append(oks, got = '-/- 60.00/60.00 264.00/276.00'); details := array_append(details, got);

    -- ------------------------------------------------------------------ citizens: sale price of the medicine searched
    perform set_config('role', 'anon', true); perform set_config('request.jwt.claims', '{}', true);
    select to_jsonb(t) into j from public.get_medicine_availability(m1) t where t.pharmacy_id = ph;
    j2 := public.get_pharmacy_medicine_level(ph, m2);
    names := array_append(names, 'citizen: the pharmacy sale price on the medicine page and the pharmacy page'::text);
    oks := array_append(oks, (j ->> 'sale_price')::numeric = 30 and (j2 ->> 'sale_price')::numeric = 20 and j2 ->> 'level' = 'low');
    details := array_append(details, (coalesce(j ->> 'sale_price', 'null') || ' / ' || j2::text)::text);

    j2 := public.get_pharmacy_medicine_level(ph, m3);
    names := array_append(names, 'citizen: no price for a medicine the pharmacy does not have'::text);
    oks := array_append(oks, j2 ->> 'level' = 'out' and (j2 -> 'sale_price') = 'null'::jsonb); details := array_append(details, j2::text);

    names := array_append(names, 'citizen never gets a purchase price, a profit or a quantity'::text);
    oks := array_append(oks, j::text !~* 'cost|profit|quantity|margin' and j2::text !~* 'cost|profit|quantity|margin');
    details := array_append(details, (j::text)::text);

    begin perform count(*) from private.sales; got := 'no error'; exception when others then got := sqlstate; end;
    names := array_append(names, 'citizen cannot read the sales or the batches'::text); oks := array_append(oks, got = '42501'); details := array_append(details, got);

    -- ------------------------------------------------------------------ batches: the purchase price for the owner only
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    select string_agg(coalesce(t.unit_cost::text, '-'), ',' order by t.expires_on) into got from public.medicine_batches(ph, m1) t;
    perform set_config('request.jwt.claims', as_w, true);
    select string_agg(coalesce(t.unit_cost::text, '-'), ',' order by t.expires_on) into got2 from public.medicine_batches(ph, m1) t;
    names := array_append(names, 'medicine_batches: purchase price shown to the owner, hidden from a worker'::text);
    oks := array_append(oks, got = '12.00' and got2 = '-'); details := array_append(details, (got || ' / ' || got2)::text);
    perform set_config('role', 'postgres', true);

    -- ------------------------------------------------------------------ import: a cost per row
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    imp := public.start_stock_import(ph, 'add', 'cost.xlsx', 1);
    perform public.import_stock_batch(imp, 1, jsonb_build_array(
      jsonb_build_object('medicine_id', m3, 'quantity', 10, 'price', 25, 'cost', '8.5', 'barcode', null,
        'batches', jsonb_build_array(jsonb_build_object('quantity', 5, 'expires_on', (today + 50)::text), jsonb_build_object('quantity', 3, 'expires_on', (today + 200)::text, 'batch_no', 'L1')))));
    perform set_config('role', 'postgres', true);
    select string_agg(b.quantity || '@' || coalesce(b.unit_cost::text, '-'), ' ' order by b.expires_on) into got
    from private.stock_batches b where b.pharmacy_id = ph and b.medicine_id = m3;
    names := array_append(names, 'import: the row cost goes to each dated batch of the row'::text); oks := array_append(oks, got = '5@8.50 3@8.50'); details := array_append(details, got);

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    imp := public.start_stock_import(ph, 'add', 'bad.xlsx', 1);
    begin perform public.import_stock_batch(imp, 1, jsonb_build_array(jsonb_build_object('medicine_id', m3, 'quantity', 4, 'cost', '0', 'barcode', null))); got := 'no error';
    exception when others then got := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'import: a bad cost refuses the batch (invalid_cost)'::text); oks := array_append(oks, got = 'invalid_cost'); details := array_append(details, got);

    -- ------------------------------------------------------------------ merge keeps the cost (weighted)
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (ph, m7, 4, 70), (ph, m6, 2, 70);
    insert into private.stock_batches (pharmacy_id, medicine_id, quantity, expires_on, batch_no, unit_cost) values
      (ph, m7, 4, today + 100, 'M1', 6), (ph, m6, 2, today + 100, 'M1', 12);
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_a, true);
    perform public.merge_medicine(m7, m6);
    perform set_config('role', 'postgres', true);
    select b.quantity || '@' || coalesce(b.unit_cost::text, '-') into got from private.stock_batches b where b.pharmacy_id = ph and b.medicine_id = m6 and b.batch_no = 'M1';
    names := array_append(names, 'merge: batches add up, cost = weighted average (4x6 + 2x12) / 6'::text); oks := array_append(oks, got = '6@8.00'); details := array_append(details, got);

    -- a batch topped up without a price loses its (now unknown) cost
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_w, true);
    perform public.add_stock_batch(ph, m1, 1, today + 90, 'B', null, null);
    perform set_config('role', 'postgres', true);
    select b.unit_cost into v from private.stock_batches b where b.pharmacy_id = ph and b.medicine_id = m1 and b.batch_no = 'B';
    names := array_append(names, 'a batch topped up with no price: its cost becomes unknown'::text); oks := array_append(oks, v is null); details := array_append(details, coalesce(v::text, 'null'));

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
      oks := array_append(oks, false);
      details := array_append(details, format('SQLSTATE %s: %s (after: %s)', sqlstate, sqlerrm,
        coalesce(names[array_length(names, 1)], 'setup')));
    end if;
  end;

  return query
    select t.t_name, case when t.t_ok then 'نجح' else 'فشل' end, t.t_detail
    from unnest(names, oks, details) with ordinality as t(t_name, t_ok, t_detail, t_i)
    order by t.t_i;
end;
$fn$;

select * from pg_temp.test_036();
