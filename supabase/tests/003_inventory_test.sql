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
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    insert into auth.users (id, email, aud, role, raw_user_meta_data) values
      (a, 't003.owner@dawai.test',  'authenticated', 'authenticated', '{"full_name":"Owner"}'),
      (w, 't003.worker@dawai.test', 'authenticated', 'authenticated', '{"full_name":"Worker"}'),
      (x, 't003.other@dawai.test',  'authenticated', 'authenticated', '{"full_name":"Outsider"}');

    -- ---------- catalog (as postgres) ----------
    select count(*) into n from public.medicines;
    names := array_append(names, 'catalog has at least 30 medicines'::text); oks := array_append(oks, n >= 30); details := array_append(details, ('count = ' || n)::text);

    -- Own medicines: the names of the catalog change with the national registry (020).
    insert into public.medicines (name, form) values ('Test003 A', 'Comprimé 500 mg') returning id into med;
    insert into public.medicines (name, form) values ('Test003 B', 'Comprimé 80 mg') returning id into med2;
    names := array_append(names, 'medicines added by the database owner'::text); oks := array_append(oks, med is not null and med2 is not null); details := array_append(details, ''::text);

    select count(*) into n from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'inventory';
    names := array_append(names, 'inventory is in Realtime'::text); oks := array_append(oks, n = 1); details := array_append(details, ''::text);

    begin
      insert into public.medicines (name, form) values ('TEST003 A', 'comprimé 500 mg');
      got := 'no error';
    exception when unique_violation then got := 'unique_violation'; end;
    names := array_append(names, 'duplicate name+form refused'::text); oks := array_append(oks, got = 'unique_violation'); details := array_append(details, got::text);

    -- ---------- owner ----------
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    ph := (public.create_pharmacy('Pharmacie Test 003', 'ksar', null, '+22222456789', null, 18.1, -15.98, null) ->> 'id')::uuid;

    q := public.set_stock(ph, med, 3);
    select in_stock into stock from public.availability where pharmacy_id = ph and medicine_id = med;
    names := array_append(names, 'set_stock 3 -> availability in stock'::text); oks := array_append(oks, q = 3 and stock is true); details := array_append(details, ('in_stock = ' || coalesce(stock::text, 'no row'))::text);

    q := public.adjust_stock(ph, med, -3);
    select in_stock into stock from public.availability where pharmacy_id = ph and medicine_id = med;
    names := array_append(names, 'adjust -3 -> 0 and unavailable'::text); oks := array_append(oks, q = 0 and stock is false); details := array_append(details, ('qty = ' || q || ', in_stock = ' || coalesce(stock::text, 'no row'))::text);

    begin perform public.adjust_stock(ph, med, -1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'cannot go below 0'::text); oks := array_append(oks, got = 'invalid_quantity'); details := array_append(details, got::text);

    q := public.adjust_stock(ph, med, 1);
    select in_stock into stock from public.availability where pharmacy_id = ph and medicine_id = med;
    names := array_append(names, 'adjust +1 -> available again'::text); oks := array_append(oks, q = 1 and stock is true); details := array_append(details, ('qty = ' || q)::text);

    begin perform public.set_stock(ph, med, -5); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'negative quantity refused'::text); oks := array_append(oks, got = 'invalid_quantity'); details := array_append(details, got::text);

    perform public.remove_from_stock(ph, med);
    select count(*) into n from public.availability where pharmacy_id = ph and medicine_id = med;
    names := array_append(names, 'remove -> availability row deleted'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows = ' || n)::text);

    begin perform public.adjust_stock(ph, med, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'adjust on removed medicine refused'::text); oks := array_append(oks, got = 'not_in_stock_list'); details := array_append(details, got::text);

    perform public.set_stock(ph, med2, 12);

    got := public.add_medicine(ph, 'Test Medicine 003', 'Testine', 'Comprimé 10 mg', '6111111111111', 0) ->> 'name';
    select in_stock into stock from public.availability a2
      join public.medicines m on m.id = a2.medicine_id
      where a2.pharmacy_id = ph and m.name = 'Test Medicine 003';
    names := array_append(names, 'add_medicine with quantity 0 -> unavailable'::text); oks := array_append(oks, got = 'Test Medicine 003' and stock is false); details := array_append(details, ('in_stock = ' || coalesce(stock::text, 'no row'))::text);

    begin perform public.add_medicine(ph, 'test medicine 003', null, 'comprimé 10 mg', null, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'add_medicine duplicate refused'::text); oks := array_append(oks, got = 'medicine_exists'); details := array_append(details, got::text);

    begin perform public.add_medicine(ph, 'Other Medicine 003', null, null, ' 6111111111111 ', 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'add_medicine taken barcode refused'::text); oks := array_append(oks, got = 'barcode_taken'); details := array_append(details, got::text);

    begin perform public.add_medicine(ph, 'A', null, null, null, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'add_medicine short name refused'::text); oks := array_append(oks, got = 'invalid_medicine_name'); details := array_append(details, got::text);

    begin insert into public.inventory (pharmacy_id, medicine_id, quantity) values (ph, med, 5); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'owner cannot write inventory directly'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got::text);

    begin insert into public.medicines (name) values ('Direct Insert 003'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'owner cannot write catalog directly'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got::text);

    -- ---------- active worker ----------
    perform set_config('role', 'postgres', true);
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (ph, w, 'worker', 'active');
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', w, 'role', 'authenticated')::text, true);

    select count(*) into n from public.inventory where pharmacy_id = ph;
    names := array_append(names, 'worker reads stock'::text); oks := array_append(oks, n = 2); details := array_append(details, ('rows = ' || n)::text);

    begin perform public.set_stock(ph, med2, 0); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker cannot set stock'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got::text);

    begin update public.inventory set quantity = 0 where pharmacy_id = ph; got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker cannot update table directly'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got::text);

    -- ---------- outsider ----------
    perform set_config('request.jwt.claims', json_build_object('sub', x, 'role', 'authenticated')::text, true);
    select count(*) into n from public.inventory where pharmacy_id = ph;
    names := array_append(names, 'outsider sees no stock'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows = ' || n)::text);

    begin perform public.adjust_stock(ph, med2, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'outsider cannot adjust'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got::text);

    -- ---------- anonymous citizen ----------
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);

    begin select count(*) into n from public.inventory; got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'citizen cannot read quantities'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got::text);

    -- 025: the table is closed to citizens; one medicine at a time through get_pharmacy_medicine_level.
    begin select count(*) into n from public.availability where pharmacy_id = ph; got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'citizen: availability table closed, one level readable (025)'::text); oks := array_append(oks, got like 'permission denied%' and public.get_pharmacy_medicine_level(ph, med) ->> 'level' is not null); details := array_append(details, got::text);

    begin perform public.set_stock(ph, med2, 0); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'citizen cannot call set_stock'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got::text);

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

select * from pg_temp.test_003();
