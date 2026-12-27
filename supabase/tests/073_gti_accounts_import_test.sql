-- Dawaï — test of 073_gti_accounts_import. Paste into the SQL Editor (after 073) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_073()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid();
  a uuid; s1 uuid; c1 uuid;
  j jsonb; rows1 jsonb; got text; n int; m int;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't073.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 073"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 073', 'ksar', o) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, o, 'owner', 'active');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    -- Already there: a supplier without a balance, a customer whose balance the owner typed.
    insert into private.suppliers (pharmacy_id, name, name_key) values (a, 'Grossiste Alpha', private.supplier_key('Grossiste Alpha'))
    returning id into s1;
    insert into private.customers (pharmacy_id, name, name_key, opening_balance, opening_date, opening_set_at)
    values (a, 'Client Beta', private.supplier_key('Client Beta'), 70, today - 5, now()) returning id into c1;
    rows1 := jsonb_build_array(
      jsonb_build_object('kind', 'supplier', 'name', 'GROSSISTE  ALPHA', 'phone', '+22222111111', 'balance', 1500.5),
      jsonb_build_object('kind', 'supplier', 'name', 'Grossiste Gamma', 'phone', '', 'balance', 200),
      jsonb_build_object('kind', 'customer', 'name', 'Client Beta', 'phone', '', 'balance', 999),
      jsonb_build_object('kind', 'customer', 'name', 'Client Delta', 'phone', '+22233111111', 'balance', 40.25));

    step := 'preview';
    j := private.import_gti_accounts(a, today, rows1);
    select count(*) into n from private.suppliers where pharmacy_id = a;
    names := array_append(names, 'preview counts and writes nothing'::text);
    oks := array_append(oks, n = 1 and not (j ->> 'applied')::boolean
      and j -> 'supplier' = '{"created":1,"balance_added":1,"kept":0,"archived":0}'::jsonb
      and j -> 'customer' = '{"created":1,"balance_added":0,"kept":1,"archived":0}'::jsonb);
    details := array_append(details, j::text);

    step := 'apply';
    j := private.import_gti_accounts(a, today, rows1, true);
    names := array_append(names, 'the existing supplier gets balance, date and phone, under its own name'::text);
    oks := array_append(oks, exists (select 1 from private.suppliers where id = s1 and name = 'Grossiste Alpha'
      and opening_balance = 1500.5 and opening_date = today and opening_set_at is not null and phone = '+22222111111'));
    details := array_append(details, j::text);
    names := array_append(names, 'a balance typed before is not overwritten'::text);
    oks := array_append(oks, private.customer_balance(c1) = 70); details := array_append(details, private.customer_balance(c1)::text);
    select count(*) into n from private.suppliers where pharmacy_id = a;
    select count(*) into m from private.customers where pharmacy_id = a;
    names := array_append(names, 'two suppliers, two customers'::text);
    oks := array_append(oks, n = 2 and m = 2); details := array_append(details, n || ' / ' || m);
    perform set_config('request.jwt.claims', json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    perform set_config('role', 'authenticated', true);
    j := public.party_summary(a);
    names := array_append(names, 'the app shows the debts: 1700.5 to suppliers, 110.25 from customers'::text);
    oks := array_append(oks, (j ->> 'owed_suppliers')::numeric = 1700.5 and (j ->> 'owed_by_customers')::numeric = 110.25);
    details := array_append(details, j::text);
    step := 'client refused';
    begin perform private.import_gti_accounts(a, today, rows1, true); got := 'no error'; exception when others then got := sqlstate; end;
    names := array_append(names, 'a signed-in owner cannot call it'::text); oks := array_append(oks, got = '42501'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);

    step := 'again';
    j := private.import_gti_accounts(a, today, rows1, true);
    select count(*) into n from private.suppliers where pharmacy_id = a;
    names := array_append(names, 'a second run changes nothing'::text);
    oks := array_append(oks, n = 2 and j -> 'supplier' = '{"created":0,"balance_added":0,"kept":2,"archived":0}'::jsonb
      and j -> 'customer' = '{"created":0,"balance_added":0,"kept":2,"archived":0}'::jsonb);
    details := array_append(details, j::text);

    step := 'archived';
    update private.customers set archived_at = now() where id = c1;
    j := private.import_gti_accounts(a, today, rows1);
    names := array_append(names, 'an archived party is counted apart'::text);
    oks := array_append(oks, (j -> 'customer' ->> 'archived')::int = 1); details := array_append(details, j::text);

    step := 'bad input';
    got := '';
    begin perform private.import_gti_accounts(gen_random_uuid(), today, rows1, true); got := got || 'OK ';
    exception when others then got := got || sqlerrm || ' '; end;
    begin perform private.import_gti_accounts(a, today + 1, rows1, true); got := got || 'OK ';
    exception when others then got := got || sqlerrm || ' '; end;
    begin perform private.import_gti_accounts(a, today, jsonb_build_array(
        jsonb_build_object('kind', 'supplier', 'name', 'Epsilon', 'phone', '', 'balance', 10),
        jsonb_build_object('kind', 'supplier', 'name', 'Negative', 'phone', '', 'balance', -5)), true); got := got || 'OK ';
    exception when others then got := got || sqlerrm || ' '; end;
    begin perform private.import_gti_accounts(a, today, jsonb_build_array(
        jsonb_build_object('kind', 'supplier', 'name', 'Epsilon', 'phone', '', 'balance', 10),
        jsonb_build_object('kind', 'supplier', 'name', 'EPSILON', 'phone', '', 'balance', 20)), true); got := got || 'OK';
    exception when others then got := got || sqlerrm; end;
    select count(*) into n from private.suppliers where pharmacy_id = a;
    names := array_append(names, 'unknown pharmacy, future date, negative balance, same name twice: refused, nothing written'::text);
    oks := array_append(oks, got = 'pharmacy_not_found invalid_date invalid_rows duplicate_party' and n = 2);
    details := array_append(details, got);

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

select * from pg_temp.test_073();
