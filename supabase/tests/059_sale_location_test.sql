-- Dawaï — test of 059_sale_location. Paste into the SQL Editor (after 059) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_059()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid();     -- owner
  c uuid := gen_random_uuid();     -- co-owner
  w uuid := gen_random_uuid();     -- worker
  v uuid := gen_random_uuid();     -- viewer
  x uuid := gen_random_uuid();     -- stranger
  z uuid := gen_random_uuid();     -- citizen (anonymous)
  as_o text; as_c text; as_w text; as_v text; as_x text; as_z text;
  a uuid; m uuid; r1 uuid; r2 uuid; d uuid; med_q int;
  k1 uuid := gen_random_uuid(); k2 uuid := gen_random_uuid(); k3 uuid := gen_random_uuid(); k4 uuid := gen_random_uuid();
  k5 uuid := gen_random_uuid(); k6 uuid := gen_random_uuid();
  dev text := 'test059-device-token-000000000001';
  inside jsonb := '{"lat":18.1000,"lng":-15.9800,"accuracy":12,"age_s":3}';
  outside jsonb := '{"lat":18.1050,"lng":-15.9800,"accuracy":12,"age_s":3}';  -- about 556 m
  one jsonb; cash jsonb := '[{"method":"cash","amount":100}]';
  j jsonb; got text; more text; n int;
begin
  begin
    update private.subscription_settings set trial_days = 90;
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't059.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 059"}'),
      (c, 't059.co@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Co 059"}'),
      (w, 't059.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 059"}'),
      (v, 't059.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 059","account_kind":"viewer"}'),
      (x, 't059.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 059"}'),
      (z, null, 'authenticated', 'authenticated', true, '{}');
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 059', 'ksar', o, 18.1000, -15.9800) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, c, 'co_owner', 'active'), (a, w, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    insert into public.medicines (name, verified) values ('TEST059 A', true) returning id into m;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, m, 50, 100);
    insert into public.reservations (pharmacy_id, medicine_id, user_id, code, quantity, customer_name, customer_phone, status, expires_at)
      values (a, m, z, 'DW-T591', 1, 'Client', '+22222456789', 'accepted', now() + interval '30 minutes') returning id into r1;
    insert into public.reservations (pharmacy_id, medicine_id, user_id, code, quantity, customer_name, customer_phone, status, expires_at)
      values (a, m, z, 'DW-T592', 1, 'Client', '+22222456789', 'accepted', now() + interval '30 minutes') returning id into r2;
    one := jsonb_build_array(jsonb_build_object('medicine_id', m, 'quantity', 1));
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_z := json_build_object('sub', z, 'role', 'authenticated', 'is_anonymous', true)::text;
    perform set_config('role', 'authenticated', true);

    step := 'off';
    perform set_config('request.jwt.claims', as_w, true);
    j := public.sale_location_rule(a);
    names := array_append(names, 'off by default, radius 100'::text);
    oks := array_append(oks, not (j ->> 'enabled')::boolean and (j ->> 'radius_m')::int = 100); details := array_append(details, j::text);
    j := public.sell_cart(a, k1, one, 0, cash);
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.sale_locations where pharmacy_id = a;
    names := array_append(names, 'off: sells without position, nothing kept'::text);
    oks := array_append(oks, j ->> 'ticket_id' = k1::text and n = 0); details := array_append(details, n::text);
    perform set_config('role', 'authenticated', true);

    step := 'settings';
    begin perform public.set_sale_location_settings(a, true, 100); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker cannot change the setting'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_c, true);
    begin perform public.set_sale_location_settings(a, true, 49); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.set_sale_location_settings(a, true, 301); more := 'no error'; exception when others then more := sqlerrm; end;
    names := array_append(names, 'radius is 50 to 300'::text);
    oks := array_append(oks, got = 'invalid_sale_radius' and more = 'invalid_sale_radius'); details := array_append(details, got || ' / ' || more);
    perform public.set_sale_location_settings(a, true, 100);
    j := public.sale_location_rule(a, dev);
    names := array_append(names, 'co-owner turns it on'::text);
    oks := array_append(oks, (j ->> 'enabled')::boolean and j ->> 'device' is null); details := array_append(details, j::text);

    step := 'refusals';
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.sell_cart_here(a, k2, one, 0, cash); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'no position: refused'::text); oks := array_append(oks, got = 'sale_location_required'); details := array_append(details, got);
    begin perform public.sell_cart(a, k2, one, 0, cash); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the old sell_cart cannot go round the rule'::text); oks := array_append(oks, got = 'sale_location_required'); details := array_append(details, got);
    begin perform public.sell_medicine(a, null, 1, m); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'nor sell_medicine'::text); oks := array_append(oks, got = 'sale_location_required'); details := array_append(details, got);
    begin
      perform public.sell_cart_here(a, k2, one, 0, cash, null, null, outside); got := 'no error';
    exception when others then
      get stacked diagnostics more = pg_exception_detail; got := sqlerrm;
    end;
    names := array_append(names, 'outside: refused, with the distance in metres'::text);
    oks := array_append(oks, got = 'outside_pharmacy' and more::int between 500 and 620); details := array_append(details, got || ' ' || coalesce(more, ''));
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.sell_cart_here(a, k2, one, 0, cash, null, null, outside); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the owner is held to it too'::text); oks := array_append(oks, got = 'outside_pharmacy'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.sell_cart_here(a, k2, one, 0, cash, null, null, inside || '{"accuracy":150}'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'accuracy worse than the radius: refused'::text); oks := array_append(oks, got = 'location_inaccurate'); details := array_append(details, got);
    begin perform public.sell_cart_here(a, k2, one, 0, cash, null, null, inside || '{"age_s":90}'); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.sell_cart_here(a, k2, one, 0, cash, null, null, inside - 'age_s'); more := 'no error'; exception when others then more := sqlerrm; end;
    names := array_append(names, 'a fix older than 60 s (or of unknown age): refused'::text);
    oks := array_append(oks, got = 'location_stale' and more = 'location_stale'); details := array_append(details, got || ' / ' || more);
    begin perform public.sell_cart_here(a, k2, one, 0, cash, null, null, inside || '{"mock":true}'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'mock position: refused'::text); oks := array_append(oks, got = 'mock_location'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    select quantity into med_q from public.inventory where pharmacy_id = a and medicine_id = m;
    names := array_append(names, 'refused sales took nothing from the stock'::text); oks := array_append(oks, med_q = 49); details := array_append(details, med_q::text);
    perform set_config('role', 'authenticated', true);

    step := 'inside';
    j := public.sell_cart_here(a, k2, one, 0, cash, null, null, inside);
    perform set_config('role', 'postgres', true);
    select status || ' ' || distance_m || ' ' || accuracy_m || ' ' || offline into got from private.sale_locations where ticket_id = k2;
    names := array_append(names, 'inside: sold, position kept with the sale'::text); oks := array_append(oks, got = 'inside 0 12 false'); details := array_append(details, coalesce(got, 'null'));
    perform set_config('role', 'authenticated', true);
    j := public.sell_cart_here(a, k2, one, 0, cash, null, null, outside);
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.sale_locations where ticket_id = k2;
    names := array_append(names, 'the same sale sent again is answered, not refused nor kept twice'::text);
    oks := array_append(oks, (j ->> 'replayed')::boolean and n = 1); details := array_append(details, j::text);
    perform set_config('role', 'authenticated', true);

    step := 'offline';
    j := public.sell_cart_here(a, k3, one, 0, cash, null, now() - interval '2 hours', outside);
    perform set_config('role', 'postgres', true);
    select status || ' ' || offline into got from private.sale_locations where ticket_id = k3;
    names := array_append(names, 'made offline outside the circle: recorded and flagged'::text);
    oks := array_append(oks, j ->> 'ticket_id' = k3::text and got = 'outside true'); details := array_append(details, coalesce(got, 'null'));
    perform set_config('role', 'authenticated', true);
    perform public.sell_cart_here(a, k4, one, 0, cash, null, now() - interval '1 hour', inside);
    perform public.sell_cart(a, k5, one, 0, cash, null, now() - interval '1 hour');
    perform set_config('role', 'postgres', true);
    select string_agg(status, ',' order by case ticket_id when k4 then 1 else 2 end) into got from private.sale_locations where ticket_id in (k4, k5);
    names := array_append(names, 'offline: inside is not flagged; without a position (older app) it is'::text);
    oks := array_append(oks, got = 'inside,no_location'); details := array_append(details, coalesce(got, 'null'));
    perform set_config('role', 'authenticated', true);

    step := 'reservation';
    begin perform public.collect_reservation(r1, 'cash', null, 'sql test'); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.collect_reservation(r1, 'cash', null, 'sql test', outside); more := 'no error'; exception when others then more := sqlerrm; end;
    names := array_append(names, 'collecting a reservation: refused without a position, and outside'::text);
    oks := array_append(oks, got = 'sale_location_required' and more = 'outside_pharmacy'); details := array_append(details, got || ' / ' || more);
    j := public.collect_reservation(r1, 'cash', null, 'sql test', inside);
    perform set_config('role', 'postgres', true);
    select status || ' ' || (ticket_id is not null) into got from private.sale_locations where reservation_id = r1;
    names := array_append(names, 'inside: collected, position kept on its ticket'::text); oks := array_append(oks, got = 'inside true'); details := array_append(details, coalesce(got, 'null'));
    perform set_config('role', 'authenticated', true);

    step := 'device';
    begin perform public.approve_sale_device(a, dev, 'Caisse'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker cannot approve a computer'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    d := public.approve_sale_device(a, dev, 'حاسوب الصندوق');
    select count(*) into n from public.sale_devices(a, dev) s where s.id = d and s.is_current and s.name = 'حاسوب الصندوق';
    names := array_append(names, 'owner approves this computer and sees it'::text); oks := array_append(oks, n = 1); details := array_append(details, n::text);
    perform set_config('request.jwt.claims', as_w, true);
    j := public.sale_location_rule(a, dev);
    perform public.sell_cart_here(a, k6, one, 0, cash, null, null, null, dev);
    perform public.collect_reservation(r2, 'cash', null, 'sql test', null, dev);
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.sale_locations where status = 'device' and device_id = d and (ticket_id = k6 or reservation_id = r2);
    names := array_append(names, 'on it, sale and collection need no position'::text);
    oks := array_append(oks, n = 2 and j ->> 'device' = 'حاسوب الصندوق'); details := array_append(details, n::text);
    select token_hash into got from private.sale_devices where id = d;
    names := array_append(names, 'the device token itself is not stored'::text); oks := array_append(oks, got <> dev and length(got) = 64); details := array_append(details, got);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    perform public.revoke_sale_device(a, d);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.sell_cart_here(a, gen_random_uuid(), one, 0, cash, null, null, null, dev); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'revoked: the position is asked again'::text); oks := array_append(oks, got = 'sale_location_required'); details := array_append(details, got);

    step := 'journal';
    perform public.report_mock_location(a, outside || '{"mock":true}');
    perform public.report_mock_location(a, outside || '{"mock":true}');
    begin perform public.sale_location_events(a); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker does not read the journal'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);
    select count(*) into n from public.sale_location_flags(a, array[k1, k2, k3, k4, k5]);
    names := array_append(names, 'worker sees the flags of his own sales (k3 and k5)'::text); oks := array_append(oks, n = 2); details := array_append(details, n::text);
    perform set_config('request.jwt.claims', as_o, true);
    select count(*), count(*) filter (where e.kind = 'mock') into n, med_q from public.sale_location_events(a) e;
    names := array_append(names, 'manager: the 2 flagged sales and one mock entry (reported twice)'::text);
    oks := array_append(oks, n = 3 and med_q = 1); details := array_append(details, format('%s rows, %s mock', n, med_q));

    step := 'others';
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.sell_cart_here(a, gen_random_uuid(), one, 0, cash, null, null, inside); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the viewer still cannot sell'::text); oks := array_append(oks, got = 'viewer_read_only'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.sell_cart_here(a, gen_random_uuid(), one, 0, cash, null, null, outside); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.sale_location_rule(a); more := 'no error'; exception when others then more := sqlerrm; end;
    names := array_append(names, 'a stranger gets not_member, never a distance'::text);
    oks := array_append(oks, got = 'not_member' and more = 'not_member'); details := array_append(details, got || ' / ' || more);
    perform set_config('request.jwt.claims', as_z, true);
    begin perform public.sale_location_events(a); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anonymous refused'::text); oks := array_append(oks, got = 'anonymous_not_allowed'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'clients have no direct access to the tables nor the private functions'::text);
    oks := array_append(oks,
      not has_table_privilege('authenticated', 'private.sale_locations', 'select')
      and not has_table_privilege('authenticated', 'private.sale_devices', 'select')
      and not has_table_privilege('authenticated', 'private.sale_location_settings', 'update')
      and not has_function_privilege('authenticated', 'private.sell_cart_located(uuid,uuid,jsonb,numeric,jsonb,numeric,timestamptz,jsonb,text)', 'execute')
      and not has_function_privilege('anon', 'public.sell_cart_here(uuid,uuid,jsonb,numeric,jsonb,numeric,timestamptz,jsonb,text)', 'execute'));
    details := array_append(details, 'privileges'::text);

    step := 'turn off';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    perform public.set_sale_location_settings(a, false, 100);
    j := public.sell_cart(a, gen_random_uuid(), one, 0, cash);
    names := array_append(names, 'turned off: sells from anywhere again'::text); oks := array_append(oks, j ->> 'ticket_id' is not null); details := array_append(details, j::text);

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'the test ran to the end'::text);
      oks := array_append(oks, false);
      details := array_append(details, format('%s %s (after: %s)', sqlstate, sqlerrm, step));
    end if;
  end;
  return query
    select n_, case when ok_ then 'نجح'::text else 'فشل'::text end, d_
    from unnest(names, oks, details) with ordinality as u(n_, ok_, d_, i) order by i;
end;
$fn$;
select * from pg_temp.test_059();
