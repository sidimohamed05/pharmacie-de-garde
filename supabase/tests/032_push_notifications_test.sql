-- Dawaï — test of 032_push_notifications. Paste into the SQL Editor (after 032) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_032()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner of ph (has a device)
  w uuid := gen_random_uuid();   -- active worker of ph (has a device)
  w2 uuid := gen_random_uuid();  -- active worker of ph, no device
  q uuid := gen_random_uuid();   -- asks to join ph (pending, has a device)
  x uuid := gen_random_uuid();   -- owner of another pharmacy
  c uuid := gen_random_uuid();   -- anonymous citizen (has a device)
  c2 uuid := gen_random_uuid();  -- anonymous citizen, no device
  as_o text; as_w text; as_q text; as_x text; as_c text; as_none text;
  ph uuid; ph2 uuid; m uuid; r1 uuid; r2 uuid;
  tk text := 'fcm-token-owner-0000000000000000000000';
  j jsonb;
  n int;
  got text;
  ids bigint[];
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't032.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 032"}'),
      (w, 't032.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 032"}'),
      (w2, 't032.worker2@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker2 032"}'),
      (q, 't032.asks@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Asks 032"}'),
      (x, 't032.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 032"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}'),
      (c2, null, 'authenticated', 'authenticated', true, '{}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 032', 'ksar', o) returning id into ph;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 032 other', 'arafat', x) returning id into ph2;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (ph, o, 'owner', 'active'), (ph, w, 'worker', 'active'), (ph, w2, 'worker', 'active'), (ph, q, 'worker', 'pending'),
      (ph2, x, 'owner', 'active');
    insert into public.medicines (name, form) values ('Test032 Doliprane 1000', 'cp') returning id into m;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_q := json_build_object('sub', q, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text;
    as_none := json_build_object('role', 'authenticated')::text;

    -- ------------------------------------------------------------------ closed to clients
    got := has_table_privilege('authenticated', 'private.push_tokens', 'select')::text || ' '
        || has_table_privilege('authenticated', 'public.push_outbox', 'select')::text || ' '
        || has_table_privilege('authenticated', 'public.push_outbox', 'insert')::text || ' '
        || has_table_privilege('anon', 'public.push_outbox', 'select')::text || ' '
        || has_function_privilege('authenticated', 'public.push_claim(integer)', 'execute')::text || ' '
        || has_function_privilege('authenticated', 'public.push_done(jsonb, text[])', 'execute')::text || ' '
        || has_function_privilege('service_role', 'public.push_claim(integer)', 'execute')::text || ' '
        || (select relrowsecurity::text from pg_class where oid = 'public.push_outbox'::regclass);
    names := array_append(names, 'devices and outbox closed to clients; claim/done for the service role only; RLS on'::text);
    oks := array_append(oks, got = 'false false false false false false true true'); details := array_append(details, got);

    -- ------------------------------------------------------------------ devices
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true); perform public.register_push_token(tk, 'fr');
    perform set_config('request.jwt.claims', as_w, true); perform public.register_push_token('fcm-token-worker-000000000000000000000', 'ar');
    perform set_config('request.jwt.claims', as_q, true); perform public.register_push_token('fcm-token-asks-00000000000000000000000', 'ar');
    perform set_config('request.jwt.claims', as_c, true); perform public.register_push_token('fcm-token-citizen-00000000000000000000', 'xx');
    begin perform public.register_push_token('short', 'ar'); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_none, true);
    begin perform public.register_push_token('fcm-token-nobody-000000000000000000000', 'ar'); got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.push_tokens where user_id in (o, w, q, c);
    names := array_append(names, 'register: pharmacist and anonymous citizen; short token, no account refused'::text);
    oks := array_append(oks, n = 4 and got = 'invalid_token / not_authenticated'
                             and (select lang from private.push_tokens where token = tk) = 'fr'
                             and (select lang from private.push_tokens where user_id = c) = 'ar');
    details := array_append(details, ('devices ' || n || ' | ' || got)::text);

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_x, true);
    for k in 1..7 loop
      perform public.register_push_token('fcm-token-other-' || lpad(k::text, 24, '0'), 'ar');
      perform set_config('role', 'postgres', true);
      update private.push_tokens set seen_at = now() - make_interval(secs => 10 - k) where token = 'fcm-token-other-' || lpad(k::text, 24, '0');
      perform set_config('role', 'authenticated', true);
    end loop;
    perform public.register_push_token('fcm-token-worker-000000000000000000000', 'ar');  -- this device changes account
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.push_tokens where user_id = x;
    select string_agg(right(token, 1), ',' order by token) into got from private.push_tokens where user_id = x and token like 'fcm-token-other-%';
    names := array_append(names, 'at most 5 devices per account (the newest kept); a device follows the last account'::text);
    oks := array_append(oks, n = 5 and got = '4,5,6,7' and (select user_id from private.push_tokens where token = 'fcm-token-worker-000000000000000000000') = x);
    details := array_append(details, ('devices of x ' || n || ' | kept ' || coalesce(got, 'null'))::text);
    -- give the worker its device back
    update private.push_tokens set user_id = w where token = 'fcm-token-worker-000000000000000000000';

    -- ------------------------------------------------------------------ new reservation -> members with a device
    insert into public.reservations (code, pharmacy_id, medicine_id, quantity, user_id, customer_name, customer_phone)
    values ('DW-T321', ph, m, 2, c, 'Citoyen 032', '+22222000032') returning id into r1;
    select string_agg(case user_id when o then 'owner' when w then 'worker' when w2 then 'worker2' when q then 'asks' else 'other' end, ',' order by user_id = o desc)
    into got from public.push_outbox where kind = 'reservation_new' and args ->> 'reservation_id' = r1::text;
    select args into j from public.push_outbox where kind = 'reservation_new' and user_id = o and args ->> 'reservation_id' = r1::text;
    names := array_append(names, 'new reservation: queued for active members with a device only (not the one without, not a request)'::text);
    oks := array_append(oks, got = 'owner,worker' and j ->> 'code' = 'DW-T321' and j ->> 'medicine' = 'Test032 Doliprane 1000' and (j ->> 'quantity')::int = 2);
    details := array_append(details, (coalesce(got, 'null') || ' | ' || coalesce(j::text, 'null'))::text);

    -- ------------------------------------------------------------------ answer -> the citizen
    update public.reservations set status = 'accepted', accepted_at = now(), expires_at = now() + interval '2 hours', handled_by = o where id = r1;
    select args into j from public.push_outbox where user_id = c and kind = 'reservation_accepted';
    insert into public.reservations (code, pharmacy_id, medicine_id, quantity, user_id, customer_name, customer_phone)
    values ('DW-T322', ph, m, 1, c2, 'Citoyen2 032', '+22222000033') returning id into r2;
    update public.reservations set status = 'rejected', rejected_at = now(), reject_reason = 'Rupture de stock', handled_by = o where id = r2;
    select count(*) into n from public.push_outbox where user_id = c2;
    names := array_append(names, 'accepted: the citizen is told (pharmacy, code, until); a citizen without device: nothing queued'::text);
    oks := array_append(oks, j ->> 'pharmacy' = 'Test 032' and j ->> 'code' = 'DW-T321' and j ->> 'expires_at' is not null and n = 0);
    details := array_append(details, (coalesce(j::text, 'null') || ' | c2 rows ' || n)::text);

    update private.push_tokens set user_id = c2 where user_id = c;   -- now c2 has the device
    update public.reservations set status = 'collected', collected_at = now() where id = r1;  -- not an answer: nothing
    insert into public.reservations (code, pharmacy_id, medicine_id, quantity, user_id, customer_name, customer_phone)
    values ('DW-T323', ph, m, 1, c2, 'Citoyen2 032', '+22222000033') returning id into r2;
    update public.reservations set status = 'rejected', rejected_at = now(), reject_reason = 'Rupture de stock', handled_by = o where id = r2;
    select string_agg(kind || ':' || coalesce(args ->> 'reason', '-'), ',') into got from public.push_outbox where user_id in (c, c2) and kind <> 'reservation_new';
    names := array_append(names, 'rejected: the citizen is told with the reason; collected: nothing'::text);
    oks := array_append(oks, got = 'reservation_accepted:-,reservation_rejected:Rupture de stock'); details := array_append(details, coalesce(got, 'null'));

    -- ------------------------------------------------------------------ subscription reminder (owner, 3 days, once)
    update private.subscriptions set ends_at = now() + interval '2 days 12 hours' where pharmacy_id = ph;
    update private.subscriptions set ends_at = now() + interval '10 days' where pharmacy_id = ph2;
    n := private.queue_subscription_reminders();
    got := n::text || ' ' || private.queue_subscription_reminders()::text;
    select args into j from public.push_outbox where user_id = o and kind = 'subscription_ending';
    names := array_append(names, 'reminder 3 days before the end: the owner, once per end date'::text);
    oks := array_append(oks, split_part(got, ' ', 2) = '0' and n >= 1 and j ->> 'pharmacy' = 'Test 032' and (j ->> 'days')::int = 3);
    details := array_append(details, (got || ' | ' || coalesce(j::text, 'null'))::text);

    -- ------------------------------------------------------------------ send-push: claim, report
    perform set_config('role', 'service_role', true);
    j := public.push_claim(500);
    perform set_config('role', 'postgres', true);
    select count(*) into n from jsonb_array_elements(j) e
    where (e ->> 'id')::bigint in (select id from public.push_outbox where user_id in (o, w, c, c2));
    select e -> 'devices' -> 0 ->> 'lang' into got from jsonb_array_elements(j) e
    where (e ->> 'id')::bigint = (select id from public.push_outbox where user_id = o and kind = 'reservation_new' and args ->> 'reservation_id' = r1::text);
    names := array_append(names, 'push_claim: every waiting row with its devices and their language'::text);
    -- owner: 3 new + reminder, worker: 3 new, citizens: 2
    oks := array_append(oks, n = 9 and got = 'fr'); details := array_append(details, ('rows ' || n || ' | lang ' || coalesce(got, 'null'))::text);

    select array_agg(id) into ids from public.push_outbox where user_id in (o, w, c, c2);
    j := (select jsonb_agg(jsonb_build_object('id', id, 'ok', user_id <> w, 'error', case when user_id = w then 'UNREGISTERED' end))
          from public.push_outbox where user_id in (o, w, c, c2));
    perform set_config('role', 'service_role', true);
    select count(*) into n from jsonb_array_elements(public.push_claim(500)) e where (e ->> 'id')::bigint = any (ids);
    perform public.push_done(j, array['fcm-token-worker-000000000000000000000']);
    perform set_config('role', 'postgres', true);
    select count(*) filter (where sent_at is not null)::text || ' ' || count(*) filter (where sent_at is null and last_error = 'UNREGISTERED')::text
    into got from public.push_outbox where user_id in (o, w, c, c2);
    names := array_append(names, 'taken rows are not taken twice; push_done marks sent / error, forgets a dead device'::text);
    oks := array_append(oks, n = 0 and got = '6 3' and not exists (select 1 from private.push_tokens where user_id = w));
    details := array_append(details, ('claimed again ' || n || ' | sent/err ' || got)::text);

    -- ------------------------------------------------------------------ sign-out, clients refused
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_x, true); perform public.unregister_push_token(tk);   -- not x's device: kept
    perform set_config('request.jwt.claims', as_o, true); perform public.unregister_push_token(tk);
    begin perform public.push_claim(10); got := 'no error'; exception when others then got := sqlstate; end;
    begin perform count(*) from public.push_outbox; got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlstate; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'unregister: only one''s own device; clients cannot claim nor read the outbox'::text);
    oks := array_append(oks, not exists (select 1 from private.push_tokens where token = tk) and got = '42501 / 42501'); details := array_append(details, got);

    delete from auth.users where id = c2;
    select count(*) into n from public.push_outbox where user_id = c2;
    names := array_append(names, 'account deleted: its devices and notifications deleted'::text);
    oks := array_append(oks, n = 0 and not exists (select 1 from private.push_tokens where user_id = c2)); details := array_append(details, ('rows ' || n)::text);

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

select * from pg_temp.test_032();
