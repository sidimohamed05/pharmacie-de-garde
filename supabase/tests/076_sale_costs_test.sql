-- Dawaï — test of 076_sale_costs. Paste into the SQL Editor (after 076) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: 8 rows, all « نجح ».
create or replace function pg_temp.test_076()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid(); w uuid := gen_random_uuid(); v uuid := gen_random_uuid(); x uuid := gen_random_uuid();
  as_o text; as_w text; as_v text; as_x text;
  a uuid; m1 uuid; m2 uuid; m3 uuid;
  n integer; n2 integer; c numeric;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't076.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"O 076"}'),
      (w, 't076.w@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W 076"}'),
      (v, 't076.v@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"V 076","account_kind":"viewer"}'),
      (x, 't076.x@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"X 076"}');
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 076', 'ksar', o, 18.1, -15.97) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, o, 'owner', 'active'), (a, w, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    insert into public.medicines (name, form, verified) values ('TEST COUT 076 A', null, true) returning id into m1;
    insert into public.medicines (name, form, verified) values ('TEST COUT 076 B', null, true) returning id into m2;
    insert into public.medicines (name, form, verified) values ('TEST COUT 076 C', null, true) returning id into m3;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, m1, 10, 100), (a, m2, 10, 100), (a, m3, 10, 100);
    -- A: a last purchase price, and an older batch price that must not win. B: batches only. C: nothing known.
    insert into private.inventory_costs (pharmacy_id, medicine_id, unit_cost) values (a, m1, 70);
    insert into private.stock_batches (pharmacy_id, medicine_id, quantity, expires_on, unit_cost) values
      (a, m1, 2, current_date + 400, 55), (a, m2, 2, current_date + 500, 40), (a, m2, 2, current_date + 300, 45);
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    perform set_config('role', 'authenticated', true);

    step := 'worker';
    perform set_config('request.jwt.claims', as_w, true);
    select s.unit_cost into c from public.sale_costs(a) s where s.medicine_id = m1;
    names := array_append(names, 'a worker gets the last purchase price of the item (70)'::text);
    oks := array_append(oks, coalesce(c = 70, false)); details := array_append(details, coalesce(c::text, 'none'));
    select s.unit_cost into c from public.sale_costs(a) s where s.medicine_id = m2;
    names := array_append(names, 'without one: the latest dated batch that has a price (45)'::text);
    oks := array_append(oks, coalesce(c = 45, false)); details := array_append(details, coalesce(c::text, 'none'));
    select count(*), count(*) filter (where s.medicine_id = m3) into n, n2 from public.sale_costs(a) s;
    names := array_append(names, 'an item with no known price is not listed'::text);
    oks := array_append(oks, n = 2 and n2 = 0); details := array_append(details, n::text);
    select count(*) into n from public.stock_costs(a);
    names := array_append(names, 'stock_costs still gives a worker nothing'::text);
    oks := array_append(oks, n = 0); details := array_append(details, n::text);

    step := 'owner';
    perform set_config('request.jwt.claims', as_o, true);
    select count(*) into n from public.sale_costs(a);
    names := array_append(names, 'the owner gets the same list'::text);
    oks := array_append(oks, n = 2); details := array_append(details, n::text);

    step := 'viewer';
    perform set_config('request.jwt.claims', as_v, true);
    names := array_append(names, 'a viewer (does not sell) is refused'::text);
    begin
      perform public.sale_costs(a);
      oks := array_append(oks, false); details := array_append(details, 'accepted'::text);
    exception when raise_exception then
      oks := array_append(oks, sqlerrm = 'viewer_read_only'); details := array_append(details, sqlerrm);
    end;

    step := 'outsider';
    perform set_config('request.jwt.claims', as_x, true);
    names := array_append(names, 'another account is refused'::text);
    begin
      perform public.sale_costs(a);
      oks := array_append(oks, false); details := array_append(details, 'accepted'::text);
    exception when raise_exception then
      oks := array_append(oks, sqlerrm = 'not_member'); details := array_append(details, sqlerrm);
    end;

    step := 'anon';
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'anon cannot execute it'::text);
    oks := array_append(oks, not has_function_privilege('anon', 'public.sale_costs(uuid)', 'execute'));
    details := array_append(details, ''::text);

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'unexpected error'::text);
      oks := array_append(oks, false);
      details := array_append(details, sqlstate || ' ' || sqlerrm || ' @ ' || step);
    end if;
  end;
  return query
    select t.n, case when t.ok then 'نجح' else 'فشل' end, t.d
    from unnest(names, oks, details) as t(n, ok, d);
end;
$fn$;

select * from pg_temp.test_076();
