-- Dawaï — test of 040_group_dashboard. Paste into the SQL Editor (after 040) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
-- Expected: every row « نجح ». (Needs 041 too: a worker sees only his own sales.)
create or replace function pg_temp.test_040()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner of A, B and L; sold one box in A
  w uuid := gen_random_uuid();   -- worker of A; sold two boxes in A
  v uuid := gen_random_uuid();   -- viewer of A, B and L (a group owner's supervisor)
  x uuid := gen_random_uuid();   -- owner of C: not a member of A, B, L
  c uuid := gen_random_uuid();   -- citizen (anonymous)
  as_o text; as_w text; as_v text; as_x text; as_c text;
  a uuid; b uuid; l uuid; cc uuid;
  med uuid; med2 uuid; med3 uuid;
  j jsonb; ja jsonb; jb jsonb; jl jsonb; jx jsonb;
  n int; n2 int; n3 int;
  got text;
  d date;
  st text;
  n4 int; n5 int;
begin
  d := private.today_nkc();
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't040.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 040"}'),
      (w, 't040.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 040"}'),
      (v, 't040.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 040","account_kind":"viewer"}'),
      (x, 't040.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 040"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 040 A', 'ksar', o) returning id into a;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 040 B', 'arafat', o) returning id into b;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 040 L', 'ksar', o) returning id into l;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 040 C', 'riyad', x) returning id into cc;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (b, o, 'owner', 'active'), (l, o, 'owner', 'active'), (cc, x, 'owner', 'active'),
      (a, w, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'admin'), (b, v, 'active', 'admin'), (l, v, 'active', 'admin');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days' where pharmacy_id in (a, b, l, cc);
    insert into public.medicines (name, form) values ('Test040 Med', 'tab') returning id into med;
    insert into public.medicines (name, form) values ('Test040 Low', 'tab') returning id into med2;
    insert into public.medicines (name, form) values ('Test040 Out', 'tab') returning id into med3;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, med, 0, 10), (b, med, 0, 10), (l, med, 0, 10);
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text;

    -- Stock (purchase price 6, sale price 10) then sales, as the real users.
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    perform public.add_stock_batch(a, med, 10, current_date + 400, null, null, 6);
    perform public.add_stock_batch(b, med, 10, current_date + 400, null, null, 5);
    perform public.add_stock_batch(l, med, 10, current_date + 400, null, null, 5);
    perform public.sell_medicine(a, null, 1, med);   -- revenue 10, cost 6, profit 4
    perform public.sell_medicine(b, null, 1, med);   -- revenue 10, cost 5, profit 5
    perform public.sell_medicine(l, null, 5, med);   -- revenue 50 (before the lock)
    perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_medicine(a, null, 2, med);   -- revenue 20, cost 12, profit 8

    -- Stock alerts, expiry and presence of A (written directly).
    perform set_config('role', 'postgres', true);
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, med2, 2, 10), (a, med3, 0, 10);
    insert into private.stock_batches (pharmacy_id, medicine_id, quantity, expires_on) values (a, med2, 2, current_date + 20);
    insert into public.attendance (pharmacy_id, user_id, check_in_at, method) values (a, w, now(), 'face');
    insert into public.reservations (code, pharmacy_id, medicine_id, quantity, user_id, customer_name, customer_phone, status, expires_at)
      values (private.new_reservation_code(), a, med, 1, c, 'Citizen', '+22222000009', 'pending', now() + interval '1 day');
    -- L loses its subscription AFTER its sale (state expired).
    update private.subscriptions set plan = 'paid', ends_at = now() - interval '30 days' where pharmacy_id = l;

    -- ------------------------------------------------------------------ A. owner of a group
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    j := public.pharmacies_group_summary(d - 1, d + 1);
    select e into ja from jsonb_array_elements(j) e where e->>'pharmacy_id' = a::text;
    select e into jb from jsonb_array_elements(j) e where e->>'pharmacy_id' = b::text;
    select e into jl from jsonb_array_elements(j) e where e->>'pharmacy_id' = l::text;
    names := array_append(names, 'owner: 3 pharmacies listed (A, B, L), not C'::text);
    oks := array_append(oks, jsonb_array_length(j) = 3 and not exists (select 1 from jsonb_array_elements(j) e where e->>'pharmacy_id' = cc::text));
    details := array_append(details, jsonb_array_length(j)::text);
    names := array_append(names, 'owner, A: 2 sales, 3 boxes, revenue 30, cost 18, profit 12'::text);
    oks := array_append(oks, (ja->>'sales')::int = 2 and (ja->>'boxes')::int = 3 and (ja->>'revenue')::numeric = 30
                             and (ja->>'cost')::numeric = 18 and (ja->>'profit')::numeric = 12);
    details := array_append(details, ja::text);
    names := array_append(names, 'owner, B: revenue 10, profit 5'::text);
    oks := array_append(oks, (jb->>'revenue')::numeric = 10 and (jb->>'profit')::numeric = 5 and (jb->>'sales')::int = 1);
    details := array_append(details, jb::text);
    names := array_append(names, 'owner, A: 1 reservation, 1 present now, 1 low, 1 out, 1 expiring soon, none expired'::text);
    oks := array_append(oks, (ja->>'reservations')::int = 1 and (ja->>'present_now')::int = 1 and (ja->>'low_stock')::int = 1
                             and (ja->>'out_stock')::int = 1 and (ja->>'expiring_soon')::int = 1 and (ja->>'expired')::int = 0
                             and (ja->>'state') = 'active' and (ja->>'has_access')::boolean);
    details := array_append(details, ja::text);
    names := array_append(names, 'ranking by profit: A first, then B, the locked pharmacy last'::text);
    oks := array_append(oks, (j->0->>'pharmacy_id') = a::text and (j->1->>'pharmacy_id') = b::text and (j->2->>'pharmacy_id') = l::text);
    details := array_append(details, (j->0->>'name') || ' / ' || (j->1->>'name') || ' / ' || (j->2->>'name'));
    names := array_append(names, 'period outside the sales: zeros (not null) for a paid pharmacy'::text);
    j := public.pharmacies_group_summary(d - 30, d - 20);
    select e into ja from jsonb_array_elements(j) e where e->>'pharmacy_id' = a::text;
    oks := array_append(oks, (ja->>'sales')::int = 0 and (ja->>'revenue')::numeric = 0 and (ja->>'profit')::numeric = 0);
    details := array_append(details, ja::text);

    -- ------------------------------------------------------------------ B. locked pharmacy: state, no figure
    names := array_append(names, 'locked pharmacy L: listed with state « expired » and has_access false'::text);
    oks := array_append(oks, (jl->>'state') = 'expired' and not (jl->>'has_access')::boolean);
    details := array_append(details, jl->>'state');
    names := array_append(names, 'locked pharmacy L: every figure is null (sales, revenue, profit, stock, presence)'::text);
    oks := array_append(oks, jl->'sales' = 'null'::jsonb and jl->'revenue' = 'null'::jsonb and jl->'profit' = 'null'::jsonb
                             and jl->'boxes' = 'null'::jsonb and jl->'low_stock' = 'null'::jsonb and jl->'expiring_soon' = 'null'::jsonb
                             and jl->'present_now' = 'null'::jsonb and jl->'reservations' = 'null'::jsonb and jl->'cost' = 'null'::jsonb);
    details := array_append(details, jl::text);
    foreach st in array array['suspended', 'none', 'trial_ended']::text[] loop
      perform set_config('role', 'postgres', true);
      update private.subscriptions set suspended_at = null, suspended_reason = null where pharmacy_id = l;
      if st = 'suspended' then update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = now(), suspended_reason = 'test' where pharmacy_id = l;
      elsif st = 'none' then update private.subscriptions set plan = 'none', ends_at = now() where pharmacy_id = l;
      else update private.subscriptions set plan = 'trial', ends_at = now() - interval '1 day' where pharmacy_id = l;
      end if;
      perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
      select e into jl from jsonb_array_elements(public.pharmacies_group_summary(d - 1, d + 1)) e where e->>'pharmacy_id' = l::text;
      names := array_append(names, ('state ' || st || ': listed, no paid figure')::text);
      oks := array_append(oks, not (jl->>'has_access')::boolean and jl->'sales' = 'null'::jsonb and jl->'revenue' = 'null'::jsonb and jl->'profit' = 'null'::jsonb);
      details := array_append(details, jl->>'state');
    end loop;
    perform set_config('role', 'postgres', true);
    update private.subscriptions set suspended_at = null, suspended_reason = null, plan = 'paid', ends_at = now() - interval '30 days' where pharmacy_id = l;
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    got := '';
    begin perform public.pharmacy_transactions(l, d - 1, d + 1); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'locked pharmacy: transactions refused even for its owner (subscription_inactive)'::text);
    oks := array_append(oks, got = 'subscription_inactive'); details := array_append(details, got);
    begin perform public.pharmacy_sellers(l, d - 1, d + 1); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'locked pharmacy: sellers list refused (subscription_inactive)'::text);
    oks := array_append(oks, got = 'subscription_inactive'); details := array_append(details, got);
    j := public.my_pharmacies_summary();
    select e into jl from jsonb_array_elements(j) e where e->>'pharmacy_id' = l::text;
    names := array_append(names, 'my_pharmacies_summary: locked pharmacy returns state and no figure'::text);
    oks := array_append(oks, not (jl->>'has_access')::boolean and jl->'revenue_today' = 'null'::jsonb and jl->'sales_today' = 'null'::jsonb and jl->'present_now' = 'null'::jsonb);
    details := array_append(details, jl::text);

    -- ------------------------------------------------------------------ C. viewer (supervisor)
    perform set_config('request.jwt.claims', as_v, true);
    j := public.pharmacies_group_summary(d - 1, d + 1);
    select e into ja from jsonb_array_elements(j) e where e->>'pharmacy_id' = a::text;
    names := array_append(names, 'viewer: sees revenue 30, cost 18, profit 12 of A'::text);
    oks := array_append(oks, (ja->>'revenue')::numeric = 30 and (ja->>'profit')::numeric = 12 and (ja->>'cost')::numeric = 18 and (ja->>'role') = 'viewer');
    details := array_append(details, ja::text);
    names := array_append(names, 'viewer: 3 pharmacies listed'::text);
    oks := array_append(oks, jsonb_array_length(j) = 3); details := array_append(details, jsonb_array_length(j)::text);
    select count(*), max(total_count) into n, n2 from public.pharmacy_transactions(a, d - 1, d + 1);
    select count(*) into n3 from public.pharmacy_transactions(a, d - 1, d + 1) t where t.unit_cost is not null and t.profit is not null;
    names := array_append(names, 'viewer: 2 transactions of A, all with purchase price and profit'::text);
    oks := array_append(oks, n = 2 and n2 = 2 and n3 = 2); details := array_append(details, n || ' / ' || n2 || ' / ' || n3);
    j := public.my_pharmacies_summary();
    select e into ja from jsonb_array_elements(j) e where e->>'pharmacy_id' = a::text;
    names := array_append(names, 'viewer: today summary of A has the revenue (30) and 2 sales'::text);
    oks := array_append(oks, (ja->>'revenue_today')::numeric = 30 and (ja->>'sales_today')::int = 2); details := array_append(details, ja::text);

    -- ------------------------------------------------------------------ D. worker: counts, never money
    perform set_config('request.jwt.claims', as_w, true);
    j := public.pharmacies_group_summary(d - 1, d + 1);
    select e into ja from jsonb_array_elements(j) e where e->>'pharmacy_id' = a::text;
    names := array_append(names, 'worker: only A listed; counts yes (2 sales, 3 boxes), revenue / cost / profit null'::text);
    oks := array_append(oks, jsonb_array_length(j) = 1 and (ja->>'sales')::int = 2 and (ja->>'boxes')::int = 3
                             and ja->'revenue' = 'null'::jsonb and ja->'profit' = 'null'::jsonb and ja->'cost' = 'null'::jsonb);
    details := array_append(details, ja::text);
    select count(*), count(t.unit_price), count(t.unit_cost), count(t.cost), count(t.profit) into n, n2, n3, n4, n5
      from public.pharmacy_transactions(a, d - 1, d + 1) t;
    names := array_append(names, 'worker: reads only his own transaction (041) with sale price, but purchase price, cost and profit are null'::text);
    oks := array_append(oks, n = 1 and n2 = 1 and n3 = 0 and n4 = 0 and n5 = 0);
    details := array_append(details, n || ' / ' || n2 || ' / ' || n3 || ' / ' || n4 || ' / ' || n5);
    j := public.my_pharmacies_summary();
    select e into ja from jsonb_array_elements(j) e where e->>'pharmacy_id' = a::text;
    names := array_append(names, 'worker: today summary has counts, revenue_today null'::text);
    oks := array_append(oks, (ja->>'sales_today')::int = 2 and ja->'revenue_today' = 'null'::jsonb); details := array_append(details, ja::text);
    begin perform public.pharmacy_transactions(b, d - 1, d + 1); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker: transactions of B (not his pharmacy) refused (not_member)'::text);
    oks := array_append(oks, got = 'not_member'); details := array_append(details, got);

    -- ------------------------------------------------------------------ E. someone who is not a member
    perform set_config('request.jwt.claims', as_x, true);
    j := public.pharmacies_group_summary(d - 1, d + 1);
    names := array_append(names, 'non-member: only his own pharmacy C listed; never A, B, L'::text);
    oks := array_append(oks, jsonb_array_length(j) = 1 and (j->0->>'pharmacy_id') = cc::text); details := array_append(details, jsonb_array_length(j)::text);
    begin perform public.pharmacy_transactions(a, d - 1, d + 1); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'non-member: transactions of A refused (not_member)'::text);
    oks := array_append(oks, got = 'not_member'); details := array_append(details, got);
    begin perform public.pharmacy_sellers(a, d - 1, d + 1); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'non-member: sellers of A refused (not_member)'::text);
    oks := array_append(oks, got = 'not_member'); details := array_append(details, got);
    j := public.my_pharmacies_summary();
    names := array_append(names, 'non-member: today summary lists only C'::text);
    oks := array_append(oks, jsonb_array_length(j) = 1 and (j->0->>'pharmacy_id') = cc::text); details := array_append(details, jsonb_array_length(j)::text);
    -- A pending member is not a member either.
    perform set_config('role', 'postgres', true);
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, x, 'worker', 'pending');
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_x, true);
    begin perform public.pharmacy_transactions(a, d - 1, d + 1); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'pending member: transactions of A refused'::text);
    oks := array_append(oks, got = 'not_member'); details := array_append(details, got);

    -- ------------------------------------------------------------------ F. filters, paging, errors (owner)
    perform set_config('request.jwt.claims', as_o, true);
    select count(*), max(t.total_count) into n, n2 from public.pharmacy_transactions(a, d - 1, d + 1, w) t;
    names := array_append(names, 'filter by seller: the worker sold 1 time (2 boxes)'::text);
    oks := array_append(oks, n = 1 and n2 = 1); details := array_append(details, n || ' / ' || n2);
    select count(*) into n from public.pharmacy_transactions(a, d - 1, d + 1, null, 'test040 m');
    select count(*) into n2 from public.pharmacy_transactions(a, d - 1, d + 1, null, 'zzz');
    select count(*) into n3 from public.pharmacy_transactions(a, d - 1, d + 1, null, '%');
    names := array_append(names, 'filter by medicine name: partial and case-free; « zzz » and « % » find nothing (wildcards escaped)'::text);
    oks := array_append(oks, n = 2 and n2 = 0 and n3 = 0); details := array_append(details, n || ' / ' || n2 || ' / ' || n3);
    select count(*), max(t.total_count) into n, n2 from public.pharmacy_transactions(a, d - 1, d + 1, null, null, 1, 1) t;
    names := array_append(names, 'paging: limit 1 offset 1 returns 1 row, total_count still 2'::text);
    oks := array_append(oks, n = 1 and n2 = 2); details := array_append(details, n || ' / ' || n2);
    begin perform public.pharmacy_transactions(a, d - 1, d + 1, null, null, 0, 0); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'limit 0 refused (invalid_limit)'::text);
    oks := array_append(oks, got = 'invalid_limit'); details := array_append(details, got);
    begin perform public.pharmacy_transactions(a, d - 1, d + 1, null, null, 501, 0); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'limit 501 refused (invalid_limit)'::text);
    oks := array_append(oks, got = 'invalid_limit'); details := array_append(details, got);
    begin perform public.pharmacy_transactions(a, d + 1, d - 1); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'reversed period refused (invalid_period)'::text);
    oks := array_append(oks, got = 'invalid_period'); details := array_append(details, got);
    begin perform public.pharmacies_group_summary(d - 400, d); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'group summary: period over 366 days refused (invalid_period)'::text);
    oks := array_append(oks, got = 'invalid_period'); details := array_append(details, got);
    select count(*) into n from public.pharmacy_sellers(a, d - 1, d + 1);
    names := array_append(names, 'sellers of A: 2 (owner and worker)'::text);
    oks := array_append(oks, n = 2); details := array_append(details, n::text);
    select count(*) into n from public.pharmacy_transactions(a, d - 1, d + 1) t where t.source = 'sale' and t.seller is not null and t.seller_id is not null;
    names := array_append(names, 'every transaction carries its source and its seller'::text);
    oks := array_append(oks, n = 2); details := array_append(details, n::text);

    -- ------------------------------------------------------------------ G. closed to others
    perform set_config('request.jwt.claims', as_c, true);
    begin perform public.pharmacies_group_summary(d - 1, d); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anonymous user refused (group summary)'::text);
    oks := array_append(oks, got <> 'ok'); details := array_append(details, got);
    begin perform public.pharmacy_transactions(a, d - 1, d); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anonymous user refused (transactions)'::text);
    oks := array_append(oks, got <> 'ok'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'private versions and anon: no execute right on any new function'::text);
    oks := array_append(oks, not has_function_privilege('anon', 'public.pharmacy_transactions(uuid, date, date, uuid, text, integer, integer)', 'execute')
                             and not has_function_privilege('anon', 'public.pharmacies_group_summary(date, date)', 'execute')
                             and not has_function_privilege('anon', 'public.pharmacy_sellers(uuid, date, date)', 'execute')
                             and not has_function_privilege('authenticated', 'private.pharmacies_group_summary(date, date)', 'execute')
                             and not has_function_privilege('authenticated', 'private.pharmacy_transactions(uuid, date, date, uuid, text, integer, integer)', 'execute')
                             and has_function_privilege('authenticated', 'public.pharmacies_group_summary(date, date)', 'execute'));
    details := array_append(details, 'privileges'::text);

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

select * from pg_temp.test_040();
