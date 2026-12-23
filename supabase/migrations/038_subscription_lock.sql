-- =============================================================================
-- Dawaï — 038_subscription_lock
-- Free sign-up; paid features lock per pharmacy, in the server.
-- Builds on 023 (subscriptions), 031 (manual payments), 035 (annual price): nothing is duplicated.
-- Run once, as a whole, after 037. Then supabase/tests/038_subscription_lock_test.sql.
--
-- States of a pharmacy: none (never paid, no trial) · trial · active · grace (just ended, still
-- working for `grace_days`) · expired · suspended (by a supervisor, with a reason).
-- Paid features work only in trial, active and grace. THE lock is private.pharmacy_has_paid_access.
-- Nothing is deleted when a subscription ends: data stays and comes back on renewal. The owner can
-- always read his own stock, batches, sales and team to export them (assert_export_*).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Settings and states
-- -----------------------------------------------------------------------------
alter table private.subscription_settings
  add column grace_days integer not null default 7 check (grace_days between 0 and 90);
-- New registrations start with no trial: they pay first. (trial_days = automatic trial of new sign-ups.)
update private.subscription_settings set trial_days = 0;

alter table private.subscriptions drop constraint subscriptions_plan_check;
alter table private.subscriptions add constraint subscriptions_plan_check check (plan in ('none', 'trial', 'paid'));
alter table private.subscriptions
  add column suspended_at timestamptz,
  add column suspended_reason text check (char_length(suspended_reason) <= 500),
  add column is_test boolean not null default false;     -- test pharmacy: never shown to citizens

-- A new pharmacy: an automatic trial if the setting says so, otherwise « none » (free sign-up).
create or replace function private.start_trial()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into private.subscriptions (pharmacy_id, plan, ends_at)
  select new.id, case when s.trial_days > 0 then 'trial' else 'none' end, now() + make_interval(days => s.trial_days)
  from private.subscription_settings s
  on conflict (pharmacy_id) do nothing;
  return null;
end;
$$;

create function private.subscription_state(p_plan text, p_ends_at timestamptz, p_suspended_at timestamptz)
returns text
language sql stable set search_path = ''
as $$
  select case
    when p_suspended_at is not null then 'suspended'
    when p_plan = 'none' then 'none'
    when p_ends_at > now() then case when p_plan = 'paid' then 'active' else 'trial' end
    when p_plan = 'paid' and p_ends_at + make_interval(days => (select grace_days from private.subscription_settings)) > now() then 'grace'
    else 'expired'
  end;
$$;

create function private.pharmacy_state(p_pharmacy_id uuid)
returns text
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    (select private.subscription_state(s.plan, s.ends_at, s.suspended_at)
     from private.subscriptions s where s.pharmacy_id = p_pharmacy_id),
    'none');
$$;

-- THE lock. The demo pharmacies are always open.
create function private.pharmacy_has_paid_access(p_pharmacy_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce((select p.is_demo from public.pharmacies p where p.id = p_pharmacy_id), false)
      or private.pharmacy_state(p_pharmacy_id) in ('trial', 'active', 'grace');
$$;

create function private.is_test_pharmacy(p_pharmacy_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$ select coalesce((select s.is_test from private.subscriptions s where s.pharmacy_id = p_pharmacy_id), false) $$;

-- Member of a pharmacy whose subscription allows paid features (no exception: used by RLS).
create function private.is_paid_member(p_pharmacy_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$ select private.is_member(p_pharmacy_id) and private.pharmacy_has_paid_access(p_pharmacy_id) $$;

-- Pharmacies whose stock is hidden from citizens: no paid access, or a test pharmacy.
-- (023: « the only place that decides it ».)
create or replace function private.offline_pharmacies()
returns setof uuid
language sql stable security definer set search_path = ''
as $$
  select p.id from public.pharmacies p
  where not private.pharmacy_has_paid_access(p.id) or private.is_test_pharmacy(p.id);
$$;

-- -----------------------------------------------------------------------------
-- 2. Guards used by the functions (they raise a clear error)
-- -----------------------------------------------------------------------------
-- Member (any role) of a pharmacy with paid access.
create function private.assert_paid_member(p_pharmacy_id uuid)
returns void
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  if not private.pharmacy_has_paid_access(p_pharmacy_id) then
    raise exception 'subscription_inactive';
  end if;
end;
$$;

-- Owner of a pharmacy with paid access.
create function private.assert_paid_owner(p_pharmacy_id uuid)
returns void
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if not private.pharmacy_has_paid_access(p_pharmacy_id) then
    raise exception 'subscription_inactive';
  end if;
end;
$$;

-- Owner or viewer (statistics, profit) of a pharmacy with paid access.
create function private.assert_paid_owner_data(p_pharmacy_id uuid)
returns void
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not private.can_see_owner_data(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if not private.pharmacy_has_paid_access(p_pharmacy_id) then
    raise exception 'subscription_inactive';
  end if;
end;
$$;

-- Export: the owner may always READ his own data (stock, batches, sales, team) to download a copy.
create function private.assert_export_member(p_pharmacy_id uuid)
returns void
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  if not private.pharmacy_has_paid_access(p_pharmacy_id) and not private.is_owner(p_pharmacy_id) then
    raise exception 'subscription_inactive';
  end if;
end;
$$;

create function private.assert_export_owner_data(p_pharmacy_id uuid)
returns void
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not private.can_see_owner_data(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if not private.pharmacy_has_paid_access(p_pharmacy_id) and not private.is_owner(p_pharmacy_id) then
    raise exception 'subscription_inactive';
  end if;
end;
$$;

-- The write guard of 037 now includes the lock.
create or replace function private.assert_can_write(p_pharmacy_id uuid)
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
  if not private.pharmacy_has_paid_access(p_pharmacy_id) then
    raise exception 'subscription_inactive';
  end if;
end;
$$;

grant execute on function private.is_test_pharmacy(uuid) to anon, authenticated;
revoke all on function private.subscription_state(text, timestamptz, timestamptz), private.pharmacy_state(uuid),
  private.pharmacy_has_paid_access(uuid), private.is_paid_member(uuid), private.assert_paid_member(uuid),
  private.assert_paid_owner(uuid), private.assert_paid_owner_data(uuid), private.assert_export_member(uuid),
  private.assert_export_owner_data(uuid) from public, anon, authenticated;
revoke all on function private.is_test_pharmacy(uuid) from public;
grant execute on function private.is_paid_member(uuid), private.pharmacy_has_paid_access(uuid) to authenticated;

-- -----------------------------------------------------------------------------
-- 3. The lock in the functions (text of the live definition, so nothing else changes)
-- -----------------------------------------------------------------------------
do $patch$
declare
  r record;
  v_def text;
  v_new text;
  v_rule record;
begin
  for v_rule in
    select * from (values
      -- (schema, function, old check, new guard)
      ('private', 'add_medicine', 'is_owner', 'assert_paid_owner'),
      ('private', 'adjust_stock', 'is_owner', 'assert_paid_owner'),
      ('private', 'get_join_code', 'is_owner', 'assert_paid_owner'),
      ('private', 'link_barcode', 'is_owner', 'assert_paid_owner'),
      ('private', 'remove_from_stock', 'is_owner', 'assert_paid_owner'),
      ('private', 'set_sale_price', 'is_owner', 'assert_paid_owner'),
      ('private', 'set_stock', 'is_owner', 'assert_paid_owner'),
      ('private', 'add_worker_by_email', 'is_owner', 'assert_paid_owner'),
      ('private', 'approve_member', 'is_owner', 'assert_paid_owner'),
      ('private', 'invite_by_phone', 'is_owner', 'assert_paid_owner'),
      ('private', 'reject_member', 'is_owner', 'assert_paid_owner'),
      ('private', 'set_member_role', 'is_owner', 'assert_paid_owner'),
      ('public', 'discard_batch', 'is_owner', 'assert_paid_owner'),
      ('public', 'get_import_layouts', 'is_owner', 'assert_paid_owner'),
      ('public', 'import_stock_batch', 'is_owner', 'assert_paid_owner'),
      ('public', 'last_stock_import', 'is_owner', 'assert_paid_owner'),
      ('public', 'match_import_rows', 'is_owner', 'assert_paid_owner'),
      ('public', 'save_import_layout', 'is_owner', 'assert_paid_owner'),
      ('public', 'similar_medicines', 'is_owner', 'assert_paid_owner'),
      ('public', 'start_stock_import', 'is_owner', 'assert_paid_owner'),
      ('public', 'undo_stock_import', 'is_owner', 'assert_paid_owner'),
      ('private', 'pharmacy_stats', 'can_see_owner_data', 'assert_paid_owner_data'),
      ('public', 'former_members', 'can_see_owner_data', 'assert_paid_owner_data'),
      ('private', 'pharmacy_sales', 'can_see_owner_data', 'assert_export_owner_data'),
      ('private', 'team_phones', 'can_see_owner_data', 'assert_export_owner_data'),
      ('public', 'expiring_batches', 'is_member', 'assert_paid_member'),
      ('public', 'find_pharmacy_medicine', 'is_member', 'assert_paid_member'),
      ('public', 'present_count', 'is_member', 'assert_paid_member'),
      ('public', 'pharmacy_catalog', 'is_member', 'assert_export_member'),
      ('public', 'stock_expiry_summary', 'is_member', 'assert_export_member'),
      ('public', 'medicine_batches', 'is_member', 'assert_export_member')
    ) as t(sch, fn, old_check, guard)
  loop
    for r in
      select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = v_rule.sch and p.proname = v_rule.fn
    loop
      v_def := pg_get_functiondef(r.oid);
      v_new := regexp_replace(v_def,
        'if not private\.' || v_rule.old_check || '\(([^)]*)\) then\s*raise exception ''not_(?:owner|member)'';\s*end if;',
        'perform private.' || v_rule.guard || '(\1);');
      if v_new = v_def then
        raise exception 'patch 038: %.% not changed', v_rule.sch, v_rule.fn;
      end if;
      execute v_new;
    end loop;
  end loop;

  -- The expiry reminders only go to pharmacies whose subscription allows them.
  v_def := pg_get_functiondef('private.queue_expiry_reminders()'::regprocedure);
  v_new := replace(v_def, 'where not p.is_demo and b.expires_on <= v_until',
                          'where not p.is_demo and private.pharmacy_has_paid_access(p.id) and b.expires_on <= v_until');
  if v_new = v_def then
    raise exception 'patch 038: queue_expiry_reminders not changed';
  end if;
  execute v_new;

  -- Opening hours: never those of a test pharmacy.
  v_def := pg_get_functiondef('public.get_pharmacy_hours(uuid)'::regprocedure);
  v_new := replace(v_def, 'where w.pharmacy_id = p_pharmacy_id',
                          'where w.pharmacy_id = p_pharmacy_id and not private.is_test_pharmacy(w.pharmacy_id)');
  if v_new = v_def then
    raise exception 'patch 038: get_pharmacy_hours not changed';
  end if;
  execute v_new;
  v_def := pg_get_functiondef('public.offline_pharmacy_hours()'::regprocedure);
  v_new := replace(v_def, 'where w.date between', 'where not private.is_test_pharmacy(w.pharmacy_id) and w.date between');
  if v_new = v_def then
    raise exception 'patch 038: offline_pharmacy_hours not changed';
  end if;
  execute v_new;
end
$patch$;

-- -----------------------------------------------------------------------------
-- 4. The lock in RLS (the owner keeps reading his own stock to export it)
-- -----------------------------------------------------------------------------
drop policy "inventory: members read" on public.inventory;
create policy "inventory: members read" on public.inventory for select to authenticated
  using (private.is_paid_member(pharmacy_id) or private.is_owner(pharmacy_id));

drop policy "availability: members read" on public.availability;
create policy "availability: members read" on public.availability for select to authenticated
  using (private.is_paid_member(pharmacy_id));

drop policy "reservations: own or pharmacy members read" on public.reservations;
create policy "reservations: own or pharmacy members read" on public.reservations for select to authenticated
  using (user_id = (select auth.uid()) or private.is_paid_member(pharmacy_id));

-- Attendance: own rows, or the owner's / viewer's view of the pharmacy while it has paid access.
drop policy "attendance: read own or as owner" on public.attendance;
create policy "attendance: read own or as owner" on public.attendance for select to authenticated
  using (user_id = (select auth.uid())
         or (private.can_see_owner_data(pharmacy_id) and private.pharmacy_has_paid_access(pharmacy_id)));

-- Test pharmacies are invisible to citizens (members and supervisors still see them).
drop policy "pharmacies: public read" on public.pharmacies;
create policy "pharmacies: public read" on public.pharmacies for select to anon, authenticated
  using (not private.is_test_pharmacy(id) or private.is_member(id) or private.is_admin());

drop policy "status: public read" on public.pharmacy_status;
create policy "status: public read" on public.pharmacy_status for select to anon, authenticated
  using (not private.is_test_pharmacy(pharmacy_id) or private.is_member(pharmacy_id) or private.is_admin());

grant execute on function private.is_member(uuid), private.is_admin() to anon, authenticated;

-- -----------------------------------------------------------------------------
-- 5. What the app reads about the subscription
-- -----------------------------------------------------------------------------
-- The amount is only given to the OWNER of that pharmacy; members and viewers get the state, never money.
create or replace function public.my_subscription(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  return (
    select jsonb_build_object(
      'status', private.subscription_status(s.plan, s.ends_at),
      'state', private.subscription_state(s.plan, s.ends_at, s.suspended_at),
      'has_access', private.pharmacy_has_paid_access(p_pharmacy_id),
      'ends_at', s.ends_at,
      'days_left', greatest(0, ceil(extract(epoch from s.ends_at - now()) / 86400))::integer,
      'grace_days', c.grace_days,
      'grace_days_left', case when private.subscription_state(s.plan, s.ends_at, s.suspended_at) = 'grace'
                              then greatest(0, ceil(extract(epoch from s.ends_at + make_interval(days => c.grace_days) - now()) / 86400))::integer end,
      'suspended_reason', case when private.is_owner(p_pharmacy_id) then s.suspended_reason end,
      'verified', private.pharmacy_verified(s.pharmacy_id),
      'price_mru', case when private.is_owner(p_pharmacy_id) then private.annual_price(p_pharmacy_id) end,
      'period_days', c.period_days,
      'reminder_days', to_jsonb(c.reminder_days), 'contact_whatsapp', c.contact_whatsapp)
    from private.subscriptions s cross join private.subscription_settings c
    where s.pharmacy_id = p_pharmacy_id);
end;
$$;

-- The account's pharmacies, now with the state of each (the switcher shows a lock where needed).
create or replace function private.my_pharmacies()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'pharmacy_id', p.id, 'name', p.name, 'quartier', p.quartier, 'role', m.role, 'status', m.status,
      'state', private.pharmacy_state(p.id), 'has_access', private.pharmacy_has_paid_access(p.id))
    order by (m.role = 'owner') desc, p.name, p.id), '[]'::jsonb)
  from public.pharmacy_members m
  join public.pharmacies p on p.id = m.pharmacy_id
  where m.user_id = (select auth.uid());
$$;
