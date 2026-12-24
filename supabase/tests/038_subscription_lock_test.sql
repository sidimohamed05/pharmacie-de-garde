-- Dawaï — test of 038_subscription_lock. Paste into the SQL Editor (after 038) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).

-- Calls the paid functions as the signed-in user and returns what each one answered (or 'ok').
create or replace function pg_temp.probe(ph uuid, med uuid, res uuid)
returns text
language plpgsql
as $p$
declare
  out text := '';
  d date := current_date;
begin
  begin perform public.set_stock(ph, med, 5, 100); out := out || 'ok,'; exception when others then out := out || sqlerrm || ','; end;
  begin perform public.sell_medicine(ph, null, 1, med); out := out || 'ok,'; exception when others then out := out || sqlerrm || ','; end;
  begin perform public.pharmacy_stats(ph, d - 1, d); out := out || 'ok,'; exception when others then out := out || sqlerrm || ','; end;
  begin perform public.invite_by_phone(ph, '33000001'); out := out || 'ok,'; exception when others then out := out || sqlerrm || ','; end;
  begin perform public.present_count(ph); out := out || 'ok,'; exception when others then out := out || sqlerrm || ','; end;
  begin perform public.expiring_batches(ph, 3); out := out || 'ok,'; exception when others then out := out || sqlerrm || ','; end;
  begin perform public.get_join_code(ph); out := out || 'ok,'; exception when others then out := out || sqlerrm || ','; end;
  begin perform public.accept_reservation(res); out := out || 'ok,'; exception when others then out := out || sqlerrm || ','; end;
  begin perform public.adjust_stock(ph, med, 1); out := out || 'ok,'; exception when others then out := out || sqlerrm || ','; end;
  begin perform public.former_members(ph); out := out || 'ok,'; exception when others then out := out || sqlerrm || ','; end;
  return out;
end;
$p$;

create or replace function pg_temp.test_038()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner of A and B
  w uuid := gen_random_uuid();   -- worker of A
  v uuid := gen_random_uuid();   -- viewer of A
  x uuid := gen_random_uuid();   -- owner of C
  c uuid := gen_random_uuid();   -- citizen
  adm uuid := gen_random_uuid(); -- supervisor
  as_o text; as_w text; as_v text; as_x text; as_c text; as_adm text;
  a uuid; b uuid; cc uuid; dem uuid;
  med uuid; res uuid; res_b uuid;
  j jsonb; j2 jsonb;
  n int; n2 int;
  got text;
  st text;
  states text[] := array['none', 'expired', 'suspended', 'trial', 'active', 'grace', 'trial_ended'];
  v_trial int; v_grace int;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't038.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 038"}'),
      (w, 't038.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 038"}'),
      (v, 't038.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 038","account_kind":"viewer"}'),
      (x, 't038.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 038"}'),
      (adm, 't038.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Admin 038"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    insert into private.admins (user_id) values (adm);

    -- ------------------------------------------------------------------ A. defaults: free sign-up
    select trial_days, grace_days into v_trial, v_grace from private.subscription_settings;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 038 A', 'ksar', o) returning id into a;
    names := array_append(names, 'defaults: automatic trial 0 days, grace 7 days; a new pharmacy has no subscription'::text);
    oks := array_append(oks, v_trial = 0 and v_grace = 7 and private.pharmacy_state(a) = 'none' and not private.pharmacy_has_paid_access(a));
    details := array_append(details, v_trial || ' / ' || v_grace || ' / ' || private.pharmacy_state(a));

    update private.subscription_settings set trial_days = 14;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 038 auto trial', 'ksar', x) returning id into cc;
    names := array_append(names, 'setting trial_days = 14: a new pharmacy starts in trial'::text);
    oks := array_append(oks, private.pharmacy_state(cc) = 'trial' and private.pharmacy_has_paid_access(cc)); details := array_append(details, private.pharmacy_state(cc));
    update private.subscription_settings set trial_days = 0;
    delete from public.pharmacies where id = cc;

    insert into public.pharmacies (name, quartier, owner_id) values ('Test 038 B', 'arafat', o) returning id into b;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 038 C', 'riyad', x) returning id into cc;
    insert into public.pharmacies (name, quartier, owner_id, is_demo) values ('Test 038 demo', 'riyad', x, true) returning id into dem;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, w, 'worker', 'active'), (b, o, 'owner', 'active'), (cc, x, 'owner', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'admin');
    insert into public.medicines (name, form) values ('Test038 Med', 'tab') returning id into med;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, med, 10, 100), (b, med, 10, 100), (cc, med, 10, 100);
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days' where pharmacy_id in (a, b, cc);   -- a reservation needs a pharmacy that is online
    insert into public.reservations (code, pharmacy_id, medicine_id, quantity, user_id, customer_name, customer_phone, status, expires_at)
      values (private.new_reservation_code(), a, med, 1, c, 'Citizen', '+22222000009', 'pending', now() + interval '1 day') returning id into res;
    insert into public.reservations (code, pharmacy_id, medicine_id, quantity, user_id, customer_name, customer_phone, status, expires_at)
      values (private.new_reservation_code(), b, med, 1, c, 'Citizen B', '+22222000009', 'pending', now() + interval '1 day') returning id into res_b;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text;
    as_adm := json_build_object('sub', adm, 'role', 'authenticated', 'is_anonymous', false, 'aal', 'aal1')::text;
    update public.pharmacy_status set is_open = true where pharmacy_id = a;

    -- ------------------------------------------------------------------ B. every paid function in every state
    foreach st in array states loop
      perform set_config('role', 'postgres', true);
      update private.subscriptions set suspended_at = null, suspended_reason = null where pharmacy_id = a;
      if st = 'none' then update private.subscriptions set plan = 'none', ends_at = now() where pharmacy_id = a;
      elsif st = 'expired' then update private.subscriptions set plan = 'paid', ends_at = now() - interval '20 days' where pharmacy_id = a;
      elsif st = 'suspended' then update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = now(), suspended_reason = 'test' where pharmacy_id = a;
      elsif st = 'trial' then update private.subscriptions set plan = 'trial', ends_at = now() + interval '10 days' where pharmacy_id = a;
      elsif st = 'active' then update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days' where pharmacy_id = a;
      elsif st = 'grace' then update private.subscriptions set plan = 'paid', ends_at = now() - interval '3 days' where pharmacy_id = a;
      elsif st = 'trial_ended' then update private.subscriptions set plan = 'trial', ends_at = now() - interval '1 day' where pharmacy_id = a;
      end if;
      update public.reservations set status = 'pending' where id = res;
      perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
      got := pg_temp.probe(a, med, res);
      names := array_append(names, ('state ' || st || ': ' || case when st in ('trial', 'active', 'grace') then 'all 10 paid functions accepted' else 'all 10 paid functions refused (subscription_inactive)' end)::text);
      if st in ('trial', 'active', 'grace') then
        oks := array_append(oks, got !~ 'subscription_inactive|not_owner|not_member|viewer_read_only');
      else
        oks := array_append(oks, got = 'subscription_inactive,subscription_inactive,subscription_inactive,subscription_inactive,subscription_inactive,subscription_inactive,subscription_inactive,subscription_inactive,subscription_inactive,subscription_inactive,');
      end if;
      details := array_append(details, got);
    end loop;

    -- ------------------------------------------------------------------ C. per pharmacy
    perform set_config('role', 'postgres', true);
    update public.inventory set quantity = 10 where pharmacy_id = a;
    update private.subscriptions set plan = 'paid', ends_at = now() - interval '20 days' where pharmacy_id = a;      -- A expired
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days' where pharmacy_id = b;     -- B active
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    got := pg_temp.probe(b, med, res_b);
    j := public.my_pharmacies();
    names := array_append(names, 'one owner, two pharmacies: A expired does not lock B (active)'::text);
    oks := array_append(oks, (j -> 0 ->> 'pharmacy_id') is not null
                             and exists (select 1 from jsonb_array_elements(j) e where e ->> 'pharmacy_id' = a::text and e ->> 'state' = 'expired' and e ->> 'has_access' = 'false')
                             and exists (select 1 from jsonb_array_elements(j) e where e ->> 'pharmacy_id' = b::text and e ->> 'state' = 'active' and e ->> 'has_access' = 'true')
                             and position('subscription_inactive' in got) = 0);
    details := array_append(details, got);

    -- ------------------------------------------------------------------ D. data stays, owner exports, others do not
    select count(*) into n from public.inventory where pharmacy_id = a;
    begin perform public.pharmacy_catalog(a); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.stock_expiry_summary(a); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.pharmacy_sales(a, current_date - 30, current_date); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.team_phones(a); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('request.jwt.claims', as_w, true);
    select count(*) into n2 from public.inventory where pharmacy_id = a;
    begin perform public.pharmacy_catalog(a); got := got || ' // ' || 'ok'; exception when others then got := got || ' // ' || sqlerrm; end;
    names := array_append(names, 'expired: nothing deleted; the owner reads stock, batches, sales, team to export; a worker reads nothing'::text);
    oks := array_append(oks, n = 1 and n2 = 0 and got = 'ok / ok / ok / ok // subscription_inactive');
    details := array_append(details, n || ' / ' || n2 || ' / ' || got);

    perform set_config('role', 'postgres', true);
    select quantity into n from public.inventory where pharmacy_id = a and medicine_id = med;
    names := array_append(names, 'expired: the quantity is kept exactly (10)'::text);
    oks := array_append(oks, n = 10); details := array_append(details, n::text);

    -- ------------------------------------------------------------------ E. amounts only for the owner of that pharmacy
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true); j := public.my_subscription(a);
    perform set_config('request.jwt.claims', as_w, true); j2 := public.my_subscription(a);
    got := (j2 ->> 'state') || ' / ' || coalesce(j2 ->> 'price_mru', 'null');
    perform set_config('request.jwt.claims', as_v, true);
    names := array_append(names, 'my_subscription: the amount is for the owner only (worker and viewer: no amount)'::text);
    oks := array_append(oks, (j ->> 'price_mru')::numeric > 0 and (j2 -> 'price_mru') = 'null'::jsonb
                             and (public.my_subscription(a) -> 'price_mru') = 'null'::jsonb);
    details := array_append(details, (j ->> 'price_mru') || ' / ' || got);

    perform set_config('role', 'postgres', true);
    update private.subscriptions set suspended_at = now(), suspended_reason = 'unpaid invoice' where pharmacy_id = a;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true); j := public.my_subscription(a);
    perform set_config('request.jwt.claims', as_w, true); j2 := public.my_subscription(a);
    names := array_append(names, 'suspended: the owner sees the reason; a member sees the state without reason or amount'::text);
    oks := array_append(oks, j ->> 'state' = 'suspended' and j ->> 'suspended_reason' = 'unpaid invoice'
                             and j2 ->> 'state' = 'suspended' and (j2 -> 'suspended_reason') = 'null'::jsonb and (j2 -> 'price_mru') = 'null'::jsonb
                             and (j2 ->> 'has_access') = 'false');
    details := array_append(details, j::text);

    -- ------------------------------------------------------------------ F. citizens: basic information only
    perform set_config('role', 'postgres', true);
    update private.subscriptions set suspended_at = null, plan = 'none', ends_at = now() where pharmacy_id = a;
    perform set_config('role', 'anon', true); perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    select count(*) into n from public.pharmacies where id = a and phone is null or id = a;
    select count(*) into n2 from public.pharmacy_status where pharmacy_id = a;
    names := array_append(names, 'no subscription: the pharmacy is listed with its basic information and status'::text);
    oks := array_append(oks, n = 1 and n2 = 1); details := array_append(details, n || ' / ' || n2);

    select count(*) into n from public.get_medicine_availability(med) e where e.pharmacy_id = a;
    select count(*) into n2 from public.get_pharmacy_services() s where s.pharmacy_id = a and s.stock_online;
    names := array_append(names, 'no subscription: the pharmacy''s medicines are not in the citizen search, stock_online = false'::text);
    oks := array_append(oks, n = 0 and n2 = 0); details := array_append(details, n || ' / ' || n2);

    perform set_config('role', 'postgres', true);
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '30 days' where pharmacy_id = a;
    perform set_config('role', 'anon', true);
    select count(*) into n2 from public.get_pharmacy_services() s where s.pharmacy_id = a and s.stock_online;
    names := array_append(names, 'active: stock_online = true again, data back as it was'::text);
    oks := array_append(oks, n2 = 1); details := array_append(details, n2::text);

    perform set_config('role', 'postgres', true);
    select count(*) into n2 from public.get_pharmacy_services() s where s.pharmacy_id = dem and s.stock_online;
    names := array_append(names, 'demo pharmacy: always open'::text);
    oks := array_append(oks, n2 = 1); details := array_append(details, n2::text);

    -- ------------------------------------------------------------------ G. test pharmacy: never shown to citizens
    update private.subscriptions set is_test = true where pharmacy_id = a;
    perform set_config('role', 'anon', true); perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    select count(*) into n from public.pharmacies where id = a;
    select count(*) into n2 from public.pharmacy_status where pharmacy_id = a;
    names := array_append(names, 'test pharmacy: invisible to a citizen (list and status)'::text);
    oks := array_append(oks, n = 0 and n2 = 0); details := array_append(details, n || ' / ' || n2);
    select count(*) into n from public.get_medicine_availability(med) e where e.pharmacy_id = a;
    select count(*) into n2 from public.get_pharmacy_hours(a);
    names := array_append(names, 'test pharmacy: not in availability nor opening hours'::text);
    oks := array_append(oks, n = 0 and n2 = 0); details := array_append(details, n || ' / ' || n2);
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_w, true);
    select count(*) into n from public.pharmacies where id = a;
    perform set_config('request.jwt.claims', as_adm, true);
    select count(*) into n2 from public.pharmacies where id = a;
    names := array_append(names, 'test pharmacy: its members see it; the supervisor sees it too'::text);
    oks := array_append(oks, n = 1 and n2 = 1); details := array_append(details, n || ' / ' || n2);

    -- ------------------------------------------------------------------ H. closed to clients
    names := array_append(names, 'private helpers: never callable by anon'::text);
    oks := array_append(oks, not has_function_privilege('anon', 'private.pharmacy_has_paid_access(uuid)', 'execute')
                             and not has_function_privilege('anon', 'private.assert_paid_owner(uuid)', 'execute')
                             and not has_table_privilege('authenticated', 'private.subscriptions', 'select'));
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

select * from pg_temp.test_038();
