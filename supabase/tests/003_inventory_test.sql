-- Dawaï — test of 003_inventory. Paste into the SQL Editor and run.
-- Everything it creates is rolled back; only the result table is returned.
create or replace function pg_temp.test_003()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  a uuid := gen_random_uuid();  -- owner
  w uuid := gen_random_uuid();  -- active worker
  x uuid := gen_random_uuid();  -- outsider
  ph uuid;
  med uuid;
  med2 uuid;
  got text;
  n int;
  q int;
  stock boolean;
begin
  begin
    insert into auth.users (id, email, aud, role, raw_user_meta_data) values
      (a, 't003.owner@dawai.test',  'authenticated', 'authenticated', '{"full_name":"Owner"}'),
      (w, 't003.worker@dawai.test', 'authenticated', 'authenticated', '{"full_name":"Worker"}'),
      (x, 't003.other@dawai.test',  'authenticated', 'authenticated', '{"full_name":"Outsider"}');

    -- ---------- catalog (as postgres) ----------
    select count(*) into n from public.medicines;
    names := names || 'catalog has at least 30 medicines'; oks := oks || (n >= 30); details := details || ('count = ' || n);

    select id into med from public.medicines where name = 'Doliprane' and form = 'Comprimé 500 mg';
    select id into med2 from public.medicines where name = 'Spasfon';
    names := names || 'seed medicines found'; oks := oks || (med is not null and med2 is not null); details := details || '';

    select count(*) into n from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'inventory';
    names := names || 'inventory is in Realtime'; oks := oks || (n = 1); details := details || '';

    begin
      insert into public.medicines (name, form) values ('DOLIPRANE', 'comprimé 500 mg');
      got := 'no error';
    exception when unique_violation then got := 'unique_violation'; end;
    names := names || 'duplicate name+form refused'; oks := oks || (got = 'unique_violation'); details := details || got;

    -- ---------- owner ----------
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    ph := (public.create_pharmacy('Pharmacie Test 003', 'ksar', null, '+22222456789', null, 18.1, -15.98, null) ->> 'id')::uuid;

    q := public.set_stock(ph, med, 3);
    select in_stock into stock from public.availability where pharmacy_id = ph and medicine_id = med;
    names := names || 'set_stock 3 -> availability in stock'; oks := oks || (q = 3 and stock is true); details := details || ('in_stock = ' || coalesce(stock::text, 'no row'));

    q := public.adjust_stock(ph, med, -3);
    select in_stock into stock from public.availability where pharmacy_id = ph and medicine_id = med;
    names := names || 'adjust -3 -> 0 and unavailable'; oks := oks || (q = 0 and stock is false); details := details || ('qty = ' || q || ', in_stock = ' || coalesce(stock::text, 'no row'));

    begin perform public.adjust_stock(ph, med, -1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'cannot go below 0'; oks := oks || (got = 'invalid_quantity'); details := details || got;

    q := public.adjust_stock(ph, med, 1);
    select in_stock into stock from public.availability where pharmacy_id = ph and medicine_id = med;
    names := names || 'adjust +1 -> available again'; oks := oks || (q = 1 and stock is true); details := details || ('qty = ' || q);

    begin perform public.set_stock(ph, med, -5); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'negative quantity refused'; oks := oks || (got = 'invalid_quantity'); details := details || got;

    perform public.remove_from_stock(ph, med);
    select count(*) into n from public.availability where pharmacy_id = ph and medicine_id = med;
    names := names || 'remove -> availability row deleted'; oks := oks || (n = 0); details := details || ('rows = ' || n);

    begin perform public.adjust_stock(ph, med, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'adjust on removed medicine refused'; oks := oks || (got = 'not_in_stock_list'); details := details || got;

    perform public.set_stock(ph, med2, 12);

    got := public.add_medicine(ph, 'Test Medicine 003', 'Testine', 'Comprimé 10 mg', '6111111111111', 0) ->> 'name';
    select in_stock into stock from public.availability a2
      join public.medicines m on m.id = a2.medicine_id
      where a2.pharmacy_id = ph and m.name = 'Test Medicine 003';
    names := names || 'add_medicine with quantity 0 -> unavailable'; oks := oks || (got = 'Test Medicine 003' and stock is false); details := details || ('in_stock = ' || coalesce(stock::text, 'no row'));

    begin perform public.add_medicine(ph, 'test medicine 003', null, 'comprimé 10 mg', null, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'add_medicine duplicate refused'; oks := oks || (got = 'medicine_exists'); details := details || got;

    begin perform public.add_medicine(ph, 'Other Medicine 003', null, null, ' 6111111111111 ', 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'add_medicine taken barcode refused'; oks := oks || (got = 'barcode_taken'); details := details || got;

    begin perform public.add_medicine(ph, 'A', null, null, null, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'add_medicine short name refused'; oks := oks || (got = 'invalid_medicine_name'); details := details || got;

    begin insert into public.inventory (pharmacy_id, medicine_id, quantity) values (ph, med, 5); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'owner cannot write inventory directly'; oks := oks || (got like 'permission denied%'); details := details || got;

    begin insert into public.medicines (name) values ('Direct Insert 003'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'owner cannot write catalog directly'; oks := oks || (got like 'permission denied%'); details := details || got;

    -- ---------- active worker ----------
    perform set_config('role', 'postgres', true);
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (ph, w, 'worker', 'active');
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', w, 'role', 'authenticated')::text, true);

    select count(*) into n from public.inventory where pharmacy_id = ph;
    names := names || 'worker reads stock'; oks := oks || (n = 2); details := details || ('rows = ' || n);

    begin perform public.set_stock(ph, med2, 0); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'worker cannot set stock'; oks := oks || (got = 'not_owner'); details := details || got;

    begin update public.inventory set quantity = 0 where pharmacy_id = ph; got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'worker cannot update table directly'; oks := oks || (got like 'permission denied%'); details := details || got;

    -- ---------- outsider ----------
    perform set_config('request.jwt.claims', json_build_object('sub', x, 'role', 'authenticated')::text, true);
    select count(*) into n from public.inventory where pharmacy_id = ph;
    names := names || 'outsider sees no stock'; oks := oks || (n = 0); details := details || ('rows = ' || n);

    begin perform public.adjust_stock(ph, med2, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'outsider cannot adjust'; oks := oks || (got = 'not_owner'); details := details || got;

    -- ---------- anonymous citizen ----------
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);

    begin select count(*) into n from public.inventory; got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'citizen cannot read quantities'; oks := oks || (got like 'permission denied%'); details := details || got;

    select count(*) into n from public.availability where pharmacy_id = ph;
    names := names || 'citizen reads availability'; oks := oks || (n = 2); details := details || ('rows = ' || n);

    begin perform public.set_stock(ph, med2, 0); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'citizen cannot call set_stock'; oks := oks || (got like 'permission denied%'); details := details || got;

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

select * from pg_temp.test_003();
