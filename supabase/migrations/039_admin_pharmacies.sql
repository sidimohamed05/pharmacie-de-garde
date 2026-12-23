-- =============================================================================
-- Dawaï — 039_admin_pharmacies
-- Supervisor tools: every pharmacy that registered, filters, trial / manual subscription / suspension,
-- the account page, the dashboard, the « test pharmacy » flag. Every action goes in the journal with its reason.
-- Run once, as a whole, after 038. Then supabase/tests/039_admin_pharmacies_test.sql.
--
-- A supervisor is added by hand only (supabase/manual/make_admin.sql → private.admins): there is no way
-- to become one from the app. He sees every pharmacy WITHOUT being a member of it.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. The list: every pharmacy (and the sign-ups that never created one)
-- -----------------------------------------------------------------------------
create function private.admin_pharmacies(p_search text default null, p_filter text default 'all',
                                         p_limit integer default 50, p_offset integer default 0)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_filter text := coalesce(p_filter, 'all');
  v_search text := nullif(trim(coalesce(p_search, '')), '');
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 200);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_total integer;
  v_rows jsonb;
begin
  perform private.assert_admin();
  if v_filter not in ('all', 'none', 'trial', 'active', 'expiring', 'grace', 'expired', 'suspended', 'test', 'incomplete') then
    raise exception 'invalid_filter';
  end if;

  if v_filter = 'incomplete' then
    -- Accounts that signed up as a pharmacy owner and never finished creating the pharmacy.
    select count(*) into v_total
    from auth.users u
    where u.raw_user_meta_data ->> 'signup_role' = 'owner' and not coalesce(u.is_anonymous, false)
      and not exists (select 1 from public.pharmacy_members m where m.user_id = u.id)
      and (v_search is null or u.email ilike '%' || v_search || '%' or u.raw_user_meta_data -> 'pharmacy' ->> 'name' ilike '%' || v_search || '%');
    select coalesce(jsonb_agg(x.item order by x.created_at desc), '[]'::jsonb) into v_rows
    from (
      select u.created_at,
             jsonb_build_object('user_id', u.id, 'state', 'incomplete',
               'name', u.raw_user_meta_data -> 'pharmacy' ->> 'name',
               'quartier', u.raw_user_meta_data -> 'pharmacy' ->> 'quartier',
               'owner_name', u.raw_user_meta_data ->> 'full_name', 'owner_email', u.email,
               'owner_phone', coalesce(pr.phone, case when u.raw_user_meta_data -> 'pharmacy' ->> 'phone' ~ '^[0-9]{8}$'
                                                       then '+222' || (u.raw_user_meta_data -> 'pharmacy' ->> 'phone') end),
               'created_at', u.created_at) as item
      from auth.users u
      left join public.profiles pr on pr.id = u.id
      where u.raw_user_meta_data ->> 'signup_role' = 'owner' and not coalesce(u.is_anonymous, false)
        and not exists (select 1 from public.pharmacy_members m where m.user_id = u.id)
        and (v_search is null or u.email ilike '%' || v_search || '%' or u.raw_user_meta_data -> 'pharmacy' ->> 'name' ilike '%' || v_search || '%')
      order by u.created_at desc
      limit v_limit offset v_offset) x;
    return jsonb_build_object('total', v_total, 'rows', v_rows);
  end if;

  with base as (
    select p.id, p.name, p.quartier, p.created_at, p.owner_id,
           s.plan, s.ends_at, s.suspended_at, s.suspended_reason, s.is_test, s.verified_at,
           private.subscription_state(s.plan, s.ends_at, s.suspended_at) as state,
           o.full_name as owner_name, o.email as owner_email, o.phone as owner_phone
    from public.pharmacies p
    left join private.subscriptions s on s.pharmacy_id = p.id
    left join public.profiles o on o.id = p.owner_id
    where not p.is_demo
      and (v_search is null or p.name ilike '%' || v_search || '%' or p.quartier ilike '%' || v_search || '%'
           or o.full_name ilike '%' || v_search || '%' or o.email ilike '%' || v_search || '%'
           or o.phone ilike '%' || v_search || '%' or p.phone ilike '%' || v_search || '%')
  ), filtered as (
    select * from base b
    where case v_filter
      when 'all' then true
      when 'none' then coalesce(b.state, 'none') = 'none'
      when 'trial' then b.state = 'trial'
      when 'active' then b.state = 'active'
      when 'expiring' then b.state in ('trial', 'active') and b.ends_at <= now() + interval '30 days'
      when 'grace' then b.state = 'grace'
      when 'expired' then b.state = 'expired'
      when 'suspended' then b.state = 'suspended'
      when 'test' then coalesce(b.is_test, false)
    end
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'pharmacy_id', f.id, 'name', f.name, 'quartier', f.quartier, 'created_at', f.created_at,
           'owner_id', f.owner_id, 'owner_name', f.owner_name, 'owner_email', f.owner_email, 'owner_phone', f.owner_phone,
           'state', coalesce(f.state, 'none'), 'ends_at', f.ends_at,
           'days_left', case when f.ends_at is not null then greatest(0, ceil(extract(epoch from f.ends_at - now()) / 86400))::integer end,
           'suspended_reason', f.suspended_reason, 'is_test', coalesce(f.is_test, false), 'verified', f.verified_at is not null,
           'special_price_mru', (select pp.annual_price_mru from private.pharmacy_prices pp where pp.pharmacy_id = f.id),
           'members', (select coalesce(jsonb_agg(jsonb_build_object('user_id', m.user_id, 'name', coalesce(nullif(mp.full_name, ''), mp.email),
                                                                     'role', m.role, 'status', m.status) order by m.role, mp.full_name), '[]'::jsonb)
                       from public.pharmacy_members m join public.profiles mp on mp.id = m.user_id where m.pharmacy_id = f.id))
           order by f.created_at desc), '[]'::jsonb)
  into v_rows
  from (select * from filtered order by created_at desc limit v_limit offset v_offset) f;
  -- the count must cover the whole filter, not one page
  select count(*) into v_total
  from public.pharmacies p
  left join private.subscriptions s on s.pharmacy_id = p.id
  left join public.profiles o on o.id = p.owner_id
  where not p.is_demo
    and (v_search is null or p.name ilike '%' || v_search || '%' or p.quartier ilike '%' || v_search || '%'
         or o.full_name ilike '%' || v_search || '%' or o.email ilike '%' || v_search || '%'
         or o.phone ilike '%' || v_search || '%' or p.phone ilike '%' || v_search || '%')
    and case v_filter
      when 'all' then true
      when 'none' then coalesce(private.subscription_state(s.plan, s.ends_at, s.suspended_at), 'none') = 'none'
      when 'trial' then private.subscription_state(s.plan, s.ends_at, s.suspended_at) = 'trial'
      when 'active' then private.subscription_state(s.plan, s.ends_at, s.suspended_at) = 'active'
      when 'expiring' then private.subscription_state(s.plan, s.ends_at, s.suspended_at) in ('trial', 'active') and s.ends_at <= now() + interval '30 days'
      when 'grace' then private.subscription_state(s.plan, s.ends_at, s.suspended_at) = 'grace'
      when 'expired' then private.subscription_state(s.plan, s.ends_at, s.suspended_at) = 'expired'
      when 'suspended' then private.subscription_state(s.plan, s.ends_at, s.suspended_at) = 'suspended'
      when 'test' then coalesce(s.is_test, false)
    end;
  return jsonb_build_object('total', v_total, 'rows', v_rows);
end;
$$;

create function public.admin_pharmacies(p_search text default null, p_filter text default 'all',
                                        p_limit integer default 50, p_offset integer default 0)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.admin_pharmacies(p_search, p_filter, p_limit, p_offset);
end;
$$;

-- -----------------------------------------------------------------------------
-- 2. Actions (each one in the supervisor's journal, with its reason)
-- -----------------------------------------------------------------------------
create function private.admin_clean_reason(p_reason text, p_required boolean)
returns text
language plpgsql immutable set search_path = ''
as $$
declare
  v_reason text := nullif(trim(coalesce(p_reason, '')), '');
begin
  if v_reason is null and p_required then
    raise exception 'reason_required';
  end if;
  if v_reason is not null and char_length(v_reason) > 500 then
    raise exception 'reason_too_long';
  end if;
  return v_reason;
end;
$$;

-- Gives (or restarts) a free trial of p_days days.
create function private.admin_grant_trial(p_pharmacy_id uuid, p_days integer, p_reason text)
returns timestamptz
language plpgsql security definer set search_path = ''
as $$
declare
  v_pharmacy public.pharmacies;
  v_reason text := private.admin_clean_reason(p_reason, false);
  v_state text;
  v_ends timestamptz;
begin
  perform private.assert_admin();
  v_pharmacy := private.admin_pharmacy(p_pharmacy_id);
  if p_days is null or p_days not between 1 and 3660 then
    raise exception 'invalid_days';
  end if;
  v_state := private.pharmacy_state(p_pharmacy_id);
  if v_state = 'active' then
    raise exception 'already_active';
  end if;
  insert into private.subscriptions (pharmacy_id, plan, ends_at) values (p_pharmacy_id, 'trial', now() + make_interval(days => p_days))
  on conflict (pharmacy_id) do update set plan = 'trial', ends_at = excluded.ends_at, suspended_at = null, suspended_reason = null
  returning ends_at into v_ends;
  perform private.log_admin('grant_trial', p_pharmacy_id, v_pharmacy.name,
    jsonb_build_object('days', p_days, 'ends_at', v_ends, 'before', v_state, 'reason', v_reason));
  return v_ends;
end;
$$;

-- Manual annual subscription: from a start date, for one year (cash, a payment outside the app…).
create function private.admin_activate(p_pharmacy_id uuid, p_start date, p_reason text)
returns timestamptz
language plpgsql security definer set search_path = ''
as $$
declare
  v_pharmacy public.pharmacies;
  v_reason text := private.admin_clean_reason(p_reason, false);
  v_state text;
  v_ends timestamptz;
begin
  perform private.assert_admin();
  v_pharmacy := private.admin_pharmacy(p_pharmacy_id);
  if p_start is null or p_start < date '2024-01-01' or p_start > private.today_nkc() + 366 then
    raise exception 'invalid_date';
  end if;
  v_state := private.pharmacy_state(p_pharmacy_id);
  v_ends := ((p_start::timestamp + interval '1 year') at time zone 'Africa/Nouakchott');
  insert into private.subscriptions (pharmacy_id, plan, ends_at) values (p_pharmacy_id, 'paid', v_ends)
  on conflict (pharmacy_id) do update set plan = 'paid', ends_at = excluded.ends_at, suspended_at = null, suspended_reason = null;
  perform private.log_admin('activate_subscription', p_pharmacy_id, v_pharmacy.name,
    jsonb_build_object('start', p_start, 'ends_at', v_ends, 'before', v_state, 'reason', v_reason));
  return v_ends;
end;
$$;

-- Suspends: the paid features stop at once, nothing is deleted. The reason is shown to the owner.
create function private.admin_suspend(p_pharmacy_id uuid, p_reason text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_pharmacy public.pharmacies;
  v_reason text := private.admin_clean_reason(p_reason, true);
begin
  perform private.assert_admin();
  v_pharmacy := private.admin_pharmacy(p_pharmacy_id);
  insert into private.subscriptions (pharmacy_id, plan, ends_at, suspended_at, suspended_reason)
  values (p_pharmacy_id, 'none', now(), now(), v_reason)
  on conflict (pharmacy_id) do update set suspended_at = now(), suspended_reason = excluded.suspended_reason;
  perform private.log_admin('suspend', p_pharmacy_id, v_pharmacy.name, jsonb_build_object('reason', v_reason));
end;
$$;

create function private.admin_unsuspend(p_pharmacy_id uuid, p_reason text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_pharmacy public.pharmacies;
  v_reason text := private.admin_clean_reason(p_reason, false);
begin
  perform private.assert_admin();
  v_pharmacy := private.admin_pharmacy(p_pharmacy_id);
  update private.subscriptions set suspended_at = null, suspended_reason = null
  where pharmacy_id = p_pharmacy_id and suspended_at is not null;
  if not found then
    raise exception 'not_suspended';
  end if;
  perform private.log_admin('unsuspend', p_pharmacy_id, v_pharmacy.name, jsonb_build_object('reason', v_reason));
end;
$$;

-- Test pharmacy: never shown to citizens, left out of the statistics.
create function private.admin_set_test(p_pharmacy_id uuid, p_is_test boolean, p_reason text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_pharmacy public.pharmacies;
  v_reason text := private.admin_clean_reason(p_reason, false);
begin
  perform private.assert_admin();
  v_pharmacy := private.admin_pharmacy(p_pharmacy_id);
  if p_is_test is null then
    raise exception 'invalid_input';
  end if;
  insert into private.subscriptions (pharmacy_id, plan, ends_at, is_test) values (p_pharmacy_id, 'none', now(), p_is_test)
  on conflict (pharmacy_id) do update set is_test = excluded.is_test;
  perform private.log_admin('set_test', p_pharmacy_id, v_pharmacy.name, jsonb_build_object('is_test', p_is_test, 'reason', v_reason));
end;
$$;

create function public.admin_grant_trial(p_pharmacy_id uuid, p_days integer, p_reason text default null)
returns timestamptz
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.admin_grant_trial(p_pharmacy_id, p_days, p_reason);
end;
$$;

create function public.admin_activate(p_pharmacy_id uuid, p_start date, p_reason text default null)
returns timestamptz
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.admin_activate(p_pharmacy_id, p_start, p_reason);
end;
$$;

create function public.admin_suspend(p_pharmacy_id uuid, p_reason text)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.admin_suspend(p_pharmacy_id, p_reason);
end;
$$;

create function public.admin_unsuspend(p_pharmacy_id uuid, p_reason text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.admin_unsuspend(p_pharmacy_id, p_reason);
end;
$$;

create function public.admin_set_test(p_pharmacy_id uuid, p_is_test boolean, p_reason text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.admin_set_test(p_pharmacy_id, p_is_test, p_reason);
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. One account: all its pharmacies and its role in each
-- -----------------------------------------------------------------------------
create function private.admin_account(p_user_id uuid)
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
      'pharmacies', coalesce((
        select jsonb_agg(jsonb_build_object(
          'pharmacy_id', p.id, 'name', p.name, 'quartier', p.quartier, 'role', m.role, 'status', m.status,
          'state', coalesce(private.subscription_state(s.plan, s.ends_at, s.suspended_at), 'none'),
          'ends_at', s.ends_at, 'is_test', coalesce(s.is_test, false)) order by (m.role = 'owner') desc, p.name)
        from public.pharmacy_members m
        join public.pharmacies p on p.id = m.pharmacy_id
        left join private.subscriptions s on s.pharmacy_id = p.id
        where m.user_id = pr.id and not p.is_demo), '[]'::jsonb))
    from public.profiles pr where pr.id = p_user_id);
end;
$$;

create function public.admin_account(p_user_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.admin_account(p_user_id);
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. Dashboard (test and demo pharmacies are left out of every figure)
-- -----------------------------------------------------------------------------
create function private.admin_dashboard()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_month date := date_trunc('month', private.today_nkc())::date;
begin
  perform private.assert_admin();
  return (
    with base as (
      select p.id, p.name, p.quartier, p.created_at, p.phone, p.whatsapp, o.full_name as owner_name, o.phone as owner_phone,
             s.ends_at, private.subscription_state(s.plan, s.ends_at, s.suspended_at) as state
      from public.pharmacies p
      left join private.subscriptions s on s.pharmacy_id = p.id
      left join public.profiles o on o.id = p.owner_id
      where not p.is_demo and not coalesce(s.is_test, false)
    )
    select jsonb_build_object(
      'total', (select count(*) from base),
      'counts', jsonb_build_object(
        'none', (select count(*) from base where coalesce(state, 'none') = 'none'),
        'trial', (select count(*) from base where state = 'trial'),
        'active', (select count(*) from base where state = 'active'),
        'grace', (select count(*) from base where state = 'grace'),
        'expired', (select count(*) from base where state = 'expired'),
        'suspended', (select count(*) from base where state = 'suspended')),
      'new_this_month', (select count(*) from base where (created_at at time zone 'Africa/Nouakchott')::date >= v_month),
      'incomplete_signups', (select count(*) from auth.users u
                             where u.raw_user_meta_data ->> 'signup_role' = 'owner' and not coalesce(u.is_anonymous, false)
                               and not exists (select 1 from public.pharmacy_members m where m.user_id = u.id)),
      'expiring', coalesce((
        select jsonb_agg(jsonb_build_object(
          'pharmacy_id', b.id, 'name', b.name, 'quartier', b.quartier, 'state', b.state, 'ends_at', b.ends_at,
          'days_left', greatest(0, ceil(extract(epoch from b.ends_at - now()) / 86400))::integer,
          'owner_name', b.owner_name, 'owner_phone', b.owner_phone, 'whatsapp', coalesce(b.whatsapp, b.owner_phone, b.phone))
          order by b.ends_at, b.name)
        from base b where b.state in ('trial', 'active') and b.ends_at <= now() + interval '30 days'), '[]'::jsonb),
      'pending_payments', (select count(*) from private.payment_requests r join base b on b.id = r.pharmacy_id where r.status = 'pending'),
      'pending_list', coalesce((
        select jsonb_agg(jsonb_build_object('id', r.id, 'pharmacy_id', r.pharmacy_id, 'pharmacy_name', b.name,
                                            'amount_mru', r.amount_mru, 'months', r.months, 'method', r.method, 'created_at', r.created_at)
                         order by r.created_at)
        from private.payment_requests r join base b on b.id = r.pharmacy_id where r.status = 'pending'), '[]'::jsonb)));
end;
$$;

create function public.admin_dashboard()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.admin_dashboard();
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.admin_pharmacies(text, text, integer, integer), private.admin_clean_reason(text, boolean),
  private.admin_grant_trial(uuid, integer, text), private.admin_activate(uuid, date, text), private.admin_suspend(uuid, text),
  private.admin_unsuspend(uuid, text), private.admin_set_test(uuid, boolean, text), private.admin_account(uuid),
  private.admin_dashboard() from public, anon, authenticated;
revoke all on function public.admin_pharmacies(text, text, integer, integer), public.admin_grant_trial(uuid, integer, text),
  public.admin_activate(uuid, date, text), public.admin_suspend(uuid, text), public.admin_unsuspend(uuid, text),
  public.admin_set_test(uuid, boolean, text), public.admin_account(uuid), public.admin_dashboard() from public, anon;
grant execute on function public.admin_pharmacies(text, text, integer, integer), public.admin_grant_trial(uuid, integer, text),
  public.admin_activate(uuid, date, text), public.admin_suspend(uuid, text), public.admin_unsuspend(uuid, text),
  public.admin_set_test(uuid, boolean, text), public.admin_account(uuid), public.admin_dashboard() to authenticated;
