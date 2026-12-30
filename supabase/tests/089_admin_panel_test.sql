-- Dawaï — test of 089_admin_panel. Paste into the SQL Editor (after 089) and run.
-- Everything it creates is rolled back (it only ever deletes its own two test pharmacies and accounts, and even that
-- is undone); only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_089()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  adm uuid := gen_random_uuid(); o uuid := gen_random_uuid(); w uuid := gen_random_uuid();
  o2 uuid := gen_random_uuid(); v uuid := gen_random_uuid();
  as_adm text; as_o text; as_w text;
  a uuid; b uuid; m1 uuid; s1 uuid; c1 uuid; i1 uuid := gen_random_uuid(); l_sale uuid;
  r1 uuid; j jsonb; got text; before text; after text; n integer; left_rows text := ''; t record; u text;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
  one jsonb;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (adm, 't089.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Admin 089"}'),
      (o, 't089.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"O 089"}'),
      (w, 't089.w@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W 089"}'),
      (o2, 't089.o2@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"O2 089"}'),
      (v, 't089.v@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"V 089","account_kind":"viewer"}');
    insert into private.admins (user_id) values (adm);
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('صيدلية الاختبار 089', 'ksar', o, 18.1, -15.97) returning id into a;
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 089 B', 'ksar', o2, 18.1, -15.97) returning id into b;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status)
    values (a, o, 'owner', 'active'), (a, w, 'worker', 'active'), (b, o2, 'owner', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'admin');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id in (a, b);
    as_adm := json_build_object('sub', adm, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    insert into public.medicines (name, form, verified) values ('TEST089 UN', null, true) returning id into m1;
    insert into public.inventory (pharmacy_id, medicine_id, quantity) values (b, m1, 7);

    step := 'real activity in pharmacy A: purchase on credit, cash and credit sales, return, closed till';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    s1 := public.save_supplier(a, null, 'ZZZ FOURNISSEUR 089');
    perform public.save_purchase_draft(a, jsonb_build_object('id', i1, 'supplier_id', s1, 'ref', 'P-089', 'date', today, 'terms', 'credit',
      'due_date', today + 30, 'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', gen_random_uuid(), 'medicine_id', m1, 'quantity', 50, 'cost_total', 2500, 'sale_price', 100))));
    perform public.approve_purchase(a, i1, 1, 'cash');
    perform public.set_return_settings(a, true, 72);
    one := jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 2));
    perform set_config('request.jwt.claims', as_w, true);
    l_sale := gen_random_uuid();
    perform public.sell_cart(a, l_sale, one, 0, '[{"method":"cash","amount":200}]');
    perform public.sell_cart(a, gen_random_uuid(), one, 0, '[{"method":"cash","amount":200}]');
    perform public.return_sale(a, gen_random_uuid(), l_sale);
    perform public.clock_in_here(a);
    -- A debt, paid back in part, and a return of goods to the supplier: records that point at each other.
    perform set_config('role', 'postgres', true);
    insert into private.customers (pharmacy_id, name, name_key) values (a, 'Client 089', 'client 089') returning id into c1;
    insert into private.sale_returns (id, pharmacy_id, sale_key, kind, total)
    values (gen_random_uuid(), a, gen_random_uuid(), 'return', 100)
    returning id into r1;
    insert into private.sale_return_refunds (return_id, method, amount, customer_id) values (r1, 'credit', 100, c1);
    insert into private.customer_payments (group_key, pharmacy_id, customer_id, method, amount, day) values (gen_random_uuid(), a, c1, 'cash', 10, today);
    insert into public.reservations (code, pharmacy_id, medicine_id, quantity, user_id, customer_name, customer_phone, status, expires_at)
    values ('DW-T89A', a, m1, 1, v, 'Client', '+22222000089', 'pending', now() + interval '40 minutes');
    insert into storage.objects (bucket_id, name) values ('payment-receipts', a::text || '/' || gen_random_uuid()::text || '/r.jpg');

    step := 'only the supervisor';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    foreach u in array array[
      format('select public.admin_account_memberships(array[%L]::uuid[])', o),
      format('select public.admin_pharmacy_counts(array[%L]::uuid[])', a),
      format('select public.admin_pharmacy_overview(%L)', a),
      format('select public.admin_export_pharmacy(%L)', a),
      format('select public.admin_delete_pharmacy(%L, %L)', a, 'صيدلية الاختبار 089'),
      format('select public.admin_delete_account(%L, %L)', w, 't089.w@dawai.test'),
      format('select public.admin_suspend(%L, %L)', a, 'x'),
      'select public.admin_journal()']
    loop
      begin execute u; got := 'no error'; exception when others then got := sqlerrm; end;
      names := array_append(names, 'the owner is refused: ' || split_part(split_part(u, 'public.', 2), '(', 1));
      oks := array_append(oks, got = 'not_admin'); details := array_append(details, got);
    end loop;
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '', true);
    begin perform public.admin_delete_pharmacy(a, 'صيدلية الاختبار 089'); got := 'no error'; exception when others then got := sqlstate; end;
    names := array_append(names, 'anonymous visitor: no right to call the deletion'::text); oks := array_append(oks, got = '42501'); details := array_append(details, got);

    step := 'views';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_adm, true);
    j := public.admin_account_memberships(array[o, w, v]);
    got := format('%s / %s / %s', j -> o::text -> 0 ->> 'role', j -> w::text -> 0 ->> 'role', j -> v::text -> 0 ->> 'role');
    names := array_append(names, 'accounts: roles and pharmacies'::text); oks := array_append(oks, got = 'owner / worker / viewer'); details := array_append(details, got);
    j := public.admin_pharmacy_counts(array[a, b]);
    got := format('A %s sales %s items, B %s items', j -> a::text ->> 'sales', j -> a::text ->> 'items', j -> b::text ->> 'items');
    names := array_append(names, 'pharmacies: sales and items counted'::text); oks := array_append(oks, got = 'A 2 sales 1 items, B 1 items'); details := array_append(details, got);
    j := public.admin_pharmacy_overview(a);
    got := format('%s members, %s recent sales, %s stock lines', jsonb_array_length(j -> 'members'),
                  jsonb_array_length(j -> 'recent_sales'), jsonb_array_length(j -> 'stock'));
    names := array_append(names, 'overview of one pharmacy'::text); oks := array_append(oks, got = '2 members, 2 recent sales, 1 stock lines'); details := array_append(details, got);

    step := 'export';
    j := public.admin_export_pharmacy(a);
    got := format('%s sales, %s stock, %s accounts, %s customers, %s purchase lines, %s payments',
      jsonb_array_length(j -> 'tables' -> 'sales'), jsonb_array_length(j -> 'tables' -> 'inventory'), jsonb_array_length(j -> 'accounts'),
      jsonb_array_length(j -> 'tables' -> 'customers'), jsonb_array_length(j -> 'tables' -> 'purchase_lines'),
      jsonb_array_length(j -> 'tables' -> 'sale_payments'));
    names := array_append(names, 'export: sales, stock, members, debts'::text);
    oks := array_append(oks, jsonb_array_length(j -> 'tables' -> 'sales') = 2 and jsonb_array_length(j -> 'accounts') = 2
      and jsonb_array_length(j -> 'tables' -> 'customers') = 1 and jsonb_array_length(j -> 'tables' -> 'purchase_lines') = 1
      and jsonb_array_length(j -> 'tables' -> 'sale_payments') >= 2);
    details := array_append(details, got);
    names := array_append(names, 'export: no join code, no device secret'::text);
    oks := array_append(oks, j::text !~ '"(join_code|token_hash|code_hash|token)"'); details := array_append(details, ''::text);

    step := 'deactivate and reactivate';
    perform public.admin_suspend(a, 'test 089');
    perform set_config('role', 'postgres', true);
    got := format('%s %s', private.pharmacy_state(a), a in (select private.offline_pharmacies()));
    names := array_append(names, 'deactivated: hidden from citizens'::text); oks := array_append(oks, got = 'suspended t'); details := array_append(details, got);
    perform set_config('role', 'authenticated', true);
    perform public.admin_unsuspend(a);
    perform set_config('role', 'postgres', true);
    got := format('%s %s', private.pharmacy_state(a), a in (select private.offline_pharmacies()));
    names := array_append(names, 'reactivated: shown again'::text); oks := array_append(oks, got = 'active f'); details := array_append(details, got);

    step := 'refused deletions';
    select format('%s %s %s', (select count(*) from public.inventory i where i.pharmacy_id = b),
                  (select count(*) from public.pharmacy_members m where m.pharmacy_id = b),
                  (select count(*) from private.subscriptions s where s.pharmacy_id = b)) into before;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_adm, true);
    foreach u in array array[null, '', 'صيدلية الاختبار', 'Test 089 B'] loop
      begin perform public.admin_delete_pharmacy(a, u); got := 'no error'; exception when others then got := sqlerrm; end;
      names := array_append(names, format('wrong name « %s » is refused', coalesce(u, 'null')));
      oks := array_append(oks, got = 'confirmation_mismatch'); details := array_append(details, got);
    end loop;
    begin perform public.admin_delete_account(o, 't089.o@dawai.test'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'an owner of a pharmacy cannot be deleted'::text); oks := array_append(oks, got = 'owner_has_pharmacy'); details := array_append(details, got);
    begin perform public.admin_delete_account(adm, 't089.admin@dawai.test'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the supervisor cannot delete himself'::text); oks := array_append(oks, got = 'admin_account_protected'); details := array_append(details, got);
    begin perform public.admin_delete_account(w, 't089.o@dawai.test'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'wrong e-mail is refused'::text); oks := array_append(oks, got = 'confirmation_mismatch'); details := array_append(details, got);

    step := 'delete the worker';
    perform public.admin_delete_account(w, 'T089.W@dawai.test');
    perform set_config('role', 'postgres', true);
    got := format('%s %s %s %s', (select count(*) from auth.users x where x.id = w), (select count(*) from public.profiles x where x.id = w),
                  (select count(*) from public.pharmacy_members x where x.user_id = w), (select count(*) from private.sales s where s.pharmacy_id = a));
    names := array_append(names, 'worker deleted, the pharmacy keeps its sales'::text); oks := array_append(oks, got = '0 0 0 2'); details := array_append(details, got);

    step := 'delete the pharmacy';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_adm, true);
    j := public.admin_delete_pharmacy(a, 'صيدلية الاختبار 089');
    names := array_append(names, 'the photos to remove are returned'::text); oks := array_append(oks, jsonb_array_length(j -> 'files') = 1); details := array_append(details, j::text);
    select count(*) into n from storage.objects x where x.name like a::text || '/%';
    names := array_append(names, 'the supervisor can list those photos'::text); oks := array_append(oks, n = 1); details := array_append(details, n::text);
    perform set_config('request.jwt.claims', as_o, true);
    select count(*) into n from storage.objects x where x.name like a::text || '/%';
    names := array_append(names, 'the former owner cannot see them'::text); oks := array_append(oks, n = 0); details := array_append(details, n::text);
    perform set_config('role', 'postgres', true);

    for t in
      select nsp.nspname, c.relname from pg_catalog.pg_class c
      join pg_catalog.pg_namespace nsp on nsp.oid = c.relnamespace
      join pg_catalog.pg_attribute att on att.attrelid = c.oid and att.attname = 'pharmacy_id' and not att.attisdropped
      where nsp.nspname in ('public', 'private') and c.relkind in ('r', 'p') and not c.relispartition
        and c.relname not in ('admin_log', 'viewer_link_log', 'activation_codes')
    loop
      execute format('select count(*) from %I.%I x where x.pharmacy_id = $1', t.nspname, t.relname) into n using a;
      if n > 0 then left_rows := left_rows || format('%s=%s ', t.relname, n); end if;
    end loop;
    names := array_append(names, 'no row of the pharmacy is left in any table'::text); oks := array_append(oks, left_rows = ''); details := array_append(details, left_rows);
    select count(*) into n from public.pharmacies x where x.id = a;
    names := array_append(names, 'the pharmacy itself is gone'::text); oks := array_append(oks, n = 0); details := array_append(details, n::text);
    select count(*) into n from public.profiles x where x.id in (o, v);
    names := array_append(names, 'owner and viewer accounts stay'::text); oks := array_append(oks, n = 2); details := array_append(details, n::text);
    select format('%s %s %s', (select count(*) from public.inventory i where i.pharmacy_id = b),
                  (select count(*) from public.pharmacy_members m where m.pharmacy_id = b),
                  (select count(*) from private.subscriptions s where s.pharmacy_id = b)) into after;
    names := array_append(names, 'the other pharmacy is untouched'::text); oks := array_append(oks, after = before and before = '1 1 1'); details := array_append(details, before || ' -> ' || after);

    step := 'the former owner can now be deleted';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_adm, true);
    perform public.admin_delete_account(o, 't089.o@dawai.test');
    perform set_config('role', 'postgres', true);
    select count(*) into n from auth.users x where x.id = o;
    names := array_append(names, 'former owner deleted'::text); oks := array_append(oks, n = 0); details := array_append(details, n::text);

    step := 'journal';
    select string_agg(l.action, ',' order by l.id) into got from private.admin_log l where l.admin_id = adm;
    names := array_append(names, 'every action is in the journal'::text);
    oks := array_append(oks, got = 'pharmacy_exported,suspend,unsuspend,account_deleted,pharmacy_deleted,account_deleted');
    details := array_append(details, got);
    select format('%s / %s', l.target, l.details ->> 'sales') into got from private.admin_log l where l.admin_id = adm and l.action = 'pharmacy_deleted';
    names := array_append(names, 'the journal keeps the name of what was deleted'::text); oks := array_append(oks, got = 'صيدلية الاختبار 089 / 2'); details := array_append(details, got);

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
select * from pg_temp.test_089();
