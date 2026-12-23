-- Dawaï — test of 023_subscriptions. Paste into the SQL Editor (after 023) and run.
-- Everything it creates is rolled back (settings included); only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_023()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner of ph
  w uuid := gen_random_uuid();   -- employee of ph
  x uuid := gen_random_uuid();   -- owner of another pharmacy (ph2)
  a uuid := gen_random_uuid();   -- supervisor
  c uuid := gen_random_uuid();   -- citizen (anonymous)
  ph uuid; ph2 uuid; ph3 uuid; phd uuid;
  m uuid; r uuid; rel uuid;
  code1 text; code2 text;
  j jsonb;
  n int;
  got text;
begin
  begin
    -- ------------------------------------------------------------------ setup (postgres)
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't023.owner@dawai.test',  'authenticated', 'authenticated', false, '{"full_name":"Owner"}'),
      (w, 't023.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker"}'),
      (x, 't023.other@dawai.test',  'authenticated', 'authenticated', false, '{"full_name":"Other"}'),
      (a, 't023.admin@dawai.test',  'authenticated', 'authenticated', false, '{"full_name":"Supervisor"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    insert into private.admins (user_id) values (a);
    -- Known numbers, whatever the real settings are.
    update private.subscription_settings set price_mru = 1000, annual_price_mru = 12000, period_days = 30, trial_days = 90, reminder_days = '{7,3,1}',
      code_valid_days = 7, max_wrong_codes = 5, wrong_codes_window_minutes = 60;
    insert into public.pharmacies (name, quartier, owner_id, is_demo) values ('Test 023 demo', 'sebkha', o, true) returning id into phd;
    insert into public.medicines (name, form) values ('Test023 Medicine', 'Comprimé') returning id into m;

    -- ------------------------------------------------------------------ trial
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    ph := (public.create_pharmacy('Pharmacie Test 023', 'ksar', null, '+22222456789', null, 18.1, -15.98, null) ->> 'id')::uuid;
    j := public.my_subscription(ph);
    names := array_append(names, 'new pharmacy: 90-day trial'::text); oks := array_append(oks, j ->> 'status' = 'trial' and (j ->> 'days_left')::int = 90); details := array_append(details, coalesce(j::text, 'null'));
    names := array_append(names, 'the pharmacist gets price, period and reminders'::text); oks := array_append(oks, (j ->> 'price_mru')::numeric = 12000 and (j ->> 'period_days')::int = 30 and j -> 'reminder_days' = '[7, 3, 1]'::jsonb); details := array_append(details, coalesce(j::text, 'null'));
    perform set_config('role', 'postgres', true);
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 023 other', 'arafat', x) returning id into ph2;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (ph, w, 'worker', 'active'), (ph2, x, 'owner', 'active');
    insert into public.inventory (pharmacy_id, medicine_id, quantity) values (ph, m, 9), (phd, m, 9);
    insert into public.attendance (pharmacy_id, user_id, method) values (ph, o, 'face');
    update public.pharmacy_status set is_open = true where pharmacy_id = phd;
    select count(*) into n from public.pharmacies p where not exists (select 1 from private.subscriptions s where s.pharmacy_id = p.id);
    names := array_append(names, 'every pharmacy has a subscription row'::text); oks := array_append(oks, n = 0); details := array_append(details, ('n = ' || coalesce(n, -1))::text);

    -- ------------------------------------------------------------------ during the trial everything works
    perform set_config('role', 'anon', true); perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    select count(*) into n from public.get_medicine_stock_levels(m);  -- 025: no table read
    names := array_append(names, 'trial: citizen reads both stocks'::text); oks := array_append(oks, n = 2); details := array_append(details, ('n = ' || coalesce(n, -1))::text);
    select count(*) into n from public.get_medicine_availability(m);
    names := array_append(names, 'trial: medicine page lists both'::text); oks := array_append(oks, n = 2); details := array_append(details, ('n = ' || coalesce(n, -1))::text);
    select stock_online::text || '/' || verified::text into got from public.get_pharmacy_services() where pharmacy_id = ph;
    names := array_append(names, 'trial: stock online, badge not given by itself'::text); oks := array_append(oks, got = 'true/false'); details := array_append(details, coalesce(got, 'null'));
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text, true);
    r := (public.create_reservation(ph, m, 1, 'Aminetou', '22456789') ->> 'id')::uuid;
    names := array_append(names, 'trial: reservation accepted'::text); oks := array_append(oks, r is not null); details := array_append(details, coalesce(r::text, 'null'));

    -- ------------------------------------------------------------------ who may do what
    begin perform public.my_subscription(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'citizen cannot read a subscription'::text); oks := array_append(oks, got = 'anonymous_not_allowed'); details := array_append(details, got);
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    begin perform public.my_subscription(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'another pharmacist cannot read it'::text); oks := array_append(oks, got = 'not_member'); details := array_append(details, got);
    begin perform public.create_activation_code(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a pharmacist cannot generate a code'::text); oks := array_append(oks, got = 'not_admin'); details := array_append(details, got);
    begin perform public.admin_subscriptions(); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a pharmacist cannot list the subscriptions'::text); oks := array_append(oks, got = 'not_admin'); details := array_append(details, got);
    begin perform public.set_pharmacy_verified(ph2, true); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a pharmacist cannot give the badge'::text); oks := array_append(oks, got = 'not_admin'); details := array_append(details, got);
    begin perform public.admin_journal(); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a pharmacist cannot read the journal'::text); oks := array_append(oks, got = 'not_admin'); details := array_append(details, got);
    begin perform public.admin_activation_codes(); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a pharmacist cannot read the codes'::text); oks := array_append(oks, got = 'not_admin'); details := array_append(details, got);
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    j := public.my_subscription(ph);
    names := array_append(names, 'an employee reads the state'::text); oks := array_append(oks, j ->> 'status' = 'trial'); details := array_append(details, coalesce(j::text, 'null'));
    begin perform public.redeem_activation_code(ph, 'AAAA-BBBB-CCCC'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'an employee cannot enter a code'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);
    begin perform private.extend_subscription(ph, 999); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'private functions are closed to clients'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got);
    begin select count(*) into n from private.activation_codes; got := 'rows = ' || n; exception when others then got := sqlerrm; end;
    names := array_append(names, 'private tables are closed to clients'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got);

    -- ------------------------------------------------------------------ badge
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    perform public.set_pharmacy_verified(ph, true);
    select verified::text into got from public.get_pharmacy_services() where pharmacy_id = ph;
    names := array_append(names, 'supervisor gives the badge'::text); oks := array_append(oks, got = 'true'); details := array_append(details, coalesce(got, 'null'));
    begin perform public.create_activation_code(phd); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'no code for a demo pharmacy'::text); oks := array_append(oks, got = 'demo_pharmacy'); details := array_append(details, got);

    -- ------------------------------------------------------------------ the subscription ends
    perform set_config('role', 'postgres', true);
    update private.subscriptions set ends_at = now() - interval '1 second' where pharmacy_id = ph;
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    j := public.my_subscription(ph);
    names := array_append(names, 'after the end date: expired, without any job'::text); oks := array_append(oks, j ->> 'status' = 'expired' and (j ->> 'days_left')::int = 0); details := array_append(details, coalesce(j::text, 'null'));
    perform set_config('role', 'anon', true); perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    select count(*) into n from public.get_medicine_stock_levels(m);  -- 025: no table read
    names := array_append(names, 'ended: stock hidden, demo still there'::text); oks := array_append(oks, n = 1); details := array_append(details, ('n = ' || coalesce(n, -1))::text);
    select count(*) into n from public.get_medicine_availability(m) where pharmacy_id = ph;
    names := array_append(names, 'ended: not in the medicine page'::text); oks := array_append(oks, n = 0); details := array_append(details, ('n = ' || coalesce(n, -1))::text);
    perform set_config('role', 'postgres', true);
    update public.inventory set quantity = 0 where pharmacy_id = phd and medicine_id = m;
    perform set_config('role', 'anon', true); perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    select count(*) into n from public.search_medicines('Test023 Medicine') where available;
    names := array_append(names, 'ended: search no longer says available'::text); oks := array_append(oks, n = 0); details := array_append(details, ('n = ' || coalesce(n, -1))::text);
    select stock_online::text || '/' || verified::text into got from public.get_pharmacy_services() where pharmacy_id = ph;
    names := array_append(names, 'ended: stock offline, badge gone'::text); oks := array_append(oks, got = 'false/false'); details := array_append(details, coalesce(got, 'null'));
    select count(*) into n from public.pharmacies p join public.pharmacy_status s on s.pharmacy_id = p.id where p.id = ph and p.phone = '+22222456789' and s.is_open;
    names := array_append(names, 'ended: name, phone and open state still public'::text); oks := array_append(oks, n = 1); details := array_append(details, ('n = ' || coalesce(n, -1))::text);
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text, true);
    begin perform public.create_reservation(ph, m, 1, 'Aminetou', '22456789'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'ended: new reservation refused'::text); oks := array_append(oks, got = 'reservations_unavailable'); details := array_append(details, got);
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    select count(*) into n from public.inventory where pharmacy_id = ph;
    names := array_append(names, 'ended: the pharmacist still reads the stock'::text); oks := array_append(oks, n = 1); details := array_append(details, ('n = ' || coalesce(n, -1))::text);
    begin perform public.set_stock(ph, m, 8); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'ended (038): the stock cannot be changed any more (subscription_inactive)'::text); oks := array_append(oks, got = 'subscription_inactive'); details := array_append(details, got);
    begin perform public.accept_reservation(r); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'ended (038): a reservation cannot be handled any more'::text); oks := array_append(oks, got = 'subscription_inactive'); details := array_append(details, got);

    -- ------------------------------------------------------------------ activation code
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    j := public.create_activation_code(ph);
    code1 := j ->> 'code';
    names := array_append(names, 'supervisor generates a code XXXX-XXXX-XXXX'::text); oks := array_append(oks, code1 ~ '^([2-9A-HJKMNP-Z]{4}-){2}[2-9A-HJKMNP-Z]{4}$' and (j ->> 'days')::int = 30 and (j ->> 'price_mru')::numeric = 12000); details := array_append(details, 'format ok, code hidden here'::text);
    names := array_append(names, 'valid for 7 days'::text); oks := array_append(oks, abs(extract(epoch from (j ->> 'expires_at')::timestamptz - now() - interval '7 days')) < 2); details := array_append(details, j ->> 'expires_at');
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.activation_codes ac where ac.pharmacy_id = ph and to_jsonb(ac)::text not like '%' || code1 || '%' and to_jsonb(ac)::text not like '%' || replace(code1, '-', '') || '%' and length(ac.code_hash) = 64;
    names := array_append(names, 'only its hash is stored'::text); oks := array_append(oks, n = 1); details := array_append(details, ('n = ' || coalesce(n, -1))::text);
    select count(*) into n from private.admin_log l where to_jsonb(l)::text like '%' || code1 || '%';
    names := array_append(names, 'the code is not in the journal'::text); oks := array_append(oks, n = 0); details := array_append(details, ('n = ' || coalesce(n, -1))::text);
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    j := public.redeem_activation_code(ph2, code1);
    names := array_append(names, 'useless for another pharmacy'::text); oks := array_append(oks, j ->> 'result' = 'wrong_code'); details := array_append(details, coalesce(j::text, 'null'));
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    code2 := public.create_activation_code(ph) ->> 'code';
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    j := public.redeem_activation_code(ph, code1);
    names := array_append(names, 'a newer code cancels the one not used'::text); oks := array_append(oks, j ->> 'result' = 'code_cancelled'); details := array_append(details, coalesce(j::text, 'null'));
    j := public.redeem_activation_code(ph, lower(replace(code2, '-', ' ')));
    names := array_append(names, 'accepted in lower case, with spaces'::text); oks := array_append(oks, j ->> 'result' = 'ok' and (j ->> 'days')::int = 30); details := array_append(details, coalesce(j::text, 'null'));
    j := public.my_subscription(ph);
    names := array_append(names, 'paid for 30 days from now'::text); oks := array_append(oks, j ->> 'status' = 'paid' and (j ->> 'days_left')::int = 30); details := array_append(details, coalesce(j::text, 'null'));
    names := array_append(names, 'the badge comes back'::text); oks := array_append(oks, (j ->> 'verified')::boolean); details := array_append(details, coalesce(j::text, 'null'));
    j := public.redeem_activation_code(ph, code2);
    names := array_append(names, 'a code works once'::text); oks := array_append(oks, j ->> 'result' = 'code_used'); details := array_append(details, coalesce(j::text, 'null'));
    perform set_config('role', 'anon', true); perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    select count(*) into n from public.get_medicine_stock_levels(m) where pharmacy_id = ph;  -- 025: no table read
    names := array_append(names, 'stock online again'::text); oks := array_append(oks, n = 1); details := array_append(details, ('n = ' || coalesce(n, -1))::text);
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    code1 := public.create_activation_code(ph) ->> 'code';
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    perform public.redeem_activation_code(ph, code1); j := public.my_subscription(ph);
    names := array_append(names, 'paying early adds to the remaining days'::text); oks := array_append(oks, (j ->> 'days_left')::int = 60); details := array_append(details, coalesce(j::text, 'null'));
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    code1 := public.create_activation_code(ph) ->> 'code';
    perform set_config('role', 'postgres', true);
    update private.activation_codes set expires_at = now() - interval '1 second' where pharmacy_id = ph and used_at is null and cancelled_at is null;
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    j := public.redeem_activation_code(ph, code1);
    names := array_append(names, 'a code past its date is refused'::text); oks := array_append(oks, j ->> 'result' = 'code_expired'); details := array_append(details, coalesce(j::text, 'null'));

    -- ------------------------------------------------------------------ wrong attempts
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    code1 := public.create_activation_code(ph) ->> 'code';
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    for i in 1..5 loop j := public.redeem_activation_code(ph, 'WRNG-WRNG-WRN' || i); end loop;
    names := array_append(names, '5th wrong code: no attempt left'::text); oks := array_append(oks, j ->> 'result' = 'wrong_code' and (j ->> 'attempts_left')::int = 0); details := array_append(details, coalesce(j::text, 'null'));
    j := public.redeem_activation_code(ph, code1);
    names := array_append(names, 'then even the right code waits'::text); oks := array_append(oks, j ->> 'result' = 'too_many_attempts' and (j ->> 'retry_at')::timestamptz > now()); details := array_append(details, coalesce(j::text, 'null'));
    perform set_config('role', 'postgres', true);
    update private.wrong_activation_codes set tried_at = now() - interval '61 minutes' where pharmacy_id = ph;
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    j := public.redeem_activation_code(ph, code1);
    names := array_append(names, 'after an hour it works'::text); oks := array_append(oks, j ->> 'result' = 'ok'); details := array_append(details, coalesce(j::text, 'null'));

    -- ------------------------------------------------------------------ supervisor lists and journal
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    j := public.admin_subscriptions();
    select count(*) into n from jsonb_array_elements(j -> 'pharmacies') e where (e ->> 'pharmacy_id')::uuid in (ph, phd) and e ->> 'status' = 'paid' and e ->> 'owner_email' = 't023.owner@dawai.test';
    names := array_append(names, 'list: the real pharmacy, not the demo one'::text); oks := array_append(oks, n = 1); details := array_append(details, ('n = ' || coalesce(n, -1))::text);
    select string_agg(e ->> 'status', ',' order by (e ->> 'number')::int) into got from jsonb_array_elements(public.admin_activation_codes(200)) e where e ->> 'pharmacy_name' = 'Pharmacie Test 023';
    names := array_append(names, 'list of codes: state of each'::text); oks := array_append(oks, got = 'cancelled,used,used,expired,used'); details := array_append(details, coalesce(got, 'null'));
    select string_agg(e ->> 'action', ',' order by (e ->> 'id')::int) into got from jsonb_array_elements(public.admin_journal(200)) e where e ->> 'admin_name' = 'Supervisor' and e ->> 'at' is not null and e ->> 'target' = 'Pharmacie Test 023';
    names := array_append(names, 'journal: who, what, when'::text); oks := array_append(oks, got = 'pharmacy_verified,code_created,code_created,code_created,code_created,code_created'); details := array_append(details, coalesce(got, 'null'));
    rel := public.start_registry_release('Test 023 edition', current_date, 'x.csv', 1);
    perform public.delete_registry_draft(rel);
    select string_agg(e ->> 'action', ',' order by (e ->> 'id')::int) into got from jsonb_array_elements(public.admin_journal(200)) e where e ->> 'target' = 'Test 023 edition';
    names := array_append(names, 'journal: registry actions too'::text); oks := array_append(oks, got = 'registry_uploaded,registry_deleted'); details := array_append(details, coalesce(got, 'null'));
    perform public.set_pharmacy_verified(ph, false);
    select verified::text into got from public.get_pharmacy_services() where pharmacy_id = ph;
    names := array_append(names, 'supervisor takes the badge back'::text); oks := array_append(oks, got = 'false'); details := array_append(details, coalesce(got, 'null'));

    -- ------------------------------------------------------------------ one place for the numbers
    perform set_config('role', 'postgres', true);
    update private.subscription_settings set trial_days = 10;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 023 later', 'ksar', x) returning id into ph3;
    select round(extract(epoch from ends_at - now()) / 86400)::int into n from private.subscriptions where pharmacy_id = ph3;
    names := array_append(names, 'changing the trial in the settings is enough'::text); oks := array_append(oks, n = 10); details := array_append(details, ('n = ' || coalesce(n, -1))::text);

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

select * from pg_temp.test_023();
