-- =============================================================================
-- Dawaï — 015_anonymous_guard
-- Anonymous Supabase users (citizens who reserve) get the role `authenticated`, like
-- pharmacists. This migration makes sure they can do NOTHING a pharmacist does:
--
-- 1. private.is_anonymous(): the single check (JWT claim is_anonymous = true).
-- 2. Every pharmacist RPC (read from the database, not a hand-written list) is moved,
--    unchanged, to the private schema and replaced in public by a thin wrapper with the
--    same signature that first calls private.assert_not_anonymous() ('anonymous_not_allowed'). The original bodies are
--    not copied, so they cannot drift; the originals are no longer callable by clients.
--    Allowed to anonymous users: create_reservation, cancel_reservation, and the public
--    reads (get_medicine_availability, pharmacies, statuses, catalog, availability).
-- 3. RESTRICTIVE RLS policies (ANDed with the existing ones): anonymous users cannot read
--    or write private tables (profiles, members, schedule, attendance, inventory), cannot
--    write public ones (pharmacies, medicines), and read only their own reservations.
-- 4. Reservations: a pending reservation without an answer expires 30 min after it was
--    created (same "expired when read" logic as accepted ones, no cron); it no longer
--    counts in the limit. accept_reservation refuses an expired pending one.
-- Run once, as a whole.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. The check
-- -----------------------------------------------------------------------------

create function private.is_anonymous()
returns boolean
language sql stable set search_path = ''
as $$
  select coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false);
$$;

create function private.assert_not_anonymous()
returns void
language plpgsql stable set search_path = ''
as $$
begin
  if private.is_anonymous() then
    raise exception 'anonymous_not_allowed';
  end if;
end;
$$;

-- is_anonymous is used inside RLS policies, so the querying role must be able to run it.
revoke all on function private.is_anonymous() from public, anon;
grant execute on function private.is_anonymous() to authenticated;
revoke all on function private.assert_not_anonymous() from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 4a. Pending reservations expire after 30 min (before the wrappers: accept changes)
-- -----------------------------------------------------------------------------

create function private.reservation_pending_minutes()
returns integer language sql immutable set search_path = '' as $$ select 30 $$;
revoke all on function private.reservation_pending_minutes() from public, anon, authenticated;

-- A pending reservation gets expires_at at creation; accepting replaces it (+45 min).
create function private.set_pending_expiry()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  if new.status = 'pending' and new.expires_at is null then
    new.expires_at := now() + make_interval(mins => private.reservation_pending_minutes());
  end if;
  return new;
end;
$$;
revoke all on function private.set_pending_expiry() from public, anon, authenticated;

create trigger reservations_set_pending_expiry
  before insert on public.reservations
  for each row execute function private.set_pending_expiry();

-- Reservations already waiting get the same deadline, counted from their creation.
update public.reservations
set expires_at = created_at + make_interval(mins => private.reservation_pending_minutes())
where status = 'pending' and expires_at is null;

-- Same signature as 014: pending or accepted past expires_at = expired.
create or replace function private.reservation_status(p_status text, p_expires_at timestamptz)
returns text
language sql stable set search_path = ''
as $$
  select case
    when p_status in ('pending', 'accepted') and p_expires_at <= now() then 'expired'
    else p_status
  end;
$$;

-- Same columns as 014; only effective_status changes.
create or replace view public.reservation_details
with (security_invoker = true) as
select
  r.id, r.code, r.status,
  case when r.status in ('pending', 'accepted') and r.expires_at <= now() then 'expired' else r.status end as effective_status,
  r.pharmacy_id, p.name as pharmacy_name, p.phone as pharmacy_phone, p.quartier as pharmacy_quartier,
  p.lat as pharmacy_lat, p.lng as pharmacy_lng, p.maps_url as pharmacy_maps_url,
  r.medicine_id, m.name as medicine_name, m.dci as medicine_dci, m.form as medicine_form,
  r.quantity, r.customer_name, r.customer_phone, r.note, r.reject_reason,
  r.created_at, r.accepted_at, r.expires_at, r.rejected_at, r.cancelled_at, r.collected_at, r.updated_at,
  r.user_id
from public.reservations r
join public.pharmacies p on p.id = r.pharmacy_id
join public.medicines m on m.id = r.medicine_id;

-- accept: an expired pending reservation can no longer be accepted.
-- Errors: not_found, not_member, reservation_expired, not_pending. Returns {expires_at}.
create or replace function public.accept_reservation(p_reservation_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_res public.reservations := private.member_reservation(p_reservation_id);
  v_expires timestamptz := now() + make_interval(mins => private.reservation_hold_minutes());
begin
  if private.reservation_status(v_res.status, v_res.expires_at) = 'expired' then
    raise exception 'reservation_expired';
  end if;
  if v_res.status <> 'pending' then
    raise exception 'not_pending';
  end if;
  update public.reservations
  set status = 'accepted', accepted_at = now(), expires_at = v_expires, handled_by = (select auth.uid())
  where id = v_res.id;
  return jsonb_build_object('expires_at', v_expires);
end;
$$;

-- -----------------------------------------------------------------------------
-- 2. Pharmacist RPCs: original moved to private, guarded wrapper in public
--
-- The list is read from the database (real signatures), not written by hand: every
-- plain function of schema public that `authenticated` may execute, that we own, that is
-- not part of an extension and not a trigger, except the 3 functions anonymous users
-- need. Each one gets a wrapper with the same name, arguments (defaults included, so
-- PostgREST named calls keep working) and result type:
--   * scalar / void result → return / perform
--   * SETOF or TABLE result → return query select * from …
--   * anything else (OUT parameters without SETOF, unnamed or VARIADIC arguments) stops
--     the migration with a clear message, so nothing is half-done.
-- Every wrapped function is listed with RAISE NOTICE (Messages tab of the SQL Editor).
-- -----------------------------------------------------------------------------

do $$
declare
  f record;
  v_call text;       -- p_x => p_x, ... (input arguments only)
  v_body text;
  v_count int := 0;
begin
  for f in
    select
      p.oid,
      p.proname as name,
      p.proretset as returns_set,
      pg_get_function_arguments(p.oid) as args,
      pg_get_function_identity_arguments(p.oid) as identity,
      pg_get_function_result(p.oid) as result,
      case p.provolatile when 'i' then 'immutable' when 's' then 'stable' else 'volatile' end as volatility,
      coalesce(p.proargmodes::text[], array_fill('i'::text, array[coalesce(cardinality(p.proargnames), cardinality(p.proargtypes))])) as modes,
      p.proargnames as argnames
    from pg_proc p
    join pg_namespace s on s.oid = p.pronamespace
    where s.nspname = 'public'
      and p.prokind = 'f'
      and p.proowner = (select oid from pg_roles where rolname = current_user)
      and p.prorettype not in ('trigger'::regtype, 'event_trigger'::regtype)
      and has_function_privilege('authenticated', p.oid, 'execute')
      and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
      and p.proname not in ('create_reservation', 'cancel_reservation', 'get_medicine_availability')
      and p.prosrc not like '%private.assert_not_anonymous%'
    order by p.proname
  loop
    if 'v' = any (f.modes) then
      raise exception '015: VARIADIC argument not supported, wrap by hand: public.%(%)', f.name, f.identity;
    end if;
    if not f.returns_set and ('o' = any (f.modes) or 'b' = any (f.modes)) then
      raise exception '015: OUT parameters without SETOF not supported, wrap by hand: public.%(%)', f.name, f.identity;
    end if;
    if exists (
      select 1 from unnest(f.modes, coalesce(f.argnames, array_fill(''::text, array[cardinality(f.modes)]))) as a(mode, name)
      where a.mode in ('i', 'b') and coalesce(a.name, '') = ''
    ) then
      raise exception '015: unnamed argument not supported, wrap by hand: public.%(%)', f.name, f.identity;
    end if;
    if exists (select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace
               where s.nspname = 'private' and p.proname = f.name) then
      raise exception '015: private.% already exists, cannot move public.%(%)', f.name, f.name, f.identity;
    end if;

    select coalesce(string_agg(format('%1$I => %1$I', a.name), ', ' order by a.i), '') into v_call
    from unnest(f.modes, f.argnames) with ordinality as a(mode, name, i)
    where a.mode in ('i', 'b');

    -- The original keeps its body, owner and settings; clients can no longer call it.
    execute format('alter function public.%I(%s) set schema private', f.name, f.identity);
    execute format('revoke all on function private.%I(%s) from public, anon, authenticated', f.name, f.identity);

    if f.returns_set then
      v_body := format('begin perform private.assert_not_anonymous(); return query select * from private.%I(%s); end;', f.name, v_call);
    elsif f.result = 'void' then
      v_body := format('begin perform private.assert_not_anonymous(); perform private.%I(%s); end;', f.name, v_call);
    else
      v_body := format('begin perform private.assert_not_anonymous(); return private.%I(%s); end;', f.name, v_call);
    end if;

    execute format(
      'create function public.%I(%s) returns %s language plpgsql %s security definer set search_path = '''' as %L',
      f.name, f.args, f.result, f.volatility, v_body
    );
    execute format('comment on function public.%I(%s) is %L', f.name, f.identity,
      'Refuses anonymous users (015), then runs private.' || f.name || '.');
    execute format('revoke all on function public.%I(%s) from public, anon', f.name, f.identity);
    execute format('grant execute on function public.%I(%s) to authenticated', f.name, f.identity);

    v_count := v_count + 1;
    raise notice '015 wrapped: public.%(%) returns %', f.name, f.identity, f.result;
  end loop;
  raise notice '015: % functions wrapped', v_count;
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. Restrictive RLS policies (ANDed with every existing policy of the table)
-- -----------------------------------------------------------------------------

-- Private tables: nothing at all for anonymous users.
create policy "no anonymous" on public.profiles as restrictive for all to authenticated
  using (not private.is_anonymous()) with check (not private.is_anonymous());
create policy "no anonymous" on public.pharmacy_members as restrictive for all to authenticated
  using (not private.is_anonymous()) with check (not private.is_anonymous());
create policy "no anonymous" on public.work_schedule as restrictive for all to authenticated
  using (not private.is_anonymous()) with check (not private.is_anonymous());
create policy "no anonymous" on public.attendance as restrictive for all to authenticated
  using (not private.is_anonymous()) with check (not private.is_anonymous());
create policy "no anonymous" on public.inventory as restrictive for all to authenticated
  using (not private.is_anonymous()) with check (not private.is_anonymous());

-- Public tables: reading stays open (like the anon role); writing is closed.
create policy "no anonymous update" on public.pharmacies as restrictive for update to authenticated
  using (not private.is_anonymous()) with check (not private.is_anonymous());
create policy "no anonymous delete" on public.pharmacies as restrictive for delete to authenticated
  using (not private.is_anonymous());
create policy "no anonymous insert" on public.medicines as restrictive for insert to authenticated
  with check (not private.is_anonymous());

-- Reservations: an anonymous user reads only their own.
create policy "anonymous: own only" on public.reservations as restrictive for select to authenticated
  using (not private.is_anonymous() or user_id = (select auth.uid()));

-- pharmacy_status and availability: public read only, no client writes (nothing to add).

notify pgrst, 'reload schema';
