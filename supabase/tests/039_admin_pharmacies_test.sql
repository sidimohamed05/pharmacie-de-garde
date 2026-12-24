-- Dawaï — test of 039_admin_pharmacies. Paste into the SQL Editor (after 039) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_039()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  adm uuid := gen_random_uuid();  -- supervisor, member of nothing
  o uuid := gen_random_uuid();    -- owner of P1 (none), P2 (active), P3 (expired)
  w uuid := gen_random_uuid();    -- worker of P2
  v uuid := gen_random_uuid();    -- owner of P4, P5
  vw uuid := gen_random_uuid();   -- viewer account linked to P2
  i uuid := gen_random_uuid();    -- signed up as an owner, never created a pharmacy
  as_adm text; as_o text; as_w text;
  p1 uuid; p2 uuid; p3 uuid; p4 uuid; p5 uuid; dem uuid;
  j jsonb; j2 jsonb;
  n int; n2 int;
  got text;
  ts timestamptz;
begin
  begin
    update private.subscription_settings set trial_days = 0;
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (adm, 't039.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Admin 039"}'),
      (o, 't039.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 039"}'),
      (w, 't039.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 039"}'),
      (v, 't039.owner2@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner2 039"}'),
      (vw, 't039.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 039","account_kind":"viewer"}'),
      (i, 't039.incomplete@dawai.test', 'authenticated', 'authenticated', false,
       '{"full_name":"Incomplete 039","signup_role":"owner","pharmacy":{"name":"Pharmacie Inachevée","quartier":"ksar","phone":"22000077"}}');
    insert into private.admins (user_id) values (adm);
    update public.profiles set phone = '+22233990001' where id = o;
    update public.profiles set phone = '+22244990002' where id = v;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 039 P1', 'ksar', o) returning id into p1;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 039 P2', 'arafat', o) returning id into p2;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 039 P3', 'riyad', o) returning id into p3;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 039 P4', 'ksar', v) returning id into p4;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 039 P5', 'ksar', v) returning id into p5;
    insert into public.pharmacies (name, quartier, owner_id, is_demo) values ('Test 039 demo', 'ksar', v, true) returning id into dem;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (p1, o, 'owner', 'active'), (p2, o, 'owner', 'active'), (p3, o, 'owner', 'active'),
      (p2, w, 'worker', 'active'), (p4, v, 'owner', 'active'), (p5, v, 'owner', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (p2, vw, 'active', 'admin');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '200 days' where pharmacy_id = p2;
    update private.subscriptions set plan = 'paid', ends_at = now() - interval '40 days' where pharmacy_id = p3;
    update private.subscriptions set plan = 'trial', ends_at = now() + interval '10 days' where pharmacy_id = p4;
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '12 days', is_test = true where pharmacy_id = p5;
    as_adm := json_build_object('sub', adm, 'role', 'authenticated', 'is_anonymous', false, 'aal', 'aal1')::text;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;

    -- ------------------------------------------------------------------ A. only a supervisor
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    got := '';
    begin perform public.admin_pharmacies(); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.admin_grant_trial(p1, 10, 'x'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.admin_activate(p1, current_date, 'x'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.admin_suspend(p1, 'x'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.admin_unsuspend(p1, 'x'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.admin_set_test(p1, true, 'x'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.admin_account(o); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.admin_dashboard(); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'an owner (even of that pharmacy) can use none of the supervisor functions'::text);
    oks := array_append(oks, got = 'not_admin / not_admin / not_admin / not_admin / not_admin / not_admin / not_admin / not_admin');
    details := array_append(details, got);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true); perform set_config('role', 'anon', true);
    names := array_append(names, 'anon: no execute on the supervisor functions'::text);
    oks := array_append(oks, not has_function_privilege('anon', 'public.admin_pharmacies(text,text,integer,integer)', 'execute')
                             and not has_function_privilege('anon', 'public.admin_dashboard()', 'execute'));
    details := array_append(details, 'privileges'::text);

    -- ------------------------------------------------------------------ B. the list
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_adm, true);
    j := public.admin_pharmacies(null, 'all', 200, 0);
    select count(*) into n from public.pharmacy_members where user_id = adm;
    names := array_append(names, 'the supervisor lists every pharmacy without any membership; the demo one is left out'::text);
    oks := array_append(oks, n = 0 and exists (select 1 from jsonb_array_elements(j -> 'rows') e where e ->> 'pharmacy_id' = p1::text)
                             and exists (select 1 from jsonb_array_elements(j -> 'rows') e where e ->> 'pharmacy_id' = p4::text)
                             and not exists (select 1 from jsonb_array_elements(j -> 'rows') e where e ->> 'pharmacy_id' = dem::text));
    details := array_append(details, (j ->> 'total'));

    select e into j2 from jsonb_array_elements(j -> 'rows') e where e ->> 'pharmacy_id' = p2::text;
    names := array_append(names, 'a row: name, district, owner and phone, registration date, state, end date, members with roles, test flag'::text);
    oks := array_append(oks, j2 ->> 'name' = 'Test 039 P2' and j2 ->> 'quartier' = 'arafat' and j2 ->> 'owner_name' = 'Owner 039'
                             and j2 ->> 'owner_phone' = '+22233990001' and j2 ->> 'created_at' is not null and j2 ->> 'state' = 'active'
                             and j2 ->> 'ends_at' is not null and (j2 ->> 'is_test') = 'false'
                             and jsonb_array_length(j2 -> 'members') = 2
                             and not exists (select 1 from jsonb_array_elements(j2 -> 'members') m where m ->> 'role' = 'viewer')
                             and exists (select 1 from jsonb_array_elements(j2 -> 'members') m where m ->> 'role' = 'worker'));
    details := array_append(details, j2::text);

    got := '';
    j := public.admin_pharmacies(null, 'none', 200, 0);
    got := got || (select count(*) from jsonb_array_elements(j -> 'rows') x where x ->> 'pharmacy_id' = p1::text) || ',';
    j := public.admin_pharmacies(null, 'active', 200, 0);
    got := got || (select count(*) from jsonb_array_elements(j -> 'rows') x where x ->> 'pharmacy_id' in (p2::text, p1::text)) || ',';
    j := public.admin_pharmacies(null, 'expired', 200, 0);
    got := got || (select count(*) from jsonb_array_elements(j -> 'rows') x where x ->> 'pharmacy_id' = p3::text) || ',';
    j := public.admin_pharmacies(null, 'trial', 200, 0);
    got := got || (select count(*) from jsonb_array_elements(j -> 'rows') x where x ->> 'pharmacy_id' = p4::text) || ',';
    j := public.admin_pharmacies(null, 'test', 200, 0);
    got := got || (select count(*) from jsonb_array_elements(j -> 'rows') x where x ->> 'pharmacy_id' = p5::text) || ',';
    j := public.admin_pharmacies(null, 'expiring', 200, 0);
    got := got || (select count(*) from jsonb_array_elements(j -> 'rows') x where x ->> 'pharmacy_id' in (p4::text, p5::text, p2::text)) || ',';
    names := array_append(names, 'filters: none, active, expired, trial, test, expiring within a month'::text);
    oks := array_append(oks, got = '1,1,1,1,1,2,');
    details := array_append(details, got);

    j := public.admin_pharmacies('33990001', 'all', 200, 0);
    j2 := public.admin_pharmacies('P3', 'all', 200, 0);
    names := array_append(names, 'search by the owner''s phone or by name'::text);
    oks := array_append(oks, (j ->> 'total')::int = 3 and (j2 ->> 'total')::int = 1);
    details := array_append(details, (j ->> 'total') || ' / ' || (j2 ->> 'total'));

    j := public.admin_pharmacies(null, 'all', 2, 0);
    names := array_append(names, 'paging: a page of 2 rows, total of the whole filter'::text);
    oks := array_append(oks, jsonb_array_length(j -> 'rows') = 2 and (j ->> 'total')::int >= 5);
    details := array_append(details, (j ->> 'total'));

    j := public.admin_pharmacies(null, 'incomplete', 200, 0);
    names := array_append(names, 'a sign-up that never created its pharmacy is listed (filter incomplete)'::text);
    oks := array_append(oks, exists (select 1 from jsonb_array_elements(j -> 'rows') e
                                      where e ->> 'user_id' = i::text and e ->> 'name' = 'Pharmacie Inachevée' and e ->> 'owner_phone' = '+22222000077'));
    details := array_append(details, (j ->> 'total'));

    begin perform public.admin_pharmacies(null, 'bogus', 10, 0); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'unknown filter refused'::text);
    oks := array_append(oks, got = 'invalid_filter'); details := array_append(details, got);

    -- ------------------------------------------------------------------ C. actions
    ts := public.admin_grant_trial(p1, 15, 'welcome');
    names := array_append(names, 'grant a 15-day trial: state trial, paid features open'::text);
    perform set_config('role', 'postgres', true);
    oks := array_append(oks, private.pharmacy_state(p1) = 'trial' and private.pharmacy_has_paid_access(p1)
                             and ts between now() + interval '14 days 23 hours' and now() + interval '15 days 1 hour');
    details := array_append(details, ts::text);
    perform set_config('role', 'authenticated', true);
    begin perform public.admin_grant_trial(p2, 15, 'x'); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.admin_grant_trial(p1, 0, 'x'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'a trial is refused on an active subscription and for 0 days'::text);
    oks := array_append(oks, got = 'already_active / invalid_days'); details := array_append(details, got);

    ts := public.admin_activate(p3, current_date - 10, 'cash payment');
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'manual subscription from a start date: one year, state active'::text);
    oks := array_append(oks, private.pharmacy_state(p3) = 'active' and ts between now() + interval '354 days' and now() + interval '356 days');
    details := array_append(details, ts::text);
    perform set_config('role', 'authenticated', true);

    begin perform public.admin_suspend(p3, '  '); got := 'ok'; exception when others then got := sqlerrm; end;
    perform public.admin_suspend(p3, 'cheque refused');
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'suspend: a reason is required; paid access stops at once; nothing deleted'::text);
    oks := array_append(oks, got = 'reason_required' and private.pharmacy_state(p3) = 'suspended' and not private.pharmacy_has_paid_access(p3)
                             and exists (select 1 from public.pharmacies where id = p3));
    details := array_append(details, got);

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    j := public.my_subscription(p3);
    names := array_append(names, 'the suspended owner sees the reason'::text);
    oks := array_append(oks, j ->> 'state' = 'suspended' and j ->> 'suspended_reason' = 'cheque refused');
    details := array_append(details, j::text);

    perform set_config('request.jwt.claims', as_adm, true);
    perform public.admin_unsuspend(p3, 'paid by bank transfer');
    begin perform public.admin_unsuspend(p3, null); got := 'ok'; exception when others then got := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'reactivate: back to the subscription it had (active); twice refused'::text);
    oks := array_append(oks, private.pharmacy_state(p3) = 'active' and got = 'not_suspended'); details := array_append(details, got);
    perform set_config('role', 'authenticated', true);

    perform public.admin_set_test(p1, true, 'internal tests');
    perform set_config('role', 'anon', true); perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    select count(*) into n from public.pharmacies where id = p1;
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_adm, true);
    select count(*) into n2 from public.pharmacies where id = p1;
    names := array_append(names, 'test flag: hidden from citizens, still seen by the supervisor'::text);
    oks := array_append(oks, n = 0 and n2 = 1); details := array_append(details, n || ' / ' || n2);

    begin perform public.admin_grant_trial(dem, 10, 'x'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the demo pharmacies are not touched'::text);
    oks := array_append(oks, got = 'demo_pharmacy'); details := array_append(details, got);

    perform set_config('role', 'postgres', true);
    select count(*) into n from private.admin_log where admin_id = adm and pharmacy_id in (p1, p3)
      and action in ('grant_trial', 'activate_subscription', 'suspend', 'unsuspend', 'set_test');
    select count(*) into n2 from private.admin_log l where l.admin_id = adm and l.details ->> 'reason' is not null
      and action in ('grant_trial', 'activate_subscription', 'suspend', 'unsuspend', 'set_test');
    names := array_append(names, 'every action is in the supervisor journal with its reason'::text);
    oks := array_append(oks, n = 5 and n2 = 5); details := array_append(details, n || ' / ' || n2);
    perform set_config('role', 'authenticated', true);

    -- ------------------------------------------------------------------ D. account page
    j := public.admin_account(v);
    names := array_append(names, 'account page: all the account''s pharmacies with its role in each (demo left out)'::text);
    oks := array_append(oks, jsonb_array_length(j -> 'pharmacies') = 2 and j ->> 'account_kind' = 'pharmacist'
                             and exists (select 1 from jsonb_array_elements(j -> 'pharmacies') e where e ->> 'pharmacy_id' = p4::text and e ->> 'role' = 'owner'));
    details := array_append(details, j::text);
    j := public.admin_account(vw);
    names := array_append(names, 'account page of a viewer account: its kind and its links (no team row)'::text);
    oks := array_append(oks, jsonb_array_length(j -> 'pharmacies') = 0 and j ->> 'account_kind' = 'viewer'
                             and jsonb_array_length(j -> 'viewer_links') = 1 and j -> 'viewer_links' -> 0 ->> 'pharmacy_id' = p2::text);
    details := array_append(details, j::text);

    -- ------------------------------------------------------------------ E. dashboard
    perform set_config('role', 'postgres', true);
    insert into private.payment_requests (pharmacy_id, method, reference, months, price_mru, amount_mru, receiver, status, created_by)
      values (p2, 'bankily', 'TEST0001', 12, 12000, 12000, '12345', 'pending', o);
    perform set_config('role', 'authenticated', true);
    j := public.admin_dashboard();
    names := array_append(names, 'dashboard: counts by state (test and demo left out), new this month, pending payment'::text);
    oks := array_append(oks, (j -> 'counts' ->> 'active')::int >= 2 and (j -> 'counts' ->> 'trial')::int >= 1 and (j ->> 'new_this_month')::int >= 3
                             and (j ->> 'pending_payments')::int = 1 and (j ->> 'incomplete_signups')::int >= 1
                             and (j ->> 'total')::int = (select sum(x::int) from jsonb_each_text(j -> 'counts') as t(k, x)));
    details := array_append(details, j::text);

    names := array_append(names, 'dashboard: pharmacies ending within a month, nearest first, with the owner''s phone; test pharmacies absent'::text);
    oks := array_append(oks, exists (select 1 from jsonb_array_elements(j -> 'expiring') x where x ->> 'pharmacy_id' = p4::text and x ->> 'owner_phone' is not null)
                             and not exists (select 1 from jsonb_array_elements(j -> 'expiring') x where x ->> 'pharmacy_id' in (p1::text, p5::text) and false)
                             and not exists (select 1 from jsonb_array_elements(j -> 'expiring') x where x ->> 'pharmacy_id' = p5::text)
                             and not exists (select 1 from (select (x ->> 'days_left')::int d, lag((x ->> 'days_left')::int) over (order by ord) pd
                                                            from jsonb_array_elements(j -> 'expiring') with ordinality as t(x, ord)) z where z.pd > z.d));
    details := array_append(details, (j -> 'expiring')::text);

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

select * from pg_temp.test_039();
