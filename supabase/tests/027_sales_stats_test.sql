-- Dawaï — test of 027_sales_stats. Paste into the SQL Editor (after 027) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_027()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner of ph
  w uuid := gen_random_uuid();   -- worker of ph
  x uuid := gen_random_uuid();   -- owner of ph2 (another pharmacy)
  c uuid := gen_random_uuid();   -- citizen (anonymous)
  a uuid := gen_random_uuid();   -- supervisor
  as_o text; as_w text; as_x text; as_c text; as_a text;
  ph uuid; ph2 uuid;
  mreg uuid;    -- registry, official price 120, barcode
  mreg2 uuid;   -- registry, official price 95, not in stock before the import
  mnop uuid;    -- registry, no official price, stocked without a price
  mhand uuid;   -- added by hand (pharmacy medicine), price 80
  mnew uuid;    -- created by an import
  r1 uuid; r2 uuid; r3 uuid; r4 uuid;
  imp uuid;
  tz constant text := 'Africa/Nouakchott';
  today date := (now() at time zone 'Africa/Nouakchott')::date;
  j jsonb;
  n int;
  got text;
  got2 text;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    -- ------------------------------------------------------------------ setup (postgres)
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't027.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 027"}'),
      (w, 't027.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 027"}'),
      (x, 't027.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 027"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}'),
      (a, 't027.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Supervisor 027"}');
    insert into private.admins (user_id) values (a);
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 027', 'ksar', o) returning id into ph;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 027 other', 'arafat', x) returning id into ph2;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (ph, o, 'owner', 'active'), (ph, w, 'worker', 'active'), (ph2, x, 'owner', 'active');
    insert into public.medicines (name, form, barcode, official_price, verified)
      values ('Test027 Doliprol', 'Comprimé 500 mg', '6110270000018', 120, true) returning id into mreg;
    insert into public.medicines (name, form, official_price, verified)
      values ('Test027 Amoxor', 'Gélule 500 mg', 95, true) returning id into mreg2;
    insert into public.medicines (name, form, verified)
      values ('Test027 Sanprix', 'Sirop', true) returning id into mnop;
    insert into public.attendance (pharmacy_id, user_id, method) values (ph, o, 'face');  -- ph opens now
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text;
    as_a := json_build_object('sub', a, 'role', 'authenticated', 'is_anonymous', false)::text;

    -- ------------------------------------------------------------------ structure
    got := '';
    if has_table_privilege('authenticated', 'private.sales', 'select') then got := got || 'auth-reads-sales '; end if;
    if has_table_privilege('anon', 'private.sales', 'select') then got := got || 'anon-reads-sales '; end if;
    if has_function_privilege('anon', 'public.pharmacy_stats(uuid, date, date)', 'execute') then got := got || 'anon-stats '; end if;
    if has_function_privilege('anon', 'public.pharmacy_sales(uuid, date, date)', 'execute') then got := got || 'anon-sales '; end if;
    if has_function_privilege('anon', 'public.set_sale_price(uuid, uuid, numeric)', 'execute') then got := got || 'anon-price '; end if;
    if has_function_privilege('authenticated', 'private.pharmacy_stats(uuid, date, date)', 'execute') then got := got || 'private-stats '; end if;
    names := array_append(names, 'sales table and statistics closed to clients and anon'::text); oks := array_append(oks, got = ''); details := array_append(details, coalesce(nullif(got, ''), 'ok'));

    select count(*) into n from public.reservations r
    where r.status = 'collected' and not exists (select 1 from private.sales s where s.reservation_id = r.id);
    names := array_append(names, 'every collected reservation (real data) has its sale'::text); oks := array_append(oks, n = 0); details := array_append(details, ('missing = ' || n)::text);

    -- ------------------------------------------------------------------ prices (owner)
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    perform public.set_stock(ph, mreg, 10);
    select coalesce(sale_price::text, 'null') into got from public.inventory where pharmacy_id = ph and medicine_id = mreg;
    names := array_append(names, 'set_stock without a price (old call): price null'::text); oks := array_append(oks, got = 'null'); details := array_append(details, got);

    perform public.set_stock(ph, mreg, 10, 150);
    perform public.set_stock(ph, mreg, 12);
    select quantity || ' @ ' || sale_price into got from public.inventory where pharmacy_id = ph and medicine_id = mreg;
    names := array_append(names, 'set_stock with a price, then without: price kept'::text); oks := array_append(oks, got = '12 @ 150.00'); details := array_append(details, coalesce(got, 'null'));

    begin perform public.set_stock(ph, mreg, 12, 0); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.set_sale_price(ph, mreg, 12.345); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    select got || ' / ' || got2 || ' / ' || sale_price into got from public.inventory where pharmacy_id = ph and medicine_id = mreg;
    names := array_append(names, 'price 0 or 3 decimals refused, nothing changed'::text); oks := array_append(oks, got = 'invalid_price / invalid_price / 150.00'); details := array_append(details, coalesce(got, 'null'));

    mhand := (public.add_medicine(ph, 'Test027 Faitmain', null, 'Pommade', null, 5, 80) ->> 'id')::uuid;
    select sale_price::text into got from public.inventory where pharmacy_id = ph and medicine_id = mhand;
    names := array_append(names, 'add_medicine with its price'::text); oks := array_append(oks, got = '80.00'); details := array_append(details, coalesce(got, 'null'));

    got := public.set_sale_price(ph, mreg, 175.5)::text;
    names := array_append(names, 'set_sale_price (owner)'::text); oks := array_append(oks, got = '175.5'); details := array_append(details, coalesce(got, 'null'));

    begin perform public.set_sale_price(ph, mreg2, 10); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'set_sale_price: medicine not in the stock list'::text); oks := array_append(oks, got = 'not_in_stock_list'); details := array_append(details, got);

    perform public.set_stock(ph, mnop, 1);  -- no price
    select string_agg(c2.id::text || '=' || coalesce(c2.official_price::text, 'null'), ',') into got
    from public.pharmacy_catalog(ph) c2 where c2.id in (mreg, mnop);
    names := array_append(names, 'catalog gives the official price (or null)'::text);
    oks := array_append(oks, got like '%' || mreg || '=120%' and got like '%' || mnop || '=null%'); details := array_append(details, coalesce(got, 'null'));

    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.set_sale_price(ph, mreg, 10); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.set_sale_price(ph, mreg, 10); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    names := array_append(names, 'set_sale_price: worker and other pharmacy refused'::text); oks := array_append(oks, got = 'not_owner' and got2 = 'not_owner'); details := array_append(details, got || ' / ' || got2);

    -- ------------------------------------------------------------------ sales
    perform set_config('request.jwt.claims', as_w, true);
    j := public.sell_medicine(ph, p_medicine_id => mreg, p_quantity => 2);
    perform set_config('role', 'postgres', true);
    select s.quantity || ' @ ' || s.unit_price || ' = ' || s.amount || ' ' || s.source || ' ' || (s.sold_by = w) into got
    from private.sales s where s.pharmacy_id = ph order by s.sold_at desc limit 1;
    names := array_append(names, 'sale by name (worker): unit price of the moment recorded'::text);
    oks := array_append(oks, got = '2 @ 175.50 = 351.00 sale true' and (j ->> 'unit_price') = '175.50' and (j ->> 'quantity') = '10');
    details := array_append(details, coalesce(got, 'null') || ' / ' || j::text);

    perform set_config('role', 'authenticated', true);
    perform public.sell_medicine(ph, '6110270000018');
    perform set_config('request.jwt.claims', as_o, true);
    perform public.set_sale_price(ph, mreg, 200);
    perform set_config('role', 'postgres', true);
    select string_agg(s.unit_price::text, ',' order by s.quantity desc) into got from private.sales s where s.pharmacy_id = ph;
    names := array_append(names, 'sale by barcode; a new price does not change old sales'::text); oks := array_append(oks, got = '175.50,175.50'); details := array_append(details, coalesce(got, 'null'));

    perform set_config('role', 'authenticated', true);
    perform public.sell_medicine(ph, p_medicine_id => mnop);
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.sales s where s.pharmacy_id = ph and s.medicine_id = mnop and s.unit_price is null and s.amount is null;
    names := array_append(names, 'sale of a medicine without a price: recorded, no amount'::text); oks := array_append(oks, n = 1); details := array_append(details, ('rows = ' || n)::text);

    perform set_config('role', 'authenticated', true);
    begin perform public.sell_medicine(ph, p_medicine_id => mnop); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.sales where pharmacy_id = ph;
    names := array_append(names, 'refused sale (insufficient_stock) records nothing'::text); oks := array_append(oks, got = 'insufficient_stock' and n = 3); details := array_append(details, got || ' / sales = ' || n);

    -- ------------------------------------------------------------------ reservations (citizen → member)
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_c, true);
    r1 := (public.create_reservation(ph, mreg, 1, 'Aminetou', '22456789') ->> 'id')::uuid;
    perform set_config('request.jwt.claims', as_w, true);
    perform public.accept_reservation(r1);
    perform set_config('request.jwt.claims', as_o, true);
    perform public.collect_reservation(r1, 'cash', null, 'sql test');
    perform set_config('role', 'postgres', true);
    select s.quantity || ' @ ' || s.unit_price || ' ' || s.source || ' ' || (s.sold_by = o) into got from private.sales s where s.reservation_id = r1;
    names := array_append(names, 'collected reservation = a sale at the current price'::text); oks := array_append(oks, got = '1 @ 200.00 reservation true'); details := array_append(details, coalesce(got, 'null'));

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_c, true);
    r2 := (public.create_reservation(ph, mreg, 1, 'Aminetou', '22456789') ->> 'id')::uuid;
    perform public.cancel_reservation(r2);
    r3 := (public.create_reservation(ph, mreg, 1, 'Aminetou', '22456789') ->> 'id')::uuid;
    r4 := (public.create_reservation(ph, mreg, 1, 'Aminetou', '22456789') ->> 'id')::uuid;
    perform set_config('request.jwt.claims', as_w, true);
    perform public.accept_reservation(r3);
    perform public.reject_reservation(r4, 'Rupture de stock');
    perform set_config('role', 'postgres', true);
    update public.reservations set expires_at = now() - interval '1 minute' where id = r3;  -- not collected in time

    -- Older sales (postgres): yesterday 10:00 and 8 days ago (no price, like before 027).
    insert into private.sales (pharmacy_id, medicine_id, quantity, unit_price, sold_by, source, sold_at) values
      (ph, mhand, 3, 80, w, 'sale', ((today - 1)::timestamp + interval '10 hours') at time zone tz),
      (ph, mreg, 4, null, null, 'sale', ((today - 8)::timestamp + interval '9 hours') at time zone tz);
    -- Another pharmacy's sale: never counted here.
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (ph2, mreg, 50, 999);
    insert into private.sales (pharmacy_id, medicine_id, quantity, unit_price, sold_by, source) values (ph2, mreg, 7, 999, x, 'sale');

    -- ------------------------------------------------------------------ statistics: today
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    j := public.pharmacy_stats(ph, today, today);
    got := (j -> 'totals' ->> 'revenue') || ' / ' || (j -> 'totals' ->> 'sales') || ' / ' || (j -> 'totals' ->> 'boxes') || ' / '
        || (j -> 'totals' ->> 'unpriced_sales') || ' / ' || (j -> 'totals' ->> 'unpriced_boxes');
    names := array_append(names, 'today: revenue / sales / boxes / without price'::text); oks := array_append(oks, got = '726.50 / 4 / 5 / 1 / 1'); details := array_append(details, got);

    got := (j -> 'previous' ->> 'from') || ' ' || (j -> 'previous' ->> 'revenue') || ' / ' || (j -> 'previous' ->> 'sales');
    names := array_append(names, 'previous period = yesterday'::text); oks := array_append(oks, got = (today - 1)::text || ' 240.00 / 1'); details := array_append(details, got);

    got := (j -> 'top_by_boxes' -> 0 ->> 'name') || ' ' || (j -> 'top_by_boxes' -> 0 ->> 'boxes') || ' ' || (j -> 'top_by_boxes' -> 0 ->> 'revenue')
        || ' / ' || jsonb_array_length(j -> 'top_by_boxes') || ' / ' || jsonb_array_length(j -> 'top_by_revenue');
    names := array_append(names, 'top medicines (by boxes; by revenue without the unpriced one)'::text); oks := array_append(oks, got = 'Test027 Doliprol 4 726.50 / 2 / 1'); details := array_append(details, got);

    select string_agg((e ->> 'name') || ':' || (e ->> 'sales') || '/' || (e ->> 'boxes') || '/' || (e ->> 'revenue'), ', ' order by e ->> 'name') into got
    from jsonb_array_elements(j -> 'by_member') e;
    names := array_append(names, 'sales per member'::text); oks := array_append(oks, got = 'Owner 027:2/2/200.00, Worker 027:2/3/526.50'); details := array_append(details, coalesce(got, 'null'));

    got := (j -> 'reservations' ->> 'total') || ' total, ' || (j -> 'reservations' ->> 'collected') || ' collected, ' || (j -> 'reservations' ->> 'cancelled')
        || ' cancelled, ' || (j -> 'reservations' ->> 'expired') || ' expired, ' || (j -> 'reservations' ->> 'rejected') || ' rejected';
    names := array_append(names, 'reservations of the period'::text); oks := array_append(oks, got = '4 total, 1 collected, 1 cancelled, 1 expired, 1 rejected'); details := array_append(details, got);

    select sum((e ->> 'sales')::int) into n from jsonb_array_elements(j -> 'by_hour') e;
    got := jsonb_array_length(j -> 'by_hour') || ' hours, ' || n || ' sales, ' || jsonb_array_length(j -> 'by_day') || ' day';
    names := array_append(names, 'by hour (24) and by day (1)'::text); oks := array_append(oks, got = '24 hours, 4 sales, 1 day'); details := array_append(details, got);

    got := (j -> 'stock' ->> 'out') || ' out, ' || (j -> 'stock' ->> 'low') || ' low, ' || (j -> 'stock' ->> 'unpriced') || ' without price, first '
        || (j -> 'stock' -> 'items' -> 0 ->> 'name') || ' ' || (j -> 'stock' -> 'items' -> 0 ->> 'quantity');
    names := array_append(names, 'stock alerts (now) and medicines without a price'::text); oks := array_append(oks, got = '1 out, 1 low, 1 without price, first Test027 Sanprix 0'); details := array_append(details, got);

    -- ------------------------------------------------------------------ statistics: 7 and 10 days, CSV
    j := public.pharmacy_stats(ph, today - 6, today);
    select string_agg((e ->> 'day') || '=' || (e ->> 'revenue'), ',' order by e ->> 'day') into got
    from jsonb_array_elements(j -> 'by_day') e where (e ->> 'sales')::int > 0;
    got := jsonb_array_length(j -> 'by_day') || ' days: ' || coalesce(got, '');
    names := array_append(names, '7 days: one entry per day, zeros included'::text);
    oks := array_append(oks, got = '7 days: ' || (today - 1)::text || '=240.00,' || today::text || '=726.50'); details := array_append(details, got);

    j := public.pharmacy_stats(ph, today - 9, today);
    got := (j -> 'totals' ->> 'revenue') || ' / ' || (j -> 'totals' ->> 'sales') || ' / ' || (j -> 'totals' ->> 'boxes') || ' / ' || (j -> 'totals' ->> 'unpriced_sales');
    names := array_append(names, '10 days: old sale without price counted, not in the revenue'::text); oks := array_append(oks, got = '966.50 / 6 / 12 / 2'); details := array_append(details, got);

    select count(*), string_agg(coalesce(s.amount::text, '-'), ',' order by s.sold_at, s.sale_id) into n, got from public.pharmacy_sales(ph, today - 9, today) s;
    names := array_append(names, 'sales list for the CSV (10 days, oldest first)'::text); oks := array_append(oks, n = 6 and got like '-,240.00,%'); details := array_append(details, n || ': ' || coalesce(got, ''));

    begin perform public.pharmacy_stats(ph, today, today - 1); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.pharmacy_stats(ph, today - 366, today); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    j := public.pharmacy_stats(ph, today - 365, today);
    names := array_append(names, 'period: reversed or 367 days refused, 366 days accepted'::text);
    oks := array_append(oks, got = 'invalid_period' and got2 = 'invalid_period' and jsonb_array_length(j -> 'by_day') = 366); details := array_append(details, got || ' / ' || got2 || ' / ' || jsonb_array_length(j -> 'by_day'));

    -- ------------------------------------------------------------------ statistics: who may read them
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.pharmacy_stats(ph, today, today); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.pharmacy_sales(ph, today, today); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    names := array_append(names, 'worker: no statistics (owner only)'::text); oks := array_append(oks, got = 'not_owner' and got2 = 'not_owner'); details := array_append(details, got || ' / ' || got2);
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.pharmacy_stats(ph, today, today); got := 'no error'; exception when others then got := sqlerrm; end;
    j := public.pharmacy_stats(ph2, today, today);
    names := array_append(names, 'other owner: refused here, sees only their own'::text);
    oks := array_append(oks, got = 'not_owner' and (j -> 'totals' ->> 'sales') = '1'); details := array_append(details, got || ' / own sales ' || (j -> 'totals' ->> 'sales'));
    perform set_config('request.jwt.claims', as_c, true);
    begin perform public.pharmacy_stats(ph, today, today); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform count(*) from private.sales; got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    names := array_append(names, 'anonymous: refused, cannot read the sales table'::text); oks := array_append(oks, got = 'anonymous_not_allowed' and got2 like 'permission denied%'); details := array_append(details, got || ' / ' || got2);

    -- ------------------------------------------------------------------ import: file price, else kept, else official
    perform set_config('request.jwt.claims', as_o, true);
    imp := public.start_stock_import(ph, 'add', 'prix.xlsx', 1);
    perform public.import_stock_batch(imp, 1, jsonb_build_array(
      jsonb_build_object('medicine_id', mreg, 'quantity', 1, 'price', 210.25),
      jsonb_build_object('medicine_id', mreg2, 'quantity', 6),
      jsonb_build_object('medicine_id', mhand, 'quantity', 1, 'price', null),
      jsonb_build_object('name', 'Test027 Nouveau', 'form', 'Gel', 'quantity', 2)));
    select string_agg(m.name || '=' || coalesce(i.sale_price::text, 'null'), ', ' order by m.name) into got
    from public.inventory i join public.medicines m on m.id = i.medicine_id
    where i.pharmacy_id = ph and m.id in (mreg, mreg2, mhand) or (i.pharmacy_id = ph and m.name = 'Test027 Nouveau');
    names := array_append(names, 'import: file price / kept / none (the registry price is never a sale price since 046)'::text);
    oks := array_append(oks, got = 'Test027 Amoxor=null, Test027 Doliprol=210.25, Test027 Faitmain=80.00, Test027 Nouveau=null'); details := array_append(details, coalesce(got, 'null'));

    -- The medicine created by this import is sold, then the import is undone: the undo works and
    -- the medicine stays (it has a sale).
    select id into mnew from public.medicines where name = 'Test027 Nouveau';
    perform public.sell_medicine(ph, p_medicine_id => mnew);
    begin j := public.undo_stock_import(imp); got := 'no error'; exception when others then got := sqlerrm; end;
    select count(*) into n from public.medicines where id = mnew;
    names := array_append(names, 'undo of the import after a sale of its new medicine: works, medicine kept'::text);
    oks := array_append(oks, got = 'no error' and n = 1); details := array_append(details, got || ' / medicine rows ' || n);

    imp := public.start_stock_import(ph, 'add', 'prix2.xlsx', 1);
    begin
      perform public.import_stock_batch(imp, 1, ('[{"medicine_id":"' || mreg || '","quantity":1,"price":"12,5"}]')::jsonb);
      got := 'no error';
    exception when others then got := sqlerrm; get stacked diagnostics got2 = pg_exception_detail;
    end;
    names := array_append(names, 'import: a bad price is refused with its row'::text); oks := array_append(oks, got = 'invalid_price' and got2 = 'row 1'); details := array_append(details, got || ' / ' || coalesce(got2, ''));

    -- ------------------------------------------------------------------ merge (026) moves the sales; a sold medicine is never deleted
    perform public.set_stock(ph, mreg2, 2, 99);  -- the undo above took it out of the stock list
    perform set_config('request.jwt.claims', as_a, true);
    j := public.merge_medicine(mhand, mreg2);
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.sales where medicine_id = mreg2;
    select sale_price::text into got from public.inventory where pharmacy_id = ph and medicine_id = mreg2;
    names := array_append(names, 'merge: sales follow the medicine, registry row price kept'::text);
    oks := array_append(oks, (j ->> 'sales') = '1' and n = 1 and got = '99.00'); details := array_append(details, j::text || ' / sales ' || n || ' / price ' || coalesce(got, 'null'));

    perform set_config('role', 'postgres', true);
    begin delete from public.medicines where id = mnop; got := 'no error'; exception when others then got := sqlstate; end;
    names := array_append(names, 'a medicine with sales cannot be deleted'::text); oks := array_append(oks, got = '23503'); details := array_append(details, got);

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
      oks := array_append(oks, false);
      details := array_append(details, format('SQLSTATE %s: %s (after: %s)', sqlstate, sqlerrm,
        coalesce(names[array_length(names, 1) - 1], 'setup')));
    end if;
  end;

  return query
    select t.t_name, case when t.t_ok then 'نجح' else 'فشل' end, t.t_detail
    from unnest(names, oks, details) with ordinality as t(t_name, t_ok, t_detail, t_i)
    order by t.t_i;
end;
$fn$;

select * from pg_temp.test_027();
