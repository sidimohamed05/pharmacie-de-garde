-- Dawaï — test of 060_internal_invoice_ref. Paste into the SQL Editor (after 060) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
create or replace function pg_temp.test_060()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  o uuid := gen_random_uuid();
  w uuid := gen_random_uuid();
  v uuid := gen_random_uuid();
  x uuid := gen_random_uuid();
  as_o text; as_w text; as_v text; as_x text;
  a uuid; b uuid; s1 uuid; s2 uuid;
  y text := extract(year from (now() at time zone 'Africa/Nouakchott'))::int::text;
  r1 text; r2 text; r3 text; got text; inv jsonb;
begin
  begin
    update private.subscription_settings set trial_days = 90;
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't060.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 060"}'),
      (w, 't060.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 060"}'),
      (v, 't060.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 060","account_kind":"viewer"}'),
      (x, 't060.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 060"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 060', 'ksar', o) returning id into a;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 060 B', 'ksar', x) returning id into b;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, w, 'worker', 'active'), (b, x, 'owner', 'active');
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, v, 'active', 'owner');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null where pharmacy_id in (a, b);
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    perform set_config('role', 'authenticated', true);

    step := 'numbers';
    perform set_config('request.jwt.claims', as_o, true);
    s1 := public.save_supplier(a, null, 'Grossiste 060');
    s2 := public.save_supplier(a, null, 'Grossiste 060 bis');
    r1 := public.next_invoice_ref(a);
    perform set_config('request.jwt.claims', as_w, true);
    r2 := public.next_invoice_ref(a);
    names := array_append(names, 'INT-year-0001 then 0002, the worker too'::text);
    oks := array_append(oks, r1 = 'INT-' || y || '-0001' and r2 = 'INT-' || y || '-0002'); details := array_append(details, r1 || ' / ' || r2);
    perform set_config('request.jwt.claims', as_x, true);
    got := public.next_invoice_ref(b);
    names := array_append(names, 'each pharmacy counts on its own'::text); oks := array_append(oks, got = 'INT-' || y || '-0001'); details := array_append(details, got);

    step := 'drafts';
    perform set_config('request.jwt.claims', as_o, true);
    inv := jsonb_build_object('supplier_id', s1, 'date', (now() at time zone 'Africa/Nouakchott')::date, 'terms', 'cash', 'version', 0, 'lines', '[]'::jsonb);
    perform public.save_purchase_draft(a, inv || jsonb_build_object('id', gen_random_uuid(), 'ref', r1));
    -- typed by hand before the counter reaches it
    perform public.save_purchase_draft(a, inv || jsonb_build_object('id', gen_random_uuid(), 'ref', 'INT-' || y || '-0003', 'supplier_id', s2));
    r3 := public.next_invoice_ref(a);
    names := array_append(names, 'a number typed by hand is skipped'::text); oks := array_append(oks, r3 = 'INT-' || y || '-0004'); details := array_append(details, r3);
    perform public.save_purchase_draft(a, inv || jsonb_build_object('id', gen_random_uuid(), 'ref', 'FA-77'));
    begin
      perform public.save_purchase_draft(a, inv || jsonb_build_object('id', gen_random_uuid(), 'ref', 'FA-77'));
      got := 'no error';
    exception when others then got := sqlerrm; end;
    names := array_append(names, 'a real number is still refused twice'::text); oks := array_append(oks, got = 'duplicate_invoice'); details := array_append(details, got);

    step := 'others';
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.next_invoice_ref(a); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'viewer refused'::text); oks := array_append(oks, got = 'viewer_read_only'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.next_invoice_ref(a); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'stranger refused'::text); oks := array_append(oks, got = 'not_member'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'no direct access to the counters, none for anon'::text);
    oks := array_append(oks, not has_table_privilege('authenticated', 'private.invoice_ref_counters', 'select')
      and not has_function_privilege('anon', 'public.next_invoice_ref(uuid)', 'execute'));
    details := array_append(details, 'privileges'::text);

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'the test ran to the end'::text);
      oks := array_append(oks, false);
      details := array_append(details, format('%s %s (after: %s)', sqlstate, sqlerrm, step));
    end if;
  end;
  return query
    select n_, case when ok_ then 'نجح'::text else 'فشل'::text end, d_
    from unnest(names, oks, details) with ordinality as u(n_, ok_, d_, i) order by i;
end;
$fn$;
select * from pg_temp.test_060();
