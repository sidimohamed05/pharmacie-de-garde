-- Dawaï — test of 047_visible_products_exclusions. Paste into the SQL Editor (after 046 and 047) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_047()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  adm uuid := gen_random_uuid();   -- supervisor
  o uuid := gen_random_uuid();     -- owner of A
  o2 uuid := gen_random_uuid();    -- owner of B
  c uuid := gen_random_uuid();     -- citizen (anonymous session)
  as_adm text; as_o text; as_o2 text; as_c text;
  a uuid; b uuid;
  mreg uuid; p1 uuid; p2 uuid; p3 uuid; p4 uuid;
  j jsonb; j2 jsonb;
  n int; n2 int;
  got text;
begin
  begin
    update private.subscription_settings set trial_days = 90;
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (adm, 't047.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Admin 047"}'),
      (o, 't047.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 047"}'),
      (o2, 't047.owner2@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner2 047"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    insert into private.admins (user_id) values (adm);
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 047 A', 'ksar', o) returning id into a;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 047 B', 'arafat', o2) returning id into b;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, o, 'owner', 'active'), (b, o2, 'owner', 'active');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days' where pharmacy_id in (a, b);
    insert into public.medicines (name, form, dci) values ('ZZ047 Regmed 500', 'Cp B/16', 'paracetamol') returning id into mreg;
    as_adm := json_build_object('sub', adm, 'role', 'authenticated', 'is_anonymous', false, 'aal', 'aal1')::text;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_o2 := json_build_object('sub', o2, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text;

    -- pharmacy products as the BGTE sync creates them (same function), then their stock
    perform set_config('role', 'postgres', true);
    p1 := private.bgte_private_product(a, 'k1', 'ZZ047 CREME SOLAIRE', '6111004700001');
    p2 := private.bgte_private_product(b, 'k2', 'ZZ047 CREME SOLAIRE B', '6111004700001');
    p3 := private.bgte_private_product(a, 'k3', 'ZZ047 SERINGUE', null);
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values
      (a, p1, 6, 600), (a, p3, 2, 40), (a, mreg, 10, 100), (b, p2, 5, 650), (b, p3, 7, 45), (b, mreg, 4, 110);

    -- ------------------------------------------------------------------ A. visible at once
    names := array_append(names, 'a new pharmacy product is visible (not hidden), unreviewed, with its code'::text);
    oks := array_append(oks, p1 is not null and p2 is not null and p1 <> p2 and p3 is not null
                        and (select not verified and hidden_at is null from public.medicines where id = p1)
                        and (select not verified and hidden_at is null from public.medicines where id = p3)
                        and (select state = 'pending' and code = '6111004700001' and pharmacy_id = a from private.private_products where medicine_id = p1)); details := array_append(details, coalesce(p1::text, 'null'));
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '', true);
    select count(*) into n from public.medicines where id = p1;
    select count(*) into n2 from public.search_medicines('ZZ047 CREME SOLAIRE', 20) sm where sm.id = p1;
    j := public.get_pharmacy_medicine_level(a, p1);
    j2 := public.get_pharmacy_medicine_level(b, p2);
    names := array_append(names, 'a citizen reads it, finds it in search and sees its level, with no review by the supervisor'::text);
    oks := array_append(oks, n = 1 and n2 = 1 and j ->> 'level' = 'available' and j2 ->> 'level' = 'available'); details := array_append(details, concat_ws(' / ', n, n2, j ->> 'level', j2 ->> 'level'));

    -- ------------------------------------------------------------------ B. the supervisor's review
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.admin_review_unregistered('c:6111004700001', 'excluded', null); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'an owner cannot exclude a group'::text);
    oks := array_append(oks, got = 'not_admin'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_adm, true);
    j := public.admin_unregistered_groups('ZZ047', 'pending', 30, 0);
    names := array_append(names, 'the group of the code is still in the review list (2 pharmacies, 2 products) although visible'::text);
    oks := array_append(oks, (select (g ->> 'pharmacies')::int = 2 and (g ->> 'products')::int = 2 from jsonb_array_elements(j -> 'groups') g where g ->> 'key' = 'c:6111004700001')); details := array_append(details, j ->> 'total');
    begin perform public.admin_review_unregistered('c:6111004700001', 'unregistered', null); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.admin_unregistered_groups(null, 'unregistered', 30, 0); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'the old word « unregistered » is refused (decision and state)'::text);
    oks := array_append(oks, got = 'invalid_decision / invalid_state'); details := array_append(details, got);
    begin perform public.admin_review_unregistered('c:6111004700001', 'include', null); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'include on a group with nothing excluded: group_not_found'::text);
    oks := array_append(oks, got = 'group_not_found'); details := array_append(details, got);

    j := public.admin_review_unregistered('c:6111004700001', 'excluded', null);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'exclude: both products become excluded and hidden, decided by the supervisor'::text);
    oks := array_append(oks, (j ->> 'products')::int = 2 and (j ->> 'pharmacies')::int = 2
                        and (select count(*) from private.private_products where state = 'excluded' and decided_by = adm and medicine_id in (p1, p2)) = 2
                        and (select count(*) from public.medicines where id in (p1, p2) and hidden_at is not null) = 2); details := array_append(details, j::text);
    names := array_append(names, 'the pharmacies keep the stock and the prices of an excluded product'::text);
    oks := array_append(oks, (select quantity = 6 and sale_price = 600 from public.inventory where pharmacy_id = a and medicine_id = p1)
                        and (select quantity = 5 and sale_price = 650 from public.inventory where pharmacy_id = b and medicine_id = p2)); details := array_append(details, 'stock');
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '', true);
    select count(*) into n from public.medicines where id = p1;
    select count(*) into n2 from public.search_medicines('ZZ047 CREME SOLAIRE', 20) sm where sm.id in (p1, p2);
    j := public.get_pharmacy_medicine_level(a, p1);
    names := array_append(names, 'a citizen no longer reads, finds or sees the level of an excluded product (in every pharmacy)'::text);
    oks := array_append(oks, n = 0 and n2 = 0 and j ->> 'level' = 'out' and (public.get_pharmacy_medicine_level(b, p2) ->> 'level') = 'out'); details := array_append(details, concat_ws(' / ', n, n2, j ->> 'level'));
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    select count(*) into n from public.medicines where id = p1;
    names := array_append(names, 'the pharmacy that has it still reads it (to sell it)'::text);
    oks := array_append(oks, n = 1); details := array_append(details, n::text);
    perform set_config('role', 'postgres', true);
    p4 := private.bgte_private_product(b, 'k4', 'ZZ047 CREME SOLAIRE C', '6111004700001');
    names := array_append(names, 'a later upload with the same code is created excluded and hidden at once'::text);
    oks := array_append(oks, (select state = 'excluded' from private.private_products where medicine_id = p4)
                        and (select hidden_at is not null from public.medicines where id = p4)); details := array_append(details, coalesce(p4::text, 'null'));
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_adm, true);
    j := public.admin_unregistered_groups('ZZ047', 'excluded', 30, 0);
    j2 := public.admin_unregistered_counts();
    names := array_append(names, 'the « excluded » tab lists the group; the counts have excluded_products (3) and no old key'::text);
    oks := array_append(oks, (j ->> 'total')::int = 1 and (j2 ->> 'excluded_products')::int = 3 and not (j2 ? 'unregistered_products')
                        and (select (g ->> 'state') = 'excluded' and (g ->> 'products')::int = 3 from jsonb_array_elements(j -> 'groups') g limit 1)); details := array_append(details, j2::text);
    j := public.admin_review_unregistered('c:6111004700001', 'include', null);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'include (undo): the 3 products go back to « to review » and are visible again'::text);
    oks := array_append(oks, (j ->> 'products')::int = 3
                        and (select count(*) from private.private_products where state = 'pending' and medicine_id in (p1, p2, p4)) = 3
                        and (select count(*) from public.medicines where id in (p1, p2, p4) and hidden_at is null) = 3); details := array_append(details, j::text);
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '', true);
    select count(*) into n from public.search_medicines('ZZ047 CREME SOLAIRE', 20) sm where sm.id = p1;
    names := array_append(names, 'a citizen sees the product again after the exclusion is undone'::text);
    oks := array_append(oks, n = 1 and (public.get_pharmacy_medicine_level(a, p1) ->> 'level') = 'available'); details := array_append(details, n::text);

    -- ------------------------------------------------------------------ C. exclusion in one pharmacy
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_adm, true);
    j := public.admin_pharmacy_items(a, null, false, 30, 0);
    names := array_append(names, 'the supervisor lists the items of pharmacy A (3), none excluded, without any quantity'::text);
    oks := array_append(oks, (j ->> 'total')::int = 3 and jsonb_array_length(j -> 'items') = 3
                        and not exists (select 1 from jsonb_array_elements(j -> 'items') i where (i ->> 'excluded_here')::boolean or i ? 'quantity')); details := array_append(details, j ->> 'total');
    j := public.admin_pharmacy_items(a, 'seringue', false, 30, 0);
    names := array_append(names, 'search inside the pharmacy''s items'::text);
    oks := array_append(oks, (j ->> 'total')::int = 1 and j -> 'items' -> 0 ->> 'medicine_id' = p3::text and j -> 'items' -> 0 ->> 'product_state' = 'pending'); details := array_append(details, j ->> 'total');
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.admin_set_pharmacy_exclusion(a, p3, true); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.admin_pharmacy_items(a, null, false, 30, 0); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'an owner cannot exclude an item or list it through the supervisor functions'::text);
    oks := array_append(oks, got = 'not_admin / not_admin'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_adm, true);
    begin perform public.admin_set_pharmacy_exclusion(a, gen_random_uuid(), true); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'excluding an item the pharmacy does not have: item_not_found'::text);
    oks := array_append(oks, got = 'item_not_found'); details := array_append(details, got);

    j := public.admin_set_pharmacy_exclusion(a, p3, true);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'exclude p3 at A only: its availability row at A is gone, the one at B stays'::text);
    oks := array_append(oks, (j ->> 'excluded')::boolean
                        and not exists (select 1 from public.availability where pharmacy_id = a and medicine_id = p3)
                        and (select level = 'available' from public.availability where pharmacy_id = b and medicine_id = p3)); details := array_append(details, j::text);
    names := array_append(names, 'the pharmacy keeps its stock of it (2) and the product stays visible elsewhere'::text);
    oks := array_append(oks, (select quantity = 2 from public.inventory where pharmacy_id = a and medicine_id = p3)
                        and (select hidden_at is null from public.medicines where id = p3)); details := array_append(details, 'stock');
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '', true);
    names := array_append(names, 'a citizen sees « out » for it at A and « available » at B'::text);
    oks := array_append(oks, (public.get_pharmacy_medicine_level(a, p3) ->> 'level') = 'out' and (public.get_pharmacy_medicine_level(b, p3) ->> 'level') = 'available'); details := array_append(details, 'levels');
    perform set_config('role', 'postgres', true);
    update public.inventory set quantity = 9 where pharmacy_id = a and medicine_id = p3;
    names := array_append(names, 'a stock change at A does not bring the excluded item back to the public availability'::text);
    oks := array_append(oks, not exists (select 1 from public.availability where pharmacy_id = a and medicine_id = p3)); details := array_append(details, 'still excluded');
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_adm, true);
    j := public.admin_pharmacy_items(a, null, true, 30, 0);
    names := array_append(names, 'the « excluded only » filter returns just that item, flagged'::text);
    oks := array_append(oks, (j ->> 'total')::int = 1 and (j -> 'items' -> 0 ->> 'excluded_here')::boolean and j -> 'items' -> 0 ->> 'medicine_id' = p3::text); details := array_append(details, j ->> 'total');
    j := public.admin_pharmacy_items(a, null, false, 30, 0);
    names := array_append(names, 'in the full list the excluded item comes first'::text);
    oks := array_append(oks, j -> 'items' -> 0 ->> 'medicine_id' = p3::text); details := array_append(details, 'order');
    j := public.admin_set_pharmacy_exclusion(a, mreg, true);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'a registry medicine can also be excluded in one pharmacy (A), B keeps it'::text);
    oks := array_append(oks, not exists (select 1 from public.availability where pharmacy_id = a and medicine_id = mreg)
                        and exists (select 1 from public.availability where pharmacy_id = b and medicine_id = mreg)); details := array_append(details, 'registry');
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_adm, true);
    j := public.admin_set_pharmacy_exclusion(a, p3, false);
    j2 := public.admin_set_pharmacy_exclusion(a, mreg, false);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'cancel the exclusion: the availability rows come back with the right level (p3: 9 boxes = available)'::text);
    oks := array_append(oks, not (j ->> 'excluded')::boolean
                        and (select level = 'available' and in_stock from public.availability where pharmacy_id = a and medicine_id = p3)
                        and exists (select 1 from public.availability where pharmacy_id = a and medicine_id = mreg)
                        and not exists (select 1 from private.pharmacy_exclusions where pharmacy_id = a)); details := array_append(details, j::text);
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '', true);
    names := array_append(names, 'a citizen sees it at A again'::text);
    oks := array_append(oks, (public.get_pharmacy_medicine_level(a, p3) ->> 'level') = 'available'); details := array_append(details, 'level');

    -- ------------------------------------------------------------------ D. journal and closed doors
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'every decision is in the journal (exclude 1 / include 1 for the group; item excluded 2 / included 2)'::text);
    oks := array_append(oks, (select count(*) from private.admin_log where action = 'private_product_excluded') = 1
                        and (select count(*) from private.admin_log where action = 'private_product_include') = 1
                        and (select count(*) from private.admin_log where action = 'pharmacy_item_excluded' and pharmacy_id = a) = 2
                        and (select count(*) from private.admin_log where action = 'pharmacy_item_included' and pharmacy_id = a) = 2); details := array_append(details, 'journal');
    names := array_append(names, 'no private product is left in the old state, and the old check is gone'::text);
    oks := array_append(oks, not exists (select 1 from private.private_products where state not in ('pending', 'preparation', 'excluded'))
                        and not exists (select 1 from pg_constraint where conrelid = 'private.private_products'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%unregistered%')); details := array_append(details, 'state');
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_c, true);
    begin perform public.admin_pharmacy_items(a, null, false, 30, 0); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.admin_set_pharmacy_exclusion(a, p3, true); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'an anonymous session is refused by both new functions'::text);
    oks := array_append(oks, got = 'anonymous_not_allowed / anonymous_not_allowed'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'closed doors: anon cannot run them, nobody reads the new table, RLS is on'::text);
    oks := array_append(oks, not has_function_privilege('anon', 'public.admin_pharmacy_items(uuid,text,boolean,integer,integer)', 'execute')
                        and not has_function_privilege('anon', 'public.admin_set_pharmacy_exclusion(uuid,uuid,boolean)', 'execute')
                        and has_function_privilege('authenticated', 'public.admin_set_pharmacy_exclusion(uuid,uuid,boolean)', 'execute')
                        and not has_table_privilege('authenticated', 'private.pharmacy_exclusions', 'select')
                        and not has_table_privilege('anon', 'private.pharmacy_exclusions', 'select')
                        and (select relrowsecurity from pg_class where oid = 'private.pharmacy_exclusions'::regclass)); details := array_append(details, 'privileges');

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
      oks := array_append(oks, false);
      details := array_append(details, format('SQLSTATE %s: %s (after: %s)', sqlstate, sqlerrm,
        coalesce(names[array_length(names, 1)], 'setup')));
    end if;
  end;

  return query
    select t.t_name, case when t.t_ok then 'نجح' else 'فشل' end, t.t_detail
    from unnest(names, oks, details) with ordinality as t(t_name, t_ok, t_detail, t_i)
    order by t.t_i;
end;
$fn$;

select * from pg_temp.test_047();
