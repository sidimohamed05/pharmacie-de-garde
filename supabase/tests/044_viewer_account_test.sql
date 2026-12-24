-- Dawaï — test of 044_viewer_account. Paste into the SQL Editor (after 044) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_044()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  adm uuid := gen_random_uuid();  -- supervisor
  o uuid := gen_random_uuid();    -- owner of A
  w uuid := gen_random_uuid();    -- worker of A
  x uuid := gen_random_uuid();    -- owner of B (a pharmacist who is not in A)
  v uuid := gen_random_uuid();    -- viewer account
  v2 uuid := gen_random_uuid();   -- second viewer account
  v3 uuid := gen_random_uuid();   -- third viewer account (linked by the supervisor)
  c uuid := gen_random_uuid();    -- plain account (pharmacist by default, no pharmacy)
  as_adm text; as_o text; as_w text; as_x text; as_v text; as_v2 text; as_c text; as_v3 text;
  a uuid; b uuid; med uuid;
  code_a text;
  la uuid; lb uuid; l2 uuid; l3 uuid;
  j jsonb; j2 jsonb;
  n int; n2 int; n3 int; n4 int; n5 int; n6 int;
  got text;
  d date;
begin
  d := private.today_nkc();
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (adm, 't044.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Admin 044"}'),
      (o, 't044.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner 044"}'),
      (w, 't044.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker 044"}'),
      (x, 't044.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other 044","account_kind":"pharmacist"}'),
      (v, 't044.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer 044","account_kind":"viewer","phone":"34000001"}'),
      (v2, 't044.viewer2@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer2 044","account_kind":"viewer"}'),
      (v3, 't044.viewer3@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer3 044","account_kind":"viewer"}'),
      (c, 't044.plain@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Plain 044","account_kind":"admin"}');
    insert into private.admins (user_id) values (adm);
    update public.profiles set phone = '+22233000044' where id = x;
    insert into public.pharmacies (name, quartier, owner_id, phone) values ('Test 044 A', 'ksar', o, '+22222044001') returning id into a;
    insert into public.pharmacies (name, quartier, owner_id) values ('Test 044 B', 'arafat', x) returning id into b;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, w, 'worker', 'active'), (b, x, 'owner', 'active');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days' where pharmacy_id in (a, b);
    insert into public.medicines (name, form) values ('Test044 Med', 'tab') returning id into med;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, med, 0, 10), (b, med, 0, 10);
    select join_code into code_a from public.pharmacies where id = a;
    as_adm := json_build_object('sub', adm, 'role', 'authenticated', 'is_anonymous', false, 'aal', 'aal1')::text;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v2 := json_build_object('sub', v2, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v3 := json_build_object('sub', v3, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_c := json_build_object('sub', c, 'role', 'authenticated', 'is_anonymous', false)::text;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    perform public.add_stock_batch(a, med, 10, current_date + 400, null, null, 6);
    perform public.sell_medicine(a, null, 2, med);    -- revenue 20, cost 12, profit 8
    perform set_config('role', 'postgres', true);
    insert into private.push_tokens (token, user_id, platform, lang) values
      (repeat('o', 40), o, 'android', 'ar'), (repeat('v', 40), v, 'android', 'ar'), (repeat('w', 40), w, 'android', 'ar');
    delete from public.push_outbox;

    -- ------------------------------------------------------------------ A. the kind of account
    names := array_append(names, 'sign-up: « viewer » in the metadata gives a viewer account; anything else a pharmacist'::text);
    oks := array_append(oks, (select account_kind from public.profiles where id = v) = 'viewer'
                             and (select account_kind from public.profiles where id = o) = 'pharmacist'
                             and (select account_kind from public.profiles where id = c) = 'pharmacist');
    details := array_append(details, 'profiles.account_kind'::text);

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_v, true);
    begin update public.profiles set account_kind = 'pharmacist' where id = v; got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a client cannot change his account kind (column privilege)'::text);
    perform set_config('role', 'postgres', true);
    oks := array_append(oks, got like 'permission denied%' and private.account_kind(v) = 'viewer'); details := array_append(details, got);

    begin update public.profiles set account_kind = 'pharmacist' where id = v; got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'even a direct update (SQL Editor) is refused: account_kind_locked'::text);
    oks := array_append(oks, got = 'account_kind_locked' and private.account_kind(v) = 'viewer'); details := array_append(details, got);

    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'a client reads the kind of his own account'::text);
    oks := array_append(oks, (select account_kind from public.profiles where id = v) = 'viewer'); details := array_append(details, 'select'::text);

    -- ------------------------------------------------------------------ B. a viewer account is never a pharmacist
    begin perform public.create_pharmacy('Test 044 V', 'ksar', null, '+22222044009', null, 18.08, -15.97, null); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'viewer account: cannot create a pharmacy'::text);
    oks := array_append(oks, got = 'viewer_account'); details := array_append(details, got);

    begin perform public.join_pharmacy(substring(code_a from 4)); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'viewer account: cannot ask to join a team as a worker'::text);
    oks := array_append(oks, got = 'viewer_account'); details := array_append(details, got);

    perform set_config('role', 'postgres', true);
    begin insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, v, 'worker', 'active'); got := 'ok'; exception when others then got := sqlerrm; end;
    begin insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, v, 'owner', 'active'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin update public.pharmacies set owner_id = v where id = a; got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin insert into public.pharmacies (name, quartier, owner_id) values ('Test 044 X', 'ksar', v); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'direct writes (trigger): no team row, no ownership for a viewer account'::text);
    oks := array_append(oks, got = 'viewer_account / viewer_account / viewer_account / viewer_account'); details := array_append(details, got);

    begin insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (a, c, 'viewer', 'active'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the role « viewer » no longer exists in pharmacy_members (check constraint)'::text);
    oks := array_append(oks, got like '%pharmacy_members_role_check%'
                             and not exists (select 1 from public.pharmacy_members where role = 'viewer'));
    details := array_append(details, got);

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_o, true);
    begin perform public.add_worker_by_email(a, 't044.viewer@dawai.test'); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.invite_by_phone(a, '34000001'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'owner: adding a viewer account to the team by e-mail or by phone is refused'::text);
    oks := array_append(oks, got = 'viewer_account / viewer_account'); details := array_append(details, got);

    begin perform public.add_worker_by_email(a, 't044.plain@dawai.test', 'viewer'); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.invite_by_phone(a, '33000099', 'viewer'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.approve_member(a, c, 'viewer'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'team invitations and approvals: the role « viewer » is refused (invalid_role)'::text);
    oks := array_append(oks, got = 'invalid_role / invalid_role / invalid_role'); details := array_append(details, got);

    names := array_append(names, 'set_member_role is gone (team = owner, worker)'::text);
    oks := array_append(oks, to_regprocedure('public.set_member_role(uuid,uuid,text)') is null
                             and to_regprocedure('private.set_member_role(uuid,uuid,text)') is null);
    details := array_append(details, 'dropped'::text);

    -- ------------------------------------------------------------------ C. a pharmacist account is never a viewer
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.request_viewer_link(code_a); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.my_viewer_settings(); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.set_daily_summary(true); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'pharmacist account: cannot ask to be a viewer, has no viewer settings'::text);
    oks := array_append(oks, got = 'not_viewer_account / not_viewer_account / not_viewer_account'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.invite_viewer(a, 't044.other@dawai.test'); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.invite_viewer(a, '33000044'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.invite_viewer(a, 't044.worker@dawai.test'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'owner: inviting a pharmacist account as a viewer (e-mail or phone, even his own worker) is refused'::text);
    oks := array_append(oks, got = 'not_viewer_account / not_viewer_account / not_viewer_account'); details := array_append(details, got);

    perform set_config('role', 'postgres', true);
    begin insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (b, x, 'active', 'admin'); got := 'ok'; exception when others then got := sqlerrm; end;
    begin insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by) values (a, o, 'active', 'admin'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'direct writes (trigger): a pharmacist is never linked as a viewer, not even to another pharmacy or his own'::text);
    oks := array_append(oks, got = 'not_viewer_account / not_viewer_account'); details := array_append(details, got);

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_adm, true);
    begin perform public.admin_link_viewer(a, x, 'x'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'supervisor: linking a pharmacist account as a viewer is refused too'::text);
    oks := array_append(oks, got = 'not_viewer_account'); details := array_append(details, got);

    -- ------------------------------------------------------------------ D. the viewer asks, the owner answers
    perform set_config('request.jwt.claims', as_v, true);
    select count(*) into n from public.inventory where pharmacy_id = a;
    names := array_append(names, 'before any link: the viewer sees nothing of A'::text);
    oks := array_append(oks, n = 0 and not private.is_member(a)); details := array_append(details, n::text);

    begin perform public.request_viewer_link('9999'); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.request_viewer_link('abc'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.request_viewer_link('22000000'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'request: unknown code / not a code or a phone / unknown phone'::text);
    oks := array_append(oks, got = 'pharmacy_not_found / invalid_code / pharmacy_not_found'); details := array_append(details, got);

    j := public.request_viewer_link(code_a);   -- « PH-1234 » form
    la := (j ->> 'link_id')::uuid;
    names := array_append(names, 'request by code: pending, waiting for the owner'::text);
    oks := array_append(oks, j ->> 'status' = 'pending' and (j ->> 'pharmacy_id') = a::text); details := array_append(details, j::text);

    begin perform public.request_viewer_link(code_a); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the same request twice: already_requested'::text);
    oks := array_append(oks, got = 'already_requested'); details := array_append(details, got);

    j := public.my_viewer_links();
    names := array_append(names, 'viewer''s list: one outgoing request; still no access'::text);
    oks := array_append(oks, jsonb_array_length(j) = 1 and j -> 0 ->> 'direction' = 'outgoing' and jsonb_array_length(public.my_pharmacies()) = 0);
    details := array_append(details, j::text);

    begin perform public.accept_viewer_link(la); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the viewer cannot accept his own request (not_your_turn)'::text);
    oks := array_append(oks, got = 'not_your_turn'); details := array_append(details, got);

    perform set_config('role', 'postgres', true);
    names := array_append(names, 'the owner is notified of the request (push with the pharmacy id)'::text);
    oks := array_append(oks, exists (select 1 from public.push_outbox where user_id = o and kind = 'viewer_request' and args ->> 'pharmacy_id' = a::text));
    details := array_append(details, (select count(*) from public.push_outbox)::text);
    perform set_config('role', 'authenticated', true);

    perform set_config('request.jwt.claims', as_o, true);
    j := public.pharmacy_viewer_links(a);
    names := array_append(names, 'owner''s list: the request, with the viewer''s name, waiting for his answer'::text);
    oks := array_append(oks, jsonb_array_length(j) = 1 and j -> 0 ->> 'direction' = 'incoming' and j -> 0 ->> 'name' = 'Viewer 044');
    details := array_append(details, j::text);

    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.accept_viewer_link(la); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.pharmacy_viewer_links(a); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.invite_viewer(a, '34000001'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.accept_viewer_link(la); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.end_viewer_link(la); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'a worker or another pharmacy''s owner can neither see, accept, invite nor end A''s links'::text);
    oks := array_append(oks, got = 'link_not_found / not_owner / not_owner / link_not_found / link_not_found'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_o, true);
    j := public.accept_viewer_link(la);
    begin perform public.accept_viewer_link(la); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the owner accepts: link active; accepting again = already_linked'::text);
    oks := array_append(oks, j ->> 'status' = 'active' and got = 'already_linked'); details := array_append(details, j::text || ' / ' || got);

    -- ------------------------------------------------------------------ E. what a linked viewer sees and cannot do (037–043 on the link)
    perform set_config('request.jwt.claims', as_v, true);
    names := array_append(names, 'linked viewer: reader of A, never a writer, not the owner'::text);
    perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', as_v, true);
    oks := array_append(oks, private.is_viewer(a) and private.is_member(a) and not private.is_team_member(a) and not private.can_write(a)
                             and not private.is_owner(a) and private.can_see_profit(a) and not private.is_viewer(b) and not private.is_member(b));
    details := array_append(details, 'helpers'::text);
    perform set_config('role', 'authenticated', true);

    begin perform public.sell_medicine(a, null, 1, med); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.add_stock_batch(a, med, 5, current_date + 400, null, null, 6); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.set_stock(a, med, 99, 10); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.check_in(null, 18.1, -15.9, a); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'linked viewer: cannot sell, receive, change stock nor clock in (viewer_read_only / not_owner / not_member)'::text);
    oks := array_append(oks, got = 'viewer_read_only / viewer_read_only / not_owner / not_member'); details := array_append(details, got);
    begin perform public.sell_medicine(b, null, 1, med); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'linked to A only: B is closed to him'::text);
    oks := array_append(oks, got = 'not_member'); details := array_append(details, got);

    select count(*) into n from public.inventory where pharmacy_id = a;
    select count(*) into n2 from public.pharmacy_members where pharmacy_id = a;
    select count(*) into n3 from public.profiles where id in (o, w);
    names := array_append(names, 'linked viewer: reads the stock, the team (2 rows) and the names of the team'::text);
    oks := array_append(oks, n = 1 and n2 = 2 and n3 = 2); details := array_append(details, n || ' / ' || n2 || ' / ' || n3);

    j := public.pharmacies_group_summary(d - 1, d + 1);
    j2 := public.my_pharmacies();
    names := array_append(names, 'group summary and my_pharmacies list A as role viewer, with revenue 20 and profit 8'::text);
    oks := array_append(oks, jsonb_array_length(j) = 1 and (j -> 0 ->> 'revenue')::numeric = 20 and (j -> 0 ->> 'profit')::numeric = 8
                             and j -> 0 ->> 'role' = 'viewer'
                             and jsonb_array_length(j2) = 1 and j2 -> 0 ->> 'role' = 'viewer');
    details := array_append(details, j::text);

    select count(*), count(t.profit) into n, n2 from public.pharmacy_transactions(a, d - 1, d + 1) t;
    names := array_append(names, 'transactions log: the viewer reads the sale with its profit'::text);
    oks := array_append(oks, n = 1 and n2 = 1); details := array_append(details, n || ' / ' || n2);

    begin j := public.pharmacy_stats(a, d - 1, d + 1); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.team_phones(a); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin j2 := public.my_subscription(a); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'viewer reads statistics, team phones, subscription state (no price)'::text);
    oks := array_append(oks, got = 'ok / ok / ok' and (j2 -> 'price_mru') = 'null'::jsonb); details := array_append(details, got);

    perform set_config('role', 'postgres', true);
    insert into public.reservations (code, pharmacy_id, medicine_id, quantity, user_id, customer_name, customer_phone, status, expires_at)
      values (private.new_reservation_code(), a, med, 1, c, 'Citizen', '+22222000009', 'pending', now() + interval '1 day');
    perform set_config('role', 'authenticated', true);
    select count(*) into n from public.reservations where pharmacy_id = a;
    names := array_append(names, 'no reservation row for a viewer (042)'::text);
    oks := array_append(oks, n = 0); details := array_append(details, n::text);

    perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', as_o, true);
    names := array_append(names, 'pharmacy_people: owner, worker and the viewer; reservations never go to the viewer'::text);
    oks := array_append(oks, (select count(*) from private.pharmacy_people(a)) = 3
                             and exists (select 1 from private.pharmacy_people(a) where user_id = v and role = 'viewer')
                             and not exists (select 1 from public.push_outbox where user_id = v and kind = 'reservation_new'));
    details := array_append(details, 'people'::text);
    perform set_config('role', 'authenticated', true);

    -- ------------------------------------------------------------------ F. the owner invites, the viewer answers
    perform set_config('request.jwt.claims', as_x, true);
    j := public.invite_viewer(b, 't044.viewer@dawai.test');
    lb := (j ->> 'link_id')::uuid;
    names := array_append(names, 'owner of B invites the viewer by e-mail: pending'::text);
    oks := array_append(oks, j ->> 'status' = 'pending'); details := array_append(details, j::text);

    begin perform public.invite_viewer(b, 't044.viewer@dawai.test'); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.accept_viewer_link(lb); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.invite_viewer(b, 'nobody@dawai.test'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.invite_viewer(b, '12'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.invite_viewer(b, '   '); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'invitation: twice = already_invited; the owner cannot accept it; unknown person / bad phone / empty refused'::text);
    oks := array_append(oks, got = 'already_invited / not_your_turn / user_not_found / invalid_phone / invalid_contact'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_v, true);
    j := public.my_viewer_links();
    names := array_append(names, 'viewer''s list: A active, the invitation of B to answer comes first'::text);
    oks := array_append(oks, jsonb_array_length(j) = 2 and j -> 0 ->> 'direction' = 'incoming' and j -> 1 ->> 'direction' = 'active');
    details := array_append(details, j::text);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'the viewer is notified of the invitation'::text);
    oks := array_append(oks, exists (select 1 from public.push_outbox where user_id = v and kind = 'viewer_invite' and args ->> 'pharmacy_id' = b::text));
    details := array_append(details, 'push'::text);
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_v, true);

    select count(*) into n from public.inventory where pharmacy_id = b;
    begin perform public.accept_viewer_link(la); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a pending invitation gives no access to B yet'::text);
    oks := array_append(oks, n = 0); details := array_append(details, n::text);

    j := public.accept_viewer_link(lb);
    select count(*) into n from public.inventory where pharmacy_id = b;
    names := array_append(names, 'the viewer accepts: B opens, with A (two pharmacies)'::text);
    oks := array_append(oks, j ->> 'status' = 'active' and n = 1 and jsonb_array_length(public.my_pharmacies()) = 2); details := array_append(details, j::text);

    -- invitation by phone to the second viewer, who then asks the same pharmacy: both sides agree
    perform set_config('request.jwt.claims', as_o, true);
    perform set_config('role', 'postgres', true);
    update public.profiles set phone = '+22234000002' where id = v2;
    perform set_config('role', 'authenticated', true);
    j := public.invite_viewer(a, '34 00 00 02');
    l2 := (j ->> 'link_id')::uuid;
    perform set_config('request.jwt.claims', as_v2, true);
    j := public.request_viewer_link('22044001');
    names := array_append(names, 'invited by phone, then asks the same pharmacy by its phone: both sides agree, the link opens'::text);
    oks := array_append(oks, j ->> 'status' = 'active' and (j ->> 'link_id')::uuid = l2); details := array_append(details, j::text);

    -- the viewer asks, then the owner invites him: also opens
    perform set_config('request.jwt.claims', as_v3, true);
    perform public.request_viewer_link(code_a);
    perform set_config('request.jwt.claims', as_o, true);
    j := public.invite_viewer(a, 't044.viewer3@dawai.test');
    names := array_append(names, 'asked, then invited by the owner: the link opens'::text);
    oks := array_append(oks, j ->> 'status' = 'active'); details := array_append(details, j::text);
    l3 := (j ->> 'link_id')::uuid;

    -- ------------------------------------------------------------------ G. unlinking, refusing, withdrawing (journal)
    perform set_config('request.jwt.claims', as_v3, true);
    perform public.end_viewer_link(l3);                       -- unlink (viewer)
    perform set_config('request.jwt.claims', as_v2, true);
    perform public.end_viewer_link(l2);                       -- unlink (viewer)
    select count(*) into n from public.inventory where pharmacy_id = a;
    names := array_append(names, 'the viewer unlinks himself at any time: no more access'::text);
    oks := array_append(oks, n = 0 and jsonb_array_length(public.my_pharmacies()) = 0); details := array_append(details, n::text);

    perform set_config('request.jwt.claims', as_o, true);
    j := public.invite_viewer(a, 't044.viewer2@dawai.test');
    perform public.end_viewer_link((j ->> 'link_id')::uuid);  -- cancel (the owner withdraws his invitation)
    perform set_config('request.jwt.claims', as_v2, true);
    j := public.request_viewer_link(code_a);
    perform set_config('request.jwt.claims', as_o, true);
    perform public.end_viewer_link((j ->> 'link_id')::uuid);  -- decline (the owner refuses the request)
    perform set_config('request.jwt.claims', as_v, true);
    perform public.end_viewer_link(lb);                       -- unlink B (viewer)
    perform set_config('request.jwt.claims', as_x, true);
    j := public.invite_viewer(b, 't044.viewer@dawai.test');
    perform set_config('request.jwt.claims', as_v, true);
    perform public.end_viewer_link((j ->> 'link_id')::uuid);  -- decline (the viewer refuses the invitation)
    perform set_config('request.jwt.claims', as_o, true);
    perform public.end_viewer_link(la);                       -- unlink A (owner)
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.viewer_links where viewer_id in (v, v2, v3);
    names := array_append(names, 'withdraw, refuse, unlink from both sides: no link left'::text);
    oks := array_append(oks, n = 0); details := array_append(details, n::text);

    select count(*) filter (where action = 'request'), count(*) filter (where action = 'invite'),
           count(*) filter (where action = 'accept'), count(*) filter (where action = 'decline'),
           count(*) filter (where action = 'cancel'), count(*) filter (where action = 'unlink')
      into n, n2, n3, n4, n5, n6
      from private.viewer_link_log where viewer_id in (v, v2, v3) and pharmacy_id in (a, b);
    names := array_append(names, 'the journal keeps every kind of operation (request, invite, accept, decline, cancel, unlink), each with its actor'::text);
    oks := array_append(oks, n > 0 and n2 > 0 and n3 > 0 and n4 > 0 and n5 > 0 and n6 > 0
                             and not exists (select 1 from private.viewer_link_log
                                             where viewer_id in (v, v2, v3) and (actor_id is null or actor_kind not in ('viewer', 'owner'))));
    details := array_append(details, format('request %s, invite %s, accept %s, decline %s, cancel %s, unlink %s', n, n2, n3, n4, n5, n6));

    -- ------------------------------------------------------------------ H. limits
    insert into private.viewer_link_log (action, actor_id, actor_kind, viewer_id, details)
      select 'request', v, 'viewer', v, '{"filler":true}'::jsonb from generate_series(1, 20);
    insert into private.viewer_link_log (action, actor_id, actor_kind, pharmacy_id, details)
      select 'invite', o, 'owner', a, '{"filler":true}'::jsonb from generate_series(1, 30);
    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_v, true);
    begin perform public.request_viewer_link(code_a); got := 'ok'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.invite_viewer(a, 't044.viewer@dawai.test'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'daily limits: 20 requests per viewer, 30 invitations per pharmacy'::text);
    oks := array_append(oks, got = 'daily_limit_reached / daily_limit_reached'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    delete from private.viewer_link_log g where g.details = '{"filler":true}';
    perform set_config('role', 'authenticated', true);

    -- ------------------------------------------------------------------ I. notifications, daily summary
    perform set_config('request.jwt.claims', as_v, true);
    j := public.request_viewer_link(code_a);
    perform set_config('request.jwt.claims', as_o, true);
    perform public.accept_viewer_link((j ->> 'link_id')::uuid);
    perform set_config('request.jwt.claims', as_c, true);
    begin perform public.set_daily_summary(true); got := 'ok'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_v, true);
    j := public.my_viewer_settings();
    perform public.set_daily_summary(true);
    j2 := public.my_viewer_settings();
    names := array_append(names, 'daily summary: viewer only, off by default, switchable'::text);
    oks := array_append(oks, got = 'not_viewer_account' and (j ->> 'daily_summary') = 'false' and (j2 ->> 'daily_summary') = 'true');
    details := array_append(details, got || ' / ' || j::text || ' / ' || j2::text);

    perform set_config('role', 'postgres', true);
    n := private.queue_viewer_daily();
    n2 := private.queue_viewer_daily();
    names := array_append(names, 'queue_viewer_daily: one push (1 pharmacy, 2 boxes sold, revenue 20), never twice the same day'::text);
    oks := array_append(oks, n = 1 and n2 = 0
                             and exists (select 1 from public.push_outbox where user_id = v and kind = 'viewer_daily'
                                         and (args ->> 'pharmacies') = '1' and (args ->> 'sales')::int = 1 and (args ->> 'revenue')::int = 20));
    details := array_append(details, n || ' / ' || n2);

    insert into private.stock_batches (pharmacy_id, medicine_id, quantity, expires_on) values (a, med, 2, current_date + 20);
    n := private.queue_expiry_reminders();
    names := array_append(names, 'expiry reminder: reaches the owner, the worker and the linked viewer (with the pharmacy id)'::text);
    oks := array_append(oks, n >= 1
                             and exists (select 1 from public.push_outbox where user_id = v and kind = 'expiry_soon' and args ->> 'pharmacy_id' = a::text)
                             and exists (select 1 from public.push_outbox where user_id = o and kind = 'expiry_soon')
                             and exists (select 1 from public.push_outbox where user_id = w and kind = 'expiry_soon'));
    details := array_append(details, n::text);

    perform set_config('request.jwt.claims', as_adm, true);
    perform set_config('role', 'authenticated', true);
    perform public.admin_suspend(a, 'test');
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'a suspended pharmacy: its viewer is notified (the owner is not pushed)'::text);
    oks := array_append(oks, exists (select 1 from public.push_outbox where user_id = v and kind = 'pharmacy_suspended' and args ->> 'pharmacy_id' = a::text)
                             and not exists (select 1 from public.push_outbox where user_id = o and kind = 'pharmacy_suspended'));
    details := array_append(details, 'push'::text);

    perform set_config('role', 'authenticated', true); perform set_config('request.jwt.claims', as_v, true);
    j := public.pharmacies_group_summary(d - 1, d + 1);
    names := array_append(names, 'locked pharmacy: the viewer sees its state and no figure'::text);
    oks := array_append(oks, jsonb_array_length(j) = 1 and j -> 0 -> 'revenue' = 'null'::jsonb and j -> 0 ->> 'state' = 'suspended');
    details := array_append(details, j::text);
    perform set_config('request.jwt.claims', as_adm, true);
    perform public.admin_unsuspend(a, 'test');

    -- ------------------------------------------------------------------ J. the supervisor
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.admin_link_viewer(a, v3, 'x'); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.admin_unlink_viewer(a, v, 'x'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.admin_set_account_kind(c, 'viewer', 'x'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.admin_accounts(); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.admin_pharmacy_viewers(a); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'only a supervisor can link, unlink, change a kind, list accounts'::text);
    oks := array_append(oks, got = 'not_admin / not_admin / not_admin / not_admin / not_admin'); details := array_append(details, got);

    perform set_config('request.jwt.claims', as_adm, true);
    perform public.admin_link_viewer(a, v3, 'follow-up');
    begin perform public.admin_link_viewer(a, v3, 'again'); got := 'ok'; exception when others then got := sqlerrm; end;
    j := public.admin_pharmacy_viewers(a);
    names := array_append(names, 'supervisor links a viewer directly (active at once); twice = already_linked'::text);
    perform set_config('request.jwt.claims', as_v3, true);
    select count(*) into n from public.inventory where pharmacy_id = a;
    oks := array_append(oks, got = 'already_linked' and n = 1 and jsonb_array_length(j) = 2); details := array_append(details, got || ' / ' || n || ' / ' || j::text);

    perform set_config('request.jwt.claims', as_adm, true);
    j := public.admin_account(v3);
    names := array_append(names, 'admin_account: kind, links (requested by admin) and the journal of the links'::text);
    oks := array_append(oks, j ->> 'account_kind' = 'viewer' and jsonb_array_length(j -> 'viewer_links') = 1
                             and j -> 'viewer_links' -> 0 ->> 'requested_by' = 'admin'
                             and exists (select 1 from jsonb_array_elements(j -> 'link_log') e where e ->> 'action' = 'admin_link' and e ->> 'actor_kind' = 'admin'));
    details := array_append(details, j::text);

    begin perform public.admin_set_account_kind(v3, 'pharmacist', 'x'); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.admin_set_account_kind(o, 'viewer', 'x'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.admin_set_account_kind(c, 'viewer', null); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.admin_set_account_kind(c, 'boss', 'x'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.admin_set_account_kind(c, 'pharmacist', 'x'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'kind change refused: viewer with links, pharmacist with pharmacies, no reason, bad kind, same kind'::text);
    oks := array_append(oks, got = 'account_has_links / account_has_pharmacies / reason_required / invalid_kind / same_kind'); details := array_append(details, got);

    perform public.admin_set_account_kind(c, 'viewer', 'wrong choice at sign-up');
    names := array_append(names, 'supervisor changes a free account to viewer (and back); each change is in his journal'::text);
    perform set_config('role', 'postgres', true);
    n := (select count(*) from private.admin_log g where g.action = 'set_account_kind' and g.details ->> 'user_id' = c::text);
    n2 := (case when private.account_kind(c) = 'viewer' then 1 else 0 end);
    perform set_config('role', 'authenticated', true);
    perform public.admin_set_account_kind(c, 'pharmacist', 'back');
    perform set_config('role', 'postgres', true);
    oks := array_append(oks, n2 = 1 and private.account_kind(c) = 'pharmacist' and n = 1
                             and (select count(*) from private.admin_log g where g.action = 'set_account_kind' and g.details ->> 'user_id' = c::text) = 2);
    perform set_config('role', 'authenticated', true);
    details := array_append(details, n::text);

    j := public.admin_accounts('t044', 'viewer', 50, 0);
    j2 := public.admin_accounts('t044', 'all', 50, 0);
    names := array_append(names, 'admin_accounts: the viewer filter lists only viewer accounts (3 of 8 test accounts), each with its kind'::text);
    oks := array_append(oks, (j ->> 'total')::int = 3 and (j2 ->> 'total')::int = 8
                             and not exists (select 1 from jsonb_array_elements(j -> 'rows') e where e ->> 'account_kind' <> 'viewer')
                             and (select count(*) from jsonb_array_elements(j2 -> 'rows') e where e ->> 'account_kind' = 'pharmacist') = 5);
    details := array_append(details, (j ->> 'total') || ' / ' || (j2 ->> 'total'));

    j := public.admin_dashboard();
    names := array_append(names, 'dashboard counts the viewer accounts'::text);
    oks := array_append(oks, (j ->> 'viewers')::int >= 3); details := array_append(details, (j ->> 'viewers'));

    perform public.admin_unlink_viewer(a, v3, 'done');
    begin perform public.admin_unlink_viewer(a, v3, 'again'); got := 'ok'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_v3, true);
    select count(*) into n from public.inventory where pharmacy_id = a;
    names := array_append(names, 'supervisor unlinks directly; a missing link = link_not_found; access closes at once'::text);
    oks := array_append(oks, got = 'link_not_found' and n = 0); details := array_append(details, got || ' / ' || n);

    -- ------------------------------------------------------------------ K. closed to clients
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'the link tables are closed to clients; the new functions are closed to anon'::text);
    oks := array_append(oks, not has_table_privilege('authenticated', 'private.viewer_links', 'select')
                             and not has_table_privilege('authenticated', 'private.viewer_link_log', 'select')
                             and not has_table_privilege('anon', 'private.viewer_links', 'select')
                             and not has_function_privilege('anon', 'public.request_viewer_link(text)', 'execute')
                             and not has_function_privilege('anon', 'public.admin_set_account_kind(uuid,text,text)', 'execute')
                             and has_function_privilege('authenticated', 'public.my_viewer_links()', 'execute'));
    details := array_append(details, 'privileges'::text);

    names := array_append(names, 'nothing is left of the role « viewer » in the team'::text);
    oks := array_append(oks, not exists (select 1 from public.pharmacy_members where role = 'viewer')
                             and not exists (select 1 from private.phone_invites where role = 'viewer'));
    details := array_append(details, 'pharmacy_members, phone_invites'::text);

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

select * from pg_temp.test_044();
