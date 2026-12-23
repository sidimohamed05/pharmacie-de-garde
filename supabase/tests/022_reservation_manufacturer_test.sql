-- Dawaï — test of 022_reservation_manufacturer. Paste into the SQL Editor (after 022) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_022()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner
  x uuid := gen_random_uuid();   -- another pharmacist
  c uuid := gen_random_uuid();   -- citizen (anonymous)
  c2 uuid := gen_random_uuid();  -- another citizen
  ph uuid;
  ma uuid; mb uuid;              -- same name and form, manufacturer A / unknown
  ra uuid; rb uuid;
  n int;
  got text;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't022.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner"}'),
      (x, 't022.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}'),
      (c2, null, 'authenticated', 'authenticated', true, '{}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 022', 'ksar', o) returning id into ph;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (ph, o, 'owner', 'active');
    insert into public.medicines (name, form, holder) values ('Test022 Same', 'Comprimé 400 mg', 'LAB A / Inde') returning id into ma;
    insert into public.medicines (name, form) values ('Test022 Same', 'Comprimé 400 mg') returning id into mb;
    insert into public.inventory (pharmacy_id, medicine_id, quantity) values (ph, ma, 5), (ph, mb, 5);
    insert into public.attendance (pharmacy_id, user_id, method) values (ph, o, 'face');

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text, true);
    ra := (public.create_reservation(ph, ma, 1, 'Aminetou', '22456789') ->> 'id')::uuid;
    rb := (public.create_reservation(ph, mb, 1, 'Aminetou', '22456789') ->> 'id')::uuid;

    select medicine_holder into got from public.reservation_details where id = ra;
    names := array_append(names, 'citizen reads the manufacturer'::text); oks := array_append(oks, got = 'LAB A / Inde'); details := array_append(details, coalesce(got, 'null'));

    select count(*) into n from public.reservation_details where id = rb and medicine_holder is null;
    names := array_append(names, 'unknown manufacturer stays null'::text); oks := array_append(oks, n = 1); details := array_append(details, ('rows = ' || n)::text);

    select effective_status || ' / ' || quantity || ' / ' || customer_phone into got from public.reservation_details where id = ra;
    names := array_append(names, 'the other columns are unchanged'::text); oks := array_append(oks, got = 'pending / 1 / +22222456789'); details := array_append(details, coalesce(got, 'null'));

    perform set_config('request.jwt.claims', json_build_object('sub', c2, 'role', 'authenticated', 'is_anonymous', true)::text, true);
    select count(*) into n from public.reservation_details;
    names := array_append(names, 'another citizen sees nothing'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows = ' || n)::text);

    perform set_config('request.jwt.claims', json_build_object('sub', o, 'role', 'authenticated')::text, true);
    select count(*) into n from public.reservation_details where medicine_holder = 'LAB A / Inde';
    names := array_append(names, 'the pharmacist reads it'::text); oks := array_append(oks, n = 1); details := array_append(details, ('rows = ' || n)::text);

    perform set_config('request.jwt.claims', json_build_object('sub', x, 'role', 'authenticated')::text, true);
    select count(*) into n from public.reservation_details;
    names := array_append(names, 'another pharmacist sees nothing'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows = ' || n)::text);

    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    begin select count(*) into n from public.reservation_details; got := 'rows = ' || n; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anon role refused'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);

    select array_to_string(reloptions, ',') into got from pg_class where oid = 'public.reservation_details'::regclass;
    names := array_append(names, 'the view still runs with the rights of the reader'::text); oks := array_append(oks, got like '%security_invoker=true%'); details := array_append(details, coalesce(got, 'null'));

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

select * from pg_temp.test_022();
