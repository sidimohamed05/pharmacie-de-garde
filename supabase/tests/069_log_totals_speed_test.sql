-- Dawaï — test of 069_log_totals_speed. Paste into the SQL Editor (after 069) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح » (6 rows).
create or replace function pg_temp.test_069()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid(); a uuid; m1 uuid; m2 uuid;
  old_sale uuid := gen_random_uuid(); old_ticket uuid; t1 uuid := gen_random_uuid(); l1 uuid; j jsonb; def text;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't069.o@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"O 069"}');
    insert into public.pharmacies (name, quartier, owner_id, lat, lng) values ('Test 069', 'ksar', o, 18.1, -15.97) returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, o, 'owner', 'active')
    on conflict (pharmacy_id, user_id) do nothing;
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id = a;
    insert into public.medicines (name, form, verified) values ('TESTTOTAL UN', null, true) returning id into m1;
    insert into public.medicines (name, form, verified) values ('TESTTOTAL DEUX', null, true) returning id into m2;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, m1, 20, 100), (a, m2, 20, 40);
    -- A sale made before carts existed (050): one line, no cart, no payment recorded.
    insert into private.sales (id, pharmacy_id, medicine_id, quantity, unit_price, sold_by, source, sold_at)
    values (old_sale, a, m1, 2, 90, o, 'sale', now());
    -- The insert gives every new sale a cart (050): take it away, as the old rows have none.
    select cart_id into old_ticket from private.sales where id = old_sale;
    update private.sales set cart_id = null where id = old_sale;
    delete from private.sale_payments where ticket_id = old_ticket;
    delete from private.sale_tickets where id = old_ticket;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text, true);
    -- A cart of two lines: 3 × 100 + 1 × 40 = 340.
    perform public.sell_cart(a, t1, jsonb_build_array(jsonb_build_object('medicine_id', m1, 'quantity', 3),
                                                      jsonb_build_object('medicine_id', m2, 'quantity', 1)), 0,
                             '[{"method":"cash","amount":340}]');

    step := 'totals';
    perform set_config('role', 'postgres', true);
    def := pg_get_functiondef('public.sales_log_totals(uuid,date,date,uuid,text,uuid[])'::regprocedure);
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'the new condition is in place, twice'::text);
    oks := array_append(oks, (length(def) - length(replace(def, 'coalesce(s.cart_id, s.id) = k.k', ''))) / length('coalesce(s.cart_id, s.id) = k.k') = 2
                             and strpos(def, 's.cart_id = k.k or') = 0);
    details := array_append(details, ''::text);
    j := public.sales_log_totals(a, today, today);
    names := array_append(names, 'old sale + cart: 2 operations, 520, of which 180 without a method'::text);
    oks := array_append(oks, (j ->> 'operations')::int = 2 and (j ->> 'total')::numeric = 520 and (j ->> 'unrecorded')::numeric = 180
      and j -> 'methods' = '[{"method":"cash","amount":340.00}]'::jsonb);
    details := array_append(details, j::text);
    j := public.sales_log_totals(a, today, today, null, 'TOTAL DEUX');
    names := array_append(names, 'search: the whole ticket (340), and that medicine alone (1 box, 40)'::text);
    oks := array_append(oks, (j ->> 'operations')::int = 1 and (j ->> 'total')::numeric = 340
      and (j -> 'matched' ->> 'boxes')::int = 1 and (j -> 'matched' ->> 'amount')::numeric = 40);
    details := array_append(details, j::text);
    j := public.sales_log_totals(a, today, today, null, null, array[old_sale]);
    names := array_append(names, 'by id: the old sale alone (180)'::text);
    oks := array_append(oks, (j ->> 'operations')::int = 1 and (j ->> 'total')::numeric = 180); details := array_append(details, j::text);

    step := 'return';
    select (l ->> 'sale_id')::uuid into l1
    from jsonb_array_elements(public.sale_tickets(a, today, today) -> 'tickets') t, jsonb_array_elements(t -> 'lines') l
    where (t ->> 'id')::uuid = t1 and (l ->> 'medicine_id')::uuid = m1;
    perform public.return_sale(a, gen_random_uuid(), t1, jsonb_build_array(jsonb_build_object('sale_id', l1, 'quantity', 1)));
    j := public.sales_log_totals(a, today, today);
    names := array_append(names, 'after a return of 100: 420, on its own line'::text);
    oks := array_append(oks, (j ->> 'total')::numeric = 420 and (j -> 'returns' ->> 'amount')::numeric = 100);
    details := array_append(details, j::text);
    j := public.sales_log_totals(a, today, today, null, 'TOTAL UN');
    names := array_append(names, 'search after the return: 4 boxes, 380 of that medicine'::text);
    oks := array_append(oks, (j -> 'matched' ->> 'boxes')::int = 4 and (j -> 'matched' ->> 'amount')::numeric = 380);
    details := array_append(details, j::text);
    perform set_config('role', 'postgres', true);

    raise exception 'rollback_test';
  exception when others then
    if sqlerrm <> 'rollback_test' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
      oks := array_append(oks, false);
      details := array_append(details, 'SQLSTATE ' || sqlstate || ': ' || sqlerrm || ' (step: ' || step || ')');
    end if;
  end;
  return query select t.n, case when t.ok then 'نجح' else 'فشل' end, t.d
    from unnest(names, oks, details) with ordinality as t(n, ok, d, i) order by t.i;
end;
$fn$;
select * from pg_temp.test_069();
