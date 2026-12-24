-- Dawaï — test of 041_worker_own_sales. Paste into the SQL Editor (after 041) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Expected: every row « نجح ».
create or replace function pg_temp.test_041()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner of A; sold 1 box
  w uuid := gen_random_uuid();   -- worker of A; sold 2 boxes
  w2 uuid := gen_random_uuid();  -- second worker of A; sold 3 boxes
  v uuid := gen_random_uuid();   -- viewer of A
  as_o text; as_w text; as_w2 text; as_v text;
  a uuid; med uuid;
  d date;
  n int; n2 int; n3 int; n4 int; n5 int;
  got text;
begin
  d := private.today_nkc();
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't041.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 041"}'),
      (w, 't041.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 041"}'),
      (w2, 't041.worker2@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker2 041"}'),
      (v, 't041.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 041","account_kind":"viewer"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 041 A', 'ksar', o) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, w, 'worker', 'active'), (a, w2, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'admin');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days' where pharmacy_id = a;
    insert into public.medicines (name, form) values ('Test041 Med', 'tab') returning id into med;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, med, 0, 10);
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w2 := json_build_object('sub', w2, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    perform public.add_stock_batch(a, med, 20, current_date + 400, null, null, 6);
    perform public.sell_medicine(a, null, 1, med);
    perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_medicine(a, null, 2, med);
    perform set_config('request.jwt.claims', as_w2, true);
    perform public.sell_medicine(a, null, 3, med);

    -- Worker 1: only his own row, whatever the filter says.
    perform set_config('request.jwt.claims', as_w, true);
    select count(*), count(distinct t.seller_id), max(t.total_count), count(t.unit_cost), count(t.profit)
      into n, n2, n3, n4, n5 from public.pharmacy_transactions(a, d - 1, d + 1) t;
    names := array_append(names, 'worker: no filter -> 1 row, his own, total_count 1, no purchase price / profit'::text);
    oks := array_append(oks, n = 1 and n2 = 1 and n3 = 1 and n4 = 0 and n5 = 0); details := array_append(details, n || '/' || n2 || '/' || n3 || '/' || n4 || '/' || n5);
    select count(*) into n from public.pharmacy_transactions(a, d - 1, d + 1, w2) t;
    names := array_append(names, 'worker: asking for a colleague''s sales (p_seller) returns nothing of his'::text);
    oks := array_append(oks, n = 1 and not exists (select 1 from public.pharmacy_transactions(a, d - 1, d + 1, w2) t where t.seller_id <> w));
    details := array_append(details, n::text);
    select count(*) into n from public.pharmacy_transactions(a, d - 1, d + 1, o) t where t.seller_id = o;
    names := array_append(names, 'worker: asking for the owner''s sales returns none of them'::text);
    oks := array_append(oks, n = 0); details := array_append(details, n::text);
    select count(*), min(t.name) into n, got from public.pharmacy_sellers(a, d - 1, d + 1) t;
    names := array_append(names, 'worker: sellers list = himself only'::text);
    oks := array_append(oks, n = 1 and exists (select 1 from public.pharmacy_sellers(a, d - 1, d + 1) t where t.user_id = w));
    details := array_append(details, n::text);

    -- Worker 2 sees only his own too.
    perform set_config('request.jwt.claims', as_w2, true);
    select count(*), min(t.quantity) into n, n2 from public.pharmacy_transactions(a, d - 1, d + 1) t;
    names := array_append(names, 'worker 2: 1 row (his 3 boxes)'::text);
    oks := array_append(oks, n = 1 and n2 = 3); details := array_append(details, n || '/' || n2);

    -- Owner and viewer: everything, with money.
    perform set_config('request.jwt.claims', as_o, true);
    select count(*), count(t.profit) into n, n2 from public.pharmacy_transactions(a, d - 1, d + 1) t;
    select count(*) into n3 from public.pharmacy_sellers(a, d - 1, d + 1);
    names := array_append(names, 'owner: 3 transactions with profit; 3 sellers'::text);
    oks := array_append(oks, n = 3 and n2 = 3 and n3 = 3); details := array_append(details, n || '/' || n2 || '/' || n3);
    select count(*) into n from public.pharmacy_transactions(a, d - 1, d + 1, w) t;
    names := array_append(names, 'owner: filter by one seller still works (1 row)'::text);
    oks := array_append(oks, n = 1); details := array_append(details, n::text);
    perform set_config('request.jwt.claims', as_v, true);
    select count(*), count(t.profit) into n, n2 from public.pharmacy_transactions(a, d - 1, d + 1) t;
    select count(*) into n3 from public.pharmacy_sellers(a, d - 1, d + 1);
    names := array_append(names, 'viewer: 3 transactions with profit; 3 sellers'::text);
    oks := array_append(oks, n = 3 and n2 = 3 and n3 = 3); details := array_append(details, n || '/' || n2 || '/' || n3);

    -- Rules of 040 still hold.
    begin perform public.pharmacy_transactions(a, d + 1, d - 1); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'reversed period still refused (invalid_period)'::text);
    oks := array_append(oks, got = 'invalid_period'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'grants unchanged: anon cannot execute, authenticated can (public versions)'::text);
    oks := array_append(oks, not has_function_privilege('anon', 'public.pharmacy_transactions(uuid, date, date, uuid, text, integer, integer)', 'execute')
                             and has_function_privilege('authenticated', 'public.pharmacy_transactions(uuid, date, date, uuid, text, integer, integer)', 'execute')
                             and not has_function_privilege('authenticated', 'private.pharmacy_transactions(uuid, date, date, uuid, text, integer, integer)', 'execute'));
    details := array_append(details, 'privileges'::text);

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

select * from pg_temp.test_041();
