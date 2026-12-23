-- Dawaï — test of 031_manual_payments. Paste into the SQL Editor (after 031) and run.
-- Everything it creates is rolled back (receipts rows included); only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_031()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner of ph
  d uuid := gen_random_uuid();   -- owner of a demo pharmacy
  w uuid := gen_random_uuid();   -- worker of ph
  x uuid := gen_random_uuid();   -- owner of another pharmacy
  a uuid := gen_random_uuid();   -- supervisor
  c uuid := gen_random_uuid();   -- anonymous citizen
  as_o text; as_d text; as_w text; as_x text; as_a text; as_c text;
  ph uuid; ph2 uuid; demo uuid;
  r1 uuid; r2 uuid; r4 uuid;
  j jsonb;
  n int;
  got text;
  got2_tmp text;
  t0 timestamptz;
  t1 timestamptz;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't031.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 031","phone":"22456789"}'),
      (d, 't031.demo@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Demo 031"}'),
      (w, 't031.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 031"}'),
      (x, 't031.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 031"}'),
      (a, 't031.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Admin 031"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    insert into private.admins (user_id) values (a);
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 031', 'ksar', o) returning id into ph;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 031 other', 'arafat', x) returning id into ph2;
    insert into public.pharmacies (name, quartier, owner_id, is_demo) values ('Test 031 demo', 'tevragh_zeina', d, true) returning id into demo;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (ph, o, 'owner', 'active'), (ph, w, 'worker', 'active'), (ph2, x, 'owner', 'active'), (demo, d, 'owner', 'active');
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_d := json_build_object('sub', d, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_a := json_build_object('sub', a, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text;

    -- ------------------------------------------------------------------ closed to clients, bucket private
    select has_table_privilege('authenticated', 'private.payment_requests', 'select')::text || ' '
        || b.public::text || ' ' || b.file_size_limit::text || ' ' || array_to_string(b.allowed_mime_types, ',')
    into got from storage.buckets b where b.id = 'payment-receipts';
    names := array_append(names, 'requests closed to clients; bucket private, 2 MB, images only'::text);
    oks := array_append(oks, got = 'false false 2097152 image/jpeg,image/png,image/webp'); details := array_append(details, coalesce(got, 'no bucket'));

    -- ------------------------------------------------------------------ settings (supervisor)
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    begin perform public.admin_set_payment_settings(1000, '22000001', null, null); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_a, true);
    begin perform public.admin_set_payment_settings(1000, '12', null, null); got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.admin_set_payment_settings(-5, null, null, null); got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform public.admin_set_payment_settings(1000, '22 00 00 01', '٤٦٠٠٠٠٠٢', '');
    j := public.admin_payment_settings();
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.admin_log where action = 'payment_settings' and admin_id = a;
    names := array_append(names, 'settings: owner refused, wrong number / price refused, numbers cleaned, logged'::text);
    oks := array_append(oks, got = 'not_admin / invalid_number / invalid_price' and j ->> 'bankily_number' = '22000001'
                             and j ->> 'masrvi_number' = '46000002' and j ->> 'sedad_number' is null and n = 1);
    details := array_append(details, (got || ' | ' || j::text || ' | log ' || n)::text);

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    j := public.payment_options(ph);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'payment_options: price, months, only the methods with a number'::text);
    oks := array_append(oks, (j ->> 'price_mru')::numeric = 1000 and j -> 'months' = '[12]'::jsonb
                             and j -> 'methods' = '[{"method":"bankily","number":"22000001"},{"method":"masrvi","number":"46000002"}]'::jsonb);
    details := array_append(details, j::text);

    -- ------------------------------------------------------------------ declare a payment (owner)
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    j := public.create_payment_request(ph, 'bankily', ' ab 12 ٣٤ ', 12);
    r1 := (j ->> 'id')::uuid;
    perform set_config('role', 'postgres', true);
    select reference || ' ' || amount_mru::int || ' ' || receiver || ' ' || status into got from private.payment_requests where id = r1;
    names := array_append(names, 'owner declares: reference cleaned, amount computed here (annual price 1000), waits'::text);
    oks := array_append(oks, got = 'AB1234 1000 22000001 pending' and (j ->> 'amount_mru')::numeric = 1000
                             and j ->> 'receipt_folder' = ph::text || '/' || r1::text);
    details := array_append(details, (got || ' | ' || j::text)::text);

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.create_payment_request(ph, 'bankily', 'W1234', 12); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.create_payment_request(ph, 'bankily', 'X1234', 12); got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('request.jwt.claims', as_c, true);
    begin perform public.create_payment_request(ph, 'bankily', 'C1234', 12); got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('request.jwt.claims', as_d, true);
    begin perform public.create_payment_request(demo, 'bankily', 'D1234', 12); got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'declare refused: worker, other owner, anonymous, demo pharmacy'::text);
    oks := array_append(oks, got = 'not_owner / not_owner / anonymous_not_allowed / demo_pharmacy'); details := array_append(details, got);

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    begin perform public.create_payment_request(ph, 'bankily', 'M1234', 2); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.create_payment_request(ph, 'sedad', 'S1234', 12); got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.create_payment_request(ph, 'cash', 'K1234', 12); got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.create_payment_request(ph, 'bankily', '12', 12); got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.create_payment_request(ph, 'bankily', 'AB1234', 12); got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'declare refused: 2 months, method without number, unknown method, short number, same number again'::text);
    oks := array_append(oks, got = 'invalid_months / invalid_method / invalid_method / invalid_reference / reference_used'); details := array_append(details, got);

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    r2 := (public.create_payment_request(ph, 'masrvi', 'AB1234', 12) ->> 'id')::uuid;   -- same number, other method: allowed
    begin perform public.create_payment_request(ph, 'masrvi', 'Z9999', 12); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'same number on another method allowed; at most 2 waiting'::text);
    oks := array_append(oks, r2 is not null and got = 'too_many_pending'); details := array_append(details, got);

    -- ------------------------------------------------------------------ receipts (Storage policies)
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    insert into storage.objects (bucket_id, name) values ('payment-receipts', ph::text || '/' || r1::text || '.jpg');
    begin insert into storage.objects (bucket_id, name) values ('payment-receipts', ph::text || '/' || r1::text || '.png'); got := 'no error';
    exception when others then got := sqlstate; end;
    begin insert into storage.objects (bucket_id, name) values ('payment-receipts', ph::text || '/' || r2::text || '.gif'); got := got || ' / ' || 'no error';
    exception when others then got := got || ' / ' || sqlstate; end;
    perform set_config('request.jwt.claims', as_w, true);
    begin insert into storage.objects (bucket_id, name) values ('payment-receipts', ph::text || '/' || r2::text || '.jpg'); got := got || ' / ' || 'no error';
    exception when others then got := got || ' / ' || sqlstate; end;
    perform set_config('request.jwt.claims', as_x, true);
    begin insert into storage.objects (bucket_id, name) values ('payment-receipts', ph2::text || '/' || r2::text || '.jpg'); got := got || ' / ' || 'no error';
    exception when others then got := got || ' / ' || sqlstate; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'receipt: owner once per request; 2nd, .gif, worker, other owner refused'::text);
    oks := array_append(oks, got = '42501 / 42501 / 42501 / 42501'); details := array_append(details, got);

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    select count(*)::text into got from storage.objects where bucket_id = 'payment-receipts' and name like ph::text || '/%';
    perform set_config('request.jwt.claims', as_x, true);
    select got || ' ' || count(*) into got from storage.objects where bucket_id = 'payment-receipts' and name like ph::text || '/%';
    perform set_config('request.jwt.claims', as_w, true);
    select got || ' ' || count(*) into got from storage.objects where bucket_id = 'payment-receipts' and name like ph::text || '/%';
    perform set_config('request.jwt.claims', as_a, true);
    select got || ' ' || count(*) into got from storage.objects where bucket_id = 'payment-receipts' and name like ph::text || '/%';
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'receipt read: owner 1, other owner 0, worker 0, supervisor 1'::text);
    oks := array_append(oks, got = '1 0 0 1'); details := array_append(details, got);

    -- ------------------------------------------------------------------ supervisor list
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    begin perform public.admin_payment_requests(); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_a, true);
    j := public.admin_payment_requests();
    perform set_config('role', 'postgres', true);
    select string_agg(e ->> 'reference' || ':' || (e ->> 'method') || ':' || coalesce(e ->> 'receipt_path', '-'), ', ' order by e ->> 'method') into got2_tmp
    from jsonb_array_elements(j -> 'items') as t(e)
    where (e ->> 'pharmacy_id')::uuid = ph;
    -- (both were made in this transaction: same created_at, so they are compared sorted by method)
    names := array_append(names, 'admin list: owner refused; both pending requests of the pharmacy, with receipt'::text);
    oks := array_append(oks, got = 'not_admin' and got2_tmp = 'AB1234:bankily:' || ph::text || '/' || r1::text || '.jpg, AB1234:masrvi:-'
                             and (j ->> 'pending')::int >= 2);
    details := array_append(details, (got || ' | ' || coalesce(got2_tmp, 'null'))::text);

    -- ------------------------------------------------------------------ refuse
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_a, true);
    begin perform public.admin_reject_payment(r2, '  '); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.admin_reject_payment(r2, 'nope'); got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('request.jwt.claims', as_a, true);
    perform public.admin_reject_payment(r2, 'رقم العملية غير موجود');
    begin perform public.admin_reject_payment(r2, 'again'); got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'refuse: reason required, owner refused, only once'::text);
    oks := array_append(oks, got = 'reason_required / not_admin / payment_already_decided'); details := array_append(details, got);

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    r4 := (public.create_payment_request(ph, 'masrvi', 'ab1234', 12) ->> 'id')::uuid;   -- refused number declared again
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'after a refusal: the same number can be declared again'::text);
    oks := array_append(oks, r4 is not null); details := array_append(details, coalesce(r4::text, 'null'));

    -- ------------------------------------------------------------------ confirm
    select ends_at into t0 from private.subscriptions where pharmacy_id = ph;   -- trial, still running
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_a, true);
    j := public.admin_confirm_payment(r1);
    begin perform public.admin_confirm_payment(r1); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    select plan || ' ' || (ends_at = t0 + interval '12 months')::text into got2_tmp from private.subscriptions where pharmacy_id = ph;
    names := array_append(names, 'confirm (running): +12 months after the current end, plan paid, only once'::text);
    oks := array_append(oks, got2_tmp = 'paid true' and (j ->> 'ends_at')::timestamptz = t0 + interval '12 months' and got = 'payment_already_decided');
    details := array_append(details, (got2_tmp || ' | ' || got)::text);

    update private.subscriptions set ends_at = now() - interval '10 days' where pharmacy_id = ph;
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_a, true);
    perform public.admin_confirm_payment(r4);
    perform set_config('role', 'postgres', true);
    select ends_at into t1 from private.subscriptions where pharmacy_id = ph;
    names := array_append(names, 'confirm (ended): +12 months counted from today'::text);
    oks := array_append(oks, t1 = now() + interval '12 months'); details := array_append(details, t1::text);

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    begin insert into storage.objects (bucket_id, name) values ('payment-receipts', ph::text || '/' || r4::text || '.jpg'); got := 'no error';
    exception when others then got := sqlstate; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'receipt refused once the request is decided'::text);
    oks := array_append(oks, got = '42501'); details := array_append(details, got);

    -- ------------------------------------------------------------------ history (owner) and journal
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    j := public.my_payment_requests(ph);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.my_payment_requests(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    select string_agg((e ->> 'status') || ':' || coalesce(e ->> 'reject_reason', '-'), ', ' order by e ->> 'status') into got2_tmp
    from jsonb_array_elements(j) as t(e);
    names := array_append(names, 'history: every request with status and reason; worker refused'::text);
    oks := array_append(oks, got2_tmp = 'confirmed:-, confirmed:-, rejected:رقم العملية غير موجود' and got = 'not_owner');
    details := array_append(details, (coalesce(got2_tmp, 'null') || ' | ' || got)::text);

    select string_agg(action, ',' order by id) into got from private.admin_log where pharmacy_id = ph and admin_id = a;
    names := array_append(names, 'journal: refuse and both confirms, by the supervisor'::text);
    oks := array_append(oks, got = 'payment_rejected,payment_confirmed,payment_confirmed'); details := array_append(details, coalesce(got, 'null'));

    delete from public.pharmacies where id = ph;
    select count(*) into n from private.payment_requests where pharmacy_id = ph;
    names := array_append(names, 'pharmacy deleted: its requests deleted'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows ' || n)::text);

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

select * from pg_temp.test_031();
