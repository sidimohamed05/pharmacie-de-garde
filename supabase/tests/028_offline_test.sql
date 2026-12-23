-- Dawaï — test of 028_offline. Paste into the SQL Editor (after 028) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_028()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner of ph
  c uuid := gen_random_uuid();   -- citizen (anonymous)
  c2 uuid := gen_random_uuid();  -- another citizen
  as_c text; as_c2 text;
  ph uuid;
  m uuid;      -- in stock at ph
  mh uuid;     -- added by a pharmacy, hidden by a supervisor during the test (026 keeps registry ones visible)
  k uuid := gen_random_uuid();
  k2 uuid := gen_random_uuid();
  t0 timestamptz;
  before_ts timestamptz;
  j jsonb;
  j2 jsonb;
  n int;
  got text;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    -- ------------------------------------------------------------------ structure
    select string_agg(p.oid::regprocedure::text, ', ') into got
    from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where s.nspname = 'public' and p.proname = 'create_reservation';
    names := array_append(names, 'create_reservation: one function, with p_client_key'::text);
    oks := array_append(oks, got = 'create_reservation(uuid,uuid,integer,text,text,text,uuid)'); details := array_append(details, coalesce(got, 'missing'));

    select string_agg(r || ':' || has_function_privilege(r, 'public.create_reservation(uuid,uuid,integer,text,text,text,uuid)', 'execute'), ' ' order by r)
      || ' / catalog ' || string_agg(r || ':' || has_function_privilege(r, 'public.offline_catalog(timestamptz)', 'execute'), ' ' order by r)
      || ' / hours ' || string_agg(r || ':' || has_function_privilege(r, 'public.offline_pharmacy_hours()', 'execute'), ' ' order by r)
      into got from unnest(array['anon', 'authenticated']) r;
    names := array_append(names, 'privileges: reservation = authenticated; catalog and hours = anon + authenticated'::text);
    oks := array_append(oks, got = 'anon:false authenticated:true / catalog anon:true authenticated:true / hours anon:true authenticated:true');
    details := array_append(details, coalesce(got, 'null'));

    select string_agg(r || ':' || has_column_privilege(r, 'public.medicines', 'updated_at', 'select'), ' ' order by r) into got
    from unnest(array['anon', 'authenticated']) r;
    names := array_append(names, 'medicines.updated_at not readable by clients'::text);
    oks := array_append(oks, got = 'anon:false authenticated:false'); details := array_append(details, coalesce(got, 'null'));

    -- ------------------------------------------------------------------ setup (postgres)
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't028.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 028"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}'),
      (c2, null, 'authenticated', 'authenticated', true, '{}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 028', 'ksar', o) returning id into ph;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (ph, o, 'owner', 'active');
    insert into public.medicines (name, dci, form, official_price, verified)
      values ('Test028 Doliprol', 'Paracétamol', 'Comprimé 500 mg', 120, true) returning id into m;
    insert into public.medicines (name, form, verified) values ('Test028 Cachex', 'Sirop', false) returning id into mh;
    insert into public.inventory (pharmacy_id, medicine_id, quantity) values (ph, m, 9);
    insert into public.attendance (pharmacy_id, user_id, method) values (ph, o, 'face');  -- ph opens now
    insert into public.work_schedule (pharmacy_id, user_id, date, start_time, end_time, is_garde) values
      (ph, o, today, '00:00', '23:59', false),
      (ph, o, today, '22:00', '08:00', true),         -- night duty, ends tomorrow
      (ph, o, today - 3, '08:00', '14:00', false);    -- long past: not returned
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text;
    as_c2 := json_build_object('sub', c2, 'role', 'authenticated', 'is_anonymous', true)::text;

    -- ------------------------------------------------------------------ updated_at trigger
    -- now() is fixed inside a transaction: dates are set by hand to see them move.
    update public.medicines set updated_at = '2020-01-01' where id in (m, mh);
    select updated_at into before_ts from public.medicines where id = m;
    update public.medicines set name = name where id = m;
    select updated_at::text into got from public.medicines where id = m;
    names := array_append(names, 'no real change (set name = name): updated_at unchanged'::text);
    oks := array_append(oks, got::timestamptz = before_ts); details := array_append(details, got);
    update public.medicines set official_price = 130 where id = m;
    select updated_at::text into got from public.medicines where id = m;
    names := array_append(names, 'price changed: updated_at = now()'::text);
    oks := array_append(oks, got::timestamptz = now()); details := array_append(details, got);

    -- ------------------------------------------------------------------ offline_catalog (as anon)
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
    j := public.offline_catalog(null);
    select count(*) into n from jsonb_array_elements(j -> 'rows');
    names := array_append(names, 'anon, full: every visible medicine, total = number of rows'::text);
    oks := array_append(oks, (j ->> 'full')::boolean and n = (j ->> 'total')::int and n > 0); details := array_append(details, ('rows = ' || n || ', total = ' || (j ->> 'total'))::text);

    select e::text into got from jsonb_array_elements(j -> 'rows') e where e ->> 0 = m::text;
    names := array_append(names, 'row = [id, name, dci, form, holder, official price, source], nothing else'::text);
    oks := array_append(oks, got = jsonb_build_array(m, 'Test028 Doliprol', 'Paracétamol', 'Comprimé 500 mg', null, 130.00::numeric(12, 2), 'registry')::text);
    details := array_append(details, coalesce(got, 'missing'));

    -- Last sync more than the 2-minute overlap after every change above (now() is fixed in a transaction).
    t0 := now() + interval '3 minutes';
    j := public.offline_catalog(t0);
    names := array_append(names, 'since last sync, nothing changed: no rows, nothing removed'::text);
    oks := array_append(oks, jsonb_array_length(j -> 'rows') = 0 and jsonb_array_length(j -> 'removed') = 0 and not (j ->> 'full')::boolean);
    details := array_append(details, left(j::text, 300));

    j := public.offline_catalog(now() + interval '1 minute');
    names := array_append(names, 'change 1 minute before the last sync still sent (2-minute overlap)'::text);
    oks := array_append(oks, exists (select 1 from jsonb_array_elements(j -> 'rows') e where e ->> 0 = m::text));
    details := array_append(details, ('rows = ' || jsonb_array_length(j -> 'rows'))::text);

    -- A supervisor hides mh; m is renamed. Then the phone asks what changed since 2021.
    perform set_config('role', 'postgres', true);
    update public.medicines set hidden_at = now() where id = mh;
    update public.medicines set name = 'Test028 Doliprol Plus' where id = m;
    perform set_config('role', 'anon', true);
    j := public.offline_catalog('2021-01-01');
    select string_agg(e ->> 1, ', ') into got from jsonb_array_elements(j -> 'rows') e where e ->> 0 in (m::text, mh::text);
    names := array_append(names, 'delta: renamed medicine sent again, hidden one not in rows'::text);
    oks := array_append(oks, got = 'Test028 Doliprol Plus'); details := array_append(details, coalesce(got, 'none'));
    names := array_append(names, 'delta: hidden medicine listed in removed'::text);
    oks := array_append(oks, (j -> 'removed') @> jsonb_build_array(mh)); details := array_append(details, (j -> 'removed')::text);

    j := public.offline_catalog(null);
    names := array_append(names, 'full: hidden medicine absent, removed empty'::text);
    oks := array_append(oks, not exists (select 1 from jsonb_array_elements(j -> 'rows') e where e ->> 0 = mh::text) and jsonb_array_length(j -> 'removed') = 0);
    details := array_append(details, ('total = ' || (j ->> 'total'))::text);

    -- ------------------------------------------------------------------ offline_pharmacy_hours (as anon)
    select string_agg(to_char(h.starts_at at time zone 'Africa/Nouakchott', 'HH24:MI') || '-' || to_char(h.ends_at at time zone 'Africa/Nouakchott', 'HH24:MI')
                      || case when h.is_garde then ' garde' else '' end, ', ' order by h.starts_at) into got
    from public.offline_pharmacy_hours() h where h.pharmacy_id = ph;
    names := array_append(names, 'hours: today + night duty, old days excluded (anon)'::text);
    oks := array_append(oks, got = '00:00-23:59, 22:00-08:00 garde'); details := array_append(details, coalesce(got, 'none'));

    select string_agg(a, ', ') into got from unnest(array(select unnest(proargnames) from pg_proc where oid = 'public.offline_pharmacy_hours()'::regprocedure)) a;
    names := array_append(names, 'hours: columns = pharmacy, start, end, duty (never who works)'::text);
    oks := array_append(oks, got = 'pharmacy_id, starts_at, ends_at, is_garde'); details := array_append(details, coalesce(got, 'null'));

    -- ------------------------------------------------------------------ create_reservation with a key
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_c, true);
    j := public.create_reservation(ph, m, 1, 'Aminetou', '22456789', 'sent from the queue', k);
    names := array_append(names, 'first send: created, replayed = false'::text);
    oks := array_append(oks, j ->> 'id' is not null and j ->> 'code' like 'DW-%' and not (j ->> 'replayed')::boolean); details := array_append(details, j::text);

    j2 := public.create_reservation(ph, m, 1, 'Aminetou', '22456789', 'sent from the queue', k);
    names := array_append(names, 'same key again: same reservation, replayed = true'::text);
    oks := array_append(oks, j2 ->> 'id' = j ->> 'id' and j2 ->> 'code' = j ->> 'code' and (j2 ->> 'replayed')::boolean); details := array_append(details, j2::text);

    perform set_config('role', 'postgres', true);
    select count(*) into n from public.reservations where user_id = c;
    names := array_append(names, 'one row only'::text); oks := array_append(oks, n = 1); details := array_append(details, ('rows = ' || n)::text);

    -- The pharmacy closes; the phone sends the same key again (it never got the answer).
    update public.attendance set check_out_at = now() where pharmacy_id = ph and check_out_at is null;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_c, true);
    begin j2 := public.create_reservation(ph, m, 1, 'Aminetou', '22456789', null, k); got := j2 ->> 'id'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'same key after the pharmacy closed: first reservation returned, no error'::text);
    oks := array_append(oks, got = j ->> 'id'); details := array_append(details, coalesce(got, 'null'));

    begin perform public.create_reservation(ph, m, 1, 'Aminetou', '22456789', null, k2); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'new key, pharmacy closed: refused as before (pharmacy_closed)'::text);
    oks := array_append(oks, got = 'pharmacy_closed'); details := array_append(details, got);

    perform set_config('role', 'postgres', true);
    insert into public.attendance (pharmacy_id, user_id, method) values (ph, o, 'face');  -- opens again
    perform set_config('role', 'authenticated', true);

    -- Another citizen with the same key: their own reservation (keys are per user).
    perform set_config('request.jwt.claims', as_c2, true);
    j2 := public.create_reservation(ph, m, 1, 'Mariem', '36456789', null, k);
    names := array_append(names, 'same key, other citizen: a separate reservation'::text);
    oks := array_append(oks, j2 ->> 'id' <> j ->> 'id' and not (j2 ->> 'replayed')::boolean); details := array_append(details, j2::text);

    -- Old calls (5 or 6 arguments, no key) still work, and each call creates a reservation.
    perform set_config('request.jwt.claims', as_c, true);
    j2 := public.create_reservation(ph, m, 1, 'Aminetou', '22456789');
    names := array_append(names, 'old call without key: created'::text);
    oks := array_append(oks, j2 ->> 'id' is not null and j2 ->> 'id' <> j ->> 'id'); details := array_append(details, j2::text);
    begin perform public.create_reservation(ph, m, 1, 'Aminetou', '22456789', null, null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'without key, limit of 2 active still applies (too_many_active)'::text);
    oks := array_append(oks, got = 'too_many_active'); details := array_append(details, got);

    -- A replay does not count against the limit and is not blocked by it.
    begin j2 := public.create_reservation(ph, m, 1, 'Aminetou', '22456789', null, k); got := j2 ->> 'id'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'replay with 2 active: first reservation returned, not too_many_active'::text);
    oks := array_append(oks, got = j ->> 'id'); details := array_append(details, coalesce(got, 'null'));

    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
    begin perform public.create_reservation(ph, m, 1, 'Aminetou', '22456789', null, gen_random_uuid()); got := 'no error'; exception when others then got := sqlstate; end;
    names := array_append(names, 'anon without a session cannot reserve (42501)'::text);
    oks := array_append(oks, got = '42501'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);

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

select * from pg_temp.test_028();
