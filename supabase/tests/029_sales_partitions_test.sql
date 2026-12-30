-- Dawaï — test of 029_sales_partitions. Paste into the SQL Editor (after 029) and run.
-- Everything it creates is rolled back (the partitions it adds too); only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).

-- The statistics of 027, read from every sale (the reference the summaries must give again).
-- Same code as private.pharmacy_stats of 027, without the owner check, « by member » ties by user_id.
create or replace function pg_temp.stats_raw(p_pharmacy_id uuid, p_from date, p_to date)
returns jsonb
language plpgsql stable
as $fn$
declare
  v_tz constant text := private.stats_time_zone();
  v_low constant integer := private.pro_low_stock();
  v_days integer := p_to - p_from + 1;
  v_start timestamptz := p_from::timestamp at time zone v_tz;
  v_end timestamptz := (p_to + 1)::timestamp at time zone v_tz;
  v_previous timestamptz := (p_from - (p_to - p_from + 1))::timestamp at time zone v_tz;
  v_result jsonb;
begin
  with s as (
    select x.*, x.sold_at at time zone v_tz as local_at
    from private.sales x
    where x.pharmacy_id = p_pharmacy_id and x.sold_at >= v_start and x.sold_at < v_end
  ),
  per_medicine as (
    select s.medicine_id, m.name, m.form,
           sum(s.quantity)::integer as boxes, count(*)::integer as sales, coalesce(sum(s.amount), 0) as revenue,
           count(*) filter (where s.unit_price is null)::integer as unpriced_sales
    from s join public.medicines m on m.id = s.medicine_id
    group by s.medicine_id, m.name, m.form
  ),
  r as (
    select private.reservation_status(x.status, x.expires_at) as status
    from public.reservations x
    where x.pharmacy_id = p_pharmacy_id and x.created_at >= v_start and x.created_at < v_end
  )
  select jsonb_build_object(
    'period', jsonb_build_object('from', p_from, 'to', p_to, 'days', v_days, 'time_zone', v_tz),
    'recorded_since', private.sales_recorded_since(),
    'totals', (select jsonb_build_object(
                 'revenue', coalesce(sum(s.amount), 0),
                 'sales', count(*),
                 'boxes', coalesce(sum(s.quantity), 0),
                 'unpriced_sales', count(*) filter (where s.unit_price is null),
                 'unpriced_boxes', coalesce(sum(s.quantity) filter (where s.unit_price is null), 0))
               from s),
    'previous', (select jsonb_build_object(
                   'from', p_from - v_days, 'to', p_from - 1,
                   'revenue', coalesce(sum(x.amount), 0), 'sales', count(*), 'boxes', coalesce(sum(x.quantity), 0))
                 from private.sales x
                 where x.pharmacy_id = p_pharmacy_id and x.sold_at >= v_previous and x.sold_at < v_start),
    'top_by_boxes', coalesce((select jsonb_agg(to_jsonb(t) order by t.rank) from (
                       select p.*, row_number() over (order by p.boxes desc, p.revenue desc, p.name, p.medicine_id) as rank
                       from per_medicine p order by rank limit 10) t), '[]'::jsonb),
    'top_by_revenue', coalesce((select jsonb_agg(to_jsonb(t) order by t.rank) from (
                         select p.*, row_number() over (order by p.revenue desc, p.boxes desc, p.name, p.medicine_id) as rank
                         from per_medicine p where p.revenue > 0 order by rank limit 10) t), '[]'::jsonb),
    'by_day', (select jsonb_agg(jsonb_build_object('day', d.day, 'sales', coalesce(a.sales, 0), 'boxes', coalesce(a.boxes, 0),
                                                   'revenue', coalesce(a.revenue, 0)) order by d.day)
               from (select g::date as day from generate_series(p_from::timestamp, p_to::timestamp, interval '1 day') g) d
               left join (select s.local_at::date as day, count(*) as sales, sum(s.quantity) as boxes, coalesce(sum(s.amount), 0) as revenue
                          from s group by 1) a on a.day = d.day),
    'by_hour', (select jsonb_agg(jsonb_build_object('hour', h.hour, 'sales', coalesce(a.sales, 0), 'boxes', coalesce(a.boxes, 0),
                                                    'revenue', coalesce(a.revenue, 0)) order by h.hour)
                from generate_series(0, 23) as h(hour)
                left join (select extract(hour from s.local_at)::integer as hour, count(*) as sales, sum(s.quantity) as boxes,
                                  coalesce(sum(s.amount), 0) as revenue
                           from s group by 1) a on a.hour = h.hour),
    'reservations', (select jsonb_build_object(
                       'total', count(*),
                       'collected', count(*) filter (where r.status = 'collected'),
                       'cancelled', count(*) filter (where r.status = 'cancelled'),
                       'expired', count(*) filter (where r.status = 'expired'),
                       'rejected', count(*) filter (where r.status = 'rejected'),
                       'open', count(*) filter (where r.status in ('pending', 'accepted')))
                     from r),
    'by_member', coalesce((select jsonb_agg(to_jsonb(t) order by t.revenue desc, t.sales desc, t.name, t.user_id) from (
                    select s.sold_by as user_id, coalesce(nullif(pr.full_name, ''), pr.email) as name,
                           count(*)::integer as sales, sum(s.quantity)::integer as boxes, coalesce(sum(s.amount), 0) as revenue
                    from s left join public.profiles pr on pr.id = s.sold_by
                    group by s.sold_by, pr.full_name, pr.email) t), '[]'::jsonb),
    'stock', (select jsonb_build_object(
                'low_threshold', v_low,
                'out', count(*) filter (where i.quantity = 0),
                'low', count(*) filter (where i.quantity between 1 and v_low),
                'unpriced', count(*) filter (where i.sale_price is null),
                'items', coalesce((select jsonb_agg(to_jsonb(t) order by t.quantity, t.name, t.medicine_id) from (
                           select i2.medicine_id, m.name, m.form, i2.quantity
                           from public.inventory i2 join public.medicines m on m.id = i2.medicine_id
                           where i2.pharmacy_id = p_pharmacy_id and i2.quantity <= v_low
                           order by i2.quantity, m.name, i2.medicine_id limit 20) t), '[]'::jsonb))
              from public.inventory i where i.pharmacy_id = p_pharmacy_id)
  ) into v_result;
  return v_result;
end;
$fn$;

-- Rows where the summaries differ from the sales (0 = equal), for one pharmacy or all (null).
create or replace function pg_temp.summary_gaps(p_pharmacy_id uuid)
returns integer
language sql stable
as $fn$
  with tz as (select private.stats_time_zone() as v),
  raw_d as (
    select s.pharmacy_id, (s.sold_at at time zone tz.v)::date as day, s.medicine_id,
           count(*)::integer as c, sum(s.quantity)::integer as u, coalesce(sum(s.amount), 0) as r,
           (count(*) filter (where s.unit_price is null))::integer as nc,
           coalesce(sum(s.quantity) filter (where s.unit_price is null), 0)::integer as nu
    from private.sales s, tz where p_pharmacy_id is null or s.pharmacy_id = p_pharmacy_id group by 1, 2, 3),
  sum_d as (
    select pharmacy_id, day, medicine_id, sales_count as c, units as u, revenue as r, unpriced_count as nc, unpriced_units as nu
    from private.sales_daily where p_pharmacy_id is null or pharmacy_id = p_pharmacy_id),
  raw_h as (
    select s.pharmacy_id, (s.sold_at at time zone tz.v)::date as day, extract(hour from s.sold_at at time zone tz.v)::smallint as hour,
           s.sold_by, count(*)::integer as c, sum(s.quantity)::integer as u, coalesce(sum(s.amount), 0) as r,
           (count(*) filter (where s.unit_price is null))::integer as nc
    from private.sales s, tz where p_pharmacy_id is null or s.pharmacy_id = p_pharmacy_id group by 1, 2, 3, 4),
  sum_h as (
    select pharmacy_id, day, hour, sold_by, sales_count as c, units as u, revenue as r, unpriced_count as nc
    from private.sales_hourly where p_pharmacy_id is null or pharmacy_id = p_pharmacy_id)
  select ((select count(*) from ((select * from raw_d except all select * from sum_d)
                                  union all (select * from sum_d except all select * from raw_d)) x)
        + (select count(*) from ((select * from raw_h except all select * from sum_h)
                                  union all (select * from sum_h except all select * from raw_h)) y))::integer
$fn$;

create or replace function pg_temp.test_029()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner of ph
  w uuid := gen_random_uuid();   -- worker of ph
  w2 uuid := gen_random_uuid();  -- worker whose account is deleted
  c uuid := gen_random_uuid();   -- citizen (anonymous)
  a uuid := gen_random_uuid();   -- supervisor
  as_o text; as_w text; as_c text; as_a text;
  ph uuid;
  m1 uuid; m2 uuid; m3 uuid; mcopy uuid;
  r1 uuid;
  tz constant text := 'Africa/Nouakchott';
  today date := (now() at time zone 'Africa/Nouakchott')::date;
  this_month date := date_trunc('month', now() at time zone 'Africa/Nouakchott')::date;
  far date;
  j jsonb;
  j2 jsonb;
  n int;
  n2 int;
  got text;
  got2 text;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    -- ------------------------------------------------------------------ structure
    select c2.relkind::text into got from pg_class c2 where c2.oid = 'private.sales'::regclass;
    select count(*) into n from pg_inherits i where i.inhparent = 'private.sales'::regclass;
    names := array_append(names, 'sales table is split (partitioned), with its partitions'::text);
    oks := array_append(oks, got = 'p' and n >= 38); details := array_append(details, ('relkind ' || got || ', partitions ' || n)::text);

    select count(*) into n from pg_inherits i join pg_class p on p.oid = i.inhrelid
    where i.inhparent = 'private.sales'::regclass and pg_get_expr(p.relpartbound, p.oid) = 'DEFAULT';
    j := private.sales_partitions();
    names := array_append(names, 'DEFAULT partition + months up to 36 ahead'::text);
    oks := array_append(oks, n = 1 and (j ->> 'months_left')::int >= 36 and (j ->> 'first_month')::date <= this_month
                             and (j ->> 'warning') = 'false');
    details := array_append(details, j::text);

    -- Every partition, the parent and both summaries: RLS on, nothing for anon / authenticated.
    select string_agg(x.relname, ', ') into got
    from (select c2.oid, c2.relname, c2.relrowsecurity from pg_class c2
          where c2.oid in (select i.inhrelid from pg_inherits i where i.inhparent = 'private.sales'::regclass)
             or c2.oid in ('private.sales'::regclass, 'private.sales_daily'::regclass, 'private.sales_hourly'::regclass)) x
    where not x.relrowsecurity
       or has_table_privilege('anon', x.oid, 'select, insert, update, delete')
       or has_table_privilege('authenticated', x.oid, 'select, insert, update, delete');
    names := array_append(names, 'parent, partitions and summaries closed to anon and authenticated'::text);
    oks := array_append(oks, got is null); details := array_append(details, coalesce('open: ' || got, 'all closed'));

    got := '';
    if has_function_privilege('anon', 'public.sales_partitions()', 'execute') then got := got || 'anon-status '; end if;
    if has_function_privilege('anon', 'public.add_sales_partitions(integer)', 'execute') then got := got || 'anon-add '; end if;
    if has_function_privilege('authenticated', 'private.add_sales_partitions(integer)', 'execute') then got := got || 'private-add '; end if;
    if has_function_privilege('authenticated', 'private.rebuild_sales_summary(date, date)', 'execute') then got := got || 'private-rebuild '; end if;
    names := array_append(names, 'partition functions: supervisor wrappers only'::text); oks := array_append(oks, got = ''); details := array_append(details, coalesce(nullif(got, ''), 'ok'));

    select count(*) into n from pg_indexes where schemaname = 'private' and tablename = 'sales'
      and indexdef like '%(pharmacy_id, sold_at)%';
    names := array_append(names, 'index (pharmacy_id, sold_at) on the parent'::text); oks := array_append(oks, n = 1); details := array_append(details, ('indexes = ' || n)::text);

    -- ------------------------------------------------------------------ copy of 029 (real data)
    select before, after into j, j2 from private.migration_checks where name = '029_sales_partitions';
    names := array_append(names, 'copy of the sales: count, totals and md5 before = after'::text);
    oks := array_append(oks, j is not null and j = j2);
    details := array_append(details, coalesce('rows ' || (j ->> 'rows') || ', boxes ' || (j ->> 'boxes') || ', revenue ' || (j ->> 'revenue')
                                              || ', md5 ' || left(j ->> 'md5', 8) || ' = ' || left(j2 ->> 'md5', 8), 'no check row'));

    select count(*) into n from private.sales;
    names := array_append(names, 'no sale lost since (rows now >= rows copied)'::text);
    oks := array_append(oks, n >= (j2 ->> 'rows')::int); details := array_append(details, (n || ' now, ' || (j2 ->> 'rows') || ' copied')::text);

    n := pg_temp.summary_gaps(null);
    names := array_append(names, 'real data: summaries = sales, every pharmacy / day'::text); oks := array_append(oks, n = 0); details := array_append(details, ('differences = ' || n)::text);

    select count(*) into n from (select reservation_id from private.sales where reservation_id is not null group by 1 having count(*) > 1) x;
    names := array_append(names, 'real data: each reservation sold at most once'::text); oks := array_append(oks, n = 0); details := array_append(details, ('twice = ' || n)::text);

    -- ------------------------------------------------------------------ setup (postgres)
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't029.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 029"}'),
      (w, 't029.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 029"}'),
      (w2, 't029.gone@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Gone 029"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}'),
      (a, 't029.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Supervisor 029"}');
    insert into private.admins (user_id) values (a);
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 029', 'ksar', o) returning id into ph;
    insert into public.attendance (pharmacy_id, user_id, method) values (ph, o, 'face');  -- ph opens now (reservations)
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (ph, o, 'owner', 'active'), (ph, w, 'worker', 'active'), (ph, w2, 'worker', 'active');
    insert into public.medicines (name, form, official_price, verified) values ('Test029 Alpha', 'Comprimé', 100, true) returning id into m1;
    insert into public.medicines (name, form, verified) values ('Test029 Beta', 'Sirop', true) returning id into m2;
    insert into public.medicines (name, form, verified) values ('Test029 Gamma', 'Gélule', true) returning id into m3;
    insert into public.medicines (name, form, verified, proposed_by) values ('Test029 Copie', 'Gélule', false, ph) returning id into mcopy;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values
      (ph, m1, 500, 120.50), (ph, m2, 500, null), (ph, m3, 3, 45);
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text;
    as_a := json_build_object('sub', a, 'role', 'authenticated', 'is_anonymous', false)::text;

    -- 400 days of sales: several hours, three sellers and « nobody », with and without a price.
    insert into private.sales (pharmacy_id, medicine_id, quantity, unit_price, sold_by, source, sold_at)
    select ph, (array[m1, m2, m3, mcopy])[1 + g % 4], 1 + g % 3,
           case when g % 5 = 0 then null else (array[120.50, 80, 45.25, 10])[1 + g % 4] end,
           (array[o, w, w2, null])[1 + (g / 7) % 4], 'sale',
           (today - (g % 400))::timestamp at time zone tz + make_interval(hours => (g * 7) % 24, mins => g % 60)
    from generate_series(1, 3000) g;
    -- A day with sales but none priced (revenue must stay 0, as in 027), 3 days ago.
    delete from private.sales where pharmacy_id = ph and sold_at >= ((today - 3)::timestamp at time zone tz)
      and sold_at < ((today - 2)::timestamp at time zone tz);
    insert into private.sales (pharmacy_id, medicine_id, quantity, unit_price, sold_by, source, sold_at)
    values (ph, m2, 2, null, w, 'sale', (today - 3)::timestamp at time zone tz + interval '9 hours');

    n := pg_temp.summary_gaps(ph);
    names := array_append(names, 'trigger: summaries = sales after 3001 sales and a delete'::text); oks := array_append(oks, n = 0); details := array_append(details, ('differences = ' || n)::text);

    -- ------------------------------------------------------------------ sales through the app
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_medicine(ph, null, 2, m1);
    perform public.sell_medicine(ph, null, 1, m2);
    perform set_config('request.jwt.claims', as_c, true);
    r1 := (public.create_reservation(ph, m1, 2, 'Aminetou', '22456789') ->> 'id')::uuid;
    perform set_config('request.jwt.claims', as_w, true);
    perform public.accept_reservation(r1);
    perform public.collect_reservation(r1, 'cash', null, 'sql test');
    begin perform public.collect_reservation(r1, 'cash', null, 'sql test'); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.sales where reservation_id = r1;
    names := array_append(names, 'a collected reservation cannot be sold twice'::text);
    oks := array_append(oks, got = 'not_accepted' and n = 1); details := array_append(details, (got || ' / sales of it = ' || n)::text);

    n := pg_temp.summary_gaps(ph);
    names := array_append(names, 'sell_medicine + collected reservation: summaries = sales'::text); oks := array_append(oks, n = 0); details := array_append(details, ('differences = ' || n)::text);

    -- ------------------------------------------------------------------ statistics: summaries = every sale
    got := '';
    for n2 in select unnest(array[0, 2, 6, 29, 89, 365]) loop
      j := pg_temp.stats_raw(ph, today - n2, today);
      perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
      j2 := public.pharmacy_stats(ph, today - n2, today) - 'profit' - 'top_by_profit' - 'returns';   -- 036 adds the profit block, 067 the returns
      perform set_config('role', 'postgres', true);
      if j::text <> j2::text then got := got || (n2 + 1) || 'd '; end if;
    end loop;
    names := array_append(names, 'pharmacy_stats = 027 result (1, 3, 7, 30, 90, 366 days), same text'::text);
    oks := array_append(oks, got = ''); details := array_append(details, coalesce(nullif('different: ' || got, 'different: '), 'all equal'));

    j := pg_temp.stats_raw(ph, today - 3, today - 3);
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    j2 := public.pharmacy_stats(ph, today - 3, today - 3) - 'profit' - 'top_by_profit' - 'returns';   -- 036 adds the profit block, 067 the returns
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'a day without priced sales: revenue 0 (same as 027)'::text);
    oks := array_append(oks, j::text = j2::text and (j2 -> 'totals' ->> 'revenue') = '0' and (j2 -> 'totals' ->> 'sales') = '1');
    details := array_append(details, (j2 -> 'totals')::text);

    j := pg_temp.stats_raw(ph, today - 500, today - 401);
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    j2 := public.pharmacy_stats(ph, today - 500, today - 401) - 'profit' - 'top_by_profit' - 'returns';   -- 036 adds the profit block, 067 the returns
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'a period without sales: same result'::text);
    oks := array_append(oks, j::text = j2::text and (j2 -> 'totals' ->> 'sales') = '0'); details := array_append(details, (j2 -> 'totals')::text);

    -- CSV: still every sale.
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    select count(*) into n from public.pharmacy_sales(ph, today - 29, today);
    perform set_config('role', 'postgres', true);
    select count(*) into n2 from private.sales where pharmacy_id = ph and sold_at >= ((today - 29)::timestamp at time zone tz)
      and sold_at < ((today + 1)::timestamp at time zone tz);
    names := array_append(names, 'CSV (pharmacy_sales) still lists every sale'::text); oks := array_append(oks, n = n2 and n > 0); details := array_append(details, (n || ' rows, ' || n2 || ' sales')::text);

    -- ------------------------------------------------------------------ changes: merge, deleted account, date moved
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_a, true);
    j := public.merge_medicine(mcopy, m3);
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.sales_daily where medicine_id = mcopy;
    n2 := pg_temp.summary_gaps(ph);
    names := array_append(names, 'merge_medicine: summaries follow the medicine'::text);
    oks := array_append(oks, n = 0 and n2 = 0 and (j ->> 'sales')::int > 0); details := array_append(details, ('rows of the copy ' || n || ', differences ' || n2 || ', ' || j::text)::text);

    delete from auth.users where id = w2;  -- profile goes (cascade), sales keep sold_by = null
    select count(*) into n from private.sales_hourly where sold_by = w2;
    n2 := pg_temp.summary_gaps(ph);
    names := array_append(names, 'deleted account: its sales move to « nobody »'::text);
    oks := array_append(oks, n = 0 and n2 = 0); details := array_append(details, ('rows of the account ' || n || ', differences ' || n2)::text);

    update private.sales set sold_at = sold_at - interval '45 days' where pharmacy_id = ph and source = 'reservation';
    n2 := pg_temp.summary_gaps(ph);
    names := array_append(names, 'a sale moved to another month: summaries follow'::text); oks := array_append(oks, n2 = 0); details := array_append(details, ('differences ' || n2)::text);

    -- ------------------------------------------------------------------ DEFAULT partition and new months
    far := (date_trunc('month', today) + interval '10 years')::date;
    insert into private.sales (pharmacy_id, medicine_id, quantity, unit_price, sold_by, source, sold_at)
    values (ph, m1, 4, 120.50, o, 'sale', far::timestamp at time zone tz + interval '10 days 3 hours');
    select count(*) into n from private.sales_default where pharmacy_id = ph and sold_at >= (far::timestamp at time zone tz);
    names := array_append(names, 'a sale outside every month goes to DEFAULT (never lost)'::text); oks := array_append(oks, n = 1); details := array_append(details, ('in DEFAULT: ' || n)::text);

    perform private.create_sales_partition(far);
    select count(*) into n from private.sales_default where pharmacy_id = ph and sold_at >= (far::timestamp at time zone tz);
    select count(*) into n2 from private.sales where pharmacy_id = ph and sold_at >= (far::timestamp at time zone tz);
    got := (select c2.relrowsecurity::text || ' ' || has_table_privilege('authenticated', c2.oid, 'select')::text
            from pg_class c2 where c2.relname = private.sales_partition_name(far) and c2.relnamespace = 'private'::regnamespace);
    names := array_append(names, 'its month created: the sale moves there, partition closed'::text);
    oks := array_append(oks, n = 0 and n2 = 1 and got = 'true false'); details := array_append(details, ('DEFAULT ' || n || ', in the month ' || n2 || ', rls/select ' || coalesce(got, 'missing'))::text);

    n2 := pg_temp.summary_gaps(ph);
    names := array_append(names, 'after the move: summaries = sales (not counted twice)'::text); oks := array_append(oks, n2 = 0); details := array_append(details, ('differences ' || n2)::text);

    -- Supervisor: add months; others refused.
    j := private.sales_partitions();
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_a, true);
    j2 := public.add_sales_partitions(2);
    begin perform public.add_sales_partitions(0); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'supervisor adds 2 months after the last one'::text);
    oks := array_append(oks, (j2 ->> 'created') = '2' and (j2 ->> 'last_month')::date = ((j ->> 'last_month')::date + interval '2 months')::date
                             and got2 = 'invalid_months');
    details := array_append(details, ((j ->> 'last_month') || ' → ' || (j2 ->> 'last_month') || ', created ' || (j2 ->> 'created') || ' / 0 months: ' || got2)::text);

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    begin perform public.add_sales_partitions(1); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.sales_partitions(); got2 := 'no error'; exception when others then got2 := sqlerrm; end;
    perform set_config('request.jwt.claims', as_c, true);
    begin perform public.sales_partitions(); j := null; got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'pharmacist and anonymous user refused'::text);
    oks := array_append(oks, got = 'not_admin / anonymous_not_allowed' and got2 = 'not_admin'); details := array_append(details, (got || ' / ' || got2)::text);

    -- Months left: whole months after this one; warning under 6.
    j := private.sales_partitions();
    n := (extract(year from age((j ->> 'last_month')::date, this_month)) * 12 + extract(month from age((j ->> 'last_month')::date, this_month)))::int;
    names := array_append(names, 'months_left: months without a gap after this one (the far month does not count), warning under 6'::text);
    oks := array_append(oks, (j ->> 'months_left')::int = n and n < 40 and (j ->> 'warning')::boolean = (n < 6) and (j ->> 'warn_below_months') = '6');
    details := array_append(details, ('months_left ' || (j ->> 'months_left') || ', last ' || (j ->> 'last_month'))::text);

    -- Full rebuild gives the same summaries as the trigger.
    perform private.rebuild_sales_summary();
    n := pg_temp.summary_gaps(null);
    names := array_append(names, 'full rebuild: summaries = sales'::text); oks := array_append(oks, n = 0); details := array_append(details, ('differences ' || n)::text);

    -- Pharmacy deleted: its sales and summaries go with it.
    delete from public.pharmacies where id = ph;
    select (select count(*) from private.sales where pharmacy_id = ph) + (select count(*) from private.sales_daily where pharmacy_id = ph)
         + (select count(*) from private.sales_hourly where pharmacy_id = ph) into n;
    names := array_append(names, 'pharmacy deleted: sales and summaries deleted'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows left ' || n)::text);

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
      oks := array_append(oks, false);
      details := array_append(details, format('SQLSTATE %s: %s (after: %s)', sqlstate, sqlerrm,
        coalesce(names[array_length(names, 1) - 1], 'setup')));
    end if;
  end;

  return query
    select t.t_name, case when t.t_ok then 'نجح' else 'فشل' end, t.t_detail
    from unnest(names, oks, details) with ordinality as t(t_name, t_ok, t_detail, t_i)
    order by t.t_i;
end;
$fn$;

select * from pg_temp.test_029();
