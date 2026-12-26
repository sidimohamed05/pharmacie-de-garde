-- Dawaï — test of 051_import_names. Paste into the SQL Editor (after 051) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح » (16 rows).
create or replace function pg_temp.test_051()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();     -- owner of pharmacy A
  o2 uuid := gen_random_uuid();    -- owner of pharmacy B
  w uuid := gen_random_uuid();     -- worker of A
  as_o text; as_o2 text; as_w text;
  a uuid; b uuid; reg uuid; m_sw uuid; m_34 uuid; m_bc uuid; m_b1 uuid; m_b2 uuid; m_b34 uuid;
  s uuid; j jsonb; j2 jsonb; old_rows jsonb; new_rows jsonb;
  n int; got text; lbl text := 'صنف بلا اسم — ';
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't051.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 051"}'),
      (o2, 't051.owner2@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 051 B"}'),
      (w, 't051.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 051"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 051', 'ksar', o) returning id into a;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 051 B', 'ksar', o2) returning id into b;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (b, o2, 'owner', 'active'), (a, w, 'worker', 'active');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days' where pharmacy_id in (a, b);
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_o2 := json_build_object('sub', o2, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;

    -- ------------------------------------------------------------------ A. what the earlier importer had made
    old_rows := jsonb_build_array(
      jsonb_build_object('key', 'n:3606000051001', 'name', '3606000051001', 'label', '3606000051001', 'stock', 2, 'price', 100),
      jsonb_build_object('key', 'n:510034', 'name', '510034', 'label', '510034', 'stock', 1, 'price', 20),
      jsonb_build_object('key', 'n:6111000051009', 'name', '6111000051009', 'label', '6111000051009', 'stock', 4, 'price', 30),
      jsonb_build_object('key', 'n:510915', 'name', '510915', 'label', '510915', 'stock', 0),
      jsonb_build_object('key', 'n:8690000051002', 'name', '8690000051002', 'label', '8690000051002', 'stock', 3, 'price', 50));
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    s := (public.bgte_start_sync(a, 'old.xlsx', false, false) ->> 'sync_id')::uuid;
    perform public.bgte_sync_chunk(s, old_rows, 0);
    perform public.bgte_finish_sync(s);
    perform set_config('role', 'postgres', true);
    select medicine_id into m_sw from private.bgte_links where pharmacy_id = a and bgte_key = 'n:3606000051001';
    select medicine_id into m_34 from private.bgte_links where pharmacy_id = a and bgte_key = 'n:510034';
    select medicine_id into m_bc from private.bgte_links where pharmacy_id = a and bgte_key = 'n:6111000051009';
    select medicine_id into m_b1 from private.bgte_links where pharmacy_id = a and bgte_key = 'n:510915';
    select medicine_id into m_b2 from private.bgte_links where pharmacy_id = a and bgte_key = 'n:8690000051002';
    -- Since then the barcode of one of them became known (registry).
    insert into public.medicines (name, verified, barcode) values ('TEST051 REGISTRE 500', true, '6111000051009') returning id into reg;

    -- ------------------------------------------------------------------ B. the same file again, corrected by the app
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.bgte_match(a, jsonb_build_array(
      jsonb_build_object('i', 1, 'key', 'n:TEST051 CERAVE LOTION', 'name', 'TEST051 CERAVE LOTION', 'barcode', '3606000051001',
        'cip13', '[]'::jsonb, 'old_keys', jsonb_build_array('n:3606000051001')),
      jsonb_build_object('i', 2, 'key', 'n:510034', 'name', lbl || '510034', 'cip13', '[]'::jsonb, 'needs_name', true),
      jsonb_build_object('i', 3, 'key', 'n:6111000051009', 'name', lbl || '6111000051009', 'barcode', '6111000051009', 'cip13', '[]'::jsonb, 'needs_name', true),
      jsonb_build_object('i', 4, 'key', 'n:TEST051 BANYO', 'name', 'TEST051 BANYO', 'cip13', '[]'::jsonb,
        'old_keys', jsonb_build_array('n:510915', 'n:8690000051002'))));
    names := array_append(names, 'a swapped line finds the item its digits made'::text);
    oks := array_append(oks, j -> 0 ->> 'status' = 'linked' and (j -> 0 ->> 'medicine_id')::uuid = m_sw
      and (j -> 3 ->> 'medicine_id')::uuid = m_b1); details := array_append(details, j::text);
    names := array_append(names, 'a nameless item is looked up by its barcode again'::text);
    oks := array_append(oks, j -> 2 ->> 'status' = 'barcode' and (j -> 2 ->> 'medicine_id')::uuid = reg
      and (j -> 1 ->> 'medicine_id')::uuid = m_34); details := array_append(details, (j -> 2)::text);

    new_rows := jsonb_build_array(
      jsonb_build_object('key', 'n:TEST051 CERAVE LOTION', 'name', 'TEST051 CERAVE LOTION', 'label', 'TEST051 CERAVE LOTION', 'medicine_id', m_sw,
        'stock', 2, 'price', 100, 'barcodes', jsonb_build_array('3606000051001'), 'old_keys', jsonb_build_array('n:3606000051001')),
      jsonb_build_object('key', 'n:510034', 'name', lbl || '510034', 'label', lbl || '510034', 'medicine_id', m_34, 'stock', 1, 'price', 20),
      jsonb_build_object('key', 'n:6111000051009', 'name', lbl || '6111000051009', 'label', lbl || '6111000051009', 'medicine_id', reg,
        'stock', 4, 'price', 30, 'barcodes', jsonb_build_array('6111000051009')),
      jsonb_build_object('key', 'n:TEST051 BANYO', 'name', 'TEST051 BANYO', 'label', 'TEST051 BANYO', 'medicine_id', m_b1, 'stock', 3, 'price', 50,
        'barcodes', jsonb_build_array('8690000051002'), 'old_keys', jsonb_build_array('n:510915', 'n:8690000051002')),
      jsonb_build_object('key', 'n:510777', 'name', lbl || '510777', 'label', lbl || '510777', 'stock', 6, 'price', 10));

    s := (public.bgte_start_sync(a, 'new.xlsx', false, true) ->> 'sync_id')::uuid;
    perform public.bgte_sync_chunk(s, new_rows, 0);
    perform public.bgte_finish_sync(s);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'the preview renames, merges and creates nothing'::text);
    oks := array_append(oks, (select name from public.medicines where id = m_sw) = '3606000051001'
      and exists (select 1 from public.medicines where id = m_b2)
      and (select count(*) from public.inventory where pharmacy_id = a) = 5);
    details := array_append(details, 'preview');

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    s := (public.bgte_start_sync(a, 'new.xlsx', false, false) ->> 'sync_id')::uuid;
    j := public.bgte_sync_chunk(s, new_rows, 0);
    j2 := public.bgte_sync_chunk(s, new_rows, 0);   -- sent again
    j2 := public.bgte_finish_sync(s);
    perform set_config('role', 'postgres', true);

    select count(*) into n from public.inventory where pharmacy_id = a;
    names := array_append(names, 'no second copy: 5 items before, 5 after (one merged away, one new)'::text);
    oks := array_append(oks, n = 5 and (j2 ->> 'zeroed')::int = 0); details := array_append(details, n || ' / ' || j2::text);
    names := array_append(names, 'swapped item: renamed, visible, same stock'::text);
    oks := array_append(oks, (select name = 'TEST051 CERAVE LOTION' and hidden_at is null from public.medicines where id = m_sw)
      and (select quantity from public.inventory where pharmacy_id = a and medicine_id = m_sw) = 2);
    details := array_append(details, (select name from public.medicines where id = m_sw));
    names := array_append(names, 'nameless item: labelled, state unnamed, hidden from citizens, kept in stock'::text);
    oks := array_append(oks, (select name = lbl || '510034' and hidden_at is not null from public.medicines where id = m_34)
      and (select state from private.private_products where medicine_id = m_34) = 'unnamed'
      and (select quantity from public.inventory where pharmacy_id = a and medicine_id = m_34) = 1);
    details := array_append(details, (select name from public.medicines where id = m_34));
    names := array_append(names, 'named by the barcode: the old copy is merged into the registry medicine, quantity = the file'::text);
    oks := array_append(oks, not exists (select 1 from public.medicines where id = m_bc)
      and (select quantity from public.inventory where pharmacy_id = a and medicine_id = reg) = 4);
    details := array_append(details, coalesce((select quantity::text from public.inventory where pharmacy_id = a and medicine_id = reg), 'none'));
    names := array_append(names, 'two old copies of one swapped name become one item with the file''s quantity'::text);
    oks := array_append(oks, not exists (select 1 from public.medicines where id = m_b2)
      and (select quantity from public.inventory where pharmacy_id = a and medicine_id = m_b1) = 3
      and (select name from public.medicines where id = m_b1) = 'TEST051 BANYO'
      and private.barcode_medicine(a, '8690000051002') = m_b1
      and not exists (select 1 from private.bgte_links where pharmacy_id = a and bgte_key in ('n:3606000051001', 'n:510915', 'n:8690000051002')));
    details := array_append(details, coalesce((select name from public.medicines where id = m_b1), 'none'));

    -- ------------------------------------------------------------------ C. citizens, the filter, naming
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    select count(*) into n from public.search_medicines('صنف بلا', 8);
    names := array_append(names, 'citizens never find an unnamed item'::text);
    oks := array_append(oks, n = 0 and not exists (select 1 from public.get_medicine_availability(m_34)));
    details := array_append(details, n::text);
    perform set_config('request.jwt.claims', as_w, true);
    got := array_length(public.stock_unnamed(a), 1)::text;
    begin perform public.name_item(a, m_34, 'TEST051 NOM'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'the filter lists the 2 unnamed items; a worker cannot name'::text);
    oks := array_append(oks, got = '2 / not_owner'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o2, true);
    begin perform public.stock_unnamed(a); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.name_item(b, m_34, 'TEST051 VOL'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'another pharmacy neither reads nor names them'::text);
    oks := array_append(oks, got = 'not_member / item_not_found'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.name_item(a, m_34, '12345'); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.name_item(a, m_sw, 'TEST051 AUTRE'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'a name needs letters; a named item is not renamed here'::text);
    oks := array_append(oks, got = 'invalid_name / item_not_found'); details := array_append(details, got);
    perform public.name_item(a, m_34, '  TEST051   Sirop Nommé ');
    select count(*) into n from public.search_medicines('test051 sirop', 8);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'named: the name is kept clean and citizens find it'::text);
    oks := array_append(oks, n = 1 and (select name from public.medicines where id = m_34) = 'TEST051 Sirop Nommé'
      and (select state from private.private_products where medicine_id = m_34) = 'pending');
    details := array_append(details, n::text);

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    s := (public.bgte_start_sync(a, 'new.xlsx', false, false) ->> 'sync_id')::uuid;
    perform public.bgte_sync_chunk(s, jsonb_build_array(new_rows -> 1), 0);
    perform public.bgte_finish_sync(s, false, false);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'the next upload keeps the name the pharmacist typed'::text);
    oks := array_append(oks, (select name = 'TEST051 Sirop Nommé' and hidden_at is null from public.medicines where id = m_34));
    details := array_append(details, (select name from public.medicines where id = m_34));

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o2, true);
    s := (public.bgte_start_sync(b, 'b.xlsx', false, false) ->> 'sync_id')::uuid;
    perform public.bgte_sync_chunk(s, jsonb_build_array(new_rows -> 4), 0);
    perform public.bgte_finish_sync(s, false, false);
    perform set_config('role', 'postgres', true);
    select medicine_id into m_b34 from private.bgte_links where pharmacy_id = b and bgte_key = 'n:510777';
    names := array_append(names, 'the same code in another pharmacy is another nameless item, hidden too'::text);
    oks := array_append(oks, m_b34 is distinct from (select medicine_id from private.bgte_links where pharmacy_id = a and bgte_key = 'n:510777')
      and (select hidden_at is not null from public.medicines where id = m_b34)
      and (select state from private.private_products where medicine_id = m_b34) = 'unnamed');
    details := array_append(details, coalesce((select name from public.medicines where id = m_b34), 'none'));

    names := array_append(names, 'anon calls none of the new functions, clients none of the helpers'::text);
    oks := array_append(oks, not has_function_privilege('anon', 'public.stock_unnamed(uuid)', 'execute')
      and not has_function_privilege('anon', 'public.name_item(uuid,uuid,text)', 'execute')
      and not has_function_privilege('anon', 'public.bgte_match(uuid,jsonb)', 'execute')
      and not has_function_privilege('anon', 'public.bgte_sync_chunk(uuid,jsonb,integer)', 'execute')
      and not has_function_privilege('authenticated', 'private.rename_product(uuid,text)', 'execute')
      and not has_function_privilege('authenticated', 'private.import_fix_names(uuid,jsonb,jsonb)', 'execute'));
    details := array_append(details, 'privileges');

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
      oks := array_append(oks, false);
      details := array_append(details, format('SQLSTATE %s: %s (after: %s)', sqlstate, sqlerrm,
        coalesce(names[array_length(names, 1)], 'setup')));
    end if;
  end;

  perform set_config('role', 'postgres', true);
  return query
    select t.t_name, case when t.t_ok then 'نجح' else 'فشل' end, t.t_detail
    from unnest(names, oks, details) as t(t_name, t_ok, t_detail);
end;
$fn$;

select * from pg_temp.test_051();
