-- Dawaï — test of 075_viewer_daily_net. Paste into the SQL Editor (after 075) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: 4 rows, all « نجح ».
create or replace function pg_temp.test_075()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid(); v uuid := gen_random_uuid();
  as_o text; a uuid; m uuid;
  t1 uuid := gen_random_uuid(); t2 uuid := gen_random_uuid(); t3 uuid := gen_random_uuid();
  l1 uuid; j jsonb;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't075.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"O 075"}'),
      (v, 't075.v@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"V 075","account_kind":"viewer"}');
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 075', 'ksar', o, 18.1, -15.97) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, o, 'owner', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    insert into public.medicines (name, form, verified) values ('TEST RESUME 075', null, true) returning id into m;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, m, 50, 100);
    insert into private.viewer_prefs (user_id, daily_summary) values (v, true)
    on conflict (user_id) do update set daily_summary = true;
    insert into private.push_tokens (user_id, token, platform) values (v, 't075-' || v, 'android');
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);

    -- Today: 3 boxes (300) and 1 box (100). One box of the first and all of the second come back: 200 left.
    step := 'sales';
    perform public.sell_cart(a, t1, jsonb_build_array(jsonb_build_object('medicine_id', m, 'quantity', 3)), 0,
                             '[{"method":"cash","amount":300}]');
    perform public.sell_cart(a, t2, jsonb_build_array(jsonb_build_object('medicine_id', m, 'quantity', 1)), 0,
                             '[{"method":"cash","amount":100}]');
    select (l ->> 'sale_id')::uuid into l1 from jsonb_array_elements(public.sale_tickets(a, current_date - 1, current_date + 1, null, null, 50) -> 'tickets') e,
      jsonb_array_elements(e -> 'lines') l where (e ->> 'id')::uuid = t1;
    step := 'returns';
    perform public.return_sale(a, gen_random_uuid(), t1, jsonb_build_array(jsonb_build_object('sale_id', l1, 'quantity', 1)));
    perform public.return_sale(a, gen_random_uuid(), t2);

    step := 'summary';
    perform set_config('role', 'postgres', true);
    perform private.queue_viewer_daily();
    select p.args into j from public.push_outbox p where p.user_id = v and p.kind = 'viewer_daily';
    names := array_append(names, 'partial return and cancellation are taken off the revenue (200, not 400)'::text);
    oks := array_append(oks, coalesce((j ->> 'revenue')::int = 200, false)); details := array_append(details, coalesce(j::text, 'no push'));
    names := array_append(names, 'the number of sales is counted as the statistics count it (2)'::text);
    oks := array_append(oks, coalesce((j ->> 'sales')::int = 2 and (j ->> 'pharmacies')::int = 1, false));
    details := array_append(details, coalesce(j::text, 'no push'));

    -- A sale of two days ago cancelled today is taken off today.
    step := 'older sale';
    delete from public.push_outbox where user_id = v;
    delete from private.viewer_daily_sent where user_id = v;
    perform set_config('role', 'authenticated', true);
    perform public.sell_cart(a, t3, jsonb_build_array(jsonb_build_object('medicine_id', m, 'quantity', 1)), 0,
                             '[{"method":"cash","amount":100}]', null, now() - interval '2 days');
    perform public.return_sale(a, gen_random_uuid(), t3);
    perform set_config('role', 'postgres', true);
    perform private.queue_viewer_daily();
    select p.args into j from public.push_outbox p where p.user_id = v and p.kind = 'viewer_daily';
    names := array_append(names, 'an older sale given back today lowers today (100)'::text);
    oks := array_append(oks, coalesce((j ->> 'revenue')::int = 100, false)); details := array_append(details, coalesce(j::text, 'no push'));

    names := array_append(names, 'no client can call the summary'::text);
    oks := array_append(oks, not has_function_privilege('authenticated', 'private.queue_viewer_daily()', 'execute')
      and not has_function_privilege('anon', 'private.queue_viewer_daily()', 'execute'));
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
    select x.n, case when x.ok then 'نجح' else 'فشل' end, x.d
    from unnest(names, oks, details) as x(n, ok, d);
end;
$fn$;

select * from pg_temp.test_075();
