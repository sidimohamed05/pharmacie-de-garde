-- Dawaï — test of 033_member_departure. Paste into the SQL Editor (after 033) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_033()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner of ph
  w uuid := gen_random_uuid();   -- active worker, present, face enrolled, has sold: removed by the owner
  w2 uuid := gen_random_uuid();  -- active worker: leaves
  p uuid := gen_random_uuid();   -- pending request
  x uuid := gen_random_uuid();   -- owner of another pharmacy
  as_o text; as_w text; as_w2 text; as_p text; as_x text;
  ph uuid; ph2 uuid; m uuid;
  code text;
  j jsonb;
  n int;
  n2 int;
  got text;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    -- ------------------------------------------------------------------ setup (postgres)
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't033.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 033"}'),
      (w, 't033.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 033"}'),
      (w2, 't033.leaves@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Leaves 033"}'),
      (p, 't033.pending@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Pending 033"}'),
      (x, 't033.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 033"}');
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 033', 'ksar', o) returning id into ph;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 033 other', 'arafat', x) returning id into ph2;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (ph, o, 'owner', 'active'), (ph, w, 'worker', 'active'), (ph, w2, 'worker', 'active'),
      (ph, p, 'worker', 'pending'), (ph2, x, 'owner', 'active');
    insert into public.medicines (name, form, verified) values ('Test033 Alpha', 'Comprimé', true) returning id into m;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (ph, m, 50, 100);
    -- w: yesterday's shift (closed), present now, two face references, a planning row.
    insert into public.attendance (pharmacy_id, user_id, method, check_in_at, check_out_at)
      values (ph, w, 'face', now() - interval '1 day', now() - interval '20 hours');
    insert into public.attendance (pharmacy_id, user_id, method) values (ph, w, 'face');
    insert into private.face_embeddings (user_id, embedding)
      select u, array_fill(0.1::real, array[1024])::extensions.vector from unnest(array[w, w, w2]) u;
    insert into public.work_schedule (pharmacy_id, user_id, date, start_time, end_time)
      values (ph, w, current_date + 1, '08:00', '14:00');
    select join_code into code from public.pharmacies where id = ph;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w2 := json_build_object('sub', w2, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_p := json_build_object('sub', p, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;

    -- w sells once through the app (history that must stay).
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_w, true);
    perform public.sell_medicine(ph, null, 2, m);
    perform set_config('role', 'postgres', true);

    got := has_table_privilege('authenticated', 'private.member_departures', 'select')::text || ' '
        || has_function_privilege('authenticated', 'private.end_membership(uuid, uuid, text)', 'execute')::text;
    names := array_append(names, 'departures and the shared function closed to clients'::text);
    oks := array_append(oks, got = 'false false'); details := array_append(details, got);

    -- ------------------------------------------------------------------ no direct delete of an active member
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    delete from public.pharmacy_members where pharmacy_id = ph and user_id = w;
    get diagnostics n = row_count;
    perform set_config('request.jwt.claims', as_w2, true);
    delete from public.pharmacy_members where pharmacy_id = ph and user_id = w2;
    get diagnostics n2 = row_count;
    n := n + n2;
    names := array_append(names, 'table delete of an active member: refused (owner and worker)'::text);
    oks := array_append(oks, n = 0); details := array_append(details, ('rows ' || n)::text);

    -- ------------------------------------------------------------------ who may remove whom
    perform set_config('request.jwt.claims', as_w2, true);
    begin perform public.remove_member(ph, w); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a worker cannot remove anyone: not_owner'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.remove_member(ph, w); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'owner of another pharmacy: not_owner'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.remove_member(ph, o); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the owner cannot remove themself'::text); oks := array_append(oks, got = 'owner_cannot_be_removed'); details := array_append(details, got);

    begin perform public.leave_pharmacy(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the owner cannot leave'::text); oks := array_append(oks, got = 'owner_cannot_leave'); details := array_append(details, got);

    begin perform public.remove_member(ph, p); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a pending request is refused, not removed: member_not_found'::text); oks := array_append(oks, got = 'member_not_found'); details := array_append(details, got);

    -- ------------------------------------------------------------------ the owner removes w
    j := public.remove_member(ph, w);
    names := array_append(names, 'remove_member: done, was present'::text);
    oks := array_append(oks, j ->> 'name' = 'Worker 033' and (j ->> 'checked_out')::boolean); details := array_append(details, j::text);

    perform set_config('role', 'postgres', true);
    select count(*) filter (where check_out_at is null)::text || ' open, ' || count(*) || ' rows' into got
    from public.attendance where pharmacy_id = ph and user_id = w;
    names := array_append(names, 'checked out now; attendance history kept'::text); oks := array_append(oks, got = '0 open, 2 rows'); details := array_append(details, got);

    select (select count(*) from private.face_embeddings where user_id = w)::text || ' ' || (select count(*) from private.face_embeddings where user_id = w2)
        || ' ' || (select count(*) from public.work_schedule where user_id = w)
        || ' ' || (select count(*) from public.pharmacy_members where user_id = w) into got;
    names := array_append(names, 'face references, planning and membership of w gone; w2 untouched'::text); oks := array_append(oks, got = '0 1 0 0'); details := array_append(details, got);

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_w, true);
    select count(*) into n from public.inventory where pharmacy_id = ph;
    begin perform public.sell_medicine(ph, null, 1, m); got := 'no error'; exception when others then got := sqlerrm; end;
    begin perform public.pharmacy_stats(ph, current_date, current_date); got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'w: no stock, no sale, no statistics any more'::text);
    oks := array_append(oks, n = 0 and got not like '%no error%'); details := array_append(details, ('stock rows ' || n || ', ' || got)::text);

    perform set_config('request.jwt.claims', as_o, true);
    j := public.pharmacy_stats(ph, current_date, current_date);
    names := array_append(names, 'sales of w still in the statistics, with the name'::text);
    oks := array_append(oks, j -> 'by_member' @> jsonb_build_array(jsonb_build_object('user_id', w, 'name', 'Worker 033')));
    details := array_append(details, coalesce((j -> 'by_member')::text, 'null'));

    select string_agg(f.name || '/' || f.reason || '/' || f.by_name, ',') into got from public.former_members(ph) f;
    names := array_append(names, 'former_members: name, removed, by the owner'::text); oks := array_append(oks, got = 'Worker 033/removed/Owner 033'); details := array_append(details, coalesce(got, 'null'));

    begin perform public.remove_member(ph, w); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'removed twice: member_not_found'::text); oks := array_append(oks, got = 'member_not_found'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_w2, true);
    begin perform public.former_members(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'former_members: owner only'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got);

    -- ------------------------------------------------------------------ w2 leaves
    j := public.leave_pharmacy(ph);
    names := array_append(names, 'leave_pharmacy: done, was not present'::text);
    oks := array_append(oks, j ->> 'name' = 'Leaves 033' and not (j ->> 'checked_out')::boolean); details := array_append(details, j::text);

    perform set_config('role', 'postgres', true);
    select string_agg(action || ':' || target || ':' || (admin_id = case action when 'member_left' then w2 else o end)::text, ',' order by id)
      into got from private.admin_log where pharmacy_id = ph;
    names := array_append(names, 'journal: removal by the owner, departure by the worker'::text);
    oks := array_append(oks, got = 'member_removed:Worker 033:true,member_left:Leaves 033:true'); details := array_append(details, coalesce(got, 'null'));

    select count(*) into n from private.face_embeddings where user_id = w2;
    names := array_append(names, 'leaving deletes the face references too'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows ' || n)::text);

    -- ------------------------------------------------------------------ a pending request can still be cancelled; w comes back
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_p, true);
    delete from public.pharmacy_members where pharmacy_id = ph and user_id = p;
    get diagnostics n = row_count;
    names := array_append(names, 'pending request: still cancelled by its author'::text); oks := array_append(oks, n = 1); details := array_append(details, ('rows ' || n)::text);

    perform set_config('request.jwt.claims', as_w, true);
    j := public.join_pharmacy(code);
    names := array_append(names, 'w joins again with the code: pending, no access yet'::text);
    oks := array_append(oks, j ->> 'status' = 'pending' and not private.is_member(ph)); details := array_append(details, j::text);

    perform set_config('request.jwt.claims', as_o, true);
    perform public.approve_member(ph, w);
    select string_agg(f.name || ':' || f.back, ',' order by f.name) into got from public.former_members(ph) f;
    perform set_config('request.jwt.claims', as_w, true);
    names := array_append(names, 'accepted again: access back, both departures listed, w marked back'::text);
    oks := array_append(oks, private.is_member(ph) and got = 'Leaves 033:false,Worker 033:true'); details := array_append(details, coalesce(got, 'null'));

    perform set_config('role', 'postgres', true);
    delete from public.pharmacies where id = ph;
    select count(*) into n from private.member_departures where pharmacy_id = ph;
    names := array_append(names, 'pharmacy deleted: its departures deleted'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows ' || n)::text);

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

select * from pg_temp.test_033();
