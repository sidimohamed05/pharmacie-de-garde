-- Dawaï — test of 006_sell. Paste into the SQL Editor (after 006) and run.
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
  med2 uuid;   -- linked, not in this stock list
  bc text := '6118000000017';
  bc2 text := '6118000000024';
  r jsonb;
  got text;
  q int;
  b boolean;
begin
  begin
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
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (ph, w, 'worker', 'active');
    perform set_config('role', 'authenticated', true);

    -- ---------- linking (owner) ----------
    perform set_config('request.jwt.claims', json_build_object('sub', w, 'role', 'authenticated')::text, true);
    begin perform public.link_barcode(ph, med, bc); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'worker cannot link a barcode'; oks := oks || (got = 'not_owner'); details := details || got;

    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    begin perform public.link_barcode(ph, med, 'ab'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'invalid barcode refused'; oks := oks || (got = 'invalid_barcode'); details := details || got;

    r := public.link_barcode(ph, med, ' 6118 0000 00017 ');
    names := names || 'owner links barcode (spaces removed)'; oks := oks || (r ->> 'barcode' = bc); details := details || r::text;

    begin perform public.link_barcode(ph, med2, bc); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'same barcode on another medicine refused'; oks := oks || (got = 'barcode_taken'); details := details || got;

    begin perform public.link_barcode(ph, med, bc2); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'medicine already has a barcode'; oks := oks || (got = 'medicine_has_barcode'); details := details || got;

    perform public.link_barcode(ph, med2, bc2);

    -- ---------- selling (worker) ----------
    perform set_config('request.jwt.claims', json_build_object('sub', w, 'role', 'authenticated')::text, true);
    r := public.sell_medicine(ph, bc);
    names := names || 'worker sells 1 box (3 -> 2)'; oks := oks || ((r ->> 'quantity')::int = 2); details := details || r::text;

    begin perform public.sell_medicine(ph, bc, 5); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'cannot sell more than the stock'; oks := oks || (got = 'insufficient_stock'); details := details || got;

    begin perform public.sell_medicine(ph, bc, 0); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'quantity 0 refused'; oks := oks || (got = 'invalid_quantity'); details := details || got;

    r := public.sell_medicine(ph, bc, 2);
    select in_stock into b from public.availability where pharmacy_id = ph and medicine_id = med;
    names := names || 'selling the last boxes -> 0 and unavailable'; oks := oks || ((r ->> 'quantity')::int = 0 and b = false); details := details || (r::text || ' in_stock=' || b);

    begin perform public.sell_medicine(ph, bc); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'never below 0'; oks := oks || (got = 'insufficient_stock'); details := details || got;

    begin perform public.sell_medicine(ph, '9999999999999'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'unknown barcode'; oks := oks || (got = 'barcode_unknown'); details := details || got;

    begin perform public.sell_medicine(ph, bc2); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'medicine not in this stock list'; oks := oks || (got = 'not_in_stock_list'); details := details || got;

    -- ---------- owner sells too ----------
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    perform public.set_stock(ph, med, 4);
    select in_stock into b from public.availability where pharmacy_id = ph and medicine_id = med;
    r := public.sell_medicine(ph, bc, 1);
    names := names || 'owner sells, available again before'; oks := oks || (b and (r ->> 'quantity')::int = 3); details := details || r::text;

    -- ---------- outsider ----------
    perform set_config('request.jwt.claims', json_build_object('sub', x, 'role', 'authenticated')::text, true);
    ph2 := (public.create_pharmacy('Other 006', 'ksar', null, '+22222456780', null, 18.1, -15.98, null) ->> 'id')::uuid;
    begin perform public.sell_medicine(ph, bc); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'member of another pharmacy cannot sell here'; oks := oks || (got = 'not_member'); details := details || got;
    begin perform public.link_barcode(ph2, med, '6118000000031'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'another owner cannot change an existing barcode'; oks := oks || (got = 'medicine_has_barcode'); details := details || got;

    perform set_config('role', 'postgres', true);
    select quantity into q from public.inventory where pharmacy_id = ph and medicine_id = med;
    perform set_config('role', 'authenticated', true);
    names := names || 'stock unchanged by refused sales'; oks := oks || (q = 3); details := details || ('quantity = ' || q);

    -- ---------- anonymous ----------
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    begin perform public.sell_medicine(ph, bc); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'anon cannot sell'; oks := oks || (got like 'permission denied%'); details := details || got;
    select count(*) > 0 into b from public.medicines where barcode = bc;
    names := names || 'citizen can read the catalog barcode'; oks := oks || b; details := details || '';

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := names || 'UNEXPECTED ERROR (test stopped)'; oks := oks || false; details := details || sqlerrm;
    end if;
  end;

  return query
    select t.t_name, case when t.t_ok then 'نجح' else 'فشل' end, t.t_detail
    from unnest(names, oks, details) with ordinality as t(t_name, t_ok, t_detail, t_i)
    order by t.t_i;
end;
$fn$;

select * from pg_temp.test_006();
