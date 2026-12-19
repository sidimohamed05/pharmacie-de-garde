-- Dawaï — test of 013_medicine_availability. Paste into the SQL Editor (after 013) and run.
-- Everything it creates is rolled back; only the result table is returned.
create or replace function pg_temp.test_013()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  a uuid := gen_random_uuid();  -- pharmacist
  pa uuid;                      -- pharmacy A (open)
  pb uuid;                      -- pharmacy B (closed at first)
  m uuid;                       -- test medicine
  lvl text;
  n int;
  got text;
  until_at timestamptz;
  local_now timestamp := now() at time zone 'Africa/Nouakchott';
begin
  begin
    -- Setup (as postgres)
    insert into auth.users (id, email, aud, role, raw_user_meta_data)
      values (a, 't013.owner@dawai.test', 'authenticated', 'authenticated', '{"full_name":"Owner"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 013 A', 'ksar', a) returning id into pa;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 013 B', 'arafat', a) returning id into pb;
    insert into public.medicines (name, form) values ('Test013 Medicine', 'Comprimé') returning id into m;
    insert into public.inventory (pharmacy_id, medicine_id, quantity) values (pa, m, 10), (pb, m, 10);
    insert into public.attendance (pharmacy_id, user_id, method) values (pa, a, 'face');  -- A opens

    -- Everything below is read as a citizen (anon).
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);

    select f.level into lvl from public.get_medicine_availability(m) f where f.pharmacy_id = pa;
    names := names || 'qty 10, open -> available'; oks := oks || (lvl = 'available'); details := details || coalesce(lvl, 'absent');

    select count(*) into n from public.get_medicine_availability(m) f where f.pharmacy_id = pb;
    names := names || 'closed pharmacy not listed'; oks := oks || (n = 0); details := details || ('rows = ' || n);

    perform set_config('role', 'postgres', true);
    update public.inventory set quantity = 4 where pharmacy_id = pa and medicine_id = m;
    perform set_config('role', 'anon', true);
    select f.level into lvl from public.get_medicine_availability(m) f where f.pharmacy_id = pa;
    names := names || 'qty 4 -> available'; oks := oks || (lvl = 'available'); details := details || coalesce(lvl, 'absent');

    perform set_config('role', 'postgres', true);
    update public.inventory set quantity = 3 where pharmacy_id = pa and medicine_id = m;
    perform set_config('role', 'anon', true);
    select f.level into lvl from public.get_medicine_availability(m) f where f.pharmacy_id = pa;
    names := names || 'qty 3 -> low'; oks := oks || (lvl = 'low'); details := details || coalesce(lvl, 'absent');

    perform set_config('role', 'postgres', true);
    update public.inventory set quantity = 1 where pharmacy_id = pa and medicine_id = m;
    perform set_config('role', 'anon', true);
    select f.level into lvl from public.get_medicine_availability(m) f where f.pharmacy_id = pa;
    names := names || 'qty 1 -> low'; oks := oks || (lvl = 'low'); details := details || coalesce(lvl, 'absent');

    select a2.level into lvl from public.availability a2 where a2.pharmacy_id = pa and a2.medicine_id = m;
    names := names || 'availability.level readable = low'; oks := oks || (lvl = 'low'); details := details || coalesce(lvl, 'absent');

    perform set_config('role', 'postgres', true);
    update public.inventory set quantity = 0 where pharmacy_id = pa and medicine_id = m;
    perform set_config('role', 'anon', true);
    select count(*) into n from public.get_medicine_availability(m) f where f.pharmacy_id = pa;
    names := names || 'qty 0 -> not listed'; oks := oks || (n = 0); details := details || ('rows = ' || n);

    select a2.level || ' / in_stock=' || a2.in_stock into got from public.availability a2 where a2.pharmacy_id = pa and a2.medicine_id = m;
    names := names || 'availability row: out / in_stock=false'; oks := oks || (got = 'out / in_stock=false'); details := details || coalesce(got, 'absent');

    -- B opens (and A has the medicine again)
    perform set_config('role', 'postgres', true);
    update public.inventory set quantity = 8 where pharmacy_id = pa and medicine_id = m;
    insert into public.attendance (pharmacy_id, user_id, method) values (pb, a, 'face');
    perform set_config('role', 'anon', true);
    select count(*) into n from public.get_medicine_availability(m);
    names := names || 'B opens -> 2 pharmacies'; oks := oks || (n = 2); details := details || ('rows = ' || n);

    select f.open_until::text into got from public.get_medicine_availability(m) f where f.pharmacy_id = pb;
    names := names || 'no schedule -> open_until null'; oks := oks || (got is null); details := details || coalesce(got, 'null');

    -- B has a shift from 1 h ago to 2 h from now (Nouakchott time; may cross midnight)
    perform set_config('role', 'postgres', true);
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (pb, a, 'owner', 'active');
    insert into public.work_schedule (pharmacy_id, user_id, date, start_time, end_time)
      values (pb, a, (local_now - interval '1 hour')::date, (local_now - interval '1 hour')::time, (local_now + interval '2 hours')::time);
    perform set_config('role', 'anon', true);
    select f.open_until into until_at from public.get_medicine_availability(m) f where f.pharmacy_id = pb;
    names := names || 'current shift -> open_until = now + 2 h';
    oks := oks || (until_at is not null and abs(extract(epoch from until_at - (now() + interval '2 hours'))) < 2);
    details := details || coalesce(until_at::text, 'null');

    -- A closes
    perform set_config('role', 'postgres', true);
    update public.attendance set check_out_at = now() where pharmacy_id = pa and check_out_at is null;
    perform set_config('role', 'anon', true);
    select count(*) into n from public.get_medicine_availability(m) f where f.pharmacy_id = pa;
    names := names || 'A checks out -> not listed'; oks := oks || (n = 0); details := details || ('rows = ' || n);

    select count(*) into n from public.get_medicine_availability(gen_random_uuid());
    names := names || 'unknown medicine -> empty'; oks := oks || (n = 0); details := details || ('rows = ' || n);

    got := pg_get_function_result('public.get_medicine_availability(uuid)'::regprocedure);
    names := names || 'result has no quantity column'; oks := oks || (got not ilike '%quantity%'); details := details || got;

    begin select count(*) into n from public.inventory; got := 'rows = ' || n; exception when others then got := sqlerrm; end;
    names := names || 'anon still cannot read stock'; oks := oks || (got like 'permission denied%' or got = 'rows = 0'); details := details || got;

    begin perform private.stock_level(5); got := 'no error'; exception when others then got := sqlerrm; end;
    names := names || 'anon cannot call private.stock_level'; oks := oks || (got like 'permission denied%'); details := details || got;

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

select * from pg_temp.test_013();
