-- Dawaï — test of 087_purchase_dci_invoice_address. Paste into the SQL Editor (after 087) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_087()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid();
  as_o text;
  a uuid; s1 uuid; m1 uuid; m2 uuid; i1 uuid := gen_random_uuid(); l1 uuid := gen_random_uuid(); l2 uuid := gen_random_uuid();
  j jsonb; got text;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't087.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"O 087"}');
    insert into public.pharmacies (name, quartier, owner_id, address, lat, lng)
    values ('Test 087', 'ksar', o, 'Rue 087, Ksar', 18.1, -15.97) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, o, 'owner', 'active')
    on conflict (pharmacy_id, user_id) do nothing;
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    insert into public.medicines (name, verified) values ('TESTDCI CATALOGUE', true) returning id into m1;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    s1 := public.save_supplier(a, null, 'ZZZ FOURNISSEUR 087');

    step := 'draft';
    perform public.save_purchase_draft(a, jsonb_build_object('id', i1, 'supplier_id', s1, 'ref', 'P-87', 'date', today, 'terms', 'cash',
      'version', 0, 'lines', jsonb_build_array(
        jsonb_build_object('id', l1, 'new_name', 'TESTDCI NOUVEAU', 'new_dci', '  Paracétamol   test ', 'quantity', 5, 'cost_total', 250, 'sale_price', 80),
        jsonb_build_object('id', l2, 'new_name', 'TESTDCI CATALOGUE', 'new_dci', 'Autre', 'quantity', 2, 'cost_total', 100, 'sale_price', 90))));
    j := public.get_purchase(a, i1);
    got := j -> 'lines' -> 0 ->> 'dci';
    names := array_append(names, 'the draft keeps the DCI, cleaned'::text); oks := array_append(oks, got = 'Paracétamol test'); details := array_append(details, got);

    step := 'approval';
    perform public.approve_purchase(a, i1, 1, 'cash');
    perform set_config('role', 'postgres', true);
    select m.id, m.dci into m2, got from public.medicines m where m.name = 'TESTDCI NOUVEAU' and m.proposed_by = a;
    names := array_append(names, 'the new medicine receives the DCI'::text); oks := array_append(oks, got is not distinct from 'Paracétamol test'); details := array_append(details, got);
    select m.dci into got from public.medicines m where m.id = m1;
    names := array_append(names, 'a catalogue medicine of the same name is not changed'::text); oks := array_append(oks, got is null); details := array_append(details, coalesce(got, 'null'));

    step := 'header';
    got := private.invoice_header(a) ->> 'address';
    names := array_append(names, 'the invoice header carries the address'::text); oks := array_append(oks, got = 'Rue 087, Ksar'); details := array_append(details, got);

    step := 'rights';
    names := array_append(names, 'anon cannot call, the functions stay private'::text);
    oks := array_append(oks, not has_function_privilege('anon', 'public.save_purchase_draft(uuid,jsonb)', 'execute')
      and not has_function_privilege('anon', 'public.get_purchase(uuid,uuid)', 'execute')
      and has_function_privilege('authenticated', 'public.save_purchase_draft(uuid,jsonb)', 'execute')
      and not has_function_privilege('authenticated', 'private.invoice_header(uuid)', 'execute')
      and not has_function_privilege('authenticated', 'private.purchase_product(uuid,text,text,text)', 'execute'));
    details := array_append(details, ''::text);

    raise exception 'rollback_test';
  exception
    when others then
      if sqlerrm <> 'rollback_test' then
        names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
        oks := array_append(oks, false);
        details := array_append(details, format('SQLSTATE %s: %s (after: %s)', sqlstate, sqlerrm, coalesce(names[array_length(names, 1)], step)));
      end if;
  end;
  return query
    select u.n, case when u.ok then 'نجح' else 'فشل' end, u.d
    from unnest(names, oks, details) as u(n, ok, d);
end;
$fn$;
select * from pg_temp.test_087();
