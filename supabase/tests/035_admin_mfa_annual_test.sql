-- Dawaï — test of 035_admin_mfa_annual. Paste into the SQL Editor (after 035) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_035()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner of ph
  w uuid := gen_random_uuid();   -- worker of ph
  x uuid := gen_random_uuid();   -- owner of another pharmacy
  a uuid := gen_random_uuid();   -- supervisor, no pharmacy
  c uuid := gen_random_uuid();   -- anonymous citizen
  as_o text; as_w text; as_x text; as_a text; as_a2 text; as_c text;
  ph uuid; ph2 uuid;
  j jsonb; j2 jsonb;
  r1 uuid; r2 uuid; r3 uuid;
  n int; n2 int;
  got text; got2 text;
  e1 timestamptz; e2 timestamptz;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't035.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 035"}'),
      (w, 't035.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 035"}'),
      (x, 't035.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 035"}'),
      (a, 't035.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Admin 035"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    insert into private.admins (user_id) values (a);
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 035', 'ksar', o) returning id into ph;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 035 other', 'arafat', x) returning id into ph2;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (ph, o, 'owner', 'active'), (ph, w, 'worker', 'active'), (ph2, x, 'owner', 'active');
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_a := json_build_object('sub', a, 'role', 'authenticated', 'is_anonymous', false, 'aal', 'aal1')::text;
    as_a2 := json_build_object('sub', a, 'role', 'authenticated', 'is_anonymous', false, 'aal', 'aal2')::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text;

    -- ------------------------------------------------------------------ A. supervisor without a linked app
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_a, true);
    j := public.admin_status();
    begin perform public.admin_subscriptions(); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'supervisor without factor: allowed at aal1, no pharmacy'::text);
    oks := array_append(oks, got = 'ok' and (j ->> 'is_admin')::boolean and not (j ->> 'mfa_enrolled')::boolean
                             and (j ->> 'allowed')::boolean and not (j ->> 'has_pharmacy')::boolean and public.is_admin());
    details := array_append(details, (got || ' | ' || j::text)::text);

    -- an unverified factor (enrolment started, not finished) does not lock the supervisor out
    perform set_config('role', 'postgres', true);
    -- real Supabase: id, created_at, updated_at are NOT NULL with no default
    insert into auth.mfa_factors (id, user_id, factor_type, status, created_at, updated_at)
    values (gen_random_uuid(), a, 'totp', 'unverified', now(), now());
    perform set_config('role', 'authenticated', true);
    begin perform public.admin_subscriptions(); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'unverified factor: still allowed'::text);
    oks := array_append(oks, got = 'ok'); details := array_append(details, got);

    -- ------------------------------------------------------------------ A. with a verified factor
    perform set_config('role', 'postgres', true);
    update auth.mfa_factors set status = 'verified' where user_id = a;
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_a, true);
    j := public.admin_status();
    begin perform public.admin_subscriptions(); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.admin_set_pharmacy_price(ph, 5000); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.admin_payment_settings(); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'verified factor, aal1 session: every supervisor function refused'::text);
    oks := array_append(oks, got = 'not_admin / not_admin / not_admin' and (j ->> 'mfa_enrolled')::boolean
                             and not (j ->> 'allowed')::boolean and not (j ->> 'aal2')::boolean and not public.is_admin());
    details := array_append(details, (got || ' | ' || j::text)::text);

    perform set_config('request.jwt.claims', as_a2, true);
    j := public.admin_status();
    begin perform public.admin_subscriptions(); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'verified factor, aal2 session: allowed'::text);
    oks := array_append(oks, got = 'ok' and (j ->> 'allowed')::boolean and (j ->> 'aal2')::boolean and public.is_admin());
    details := array_append(details, (got || ' | ' || j::text)::text);

    -- emergency: removing the factor (SQL in PLAN.md) gives access back at aal1
    perform set_config('role', 'postgres', true);
    delete from auth.mfa_factors where user_id = a and factor_type = 'totp';
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_a, true);
    begin perform public.admin_subscriptions(); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'emergency: factor removed → aal1 allowed again'::text);
    oks := array_append(oks, got = 'ok'); details := array_append(details, got);

    -- ------------------------------------------------------------------ A. others
    perform set_config('request.jwt.claims', as_o, true);
    j := public.admin_status();
    names := array_append(names, 'owner: not a supervisor, has a pharmacy'::text);
    oks := array_append(oks, not (j ->> 'is_admin')::boolean and not (j ->> 'allowed')::boolean and (j ->> 'has_pharmacy')::boolean);
    details := array_append(details, j::text);
    perform set_config('request.jwt.claims', as_c, true);
    begin perform public.admin_status(); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anonymous: admin_status refused'::text);
    oks := array_append(oks, got <> 'no error'); details := array_append(details, got);

    -- ------------------------------------------------------------------ B. annual price
    perform set_config('request.jwt.claims', as_a, true);
    perform public.admin_set_payment_settings(12000, '22000001', null, null);
    j := public.admin_payment_settings();
    perform set_config('role', 'postgres', true);
    select period_days into n from private.subscription_settings;
    names := array_append(names, 'settings: annual default price, one code = 365 days'::text);
    oks := array_append(oks, (j ->> 'price_mru')::numeric = 12000 and n = 365);
    details := array_append(details, (j::text || ' | days ' || n)::text);

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    j := public.payment_options(ph);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.payment_options(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.payment_options(ph); got := got || ' / no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'payment_options: owner sees the annual price, 12 only; worker and other owner refused'::text);
    oks := array_append(oks, (j ->> 'price_mru')::numeric = 12000 and j -> 'months' = '[12]'::jsonb and got = 'not_owner / not_owner');
    details := array_append(details, (j::text || ' | ' || got)::text);

    -- special price of one pharmacy
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.admin_set_pharmacy_price(ph, 5000); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_a, true);
    begin perform public.admin_set_pharmacy_price(ph, -1); got := got || ' / no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform public.admin_set_pharmacy_price(ph, 9000);
    j := public.admin_subscriptions();
    select e into j2 from jsonb_array_elements(j -> 'pharmacies') as t(e) where (e ->> 'pharmacy_id')::uuid = ph;
    perform set_config('request.jwt.claims', as_o, true);
    j := public.payment_options(ph);
    perform set_config('request.jwt.claims', as_x, true);
    j := j || jsonb_build_object('other', (public.payment_options(ph2) ->> 'price_mru'));
    names := array_append(names, 'special price: owner refused, negative refused; applies to that pharmacy only; shown in the supervisor list'::text);
    oks := array_append(oks, got = 'not_admin / invalid_price' and (j ->> 'price_mru')::numeric = 9000 and (j ->> 'other')::numeric = 12000
                             and (j2 ->> 'special_price_mru')::numeric = 9000 and (j2 ->> 'price_mru')::numeric = 9000);
    details := array_append(details, (got || ' | ' || j::text || ' | ' || j2::text)::text);

    -- payments: 12 months only, amount frozen at the pharmacy's price
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.create_payment_request(ph, 'bankily', 'AB1234', 3); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.create_payment_request(ph, 'bankily', 'AB1234', 6); got := got || ' / no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    j := public.create_payment_request(ph, 'bankily', 'AB1234', 12);
    r1 := (j ->> 'id')::uuid;
    j2 := public.create_payment_request(ph, 'bankily', 'CD5678', null);
    r2 := (j2 ->> 'id')::uuid;
    names := array_append(names, 'payment request: 1/3/6 months refused; 12 (or null) accepted at the special price'::text);
    oks := array_append(oks, got = 'invalid_months / invalid_months' and (j ->> 'amount_mru')::numeric = 9000 and (j ->> 'months')::int = 12
                             and (j2 ->> 'amount_mru')::numeric = 9000);
    details := array_append(details, (got || ' | ' || j::text)::text);

    perform set_config('request.jwt.claims', as_a, true);
    perform public.admin_set_pharmacy_price(ph, 7000);   -- after the request: the amount stays
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.payment_requests where id = r1 and amount_mru = 9000 and price_mru = 9000 and months = 12;
    names := array_append(names, 'amount frozen when the request is made'::text);
    oks := array_append(oks, n = 1); details := array_append(details, ('rows ' || n)::text);

    -- confirm: +12 months after the current end
    select ends_at into e1 from private.subscriptions where pharmacy_id = ph;
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_a, true);
    perform public.admin_confirm_payment(r1);
    perform set_config('role', 'postgres', true);
    select ends_at into e2 from private.subscriptions where pharmacy_id = ph;
    names := array_append(names, 'confirm: subscription extended by 12 months'::text);
    oks := array_append(oks, e2 = greatest(e1, now()) + interval '12 months' or abs(extract(epoch from (e2 - (greatest(e1, now()) + interval '12 months')))) < 5);
    details := array_append(details, (e1 || ' → ' || e2)::text);

    -- an old request (months = 3, made before 035) can still be confirmed
    insert into private.payment_requests (pharmacy_id, method, reference, months, price_mru, amount_mru, receiver, created_by)
    values (ph, 'masrvi', 'OLD001', 3, 1000, 3000, '22000001', o) returning id into r3;
    select ends_at into e1 from private.subscriptions where pharmacy_id = ph;
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_a, true);
    begin perform public.admin_confirm_payment(r3); got := 'ok'; exception when others then got := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    select ends_at into e2 from private.subscriptions where pharmacy_id = ph;
    names := array_append(names, 'old 3-month request still confirmable (+3 months)'::text);
    oks := array_append(oks, got = 'ok' and abs(extract(epoch from (e2 - (e1 + interval '3 months')))) < 5);
    details := array_append(details, (got || ' ' || e1 || ' → ' || e2)::text);

    -- my_subscription: price for the owner only
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    j := public.my_subscription(ph);
    perform set_config('request.jwt.claims', as_w, true);
    j2 := public.my_subscription(ph);
    names := array_append(names, 'my_subscription: price for the owner, null for a worker (status still given)'::text);
    oks := array_append(oks, (j ->> 'price_mru')::numeric = 7000 and (j2 -> 'price_mru') = 'null'::jsonb and j2 ->> 'status' is not null);
    details := array_append(details, (j ->> 'price_mru' || ' / ' || coalesce(j2 ->> 'price_mru', 'null'))::text);

    -- reset to the default price; activation code = 365 days at the pharmacy's price
    perform set_config('request.jwt.claims', as_a, true);
    perform public.admin_set_pharmacy_price(ph, 6000);
    j := public.create_activation_code(ph);
    perform public.admin_set_pharmacy_price(ph, null);
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.pharmacy_prices where pharmacy_id = ph;
    select count(*) into n2 from private.admin_log where action = 'pharmacy_price' and pharmacy_id = ph and admin_id = a;
    names := array_append(names, 'activation code: 365 days at the special price; price reset deletes the row; changes logged'::text);
    oks := array_append(oks, (j ->> 'days')::int = 365 and (j ->> 'price_mru')::numeric = 6000 and n = 0 and n2 = 4);
    details := array_append(details, (j::text || ' | rows ' || n || ' | log ' || n2)::text);

    -- closed to clients
    names := array_append(names, 'pharmacy_prices closed to clients'::text);
    oks := array_append(oks, not has_table_privilege('authenticated', 'private.pharmacy_prices', 'select')
                             and not has_function_privilege('authenticated', 'private.annual_price(uuid)', 'execute'));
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

select * from pg_temp.test_035();
