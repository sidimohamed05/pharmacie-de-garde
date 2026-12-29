-- Dawaï — test of 037_viewer_multi_pharmacy (rewritten for 044: the viewer is a separate account linked to the pharmacy,
-- no longer a team role). Paste into the SQL Editor (after 044) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_037()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner of A
  w uuid := gen_random_uuid();   -- worker of A
  v uuid := gen_random_uuid();   -- viewer account linked to A
  y uuid := gen_random_uuid();   -- worker in B (a pharmacist account)
  x uuid := gen_random_uuid();   -- owner of B
  c uuid := gen_random_uuid();   -- citizen who reserves
  as_o text; as_w text; as_v text; as_x text; as_c text; as_y text;
  a uuid; b uuid;
  med uuid; res uuid; imp uuid;
  j jsonb; j2 jsonb;
  n int; n2 int;
  got text;
  r record;
  fn record;
  v_args text;
  v_bad text;
  v_checked int;
  v_ok boolean;
  v_code text;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't037.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 037"}'),
      (w, 't037.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 037"}'),
      (v, 't037.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 037","account_kind":"viewer"}'),
      (y, 't037.workerb@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker B 037"}'),
      (x, 't037.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 037"}'),
      (c, 't037.citizen@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Citizen 037"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 037 A', 'ksar', o) returning id into a;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 037 B', 'arafat', x) returning id into b;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, w, 'worker', 'active'),
      (b, x, 'owner', 'active'), (b, y, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'admin');
    insert into public.medicines (name, form) values ('Test037 Med', 'tab') returning id into med;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, med, 10, 100), (b, med, 10, 100);
    insert into public.attendance (pharmacy_id, user_id, lat, lng, distance_m, method) values (a, w, 18.1, -15.9, 5, 'face');
    insert into public.reservations (code, pharmacy_id, medicine_id, quantity, user_id, customer_name, customer_phone, status, expires_at)
      values (private.new_reservation_code(), a, med, 1, c, 'Citizen', '+22222000009', 'pending', now() + interval '1 day') returning id into res;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_y := json_build_object('sub', y, 'role', 'authenticated', 'is_anonymous', false)::text;

    -- ------------------------------------------------------------------ A. the guard
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_v, true);
    names := array_append(names, 'viewer: reader of A (never a team member), cannot write in A, closed out of B'::text);
    oks := array_append(oks, private.is_member(a) and not private.is_team_member(a) and not private.can_write(a) and private.is_viewer(a)
                             and not private.is_member(b) and not private.can_write(b) and not private.is_owner(a));
    details := array_append(details, 'is_member/can_write/is_viewer'::text);

    begin perform private.assert_can_write(a); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'assert_can_write: viewer_read_only for the viewer'::text);
    oks := array_append(oks, got = 'viewer_read_only'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_x, true);
    begin perform private.assert_can_write(a); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'assert_can_write: not_member for a stranger'::text);
    oks := array_append(oks, got = 'not_member'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.sell_medicine(a, null, 1, med); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.accept_reservation(res); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'viewer cannot sell nor accept a reservation in A'::text);
    oks := array_append(oks, got = 'viewer_read_only / viewer_read_only'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_y, true);
    begin j := public.sell_medicine(b, null, 1, med); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the worker of B sells in B'::text);
    oks := array_append(oks, got = 'ok'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_v, true);

    perform set_config('request.jwt.claims', as_o, true);
    imp := public.start_stock_import(a, 'add', 'x.csv', 1);
    perform set_config('request.jwt.claims', as_v, true);
    -- ------------------------------------------------------------------ B. every changing function refuses the viewer
    -- All functions of public that authenticated may execute, except those a viewer legitimately uses.
    v_bad := ''; v_checked := 0;
    for fn in
      select p.oid, p.proname, p.pronargs, p.proargnames, p.proargtypes::oid[] as argtypes
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.prokind = 'f'
        and has_function_privilege('authenticated', p.oid, 'execute')
        and p.proname not in (
          -- read only, or about the caller's own account / citizen features
          'get_medicine_availability', 'get_medicine_stock_levels', 'get_pharmacy_hours', 'get_pharmacy_medicine_level',
          'get_pharmacy_services', 'is_admin', 'admin_status', 'my_face_status', 'my_phone', 'set_my_phone', 'my_subscription',
          -- the viewer's own links and settings (tested in 044)
          'request_viewer_link', 'accept_viewer_link', 'end_viewer_link', 'my_viewer_links', 'my_viewer_settings', 'set_daily_summary', 'my_ownership_offers', 'find_medicine_by_barcode',
          'offline_catalog', 'offline_pharmacy_hours', 'pharmacy_catalog', 'find_pharmacy_medicine', 'medicine_batches',
          'expiring_batches', 'stock_expiry_summary', 'present_count', 'pharmacy_stats', 'pharmacy_sales', 'team_phones',
          'former_members', 'search_medicines', 'my_pharmacies', 'my_pharmacies_summary', 'pharmacy_transactions', 'pharmacy_sellers', 'pharmacies_group_summary', 'join_pharmacy', 'leave_pharmacy',
          'create_pharmacy', 'create_reservation', 'cancel_reservation', 'register_push_token', 'unregister_push_token',
          'delete_my_face', 'delete_my_face_device', 'delete_my_account', 'sale_expiries', 'stock_costs', 'get_sale_settings', 'sale_tickets', 'payment_summary', 'cash_day', 'shift_cash', 'shift_report', 'sell_catalog', 'sales_log_totals',
          'get_purchase_settings', 'list_suppliers', 'list_purchases', 'get_purchase', 'purchase_alerts', 'purchase_stats', -- 056 / 057: reading
          'supplier_statement', -- 061: reading
          'stock_alert_export', -- 070: reading
          'get_invoice_settings', 'sale_invoice', -- 071: reading
          'list_customers', 'customer_statement', -- 062: reading
          'gti_last', 'party_transactions', 'party_summary', 'supplier_price_memory', 'list_supplier_directory', -- 063: reading
          'list_stock_withdrawals', -- 084: reading
          'get_pricing_rules', -- 046: the margin rule is public information for any signed-in account
          'enroll_face' -- an account that works in another pharmacy may enrol; tested below with a viewer-only account
        )
    loop
      select string_agg(
               case when nm = 'p_pharmacy_id' then quote_literal(a) || '::uuid'
                    when nm = 'p_reservation_id' then quote_literal(res) || '::uuid'
                    when nm = 'p_import_id' then quote_literal(imp) || '::uuid'
                    when nm = 'p_consent' then 'true'
                    when nm = 'p_reason' then '''x'''
                    else 'null::' || format_type(ty, null) end,
               ', ' order by ord)
        into v_args
        from unnest(fn.proargnames[1:fn.pronargs], fn.argtypes) with ordinality as u(nm, ty, ord);
      v_checked := v_checked + 1;
      begin
        execute format('select public.%I(%s)', fn.proname, coalesce(v_args, ''));
        v_bad := v_bad || fn.proname || '=ACCEPTED ';
      exception when others then
        if sqlerrm not in ('viewer_read_only', 'not_owner', 'not_member', 'not_admin', 'primary_owner_only', 'transfer_not_found', 'sync_not_found') then
          v_bad := v_bad || fn.proname || '=' || sqlerrm || ' ';
        end if;
      end;
    end loop;
    names := array_append(names, 'every other public function refuses the viewer (not accepted, no data changed)'::text);
    oks := array_append(oks, v_bad = '' and v_checked >= 40);
    details := array_append(details, (v_checked || ' functions; offenders: ' || coalesce(nullif(v_bad, ''), 'none'))::text);

    select quantity into n from public.inventory where pharmacy_id = a and medicine_id = med;
    names := array_append(names, 'stock of A unchanged after the viewer''s attempts'::text);
    oks := array_append(oks, n = 10); details := array_append(details, n::text);

    -- ------------------------------------------------------------------ C. what the viewer sees
    perform set_config('request.jwt.claims', as_v, true);
    got := '';
    begin j := public.pharmacy_stats(a, current_date - 1, current_date); got := 'stats ok'; exception when others then got := 'stats ' || sqlerrm; end;
    begin perform public.team_phones(a); got := got || ' / team ok'; exception when others then got := got || ' / team ' || sqlerrm; end;
    begin perform public.pharmacy_sales(a, current_date - 1, current_date); got := got || ' / sales ok'; exception when others then got := got || ' / sales ' || sqlerrm; end;
    begin perform public.former_members(a); got := got || ' / former ok'; exception when others then got := got || ' / former ' || sqlerrm; end;
    begin j2 := public.my_subscription(a); got := got || ' / sub ok'; exception when others then got := got || ' / sub ' || sqlerrm; end;
    names := array_append(names, 'viewer reads statistics, sales, team, former members, subscription'::text);
    perform set_config('role', 'postgres', true);
    oks := array_append(oks, got = 'stats ok / team ok / sales ok / former ok / sub ok' and private.can_see_profit(a)
                             and (j2 -> 'price_mru') = 'null'::jsonb);
    perform set_config('role', 'authenticated', true);
    details := array_append(details, got);

    select count(*) into n from public.attendance where pharmacy_id = a;
    perform set_config('request.jwt.claims', as_w, true);
    select count(*) into n2 from public.attendance where pharmacy_id = a;
    names := array_append(names, 'attendance: viewer reads the pharmacy''s rows; a worker only his own'::text);
    oks := array_append(oks, n = 1 and n2 = 1 and exists (select 1 from public.attendance where user_id = w)); -- w's own row is the only row
    details := array_append(details, n || ' / ' || n2);

    perform set_config('request.jwt.claims', as_v, true);
    select count(*) into n from public.inventory where pharmacy_id = a;
    select count(*) into n2 from public.pharmacy_members where pharmacy_id = a;
    names := array_append(names, 'viewer reads stock and the team of A through RLS'::text);
    oks := array_append(oks, n = 1 and n2 = 2); details := array_append(details, n || ' / ' || n2);

    -- ------------------------------------------------------------------ D. face and attendance
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_v, true);
    begin perform public.check_in(null, 18.1, -15.9); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.enroll_face('[]'::jsonb, true); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'a viewer account: no clock-in, no face enrolment'::text);
    perform set_config('role', 'postgres', true);
    oks := array_append(oks, got = 'not_member / not_member' and private.my_active_pharmacy() is null); details := array_append(details, got);
    perform set_config('role', 'authenticated', true);

    begin perform public.check_in(null, 18.1, -15.9, a); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'check_in for the pharmacy he only follows: refused before any face check'::text);
    oks := array_append(oks, got = 'not_member'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_y, true);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'the worker of B: active pharmacy for work is B'::text);
    oks := array_append(oks, private.my_active_pharmacy() = b); details := array_append(details, 'my_active_pharmacy');
    perform set_config('role', 'authenticated', true);

    -- ------------------------------------------------------------------ E. several pharmacies per account
    perform set_config('request.jwt.claims', as_o, true);
    begin
      j := public.create_pharmacy('Test 037 D', 'ksar', null, '+22222000001', null, 18.08, -15.97, null);
      got := 'ok';
    exception when others then got := sqlerrm; end;
    names := array_append(names, 'an owner may create a second pharmacy (own subscription each)'::text);
    perform set_config('role', 'postgres', true);
    select count(*) into n from public.pharmacies where owner_id = o;
    select count(*) into n2 from private.subscriptions s join public.pharmacies p on p.id = s.pharmacy_id where p.owner_id = o;
    oks := array_append(oks, got = 'ok' and n = 2 and n2 = 2); details := array_append(details, got || ' / ' || n || ' / ' || n2);

    select substring(join_code from 4) into v_code from public.pharmacies where id = a;
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_x, true);
    begin perform public.join_pharmacy(v_code); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.join_pharmacy(v_code); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'an account already owner of B joins A once; twice = already_member'::text);
    oks := array_append(oks, got = 'ok / already_member'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_x, true);
    select count(*) into n from public.inventory where pharmacy_id = a;
    names := array_append(names, 'a pending request sees nothing of A'::text);
    oks := array_append(oks, n = 0); details := array_append(details, n::text);

    -- a member of A sees and changes nothing in B (v is a worker in B, w only in A)
    perform set_config('request.jwt.claims', as_w, true);
    select count(*) into n from public.inventory where pharmacy_id = b;
    select count(*) into n2 from public.pharmacy_members where pharmacy_id = b;
    begin perform public.set_stock(b, med, 99, 100); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.sell_medicine(b, null, 1, med); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.pharmacy_stats(b, current_date - 1, current_date); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'a member of A only: sees no row of B, cannot change nor read stats of B'::text);
    oks := array_append(oks, n = 0 and n2 = 0 and got = 'not_owner / not_member / not_owner'); details := array_append(details, n || ' / ' || n2 || ' / ' || got);

    -- ------------------------------------------------------------------ F. invitations: the team is owner + worker only
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.add_worker_by_email(a, 't037.citizen@dawai.test', 'viewer'); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.add_worker_by_email(a, 't037.citizen@dawai.test', 'owner'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    j := public.add_worker_by_email(a, 't037.citizen@dawai.test');
    names := array_append(names, 'add by email: « viewer » and « owner » refused (invalid_role); the default adds a worker'::text);
    perform set_config('role', 'postgres', true);
    oks := array_append(oks, got = 'invalid_role / invalid_role' and j ->> 'role' = 'worker'
                             and exists (select 1 from public.pharmacy_members where pharmacy_id = a and user_id = c and role = 'worker' and status = 'active'));
    details := array_append(details, got || ' / ' || j::text);

    update public.profiles set phone = '+22233000001' where id = x;
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    begin perform public.invite_by_phone(a, '33000002', 'viewer'); got := 'ok'; exception when others then got := sqlerrm; end;
    j := public.invite_by_phone(a, '33000001');
    perform public.approve_member(a, x);
    names := array_append(names, 'invite by phone: « viewer » refused; the request approved later becomes a worker'::text);
    perform set_config('role', 'postgres', true);
    oks := array_append(oks, got = 'invalid_role' and j ->> 'role' = 'worker'
                             and exists (select 1 from public.pharmacy_members where pharmacy_id = a and user_id = x and role = 'worker' and status = 'active'));
    details := array_append(details, got || ' / ' || j::text);

    -- ------------------------------------------------------------------ G. the account's pharmacies and today's summary
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_x, true);
    j := public.my_pharmacies();
    names := array_append(names, 'my_pharmacies: an owner who also works elsewhere sees both, with their role'::text);
    oks := array_append(oks, jsonb_array_length(j) = 2
                             and exists (select 1 from jsonb_array_elements(j) e where e ->> 'pharmacy_id' = b::text and e ->> 'role' = 'owner')
                             and exists (select 1 from jsonb_array_elements(j) e where e ->> 'pharmacy_id' = a::text and e ->> 'role' = 'worker'));
    details := array_append(details, j::text);

    perform set_config('request.jwt.claims', as_v, true);
    j := public.my_pharmacies();
    names := array_append(names, 'my_pharmacies: the viewer sees only A, as « viewer »'::text);
    oks := array_append(oks, jsonb_array_length(j) = 1 and j -> 0 ->> 'pharmacy_id' = a::text and j -> 0 ->> 'role' = 'viewer');
    details := array_append(details, j::text);

    j := public.my_pharmacies_summary();
    names := array_append(names, 'summary: the viewer gets the revenue of A and its pending reservations count (never the rows)'::text);
    oks := array_append(oks, jsonb_array_length(j) = 1
                             and (j -> 0 -> 'revenue_today') <> 'null'::jsonb
                             and (j -> 0 ->> 'pending_reservations')::int = 1);
    details := array_append(details, j::text);

    perform set_config('request.jwt.claims', as_y, true);
    j := public.my_pharmacies_summary();
    names := array_append(names, 'summary: a worker gets counts and no money (revenue null)'::text);
    oks := array_append(oks, jsonb_array_length(j) = 1 and (j -> 0 -> 'revenue_today') = 'null'::jsonb);
    details := array_append(details, j::text);

    -- ------------------------------------------------------------------ H. notifications
    perform set_config('role', 'postgres', true);
    delete from public.push_outbox;
    insert into private.push_tokens (token, user_id, platform, lang) values
      (repeat('o', 40), o, 'android', 'ar'), (repeat('w', 40), w, 'android', 'ar'), (repeat('v', 40), v, 'android', 'ar');
    insert into public.reservations (code, pharmacy_id, medicine_id, quantity, user_id, customer_name, customer_phone, status, expires_at)
      values (private.new_reservation_code(), a, med, 1, c, 'Citizen2', '+22222000009', 'pending', now() + interval '1 day');
    select count(*) into n from public.push_outbox where kind = 'reservation_new' and user_id = v;
    select count(*) into n2 from public.push_outbox where kind = 'reservation_new' and user_id in (o, w);
    names := array_append(names, 'new reservation: owner and worker notified, a viewer never; the pharmacy id is in the payload'::text);
    oks := array_append(oks, n = 0 and n2 = 2
                             and not exists (select 1 from public.push_outbox where kind = 'reservation_new' and (args ->> 'pharmacy_id') is distinct from a::text));
    details := array_append(details, n || ' / ' || n2);

    -- ------------------------------------------------------------------ I. closed to clients
    names := array_append(names, 'helpers: executable by authenticated, never by anon'::text);
    oks := array_append(oks, has_function_privilege('authenticated', 'private.assert_can_write(uuid)', 'execute')
                             and not has_function_privilege('anon', 'private.assert_can_write(uuid)', 'execute')
                             and not has_function_privilege('anon', 'public.my_pharmacies()', 'execute')
                             and not has_function_privilege('anon', 'public.check_in(jsonb,double precision,double precision,uuid)', 'execute'));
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

select * from pg_temp.test_037();
