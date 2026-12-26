-- Dawaï — test of 065_supplier_directory. Paste into the SQL Editor (after 065; the seed may or may not be in) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_065()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o1 uuid := gen_random_uuid();   -- owner of pharmacy A
  o2 uuid := gen_random_uuid();   -- owner of pharmacy B
  w uuid := gen_random_uuid();    -- worker of A
  adm uuid := gen_random_uuid();
  as_o1 text; as_o2 text; as_w text; as_adm text;
  a uuid; b uuid; d uuid; d2 uuid; s1 uuid; s2 uuid; s3 uuid;
  j jsonb; j2 jsonb; got text; n int;
  today date := (now() at time zone 'Africa/Nouakchott')::date;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o1, 't065.a@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"A 065"}'),
      (o2, 't065.b@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"B 065"}'),
      (w, 't065.w@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"W 065"}'),
      (adm, 't065.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Admin 065"}');
    insert into private.admins (user_id) values (adm);
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 065 A', 'ksar', o1) returning id into a;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 065 B', 'ksar', o2) returning id into b;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o1, 'owner', 'active'), (b, o2, 'owner', 'active'), (a, w, 'worker', 'active');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id in (a, b);
    as_o1 := json_build_object('sub', o1, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_o2 := json_build_object('sub', o2, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_adm := json_build_object('sub', adm, 'role', 'authenticated', 'is_anonymous', false)::text;
    perform set_config('role', 'authenticated', true);

    -- Pharmacy A already had its own supplier before the directory knew it, under another writing.
    step := 'before the entry';
    perform set_config('request.jwt.claims', as_o1, true);
    s1 := public.save_supplier(a, null, 'Zzz-Distri Test S.A.', p_customer_no => 'A-111', p_terms => 'credit', p_credit_days => 30,
                                p_rep_name => 'Rep A');

    step := 'admin';
    perform set_config('request.jwt.claims', as_o1, true);
    begin perform public.admin_supplier_directory(); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.admin_save_supplier_directory(null, '{"name":"Hack"}'); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    names := array_append(names, 'a pharmacy owner cannot read or write the supervisor''s side'::text);
    oks := array_append(oks, got = 'not_admin not_admin'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_adm, true);
    d := public.admin_save_supplier_directory(null, jsonb_build_object('name', 'ZZZ DISTRI TEST', 'aliases', jsonb_build_array('ZZZ-DISTRY'),
           'phones', jsonb_build_array('45000000'), 'payment_accounts', jsonb_build_array('BMCI 000'), 'return_hours_nktt', 72,
           'return_hours_interior', 168, 'check_note', 'phone to verify'));
    begin perform public.admin_save_supplier_directory(null, '{"name":"zzz distry"}'); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'an entry under an alias of another is refused'::text); oks := array_append(oks, got = 'directory_exists'); details := array_append(details, got);

    step := 'two pharmacies';
    perform set_config('request.jwt.claims', as_o2, true);
    j := (select e from jsonb_array_elements(public.list_supplier_directory(b)) e where (e ->> 'id')::uuid = d);
    names := array_append(names, 'B sees the public data, not the note, and does not have it yet'::text);
    oks := array_append(oks, j -> 'payment_accounts' ->> 0 = 'BMCI 000' and not j ? 'check_note' and j ->> 'supplier_id' is null);
    details := array_append(details, j::text);
    s2 := public.save_supplier(b, null, 'ZZZ DISTRI TEST', p_customer_no => 'B-222', p_terms => 'cash', p_rep_name => 'Rep B');
    perform public.set_supplier_opening(b, s2, 700, today);
    j := (select e from jsonb_array_elements(public.list_suppliers(b)) e where (e ->> 'id')::uuid = s2);
    perform set_config('request.jwt.claims', as_o1, true);
    j2 := (select e from jsonb_array_elements(public.list_suppliers(a)) e where (e ->> 'id')::uuid = s1);
    names := array_append(names, 'both are linked to the same entry (A''s older supplier by its name)'::text);
    oks := array_append(oks, (j -> 'directory' ->> 'id')::uuid = d and (j2 -> 'directory' ->> 'id')::uuid = d);
    details := array_append(details, coalesce(j2 -> 'directory' ->> 'id', 'null'));
    names := array_append(names, 'A sees only its own number, rep, terms and balance'::text);
    oks := array_append(oks, j2 ->> 'customer_no' = 'A-111' and j2 ->> 'rep_name' = 'Rep A' and j2 ->> 'terms' = 'credit'
      and (j2 ->> 'debt')::numeric = 0 and jsonb_array_length(public.list_suppliers(a)) = 1);
    details := array_append(details, j2::text);
    names := array_append(names, 'B sees only its own'::text);
    oks := array_append(oks, j ->> 'customer_no' = 'B-222' and j ->> 'rep_name' = 'Rep B' and j ->> 'terms' = 'cash'
      and (j ->> 'debt')::numeric = 700);
    details := array_append(details, j::text);
    begin perform public.supplier_statement(a, s2); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.list_suppliers(b); got := got || ' no error'; exception when others then got := got || ' ' || sqlerrm; end;
    names := array_append(names, 'A cannot open B''s supplier'::text); oks := array_append(oks, got = 'supplier_not_found not_member'); details := array_append(details, got);
    perform public.set_supplier_return_hours(a, s1, 48);
    j := (select e from jsonb_array_elements(public.list_suppliers(a)) e where (e ->> 'id')::uuid = s1);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.set_supplier_return_hours(a, s1, 1); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the delay of the pharmacy is its own; a worker does not set it'::text);
    oks := array_append(oks, (j ->> 'return_hours')::int = 48 and got = 'not_owner'); details := array_append(details, got);

    step := 'gti';
    perform set_config('request.jwt.claims', as_o1, true);
    j := public.gti_preview(a, jsonb_build_array(jsonb_build_object('party', 'Zzz Distry', 'code', '1/26', 'amount', '10', 'due', today::text)));
    names := array_append(names, 'GTI: a name of the directory is proposed as a supplier'::text);
    oks := array_append(oks, j -> 'parties' -> 0 ->> 'suggestion' = 'supplier' and j -> 'parties' -> 0 ->> 'directory' = 'ZZZ DISTRI TEST');
    details := array_append(details, j::text);
    j := public.gti_apply(a, gen_random_uuid(), 'f', jsonb_build_array(jsonb_build_object('party', 'Zzz Distry', 'code', '1/26', 'amount', '10', 'due', today::text)),
           jsonb_build_array(jsonb_build_object('key', j -> 'parties' -> 0 ->> 'key', 'kind', 'supplier')));
    names := array_append(names, 'GTI under another name of the entry: the same supplier, none created'::text);
    oks := array_append(oks, (j ->> 'suppliers_created')::int = 0 and jsonb_array_length(public.list_suppliers(a)) = 1);
    details := array_append(details, j::text);

    step := 'my numbers';
    j := public.import_supplier_accounts(a, jsonb_build_array(
      jsonb_build_object('name', 'zzz distry', 'customer_no', 'A-999', 'terms', 'credit', 'credit_days', '45'),
      jsonb_build_object('name', 'Qqq Nouveau Test', 'customer_no', 'N-1', 'terms', 'cash')));
    names := array_append(names, 'import preview: one of mine, one new, nothing written'::text);
    oks := array_append(oks, j -> 0 ->> 'match' = 'mine' and j -> 1 ->> 'match' = 'new' and jsonb_array_length(public.list_suppliers(a)) = 1);
    details := array_append(details, j::text);
    perform public.import_supplier_accounts(a, jsonb_build_array(
      jsonb_build_object('name', 'zzz distry', 'customer_no', 'A-999', 'terms', 'credit', 'credit_days', '45'),
      jsonb_build_object('name', 'Qqq Nouveau Test', 'customer_no', 'N-1', 'terms', 'cash')), true);
    j := public.list_suppliers(a);
    names := array_append(names, 'import applied: number and terms filled, the new one added'::text);
    oks := array_append(oks, jsonb_array_length(j) = 2
      and exists (select 1 from jsonb_array_elements(j) e where (e ->> 'id')::uuid = s1 and e ->> 'customer_no' = 'A-999'
                  and (e ->> 'credit_days')::int = 45 and e ->> 'rep_name' = 'Rep A'));
    details := array_append(details, j::text);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.import_supplier_accounts(a, '[{"name":"x y"}]', true); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a worker cannot import'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);

    step := 'the supervisor sees the own suppliers';
    perform set_config('request.jwt.claims', as_adm, true);
    j := public.admin_supplier_directory();
    names := array_append(names, 'the new own supplier waits for the supervisor, with no private field'::text);
    oks := array_append(oks, exists (select 1 from jsonb_array_elements(j -> 'unlinked') e where e ->> 'name' = 'Qqq Nouveau Test'
                  and not e ? 'customer_no') and position('N-1' in j::text) = 0 and position('A-999' in j::text) = 0);
    details := array_append(details, (j -> 'unlinked')::text);
    names := array_append(names, 'customers appear as a count only; the entry says 2 pharmacies and keeps its note'::text);
    oks := array_append(oks, jsonb_typeof(j -> 'customers') = 'number'
      and exists (select 1 from jsonb_array_elements(j -> 'entries') e where (e ->> 'id')::uuid = d
                  and (e ->> 'pharmacies')::int = 2 and e ->> 'check_note' = 'phone to verify'));
    details := array_append(details, (j ->> 'customers'));
    perform public.admin_resolve_supplier_name('Qqq Nouveau Test', d);
    perform set_config('request.jwt.claims', as_o1, true);
    j := public.list_suppliers(a);
    names := array_append(names, 'merged as an alias: the pharmacy''s supplier is linked'::text);
    oks := array_append(oks, (select count(*) from jsonb_array_elements(j) e where (e -> 'directory' ->> 'id')::uuid = d) = 2);
    details := array_append(details, j::text);

    perform set_config('role', 'postgres', true);
    select count(*) into n from pg_class c where c.relnamespace = 'private'::regnamespace
      and c.relname in ('supplier_directory', 'supplier_directory_dismissed') and c.relrowsecurity;
    names := array_append(names, 'row level security on the two tables'::text); oks := array_append(oks, n = 2); details := array_append(details, n::text);

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'unexpected error'::text);
      oks := array_append(oks, false);
      details := array_append(details, sqlstate || ' ' || sqlerrm || ' @ ' || step);
    end if;
  end;
  return query
    select x.n, case when x.ok then 'نجح' else 'فشل' end, x.d
    from unnest(names, oks, details) as x(n, ok, d);
end;
$fn$;

select * from pg_temp.test_065();
