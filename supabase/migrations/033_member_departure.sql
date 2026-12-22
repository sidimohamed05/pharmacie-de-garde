-- =============================================================================
-- Dawaï — 033_member_departure
-- The owner removes a worker; a worker leaves the pharmacy. Same effect both ways:
--   * the membership row is deleted, so every access ends at once (stock, sale, requests,
--     statistics, attendance all check private.is_member / is_owner on that row); the worker's
--     planning rows go with it (foreign key, on delete cascade);
--   * an open shift is closed now (check-out), so the pharmacy stops counting them present;
--   * their face references are deleted (one pharmacy per account, 002: they all belong to it);
--   * history stays: sales (sold_by) and attendance keep the user id, nothing is deleted there.
--     private.member_departures keeps who left, how, who did it and when (names copied), and
--     former_members(pharmacy) lets the owner put a name and « former worker » on old rows;
--   * the journal (private.admin_log, 023) gets member_removed / member_left.
-- Rules: only the owner removes, never themself (owner_cannot_be_removed); a worker cannot remove
-- anyone (not_owner); the owner cannot leave (owner_cannot_leave: ownership transfer comes later).
-- Coming back = joining again with the code or an invitation, pending until the owner accepts.
-- The table policy that let a client delete an ACTIVE membership row directly is narrowed to
-- pending requests (cancel / refuse still work), so a removal always goes through here.
-- Independent of 032. Run once, as a whole, after 031.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Departures (schema private: no client reads or writes it)
-- -----------------------------------------------------------------------------
create table private.member_departures (
  id bigint generated always as identity primary key,
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  user_id uuid references public.profiles (id) on delete set null,
  name text,                 -- copied: readable after the account is deleted
  reason text not null check (reason in ('removed', 'left')),
  by_id uuid references public.profiles (id) on delete set null,
  by_name text,
  at timestamptz not null default now()
);
alter table private.member_departures enable row level security;
revoke all on private.member_departures from public, anon, authenticated;
create index member_departures_pharmacy_idx on private.member_departures (pharmacy_id, at desc);
create index member_departures_user_idx on private.member_departures (user_id);

-- -----------------------------------------------------------------------------
-- 2. Direct deletes: pending requests only (an active member leaves through the functions)
-- -----------------------------------------------------------------------------
drop policy "members: owner removes worker, worker leaves" on public.pharmacy_members;
create policy "members: cancel or refuse a pending request" on public.pharmacy_members
  for delete to authenticated
  using (role = 'worker' and status = 'pending'
         and (private.is_owner(pharmacy_id) or user_id = (select auth.uid())));

-- -----------------------------------------------------------------------------
-- 3. The shared part: end an active worker's membership
-- -----------------------------------------------------------------------------
create function private.end_membership(p_pharmacy_id uuid, p_user_id uuid, p_reason text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_member public.pharmacy_members;
  v_name text;
  v_closed integer;
  v_faces integer;
begin
  select * into v_member from public.pharmacy_members
  where pharmacy_id = p_pharmacy_id and user_id = p_user_id
  for update;
  if not found or v_member.status <> 'active' then
    raise exception 'member_not_found';
  end if;
  if v_member.role = 'owner' then
    raise exception '%', case p_reason when 'left' then 'owner_cannot_leave' else 'owner_cannot_be_removed' end;
  end if;

  select coalesce(nullif(full_name, ''), email) into v_name from public.profiles where id = p_user_id;

  -- Present now → checked out now (the status trigger of 001 refreshes « open »).
  update public.attendance
  set check_out_at = greatest(now(), check_in_at)
  where pharmacy_id = p_pharmacy_id and user_id = p_user_id and check_out_at is null;
  get diagnostics v_closed = row_count;

  delete from private.face_embeddings where user_id = p_user_id;
  get diagnostics v_faces = row_count;

  delete from public.pharmacy_members where pharmacy_id = p_pharmacy_id and user_id = p_user_id;

  insert into private.member_departures (pharmacy_id, user_id, name, reason, by_id, by_name)
  values (p_pharmacy_id, p_user_id, v_name, p_reason, (select auth.uid()),
          (select coalesce(nullif(full_name, ''), email) from public.profiles where id = (select auth.uid())));

  perform private.log_admin(case p_reason when 'left' then 'member_left' else 'member_removed' end,
    p_pharmacy_id, v_name,
    jsonb_build_object('user_id', p_user_id, 'checked_out', v_closed > 0, 'face_references', v_faces));

  return jsonb_build_object('user_id', p_user_id, 'name', v_name, 'checked_out', v_closed > 0);
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. Public functions
-- Errors: anonymous_not_allowed, not_authenticated, not_owner, member_not_found,
-- owner_cannot_be_removed, owner_cannot_leave.
-- -----------------------------------------------------------------------------

-- The owner removes an active worker.
create function public.remove_member(p_pharmacy_id uuid, p_user_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if (select auth.uid()) is null then
    raise exception 'not_authenticated';
  end if;
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_user_id = (select auth.uid()) then
    raise exception 'owner_cannot_be_removed';
  end if;
  return private.end_membership(p_pharmacy_id, p_user_id, 'removed');
end;
$$;

-- A worker leaves the pharmacy (themself only).
create function public.leave_pharmacy(p_pharmacy_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if (select auth.uid()) is null then
    raise exception 'not_authenticated';
  end if;
  return private.end_membership(p_pharmacy_id, (select auth.uid()), 'left');
end;
$$;

-- The owner: who left, how, by whom and when (most recent first, 200 at most).
-- Also gives a name to old attendance and sales rows of people no longer in the team.
-- back: the person is in the team again (or asked to join again).
create function public.former_members(p_pharmacy_id uuid)
returns table (user_id uuid, name text, reason text, by_name text, at timestamptz, back boolean)
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  return query
    select d.user_id, coalesce(nullif(p.full_name, ''), d.name), d.reason, d.by_name, d.at,
           exists (select 1 from public.pharmacy_members m where m.pharmacy_id = d.pharmacy_id and m.user_id = d.user_id)
    from private.member_departures d
    left join public.profiles p on p.id = d.user_id
    where d.pharmacy_id = p_pharmacy_id
    order by d.at desc, d.id desc
    limit 200;
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.end_membership(uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.remove_member(uuid, uuid), public.leave_pharmacy(uuid),
  public.former_members(uuid) from public, anon;
grant execute on function public.remove_member(uuid, uuid), public.leave_pharmacy(uuid),
  public.former_members(uuid) to authenticated;
