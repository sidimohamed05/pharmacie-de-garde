-- Dawaï — test of 009_bulk_import. Paste into the SQL Editor (after 009) and run.
-- Everything it creates is rolled back; only the result table is returned.
create or replace function pg_temp.test_009()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  a uuid := gen_random_uuid();  -- owner
  w uuid := gen_random_uuid();  -- active worker
  ph uuid;
  m_bc uuid;     -- catalog medicine with a barcode
  m_plain uuid;  -- catalog medicine without a barcode
  m_new uuid;
  bc text := '6119000000016';
  bc_new text := '6119000000023';
  bc_link text := '6119000000030';
  r jsonb;
  got text;
  q int;
  n int;
  b boolean;
  big jsonb;
begin
  begin
    insert into auth.users (id, email, aud, role, raw_user_meta_data) values
      (a, 't009.owner@dawai.test',  'authenticated', 'authenticated', '{"full_name":"Owner"}'),
      (w, 't009.worker@dawai.test', 'authenticated', 'authenticated', '{"full_name":"Worker"}');

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    ph := (public.create_pharmacy('Pharmacie Test 009', 'ksar', null, '+22222456789', null, 18.1, -15.98, null) ->> 'id')::uuid;
    m_bc := (public.add_medicine(ph, 'Test Import 009 A', 'Testine', 'Comprimé 1 mg', bc, 10) ->> 'id')::uuid;
    m_plain := (public.add_medicine(ph, 'Test Import 009 B', null, 'Sirop 100 ml', null, 0) ->> 'id')::uuid;
    perform public.remove_from_stock(ph, m_plain);

    perform set_config('role', 'postgres', true);
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (ph, w, 'worker', 'active');
    perform set_config('role', 'authenticated', true);

    -- ---------- access and arguments ----------
    perform set_config('request.jwt.claims', json_build_object('sub', w, 'role', 'authenticated')::text, true);
    begin perform public.bulk_import_stock(ph, '[{"name":"Test Import 009 A","quantity":1}]', 'replace'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'worker cannot import'; oks := oks || (got = 'not_owner'); details := details || got;

    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    begin perform public.bulk_import_stock(ph, '[{"name":"Test Import 009 A","quantity":1}]', 'merge'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'unknown mode refused'; oks := oks || (got = 'invalid_mode'); details := details || got;

    begin perform public.bulk_import_stock(ph, '[]', 'replace'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'empty list refused'; oks := oks || (got = 'import_empty'); details := details || got;

    select jsonb_agg(jsonb_build_object('name', 'Row ' || i, 'quantity', 1)) into big from generate_series(1, 2001) i;
    begin perform public.bulk_import_stock(ph, big, 'replace'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'more than 2000 rows refused'; oks := oks || (got = 'import_too_many_rows'); details := details || got;

    -- ---------- row validation ----------
    begin perform public.bulk_import_stock(ph, '[{"name":" ","quantity":1}]', 'replace'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'missing name refused'; oks := oks || (got = 'invalid_medicine_name'); details := details || got;

    begin perform public.bulk_import_stock(ph, '[{"name":"Test Import 009 A","quantity":-1}]', 'replace'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'negative quantity refused'; oks := oks || (got = 'invalid_quantity'); details := details || got;

    begin perform public.bulk_import_stock(ph, '[{"name":"Test Import 009 A","quantity":"1.5"}]', 'replace'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'decimal quantity refused'; oks := oks || (got = 'invalid_quantity'); details := details || got;

    begin perform public.bulk_import_stock(ph, '[{"name":"Test Import 009 A","quantity":100001}]', 'replace'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'quantity above 100000 refused'; oks := oks || (got = 'invalid_quantity'); details := details || got;

    begin perform public.bulk_import_stock(ph, '[{"name":"Test Import 009 A","barcode":"a b","quantity":1}]', 'replace'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'invalid barcode refused'; oks := oks || (got = 'invalid_barcode'); details := details || got;

    -- ---------- all or nothing ----------
    begin
      perform public.bulk_import_stock(ph,
        '[{"name":"Test Import 009 New","quantity":5},{"name":"Test Import 009 A","quantity":"x"}]', 'replace');
      got := 'no error';
    exception when others then got := sqlerrm; end;
    select count(*) into n from public.medicines where name = 'Test Import 009 New';
    names := names || 'one bad row -> nothing saved'; oks := oks || (got = 'invalid_quantity' and n = 0); details := details || (got || ', created = ' || n);

    -- ---------- replace mode ----------
    r := public.bulk_import_stock(ph, jsonb_build_array(
      jsonb_build_object('name', 'Name ignored when barcode matches', 'barcode', ' 6119 0000 00016 ', 'quantity', 25),
      jsonb_build_object('name', '  test   import 009 b ', 'form', 'SIROP 100 ML', 'barcode', bc_link, 'quantity', '7'),
      jsonb_build_object('name', 'Test Import 009 New', 'dci', 'Newine', 'form', 'Gélule 5 mg', 'barcode', bc_new, 'quantity', 0)
    ), 'replace');
    names := names || 'replace: counts returned'; oks := oks || (r = '{"imported":3,"created":1,"linked":1}'::jsonb); details := details || r::text;

    select quantity into q from public.inventory where pharmacy_id = ph and medicine_id = m_bc;
    names := names || 'matched by barcode (10 -> 25)'; oks := oks || (q = 25); details := details || ('quantity = ' || q);

    select quantity into q from public.inventory where pharmacy_id = ph and medicine_id = m_plain;
    select barcode = bc_link into b from public.medicines where id = m_plain;
    names := names || 'matched by name + form (case, spaces), added to stock'; oks := oks || (q = 7); details := details || ('quantity = ' || q);
    names := names || 'missing barcode filled in'; oks := oks || coalesce(b, false); details := details || '';

    select id into m_new from public.medicines where barcode = bc_new and name = 'Test Import 009 New' and dci = 'Newine' and form = 'Gélule 5 mg';
    select in_stock into b from public.availability where pharmacy_id = ph and medicine_id = m_new;
    names := names || 'new medicine created in the catalog'; oks := oks || (m_new is not null); details := details || coalesce(m_new::text, 'not found');
    names := names || 'quantity 0 -> unavailable for citizens'; oks := oks || (b = false); details := details || ('in_stock = ' || coalesce(b::text, 'null'));

    -- ---------- add mode ----------
    r := public.bulk_import_stock(ph, jsonb_build_array(
      jsonb_build_object('name', 'Test Import 009 A', 'form', 'Comprimé 1 mg', 'quantity', 5),
      jsonb_build_object('name', 'Test Import 009 New', 'form', 'Gélule 5 mg', 'quantity', 3)
    ), 'add');
    select quantity into q from public.inventory where pharmacy_id = ph and medicine_id = m_bc;
    select in_stock into b from public.availability where pharmacy_id = ph and medicine_id = m_new;
    names := names || 'add: 25 + 5 = 30'; oks := oks || (q = 30 and (r ->> 'created')::int = 0); details := details || (r::text || ' quantity = ' || q);
    names := names || 'add: 0 + 3 -> available again'; oks := oks || (b = true); details := details || ('in_stock = ' || coalesce(b::text, 'null'));

    begin perform public.bulk_import_stock(ph, '[{"name":"Test Import 009 A","form":"Comprimé 1 mg","quantity":99990}]', 'add'); got := 'no error'; exception when others then got := sqlerrm; end;
    select quantity into q from public.inventory where pharmacy_id = ph and medicine_id = m_bc;
    names := names || 'add: total above 100000 refused'; oks := oks || (got = 'invalid_quantity' and q = 30); details := details || (got || ', quantity = ' || q);

    -- ---------- conflicts ----------
    begin perform public.bulk_import_stock(ph, '[{"name":"Test Import 009 A","form":"Comprimé 1 mg","quantity":1},{"name":"test import 009 a","form":"comprimé 1 mg","quantity":2}]', 'replace'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'same medicine twice refused'; oks := oks || (got = 'duplicate_row'); details := details || got;

    begin perform public.bulk_import_stock(ph, '[{"name":"Test Import 009 A","form":"Comprimé 1 mg","barcode":"6119000000047","quantity":1}]', 'replace'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'other barcode for a known medicine refused'; oks := oks || (got = 'barcode_conflict'); details := details || got;

    -- ---------- anonymous ----------
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    begin perform public.bulk_import_stock(ph, '[{"name":"Test Import 009 A","quantity":1}]', 'replace'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'anon cannot import'; oks := oks || (got like 'permission denied%'); details := details || got;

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

select * from pg_temp.test_009();
