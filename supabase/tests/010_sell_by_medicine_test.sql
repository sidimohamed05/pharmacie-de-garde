-- Dawaï — test of 010_sell_by_medicine. Paste into the SQL Editor (after 010) and run.
-- Everything it creates is rolled back; only the result table is returned.
create or replace function pg_temp.test_010()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  a uuid := gen_random_uuid();  -- owner
  w uuid := gen_random_uuid();  -- active worker
  x uuid := gen_random_uuid();  -- owner of another pharmacy
  ph uuid;
  med uuid;      -- no barcode, stocked (3)
  med_bc uuid;   -- with barcode, stocked (5)
  med_out uuid;  -- in the catalog, not in this stock list
  bc text := '6110000000019';
  r jsonb;
  got text;
  q int;
  b boolean;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    insert into auth.users (id, email, aud, role, raw_user_meta_data) values
      (a, 't010.owner@dawai.test',  'authenticated', 'authenticated', '{"full_name":"Owner"}'),
      (w, 't010.worker@dawai.test', 'authenticated', 'authenticated', '{"full_name":"Worker"}'),
      (x, 't010.other@dawai.test',  'authenticated', 'authenticated', '{"full_name":"Other"}');

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    ph := (public.create_pharmacy('Pharmacie Test 010', 'ksar', null, '+22222456789', null, 18.1, -15.98, null) ->> 'id')::uuid;
    med := (public.add_medicine(ph, 'Test Sell 010', 'Testine', 'Comprimé 1 mg', null, 3) ->> 'id')::uuid;
    med_bc := (public.add_medicine(ph, 'Test Sell 010 BC', null, null, bc, 5) ->> 'id')::uuid;
    med_out := (public.add_medicine(ph, 'Test Sell 010 Out', null, null, null, 1) ->> 'id')::uuid;
    perform public.remove_from_stock(ph, med_out);

    perform set_config('role', 'postgres', true);
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (ph, w, 'worker', 'active');
    perform set_config('role', 'authenticated', true);

    -- ---------- worker sells by medicine id ----------
    perform set_config('request.jwt.claims', json_build_object('sub', w, 'role', 'authenticated')::text, true);
    r := public.sell_medicine(p_pharmacy_id => ph, p_medicine_id => med);
    names := array_append(names, 'worker sells 1 box by name (3 -> 2)'::text); oks := array_append(oks, (r ->> 'quantity')::int = 2 and (r ->> 'medicine_id')::uuid = med); details := array_append(details, (r::text)::text);

    r := public.sell_medicine(p_pharmacy_id => ph, p_medicine_id => med, p_quantity => 2);
    select in_stock into b from public.availability where pharmacy_id = ph and medicine_id = med;
    names := array_append(names, 'last boxes sold -> 0 and unavailable'::text); oks := array_append(oks, (r ->> 'quantity')::int = 0 and b = false); details := array_append(details, (r::text || ' in_stock=' || b)::text);

    begin perform public.sell_medicine(p_pharmacy_id => ph, p_medicine_id => med); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'never below 0'::text); oks := array_append(oks, got = 'insufficient_stock'); details := array_append(details, got::text);

    begin perform public.sell_medicine(p_pharmacy_id => ph, p_medicine_id => med_out); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'medicine not in this stock list'::text); oks := array_append(oks, got = 'not_in_stock_list'); details := array_append(details, got::text);

    begin perform public.sell_medicine(p_pharmacy_id => ph, p_medicine_id => gen_random_uuid()); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'unknown medicine id'::text); oks := array_append(oks, got = 'medicine_not_found'); details := array_append(details, got::text);

    begin perform public.sell_medicine(p_pharmacy_id => ph, p_medicine_id => med_bc, p_quantity => 0); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'quantity 0 refused'::text); oks := array_append(oks, got = 'invalid_quantity'); details := array_append(details, got::text);

    -- ---------- barcode or id, not both, not none ----------
    begin perform public.sell_medicine(p_pharmacy_id => ph); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'neither barcode nor id refused'::text); oks := array_append(oks, got = 'invalid_input'); details := array_append(details, got::text);

    begin perform public.sell_medicine(p_pharmacy_id => ph, p_barcode => bc, p_medicine_id => med_bc); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'both barcode and id refused'::text); oks := array_append(oks, got = 'invalid_input'); details := array_append(details, got::text);

    -- ---------- barcode sale still works (old call shape) ----------
    r := public.sell_medicine(ph, bc, 1);
    names := array_append(names, 'barcode sale unchanged (5 -> 4)'::text); oks := array_append(oks, (r ->> 'quantity')::int = 4); details := array_append(details, (r::text)::text);

    begin perform public.sell_medicine(ph, '9999999999999'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'unknown barcode still refused'::text); oks := array_append(oks, got = 'barcode_unknown'); details := array_append(details, got::text);

    -- ---------- owner sells by id too ----------
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    r := public.sell_medicine(p_pharmacy_id => ph, p_medicine_id => med_bc);
    names := array_append(names, 'owner sells by name (4 -> 3)'::text); oks := array_append(oks, (r ->> 'quantity')::int = 3); details := array_append(details, (r::text)::text);

    -- ---------- outsider ----------
    perform set_config('request.jwt.claims', json_build_object('sub', x, 'role', 'authenticated')::text, true);
    perform public.create_pharmacy('Other 010', 'ksar', null, '+22222456780', null, 18.1, -15.98, null);
    begin perform public.sell_medicine(p_pharmacy_id => ph, p_medicine_id => med_bc); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'member of another pharmacy cannot sell here'::text); oks := array_append(oks, got = 'not_member'); details := array_append(details, got::text);

    perform set_config('role', 'postgres', true);
    select quantity into q from public.inventory where pharmacy_id = ph and medicine_id = med_bc;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'stock unchanged by refused sales'::text); oks := array_append(oks, q = 3); details := array_append(details, ('quantity = ' || q)::text);

    -- ---------- anonymous ----------
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    begin perform public.sell_medicine(p_pharmacy_id => ph, p_medicine_id => med_bc); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anon cannot sell'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got::text);

    perform set_config('role', 'postgres', true);
    select count(*) = 1 into b from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'sell_medicine';
    names := array_append(names, 'only one sell_medicine (old version dropped)'::text); oks := array_append(oks, b); details := array_append(details, ''::text);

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

select * from pg_temp.test_010();
