-- Dawaï — test of 024_mauritanian_phones. Paste into the SQL Editor (after 024) and run.
-- Everything it creates is rolled back (settings included); only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_024()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner (creates a pharmacy)
  c uuid := gen_random_uuid();   -- citizen (anonymous)
  ph uuid; old_ph uuid; m uuid; r uuid;
  j jsonb;
  n int;
  got text;
  expected text;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    -- ------------------------------------------------------------------ the rule itself
    select string_agg(coalesce(private.mr_phone(v.raw), 'null'), ' | ' order by v.i) into got
    from unnest(array['+222 22 45 67 89', '00222 22456789', '22.45.67.89', '36-45-67-89', '222 45678901', '(+222) 4567 8901',
                      '٢٢٤٥٦٧٨٩', '22456789'
                     ]::text[]) with ordinality as v(raw, i);
    expected := '+22222456789 | +22222456789 | +22222456789 | +22236456789 | +22245678901 | +22245678901 | +22222456789 | +22222456789';
    names := array_append(names, 'accepted forms are normalized to +222XXXXXXXX'::text); oks := array_append(oks, got = expected); details := array_append(details, coalesce(got, 'null'));

    select string_agg(coalesce(private.mr_phone(v.raw), 'null'), ' | ' order by v.i) into got
    from unnest(array['12345678', '52456789', '02456789', '2245678', '224567890', '+22212345678', '+33 6 12 34 56 78', 'abc', '', null
                     ]::text[]) with ordinality as v(raw, i);
    names := array_append(names, 'refused: wrong first digit, 7 or 9 digits, other country, letters, empty'::text);
    oks := array_append(oks, got = 'null | null | null | null | null | null | null | null | null | null'); details := array_append(details, coalesce(got, 'null'));

    -- ------------------------------------------------------------------ setup
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't024.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    insert into public.medicines (name, form) values ('Test024 Medicine', 'Comprimé') returning id into m;

    -- ------------------------------------------------------------------ create_pharmacy / update_pharmacy
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    begin perform public.create_pharmacy('Pharmacie 024', 'ksar', null, '12345678', null, 18.1, -15.98, null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'create_pharmacy: phone starting with 1 refused'::text); oks := array_append(oks, got = 'invalid_phone'); details := array_append(details, got);
    begin perform public.create_pharmacy('Pharmacie 024', 'ksar', null, '22456789', '+222 52 00 00 00', 18.1, -15.98, null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'create_pharmacy: WhatsApp starting with 5 refused'::text); oks := array_append(oks, got = 'invalid_whatsapp'); details := array_append(details, got);
    j := public.create_pharmacy('Pharmacie 024', 'ksar', null, '00222 22 45 67 89', '  ', 18.1, -15.98, null);
    ph := (j ->> 'id')::uuid;
    select phone || ' / ' || coalesce(whatsapp, 'no whatsapp') into got from public.pharmacies where id = ph;
    names := array_append(names, 'create_pharmacy: 00222 + spaces stored as +222…, empty WhatsApp = none'::text); oks := array_append(oks, got = '+22222456789 / no whatsapp'); details := array_append(details, coalesce(got, 'null'));

    j := public.update_pharmacy(ph, 'Pharmacie 024', 'ksar', null, ' +222 33 44 55 66 ', '4567.8901', 18.1, -15.98, null);
    names := array_append(names, 'update_pharmacy: both numbers normalized'::text); oks := array_append(oks, j ->> 'phone' = '+22233445566' and j ->> 'whatsapp' = '+22245678901'); details := array_append(details, coalesce(j::text, 'null'));
    begin perform public.update_pharmacy(ph, 'Pharmacie 024', 'ksar', null, '0022212345678', null, 18.1, -15.98, null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'update_pharmacy: 00222 1… refused'::text); oks := array_append(oks, got = 'invalid_phone'); details := array_append(details, got);

    -- ------------------------------------------------------------------ direct writes (SQL Editor) also follow the rule
    perform set_config('role', 'postgres', true);
    begin insert into public.pharmacies (name, quartier, owner_id, phone) values ('Test 024 direct', 'ksar', o, '+22299999999'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'direct insert with +222 9… refused (trigger)'::text); oks := array_append(oks, got = 'invalid_phone'); details := array_append(details, got);

    -- A number saved before 024 that does not follow the rule: kept, and the row stays editable.
    alter table public.pharmacies disable trigger pharmacies_phone_rule;
    insert into public.pharmacies (name, quartier, owner_id, phone) values ('Test 024 old', 'ksar', o, '+22212345678') returning id into old_ph;
    alter table public.pharmacies enable trigger pharmacies_phone_rule;
    begin update public.pharmacies set name = 'Test 024 old renamed', address = 'Ilot K' where id = old_ph; got := 'no error'; exception when others then got := sqlerrm; end;
    select got || ' / ' || phone into got from public.pharmacies where id = old_ph;
    names := array_append(names, 'existing number outside the rule: kept, other edits still work'::text); oks := array_append(oks, got = 'no error / +22212345678'); details := array_append(details, coalesce(got, 'null'));
    begin update public.pharmacies set phone = '+22212345679' where id = old_ph; got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'existing number: changing it to another wrong number refused'::text); oks := array_append(oks, got = 'invalid_phone'); details := array_append(details, got);

    -- ------------------------------------------------------------------ create_reservation
    insert into public.inventory (pharmacy_id, medicine_id, quantity) values (ph, m, 9);
    insert into public.attendance (pharmacy_id, user_id, method) values (ph, o, 'face');
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text, true);
    begin perform public.create_reservation(ph, m, 1, 'Aminetou', '52456789'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'create_reservation: 5… refused'::text); oks := array_append(oks, got = 'invalid_phone'); details := array_append(details, got);
    r := (public.create_reservation(ph, m, 1, 'Aminetou', '00222 36 45 67 89') ->> 'id')::uuid;
    select customer_phone into got from public.reservations where id = r;
    names := array_append(names, 'create_reservation: 00222 + spaces stored as +222…'::text); oks := array_append(oks, got = '+22236456789'); details := array_append(details, coalesce(got, 'null'));
    r := (public.create_reservation(ph, m, 1, 'Aminetou', '22456789') ->> 'id')::uuid;
    select customer_phone into got from public.reservations where id = r;
    names := array_append(names, 'create_reservation: 8 digits still accepted (older tests)'::text); oks := array_append(oks, got = '+22222456789'); details := array_append(details, coalesce(got, 'null'));

    -- ------------------------------------------------------------------ renewal contact (settings)
    perform set_config('role', 'postgres', true);
    update private.subscription_settings set contact_whatsapp = '00222 44 55 66 77';
    select contact_whatsapp into got from private.subscription_settings;
    names := array_append(names, 'renewal WhatsApp normalized'::text); oks := array_append(oks, got = '+22244556677'); details := array_append(details, coalesce(got, 'null'));
    begin update private.subscription_settings set contact_whatsapp = '+22200000000'; got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'renewal WhatsApp starting with 0 refused'::text); oks := array_append(oks, got = 'invalid_whatsapp'); details := array_append(details, got);

    -- ------------------------------------------------------------------ structure
    select count(*) into n from pg_trigger
    where tgname in ('pharmacies_phone_rule', 'reservations_phone_rule', 'subscription_settings_phone_rule') and not tgisinternal;
    names := array_append(names, 'three phone triggers'::text); oks := array_append(oks, n = 3); details := array_append(details, ('triggers = ' || n)::text);
    select string_agg(x, ', ') into got from unnest(array['anon', 'authenticated']) x where has_function_privilege(x, 'private.mr_phone(text)', 'execute');
    names := array_append(names, 'private.mr_phone not callable by clients'::text); oks := array_append(oks, got is null); details := array_append(details, coalesce(got, 'nobody'));
    select string_agg(x, ', ') into got from unnest(array['anon']) x where has_function_privilege(x, 'public.create_pharmacy(text, text, text, text, text, double precision, double precision, text)', 'execute');
    names := array_append(names, 'create_pharmacy still closed to anon (015)'::text); oks := array_append(oks, got is null); details := array_append(details, coalesce(got, 'nobody'));

    -- Information: numbers saved before 024 that do not follow the rule (left unchanged).
    select count(*) into n from (
      select 1 from public.pharmacies p where (p.phone is not null and private.mr_phone(p.phone) is distinct from p.phone)
                                           or (p.whatsapp is not null and private.mr_phone(p.whatsapp) is distinct from p.whatsapp)
      union all
      select 1 from public.reservations r where private.mr_phone(r.customer_phone) is distinct from r.customer_phone
    ) x;
    names := array_append(names, 'info: rows with an old number outside the rule (this test adds 1)'::text); oks := array_append(oks, true); details := array_append(details, ('rows = ' || n || ' — list: last query of 024')::text);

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

select * from pg_temp.test_024();
