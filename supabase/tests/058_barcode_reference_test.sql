-- Dawaï — test of 058_barcode_reference. Paste into the SQL Editor (after 058) and run. It does not need the BDPM parts
-- (it uses its own made-up codes). Everything it creates is rolled back. Expected: every row « نجح ».
create or replace function pg_temp.test_058()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid();
  w uuid := gen_random_uuid();
  v uuid := gen_random_uuid();
  x uuid := gen_random_uuid();
  as_o text; as_w text; as_v text; as_x text;
  a uuid; b uuid; m1 uuid; med uuid;
  -- codes that do not exist anywhere (prefix 999…)
  c1 text := '9990000000017'; c2 text := '9990000000024'; c3 text := '9990000000031'; c4 text := '9990000000048';
  j jsonb; got text;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't058.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 058"}'),
      (w, 't058.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 058"}'),
      (v, 't058.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 058","account_kind":"viewer"}'),
      (x, 't058.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 058"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 058', 'ksar', o) returning id into a;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 058 B', 'ksar', x) returning id into b;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, w, 'worker', 'active'), (b, x, 'owner', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id in (a, b);
    insert into public.medicines (name, verified) values ('TEST058 OFFICIEL', true) returning id into m1;
    insert into private.reference_codes (cip13, name, dci, form) values
      (c1, 'TEST058 REFERENCE 500 mg', 'Paracétamol', 'comprimé'), (c2, 'TEST058 AUTRE', null, null);
    insert into private.barcode_codes (code, medicine_id, status, source) values (c2, m1, 'official', 'admin');
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);

    step := 'identify';
    j := public.identify_barcode(a, c1);
    names := array_append(names, 'unknown to the dictionary: the BDPM name, form and source'::text);
    oks := array_append(oks, j ->> 'state' = 'reference' and j ->> 'source' = 'bdpm' and j ->> 'name' = 'TEST058 REFERENCE 500 mg' and j ->> 'form' = 'comprimé');
    details := array_append(details, j::text);
    j := public.identify_barcode(a, c2);
    names := array_append(names, 'an official code wins over the BDPM'::text);
    oks := array_append(oks, j ->> 'state' = 'official' and j -> 'medicine' ->> 'id' = m1::text); details := array_append(details, j::text);
    j := public.identify_barcode(a, c3);
    names := array_append(names, 'in no source: unknown, Open Beauty Facts may be asked'::text);
    oks := array_append(oks, j ->> 'state' = 'unknown' and (j ->> 'ask_external')::boolean); details := array_append(details, j::text);
    j := public.identify_barcode(a, '2990000000015');
    names := array_append(names, 'a shop''s internal code (prefix 2) is never sent outside'::text);
    oks := array_append(oks, j ->> 'state' = 'unknown' and not (j ->> 'ask_external')::boolean); details := array_append(details, j::text);

    step := 'add';
    j := public.add_barcode_product(a, c1);
    med := (j ->> 'id')::uuid;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'one confirmation: product added to the pharmacy with that name, code in the dictionary'::text);
    oks := array_append(oks, j ->> 'name' = 'TEST058 REFERENCE 500 mg'
      and exists (select 1 from public.inventory where pharmacy_id = a and medicine_id = med and quantity = 0)
      and exists (select 1 from private.barcode_codes where code = c1 and medicine_id = med and status = 'suggested'));
    details := array_append(details, j::text);
    names := array_append(names, 'it is a product of the pharmacy, not a registry medicine'::text);
    oks := array_append(oks, exists (select 1 from public.medicines where id = med and not verified and proposed_by = a));
    details := array_append(details, med::text);
    perform set_config('role', 'authenticated', true);
    j := public.identify_barcode(a, c1);
    names := array_append(names, 'next scan opens it at once'::text);
    oks := array_append(oks, j ->> 'state' = 'mine' and j -> 'medicine' ->> 'id' = med::text); details := array_append(details, j::text);

    perform set_config('request.jwt.claims', as_x, true);
    perform public.add_barcode_product(b, c1);
    j := public.identify_barcode(b, c1);
    names := array_append(names, 'a second pharmacy confirms: same medicine, code confirmed'::text);
    oks := array_append(oks, j ->> 'state' = 'confirmed' and j -> 'medicine' ->> 'id' = med::text); details := array_append(details, j::text);

    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.add_barcode_product(a, c2); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'an outside source never changes an official code'::text);
    oks := array_append(oks, got = 'barcode_official'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'refused: no product left behind'::text);
    oks := array_append(oks, not exists (select 1 from public.medicines where name = 'TEST058 AUTRE'));
    details := array_append(details, (select medicine_id::text from private.barcode_codes where code = c2));
    perform set_config('role', 'authenticated', true);

    begin perform public.add_barcode_product(a, c3); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'no source and no typed name: nothing is guessed'::text);
    oks := array_append(oks, got = 'barcode_unknown'); details := array_append(details, got);
    j := public.add_barcode_product(a, c3, ' TEST058  Saisi ', 'Crème');
    names := array_append(names, 'the name typed once is learnt'::text);
    oks := array_append(oks, j ->> 'name' = 'TEST058 Saisi' and public.identify_barcode(a, c3) ->> 'state' = 'mine');
    details := array_append(details, j::text);

    step := 'external';
    begin perform public.store_external_product(c4, true, 'Hack', 'x'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a client cannot write an outside answer'::text);
    oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got);
    perform set_config('role', 'service_role', true);
    perform public.store_external_product(c4, true, 'TEST058 Crème mains', 'Marque');
    perform public.store_external_product(c3 , false);
    perform public.store_external_product('9990000000055', false);
    perform set_config('role', 'authenticated', true);
    j := public.identify_barcode(a, c4);
    names := array_append(names, 'Open Beauty Facts answer: name, brand, source; nothing added by itself'::text);
    oks := array_append(oks, j ->> 'state' = 'reference' and j ->> 'source' = 'openbeautyfacts' and j ->> 'brand' = 'Marque');
    details := array_append(details, j::text);
    j := public.add_barcode_product(a, c4);
    names := array_append(names, 'added after confirmation with « name — brand »'::text);
    oks := array_append(oks, j ->> 'name' = 'TEST058 Crème mains — Marque'); details := array_append(details, j::text);
    j := public.identify_barcode(a, '9990000000055');
    names := array_append(names, 'a « not found » answer is kept: not asked again'::text);
    oks := array_append(oks, j ->> 'state' = 'unknown' and not (j ->> 'ask_external')::boolean); details := array_append(details, j::text);

    step := 'rights';
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.identify_barcode(a, c1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'viewer cannot identify or add'::text);
    oks := array_append(oks, got = 'viewer_read_only'); details := array_append(details, got);
    perform set_config('request.jwt.claims', json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', true)::text, true);
    begin perform public.add_barcode_product(a, c1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anonymous refused'::text); oks := array_append(oks, got = 'anonymous_not_allowed'); details := array_append(details, got);

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
      oks := array_append(oks, false);
      details := array_append(details, format('SQLSTATE %s: %s (step: %s, after: %s)', sqlstate, sqlerrm, step,
        coalesce(names[array_length(names, 1)], 'setup')));
    end if;
  end;
  return query
    select t.t_name, case when t.t_ok then 'نجح' else 'فشل' end, t.t_detail
    from unnest(names, oks, details) with ordinality as t(t_name, t_ok, t_detail, t_i)
    order by t.t_i;
end;
$fn$;

select * from pg_temp.test_058();
