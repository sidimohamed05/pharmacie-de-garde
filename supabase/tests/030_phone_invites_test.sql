-- Dawaï — test of 030_phone_invites. Paste into the SQL Editor (after 030) and run.
-- Everything it creates is rolled back; only the result table is returned.
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_030()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();   -- owner of ph
  w uuid := gen_random_uuid();   -- active worker of ph
  r uuid := gen_random_uuid();   -- asks to join ph (number invited)
  r2 uuid := gen_random_uuid();  -- asks to join ph (number not invited)
  x uuid := gen_random_uuid();   -- owner of another pharmacy
  bad uuid := gen_random_uuid(); -- signed up with a wrong number
  c uuid := gen_random_uuid();   -- anonymous citizen
  as_o text; as_w text; as_r text; as_x text; as_c text;
  ph uuid; ph2 uuid;
  j jsonb;
  n int;
  got text;
  got2 text;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    -- ------------------------------------------------------------------ sign-up: phone from the metadata
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't030.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 030","phone":"+222 22 45 67 89"}'),
      (w, 't030.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 030","phone":"36456789"}'),
      (r, 't030.req@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Asks 030","phone":"٤٦٤٥٦٧٨٩"}'),
      (r2, 't030.req2@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Asks2 030","phone":"22111111"}'),
      (x, 't030.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 030"}'),
      (bad, 't030.bad@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Bad 030","phone":"12345"}'),
      (c, null, 'authenticated', 'authenticated', true, '{}');
    select string_agg(coalesce(phone, 'null'), ',' order by email) into got from public.profiles where id in (o, w, r, bad, x);
    names := array_append(names, 'sign-up: phone normalized (+222, spaces, Arabic digits), wrong one dropped'::text);
    oks := array_append(oks, got = 'null,null,+22222456789,+22246456789,+22236456789'); details := array_append(details, got);

    insert into public.pharmacies (name, quartier, owner_id) values ('Test 030', 'ksar', o) returning id into ph;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 030 other', 'arafat', x) returning id into ph2;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (ph, o, 'owner', 'active'), (ph, w, 'worker', 'active'), (ph2, x, 'owner', 'active');
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_r := json_build_object('sub', r, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', true)::text;

    -- ------------------------------------------------------------------ privacy of the column
    got := has_column_privilege('authenticated', 'public.profiles', 'phone', 'select')::text || ' '
        || has_column_privilege('anon', 'public.profiles', 'phone', 'select')::text || ' '
        || has_column_privilege('authenticated', 'public.profiles', 'full_name', 'select')::text || ' '
        || has_table_privilege('authenticated', 'private.phone_invites', 'select')::text;
    names := array_append(names, 'phone column and invitations closed to clients, names still readable'::text);
    oks := array_append(oks, got = 'false false true false'); details := array_append(details, got);

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_w, true);
    select count(*) into n from public.profiles where id = o;  -- colleague: sees the owner's name
    begin perform phone from public.profiles where id = o; got := 'no error'; exception when others then got := sqlstate; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'a colleague reads the owner''s name, not their phone'::text);
    oks := array_append(oks, n = 1 and got = '42501'); details := array_append(details, ('rows ' || n || ' / phone: ' || got)::text);

    -- ------------------------------------------------------------------ own number
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_x, true);
    got := public.my_phone();
    got2 := public.set_my_phone('00222 47 00 00 01');
    begin perform public.set_my_phone('51234567'); got := coalesce(got, 'null') || ' / ' || 'no error'; exception when others then got := coalesce(got, 'null') || ' / ' || sqlerrm; end;
    got := got || ' / ' || public.my_phone();
    perform set_config('request.jwt.claims', as_c, true);
    begin perform public.set_my_phone('22456789'); got2 := got2 || ' / ' || 'no error'; exception when others then got2 := got2 || ' / ' || sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'my_phone / set_my_phone: normalized, wrong number and anonymous refused'::text);
    oks := array_append(oks, got = 'null / invalid_phone / +22247000001' and got2 = '+22247000001 / anonymous_not_allowed');
    details := array_append(details, (got || ' | ' || got2)::text);

    -- ------------------------------------------------------------------ invite by phone (owner)
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    j := public.invite_by_phone(ph, '46 45 67 89');
    perform public.invite_by_phone(ph, '+22246456789');  -- same number again: one row
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.phone_invites where pharmacy_id = ph;
    names := array_append(names, 'invite_by_phone: number, pharmacy name and join code; same number once'::text);
    oks := array_append(oks, j ->> 'phone' = '+22246456789' and j ->> 'name' = 'Test 030' and j ->> 'join_code' like 'PH-%' and n = 1);
    details := array_append(details, (j::text || ' / rows ' || n)::text);

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.invite_by_phone(ph, '22456789'); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.invite_by_phone(ph, '22456789'); got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.invite_by_phone(ph, '12'); got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('request.jwt.claims', as_c, true);
    begin perform public.invite_by_phone(ph, '22456789'); got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'invite refused: worker, other owner, wrong number, anonymous'::text);
    oks := array_append(oks, got = 'not_owner / not_owner / invalid_phone / anonymous_not_allowed'); details := array_append(details, got);

    -- ------------------------------------------------------------------ the invited person asks to join: never added by itself
    select join_code into got2 from public.pharmacies where id = ph;  -- (column hidden from clients)
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_r, true);
    perform public.join_pharmacy(got2);
    perform set_config('role', 'postgres', true);
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (ph, r2, 'worker', 'pending');
    select status into got from public.pharmacy_members where pharmacy_id = ph and user_id = r;
    names := array_append(names, 'invited number: the request still waits for the owner'::text); oks := array_append(oks, got = 'pending'); details := array_append(details, got);

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    select string_agg(pr.full_name || '=' || coalesce(t.phone, 'null') || ':' || t.invited, ', ' order by pr.full_name) into got
    from public.team_phones(ph) t join public.profiles pr on pr.id = t.user_id;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'team_phones (owner): every member and request, invited number marked'::text);
    oks := array_append(oks, got = 'Asks 030=+22246456789:true, Asks2 030=+22222111111:false, Owner 030=+22222456789:false, Worker 030=+22236456789:false');
    details := array_append(details, coalesce(got, 'null'));

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform count(*) from public.team_phones(ph); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_x, true);
    begin perform count(*) from public.team_phones(ph); got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('request.jwt.claims', as_r, true);
    begin perform count(*) from public.team_phones(ph); got := got || ' / ' || 'no error'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'team_phones refused: worker, other owner, the requester'::text);
    oks := array_append(oks, got = 'not_owner / not_owner / not_owner'); details := array_append(details, got);

    -- ------------------------------------------------------------------ daily limit, deletion
    insert into private.phone_invites (pharmacy_id, phone, invited_by)
    select ph, '+2222' || lpad(g::text, 7, '0'), o from generate_series(1, 49) g;
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    begin perform public.invite_by_phone(ph, '33333333'); got := 'no error'; exception when others then got := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'at most 50 invitations a day per pharmacy'::text); oks := array_append(oks, got = 'daily_limit_reached'); details := array_append(details, got);

    delete from public.pharmacies where id = ph;
    select count(*) into n from private.phone_invites where pharmacy_id = ph;
    names := array_append(names, 'pharmacy deleted: its invitations deleted'::text); oks := array_append(oks, n = 0); details := array_append(details, ('rows ' || n)::text);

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

select * from pg_temp.test_030();
