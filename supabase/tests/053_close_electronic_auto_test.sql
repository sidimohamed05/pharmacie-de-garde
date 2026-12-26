-- Dawaï — test of 053_close_electronic_auto. Paste into the SQL Editor (after 053) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_053()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid();     -- owner
  c uuid := gen_random_uuid();     -- co-owner
  w uuid := gen_random_uuid();     -- worker
  w2 uuid := gen_random_uuid();    -- another worker
  v uuid := gen_random_uuid();     -- viewer
  x uuid := gen_random_uuid();     -- stranger
  as_o text; as_c text; as_w text; as_w2 text; as_v text; as_x text;
  a uuid; m1 uuid;
  k1 uuid := gen_random_uuid(); k2 uuid := gen_random_uuid(); k3 uuid := gen_random_uuid();
  j jsonb; t jsonb; got text; n int; q numeric;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
  cl uuid := gen_random_uuid(); cl2 uuid := gen_random_uuid();
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't053.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 053"}'),
      (c, 't053.co@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Co 053"}'),
      (w, 't053.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 053"}'),
      (w2, 't053.worker2@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker2 053"}'),
      (v, 't053.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 053","account_kind":"viewer"}'),
      (x, 't053.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 053"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 053', 'ksar', o) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, c, 'co_owner', 'active'), (a, w, 'worker', 'active'), (a, w2, 'worker', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days' where pharmacy_id = a;
    insert into public.medicines (name, verified) values ('TEST053 A', true) returning id into m1;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, m1, 20, 100);
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w2 := json_build_object('sub', w2, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;

    -- ------------------------------------------------------------------ A. the closing
    step := 'close';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    perform public.set_sale_settings(a, false, 0, '[{"code":"bankily","enabled":true},{"code":"masrvi","enabled":true}]');
    perform set_config('request.jwt.claims', as_w, true);
    -- k1 = 200 cash, k2 = 100 Bankily, k3 = 100 Masrvi.
    perform public.sell_cart(a, k1, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 2)), 0, '[{"method":"cash","amount":200}]');
    perform public.sell_cart(a, k2, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0, '[{"method":"bankily","amount":100}]');
    perform public.sell_cart(a, k3, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 1)), 0, '[{"method":"masrvi","amount":100}]');
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.close_cash(a, today, '[{"method":"bankily","counted":100}]'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the expected cash must still be counted'::text);
    oks := array_append(oks, got = 'invalid_closing'); details := array_append(details, got);
    -- Cash 200 counted, Masrvi typed (90 instead of 100), Bankily left to itself.
    perform public.close_cash(a, today, '[{"method":"cash","counted":200},{"method":"masrvi","counted":90}]', null, cl);
    t := public.cash_day(a, today) -> 'closes' -> 0;
    names := array_append(names, 'Bankily counts itself (difference 0); the typed Masrvi stays (-10); cash as counted'::text);
    oks := array_append(oks, jsonb_array_length(t -> 'lines') = 3
      and exists (select 1 from jsonb_array_elements(t -> 'lines') l where l.value ->> 'method' = 'bankily'
                  and (l.value ->> 'counted')::numeric = 100 and (l.value ->> 'difference')::numeric = 0)
      and exists (select 1 from jsonb_array_elements(t -> 'lines') l where l.value ->> 'method' = 'masrvi' and (l.value ->> 'difference')::numeric = -10)
      and exists (select 1 from jsonb_array_elements(t -> 'lines') l where l.value ->> 'method' = 'cash' and (l.value ->> 'difference')::numeric = 0)
      and jsonb_array_length(t -> 'changed_ids') = 0);
    details := array_append(details, (t -> 'lines')::text);

    -- ------------------------------------------------------------------ B. corrections after the closing
    step := 'change';
    perform public.change_sale_payments(a, k1, '[{"method":"bankily","amount":200}]', true);
    t := public.cash_day(a, today) -> 'closes' -> 0;
    names := array_append(names, 'cash to Bankily: no false difference on Bankily, a real one on cash (+200 counted over 0)'::text);
    oks := array_append(oks, exists (select 1 from jsonb_array_elements(t -> 'lines') l where l.value ->> 'method' = 'bankily'
                  and (l.value ->> 'expected')::numeric = 300 and (l.value ->> 'difference')::numeric = 0)
      and exists (select 1 from jsonb_array_elements(t -> 'lines') l where l.value ->> 'method' = 'cash'
                  and (l.value ->> 'expected')::numeric = 0 and (l.value ->> 'difference')::numeric = 200));
    details := array_append(details, (t -> 'lines')::text);
    names := array_append(names, 'the closing lists the corrected sale'::text);
    oks := array_append(oks, t -> 'changed_ids' = jsonb_build_array(k1)); details := array_append(details, (t -> 'changed_ids')::text);
    perform public.change_sale_payments(a, k1, '[{"method":"cash","amount":200}]', true);
    perform public.change_sale_payments(a, k1, '[{"method":"masrvi","amount":200}]', true);
    t := public.cash_day(a, today) -> 'closes' -> 0;
    names := array_append(names, 'a typed amount is never rewritten (Masrvi 90 counted, 300 expected)'::text);
    oks := array_append(oks, exists (select 1 from jsonb_array_elements(t -> 'lines') l where l.value ->> 'method' = 'masrvi'
                  and (l.value ->> 'counted')::numeric = 90 and (l.value ->> 'difference')::numeric = -210));
    details := array_append(details, (t -> 'lines')::text);
    names := array_append(names, 'one sale corrected three times counts once'::text);
    oks := array_append(oks, jsonb_array_length(t -> 'changed_ids') = 1); details := array_append(details, (t -> 'changed_ids')::text);
    perform public.change_sale_payments(a, k2, '[{"method":"cash","amount":100}]', true);
    t := public.cash_day(a, today) -> 'closes' -> 0;
    names := array_append(names, 'Bankily to cash: cash is now short (expected 100), Bankily still 0; two sales listed'::text);
    oks := array_append(oks, exists (select 1 from jsonb_array_elements(t -> 'lines') l where l.value ->> 'method' = 'cash'
                  and (l.value ->> 'difference')::numeric = 100)
      and exists (select 1 from jsonb_array_elements(t -> 'lines') l where l.value ->> 'method' = 'bankily' and (l.value ->> 'difference')::numeric = 0)
      and jsonb_array_length(t -> 'changed_ids') = 2);
    details := array_append(details, (t -> 'lines')::text);

    -- A day of electronic money only closes without typing anything.
    step := 'electronic';
    perform public.change_sale_payments(a, k2, '[{"method":"bankily","amount":100}]', true);
    perform public.close_cash(a, today, '[]', null, cl2);
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.cash_close_lines where close_id = cl2 and difference = 0 and not typed;
    names := array_append(names, 'nothing typed: every electronic method closes at 0'::text);
    oks := array_append(oks, n = 2); details := array_append(details, n::text);
    names := array_append(names, 'clients still cannot read the closing lines'::text);
    oks := array_append(oks, not has_table_privilege('authenticated', 'private.cash_close_lines', 'select')
      and not has_function_privilege('anon', 'public.close_cash(uuid,date,jsonb,text,uuid)', 'execute'));
    details := array_append(details, 'privileges');

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
      oks := array_append(oks, false);
      details := array_append(details, format('SQLSTATE %s: %s (step: %s, after: %s)', sqlstate, sqlerrm, step,
        coalesce(names[array_length(names, 1) - 1], 'setup')));
    end if;
  end;

  perform set_config('role', 'postgres', true);
  return query
    select r.t_name, case when r.t_ok then 'نجح' else 'فشل' end, r.t_detail
    from unnest(names, oks, details) as r(t_name, t_ok, t_detail);
end;
$fn$;

select * from pg_temp.test_053();
