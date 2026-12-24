-- Dawaï — test of the co-owner (مالك مشارك) added to 044_viewer_account. Paste into the SQL Editor (after 044) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: every row « نجح ».
-- Arrays are filled with array_append and explicit types (see CLAUDE.md).
create or replace function pg_temp.test_044_co_owner()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  o uuid := gen_random_uuid();    -- original owner of A
  k uuid := gen_random_uuid();    -- co-owner
  k2 uuid := gen_random_uuid();   -- second co-owner
  k3 uuid := gen_random_uuid();   -- co-owner who leaves by himself
  w uuid := gen_random_uuid();    -- worker
  w2 uuid := gen_random_uuid();   -- second worker (removed by a co-owner)
  p uuid := gen_random_uuid();    -- asks to join (approved by a co-owner)
  x uuid := gen_random_uuid();    -- outsider pharmacist
  v uuid := gen_random_uuid();    -- viewer account
  as_o text; as_k text; as_k2 text; as_k3 text; as_w text; as_x text; as_v text; as_p text;
  a uuid; med uuid;
  code_a text;
  tid uuid;
  j jsonb;
  n int; n2 int; n3 int;
  got text;
  d date;
begin
  d := private.today_nkc();
  begin
    update private.subscription_settings set trial_days = 90;
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (o, 't045.owner@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Owner CO"}'),
      (k, 't045.co1@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Co One"}'),
      (k2, 't045.co2@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Co Two"}'),
      (k3, 't045.co3@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Co Three"}'),
      (w, 't045.worker@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker CO"}'),
      (w2, 't045.worker2@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Worker2 CO"}'),
      (p, 't045.pending@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Pending CO"}'),
      (x, 't045.other@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Other CO"}'),
      (v, 't045.viewer@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Viewer CO","account_kind":"viewer"}');
    insert into public.pharmacies (name, quartier, owner_id, phone) values ('Test CO A', 'ksar', o, '+22222045001') returning id into a;
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values
      (a, o, 'owner', 'active'), (a, w, 'worker', 'active'), (a, w2, 'worker', 'active');
    update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days' where pharmacy_id = a;
    insert into public.medicines (name, form) values ('TestCO Med', 'tab') returning id into med;
    insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price) values (a, med, 0, 10);
    insert into public.reservations (code, pharmacy_id, medicine_id, user_id, quantity, status, customer_name, customer_phone)
      values ('DW-TCO', a, med, x, 1, 'pending', 'Citizen CO', '+22222456789');
    select join_code into code_a from public.pharmacies where id = a;
    as_o := json_build_object('sub', o, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_k := json_build_object('sub', k, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_k2 := json_build_object('sub', k2, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_k3 := json_build_object('sub', k3, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_w := json_build_object('sub', w, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_x := json_build_object('sub', x, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_v := json_build_object('sub', v, 'role', 'authenticated', 'is_anonymous', false)::text;
    as_p := json_build_object('sub', p, 'role', 'authenticated', 'is_anonymous', false)::text;
    insert into private.push_tokens (token, user_id, platform, lang) values
      (repeat('o', 40), o, 'android', 'ar'), (repeat('k', 40), k, 'android', 'ar');
    delete from public.push_outbox;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    perform public.add_stock_batch(a, med, 10, current_date + 400, null, null, 6);


    -- ------------------------------------------------------------------ A. who may give the role
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.add_worker_by_email(a, 't045.co1@dawai.test', 'co_owner'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'owner: adds a co-owner by e-mail'::text);
    oks := array_append(oks, got = 'ok' and (select role || status from public.pharmacy_members where pharmacy_id = a and user_id = k) = 'co_owneractive'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_k, true);
    begin perform public.add_worker_by_email(a, 't045.co2@dawai.test', 'co_owner'); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.invite_by_phone(a, '33000045', 'co_owner'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'co-owner: cannot add or invite another co-owner (primary_owner_only)'::text);
    oks := array_append(oks, got = 'primary_owner_only / primary_owner_only'); details := array_append(details, got);
    begin perform public.invite_by_phone(a, '33000046', 'worker'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'co-owner: invites a worker by phone (like the owner)'::text);
    oks := array_append(oks, got = 'ok'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.invite_by_phone(a, '33000045', 'co_owner'); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.add_worker_by_email(a, 't045.co2@dawai.test', 'co_owner'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.add_worker_by_email(a, 't045.co3@dawai.test', 'co_owner'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'owner: invites a co-owner by phone and by e-mail'::text);
    oks := array_append(oks, got = 'ok / ok / ok'); details := array_append(details, got);
    begin perform public.add_worker_by_email(a, 't045.viewer@dawai.test', 'co_owner'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a viewer account can never be a co-owner (viewer_account)'::text);
    oks := array_append(oks, got = 'viewer_account'); details := array_append(details, got);

    -- ------------------------------------------------------------------ B. the co-owner has every power of the owner
    perform set_config('request.jwt.claims', as_k, true);
    begin perform public.add_stock_batch(a, med, 5, current_date + 300, null, 12, 7); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.sell_medicine(a, null, 2, med); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.set_sale_price(a, med, 11); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'co-owner: receives a batch with purchase price, sells, sets the sale price'::text);
    oks := array_append(oks, got = 'ok / ok / ok'); details := array_append(details, got);
    select count(*), count(t.unit_cost), count(t.profit) into n, n2, n3 from public.pharmacy_transactions(a, d - 1, d + 1) t;
    names := array_append(names, 'co-owner: sees purchase price and profit in the transactions log'::text);
    oks := array_append(oks, n >= 1 and n2 = n and n3 = n); details := array_append(details, n::text || '/' || n2::text || '/' || n3::text);
    perform set_config('request.jwt.claims', as_w, true);
    select count(*), count(t.unit_cost), count(t.profit) into n, n2, n3 from public.pharmacy_transactions(a, d - 1, d + 1) t;
    names := array_append(names, 'worker: still sees no purchase price or profit (and only his own sales)'::text);
    oks := array_append(oks, n2 = 0 and n3 = 0 and n = 0); details := array_append(details, n::text || '/' || n2::text || '/' || n3::text);
    perform set_config('request.jwt.claims', as_k, true);
    begin perform public.update_pharmacy(a, 'Test CO A2', 'ksar', null, '+22222045001', null, 18.08, -15.97, null); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.set_pharmacy_settings(a, 150, false); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'co-owner: edits the pharmacy and its settings (hours / radius)'::text);
    oks := array_append(oks, got = 'ok / ok' and (select name from public.pharmacies where id = a) = 'Test CO A2'); details := array_append(details, got);
    select count(*) into n from public.reservations where pharmacy_id = a;
    names := array_append(names, 'co-owner: reads the reservations'::text);
    oks := array_append(oks, n = 1); details := array_append(details, n::text);
    select quantity into n from public.inventory where pharmacy_id = a and medicine_id = med;
    names := array_append(names, 'co-owner: reads the stock (quantity 13)'::text);
    oks := array_append(oks, n = 13); details := array_append(details, n::text);
    j := public.my_subscription(a);
    begin perform public.payment_options(a); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'co-owner: sees the subscription amount and the payment options'::text);
    oks := array_append(oks, (j -> 'price_mru') <> 'null'::jsonb and got = 'ok'); details := array_append(details, got);
    begin perform public.create_payment_request(a, 'bankily', 'K1234', 12); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'co-owner: sends a payment receipt request (no not_owner)'::text);
    oks := array_append(oks, got is distinct from 'not_owner'); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    begin perform private.assert_export_owner_data(a); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'co-owner: export and backup allowed (server check)'::text);
    oks := array_append(oks, got = 'ok' and private.can_see_profit(a) and private.is_pharmacy_manager(a)); details := array_append(details, got);
    perform set_config('role', 'authenticated', true);
    begin perform public.invite_viewer(a, 't045.viewer@dawai.test'); got := 'ok'; exception when others then got := sqlerrm; end;
    select count(*) into n from public.pharmacy_viewer_links(a);
    names := array_append(names, 'co-owner: invites a viewer and reads the viewer links'::text);
    oks := array_append(oks, got = 'ok' and n = 1); details := array_append(details, got || ' / ' || n::text);
    perform set_config('request.jwt.claims', as_v, true);
    perform set_config('role', 'postgres', true);
    delete from public.push_outbox;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_k, true);
    begin perform public.end_viewer_link(a); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'co-owner: unlinks a viewer (end_viewer_link accepted, not not_owner)'::text);
    oks := array_append(oks, got is distinct from 'not_owner'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_p, true);
    begin perform public.join_pharmacy(substring(code_a from 4)); got := 'ok'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_k, true);
    begin perform public.approve_member(a, p, null); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'co-owner: approves a request to join'::text);
    oks := array_append(oks, got = 'ok / ok' and (select status from public.pharmacy_members where pharmacy_id = a and user_id = p) = 'active'); details := array_append(details, got);
    begin perform public.remove_member(a, w2); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'co-owner: removes a worker'::text);
    oks := array_append(oks, got = 'ok' and not exists (select 1 from public.pharmacy_members where pharmacy_id = a and user_id = w2)); details := array_append(details, got);
    select count(*) into n from public.profiles where id = p;
    names := array_append(names, 'co-owner: reads the profile of a person who asks to join (can_see_profile)'::text);
    oks := array_append(oks, n = 1); details := array_append(details, n::text);
    names := array_append(names, 'co-owner: is a team member who can write (can_write)'::text);
    oks := array_append(oks, private.can_write(a)); details := array_append(details, 'can_write');

    -- ------------------------------------------------------------------ C. what stays reserved to the original owner
    perform set_config('request.jwt.claims', as_k, true);
    begin delete from public.pharmacies where id = a; got := 'ok'; exception when others then got := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'co-owner: cannot delete the pharmacy (RLS)'::text);
    oks := array_append(oks, exists (select 1 from public.pharmacies where id = a)); details := array_append(details, got);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_k, true);
    begin perform public.request_ownership_transfer(a, k); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.set_member_role(a, w, 'co_owner'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.remove_member(a, k2); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'co-owner: cannot transfer, promote or remove a co-owner (primary_owner_only)'::text);
    oks := array_append(oks, got = 'primary_owner_only / primary_owner_only / primary_owner_only'); details := array_append(details, got);
    begin perform public.remove_member(a, o); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'nobody removes the original owner (owner_cannot_be_removed)'::text);
    oks := array_append(oks, got = 'owner_cannot_be_removed'); details := array_append(details, got);
    begin perform public.set_member_role(a, o, 'worker'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'nobody demotes the original owner'::text);
    oks := array_append(oks, got = 'primary_owner_only'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.remove_member(a, o); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the original owner cannot remove himself either'::text);
    oks := array_append(oks, got = 'owner_cannot_be_removed'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_w, true);
    begin perform public.remove_member(a, k); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.set_member_role(a, w, 'co_owner'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin perform public.update_pharmacy(a, 'Hack', 'ksar', null, '+22222045001', null, 18.08, -15.97, null); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'worker: unchanged (not_owner / primary_owner_only / not_owner)'::text);
    oks := array_append(oks, got = 'not_owner / primary_owner_only / not_owner'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.add_worker_by_email(a, 't045.viewer@dawai.test', 'worker'); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.ownership_state(a); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'outsider: refused everywhere'::text);
    oks := array_append(oks, got = 'not_owner / not_owner'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.ownership_state(a); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.request_ownership_transfer(a, k); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'viewer account: is not a manager and reserved operations are refused'::text);
    oks := array_append(oks, got = 'not_owner / primary_owner_only' and not private.is_pharmacy_manager(a)); details := array_append(details, got);

    -- ------------------------------------------------------------------ D. the original owner: promote, demote, remove, the co-owner leaves
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.set_member_role(a, w, 'co_owner'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'owner: promotes a worker to co-owner'::text);
    oks := array_append(oks, got = 'ok' and (select role from public.pharmacy_members where pharmacy_id = a and user_id = w) = 'co_owner'); details := array_append(details, got);
    begin perform public.set_member_role(a, w, 'worker'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'owner: demotes a co-owner to worker'::text);
    oks := array_append(oks, got = 'ok' and (select role from public.pharmacy_members where pharmacy_id = a and user_id = w) = 'worker'); details := array_append(details, got);
    begin perform public.set_member_role(a, w, 'owner'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'set_member_role: only worker / co_owner (invalid_role)'::text);
    oks := array_append(oks, got = 'invalid_role'); details := array_append(details, got);
    begin perform public.remove_member(a, k2); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'owner: removes a co-owner at any time'::text);
    oks := array_append(oks, got = 'ok' and not exists (select 1 from public.pharmacy_members where pharmacy_id = a and user_id = k2)); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_k3, true);
    begin perform public.leave_pharmacy(a); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'a co-owner leaves by himself'::text);
    oks := array_append(oks, got = 'ok' and not exists (select 1 from public.pharmacy_members where pharmacy_id = a and user_id = k3)); details := array_append(details, got);
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'journal: added, promote, demote, removed (co-owner) are recorded'::text);
    oks := array_append(oks, (select count(*) from private.ownership_log where pharmacy_id = a and action = 'co_owner_added') >= 3 and exists (select 1 from private.ownership_log where pharmacy_id = a and action = 'promote') and exists (select 1 from private.ownership_log where pharmacy_id = a and action = 'demote') and (select count(*) from private.ownership_log where pharmacy_id = a and action = 'co_owner_removed') >= 1); details := array_append(details, (select string_agg(action, ',' order by id) from private.ownership_log where pharmacy_id = a));
    perform set_config('role', 'authenticated', true);

    -- ------------------------------------------------------------------ E. transfer of the ownership (both sides confirm)
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.request_ownership_transfer(a, w); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'transfer: only to a co-owner (not_co_owner)'::text);
    oks := array_append(oks, got = 'not_co_owner'); details := array_append(details, got);
    tid := public.request_ownership_transfer(a, k);
    perform set_config('request.jwt.claims', as_k, true);
    select count(*) into n from public.my_ownership_offers();
    names := array_append(names, 'co-owner: sees the transfer waiting for his answer'::text);
    oks := array_append(oks, n = 1); details := array_append(details, n::text);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.answer_ownership_transfer(tid, true); got := 'ok'; exception when others then got := sqlerrm; end;
    perform set_config('request.jwt.claims', as_x, true);
    begin perform public.answer_ownership_transfer(tid, true); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'neither the proposer nor a stranger can accept (transfer_not_found)'::text);
    oks := array_append(oks, got = 'transfer_not_found / transfer_not_found'); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_k, true);
    begin perform public.answer_ownership_transfer(tid, false); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'co-owner declines: the owner does not change'::text);
    oks := array_append(oks, got = 'ok' and (select owner_id from public.pharmacies where id = a) = o); details := array_append(details, got);
    perform set_config('request.jwt.claims', as_o, true);
    tid := public.request_ownership_transfer(a, k);
    begin perform public.cancel_ownership_transfer(a); got := 'ok'; exception when others then got := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'owner cancels a pending transfer'::text);
    oks := array_append(oks, got = 'ok' and (select status from private.ownership_transfers where id = tid) = 'cancelled'); details := array_append(details, got);
    perform set_config('role', 'authenticated', true);
    tid := public.request_ownership_transfer(a, k);
    perform set_config('request.jwt.claims', as_k, true);
    begin perform public.answer_ownership_transfer(tid, true); got := 'ok'; exception when others then got := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'accept: the co-owner becomes the original owner, the former owner becomes co-owner'::text);
    oks := array_append(oks, got = 'ok' and (select owner_id from public.pharmacies where id = a) = k and (select role from public.pharmacy_members where pharmacy_id = a and user_id = k) = 'owner' and (select role from public.pharmacy_members where pharmacy_id = a and user_id = o) = 'co_owner'); details := array_append(details, got);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_o, true);
    begin perform public.request_ownership_transfer(a, o); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.remove_member(a, k); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    begin delete from public.pharmacies where id = a; got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'the former owner is now a co-owner: reserved operations refused, pharmacy still there'::text);
    oks := array_append(oks, got = 'primary_owner_only / owner_cannot_be_removed / ok' and exists (select 1 from public.pharmacies where id = a)); details := array_append(details, got);
    names := array_append(names, 'the transfer is in the journal'::text);
    oks := array_append(oks, exists (select 1 from private.ownership_log where pharmacy_id = a and action = 'transfer_accept' and actor_id = k)); details := array_append(details, 'log');
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_k, true);
    j := public.ownership_state(a);
    names := array_append(names, 'the new owner reads the state and journal'::text);
    oks := array_append(oks, (j ->> 'i_am_primary')::boolean and jsonb_array_length(j -> 'log') >= 5); details := array_append(details, j::text);
    begin perform public.set_member_role(a, w, 'co_owner'); got := 'ok'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'the new owner has the reserved operations'::text);
    oks := array_append(oks, got = 'ok'); details := array_append(details, got);

    -- ------------------------------------------------------------------ F. notifications and closed doors
    perform set_config('request.jwt.claims', as_v, true);
    perform set_config('role', 'postgres', true);
    delete from public.push_outbox;
    delete from private.viewer_links where pharmacy_id = a;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_v, true);
    begin perform public.request_viewer_link(code_a); got := 'ok'; exception when others then got := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    names := array_append(names, 'a viewer request reaches the owner AND the co-owner'::text);
    oks := array_append(oks, got = 'ok' and exists (select 1 from public.push_outbox where user_id = k and kind = 'viewer_request') and exists (select 1 from public.push_outbox where user_id = o and kind = 'viewer_request')); details := array_append(details, (select count(*) from public.push_outbox)::text);
    names := array_append(names, 'the new functions are closed to anon and the journal tables to clients'::text);
    oks := array_append(oks, not has_function_privilege('anon', 'public.set_member_role(uuid,uuid,text)', 'execute') and not has_function_privilege('anon', 'public.request_ownership_transfer(uuid,uuid)', 'execute') and not has_function_privilege('anon', 'public.ownership_state(uuid)', 'execute') and has_function_privilege('authenticated', 'public.answer_ownership_transfer(uuid,boolean)', 'execute') and not has_table_privilege('authenticated', 'private.ownership_log', 'select') and not has_table_privilege('authenticated', 'private.ownership_transfers', 'select')); details := array_append(details, 'privileges');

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

select * from pg_temp.test_044_co_owner();
