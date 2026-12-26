-- Dawaï — test of 068_stock_read_speed. Paste into the SQL Editor (after 068) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح » (10 rows).
create or replace function pg_temp.test_068()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid(); co uuid := gen_random_uuid(); w uuid := gen_random_uuid(); p uuid := gen_random_uuid();
  v uuid := gen_random_uuid(); x uuid := gen_random_uuid(); c uuid := gen_random_uuid();
  a uuid; b uuid; e uuid; m1 uuid; m2 uuid;
  who record; claims text; expected text; got text; n int;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't068.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"O 068"}'),
      (co, 't068.co@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"CO 068"}'),
      (w, 't068.w@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W 068"}'),
      (p, 't068.p@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"P 068"}'),
      (v, 't068.v@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"V 068","account_kind":"viewer"}'),
      (x, 't068.x@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"X 068"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    -- a: paid; e: subscription long ended; b: another owner's pharmacy.
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 068 A', 'ksar', o, 18.1, -15.97) returning id into a;
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 068 E', 'ksar', o, 18.1, -15.97) returning id into e;
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 068 B', 'ksar', x, 18.1, -15.97) returning id into b;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (e, o, 'owner', 'active'), (b, x, 'owner', 'active'),
      (a, co, 'co_owner', 'active'), (a, w, 'worker', 'active'), (e, w, 'worker', 'active'), (a, p, 'worker', 'pending')
    on conflict (pharmacy_id, user_id) do update set role = excluded.role, status = excluded.status;
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id in (a, b);
    update private.subscriptions set plan = 'paid', ends_at = now() - interval '400 days', suspended_at = null where pharmacy_id = e;
    insert into public.medicines (name, form, verified) values ('TESTVITESSE UN', null, true) returning id into m1;
    insert into public.medicines (name, form, verified) values ('TESTVITESSE DEUX', null, true) returning id into m2;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values
      (a, m1, 4, 10), (a, m2, 0, 20), (e, m1, 7, 30), (b, m2, 9, 40);

    step := 'compare';
    for who in select * from (values ('owner of two', o), ('co-owner', co), ('worker (one paid, one ended)', w),
                                     ('pending member', p), ('viewer', v), ('owner of another', x)) as t(label, uid) loop
      claims := json_build_object('sub', who.uid, 'role', 'authenticated', 'is_anonymous', false)::text;
      perform set_config('request.jwt.claims', claims, true);
      -- The rule before 068, row by row, read without RLS.
      perform set_config('role', 'postgres', true);
      select coalesce(string_agg(i.pharmacy_id::text || i.medicine_id::text, ',' order by i.pharmacy_id, i.medicine_id), '') into expected
      from public.inventory i
      where i.pharmacy_id in (a, b, e) and (private.is_paid_member(i.pharmacy_id) or private.is_owner(i.pharmacy_id));
      perform set_config('role', 'authenticated', true);
      select coalesce(string_agg(i.pharmacy_id::text || i.medicine_id::text, ',' order by i.pharmacy_id, i.medicine_id), ''), count(*)
      into got, n from public.inventory i where i.pharmacy_id in (a, b, e);
      names := array_append(names, (who.label || ': the same rows as before')::text);
      oks := array_append(oks, got = expected); details := array_append(details, n::text || ' rows');
    end loop;

    step := 'counts';
    perform set_config('request.jwt.claims', json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    select count(*) into n from public.inventory where pharmacy_id in (a, b, e);
    names := array_append(names, 'the worker: 2 rows (not the ended pharmacy, not another one)'::text);
    oks := array_append(oks, n = 2); details := array_append(details, n::text);
    perform set_config('request.jwt.claims', json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    select count(*) into n from public.inventory where pharmacy_id in (a, b, e);
    names := array_append(names, 'the owner: 3 rows (the ended pharmacy stays readable by its owner)'::text);
    oks := array_append(oks, n = 3); details := array_append(details, n::text);
    perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text, true);
    select count(*) into n from public.inventory where pharmacy_id in (a, b, e);
    names := array_append(names, 'an anonymous citizen: nothing'::text); oks := array_append(oks, n = 0); details := array_append(details, n::text);
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    begin select count(*) into n from public.inventory; got := 'read ' || n; exception when insufficient_privilege then got := 'refused'; end;
    names := array_append(names, 'without sign-in: refused'::text); oks := array_append(oks, got = 'refused'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);

    raise exception 'rollback_test';
  exception when others then
    if sqlerrm <> 'rollback_test' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
      oks := array_append(oks, false);
      details := array_append(details, 'SQLSTATE ' || sqlstate || ': ' || sqlerrm || ' (step: ' || step || ')');
    end if;
  end;
  return query select t.n, case when t.ok then 'نجح' else 'فشل' end, t.d
    from unnest(names, oks, details) with ordinality as t(n, ok, d, i) order by t.i;
end;
$fn$;
select * from pg_temp.test_068();
