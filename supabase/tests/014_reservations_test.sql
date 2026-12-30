-- Dawaï — test of 014_reservations. Paste into the SQL Editor (after 014) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_014()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner of ph (and of the demo pharmacy)
  w uuid := gen_random_uuid();   -- active worker of ph
  x uuid := gen_random_uuid();   -- owner of another pharmacy (ph2)
  c1 uuid := gen_random_uuid();  -- citizen 1 (anonymous)
  c2 uuid := gen_random_uuid();  -- citizen 2 (anonymous)
  ph uuid; ph2 uuid; phd uuid;   -- open pharmacy, closed pharmacy, demo pharmacy
  m uuid; m2 uuid;               -- medicine in stock, medicine at 0
  r1 uuid; r2 uuid; r3 uuid; r4 uuid; r5 uuid;
  j jsonb;
  n int;
  got text;
  ts timestamptz;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    -- ------------------------------------------------------------------ setup (postgres)
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o,  't014.owner@dawai.test',  'authenticated', 'authenticated', false, '{"full_name":"Owner"}'),
      (w,  't014.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker"}'),
      (x,  't014.other@dawai.test',  'authenticated', 'authenticated', false, '{"full_name":"Other"}'),
      (c1, null, 'authenticated', 'authenticated', true, '{}'),
      (c2, null, 'authenticated', 'authenticated', true, '{}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 014 open', 'ksar', o) returning id into ph;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 014 closed', 'arafat', x) returning id into ph2;
    insert into public.pharmacies (name, quartier, owner_id, is_demo) values ('Test 014 demo', 'sebkha', o, true) returning id into phd;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (ph, o, 'owner', 'active'), (ph, w, 'worker', 'active'), (ph2, x, 'owner', 'active');
    insert into public.medicines (name, form) values ('Test014 In stock', 'Comprimé') returning id into m;
    insert into public.medicines (name, form) values ('Test014 Empty', 'Sirop') returning id into m2;
    insert into public.inventory (pharmacy_id, medicine_id, quantity) values
      (ph, m, 5), (ph, m2, 0), (ph2, m, 5), (phd, m, 5);
    insert into public.attendance (pharmacy_id, user_id, method) values (ph, o, 'face');  -- ph opens
    update public.pharmacy_status set is_open = true where pharmacy_id = phd;            -- demo "open"

    -- ------------------------------------------------------------------ citizen 1 creates
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', c1, 'role', 'authenticated', 'is_anonymous', true)::text, true);

    begin perform public.create_reservation(ph2, m, 1, 'Aminetou', '22456789'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'closed pharmacy refused'::text); oks := array_append(oks, got = 'pharmacy_closed'); details := array_append(details, got);

    begin perform public.create_reservation(ph, m2, 1, 'Aminetou', '22456789'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'medicine at 0 refused'::text); oks := array_append(oks, got = 'out_of_stock'); details := array_append(details, got);

    begin perform public.create_reservation(phd, m, 1, 'Aminetou', '22456789'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'demo pharmacy refused'::text); oks := array_append(oks, got = 'demo_pharmacy'); details := array_append(details, got);

    begin perform public.create_reservation(ph, m, 1, 'Aminetou', '+22212345'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'bad phone refused'::text); oks := array_append(oks, got = 'invalid_phone'); details := array_append(details, got);

    begin perform public.create_reservation(ph, m, 4, 'Aminetou', '22456789'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'quantity 4 refused'::text); oks := array_append(oks, got = 'invalid_quantity'); details := array_append(details, got);

    begin perform public.create_reservation(ph, m, 1, '   ', '22456789'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'empty name refused'::text); oks := array_append(oks, got = 'invalid_name'); details := array_append(details, got);

    j := public.create_reservation(ph, m, 2, '  Aminetou  Sidi ', '22 45 67 89', 'Je passe vers 22h');
    r1 := (j ->> 'id')::uuid;
    names := array_append(names, 'reservation 1 created, code DW-XXXX'::text);
    oks := array_append(oks, j ->> 'code' ~ '^DW-[2-9A-HJKMNP-Z]{4}$'); details := array_append(details, j::text);

    select customer_name || ' / ' || customer_phone || ' / ' || status into got from public.reservations where id = r1;
    names := array_append(names, 'name cleaned, phone +222, pending'::text);
    oks := array_append(oks, got = 'Aminetou Sidi / +22222456789 / pending'); details := array_append(details, coalesce(got, 'absent'));

    r2 := (public.create_reservation(ph, m, 1, 'Aminetou', '22456789') ->> 'id')::uuid;
    begin perform public.create_reservation(ph, m, 1, 'Aminetou', '22456789'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, '3rd active reservation refused'::text); oks := array_append(oks, got = 'too_many_active'); details := array_append(details, got);

    select count(*) into n from public.reservations;
    names := array_append(names, 'citizen 1 sees own 2'::text); oks := array_append(oks, n = 2); details := array_append(details, ('rows = ' || n)::text);

    begin perform public.accept_reservation(r1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'citizen cannot accept'::text); oks := array_append(oks, got in ('anonymous_not_allowed', 'not_member')); details := array_append(details, got);

    begin insert into public.reservations (code, pharmacy_id, medicine_id, quantity, user_id, customer_name, customer_phone)
      values ('DW-TEST', ph, m, 1, c1, 'Hack', '+22222456789'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'direct insert refused'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got);

    -- ------------------------------------------------------------------ others cannot see
    perform set_config('request.jwt.claims', json_build_object('sub', c2, 'role', 'authenticated', 'is_anonymous', true)::text, true);
    select count(*) into n from public.reservations;
    names := array_append(names, 'citizen 2 sees none of them'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows = ' || n)::text);

    begin perform public.cancel_reservation(r1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'citizen 2 cannot cancel it'::text); oks := array_append(oks, got = 'not_found'); details := array_append(details, got);

    perform set_config('request.jwt.claims', json_build_object('sub', x, 'role', 'authenticated')::text, true);
    select count(*) into n from public.reservation_details;
    names := array_append(names, 'other pharmacy sees none (view too)'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows = ' || n)::text);

    begin perform public.accept_reservation(r1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'other pharmacy cannot accept'::text); oks := array_append(oks, got = 'not_member'); details := array_append(details, got);

    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    begin select count(*) into n from public.reservations; got := 'rows = ' || n; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anon cannot read'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got);

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', w, 'role', 'authenticated')::text, true);
    select count(*) into n from public.reservation_details where customer_phone = '+22222456789';
    names := array_append(names, 'worker sees both, with phone'::text); oks := array_append(oks, n = 2); details := array_append(details, ('rows = ' || n)::text);

    -- ------------------------------------------------------------------ cancel frees a slot
    perform set_config('request.jwt.claims', json_build_object('sub', c1, 'role', 'authenticated', 'is_anonymous', true)::text, true);
    perform public.cancel_reservation(r2);
    select status into got from public.reservations where id = r2;
    names := array_append(names, 'citizen cancels reservation 2'::text); oks := array_append(oks, got = 'cancelled'); details := array_append(details, coalesce(got, 'absent'));

    r3 := (public.create_reservation(ph, m, 1, 'Aminetou', '22456789') ->> 'id')::uuid;
    names := array_append(names, 'after cancel, a new one is allowed'::text); oks := array_append(oks, r3 is not null); details := array_append(details, coalesce(r3::text, 'null'));

    -- ------------------------------------------------------------------ pharmacy answers
    perform set_config('request.jwt.claims', json_build_object('sub', w, 'role', 'authenticated')::text, true);
    j := public.accept_reservation(r1);
    ts := (j ->> 'expires_at')::timestamptz;
    names := array_append(names, 'worker accepts: expires in 45 min'::text);
    oks := array_append(oks, abs(extract(epoch from ts - (now() + interval '45 minutes'))) < 2); details := array_append(details, j::text);

    begin perform public.accept_reservation(r1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'accept twice refused'::text); oks := array_append(oks, got = 'not_pending'); details := array_append(details, got);

    begin perform public.reject_reservation(r3, ' '); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'reject without reason refused'::text); oks := array_append(oks, got = 'invalid_reason'); details := array_append(details, got);

    perform public.reject_reservation(r3, 'غير متوفر حالياً');
    select status || ' / ' || reject_reason into got from public.reservations where id = r3;
    names := array_append(names, 'reject with reason'::text); oks := array_append(oks, got = 'rejected / غير متوفر حالياً'); details := array_append(details, coalesce(got, 'absent'));

    begin update public.reservations set status = 'collected' where id = r1; got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'direct update refused'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got);

    j := public.collect_reservation(r1, 'cash', null, 'sql test');
    perform set_config('role', 'postgres', true);
    select quantity into n from public.inventory where pharmacy_id = ph and medicine_id = m;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'collected: stock 5 -> 3'::text); oks := array_append(oks, n = 3 and (j ->> 'quantity')::int = 3); details := array_append(details, ('stock = ' || n || ', ' || j::text)::text);

    begin perform public.collect_reservation(r1, 'cash', null, 'sql test'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'collect twice refused'::text); oks := array_append(oks, got = 'not_accepted'); details := array_append(details, got);

    perform set_config('request.jwt.claims', json_build_object('sub', c1, 'role', 'authenticated', 'is_anonymous', true)::text, true);
    select effective_status into got from public.reservation_details where id = r1;
    names := array_append(names, 'citizen reads collected in the view'::text); oks := array_append(oks, got = 'collected'); details := array_append(details, coalesce(got, 'absent'));

    -- ------------------------------------------------------------------ expiry (no cron)
    perform set_config('request.jwt.claims', json_build_object('sub', c2, 'role', 'authenticated', 'is_anonymous', true)::text, true);
    r4 := (public.create_reservation(ph, m, 1, 'Mohamed', '36123456') ->> 'id')::uuid;
    perform set_config('request.jwt.claims', json_build_object('sub', w, 'role', 'authenticated')::text, true);
    perform public.accept_reservation(r4);
    perform set_config('role', 'postgres', true);
    update public.reservations set expires_at = now() - interval '1 minute' where id = r4;
    perform set_config('role', 'authenticated', true);

    select effective_status into got from public.reservation_details where id = r4;
    names := array_append(names, 'accepted past expires_at reads expired'::text); oks := array_append(oks, got = 'expired'); details := array_append(details, coalesce(got, 'absent'));

    begin perform public.collect_reservation(r4, 'cash', null, 'sql test'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'expired cannot be collected'::text); oks := array_append(oks, got = 'reservation_expired'); details := array_append(details, got);

    perform set_config('request.jwt.claims', json_build_object('sub', c2, 'role', 'authenticated', 'is_anonymous', true)::text, true);
    begin perform public.cancel_reservation(r4); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'expired cannot be cancelled'::text); oks := array_append(oks, got = 'not_active'); details := array_append(details, got);

    r5 := (public.create_reservation(ph, m, 3, 'Mohamed', '36123456') ->> 'id')::uuid;
    perform public.create_reservation(ph, m, 1, 'Mohamed', '36123456');
    names := array_append(names, 'expired does not count in the limit'::text); oks := array_append(oks, true); details := array_append(details, '2 new after 1 expired'::text);

    -- ------------------------------------------------------------------ not enough stock at pick-up
    perform set_config('request.jwt.claims', json_build_object('sub', w, 'role', 'authenticated')::text, true);
    perform public.accept_reservation(r5);
    perform set_config('role', 'postgres', true);
    update public.inventory set quantity = 1 where pharmacy_id = ph and medicine_id = m;
    perform set_config('role', 'authenticated', true);
    begin perform public.collect_reservation(r5, 'cash', null, 'sql test'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'pick-up with too little stock refused'::text); oks := array_append(oks, got = 'insufficient_stock'); details := array_append(details, got);

    select status into got from public.reservations where id = r5;
    names := array_append(names, '... and stays accepted'::text); oks := array_append(oks, got = 'accepted'); details := array_append(details, coalesce(got, 'absent'));

    -- ------------------------------------------------------------------ Realtime
    perform set_config('role', 'postgres', true);
    select count(*) into n from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'reservations';
    names := array_append(names, 'reservations in Realtime'::text); oks := array_append(oks, n = 1); details := array_append(details, ('rows = ' || n)::text);

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      -- Show the real error: its code, its message, and the last step that ran.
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

select * from pg_temp.test_014();
