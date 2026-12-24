-- Dawaï — test of 042_viewer_no_reservations. Paste into the SQL Editor (after 042) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Expected: every row « نجح ».
create or replace function pg_temp.test_042()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner of A
  w uuid := gen_random_uuid();   -- worker of A
  v uuid := gen_random_uuid();   -- viewer of A
  c uuid := gen_random_uuid();   -- citizen
  as_o text; as_w text; as_v text; as_c text;
  a uuid; med uuid;
  n int; n2 int;
  d date;
  got text;
begin
  d := private.today_nkc();
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't042.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 042"}'),
      (w, 't042.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 042"}'),
      (v, 't042.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 042","account_kind":"viewer"}'),
      (c, 't042.citizen@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Citizen 042"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 042 A', 'ksar', o) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, w, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'admin');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days' where pharmacy_id = a;
    insert into public.medicines (name, form) values ('Test042 Med', 'tab') returning id into med;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, med, 10, 10);
    -- Row written as the table owner (bypasses the RPC rules; only the read policy is under test).
    insert into public.reservations (code, pharmacy_id, medicine_id, user_id, quantity, status, customer_name, customer_phone)
      values ('DW-T042', a, med, c, 1, 'pending', 'Citizen 042', '+22222456789');
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', false)::text;
    perform set_config('role', 'authenticated', true);

    perform set_config('request.jwt.claims', as_v, true);
    select count(*) into n from public.reservations where pharmacy_id = a;
    names := array_append(names, 'viewer: reads no reservation row'::text);
    oks := array_append(oks, n = 0); details := array_append(details, n::text);

    perform set_config('request.jwt.claims', as_o, true);
    select count(*) into n from public.reservations where pharmacy_id = a;
    names := array_append(names, 'owner: still reads the row'::text);
    oks := array_append(oks, n = 1); details := array_append(details, n::text);

    perform set_config('request.jwt.claims', as_w, true);
    select count(*) into n from public.reservations where pharmacy_id = a;
    names := array_append(names, 'worker: still reads the row'::text);
    oks := array_append(oks, n = 1); details := array_append(details, n::text);

    perform set_config('request.jwt.claims', as_c, true);
    select count(*) into n from public.reservations where pharmacy_id = a;
    names := array_append(names, 'citizen: still reads his own row'::text);
    oks := array_append(oks, n = 1); details := array_append(details, n::text);

    -- Aggregated counts still work for the viewer, with no name or phone in them.
    perform set_config('request.jwt.claims', as_v, true);
    select (public.pharmacy_stats(a, d - 1, d + 1)->'reservations'->>'total')::int,
           (public.pharmacy_stats(a, d - 1, d + 1)::text ~* '(Citizen 042|22456789|DW-T042)')::int
      into n, n2;
    names := array_append(names, 'viewer: stats give the reservation counts (1), without name or phone'::text);
    oks := array_append(oks, n = 1 and n2 = 0); details := array_append(details, n || '/' || n2);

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

select * from pg_temp.test_042();
