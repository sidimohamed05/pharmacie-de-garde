-- =============================================================================
-- Dawaï — 023_subscriptions
-- A pharmacy has a subscription: a free trial when it is created, then paid periods added
-- with activation codes that a supervisor generates.
--   * No cron: only the end date is stored, the state is computed when it is read.
--   * When it has ended, the pharmacy stays visible (name, place, phone, open / on duty) but:
--       - its stock leaves the citizen search, the map and its own page (RLS on availability),
--       - new reservations are refused (the ones already made are finished normally),
--       - the "verified" badge disappears.
--     The pharmacist keeps every screen and every piece of data.
--   * Demo pharmacies have no subscription to pay: never offline, never verified.
--   * Activation code: random, shown once, only its hash is stored, bound to one pharmacy, used once,
--     limited in time, and wrong attempts are limited.
--   * private.admin_log: every action of a supervisor (who, what, when), registry (020) included.
-- Every number is in ONE place: the single row of private.subscription_settings. To change one:
--   update private.subscription_settings set trial_days = 60;
-- Run once, as a whole, after 022.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Settings
-- -----------------------------------------------------------------------------
create table private.subscription_settings (
  only_row boolean primary key default true check (only_row),
  price_mru numeric(12, 2) not null default 1000 check (price_mru >= 0),
  period_days integer not null default 30 check (period_days between 1 and 3660),
  trial_days integer not null default 90 check (trial_days between 0 and 3660),       -- new pharmacies
  reminder_days integer[] not null default '{7,3,1}',                                  -- before the end
  code_valid_days integer not null default 7 check (code_valid_days between 1 and 365),
  max_wrong_codes integer not null default 5 check (max_wrong_codes between 1 and 100),
  wrong_codes_window_minutes integer not null default 60 check (wrong_codes_window_minutes between 1 and 10080),
  contact_whatsapp text check (contact_whatsapp ~ '^\+222[0-9]{8}$')                   -- where to pay; null = not shown
);
insert into private.subscription_settings default values;

-- -----------------------------------------------------------------------------
-- 2. Tables (schema private: no client reads or writes them)
-- -----------------------------------------------------------------------------
create table private.subscriptions (
  pharmacy_id uuid primary key references public.pharmacies (id) on delete cascade,
  plan text not null default 'trial' check (plan in ('trial', 'paid')),
  ends_at timestamptz not null,
  verified_at timestamptz,        -- a supervisor checked that this pharmacy is real
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index subscriptions_ends_at_idx on private.subscriptions (ends_at);
create trigger subscriptions_set_updated_at
  before update on private.subscriptions
  for each row execute function private.set_updated_at();

create table private.activation_codes (
  number bigint generated always as identity primary key,    -- "code 12" in the lists: the code itself is never shown again
  pharmacy_id uuid references public.pharmacies (id) on delete set null,
  pharmacy_name text not null,
  code_hash text not null unique,
  days integer not null check (days > 0),
  price_mru numeric(12, 2) not null,
  created_at timestamptz not null default now(),
  created_by uuid references auth.users (id) on delete set null,
  expires_at timestamptz not null,
  used_at timestamptz,
  used_by uuid references auth.users (id) on delete set null,
  cancelled_at timestamptz        -- replaced by a newer code before being used
);
create index activation_codes_pharmacy_idx on private.activation_codes (pharmacy_id);
create index activation_codes_created_by_idx on private.activation_codes (created_by);
create index activation_codes_used_by_idx on private.activation_codes (used_by);

create table private.wrong_activation_codes (
  id bigint generated always as identity primary key,
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  tried_at timestamptz not null default now()
);
create index wrong_activation_codes_pharmacy_idx on private.wrong_activation_codes (pharmacy_id, tried_at);
create index wrong_activation_codes_user_idx on private.wrong_activation_codes (user_id, tried_at);

-- Names are copied: the journal stays readable after an account or a pharmacy is deleted.
create table private.admin_log (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  admin_id uuid,
  admin_name text,
  action text not null,
  pharmacy_id uuid,
  target text,
  details jsonb not null default '{}'
);
create index admin_log_at_idx on private.admin_log (at desc);

alter table private.subscription_settings enable row level security;
alter table private.subscriptions enable row level security;
alter table private.activation_codes enable row level security;
alter table private.wrong_activation_codes enable row level security;
alter table private.admin_log enable row level security;
revoke all on private.subscription_settings, private.subscriptions, private.activation_codes,
  private.wrong_activation_codes, private.admin_log from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 3. State of a subscription
-- -----------------------------------------------------------------------------
create function private.subscription_status(p_plan text, p_ends_at timestamptz)
returns text
language sql stable set search_path = ''
as $$
  select case when p_ends_at <= now() then 'expired' else p_plan end;
$$;

-- Pharmacies whose subscription has ended. The only place that decides it.
create function private.offline_pharmacies()
returns setof uuid
language sql stable security definer set search_path = ''
as $$
  select s.pharmacy_id
  from private.subscriptions s
  join public.pharmacies p on p.id = s.pharmacy_id
  where private.subscription_status(s.plan, s.ends_at) = 'expired' and not p.is_demo;
$$;

-- The badge: checked by a supervisor AND subscription running.
create function private.pharmacy_verified(p_pharmacy_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from private.subscriptions s
    join public.pharmacies p on p.id = s.pharmacy_id
    where s.pharmacy_id = p_pharmacy_id and s.verified_at is not null and not p.is_demo
      and private.subscription_status(s.plan, s.ends_at) <> 'expired');
$$;

-- Adds days: after the current end if it is running, from now if it has ended.
-- Used by the activation codes, and later by the automatic payment.
create function private.extend_subscription(p_pharmacy_id uuid, p_days integer)
returns timestamptz
language sql set search_path = ''
as $$
  update private.subscriptions
  set plan = 'paid', ends_at = greatest(ends_at, now()) + make_interval(days => p_days)
  where pharmacy_id = p_pharmacy_id
  returning ends_at;
$$;

create function private.start_trial()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into private.subscriptions (pharmacy_id, ends_at)
  select new.id, now() + make_interval(days => s.trial_days) from private.subscription_settings s
  on conflict (pharmacy_id) do nothing;
  return null;
end;
$$;
create trigger pharmacies_start_trial
  after insert on public.pharmacies
  for each row execute function private.start_trial();

-- Pharmacies that already exist get the whole trial, counted from today.
insert into private.subscriptions (pharmacy_id, ends_at)
select p.id, now() + make_interval(days => s.trial_days)
from public.pharmacies p cross join private.subscription_settings s;

-- -----------------------------------------------------------------------------
-- 4. What an ended subscription closes
-- -----------------------------------------------------------------------------
-- Stock levels: every public read of the table (and Realtime) goes through this policy.
drop policy "availability: public read" on public.availability;
create policy "availability: public read, subscription running" on public.availability
  for select to anon, authenticated
  using (pharmacy_id not in (select private.offline_pharmacies()));

-- Same answer as 013, without the pharmacies whose subscription has ended, plus the badge.
drop function public.get_medicine_availability(uuid);
create function public.get_medicine_availability(p_medicine_id uuid)
returns table (
  pharmacy_id uuid,
  name text,
  quartier text,
  address text,
  phone text,
  whatsapp text,
  lat double precision,
  lng double precision,
  maps_url text,
  is_demo boolean,
  on_duty_today boolean,
  level text,
  open_until timestamptz,
  verified boolean
)
language sql stable security definer set search_path = ''
as $$
  with now_local as (
    select (now() at time zone 'Africa/Nouakchott')::date as today
  )
  select
    p.id, p.name, p.quartier, p.address, p.phone, p.whatsapp, p.lat, p.lng, p.maps_url, p.is_demo,
    s.on_duty_today,
    a.level,
    (
      -- End of the shift running right now (a shift may end after midnight).
      select max(shift.ends_at)
      from public.work_schedule w
      cross join lateral (
        select
          (w.date + w.start_time) at time zone 'Africa/Nouakchott' as starts_at,
          (case when w.end_time > w.start_time then w.date + w.end_time
                else w.date + 1 + w.end_time end) at time zone 'Africa/Nouakchott' as ends_at
      ) shift
      where w.pharmacy_id = p.id
        and w.date between (select today from now_local) - 1 and (select today from now_local)
        and now() >= shift.starts_at
        and now() < shift.ends_at
    ) as open_until,
    private.pharmacy_verified(p.id)
  from public.availability a
  join public.pharmacies p on p.id = a.pharmacy_id
  join public.pharmacy_status s on s.pharmacy_id = a.pharmacy_id
  where a.medicine_id = p_medicine_id
    and a.level in ('available', 'low')
    and s.is_open
    and a.pharmacy_id not in (select private.offline_pharmacies())
  order by p.name;
$$;

-- Same as 021, "available" without the pharmacies whose subscription has ended.
create or replace function public.search_medicines(p_query text, p_limit integer default 8)
returns table (id uuid, name text, dci text, form text, available boolean, holder text, namesake boolean)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_query text := left(private.plain(p_query), 80);
  v_words text[];
  v_limit integer := least(greatest(coalesce(p_limit, 8), 1), 50);
begin
  if length(v_query) < 2 then
    return;
  end if;
  v_words := array(
    select '%' || replace(replace(replace(w, '\', '\\'), '%', '\%'), '_', '\_') || '%'
    from unnest(string_to_array(v_query, ' ')) with ordinality as x(w, i) where i <= 8);
  return query
    select m.id, m.name, m.dci, m.form, s.available, m.holder, private.has_namesake(m)
    from public.medicines m
    cross join lateral (select exists (select 1 from public.availability a where a.medicine_id = m.id and a.in_stock
                                             and a.pharmacy_id not in (select private.offline_pharmacies())) as available) s
    where m.verified and m.search_text like all (v_words)
    order by case when starts_with(m.search_text, v_query) then 0
                  when private.plain(m.name) like v_words[1] then 1 else 2 end,
             s.available desc, (m.registry_status is distinct from 'out') desc, m.name, m.form, m.id
    limit v_limit;
  if not found then
    return query
      select m.id, m.name, m.dci, m.form, s.available, m.holder, private.has_namesake(m)
      from public.medicines m
      cross join lateral (select extensions.word_similarity(v_query, private.plain(m.name)) as near) w
      cross join lateral (select exists (select 1 from public.availability a where a.medicine_id = m.id and a.in_stock
                                             and a.pharmacy_id not in (select private.offline_pharmacies())) as available) s
      where m.verified and w.near >= 0.4
      order by w.near desc, s.available desc, m.name, m.form, m.id
      limit v_limit;
  end if;
end;
$$;

-- create_reservation (014) is unchanged: the insert itself is refused.
create function private.refuse_offline_reservation()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.pharmacy_id in (select private.offline_pharmacies()) then
    raise exception 'reservations_unavailable';
  end if;
  return new;
end;
$$;
create trigger reservations_require_subscription
  before insert on public.reservations
  for each row execute function private.refuse_offline_reservation();

-- For the citizen screens: stock and reservations on or off, badge. Never a date or a price.
create function public.get_pharmacy_services()
returns table (pharmacy_id uuid, stock_online boolean, verified boolean)
language sql stable security definer set search_path = ''
as $$
  select p.id, p.id not in (select private.offline_pharmacies()), private.pharmacy_verified(p.id)
  from public.pharmacies p;
$$;

-- -----------------------------------------------------------------------------
-- 5. Pharmacist
-- -----------------------------------------------------------------------------
-- Active members. Errors: anonymous_not_allowed, not_member.
create function public.my_subscription(p_pharmacy_id uuid)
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
      'ends_at', s.ends_at,
      'days_left', greatest(0, ceil(extract(epoch from s.ends_at - now()) / 86400))::integer,
      'verified', private.pharmacy_verified(s.pharmacy_id),
      'price_mru', c.price_mru, 'period_days', c.period_days,
      'reminder_days', to_jsonb(c.reminder_days), 'contact_whatsapp', c.contact_whatsapp)
    from private.subscriptions s cross join private.subscription_settings c
    where s.pharmacy_id = p_pharmacy_id);
end;
$$;

create function private.activation_code_hash(p_pharmacy_id uuid, p_code text)
returns text
language sql immutable set search_path = ''
as $$
  select encode(sha256(convert_to(p_pharmacy_id::text || ':' || regexp_replace(upper(coalesce(p_code, '')), '[^0-9A-Z]', '', 'g'), 'UTF8')), 'hex');
$$;

-- Owner only. Errors: anonymous_not_allowed, not_owner.
-- A wrong code is an ANSWER, not an error: an exception would also undo the record of the attempt.
-- Returns {result: ok, ends_at, days} | {result: wrong_code, attempts_left} | {result: too_many_attempts, retry_at}
--       | {result: code_used | code_expired | code_cancelled}
create function public.redeem_activation_code(p_pharmacy_id uuid, p_code text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_settings private.subscription_settings;
  v_since timestamptz;
  v_wrong integer;
  v_first timestamptz;
  v_code private.activation_codes;
begin
  perform private.assert_not_anonymous();
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  select * into v_settings from private.subscription_settings;
  v_since := now() - make_interval(mins => v_settings.wrong_codes_window_minutes);
  -- One attempt at a time for a pharmacy: parallel calls cannot pass the limit.
  perform pg_advisory_xact_lock(hashtext('activation:' || p_pharmacy_id::text));

  select count(*), min(tried_at) into v_wrong, v_first
  from private.wrong_activation_codes
  where (pharmacy_id = p_pharmacy_id or user_id = v_uid) and tried_at > v_since;
  if v_wrong >= v_settings.max_wrong_codes then
    return jsonb_build_object('result', 'too_many_attempts',
      'retry_at', v_first + make_interval(mins => v_settings.wrong_codes_window_minutes));
  end if;

  select * into v_code from private.activation_codes
  where code_hash = private.activation_code_hash(p_pharmacy_id, p_code) and pharmacy_id = p_pharmacy_id
  for update;
  if not found then
    insert into private.wrong_activation_codes (pharmacy_id, user_id) values (p_pharmacy_id, v_uid);
    return jsonb_build_object('result', 'wrong_code', 'attempts_left', v_settings.max_wrong_codes - v_wrong - 1);
  end if;
  if v_code.used_at is not null then
    return jsonb_build_object('result', 'code_used');
  elsif v_code.cancelled_at is not null then
    return jsonb_build_object('result', 'code_cancelled');
  elsif v_code.expires_at <= now() then
    return jsonb_build_object('result', 'code_expired');
  end if;

  update private.activation_codes set used_at = now(), used_by = v_uid where number = v_code.number;
  return jsonb_build_object('result', 'ok', 'days', v_code.days,
    'ends_at', private.extend_subscription(p_pharmacy_id, v_code.days));
end;
$$;

-- -----------------------------------------------------------------------------
-- 6. Journal of the supervisors
-- -----------------------------------------------------------------------------
create function private.log_admin(p_action text, p_pharmacy_id uuid, p_target text, p_details jsonb default '{}')
returns void
language sql security definer set search_path = ''
as $$
  insert into private.admin_log (admin_id, admin_name, action, pharmacy_id, target, details)
  values ((select auth.uid()),
          (select coalesce(nullif(full_name, ''), email) from public.profiles where id = (select auth.uid())), -- null: SQL Editor
          p_action, p_pharmacy_id, p_target, coalesce(p_details, '{}'));
$$;

-- Registry (020, 021): the functions are unchanged, triggers write the journal.
create function private.log_registry()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_table_name = 'registry_releases' then
    perform private.log_admin(case tg_op when 'INSERT' then 'registry_uploaded' when 'DELETE' then 'registry_deleted' else 'registry_applied' end,
      null, case when tg_op = 'DELETE' then old.name else new.name end);
  elsif tg_table_name = 'registry_lines' then
    perform private.log_admin('registry_line', null, new.name, jsonb_build_object('line', new.n, 'decision', new.decision));
  else
    perform private.log_admin('registry_medicine', null, (select name from public.medicines where id = new.medicine_id),
      jsonb_build_object('line', new.line_n, 'decision', new.decision));
  end if;
  return null;
end;
$$;
create trigger registry_releases_log
  after insert or delete or update of applied_at on public.registry_releases
  for each row execute function private.log_registry();
create trigger registry_lines_log
  after update of decision on private.registry_lines
  for each row when (old.decision is distinct from new.decision and new.reason is distinct from 'name_taken')
  execute function private.log_registry();
create trigger registry_orphans_log
  after update of decision on private.registry_orphans
  for each row when (old.decision is distinct from new.decision)
  execute function private.log_registry();

-- -----------------------------------------------------------------------------
-- 7. Supervisor. Errors: anonymous_not_allowed, not_admin, pharmacy_not_found, demo_pharmacy.
-- -----------------------------------------------------------------------------
-- 12 characters of 31 (about 59 bits), from the strong random source of gen_random_uuid.
create function private.new_activation_code()
returns text
language sql volatile set search_path = ''
as $$
  select string_agg(substr('23456789ABCDEFGHJKMNPQRSTUVWXYZ', 1 + get_byte(r.bytes, i) % 31, 1) || case when i in (3, 7) then '-' else '' end, '' order by i)
  from (select sha256(uuid_send(gen_random_uuid()) || uuid_send(gen_random_uuid())) as bytes) r, generate_series(0, 11) i;
$$;

-- Every real pharmacy, the ones that end first at the top.
create function public.admin_subscriptions()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  return jsonb_build_object(
    'settings', (select jsonb_build_object('price_mru', c.price_mru, 'period_days', c.period_days, 'trial_days', c.trial_days,
                                           'code_valid_days', c.code_valid_days) from private.subscription_settings c),
    'pharmacies', coalesce((
      select jsonb_agg(jsonb_build_object(
        'pharmacy_id', p.id, 'name', p.name, 'quartier', p.quartier, 'phone', p.phone, 'owner_name', o.full_name, 'owner_email', o.email,
        'status', private.subscription_status(s.plan, s.ends_at), 'ends_at', s.ends_at,
        'days_left', greatest(0, ceil(extract(epoch from s.ends_at - now()) / 86400))::integer,
        'verified_at', s.verified_at,
        'waiting_code', (select jsonb_build_object('number', a.number, 'expires_at', a.expires_at) from private.activation_codes a
                         where a.pharmacy_id = p.id and a.used_at is null and a.cancelled_at is null and a.expires_at > now()))
        order by s.ends_at, p.name)
      from public.pharmacies p
      join private.subscriptions s on s.pharmacy_id = p.id
      left join public.profiles o on o.id = p.owner_id
      where not p.is_demo), '[]'::jsonb));
end;
$$;

-- The pharmacy a supervisor acts on.
create function private.admin_pharmacy(p_pharmacy_id uuid)
returns public.pharmacies
language plpgsql security definer set search_path = ''
as $$
declare
  v_pharmacy public.pharmacies;
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  select * into v_pharmacy from public.pharmacies where id = p_pharmacy_id;
  if not found then
    raise exception 'pharmacy_not_found';
  end if;
  if v_pharmacy.is_demo then
    raise exception 'demo_pharmacy';
  end if;
  return v_pharmacy;
end;
$$;

-- Returns the code in clear: the only time it is readable. The unused code of the pharmacy, if any, is cancelled.
create function public.create_activation_code(p_pharmacy_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_pharmacy public.pharmacies;
  v_code text := private.new_activation_code();
  v_row private.activation_codes;
begin
  perform private.assert_not_anonymous();
  v_pharmacy := private.admin_pharmacy(p_pharmacy_id);
  perform pg_advisory_xact_lock(hashtext('activation:' || p_pharmacy_id::text));
  update private.activation_codes set cancelled_at = now()
  where pharmacy_id = p_pharmacy_id and used_at is null and cancelled_at is null and expires_at > now();
  insert into private.activation_codes (pharmacy_id, pharmacy_name, code_hash, days, price_mru, created_by, expires_at)
  select p_pharmacy_id, v_pharmacy.name, private.activation_code_hash(p_pharmacy_id, v_code), s.period_days, s.price_mru,
         (select auth.uid()), now() + make_interval(days => s.code_valid_days)
  from private.subscription_settings s
  returning * into v_row;
  perform private.log_admin('code_created', p_pharmacy_id, v_pharmacy.name,
    jsonb_build_object('number', v_row.number, 'days', v_row.days, 'price_mru', v_row.price_mru));
  return jsonb_build_object('number', v_row.number, 'code', v_code, 'days', v_row.days, 'price_mru', v_row.price_mru, 'expires_at', v_row.expires_at);
end;
$$;

create function public.set_pharmacy_verified(p_pharmacy_id uuid, p_verified boolean)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_pharmacy public.pharmacies;
begin
  perform private.assert_not_anonymous();
  v_pharmacy := private.admin_pharmacy(p_pharmacy_id);
  update private.subscriptions set verified_at = case when p_verified then now() end
  where pharmacy_id = p_pharmacy_id and (verified_at is not null) is distinct from coalesce(p_verified, false);
  if found then
    perform private.log_admin(case when p_verified then 'pharmacy_verified' else 'pharmacy_unverified' end, p_pharmacy_id, v_pharmacy.name);
  end if;
end;
$$;

-- The last codes, newest first. Never the code itself.
create function public.admin_activation_codes(p_limit integer default 50, p_offset integer default 0)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  return coalesce((
    select jsonb_agg(to_jsonb(x) order by x.number desc) from (
      select a.number, a.pharmacy_name, a.days, a.price_mru, a.created_at, a.expires_at, a.used_at,
             coalesce(nullif(c.full_name, ''), c.email) as created_by, coalesce(nullif(u.full_name, ''), u.email) as used_by,
             case when a.used_at is not null then 'used' when a.cancelled_at is not null then 'cancelled'
                  when a.expires_at <= now() then 'expired' else 'waiting' end as status
      from private.activation_codes a
      left join public.profiles c on c.id = a.created_by
      left join public.profiles u on u.id = a.used_by
      order by a.number desc
      limit least(greatest(coalesce(p_limit, 50), 1), 200) offset greatest(coalesce(p_offset, 0), 0)) x), '[]'::jsonb);
end;
$$;

create function public.admin_journal(p_limit integer default 50, p_offset integer default 0)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  return coalesce((
    select jsonb_agg(to_jsonb(x) order by x.id desc) from (
      select l.id, l.at, l.admin_name, l.action, l.target, l.details
      from private.admin_log l
      order by l.id desc
      limit least(greatest(coalesce(p_limit, 50), 1), 200) offset greatest(coalesce(p_offset, 0), 0)) x), '[]'::jsonb);
end;
$$;

-- -----------------------------------------------------------------------------
-- 8. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.subscription_status(text, timestamptz), private.offline_pharmacies(), private.pharmacy_verified(uuid),
  private.extend_subscription(uuid, integer), private.start_trial(), private.refuse_offline_reservation(),
  private.activation_code_hash(uuid, text), private.log_admin(text, uuid, text, jsonb), private.log_registry(),
  private.new_activation_code(), private.admin_pharmacy(uuid) from public, anon, authenticated;
-- Used inside the policy of availability, so the reader must be able to run it.
grant execute on function private.offline_pharmacies() to anon, authenticated;

revoke all on function public.get_medicine_availability(uuid), public.search_medicines(text, integer), public.get_pharmacy_services(),
  public.my_subscription(uuid), public.redeem_activation_code(uuid, text), public.admin_subscriptions(),
  public.create_activation_code(uuid), public.set_pharmacy_verified(uuid, boolean),
  public.admin_activation_codes(integer, integer), public.admin_journal(integer, integer) from public, anon, authenticated;
grant execute on function public.get_medicine_availability(uuid), public.search_medicines(text, integer),
  public.get_pharmacy_services() to anon, authenticated;
grant execute on function public.my_subscription(uuid), public.redeem_activation_code(uuid, text), public.admin_subscriptions(),
  public.create_activation_code(uuid), public.set_pharmacy_verified(uuid, boolean),
  public.admin_activation_codes(integer, integer), public.admin_journal(integer, integer) to authenticated;

notify pgrst, 'reload schema';
