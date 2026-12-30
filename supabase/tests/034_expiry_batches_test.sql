-- Dawaï — test of 034_expiry_batches. Paste into the SQL Editor (after 034) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_034()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner of ph
  w uuid := gen_random_uuid();   -- active worker of ph (has a phone registered)
  q uuid := gen_random_uuid();   -- pending worker of ph (has a phone registered)
  x uuid := gen_random_uuid();   -- owner of another pharmacy
  a uuid := gen_random_uuid();   -- supervisor
  c uuid := gen_random_uuid();   -- anonymous citizen
  as_o text; as_w text; as_x text; as_c text; as_a text;
  ph uuid; ph2 uuid;
  m1 uuid;      -- old stock: 10 boxes, never dated
  m2 uuid;      -- new medicine, dated from the start
  m3 uuid;      -- registry copy for the merge
  m4 uuid;      -- hand-added copy, merged into m3
  m5 uuid;      -- for the import
  today date := (now() at time zone 'Africa/Nouakchott')::date;
  j jsonb;
  b1 bigint; b2 bigint; b3 bigint; bx bigint;
  imp uuid;
  r1 uuid;
  n int; n2 int;
  got text; got2 text; got3 text;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    -- ------------------------------------------------------------------ setup (postgres)
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't034.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 034"}'),
      (w, 't034.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 034"}'),
      (q, 't034.pending@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Pending 034"}'),
      (x, 't034.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 034"}'),
      (a, 't034.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Supervisor 034"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    insert into private.admins (user_id) values (a);
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 034', 'ksar', o) returning id into ph;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 034 other', 'arafat', x) returning id into ph2;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (ph, o, 'owner', 'active'), (ph, w, 'worker', 'active'), (ph, q, 'worker', 'pending'), (ph2, x, 'owner', 'active');
    insert into public.attendance (pharmacy_id, user_id, method) values (ph, o, 'face');  -- ph opens now
    insert into public.medicines (name, form, official_price, verified) values ('Test034 Alpha', 'Comprimé 500 mg', 100, true) returning id into m1;
    insert into public.medicines (name, form, official_price, verified) values ('Test034 Beta', 'Sirop', 50, true) returning id into m2;
    insert into public.medicines (name, form, official_price, verified) values ('Test034 Gamma', 'Gélule', 70, true) returning id into m3;
    insert into public.medicines (name, form, verified, proposed_by) values ('Test034 Gamma copy', 'Gélule', false, ph) returning id into m4;
    insert into public.medicines (name, form, official_price, verified) values ('Test034 Delta', 'Poudre', 30, true) returning id into m5;
    -- Stock as it was before 034: 10 boxes, no batch.
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (ph, m1, 10, 100);
    insert into private.push_tokens (token, user_id) values
      ('fcm-token-034-owner-0000000000000000', o), ('fcm-token-034-worker-000000000000000', w), ('fcm-token-034-pending-00000000000000', q);
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text;
    as_a := json_build_object('sub', a, 'role', 'authenticated', 'is_anonymous', false)::text;

    -- ------------------------------------------------------------------ structure and privileges
    got := has_table_privilege('authenticated', 'private.stock_batches', 'select')::text || ' '
        || has_table_privilege('anon', 'private.stock_batches', 'select')::text || ' '
        || has_table_privilege('authenticated', 'private.expiry_reminders', 'select')::text || ' '
        || has_function_privilege('authenticated', 'private.take_stock(uuid, uuid, integer)', 'execute')::text || ' '
        || has_function_privilege('authenticated', 'private.expiry_daily()', 'execute')::text;
    names := array_append(names, 'batches, reminders and internal functions closed to clients'::text); oks := array_append(oks, got = 'false false false false false'); details := array_append(details, got);
    got := (select relrowsecurity::text from pg_class where oid = 'private.stock_batches'::regclass) || ' '
        || (select relrowsecurity::text from pg_class where oid = 'private.expiry_reminders'::regclass);
    names := array_append(names, 'RLS enabled on both new tables'::text); oks := array_append(oks, got = 'true true'); details := array_append(details, got);
    got := (select bool_or(has_function_privilege('anon', p.oid, 'execute')) from pg_proc p where p.proname = 'add_stock_batch' and p.pronamespace = 'public'::regnamespace)::text || ' '
        || has_function_privilege('anon', 'public.medicine_batches(uuid, uuid)', 'execute')::text || ' '
        || has_function_privilege('authenticated', 'public.expiring_batches(uuid, integer)', 'execute')::text;
    names := array_append(names, 'new public functions: authenticated yes, anon no'::text); oks := array_append(oks, got = 'false false true'); details := array_append(details, got);

    -- ------------------------------------------------------------------ old stock keeps working, undated
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_w, true);
    select count(*) into n from public.stock_expiry_summary(ph);
    select count(*) into n2 from public.medicine_batches(ph, m1);
    names := array_append(names, 'old stock: no batch, nothing in the summary'::text); oks := array_append(oks, n = 0 and n2 = 0); details := array_append(details, n || ' / ' || n2);
    j := public.sell_medicine(ph, null, 3, m1);
    names := array_append(names, 'old stock sells as before (10 - 3 = 7 left)'::text); oks := array_append(oks, (j ->> 'quantity')::int = 7); details := array_append(details, j::text);

    -- ------------------------------------------------------------------ add_stock_batch: who and what
    begin perform public.add_stock_batch(ph, m1, 5, today + 30, null, -1); got := 'no error'; exception when others then got := sqlerrm; end;   -- 043: a worker may set the sale price while receiving (the amount is validated); nothing is received here
    names := array_append(names, 'a worker''s invalid sale price (-1) while receiving a batch is refused'::text); oks := array_append(oks, got <> 'no error' and got <> 'not_owner'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.add_stock_batch(ph, m1, 5, today + 30); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'another pharmacy''s owner: refused (not_owner before 036, not_member after)'::text); oks := array_append(oks, got in ('not_owner', 'not_member')); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_c, true);
    begin perform public.add_stock_batch(ph, m1, 5, today + 30); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'an anonymous citizen: refused'::text); oks := array_append(oks, got = 'anonymous_not_allowed'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_o, true);
    -- 049: the date is optional; a refused call adds nothing.
    begin perform public.add_stock_batch(ph, m1, 0, null); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.add_stock_batch(ph, m1, 5, today - 1); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    names := array_append(names, 'a date is optional (049) but never in the past'::text); oks := array_append(oks, got = 'invalid_quantity' and got2 = 'expiry_in_past'); details := array_append(details, got || ' / ' || got2);
    begin perform public.add_stock_batch(ph, m1, 5, today + 365 * 25); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.add_stock_batch(ph, m1, 5, today + 30, repeat('x', 41)); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    names := array_append(names, 'date too far (20 years) and batch number too long refused'::text); oks := array_append(oks, got = 'invalid_expiry' and got2 = 'invalid_batch_no'); details := array_append(details, got || ' / ' || got2);
    begin perform public.add_stock_batch(ph, m1, 0, today + 30); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.add_stock_batch(ph, m1, 100000, today + 30); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    names := array_append(names, 'quantity 0 and a total above 100000 refused'::text); oks := array_append(oks, got = 'invalid_quantity' and got2 = 'invalid_quantity'); details := array_append(details, got || ' / ' || got2);
    begin perform public.add_stock_batch(ph, gen_random_uuid(), 5, today + 30); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.add_stock_batch(ph, m1, 5, today + 30, null, -3); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    names := array_append(names, 'unknown medicine and bad price refused'::text); oks := array_append(oks, got = 'medicine_not_found' and got2 = 'invalid_price'); details := array_append(details, got || ' / ' || got2);

    -- ------------------------------------------------------------------ receiving batches
    j := public.add_stock_batch(ph, m1, 5, today + 30, 'A1');       -- soon
    j := public.add_stock_batch(ph, m1, 4, today + 90, 'B2');       -- soon (3 months = today + 3 months)
    j := public.add_stock_batch(ph, m1, 6, today + 400);            -- fine
    names := array_append(names, 'three batches: total 7 + 15 = 22'::text); oks := array_append(oks, (j ->> 'quantity')::int = 22); details := array_append(details, j::text);
    j := public.add_stock_batch(ph, m1, 1, today + 400);            -- same date, same (empty) batch number: adds up
    select count(*) into n from public.medicine_batches(ph, m1);
    select quantity into n2 from public.medicine_batches(ph, m1) where expires_on = today + 400;
    names := array_append(names, 'same date and batch number: one row, quantities added'::text); oks := array_append(oks, n = 3 and n2 = 7 and (j ->> 'quantity')::int = 23); details := array_append(details, n || ' rows, ' || n2 || ' boxes');
    select string_agg(t.expires_on - today || ':' || t.quantity || ':' || coalesce(t.batch_no, '-') || ':' || t.state, ' ' order by t.expires_on) into got from public.medicine_batches(ph, m1) t;
    names := array_append(names, 'batches ordered by date with their state'::text); oks := array_append(oks, got = '30:5:A1:soon 90:4:B2:soon 400:7:-:ok'); details := array_append(details, got);
    select s.soon || ' ' || s.expired || ' ' || s.dated || ' ' || (s.next_expiry - today) into got from public.stock_expiry_summary(ph) s where s.medicine_id = m1;
    names := array_append(names, 'summary: soon 9, expired 0, dated 16, next in 30 days (undated 7 = 23 - 16)'::text); oks := array_append(oks, got = '9 0 16 30'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_x, true);
    begin perform count(*) from public.medicine_batches(ph, m1); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform count(*) from public.expiring_batches(ph, 3); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    names := array_append(names, 'another pharmacy cannot read the batches: not_member'::text); oks := array_append(oks, got = 'not_member' and got2 = 'not_member'); details := array_append(details, got || ' / ' || got2);
    perform set_config('request.jwt.claims', as_o, true);

    -- ------------------------------------------------------------------ FEFO
    perform set_config('request.jwt.claims', as_w, true);
    j := public.sell_medicine(ph, null, 6, m1);   -- 5 from A1 (30 days), 1 from B2
    select string_agg(t.expires_on - today || ':' || t.quantity, ' ' order by t.expires_on) into got from public.medicine_batches(ph, m1) t;
    names := array_append(names, 'FEFO: the batch that expires first goes first (A1 gone, B2 3 left)'::text); oks := array_append(oks, got = '90:3 400:7' and (j ->> 'quantity')::int = 17); details := array_append(details, got || ' / ' || (j ->> 'quantity'));
    j := public.sell_medicine(ph, null, 12, m1);  -- 3 + 7 dated, then 2 undated
    select count(*) into n from public.medicine_batches(ph, m1);
    perform set_config('role', 'postgres', true);
    select quantity into n2 from public.inventory where pharmacy_id = ph and medicine_id = m1;
    names := array_append(names, 'dated boxes first, then the undated ones (5 left, all undated)'::text); oks := array_append(oks, n = 0 and n2 = 5 and (j ->> 'quantity')::int = 5); details := array_append(details, n || ' batches, ' || n2 || ' boxes');

    -- ------------------------------------------------------------------ expired: never sold, not counted
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    j := public.add_stock_batch(ph, m1, 4, today + 10, 'OLD');   -- will "expire": the date is moved back below
    perform set_config('role', 'postgres', true);
    update private.stock_batches set expires_on = today - 1 where pharmacy_id = ph and medicine_id = m1 and batch_no = 'OLD';
    select a.level || ' ' || a.in_stock into got from public.availability a where a.pharmacy_id = ph and a.medicine_id = m1;
    names := array_append(names, 'before the daily job: the date moved back, availability not refreshed yet (still available)'::text); oks := array_append(oks, got = 'available true'); details := array_append(details, got);
    n := private.refresh_expired_availability();
    select a.level || ' ' || a.in_stock into got from public.availability a where a.pharmacy_id = ph and a.medicine_id = m1;
    names := array_append(names, 'daily job: 9 boxes - 4 expired = 5 sellable -> available stays, 1 row if it changed'::text); oks := array_append(oks, got = 'available true' and n = 0); details := array_append(details, got || ' / changed ' || n);
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_w, true);
    begin perform public.sell_medicine(ph, null, 6, m1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'selling more than the sellable boxes (6 > 5): insufficient_stock'::text); oks := array_append(oks, got = 'insufficient_stock'); details := array_append(details, got);
    j := public.sell_medicine(ph, null, 5, m1);
    perform set_config('role', 'postgres', true);
    select a.level || ' ' || a.in_stock into got from public.availability a where a.pharmacy_id = ph and a.medicine_id = m1;
    select quantity into n from public.inventory where pharmacy_id = ph and medicine_id = m1;
    names := array_append(names, 'only expired boxes left: citizens see "out", the 4 boxes stay in the inventory'::text); oks := array_append(oks, got = 'out false' and n = 4 and (j ->> 'quantity')::int = 0); details := array_append(details, got || ' / inventory ' || n);
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_w, true);
    begin perform public.sell_medicine(ph, null, 1, m1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'nothing left to sell but expired boxes: insufficient_stock'::text); oks := array_append(oks, got = 'insufficient_stock'); details := array_append(details, got);
    select string_agg(t.state || ':' || t.quantity, ' ') into got from public.medicine_batches(ph, m1) t;
    names := array_append(names, 'the owner and the team see it as expired'::text); oks := array_append(oks, got = 'expired:4'); details := array_append(details, got);

    -- The date passing: the job refreshes what citizens see.
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    perform public.add_stock_batch(ph, m2, 10, today + 5);
    perform set_config('role', 'postgres', true);
    select a.level into got from public.availability a where a.pharmacy_id = ph and a.medicine_id = m2;
    update private.stock_batches set expires_on = today - 2 where pharmacy_id = ph and medicine_id = m2;
    select a.level into got2 from public.availability a where a.pharmacy_id = ph and a.medicine_id = m2;
    n := private.refresh_expired_availability();
    select a.level || ' ' || a.in_stock into got3 from public.availability a where a.pharmacy_id = ph and a.medicine_id = m2;
    names := array_append(names, 'a batch expires with the calendar: the daily job turns the medicine "out" for citizens'::text);
    oks := array_append(oks, got = 'available' and got2 = 'available' and got3 = 'out false' and n = 1); details := array_append(details, got || ' > ' || got2 || ' > ' || got3 || ' / changed ' || n);
    n2 := private.refresh_expired_availability();
    names := array_append(names, 'the daily job twice: nothing changes the second time'::text); oks := array_append(oks, n2 = 0); details := array_append(details, 'changed ' || n2);

    -- ------------------------------------------------------------------ expiring list
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_w, true);
    perform set_config('request.jwt.claims', as_o, true);
    perform public.add_stock_batch(ph, m1, 2, today + 60, 'C3');
    perform public.add_stock_batch(ph, m1, 3, today + 200);
    select string_agg(t.state || ':' || (t.expires_on - today) || ':' || t.quantity, ' ' order by t.expires_on, t.name) into got from public.expiring_batches(ph, 3) t;
    names := array_append(names, 'expiring_batches(3 months): expired first, then by date, nothing beyond 3 months'::text); oks := array_append(oks, got = 'expired:-2:10 expired:-1:4 soon:60:2'); details := array_append(details, got);
    select count(*) into n from public.expiring_batches(ph, 12);
    names := array_append(names, 'expiring_batches(12 months) includes the 200-day batch'::text); oks := array_append(oks, n = 4); details := array_append(details, 'rows ' || n);

    -- ------------------------------------------------------------------ discard
    select id into b1 from public.medicine_batches(ph, m1) where state = 'expired';
    select id into b2 from public.medicine_batches(ph, m1) where batch_no = 'C3';
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.discard_batch(ph, b1); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.discard_batch(ph, b1); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    names := array_append(names, 'discard: a worker and another pharmacy refused'::text); oks := array_append(oks, got = 'not_owner' and got2 = 'not_owner'); details := array_append(details, got || ' / ' || got2);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.discard_batch(ph2, b1); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.discard_batch(ph, 999999999); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    names := array_append(names, 'discard: a batch of another pharmacy or an unknown one: batch_not_found / not_owner'::text); oks := array_append(oks, got = 'not_owner' and got2 = 'batch_not_found'); details := array_append(details, got || ' / ' || got2);
    n := public.discard_batch(ph, b1);
    select string_agg(t.state, ',' order by t.expires_on) into got from public.medicine_batches(ph, m1) t;
    names := array_append(names, 'discard the expired batch: boxes leave the stock (4 -> 0 + 2 + 3 = 5), batch gone'::text); oks := array_append(oks, n = 5 and got = 'soon,ok'); details := array_append(details, 'quantity ' || n || ', ' || got);

    -- ------------------------------------------------------------------ the quantity goes down (correction)
    perform public.set_stock(ph, m1, 4);   -- 5 boxes: 2 (C3) + 3 (200 d); undated 0 -> trims the one that expires first
    select string_agg((t.expires_on - today) || ':' || t.quantity, ' ' order by t.expires_on) into got from public.medicine_batches(ph, m1) t;
    names := array_append(names, 'correction 5 -> 4: no undated left, so the batch that expires first is trimmed'::text); oks := array_append(oks, got = '60:1 200:3'); details := array_append(details, got);
    perform public.set_stock(ph, m1, 20);
    perform public.adjust_stock(ph, m1, -5);
    select string_agg((t.expires_on - today) || ':' || t.quantity, ' ' order by t.expires_on) into got from public.medicine_batches(ph, m1) t;
    names := array_append(names, 'a bigger quantity or a small decrease leaves the batches alone (undated absorbs it)'::text); oks := array_append(oks, got = '60:1 200:3'); details := array_append(details, got);
    perform public.set_stock(ph, m1, 0);
    select count(*) into n from public.medicine_batches(ph, m1);
    names := array_append(names, 'quantity 0: no batch left'::text); oks := array_append(oks, n = 0); details := array_append(details, 'rows ' || n);

    -- ------------------------------------------------------------------ add_medicine with a first batch
    j := public.add_medicine(ph, 'Test034 NewMed', null, 'Comprimé', null, 12, 80, today + 120, 'N1');
    select count(*) into n from public.medicine_batches(ph, (j ->> 'id')::uuid) t where t.quantity = 12 and t.batch_no = 'N1' and t.expires_on = today + 120;
    names := array_append(names, 'add_medicine with a date: the first batch is created'::text); oks := array_append(oks, n = 1); details := array_append(details, 'rows ' || n);
    j := public.add_medicine(ph, 'Test034 OldApp', null, 'Comprimé', null, 6, 80);
    select count(*) into n from public.medicine_batches(ph, (j ->> 'id')::uuid);
    select quantity into n2 from public.inventory where pharmacy_id = ph and medicine_id = (j ->> 'id')::uuid;
    names := array_append(names, 'add_medicine without a date (older app): works, undated'::text); oks := array_append(oks, n = 0 and n2 = 6); details := array_append(details, n || ' batches, ' || n2 || ' boxes');
    begin perform public.add_medicine(ph, 'Test034 Past', null, 'Comprimé', null, 6, 80, today - 3); got := 'no error'; exception when others then got := sqlerrm; end;
    select count(*) into n from public.medicines where name = 'Test034 Past';
    names := array_append(names, 'add_medicine with a past date: refused, nothing created'::text); oks := array_append(oks, got = 'expiry_in_past' and n = 0); details := array_append(details, got || ' / ' || n);

    -- ------------------------------------------------------------------ collected reservation: FEFO, never expired
    perform set_config('request.jwt.claims', as_o, true);
    perform public.set_stock(ph, m2, 0);
    j := public.add_stock_batch(ph, m2, 3, today + 40, 'R1');
    j := public.add_stock_batch(ph, m2, 3, today + 20, 'R0');
    perform set_config('request.jwt.claims', as_c, true);
    r1 := (public.create_reservation(ph, m2, 2, 'Aminetou', '22456789') ->> 'id')::uuid;
    perform set_config('request.jwt.claims', as_w, true);
    perform public.accept_reservation(r1);
    perform public.collect_reservation(r1, 'cash', null, 'sql test');
    select string_agg(t.batch_no || ':' || t.quantity, ' ' order by t.expires_on) into got from public.medicine_batches(ph, m2) t;
    names := array_append(names, 'collected reservation takes the batch that expires first (R0 3 -> 1)'::text); oks := array_append(oks, got = 'R0:1 R1:3'); details := array_append(details, got);

    -- ------------------------------------------------------------------ stock import with dates
    perform set_config('request.jwt.claims', as_o, true);
    imp := public.start_stock_import(ph, 'add', 'dates.xlsx', 1);
    perform public.import_stock_batch(imp, 1, jsonb_build_array(
      jsonb_build_object('medicine_id', m5, 'quantity', 20, 'price', 30, 'barcode', null,
        'batches', jsonb_build_array(jsonb_build_object('quantity', 8, 'expires_on', (today + 45)::text), jsonb_build_object('quantity', 7, 'expires_on', (today + 300)::text, 'batch_no', 'L9')))));
    select string_agg((t.expires_on - today) || ':' || t.quantity || ':' || coalesce(t.batch_no, '-'), ' ' order by t.expires_on) into got from public.medicine_batches(ph, m5) t;
    select quantity into n from public.inventory where pharmacy_id = ph and medicine_id = m5;
    names := array_append(names, 'import with two dated batches (8 + 7 of 20): batches recorded, 5 undated'::text); oks := array_append(oks, got = '45:8:- 300:7:L9' and n = 20); details := array_append(details, got || ' / ' || n);
    imp := public.start_stock_import(ph, 'add', 'bad1.xlsx', 1);
    begin perform public.import_stock_batch(imp, 1, jsonb_build_array(jsonb_build_object('medicine_id', m5, 'quantity', 5, 'barcode', null,
      'batches', jsonb_build_array(jsonb_build_object('quantity', 6, 'expires_on', (today + 45)::text))))); got := 'no error'; exception when others then got := sqlerrm || ' ' || coalesce(sqlstate, ''); end;
    begin perform public.import_stock_batch(imp, 1, jsonb_build_array(jsonb_build_object('medicine_id', m5, 'quantity', 5, 'barcode', null,
      'batches', jsonb_build_array(jsonb_build_object('quantity', 2, 'expires_on', '2027-13-45'))))); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    names := array_append(names, 'import: batches above the line quantity / an impossible date refused'::text); oks := array_append(oks, got like 'invalid_batches%' and got2 = 'invalid_expiry'); details := array_append(details, got || ' / ' || got2);
    imp := public.start_stock_import(ph, 'replace', 'replace.xlsx', 1);
    perform public.import_stock_batch(imp, 1, jsonb_build_array(jsonb_build_object('medicine_id', m5, 'quantity', 9, 'barcode', null,
      'batches', jsonb_build_array(jsonb_build_object('quantity', 9, 'expires_on', (today + 500)::text)))));
    select string_agg((t.expires_on - today) || ':' || t.quantity, ' ' order by t.expires_on) into got from public.medicine_batches(ph, m5) t;
    names := array_append(names, 'import "replace": the old batches of the medicine are replaced by the file''s'::text); oks := array_append(oks, got = '500:9'); details := array_append(details, got);
    imp := public.start_stock_import(ph, 'replace', 'replace2.xlsx', 1);
    perform public.import_stock_batch(imp, 1, jsonb_build_array(jsonb_build_object('medicine_id', m5, 'quantity', 4, 'barcode', null)));
    select count(*) into n from public.medicine_batches(ph, m5);
    names := array_append(names, 'import "replace" without a date: batches removed, the 4 boxes are undated'::text); oks := array_append(oks, n = 0); details := array_append(details, 'rows ' || n);

    -- ------------------------------------------------------------------ merge keeps the batches
    perform set_config('role', 'postgres', true);
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (ph, m4, 6, 70), (ph, m3, 2, 70);
    insert into private.stock_batches (pharmacy_id, medicine_id, quantity, expires_on, batch_no) values
      (ph, m4, 4, today + 100, 'M1'), (ph, m3, 2, today + 100, 'M1');
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_a, true);
    j := public.merge_medicine(m4, m3);
    perform set_config('role', 'postgres', true);
    select string_agg(t.quantity || ':' || t.batch_no, ' ') into got from private.stock_batches t where t.pharmacy_id = ph and t.medicine_id = m3;
    select quantity into n from public.inventory where pharmacy_id = ph and medicine_id = m3;
    names := array_append(names, 'merge: the batches move to the registry medicine and add up (2 + 4 = 6 of 8 boxes)'::text); oks := array_append(oks, got = '6:M1' and n = 8); details := array_append(details, got || ' / ' || n);

    -- ------------------------------------------------------------------ removing from the stock list
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    perform public.remove_from_stock(ph, m3);
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.stock_batches where pharmacy_id = ph and medicine_id = m3;
    names := array_append(names, 'removed from the stock list: its batches go too'::text); oks := array_append(oks, n = 0); details := array_append(details, 'rows ' || n);

    -- ------------------------------------------------------------------ reminders
    delete from public.push_outbox;
    delete from private.stock_batches where pharmacy_id = ph;
    delete from private.expiry_reminders;
    update public.inventory set quantity = 100 where pharmacy_id = ph and medicine_id in (m1, m2, m5);
    insert into private.stock_batches (pharmacy_id, medicine_id, quantity, expires_on, batch_no) values
      (ph, m1, 5, today + 20, 'S1'), (ph, m2, 5, today + 60, 'S2'), (ph, m2, 5, today + 400, 'FAR');
    n := private.queue_expiry_reminders();
    select count(*) into n2 from public.push_outbox where kind = 'expiry_soon';
    select (args ->> 'count') || '/' || (args ->> 'expired') into got2 from public.push_outbox where kind = 'expiry_soon' and user_id = o;
    names := array_append(names, 'reminder: 1 pharmacy, 2 notifications (owner + active worker, not the pending one), 2 medicines soon'::text);
    oks := array_append(oks, n = 1 and n2 = 2 and got2 = '2/0' and not exists (select 1 from public.push_outbox where user_id = q)); details := array_append(details, n || ' pharmacies, ' || n2 || ' rows, ' || got2);
    n := private.queue_expiry_reminders();
    select count(*) into n2 from public.push_outbox where kind = 'expiry_soon';
    names := array_append(names, 'the same day again: nothing new (same batches are not reminded twice)'::text); oks := array_append(oks, n = 0 and n2 = 2); details := array_append(details, n || ' pharmacies, ' || n2 || ' rows');
    update private.expiry_reminders set notified_on = today - 6;
    n := private.queue_expiry_reminders();
    names := array_append(names, '6 days later: still nothing'::text); oks := array_append(oks, n = 0); details := array_append(details, n || ' pharmacies');
    update private.expiry_reminders set notified_on = today - 7;
    n := private.queue_expiry_reminders();
    select count(*) into n2 from public.push_outbox where kind = 'expiry_soon';
    names := array_append(names, '7 days later: the same batches are reminded again (once a week)'::text); oks := array_append(oks, n = 1 and n2 = 4); details := array_append(details, n || ' pharmacies, ' || n2 || ' rows');
    insert into private.stock_batches (pharmacy_id, medicine_id, quantity, expires_on, batch_no) values (ph, m5, 3, today + 10, 'NEW');
    n := private.queue_expiry_reminders();
    select (args ->> 'count') into got from public.push_outbox where kind = 'expiry_soon' and user_id = o order by id desc limit 1;
    names := array_append(names, 'a new batch the next day: a new reminder that counts only it (1 medicine)'::text); oks := array_append(oks, n = 1 and got = '1'); details := array_append(details, n || ' pharmacies, count ' || coalesce(got, 'null'));

    -- Only expired batches: a reminder too (count 0, expired 1).
    delete from public.push_outbox; delete from private.expiry_reminders; delete from private.stock_batches where pharmacy_id = ph;
    insert into private.stock_batches (pharmacy_id, medicine_id, quantity, expires_on, batch_no) values (ph, m1, 1, today - 5, 'DEAD');
    n := private.queue_expiry_reminders();
    select (args ->> 'count') || '/' || (args ->> 'expired') into got from public.push_outbox where kind = 'expiry_soon' and user_id = o;
    names := array_append(names, 'only an expired batch: still a reminder (0 soon, 1 expired)'::text); oks := array_append(oks, n = 1 and got = '0/1'); details := array_append(details, n || ' / ' || coalesce(got, 'null'));

    -- A demo pharmacy gets nothing; a pharmacy with a far date gets nothing.
    delete from public.push_outbox; delete from private.expiry_reminders; delete from private.stock_batches where pharmacy_id = ph;
    insert into private.stock_batches (pharmacy_id, medicine_id, quantity, expires_on, batch_no) values (ph, m1, 1, today + 200, 'FARAWAY');
    n := private.queue_expiry_reminders();
    names := array_append(names, 'a batch beyond 3 months: no reminder'::text); oks := array_append(oks, n = 0); details := array_append(details, n || ' pharmacies');
    update public.pharmacies set is_demo = true where id = ph;
    delete from private.stock_batches where pharmacy_id = ph;
    insert into private.stock_batches (pharmacy_id, medicine_id, quantity, expires_on, batch_no) values (ph, m1, 1, today + 10, 'DEMO');
    n := private.queue_expiry_reminders();
    names := array_append(names, 'a demo pharmacy: no reminder'::text); oks := array_append(oks, n = 0); details := array_append(details, n || ' pharmacies');
    update public.pharmacies set is_demo = false where id = ph;

    j := private.expiry_daily();
    names := array_append(names, 'expiry_daily() runs both jobs and reports them'::text); oks := array_append(oks, (j ->> 'reminders')::int = 1 and j ? 'availability'); details := array_append(details, j::text);

    -- ------------------------------------------------------------------ pharmacy deleted
    delete from public.pharmacies where id = ph;
    select count(*) into n from private.stock_batches where pharmacy_id = ph;
    names := array_append(names, 'pharmacy deleted: its batches and reminders deleted'::text); oks := array_append(oks, n = 0 and not exists (select 1 from private.expiry_reminders)); details := array_append(details, 'rows ' || n);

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

select * from pg_temp.test_034();
