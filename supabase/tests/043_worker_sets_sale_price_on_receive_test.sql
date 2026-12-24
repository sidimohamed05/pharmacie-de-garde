-- Dawaï — test of 043_worker_sets_sale_price_on_receive. Paste into the SQL Editor (after 043) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Expected: every row « نجح ».
create or replace function pg_temp.test_043()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner
  w uuid := gen_random_uuid();   -- worker
  v uuid := gen_random_uuid();   -- viewer
  x uuid := gen_random_uuid();   -- outsider
  as_o text; as_w text; as_v text; as_x text;
  a uuid; med uuid;
  d date;
  got text;
  price numeric;
  def text;
begin
  d := private.today_nkc();
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't043.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 043"}'),
      (w, 't043.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 043"}'),
      (v, 't043.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 043","account_kind":"viewer"}'),
      (x, 't043.outsider@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Outsider 043"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 043 A', 'ksar', o) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, w, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'admin');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days' where pharmacy_id = a;
    insert into public.medicines (name, form) values ('Test043 Med', 'tab') returning id into med;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;

    -- The patched function no longer has the owner-only price check.
    select pg_get_functiondef('public.add_stock_batch(uuid, uuid, integer, date, text, numeric, numeric)'::regprocedure) into def;
    names := array_append(names, 'add_stock_batch: no more not_owner check'::text);
    oks := array_append(oks, def not like '%not_owner%'); details := array_append(details, ''::text);

    perform set_config('role', 'authenticated', true);

    -- Owner receives with a sale price: still works.
    perform set_config('request.jwt.claims', as_o, true);
    perform public.add_stock_batch(a, med, 5, d + 60, 'A', 650, 500);
    perform set_config('role', 'postgres', true);
    select sale_price into price from public.inventory where pharmacy_id = a and medicine_id = med;
    names := array_append(names, 'owner: sale price 650 saved'::text);
    oks := array_append(oks, price = 650); details := array_append(details, price::text);

    -- Worker receives with a different sale price: accepted, price changes.
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_w, true);
    perform public.add_stock_batch(a, med, 5, d + 90, 'B', 700, 550);
    perform set_config('role', 'postgres', true);
    select sale_price into price from public.inventory where pharmacy_id = a and medicine_id = med;
    names := array_append(names, 'worker: sale price 700 accepted and saved'::text);
    oks := array_append(oks, price = 700); details := array_append(details, price::text);

    -- Worker without a sale price: price kept.
    perform set_config('role', 'authenticated', true);
    perform public.add_stock_batch(a, med, 1, d + 90, 'B', null, 550);
    perform set_config('role', 'postgres', true);
    select sale_price into price from public.inventory where pharmacy_id = a and medicine_id = med;
    names := array_append(names, 'worker: no sale price given keeps 700'::text);
    oks := array_append(oks, price = 700); details := array_append(details, price::text);

    -- Bad price refused, viewer and outsider refused.
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_w, true);
    begin perform public.add_stock_batch(a, med, 1, d + 90, 'B', 0, 550); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.add_stock_batch(a, med, 1, d + 90, 'B', 800, 550); got := got || ' / no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.add_stock_batch(a, med, 1, d + 90, 'B', 800, 550); got := got || ' / no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('role', 'postgres', true);
    select sale_price into price from public.inventory where pharmacy_id = a and medicine_id = med;
    names := array_append(names, 'invalid price refused; viewer and outsider refused; price still 700'::text);
    oks := array_append(oks, price = 700 and got not like '%no error%'); details := array_append(details, (got || ' | ' || price)::text);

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

select * from pg_temp.test_043();
