-- =============================================================================
-- Dawaï — 044_viewer_account
-- The viewer (مراقب / group manager) is a SEPARATE KIND OF ACCOUNT, not a role inside a team.
--
--   1. profiles.account_kind ('pharmacist' | 'viewer'), chosen at sign-up, changed only by a supervisor.
--   2. Hard separation in the database (triggers, not only RPC checks):
--        - a viewer account can never own a pharmacy, join one as a worker or be a team member;
--        - a pharmacist account can never be linked as a viewer, not even to someone else's pharmacy;
--        - « viewer » disappears from pharmacy_members (team = owner, worker) and from invitations.
--   3. private.viewer_links: the link viewer <-> pharmacy, independent of the team. Both sides agree:
--        viewer asks (code or phone of the pharmacy)  -> the owner accepts / refuses;
--        owner invites (phone or e-mail of the viewer) -> the viewer accepts / refuses;
--        a supervisor links / unlinks directly. Owner and viewer can unlink at any time.
--      Every operation is written to private.viewer_link_log.
--   4. What 037–043 built is kept, but now rests on the link: private.is_viewer(), private.is_member()
--      (a linked viewer is a reader of the pharmacy, never a writer: assert_can_write is unchanged),
--      can_see_owner_data / can_see_profit, the write guard, pharmacy_transactions,
--      pharmacies_group_summary, my_pharmacies(_summary), the reservation policy (042).
--   5. Existing « viewer » memberships become links (see the report printed at the end).
--   6. Supervisor: admin_accounts (kind column + filter), admin_account, admin_link_viewer,
--      admin_unlink_viewer, admin_set_account_kind, viewers count in admin_dashboard.
--   7. CO-OWNER (مالك مشارك): the team has 3 roles — owner (one, the original), co_owner (any number), worker.
--      Only pharmacist accounts. private.is_pharmacy_manager() = owner or co-owner and replaces every « owner only »
--      check (private.is_owner is kept as an alias for the old function bodies and policies); private.is_primary_owner()
--      is the original owner only and guards the reserved operations: delete the pharmacy, transfer ownership
--      (both sides confirm, journal), invite / promote / demote / remove a co-owner.
--   8. Viewer notifications: new link request / invitation, medicine expiry, suspended pharmacy,
--      optional daily summary (private.queue_viewer_daily, scheduled by hand — see the end of this file).
--
-- Run once, as a whole, after 043. Then supabase/tests/044_viewer_account_test.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. The kind of account
-- -----------------------------------------------------------------------------
alter table public.profiles
  add column account_kind text not null default 'pharmacist' check (account_kind in ('pharmacist', 'viewer'));

-- Clients read the kind of their own account (RLS of 001 unchanged); they can never write it
-- (only full_name is updatable, and a trigger below locks the column for everyone else).
revoke select on public.profiles from authenticated;
grant select (id, full_name, email, created_at, account_kind) on public.profiles to authenticated;

-- Sign-up (030) + the kind chosen on the first screen. Anything but « viewer » is a pharmacist.
create or replace function private.handle_new_user()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.profiles (id, email, full_name, phone, account_kind)
  values (new.id, new.email, nullif(trim(new.raw_user_meta_data ->> 'full_name'), ''),
          private.mr_phone(new.raw_user_meta_data ->> 'phone'),
          case when new.raw_user_meta_data ->> 'account_kind' = 'viewer' then 'viewer' else 'pharmacist' end)
  on conflict (id) do nothing;
  return new;
end;
$$;

create function private.account_kind(p_user_id uuid)
returns text
language sql stable security definer set search_path = ''
as $$ select account_kind from public.profiles where id = p_user_id $$;

-- -----------------------------------------------------------------------------
-- 2. The link table, its journal, the viewer's settings
-- -----------------------------------------------------------------------------
create table private.viewer_links (
  id uuid primary key default gen_random_uuid(),
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  viewer_id uuid not null references public.profiles (id) on delete cascade,
  status text not null check (status in ('pending', 'active')),
  -- Who started it. A pending link waits for the OTHER side (viewer -> owner answers; owner -> viewer answers).
  requested_by text not null check (requested_by in ('viewer', 'owner', 'admin', 'migration')),
  created_at timestamptz not null default now(),
  decided_at timestamptz,
  unique (pharmacy_id, viewer_id),
  check (status = 'active' or requested_by in ('viewer', 'owner'))
);
create index viewer_links_viewer_idx on private.viewer_links (viewer_id, status);

-- Names are copied: the journal stays readable after an account or a pharmacy is deleted.
create table private.viewer_link_log (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  pharmacy_id uuid,
  pharmacy_name text,
  viewer_id uuid,
  viewer_name text,
  action text not null check (action in ('request', 'invite', 'accept', 'decline', 'cancel', 'unlink',
                                         'admin_link', 'admin_unlink', 'migrated')),
  actor_id uuid,
  actor_kind text not null check (actor_kind in ('viewer', 'owner', 'admin', 'system')),
  details jsonb not null default '{}'
);
create index viewer_link_log_at_idx on private.viewer_link_log (at desc);
create index viewer_link_log_actor_idx on private.viewer_link_log (actor_id, action, at desc);
create index viewer_link_log_pharmacy_idx on private.viewer_link_log (pharmacy_id, action, at desc);

create table private.viewer_prefs (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  daily_summary boolean not null default false,
  updated_at timestamptz not null default now()
);
create table private.viewer_daily_sent (
  user_id uuid not null references public.profiles (id) on delete cascade,
  day date not null,
  primary key (user_id, day)
);

-- Printed at the end of this file: what happened to each former « viewer » membership.
create table private.viewer_migration_report (
  id bigint generated always as identity primary key,
  user_id uuid,
  email text,
  pharmacy_id uuid,
  pharmacy_name text,
  outcome text not null
);

alter table private.viewer_links enable row level security;
alter table private.viewer_link_log enable row level security;
alter table private.viewer_prefs enable row level security;
alter table private.viewer_daily_sent enable row level security;
alter table private.viewer_migration_report enable row level security;
revoke all on private.viewer_links, private.viewer_link_log, private.viewer_prefs, private.viewer_daily_sent,
  private.viewer_migration_report from public, anon, authenticated;

create function private.link_log(p_pharmacy_id uuid, p_viewer_id uuid, p_action text, p_actor_id uuid, p_actor_kind text,
                                 p_details jsonb default '{}')
returns void
language sql security definer set search_path = ''
as $$
  insert into private.viewer_link_log (pharmacy_id, pharmacy_name, viewer_id, viewer_name, action, actor_id, actor_kind, details)
  values (p_pharmacy_id, (select name from public.pharmacies where id = p_pharmacy_id),
          p_viewer_id, (select coalesce(nullif(full_name, ''), email) from public.profiles where id = p_viewer_id),
          p_action, p_actor_id, p_actor_kind, coalesce(p_details, '{}'));
$$;

-- -----------------------------------------------------------------------------
-- 3. Former « viewer » memberships -> links (before the role disappears from the team)
-- -----------------------------------------------------------------------------
do $migrate$
declare
  r record;
  v_pharmacist boolean;
  v_outcome text;
begin
  for r in
    select m.pharmacy_id, m.user_id, m.status, pr.email, p.name
    from public.pharmacy_members m
    join public.profiles pr on pr.id = m.user_id
    join public.pharmacies p on p.id = m.pharmacy_id
    where m.role = 'viewer'
    order by m.created_at, m.pharmacy_id
  loop
    -- Already owner or worker (any status) of a pharmacy: the account stays a pharmacist account and only
    -- the supervision membership is removed.
    v_pharmacist := exists (select 1 from public.pharmacy_members x where x.user_id = r.user_id and x.role in ('owner', 'worker'))
                    or exists (select 1 from public.pharmacies o where o.owner_id = r.user_id);
    if v_pharmacist then
      v_outcome := 'kept_pharmacist_link_removed';
    elsif r.status = 'active' then
      update public.profiles set account_kind = 'viewer' where id = r.user_id;
      insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by, decided_at)
      values (r.pharmacy_id, r.user_id, 'active', 'migration', now())
      on conflict (pharmacy_id, viewer_id) do nothing;
      perform private.link_log(r.pharmacy_id, r.user_id, 'migrated', null, 'system', jsonb_build_object('from', 'pharmacy_members.viewer'));
      v_outcome := 'became_viewer_account';
    else
      v_outcome := 'pending_membership_removed';
    end if;
    delete from public.pharmacy_members where pharmacy_id = r.pharmacy_id and user_id = r.user_id and role = 'viewer';
    insert into private.viewer_migration_report (user_id, email, pharmacy_id, pharmacy_name, outcome)
    values (r.user_id, r.email, r.pharmacy_id, r.name, v_outcome);
  end loop;

  -- Phone invitations that asked for a viewer: dropped (a viewer is not invited into a team any more).
  insert into private.viewer_migration_report (outcome, email)
  select 'phone_invite_removed', i.phone from private.phone_invites i where i.role = 'viewer';
  delete from private.phone_invites where role = 'viewer';
end
$migrate$;

alter table public.pharmacy_members drop constraint pharmacy_members_role_check;
alter table public.pharmacy_members
  add constraint pharmacy_members_role_check check (role in ('owner', 'co_owner', 'worker'));
-- 037 named the check inline; find it by definition instead of by name.
do $c$
declare
  v_name text;
begin
  select c.conname into v_name from pg_constraint c
  where c.conrelid = 'private.phone_invites'::regclass and c.contype = 'c' and pg_get_constraintdef(c.oid) ilike '%viewer%';
  if v_name is not null then
    execute format('alter table private.phone_invites drop constraint %I', v_name);
  end if;
end
$c$;
alter table private.phone_invites add constraint phone_invites_role_check check (role in ('worker', 'co_owner'));

-- -----------------------------------------------------------------------------
-- 4. The separation, enforced by triggers (every path, RPC or not)
-- -----------------------------------------------------------------------------
create function private.guard_team_account()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if exists (select 1 from public.profiles where id = new.user_id and account_kind = 'viewer') then
    raise exception 'viewer_account';
  end if;
  return new;
end;
$$;
create trigger pharmacy_members_no_viewer_account
  before insert or update of user_id, role, status on public.pharmacy_members
  for each row execute function private.guard_team_account();

create function private.guard_owner_account()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.owner_id is not null and exists (select 1 from public.profiles where id = new.owner_id and account_kind = 'viewer') then
    raise exception 'viewer_account';
  end if;
  return new;
end;
$$;
create trigger pharmacies_no_viewer_owner
  before insert or update of owner_id on public.pharmacies
  for each row execute function private.guard_owner_account();

create function private.guard_viewer_link()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if not exists (select 1 from public.profiles where id = new.viewer_id and account_kind = 'viewer') then
    raise exception 'not_viewer_account';
  end if;
  return new;
end;
$$;
create trigger viewer_links_only_viewer_accounts
  before insert or update of viewer_id on private.viewer_links
  for each row execute function private.guard_viewer_link();

-- The kind never changes by itself: only admin_set_account_kind (which sets the flag) may.
create function private.guard_account_kind()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.account_kind is distinct from old.account_kind
     and coalesce(current_setting('dawai.kind_change', true), '') <> 'on' then
    raise exception 'account_kind_locked';
  end if;
  return new;
end;
$$;
create trigger profiles_kind_locked
  before update of account_kind on public.profiles
  for each row execute function private.guard_account_kind();

-- -----------------------------------------------------------------------------
-- 5. The helpers 037–043 rest on, now based on the link
-- -----------------------------------------------------------------------------
-- A viewer of THIS pharmacy: an active link (never a team row).
create or replace function private.is_viewer(p_pharmacy_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from private.viewer_links l
    where l.pharmacy_id = p_pharmacy_id and l.viewer_id = (select auth.uid()) and l.status = 'active');
$$;

-- Team only: active owner or worker.
create function private.is_team_member(p_pharmacy_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.pharmacy_members m
    where m.pharmacy_id = p_pharmacy_id and m.user_id = (select auth.uid()) and m.status = 'active');
$$;

-- May READ the pharmacy: the team and the linked viewers (the 037 test proves a viewer is refused by every
-- function that changes data: assert_can_write refuses him, is_owner never matches him).
create or replace function private.is_member(p_pharmacy_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$ select private.is_team_member(p_pharmacy_id) or private.is_viewer(p_pharmacy_id) $$;

-- Pharmacies of the signed-in account: the team rows and the active links (as role « viewer »).
create function private.my_access()
returns table (pharmacy_id uuid, user_id uuid, role text, status text, created_at timestamptz)
language sql stable security definer set search_path = ''
as $$
  select m.pharmacy_id, m.user_id, m.role, m.status, m.created_at
  from public.pharmacy_members m where m.user_id = (select auth.uid())
  union all
  select l.pharmacy_id, l.viewer_id, 'viewer'::text, 'active'::text, l.created_at
  from private.viewer_links l where l.viewer_id = (select auth.uid()) and l.status = 'active';
$$;

-- Everyone who follows a pharmacy (team + linked viewers): used by notifications.
create function private.pharmacy_people(p_pharmacy_id uuid)
returns table (user_id uuid, role text)
language sql stable security definer set search_path = ''
as $$
  select m.user_id, m.role from public.pharmacy_members m where m.pharmacy_id = p_pharmacy_id and m.status = 'active'
  union all
  select l.viewer_id, 'viewer'::text from private.viewer_links l where l.pharmacy_id = p_pharmacy_id and l.status = 'active';
$$;

-- A viewer sees the profiles (name, e-mail) of the team of his pharmacies, like a member.
create or replace function private.can_see_profile(p_user_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from public.pharmacy_members other
    join public.pharmacies p on p.id = other.pharmacy_id
    where other.user_id = p_user_id
      and (
        p.owner_id = (select auth.uid())
        or (
          other.status = 'active'
          and (
            exists (
              select 1 from public.pharmacy_members me
              where me.pharmacy_id = other.pharmacy_id and me.user_id = (select auth.uid()) and me.status = 'active')
            or exists (
              select 1 from private.viewer_links l
              where l.pharmacy_id = other.pharmacy_id and l.viewer_id = (select auth.uid()) and l.status = 'active')
          )
        )
      )
  );
$$;

revoke all on function private.account_kind(uuid), private.link_log(uuid, uuid, text, uuid, text, jsonb),
  private.is_team_member(uuid), private.my_access(), private.pharmacy_people(uuid),
  private.guard_team_account(), private.guard_owner_account(), private.guard_viewer_link(), private.guard_account_kind()
  from public, anon, authenticated;
-- Like is_member / is_viewer (037, 038): a helper that policies and tests may call.
grant execute on function private.is_team_member(uuid) to authenticated;

-- -----------------------------------------------------------------------------
-- 6. Patch existing functions (text of the live definition, so nothing else changes)
-- -----------------------------------------------------------------------------
do $patch$
declare
  r record;
  v_def text;
  v_new text;
begin
  -- « the account's pharmacies » = team rows + active links.
  for r in
    select p.oid, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'private' and p.proname in ('my_pharmacies', 'my_pharmacies_summary', 'pharmacies_group_summary')
  loop
    v_def := pg_get_functiondef(r.oid);
    v_new := replace(v_def, 'from public.pharmacy_members m', 'from private.my_access() m');
    if v_new = v_def then
      raise exception 'patch 044: % not changed', r.proname;
    end if;
    execute v_new;
  end loop;

  -- Expiry reminders reach the team and the linked viewers.
  v_def := pg_get_functiondef('private.queue_expiry_reminders()'::regprocedure);
  v_new := regexp_replace(v_def,
    'from public\.pharmacy_members m\s+where m\.pharmacy_id = v_row\.pharmacy_id and m\.status = ''active'';',
    'from private.pharmacy_people(v_row.pharmacy_id) m;');
  if v_new = v_def then
    raise exception 'patch 044: queue_expiry_reminders not changed';
  end if;
  execute v_new;

  -- A suspended pharmacy: its viewers are told (the owner already sees the reason in the app).
  v_def := pg_get_functiondef('private.admin_suspend(uuid,text)'::regprocedure);
  v_new := replace(v_def,
    'perform private.log_admin(''suspend'', p_pharmacy_id, v_pharmacy.name, jsonb_build_object(''reason'', v_reason));',
    'perform private.log_admin(''suspend'', p_pharmacy_id, v_pharmacy.name, jsonb_build_object(''reason'', v_reason));
  perform private.queue_push(l.viewer_id, ''pharmacy_suspended'',
    jsonb_build_object(''pharmacy'', v_pharmacy.name, ''pharmacy_id'', p_pharmacy_id))
  from private.viewer_links l where l.pharmacy_id = p_pharmacy_id and l.status = ''active'';');
  if v_new = v_def then
    raise exception 'patch 044: admin_suspend not changed';
  end if;
  execute v_new;

  -- Dashboard: number of viewer accounts.
  v_def := pg_get_functiondef('private.admin_dashboard()'::regprocedure);
  v_new := replace(v_def, '''new_this_month'',',
    '''viewers'', (select count(*) from public.profiles pr join auth.users u on u.id = pr.id
                  where pr.account_kind = ''viewer'' and not coalesce(u.is_anonymous, false)),
      ''new_this_month'',');
  if v_new = v_def then
    raise exception 'patch 044: admin_dashboard not changed';
  end if;
  execute v_new;
end
$patch$;

-- -----------------------------------------------------------------------------
-- 7. Team: owner and worker only
-- -----------------------------------------------------------------------------
-- join (037): a viewer account cannot ask to join a team.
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
  if private.account_kind(v_uid) = 'viewer' then
    raise exception 'viewer_account';
  end if;
  if length(v_digits) <> 4 then
    raise exception 'invalid_code';
  end if;
  select * into v_pharmacy from public.pharmacies where join_code = 'PH-' || v_digits;
  if not found then
    raise exception 'invalid_code';
  end if;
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

-- Same signatures as 037 (old clients keep working); the only role left to choose is « worker ».
-- Patched on the live text, so the subscription lock of 038 (assert_paid_owner) stays exactly as it is.
do $patch$
declare
  v_def text;
  v_new text;
begin
  -- add by e-mail
  v_def := pg_get_functiondef('private.add_worker_by_email(uuid,text,text)'::regprocedure);
  v_new := replace(v_def, 'p_role not in (''worker'', ''viewer'')', 'p_role <> ''worker''');
  if v_new = v_def then raise exception 'patch 044: add_worker_by_email (role) not changed'; end if;
  v_def := v_new;
  v_new := replace(v_def,
    'if exists (select 1 from public.pharmacy_members where user_id = v_user.id and pharmacy_id = p_pharmacy_id) then',
    'if v_user.account_kind = ''viewer'' then
    raise exception ''viewer_account'';
  end if;
  if exists (select 1 from public.pharmacy_members where user_id = v_user.id and pharmacy_id = p_pharmacy_id) then');
  if v_new = v_def then raise exception 'patch 044: add_worker_by_email (viewer account) not changed'; end if;
  execute v_new;

  -- invite by phone
  v_def := pg_get_functiondef('private.invite_by_phone(uuid,text,text)'::regprocedure);
  v_new := replace(v_def, 'p_role not in (''worker'', ''viewer'')', 'p_role <> ''worker''');
  if v_new = v_def then raise exception 'patch 044: invite_by_phone (role) not changed'; end if;
  v_def := v_new;
  v_new := replace(v_def, 'perform pg_advisory_xact_lock(hashtext(''invite_by_phone:''',
    'if exists (select 1 from public.profiles where phone = v_phone and account_kind = ''viewer'') then
    raise exception ''viewer_account'';
  end if;
  perform pg_advisory_xact_lock(hashtext(''invite_by_phone:''');
  if v_new = v_def then raise exception 'patch 044: invite_by_phone (viewer account) not changed'; end if;
  execute v_new;

  -- approve a request
  v_def := pg_get_functiondef('private.approve_member(uuid,uuid,text)'::regprocedure);
  v_new := replace(v_def, 'p_role not in (''worker'', ''viewer'')', 'p_role <> ''worker''');
  if v_new = v_def then raise exception 'patch 044: approve_member not changed'; end if;
  execute v_new;
end
$patch$;

-- Roles of the team do not change any more (owner and worker only).
drop function public.set_member_role(uuid, uuid, text);
drop function private.set_member_role(uuid, uuid, text);

-- -----------------------------------------------------------------------------
-- 7b. Co-owner (مالك مشارك): owner = original (one), co_owner = any number, worker
--     The manager (owner or co-owner) has every power of the owner. The original owner alone: deletes the pharmacy,
--     transfers it, invites / promotes / demotes / removes a co-owner. Nobody removes the original owner.
-- -----------------------------------------------------------------------------
-- The original owner only (the old private.is_owner).
create function private.is_primary_owner(p_pharmacy_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.pharmacies p
    where p.id = p_pharmacy_id and p.owner_id = (select auth.uid()));
$$;

-- Owner or active co-owner: THE check of every function and policy that used to say « owner only ».
create function private.is_pharmacy_manager(p_pharmacy_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select private.is_primary_owner(p_pharmacy_id)
      or exists (
        select 1 from public.pharmacy_members m
        where m.pharmacy_id = p_pharmacy_id and m.user_id = (select auth.uid())
          and m.role = 'co_owner' and m.status = 'active');
$$;

-- Kept under its old name so that the 100+ places written before this file (functions, policies, storage rules,
-- can_see_owner_data, can_see_profit, assert_paid_owner …) now mean « manager ». Reserved operations call
-- is_primary_owner explicitly.
create or replace function private.is_owner(p_pharmacy_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$ select private.is_pharmacy_manager(p_pharmacy_id) $$;

-- Everyone who manages the pharmacy (notifications: subscription ending, viewer requests).
create function private.pharmacy_managers(p_pharmacy_id uuid)
returns table (user_id uuid)
language sql stable security definer set search_path = ''
as $$
  select p.owner_id from public.pharmacies p where p.id = p_pharmacy_id and p.owner_id is not null
  union
  select m.user_id from public.pharmacy_members m
  where m.pharmacy_id = p_pharmacy_id and m.role = 'co_owner' and m.status = 'active';
$$;

revoke all on function private.is_primary_owner(uuid), private.is_pharmacy_manager(uuid), private.pharmacy_managers(uuid)
  from public, anon;
grant execute on function private.is_primary_owner(uuid), private.is_pharmacy_manager(uuid) to authenticated;

-- Deleting the pharmacy: the original owner only (a co-owner may update, not delete).
drop policy "pharmacies: owner delete" on public.pharmacies;
create policy "pharmacies: owner delete" on public.pharmacies for delete to authenticated
  using (private.is_primary_owner(id));

-- Journal of the reserved operations (closed to clients; read through ownership_state()).
create table private.ownership_log (
  id bigint generated always as identity primary key,
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  at timestamptz not null default now(),
  action text not null,                       -- co_owner_added | promote | demote | co_owner_removed | transfer_request | transfer_accept | transfer_decline | transfer_cancel
  actor_id uuid,
  target_id uuid,
  details jsonb not null default '{}'
);
create index ownership_log_pharmacy_idx on private.ownership_log (pharmacy_id, at desc);
alter table private.ownership_log enable row level security;
revoke all on private.ownership_log from public, anon, authenticated;

create function private.ownership_log_add(p_pharmacy_id uuid, p_action text, p_target uuid, p_details jsonb default '{}')
returns void
language sql security definer set search_path = ''
as $$
  insert into private.ownership_log (pharmacy_id, action, actor_id, target_id, details)
  values (p_pharmacy_id, p_action, (select auth.uid()), p_target, coalesce(p_details, '{}'));
$$;
revoke all on function private.ownership_log_add(uuid, text, uuid, jsonb) from public, anon, authenticated;

-- Transfer of the ownership: the original owner proposes to a co-owner, the co-owner accepts.
create table private.ownership_transfers (
  id uuid primary key default gen_random_uuid(),
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  from_user uuid not null,
  to_user uuid not null,
  status text not null default 'pending' check (status in ('pending', 'accepted', 'declined', 'cancelled')),
  created_at timestamptz not null default now(),
  decided_at timestamptz
);
create unique index ownership_transfers_one_pending on private.ownership_transfers (pharmacy_id) where status = 'pending';
alter table private.ownership_transfers enable row level security;
revoke all on private.ownership_transfers from public, anon, authenticated;

-- Patches on the live text (nothing else in these functions changes).
do $patch$
declare
  v_def text;
  v_new text;
  v_name text;
begin
  -- Co-owners write, sell, clock in … like the owner: roles of the team that can act.
  foreach v_name in array array['private.can_write(uuid)', 'private.my_active_pharmacy()', 'private.push_on_reservation()'] loop
    v_def := pg_get_functiondef(v_name::regprocedure);
    v_new := replace(v_def, '''owner'', ''worker''', '''owner'', ''co_owner'', ''worker''');
    if v_new = v_def then raise exception 'patch 044: % (roles) not changed', v_name; end if;
    execute v_new;
  end loop;

  -- A manager sees the profiles of the people who ask to join.
  v_def := pg_get_functiondef('private.can_see_profile(uuid)'::regprocedure);
  v_new := replace(v_def, 'p.owner_id = (select auth.uid())', 'private.is_pharmacy_manager(p.id)');
  if v_new = v_def then raise exception 'patch 044: can_see_profile not changed'; end if;
  execute v_new;

  -- A co-owner may add to the shared catalog like an owner.
  v_def := pg_get_functiondef('private.owns_any_pharmacy()'::regprocedure);
  v_new := replace(v_def, 'select exists (select 1 from public.pharmacies p where p.owner_id = (select auth.uid()));',
    'select exists (select 1 from public.pharmacies p where p.owner_id = (select auth.uid()))
      or exists (select 1 from public.pharmacy_members m
                 where m.user_id = (select auth.uid()) and m.role = ''co_owner'' and m.status = ''active'');');
  if v_new = v_def then raise exception 'patch 044: owns_any_pharmacy not changed'; end if;
  execute v_new;

  -- Subscription ending: every manager is told (they see the amount and pay).
  v_def := pg_get_functiondef('private.queue_subscription_reminders()'::regprocedure);
  v_new := replace(v_def, 'perform private.queue_push(v_row.owner_id, ''subscription_ending'',', 'perform private.queue_push(mg.user_id, ''subscription_ending'',');
  if v_new = v_def then raise exception 'patch 044: queue_subscription_reminders (target) not changed'; end if;
  v_def := v_new;
  v_new := replace(v_def, '''ends_at'', v_row.ends_at));', '''ends_at'', v_row.ends_at))
      from private.pharmacy_managers(v_row.pharmacy_id) mg;');
  if v_new = v_def then raise exception 'patch 044: queue_subscription_reminders (managers) not changed'; end if;
  execute v_new;

  -- Removing a co-owner: the original owner only (a co-owner may leave by himself). The removal is journaled.
  v_def := pg_get_functiondef('private.end_membership(uuid,uuid,text)'::regprocedure);
  v_new := replace(v_def, 'select coalesce(nullif(full_name, ''''), email) into v_name from public.profiles where id = p_user_id;',
    'if v_member.role = ''co_owner'' and p_reason <> ''left'' and not private.is_primary_owner(p_pharmacy_id) then
    raise exception ''primary_owner_only'';
  end if;
  if v_member.role = ''co_owner'' then
    perform private.ownership_log_add(p_pharmacy_id, ''co_owner_removed'', p_user_id, jsonb_build_object(''reason'', p_reason));
  end if;
  select coalesce(nullif(full_name, ''''), email) into v_name from public.profiles where id = p_user_id;');
  if v_new = v_def then raise exception 'patch 044: end_membership not changed'; end if;
  execute v_new;

  -- Invite by phone / by e-mail: the role « co_owner » joins « worker », and only the original owner may give it.
  foreach v_name in array array['private.invite_by_phone(uuid,text,text)', 'private.add_worker_by_email(uuid,text,text)'] loop
    v_def := pg_get_functiondef(v_name::regprocedure);
    v_new := replace(v_def, 'p_role <> ''worker''', 'p_role not in (''worker'', ''co_owner'')');
    if v_new = v_def then raise exception 'patch 044: % (role) not changed', v_name; end if;
    v_def := v_new;
    v_new := replace(v_def, 'raise exception ''invalid_role'';
  end if;', 'raise exception ''invalid_role'';
  end if;
  if p_role = ''co_owner'' and not private.is_primary_owner(p_pharmacy_id) then
    raise exception ''primary_owner_only'';
  end if;');
    if v_new = v_def then raise exception 'patch 044: % (primary only) not changed', v_name; end if;
    execute v_new;
  end loop;
end
$patch$;

-- A co-owner added by e-mail is journaled (the function above already inserted the row).
create function private.log_co_owner_added()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.role = 'co_owner' and new.status = 'active' and (tg_op = 'INSERT' or old.role is distinct from 'co_owner' or old.status <> 'active') then
    perform private.ownership_log_add(new.pharmacy_id, 'co_owner_added', new.user_id);
  end if;
  return new;
end;
$$;
create trigger pharmacy_members_log_co_owner
  after insert or update of role, status on public.pharmacy_members
  for each row execute function private.log_co_owner_added();

-- Promote a worker to co-owner / demote a co-owner to worker: the original owner only.
create function private.set_member_role(p_pharmacy_id uuid, p_user_id uuid, p_role text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_member public.pharmacy_members;
begin
  if not private.is_primary_owner(p_pharmacy_id) then
    raise exception 'primary_owner_only';
  end if;
  if p_role is null or p_role not in ('worker', 'co_owner') then
    raise exception 'invalid_role';
  end if;
  select * into v_member from public.pharmacy_members
  where pharmacy_id = p_pharmacy_id and user_id = p_user_id and status = 'active' for update;
  if not found or v_member.role = 'owner' then
    raise exception 'member_not_found';
  end if;
  if v_member.role = p_role then
    return;
  end if;
  update public.pharmacy_members set role = p_role where pharmacy_id = p_pharmacy_id and user_id = p_user_id;
  perform private.ownership_log_add(p_pharmacy_id, case when p_role = 'co_owner' then 'promote' else 'demote' end, p_user_id);
end;
$$;

-- Transfer: the original owner proposes to one of his co-owners; the co-owner accepts or declines; the owner may cancel.
create function private.request_ownership_transfer(p_pharmacy_id uuid, p_to_user uuid)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_id uuid;
begin
  if not private.is_primary_owner(p_pharmacy_id) then
    raise exception 'primary_owner_only';
  end if;
  if not exists (select 1 from public.pharmacy_members
                 where pharmacy_id = p_pharmacy_id and user_id = p_to_user and role = 'co_owner' and status = 'active') then
    raise exception 'not_co_owner';
  end if;
  update private.ownership_transfers set status = 'cancelled', decided_at = now()
  where pharmacy_id = p_pharmacy_id and status = 'pending';
  insert into private.ownership_transfers (pharmacy_id, from_user, to_user)
  values (p_pharmacy_id, (select auth.uid()), p_to_user) returning id into v_id;
  perform private.ownership_log_add(p_pharmacy_id, 'transfer_request', p_to_user);
  return v_id;
end;
$$;

create function private.cancel_ownership_transfer(p_pharmacy_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_to uuid;
begin
  if not private.is_primary_owner(p_pharmacy_id) then
    raise exception 'primary_owner_only';
  end if;
  update private.ownership_transfers set status = 'cancelled', decided_at = now()
  where pharmacy_id = p_pharmacy_id and status = 'pending' returning to_user into v_to;
  if not found then
    raise exception 'transfer_not_found';
  end if;
  perform private.ownership_log_add(p_pharmacy_id, 'transfer_cancel', v_to);
end;
$$;

create function private.answer_ownership_transfer(p_transfer_id uuid, p_accept boolean)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_t private.ownership_transfers;
begin
  select * into v_t from private.ownership_transfers where id = p_transfer_id for update;
  if not found or v_t.status <> 'pending' or v_t.to_user is distinct from v_uid then
    raise exception 'transfer_not_found';
  end if;
  if not p_accept then
    update private.ownership_transfers set status = 'declined', decided_at = now() where id = v_t.id;
    perform private.ownership_log_add(v_t.pharmacy_id, 'transfer_decline', v_t.from_user);
    return;
  end if;
  -- Still valid: the proposer is still the original owner and the target is still an active co-owner.
  if not exists (select 1 from public.pharmacies where id = v_t.pharmacy_id and owner_id = v_t.from_user)
     or not exists (select 1 from public.pharmacy_members
                    where pharmacy_id = v_t.pharmacy_id and user_id = v_uid and role = 'co_owner' and status = 'active') then
    update private.ownership_transfers set status = 'cancelled', decided_at = now() where id = v_t.id;
    raise exception 'transfer_not_found';
  end if;
  update public.pharmacy_members set role = 'co_owner' where pharmacy_id = v_t.pharmacy_id and user_id = v_t.from_user;
  update public.pharmacy_members set role = 'owner' where pharmacy_id = v_t.pharmacy_id and user_id = v_uid;
  update public.pharmacies set owner_id = v_uid where id = v_t.pharmacy_id;
  update private.ownership_transfers set status = 'accepted', decided_at = now() where id = v_t.id;
  perform private.ownership_log_add(v_t.pharmacy_id, 'transfer_accept', v_t.from_user,
    jsonb_build_object('new_owner', v_uid, 'previous_owner', v_t.from_user));
end;
$$;

-- What the team page shows: who is the original owner, who may be promoted, the pending transfer, the journal.
create function private.ownership_state(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if not private.is_pharmacy_manager(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  return jsonb_build_object(
    'primary_owner_id', (select owner_id from public.pharmacies where id = p_pharmacy_id),
    'i_am_primary', private.is_primary_owner(p_pharmacy_id),
    'pending', (select jsonb_build_object('id', t.id, 'to_user', t.to_user, 'to_name', coalesce(nullif(pr.full_name, ''), pr.email),
                                         'created_at', t.created_at, 'i_am_target', t.to_user = v_uid)
                from private.ownership_transfers t join public.profiles pr on pr.id = t.to_user
                where t.pharmacy_id = p_pharmacy_id and t.status = 'pending'),
    'log', coalesce((select jsonb_agg(jsonb_build_object('at', x.at, 'action', x.action, 'actor', x.actor, 'target', x.target) order by x.at desc)
                     from (select l.at, l.action,
                                  (select coalesce(nullif(full_name, ''), email) from public.profiles where id = l.actor_id) as actor,
                                  (select coalesce(nullif(full_name, ''), email) from public.profiles where id = l.target_id) as target
                           from private.ownership_log l where l.pharmacy_id = p_pharmacy_id order by l.at desc limit 50) x), '[]'::jsonb));
end;
$$;

-- Transfers waiting for MY answer (shown on the home page of the co-owner), across his pharmacies.
create function private.my_ownership_offers()
returns table (transfer_id uuid, pharmacy_id uuid, pharmacy_name text, from_name text, created_at timestamptz)
language sql stable security definer set search_path = ''
as $$
  select t.id, t.pharmacy_id, p.name, (select coalesce(nullif(full_name, ''), email) from public.profiles where id = t.from_user), t.created_at
  from private.ownership_transfers t join public.pharmacies p on p.id = t.pharmacy_id
  where t.to_user = (select auth.uid()) and t.status = 'pending'
  order by t.created_at;
$$;

create function public.set_member_role(p_pharmacy_id uuid, p_user_id uuid, p_role text)
returns void language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); perform private.set_member_role(p_pharmacy_id, p_user_id, p_role); end; $$;
create function public.request_ownership_transfer(p_pharmacy_id uuid, p_to_user uuid)
returns uuid language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.request_ownership_transfer(p_pharmacy_id, p_to_user); end; $$;
create function public.cancel_ownership_transfer(p_pharmacy_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); perform private.cancel_ownership_transfer(p_pharmacy_id); end; $$;
create function public.answer_ownership_transfer(p_transfer_id uuid, p_accept boolean)
returns void language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); perform private.answer_ownership_transfer(p_transfer_id, p_accept); end; $$;
create function public.ownership_state(p_pharmacy_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.ownership_state(p_pharmacy_id); end; $$;
create function public.my_ownership_offers()
returns table (transfer_id uuid, pharmacy_id uuid, pharmacy_name text, from_name text, created_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return query select * from private.my_ownership_offers(); end; $$;

revoke all on function private.set_member_role(uuid, uuid, text), private.request_ownership_transfer(uuid, uuid),
  private.cancel_ownership_transfer(uuid), private.answer_ownership_transfer(uuid, boolean),
  private.ownership_state(uuid), private.my_ownership_offers() from public, anon, authenticated;
revoke all on function public.set_member_role(uuid, uuid, text), public.request_ownership_transfer(uuid, uuid),
  public.cancel_ownership_transfer(uuid), public.answer_ownership_transfer(uuid, boolean),
  public.ownership_state(uuid), public.my_ownership_offers() from public, anon;
grant execute on function public.set_member_role(uuid, uuid, text), public.request_ownership_transfer(uuid, uuid),
  public.cancel_ownership_transfer(uuid), public.answer_ownership_transfer(uuid, boolean),
  public.ownership_state(uuid), public.my_ownership_offers() to authenticated;

-- -----------------------------------------------------------------------------
-- 8. Viewer <-> pharmacy links (both sides agree)
-- -----------------------------------------------------------------------------
-- The viewer asks, with the code (PH-1234 or 1234) or the phone of the pharmacy.
create function private.request_viewer_link(p_target text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_raw text := btrim(coalesce(p_target, ''));
  v_digits text := regexp_replace(btrim(coalesce(p_target, '')), '[^0-9]', '', 'g');
  v_phone text;
  v_ids uuid[];
  v_pharmacy public.pharmacies;
  v_link private.viewer_links;
  v_id uuid;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  if private.account_kind(v_uid) is distinct from 'viewer' then
    raise exception 'not_viewer_account';
  end if;
  if (select count(*) from private.viewer_link_log
      where actor_id = v_uid and action = 'request' and at > now() - interval '24 hours') >= 20 then
    raise exception 'daily_limit_reached';
  end if;
  if length(v_digits) = 4 and v_raw !~ '\+' then
    select * into v_pharmacy from public.pharmacies where join_code = 'PH-' || v_digits and not is_demo;
    if not found then
      raise exception 'pharmacy_not_found';
    end if;
  else
    v_phone := private.mr_phone(v_raw);
    if v_phone is null then
      raise exception 'invalid_code';
    end if;
    select array_agg(p.id) into v_ids from public.pharmacies p where (p.phone = v_phone or p.whatsapp = v_phone) and not p.is_demo;
    if v_ids is null then
      raise exception 'pharmacy_not_found';
    end if;
    if array_length(v_ids, 1) > 1 then
      raise exception 'ambiguous_pharmacy';
    end if;
    select * into v_pharmacy from public.pharmacies where id = v_ids[1];
  end if;

  select * into v_link from private.viewer_links where pharmacy_id = v_pharmacy.id and viewer_id = v_uid;
  if found then
    if v_link.status = 'active' then
      raise exception 'already_linked';
    elsif v_link.requested_by = 'viewer' then
      raise exception 'already_requested';
    end if;
    -- The owner had already invited him: both sides agree, the link opens.
    update private.viewer_links set status = 'active', decided_at = now() where id = v_link.id;
    perform private.link_log(v_pharmacy.id, v_uid, 'accept', v_uid, 'viewer', jsonb_build_object('via', 'request_after_invite'));
    return jsonb_build_object('link_id', v_link.id, 'pharmacy_id', v_pharmacy.id, 'name', v_pharmacy.name,
                              'quartier', v_pharmacy.quartier, 'status', 'active');
  end if;

  insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by)
  values (v_pharmacy.id, v_uid, 'pending', 'viewer') returning id into v_id;
  perform private.link_log(v_pharmacy.id, v_uid, 'request', v_uid, 'viewer');
  perform private.queue_push(v_pharmacy.owner_id, 'viewer_request',
    jsonb_build_object('pharmacy', v_pharmacy.name, 'pharmacy_id', v_pharmacy.id,
                       'name', (select coalesce(nullif(full_name, ''), email) from public.profiles where id = v_uid)));
  return jsonb_build_object('link_id', v_id, 'pharmacy_id', v_pharmacy.id, 'name', v_pharmacy.name,
                            'quartier', v_pharmacy.quartier, 'status', 'pending');
end;
$$;

-- The owner invites, with the phone or the e-mail of the viewer. A pharmacist account is refused.
create function private.invite_viewer(p_pharmacy_id uuid, p_contact text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_raw text := btrim(coalesce(p_contact, ''));
  v_phone text;
  v_ids uuid[];
  v_viewer public.profiles;
  v_pharmacy public.pharmacies;
  v_link private.viewer_links;
  v_id uuid;
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if v_raw = '' then
    raise exception 'invalid_contact';
  end if;
  if (select count(*) from private.viewer_link_log
      where pharmacy_id = p_pharmacy_id and action = 'invite' and at > now() - interval '24 hours') >= 30 then
    raise exception 'daily_limit_reached';
  end if;
  if position('@' in v_raw) > 0 then
    select array_agg(pr.id) into v_ids from public.profiles pr where lower(pr.email) = lower(v_raw);
  else
    v_phone := private.mr_phone(v_raw);
    if v_phone is null then
      raise exception 'invalid_phone';
    end if;
    select array_agg(pr.id) into v_ids from public.profiles pr where pr.phone = v_phone;
  end if;
  if v_ids is null then
    raise exception 'user_not_found';
  end if;
  if array_length(v_ids, 1) > 1 then
    raise exception 'ambiguous_account';
  end if;
  select * into v_viewer from public.profiles where id = v_ids[1];
  if v_viewer.account_kind <> 'viewer' then
    raise exception 'not_viewer_account';
  end if;
  select * into v_pharmacy from public.pharmacies where id = p_pharmacy_id;

  select * into v_link from private.viewer_links where pharmacy_id = p_pharmacy_id and viewer_id = v_viewer.id;
  if found then
    if v_link.status = 'active' then
      raise exception 'already_linked';
    elsif v_link.requested_by = 'owner' then
      raise exception 'already_invited';
    end if;
    -- The viewer had already asked: both sides agree, the link opens.
    update private.viewer_links set status = 'active', decided_at = now() where id = v_link.id;
    perform private.link_log(p_pharmacy_id, v_viewer.id, 'accept', v_uid, 'owner', jsonb_build_object('via', 'invite_after_request'));
    return jsonb_build_object('link_id', v_link.id, 'viewer_id', v_viewer.id,
                              'name', coalesce(nullif(v_viewer.full_name, ''), v_viewer.email), 'status', 'active');
  end if;

  insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by)
  values (p_pharmacy_id, v_viewer.id, 'pending', 'owner') returning id into v_id;
  perform private.link_log(p_pharmacy_id, v_viewer.id, 'invite', v_uid, 'owner');
  perform private.queue_push(v_viewer.id, 'viewer_invite',
    jsonb_build_object('pharmacy', v_pharmacy.name, 'pharmacy_id', v_pharmacy.id));
  return jsonb_build_object('link_id', v_id, 'viewer_id', v_viewer.id,
                            'name', coalesce(nullif(v_viewer.full_name, ''), v_viewer.email), 'status', 'pending');
end;
$$;

-- The other side accepts (the owner a viewer's request, the viewer an owner's invitation).
create function private.accept_viewer_link(p_link_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_link private.viewer_links;
  v_is_owner boolean;
  v_is_viewer boolean;
begin
  select * into v_link from private.viewer_links where id = p_link_id;
  if not found then
    raise exception 'link_not_found';
  end if;
  v_is_owner := private.is_owner(v_link.pharmacy_id);
  v_is_viewer := v_link.viewer_id = v_uid;
  if not (v_is_owner or v_is_viewer) then
    raise exception 'link_not_found';
  end if;
  if v_link.status = 'active' then
    raise exception 'already_linked';
  end if;
  if (v_link.requested_by = 'viewer' and not v_is_owner) or (v_link.requested_by = 'owner' and not v_is_viewer) then
    raise exception 'not_your_turn';
  end if;
  update private.viewer_links set status = 'active', decided_at = now() where id = p_link_id;
  perform private.link_log(v_link.pharmacy_id, v_link.viewer_id, 'accept', v_uid, case when v_is_owner then 'owner' else 'viewer' end);
  return jsonb_build_object('link_id', p_link_id, 'pharmacy_id', v_link.pharmacy_id, 'status', 'active');
end;
$$;

-- Refuse, withdraw or unlink: one function, any time, either side. What it was is written in the journal.
create function private.end_viewer_link(p_link_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_link private.viewer_links;
  v_is_owner boolean;
  v_is_viewer boolean;
  v_by text;
  v_action text;
begin
  select * into v_link from private.viewer_links where id = p_link_id;
  if not found then
    raise exception 'link_not_found';
  end if;
  v_is_owner := private.is_owner(v_link.pharmacy_id);
  v_is_viewer := v_link.viewer_id = v_uid;
  if not (v_is_owner or v_is_viewer) then
    raise exception 'link_not_found';
  end if;
  v_by := case when v_is_owner then 'owner' else 'viewer' end;
  v_action := case when v_link.status = 'active' then 'unlink'
                   when v_link.requested_by = v_by then 'cancel'
                   else 'decline' end;
  perform private.link_log(v_link.pharmacy_id, v_link.viewer_id, v_action, v_uid, v_by);
  delete from private.viewer_links where id = p_link_id;
end;
$$;

-- The viewer's own list: active links, invitations to answer, requests waiting for the owner.
create function private.my_viewer_links()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'link_id', l.id, 'pharmacy_id', p.id, 'name', p.name, 'quartier', p.quartier, 'status', l.status,
      'direction', case when l.status = 'active' then 'active' when l.requested_by = 'owner' then 'incoming' else 'outgoing' end,
      'created_at', l.created_at)
    order by (l.status = 'pending' and l.requested_by = 'owner') desc, (l.status = 'active') desc, p.name, l.id), '[]'::jsonb)
  from private.viewer_links l
  join public.pharmacies p on p.id = l.pharmacy_id
  where l.viewer_id = (select auth.uid());
$$;

-- The owner's list: viewers linked, requests to answer, invitations waiting.
create function private.pharmacy_viewer_links(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
        'link_id', l.id, 'viewer_id', l.viewer_id, 'name', coalesce(nullif(pr.full_name, ''), pr.email),
        'email', pr.email, 'phone', pr.phone, 'status', l.status,
        'direction', case when l.status = 'active' then 'active' when l.requested_by = 'viewer' then 'incoming' else 'outgoing' end,
        'created_at', l.created_at)
      order by (l.status = 'pending' and l.requested_by = 'viewer') desc, (l.status = 'active') desc, pr.full_name, l.id), '[]'::jsonb)
    from private.viewer_links l
    join public.profiles pr on pr.id = l.viewer_id
    where l.pharmacy_id = p_pharmacy_id);
end;
$$;

-- Viewer settings (optional daily summary).
create function private.my_viewer_settings()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if private.account_kind((select auth.uid())) is distinct from 'viewer' then
    raise exception 'not_viewer_account';
  end if;
  return jsonb_build_object('daily_summary',
    coalesce((select daily_summary from private.viewer_prefs where user_id = (select auth.uid())), false));
end;
$$;

create function private.set_daily_summary(p_enabled boolean)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if private.account_kind((select auth.uid())) is distinct from 'viewer' then
    raise exception 'not_viewer_account';
  end if;
  insert into private.viewer_prefs (user_id, daily_summary) values ((select auth.uid()), coalesce(p_enabled, false))
  on conflict (user_id) do update set daily_summary = excluded.daily_summary, updated_at = now();
end;
$$;

-- Public wrappers (015: every public function refuses anonymous users first).
create function public.request_viewer_link(p_target text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.request_viewer_link(p_target);
end;
$$;

create function public.invite_viewer(p_pharmacy_id uuid, p_contact text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.invite_viewer(p_pharmacy_id, p_contact);
end;
$$;

create function public.accept_viewer_link(p_link_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.accept_viewer_link(p_link_id);
end;
$$;

create function public.end_viewer_link(p_link_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.end_viewer_link(p_link_id);
end;
$$;

create function public.my_viewer_links()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.my_viewer_links();
end;
$$;

create function public.pharmacy_viewer_links(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.pharmacy_viewer_links(p_pharmacy_id);
end;
$$;

create function public.my_viewer_settings()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.my_viewer_settings();
end;
$$;

create function public.set_daily_summary(p_enabled boolean)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.set_daily_summary(p_enabled);
end;
$$;

-- -----------------------------------------------------------------------------
-- 9. Supervisor: link, unlink, change the kind of an account, list the accounts
-- -----------------------------------------------------------------------------
create function private.admin_link_viewer(p_pharmacy_id uuid, p_viewer_id uuid, p_reason text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_pharmacy public.pharmacies;
  v_reason text := private.admin_clean_reason(p_reason, false);
  v_link private.viewer_links;
begin
  perform private.assert_admin();
  v_pharmacy := private.admin_pharmacy(p_pharmacy_id);
  if not exists (select 1 from public.profiles where id = p_viewer_id) then
    raise exception 'user_not_found';
  end if;
  if private.account_kind(p_viewer_id) <> 'viewer' then
    raise exception 'not_viewer_account';
  end if;
  select * into v_link from private.viewer_links where pharmacy_id = p_pharmacy_id and viewer_id = p_viewer_id;
  if found and v_link.status = 'active' then
    raise exception 'already_linked';
  end if;
  if found then
    update private.viewer_links set status = 'active', decided_at = now() where id = v_link.id;
  else
    insert into private.viewer_links (pharmacy_id, viewer_id, status, requested_by, decided_at)
    values (p_pharmacy_id, p_viewer_id, 'active', 'admin', now());
  end if;
  perform private.link_log(p_pharmacy_id, p_viewer_id, 'admin_link', (select auth.uid()), 'admin', jsonb_build_object('reason', v_reason));
  perform private.log_admin('link_viewer', p_pharmacy_id, v_pharmacy.name,
    jsonb_build_object('viewer_id', p_viewer_id, 'reason', v_reason));
end;
$$;

create function private.admin_unlink_viewer(p_pharmacy_id uuid, p_viewer_id uuid, p_reason text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_pharmacy public.pharmacies;
  v_reason text := private.admin_clean_reason(p_reason, false);
begin
  perform private.assert_admin();
  v_pharmacy := private.admin_pharmacy(p_pharmacy_id);
  if not exists (select 1 from private.viewer_links where pharmacy_id = p_pharmacy_id and viewer_id = p_viewer_id) then
    raise exception 'link_not_found';
  end if;
  perform private.link_log(p_pharmacy_id, p_viewer_id, 'admin_unlink', (select auth.uid()), 'admin', jsonb_build_object('reason', v_reason));
  delete from private.viewer_links where pharmacy_id = p_pharmacy_id and viewer_id = p_viewer_id;
  perform private.log_admin('unlink_viewer', p_pharmacy_id, v_pharmacy.name,
    jsonb_build_object('viewer_id', p_viewer_id, 'reason', v_reason));
end;
$$;

-- The kind of an account never changes silently: refused while the account still has pharmacies / links.
create function private.admin_set_account_kind(p_user_id uuid, p_kind text, p_reason text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_reason text := private.admin_clean_reason(p_reason, true);
  v_before text;
begin
  perform private.assert_admin();
  if p_kind is null or p_kind not in ('pharmacist', 'viewer') then
    raise exception 'invalid_kind';
  end if;
  select account_kind into v_before from public.profiles where id = p_user_id;
  if not found then
    raise exception 'user_not_found';
  end if;
  if v_before = p_kind then
    raise exception 'same_kind';
  end if;
  if p_kind = 'viewer' and (exists (select 1 from public.pharmacy_members where user_id = p_user_id)
                            or exists (select 1 from public.pharmacies where owner_id = p_user_id)) then
    raise exception 'account_has_pharmacies';
  end if;
  if p_kind = 'pharmacist' and exists (select 1 from private.viewer_links where viewer_id = p_user_id) then
    raise exception 'account_has_links';
  end if;
  perform set_config('dawai.kind_change', 'on', true);
  update public.profiles set account_kind = p_kind where id = p_user_id;
  perform set_config('dawai.kind_change', 'off', true);
  perform private.log_admin('set_account_kind', null, (select coalesce(nullif(full_name, ''), email) from public.profiles where id = p_user_id),
    jsonb_build_object('user_id', p_user_id, 'before', v_before, 'after', p_kind, 'reason', v_reason));
end;
$$;

create function private.admin_accounts(p_search text default null, p_kind text default 'all',
                                       p_limit integer default 50, p_offset integer default 0)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_kind text := coalesce(p_kind, 'all');
  v_search text := nullif(trim(coalesce(p_search, '')), '');
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 200);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_total integer;
  v_rows jsonb;
begin
  perform private.assert_admin();
  if v_kind not in ('all', 'pharmacist', 'viewer') then
    raise exception 'invalid_filter';
  end if;
  select count(*) into v_total
  from public.profiles pr join auth.users u on u.id = pr.id
  where not coalesce(u.is_anonymous, false) and pr.id <> '00000000-0000-4000-8000-00000000d3a0'
    and (v_kind = 'all' or pr.account_kind = v_kind)
    and (v_search is null or pr.full_name ilike '%' || v_search || '%' or pr.email ilike '%' || v_search || '%' or pr.phone ilike '%' || v_search || '%');
  select coalesce(jsonb_agg(x.item order by x.created_at desc, x.id), '[]'::jsonb) into v_rows
  from (
    select pr.id, pr.created_at,
           jsonb_build_object(
             'user_id', pr.id, 'name', pr.full_name, 'email', pr.email, 'phone', pr.phone,
             'account_kind', pr.account_kind, 'created_at', pr.created_at,
             'pharmacies', (select count(*) from public.pharmacy_members m where m.user_id = pr.id and m.status = 'active'),
             'links', (select count(*) from private.viewer_links l where l.viewer_id = pr.id and l.status = 'active')) as item
    from public.profiles pr join auth.users u on u.id = pr.id
    where not coalesce(u.is_anonymous, false) and pr.id <> '00000000-0000-4000-8000-00000000d3a0'
      and (v_kind = 'all' or pr.account_kind = v_kind)
      and (v_search is null or pr.full_name ilike '%' || v_search || '%' or pr.email ilike '%' || v_search || '%' or pr.phone ilike '%' || v_search || '%')
    order by pr.created_at desc, pr.id
    limit v_limit offset v_offset) x;
  return jsonb_build_object('total', v_total, 'rows', v_rows);
end;
$$;

-- One account (039) + its kind, its viewer links and the journal of its links.
create or replace function private.admin_account(p_user_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_admin();
  if not exists (select 1 from public.profiles where id = p_user_id) then
    raise exception 'user_not_found';
  end if;
  return (
    select jsonb_build_object(
      'user_id', pr.id, 'name', pr.full_name, 'email', pr.email, 'phone', pr.phone, 'created_at', pr.created_at,
      'account_kind', pr.account_kind,
      'pharmacies', coalesce((
        select jsonb_agg(jsonb_build_object(
          'pharmacy_id', p.id, 'name', p.name, 'quartier', p.quartier, 'role', m.role, 'status', m.status,
          'state', coalesce(private.subscription_state(s.plan, s.ends_at, s.suspended_at), 'none'),
          'ends_at', s.ends_at, 'is_test', coalesce(s.is_test, false)) order by (m.role = 'owner') desc, p.name)
        from public.pharmacy_members m
        join public.pharmacies p on p.id = m.pharmacy_id
        left join private.subscriptions s on s.pharmacy_id = p.id
        where m.user_id = pr.id and not p.is_demo), '[]'::jsonb),
      'viewer_links', coalesce((
        select jsonb_agg(jsonb_build_object(
          'link_id', l.id, 'pharmacy_id', p.id, 'name', p.name, 'quartier', p.quartier, 'status', l.status,
          'requested_by', l.requested_by, 'created_at', l.created_at) order by p.name, l.id)
        from private.viewer_links l join public.pharmacies p on p.id = l.pharmacy_id
        where l.viewer_id = pr.id and not p.is_demo), '[]'::jsonb),
      'link_log', coalesce((
        select jsonb_agg(to_jsonb(x) order by x.id desc) from (
          select g.id, g.at, g.action, g.actor_kind, g.pharmacy_name, g.details
          from private.viewer_link_log g where g.viewer_id = pr.id order by g.id desc limit 30) x), '[]'::jsonb))
    from public.profiles pr where pr.id = p_user_id);
end;
$$;

-- Same, for a pharmacy: its viewers (what the supervisor may link / unlink from the pharmacy side).
create function private.admin_pharmacy_viewers(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_admin();
  return coalesce((
    select jsonb_agg(jsonb_build_object(
        'link_id', l.id, 'viewer_id', l.viewer_id, 'name', coalesce(nullif(pr.full_name, ''), pr.email),
        'email', pr.email, 'status', l.status, 'requested_by', l.requested_by, 'created_at', l.created_at)
      order by pr.full_name, l.id)
    from private.viewer_links l join public.profiles pr on pr.id = l.viewer_id
    where l.pharmacy_id = p_pharmacy_id), '[]'::jsonb);
end;
$$;

create function public.admin_link_viewer(p_pharmacy_id uuid, p_viewer_id uuid, p_reason text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.admin_link_viewer(p_pharmacy_id, p_viewer_id, p_reason);
end;
$$;

create function public.admin_unlink_viewer(p_pharmacy_id uuid, p_viewer_id uuid, p_reason text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.admin_unlink_viewer(p_pharmacy_id, p_viewer_id, p_reason);
end;
$$;

create function public.admin_set_account_kind(p_user_id uuid, p_kind text, p_reason text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.admin_set_account_kind(p_user_id, p_kind, p_reason);
end;
$$;

create function public.admin_accounts(p_search text default null, p_kind text default 'all',
                                      p_limit integer default 50, p_offset integer default 0)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.admin_accounts(p_search, p_kind, p_limit, p_offset);
end;
$$;

create function public.admin_pharmacy_viewers(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.admin_pharmacy_viewers(p_pharmacy_id);
end;
$$;

-- A viewer's request reaches every manager (owner and co-owners), not only the original owner.
do $patch$
declare
  v_def text;
  v_new text;
begin
  v_def := pg_get_functiondef('private.request_viewer_link(text)'::regprocedure);
  v_new := replace(v_def, 'perform private.queue_push(v_pharmacy.owner_id, ''viewer_request'',', 'perform private.queue_push(mg.user_id, ''viewer_request'',');
  if v_new = v_def then raise exception 'patch 044: request_viewer_link (target) not changed'; end if;
  v_def := v_new;
  v_new := replace(v_def, 'where id = v_uid)));', 'where id = v_uid)))
  from private.pharmacy_managers(v_pharmacy.id) mg;');
  if v_new = v_def then raise exception 'patch 044: request_viewer_link (managers) not changed'; end if;
  execute v_new;

end
$patch$;

-- -----------------------------------------------------------------------------
-- 10. Notifications for viewers
-- -----------------------------------------------------------------------------
alter table public.push_outbox drop constraint push_outbox_kind_check;
alter table public.push_outbox add constraint push_outbox_kind_check
  check (kind in ('reservation_new', 'reservation_accepted', 'reservation_rejected', 'subscription_ending', 'expiry_soon',
                  'viewer_request', 'viewer_invite', 'pharmacy_suspended', 'viewer_daily'));

-- Optional daily summary: today's sales and revenue of the pharmacies a viewer follows (only those with paid
-- access). Once per viewer and day. Returns how many were queued. Scheduled by hand (see the end of the file).
create function private.queue_viewer_daily()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_today date := private.today_nkc();
  v_row record;
  v_count integer := 0;
begin
  for v_row in
    select pf.user_id
    from private.viewer_prefs pf
    join public.profiles pr on pr.id = pf.user_id
    where pf.daily_summary and pr.account_kind = 'viewer'
      and not exists (select 1 from private.viewer_daily_sent s where s.user_id = pf.user_id and s.day = v_today)
  loop
    insert into private.viewer_daily_sent (user_id, day) values (v_row.user_id, v_today) on conflict do nothing;
    if found then
      perform private.queue_push(v_row.user_id, 'viewer_daily', t.args)
      from (
        select jsonb_build_object(
                 'pharmacies', count(*),
                 'sales', coalesce(sum(d.sales_count), 0)::integer,
                 'revenue', round(coalesce(sum(d.revenue), 0))::bigint) as args
        from private.viewer_links l
        left join lateral (
          select sum(x.sales_count) as sales_count, sum(x.revenue) as revenue
          from private.sales_daily x where x.pharmacy_id = l.pharmacy_id and x.day = v_today) d on true
        where l.viewer_id = v_row.user_id and l.status = 'active' and private.pharmacy_has_paid_access(l.pharmacy_id)
        having count(*) > 0) t;
      v_count := v_count + 1;
    end if;
  end loop;
  delete from private.viewer_daily_sent where day < v_today - 7;
  return v_count;
end;
$$;

-- -----------------------------------------------------------------------------
-- 11. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.request_viewer_link(text), private.invite_viewer(uuid, text), private.accept_viewer_link(uuid),
  private.end_viewer_link(uuid), private.my_viewer_links(), private.pharmacy_viewer_links(uuid), private.my_viewer_settings(),
  private.set_daily_summary(boolean), private.admin_link_viewer(uuid, uuid, text), private.admin_unlink_viewer(uuid, uuid, text),
  private.admin_set_account_kind(uuid, text, text), private.admin_accounts(text, text, integer, integer),
  private.admin_pharmacy_viewers(uuid), private.queue_viewer_daily() from public, anon, authenticated;
revoke all on function private.join_pharmacy(text), private.add_worker_by_email(uuid, text, text),
  private.invite_by_phone(uuid, text, text), private.approve_member(uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.request_viewer_link(text), public.invite_viewer(uuid, text), public.accept_viewer_link(uuid),
  public.end_viewer_link(uuid), public.my_viewer_links(), public.pharmacy_viewer_links(uuid), public.my_viewer_settings(),
  public.set_daily_summary(boolean), public.admin_link_viewer(uuid, uuid, text), public.admin_unlink_viewer(uuid, uuid, text),
  public.admin_set_account_kind(uuid, text, text), public.admin_accounts(text, text, integer, integer),
  public.admin_pharmacy_viewers(uuid) from public, anon;
grant execute on function public.request_viewer_link(text), public.invite_viewer(uuid, text), public.accept_viewer_link(uuid),
  public.end_viewer_link(uuid), public.my_viewer_links(), public.pharmacy_viewer_links(uuid), public.my_viewer_settings(),
  public.set_daily_summary(boolean), public.admin_link_viewer(uuid, uuid, text), public.admin_unlink_viewer(uuid, uuid, text),
  public.admin_set_account_kind(uuid, text, text), public.admin_accounts(text, text, integer, integer),
  public.admin_pharmacy_viewers(uuid) to authenticated;

notify pgrst, 'reload schema';

-- =============================================================================
-- pg_cron (once, after this file; same extension as 032 / 034):
--
--   select cron.schedule('dawai-viewer-daily', '0 20 * * *', $$select private.queue_viewer_daily()$$);
--
-- 20:00 every day (Nouakchott = UTC). Nothing is sent twice the same day, and only viewers who switched the
-- summary on get one. Check: select jobname, schedule, active from cron.job;
-- Stop: select cron.unschedule('dawai-viewer-daily');
-- =============================================================================

-- What happened to the former « viewer » memberships (read this once):
--   became_viewer_account        = the account is now a viewer account, linked to the pharmacy (nothing lost);
--   kept_pharmacist_link_removed = the account is also owner / worker elsewhere: it stays a pharmacist
--                                  account and ONLY the supervision of that pharmacy was removed;
--   pending_membership_removed   = a viewer row that was never active;
--   phone_invite_removed         = a pending invitation by phone for a viewer (the number is in « email »).
select r.outcome, r.email, r.pharmacy_name
from private.viewer_migration_report r
order by r.outcome, r.email, r.pharmacy_name;
