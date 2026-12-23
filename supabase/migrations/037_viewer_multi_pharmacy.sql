-- =============================================================================
-- Dawaï — 037_viewer_multi_pharmacy
-- 1. A third role, « viewer » (مراقب): sees everything in his pharmacy, changes nothing.
-- 2. One account can belong to several pharmacies (viewer in A and B, worker in C, owner of D…).
-- Run once, as a whole, after 036. Then supabase/tests/037_viewer_multi_pharmacy_test.sql.
--
-- The write guard is ONE function: private.assert_can_write(pharmacy). Functions that a worker may
-- call to change data go through it; functions reserved to the owner use private.is_owner, which a
-- viewer never satisfies (he is not pharmacies.owner_id). The test lists every changing function of
-- schema public and checks that a viewer is refused by each.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Role and several pharmacies per account
-- -----------------------------------------------------------------------------
alter table public.pharmacy_members drop constraint pharmacy_members_role_check;
alter table public.pharmacy_members
  add constraint pharmacy_members_role_check check (role in ('owner', 'worker', 'viewer'));

-- Was: one pharmacy per person. Now the primary key (pharmacy_id, user_id) is the only rule.
drop index public.pharmacy_members_one_pharmacy_idx;

-- The role the owner chose when he sent the invitation (applied when he approves the request).
alter table private.phone_invites
  add column role text not null default 'worker' check (role in ('worker', 'viewer'));

-- -----------------------------------------------------------------------------
-- 2. Helpers (private schema: not callable as RPC)
-- -----------------------------------------------------------------------------
create function private.is_viewer(p_pharmacy_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.pharmacy_members m
    where m.pharmacy_id = p_pharmacy_id and m.user_id = (select auth.uid())
      and m.status = 'active' and m.role = 'viewer');
$$;

-- Active owner or worker of THIS pharmacy (a viewer is not).
create function private.can_write(p_pharmacy_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.pharmacy_members m
    where m.pharmacy_id = p_pharmacy_id and m.user_id = (select auth.uid())
      and m.status = 'active' and m.role in ('owner', 'worker'));
$$;

-- THE write guard. Not a member: not_member. A viewer: viewer_read_only.
create function private.assert_can_write(p_pharmacy_id uuid)
returns void
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  if private.is_viewer(p_pharmacy_id) then
    raise exception 'viewer_read_only';
  end if;
end;
$$;

-- What only the owner used to read (statistics, profit, team): a viewer reads it too.
create function private.can_see_owner_data(p_pharmacy_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$ select private.is_owner(p_pharmacy_id) or private.is_viewer(p_pharmacy_id) $$;

create or replace function private.can_see_profit(p_pharmacy_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$ select private.can_see_owner_data(p_pharmacy_id) $$;

-- Pharmacy where this account may work (attendance, face): first one as owner, then as worker.
-- Never a pharmacy where the account is only a viewer.
create or replace function private.my_active_pharmacy()
returns uuid
language sql stable security definer set search_path = ''
as $$
  select pharmacy_id from public.pharmacy_members
  where user_id = (select auth.uid()) and status = 'active' and role in ('owner', 'worker')
  order by (role = 'owner') desc, created_at, pharmacy_id
  limit 1;
$$;

revoke all on function private.is_viewer(uuid), private.can_write(uuid), private.assert_can_write(uuid),
  private.can_see_owner_data(uuid) from public, anon, authenticated;
grant execute on function private.is_viewer(uuid), private.can_write(uuid), private.assert_can_write(uuid),
  private.can_see_owner_data(uuid) to authenticated;

-- -----------------------------------------------------------------------------
-- 3. Patch existing functions (text of the live definition, so nothing else changes)
-- -----------------------------------------------------------------------------
do $patch$
declare
  r record;
  v_def text;
  v_new text;
begin
  -- Changes a worker may make: the membership test becomes the write guard.
  for r in
    select p.oid, n.nspname, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where (n.nspname, p.proname) in (('private', 'sell_medicine'), ('public', 'add_stock_batch'), ('private', 'member_reservation'))
  loop
    v_def := pg_get_functiondef(r.oid);
    v_new := regexp_replace(v_def,
      'if not private\.is_member\(([^)]*)\) then\s*raise exception ''not_member'';\s*end if;',
      'perform private.assert_can_write(\1);');
    if v_new = v_def then
      raise exception 'patch 037: % not changed', r.proname;
    end if;
    execute v_new;
  end loop;

  -- Owner-only reads that a viewer also sees.
  for r in
    select p.oid, n.nspname, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where (n.nspname, p.proname) in (('private', 'pharmacy_stats'), ('private', 'pharmacy_sales'),
                                     ('private', 'team_phones'), ('public', 'former_members'))
  loop
    v_def := pg_get_functiondef(r.oid);
    v_new := replace(v_def, 'private.is_owner(', 'private.can_see_owner_data(');
    if v_new = v_def then
      raise exception 'patch 037: % not changed', r.proname;
    end if;
    execute v_new;
  end loop;
end
$patch$;

-- Attendance: the owner and now the viewer read everyone's; a worker his own.
drop policy "attendance: read own or as owner" on public.attendance;
create policy "attendance: read own or as owner" on public.attendance for select to authenticated
  using (user_id = (select auth.uid()) or private.can_see_owner_data(pharmacy_id));

-- -----------------------------------------------------------------------------
-- 4. Joining, creating, inviting: several pharmacies per account
-- -----------------------------------------------------------------------------
create or replace function private.join_pharmacy(p_code text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_digits text := regexp_replace(coalesce(p_code, ''), '[^0-9]', '', 'g');
  v_pharmacy public.pharmacies;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  if length(v_digits) <> 4 then
    raise exception 'invalid_code';
  end if;
  select * into v_pharmacy from public.pharmacies where join_code = 'PH-' || v_digits;
  if not found then
    raise exception 'invalid_code';
  end if;
  -- The same pharmacy twice is refused; another pharmacy is fine (the account keeps the others).
  if exists (select 1 from public.pharmacy_members where user_id = v_uid and pharmacy_id = v_pharmacy.id) then
    raise exception 'already_member';
  end if;

  insert into public.pharmacy_members (pharmacy_id, user_id, role, status)
  values (v_pharmacy.id, v_uid, 'worker', 'pending');

  return jsonb_build_object('pharmacy_id', v_pharmacy.id, 'name', v_pharmacy.name, 'status', 'pending');
exception
  when unique_violation then
    raise exception 'already_member';
end;
$$;

do $patch$
declare
  v_def text;
  v_new text;
begin
  -- create_pharmacy: an account that already belongs to pharmacies may create another one.
  v_def := pg_get_functiondef('private.create_pharmacy(text,text,text,text,text,double precision,double precision,text)'::regprocedure);
  v_new := regexp_replace(v_def,
    'if exists \(select 1 from public\.pharmacy_members where user_id = v_uid\) then\s*raise exception ''already_member'';\s*end if;',
    '');
  if v_new = v_def then
    raise exception 'patch 037: create_pharmacy not changed';
  end if;
  execute v_new;
end
$patch$;

-- The owner chooses the role of the person he invites (worker or viewer).
create or replace function private.add_worker_by_email(p_pharmacy_id uuid, p_email text, p_role text default 'worker')
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_user public.profiles;
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_role is null or p_role not in ('worker', 'viewer') then
    raise exception 'invalid_role';
  end if;
  -- Exact match only (case-insensitive, as emails are): no partial search, no listing.
  select * into v_user from public.profiles where lower(email) = lower(trim(coalesce(p_email, '')));
  if not found then
    raise exception 'user_not_found';
  end if;
  if exists (select 1 from public.pharmacy_members where user_id = v_user.id and pharmacy_id = p_pharmacy_id) then
    raise exception 'already_member';
  end if;

  insert into public.pharmacy_members (pharmacy_id, user_id, role, status)
  values (p_pharmacy_id, v_user.id, p_role, 'active');

  return jsonb_build_object('user_id', v_user.id, 'full_name', v_user.full_name, 'role', p_role);
exception
  when unique_violation then
    raise exception 'already_member';
end;
$$;

drop function public.add_worker_by_email(uuid, text);
drop function private.add_worker_by_email(uuid, text);

create function public.add_worker_by_email(p_pharmacy_id uuid, p_email text, p_role text default 'worker')
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.add_worker_by_email(p_pharmacy_id => p_pharmacy_id, p_email => p_email, p_role => p_role);
end;
$$;

create or replace function private.invite_by_phone(p_pharmacy_id uuid, p_phone text, p_role text default 'worker')
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_phone text := private.mr_phone(p_phone);
  v_pharmacy public.pharmacies;
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_role is null or p_role not in ('worker', 'viewer') then
    raise exception 'invalid_role';
  end if;
  if v_phone is null then
    raise exception 'invalid_phone';
  end if;
  perform pg_advisory_xact_lock(hashtext('invite_by_phone:' || p_pharmacy_id::text));
  if (select count(*) from private.phone_invites
      where pharmacy_id = p_pharmacy_id and invited_at > now() - interval '24 hours') >= private.phone_invites_per_day() then
    raise exception 'daily_limit_reached';
  end if;
  select * into v_pharmacy from public.pharmacies where id = p_pharmacy_id;

  insert into private.phone_invites (pharmacy_id, phone, invited_by, role)
  values (p_pharmacy_id, v_phone, (select auth.uid()), p_role)
  on conflict (pharmacy_id, phone) do update
    set invited_at = now(), invited_by = excluded.invited_by, role = excluded.role;

  return jsonb_build_object('phone', v_phone, 'name', v_pharmacy.name, 'join_code', v_pharmacy.join_code, 'role', p_role);
end;
$$;

drop function public.invite_by_phone(uuid, text);
drop function private.invite_by_phone(uuid, text);

create function public.invite_by_phone(p_pharmacy_id uuid, p_phone text, p_role text default 'worker')
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.invite_by_phone(p_pharmacy_id => p_pharmacy_id, p_phone => p_phone, p_role => p_role);
end;
$$;

-- Approving a request: the role is the one of the invitation (by phone) unless the owner overrides it.
create or replace function private.approve_member(p_pharmacy_id uuid, p_user_id uuid, p_role text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_role text;
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_role is not null and p_role not in ('worker', 'viewer') then
    raise exception 'invalid_role';
  end if;
  v_role := coalesce(p_role,
    (select i.role from private.phone_invites i join public.profiles pr on pr.phone = i.phone
     where i.pharmacy_id = p_pharmacy_id and pr.id = p_user_id),
    'worker');
  update public.pharmacy_members
  set status = 'active', role = v_role
  where pharmacy_id = p_pharmacy_id and user_id = p_user_id and role = 'worker' and status = 'pending';
  if not found then
    raise exception 'request_not_found';
  end if;
end;
$$;

drop function public.approve_member(uuid, uuid);
drop function private.approve_member(uuid, uuid);

create function public.approve_member(p_pharmacy_id uuid, p_user_id uuid, p_role text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.approve_member(p_pharmacy_id => p_pharmacy_id, p_user_id => p_user_id, p_role => p_role);
end;
$$;

-- Later, the owner can switch a member between worker and viewer.
create function private.set_member_role(p_pharmacy_id uuid, p_user_id uuid, p_role text)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_role is null or p_role not in ('worker', 'viewer') then
    raise exception 'invalid_role';
  end if;
  update public.pharmacy_members set role = p_role
  where pharmacy_id = p_pharmacy_id and user_id = p_user_id and role in ('worker', 'viewer') and status = 'active';
  if not found then
    raise exception 'member_not_found';
  end if;
  -- A viewer does not work: his clock-in, if one was left open, is closed.
  if p_role = 'viewer' then
    update public.attendance set check_out_at = now()
    where pharmacy_id = p_pharmacy_id and user_id = p_user_id and check_out_at is null;
  end if;
end;
$$;

create function public.set_member_role(p_pharmacy_id uuid, p_user_id uuid, p_role text)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.set_member_role(p_pharmacy_id, p_user_id, p_role);
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. Attendance for the chosen pharmacy (the one active on the device)
-- -----------------------------------------------------------------------------
do $patch$
declare
  v_def text;
  v_new text;
  v_name text;
begin
  foreach v_name in array array['check_in', 'check_out'] loop
    v_def := pg_get_functiondef(format('private.%s(jsonb,double precision,double precision)', v_name)::regprocedure);
    v_new := replace(v_def, 'v_pharmacy_id := private.my_active_pharmacy();',
      'v_pharmacy_id := coalesce(p_pharmacy_id, private.my_active_pharmacy());');
    v_new := replace(v_new, 'if v_pharmacy_id is null then',
      'if v_pharmacy_id is null or not private.can_write(v_pharmacy_id) then');
    v_new := replace(v_new, 'p_lng double precision)', 'p_lng double precision, p_pharmacy_id uuid default null)');
    if v_new = v_def then
      raise exception 'patch 037: % not changed', v_name;
    end if;
    execute format('drop function private.%s(jsonb,double precision,double precision)', v_name);
    execute v_new;
  end loop;
end
$patch$;

drop function public.check_in(jsonb, double precision, double precision);
drop function public.check_out(jsonb, double precision, double precision);

create function public.check_in(p_embedding jsonb, p_lat double precision, p_lng double precision, p_pharmacy_id uuid default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.check_in(p_embedding => p_embedding, p_lat => p_lat, p_lng => p_lng, p_pharmacy_id => p_pharmacy_id);
end;
$$;

create function public.check_out(p_embedding jsonb, p_lat double precision, p_lng double precision, p_pharmacy_id uuid default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.check_out(p_embedding => p_embedding, p_lat => p_lat, p_lng => p_lng, p_pharmacy_id => p_pharmacy_id);
end;
$$;

-- -----------------------------------------------------------------------------
-- 6. The account's pharmacies, and the side-by-side summary of today
-- -----------------------------------------------------------------------------
create function private.my_pharmacies()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'pharmacy_id', p.id, 'name', p.name, 'quartier', p.quartier, 'role', m.role, 'status', m.status)
    order by (m.role = 'owner') desc, p.name, p.id), '[]'::jsonb)
  from public.pharmacy_members m
  join public.pharmacies p on p.id = m.pharmacy_id
  where m.user_id = (select auth.uid());
$$;

create function public.my_pharmacies()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.my_pharmacies();
end;
$$;

-- Today's figures of every pharmacy where the account is an active member. Money only where the
-- role may read profits (owner, viewer); a worker gets counts.
create function private.my_pharmacies_summary()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'pharmacy_id', p.id, 'name', p.name, 'role', m.role,
      'is_open', coalesce(s.is_open, false),
      'sales_today', coalesce(d.sales_count, 0),
      'units_today', coalesce(d.units, 0),
      'revenue_today', case when private.can_see_owner_data(p.id) then coalesce(d.revenue, 0) end,
      'present_now', (select count(*) from public.attendance a where a.pharmacy_id = p.id and a.check_out_at is null),
      'pending_reservations', (select count(*) from public.reservations r
                               where r.pharmacy_id = p.id and r.status = 'pending'
                                 and private.reservation_status(r.status, r.expires_at) = 'pending'))
    order by (m.role = 'owner') desc, p.name, p.id), '[]'::jsonb)
  from public.pharmacy_members m
  join public.pharmacies p on p.id = m.pharmacy_id
  left join public.pharmacy_status s on s.pharmacy_id = p.id
  left join lateral (
    select sum(x.sales_count)::integer as sales_count, sum(x.units)::integer as units, sum(x.revenue) as revenue
    from private.sales_daily x where x.pharmacy_id = p.id and x.day = private.today_nkc()) d on true
  where m.user_id = (select auth.uid()) and m.status = 'active';
$$;

create function public.my_pharmacies_summary()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.my_pharmacies_summary();
end;
$$;

revoke all on function private.check_in(jsonb, double precision, double precision, uuid),
  private.check_out(jsonb, double precision, double precision, uuid) from public, anon, authenticated;
revoke all on function private.my_pharmacies(), private.my_pharmacies_summary(), private.set_member_role(uuid, uuid, text),
  private.add_worker_by_email(uuid, text, text), private.invite_by_phone(uuid, text, text),
  private.approve_member(uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.my_pharmacies(), public.my_pharmacies_summary(), public.set_member_role(uuid, uuid, text),
  public.add_worker_by_email(uuid, text, text), public.invite_by_phone(uuid, text, text),
  public.approve_member(uuid, uuid, text),
  public.check_in(jsonb, double precision, double precision, uuid),
  public.check_out(jsonb, double precision, double precision, uuid) from public, anon;
grant execute on function public.my_pharmacies(), public.my_pharmacies_summary(), public.set_member_role(uuid, uuid, text),
  public.add_worker_by_email(uuid, text, text), public.invite_by_phone(uuid, text, text),
  public.approve_member(uuid, uuid, text),
  public.check_in(jsonb, double precision, double precision, uuid),
  public.check_out(jsonb, double precision, double precision, uuid) to authenticated;

-- -----------------------------------------------------------------------------
-- 7. Notifications: reservations go to workers and owner only (never a viewer); every notification
--    carries the name and id of its pharmacy so that opening it switches to that pharmacy.
-- -----------------------------------------------------------------------------
create or replace function private.push_on_reservation()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_medicine text := (select name from public.medicines where id = new.medicine_id);
  v_pharmacy text := (select name from public.pharmacies where id = new.pharmacy_id);
begin
  if tg_op = 'INSERT' then
    if new.status = 'pending' then
      perform private.queue_push(m.user_id, 'reservation_new',
        jsonb_build_object('reservation_id', new.id, 'code', new.code, 'medicine', v_medicine, 'quantity', new.quantity,
                           'pharmacy', v_pharmacy, 'pharmacy_id', new.pharmacy_id))
      from public.pharmacy_members m
      where m.pharmacy_id = new.pharmacy_id and m.status = 'active' and m.role in ('owner', 'worker')
        and m.user_id <> new.user_id;
    end if;
  elsif old.status = 'pending' and new.status in ('accepted', 'rejected') then
    perform private.queue_push(new.user_id, 'reservation_' || new.status,
      jsonb_build_object('reservation_id', new.id, 'code', new.code, 'medicine', v_medicine, 'pharmacy', v_pharmacy,
                         'expires_at', new.expires_at, 'reason', new.reject_reason));
  end if;
  return null;
end;
$$;

-- Expiry reminders also reach viewers; the pharmacy id travels with the name.
do $patch$
declare
  v_def text;
  v_new text;
begin
  v_def := pg_get_functiondef('private.queue_expiry_reminders()'::regprocedure);
  v_new := replace(v_def, 'jsonb_build_object(''pharmacy'', v_row.name,',
                          'jsonb_build_object(''pharmacy_id'', v_row.pharmacy_id, ''pharmacy'', v_row.name,');
  if v_new = v_def then
    raise exception 'patch 037: queue_expiry_reminders not changed';
  end if;
  execute v_new;
end
$patch$;

-- The subscription reminder also carries the pharmacy id (opening it switches to that pharmacy).
do $patch$
declare
  v_def text;
  v_new text;
begin
  v_def := pg_get_functiondef('private.queue_subscription_reminders()'::regprocedure);
  v_new := replace(v_def, 'jsonb_build_object(''pharmacy'', v_row.name,',
                          'jsonb_build_object(''pharmacy_id'', v_row.pharmacy_id, ''pharmacy'', v_row.name,');
  if v_new = v_def then
    raise exception 'patch 037: queue_subscription_reminders not changed';
  end if;
  execute v_new;
end
$patch$;
