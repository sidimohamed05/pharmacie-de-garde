-- Dawaï — test of 006_sell, with the rules of 018 (linked barcodes stay in the pharmacy).
-- Paste into the SQL Editor (after 018) and run.
-- Everything it creates is rolled back; only the result table is returned.
create or replace function pg_temp.test_006()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  a uuid := gen_random_uuid();  -- owner
  w uuid := gen_random_uuid();  -- active worker
  x uuid := gen_random_uuid();  -- outsider (owner of another pharmacy)
  ph uuid;
  ph2 uuid;
  med uuid;    -- linked + stocked
  med2 uuid;   -- no barcode, not in this stock list
  med3 uuid;   -- shared catalog, shared barcode bc2, not in this stock list
  bc text := '6118000000017';
  bc2 text := '6118000000024';
  r jsonb;
  got text;
  q int;
  b boolean;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    insert into auth.users (id, email, aud, role, raw_user_meta_data) values
      (a, 't006.owner@dawai.test',  'authenticated', 'authenticated', '{"full_name":"Owner"}'),
      (w, 't006.worker@dawai.test', 'authenticated', 'authenticated', '{"full_name":"Worker"}'),
      (x, 't006.other@dawai.test',  'authenticated', 'authenticated', '{"full_name":"Other"}');

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    ph := (public.create_pharmacy('Pharmacie Test 006', 'ksar', null, '+22222456789', null, 18.1, -15.98, null) ->> 'id')::uuid;
    med := (public.add_medicine(ph, 'Test Sell 006', 'Testine', 'Comprimé 1 mg', null, 3) ->> 'id')::uuid;
    med2 := (public.add_medicine(ph, 'Test Sell 006 B', null, null, null, 0) ->> 'id')::uuid;
    perform public.remove_from_stock(ph, med2);

    perform set_config('role', 'postgres', true);
    insert into public.medicines (name, barcode) values ('Test Sell 006 C', bc2) returning id into med3;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (ph, w, 'worker', 'active');
    perform set_config('role', 'authenticated', true);

    -- ---------- linking (owner) ----------
    perform set_config('request.jwt.claims', json_build_object('sub', w, 'role', 'authenticated')::text, true);
    begin perform public.link_barcode(ph, med, bc); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker cannot link a barcode'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got::text);

    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    begin perform public.link_barcode(ph, med, 'ab'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'invalid barcode refused'::text); oks := array_append(oks, got = 'invalid_barcode'); details := array_append(details, got::text);

    r := public.link_barcode(ph, med, ' 6118 0000 00017 ');
    names := array_append(names, 'owner links barcode (spaces removed)'::text); oks := array_append(oks, r ->> 'barcode' = bc); details := array_append(details, (r::text)::text);

    begin perform public.link_barcode(ph, med2, bc); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'same barcode on another medicine refused'::text); oks := array_append(oks, got = 'barcode_taken'); details := array_append(details, got::text);

    begin perform public.link_barcode(ph, med3, '6118000000031'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'medicine already has a shared barcode'::text); oks := array_append(oks, got = 'medicine_has_barcode'); details := array_append(details, got::text);

    -- ---------- selling (worker) ----------
    perform set_config('request.jwt.claims', json_build_object('sub', w, 'role', 'authenticated')::text, true);
    r := public.sell_medicine(ph, bc);
    names := array_append(names, 'worker sells 1 box (3 -> 2)'::text); oks := array_append(oks, (r ->> 'quantity')::int = 2); details := array_append(details, (r::text)::text);

    begin perform public.sell_medicine(ph, bc, 5); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'cannot sell more than the stock'::text); oks := array_append(oks, got = 'insufficient_stock'); details := array_append(details, got::text);

    begin perform public.sell_medicine(ph, bc, 0); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'quantity 0 refused'::text); oks := array_append(oks, got = 'invalid_quantity'); details := array_append(details, got::text);

    r := public.sell_medicine(ph, bc, 2);
    select in_stock into b from public.availability where pharmacy_id = ph and medicine_id = med;
    names := array_append(names, 'selling the last boxes -> 0 and unavailable'::text); oks := array_append(oks, (r ->> 'quantity')::int = 0 and b = false); details := array_append(details, (r::text || ' in_stock=' || b)::text);

    begin perform public.sell_medicine(ph, bc); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'never below 0'::text); oks := array_append(oks, got = 'insufficient_stock'); details := array_append(details, got::text);

    begin perform public.sell_medicine(ph, '9999999999999'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'unknown barcode'::text); oks := array_append(oks, got = 'barcode_unknown'); details := array_append(details, got::text);

    begin perform public.sell_medicine(ph, bc2); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'medicine not in this stock list'::text); oks := array_append(oks, got = 'not_in_stock_list'); details := array_append(details, got::text);

    -- ---------- owner sells too ----------
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    perform public.set_stock(ph, med, 4);
    select in_stock into b from public.availability where pharmacy_id = ph and medicine_id = med;
    r := public.sell_medicine(ph, bc, 1);
    names := array_append(names, 'owner sells, available again before'::text); oks := array_append(oks, b and (r ->> 'quantity')::int = 3); details := array_append(details, (r::text)::text);

    -- ---------- outsider ----------
    perform set_config('request.jwt.claims', json_build_object('sub', x, 'role', 'authenticated')::text, true);
    ph2 := (public.create_pharmacy('Other 006', 'ksar', null, '+22222456780', null, 18.1, -15.98, null) ->> 'id')::uuid;
    begin perform public.sell_medicine(ph, bc); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'member of another pharmacy cannot sell here'::text); oks := array_append(oks, got = 'not_member'); details := array_append(details, got::text);
    begin perform public.link_barcode(ph2, med, '6118000000031'); got := 'no error'; exception when others then got := sqlerrm; end;
    -- 026: a pharmacy medicine is visible to every pharmacy; the barcode stays in the other pharmacy.
    if got = 'no error' then
      select coalesce(barcode, 'none') into got from public.medicines where id = med;
      got := 'shared barcode: ' || got;
    end if;
    names := array_append(names, 'another owner may use a pharmacy medicine, its barcode stays its own (026)'::text); oks := array_append(oks, got not like '%6118000000031%' and got like 'shared barcode:%'); details := array_append(details, got::text);

    perform set_config('role', 'postgres', true);
    select quantity into q from public.inventory where pharmacy_id = ph and medicine_id = med;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'stock unchanged by refused sales'::text); oks := array_append(oks, q = 3); details := array_append(details, ('quantity = ' || q)::text);

    -- ---------- anonymous ----------
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    begin perform public.sell_medicine(ph, bc); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anon cannot sell'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got::text);
    select count(*) = 0 into b from public.medicines where barcode = bc;
    names := array_append(names, 'linked barcode is not in the shared catalog'::text); oks := array_append(oks, b); details := array_append(details, ''::text);

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text); oks := array_append(oks, false); details := array_append(details, sqlerrm::text);
    end if;
  end;

  return query
    select t.t_name, case when t.t_ok then 'نجح' else 'فشل' end, t.t_detail
    from unnest(names, oks, details) with ordinality as t(t_name, t_ok, t_detail, t_i)
    order by t.t_i;
end;
$fn$;

select * from pg_temp.test_006();
