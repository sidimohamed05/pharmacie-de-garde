-- =============================================================================
-- Dawaï — 090_login_guard
-- Brute force on password sign-in. The Edge Function password-login asks here before it checks a password.
-- Counted per (email, IP): failing on purpose from another address never locks the real user out.
-- 5 consecutive failures → 1 minute, 5 more → 5 minutes, then 15 minutes each time. Never permanent:
-- a success clears everything, and so does a day without any attempt. Each lock is written to the audit journal.
-- Run once, as a whole, after 089. Then supabase/tests/090_login_guard_test.sql.
-- =============================================================================

create table private.login_attempts (
  email text not null,
  ip text not null,
  failures integer not null default 0,
  level integer not null default 0,
  locked_until timestamptz,
  logged boolean not null default false,
  last_at timestamptz not null default now(),
  primary key (email, ip)
);
create index login_attempts_last_idx on private.login_attempts (last_at);
alter table private.login_attempts enable row level security;
revoke all on private.login_attempts from public, anon, authenticated;

-- Before the password is checked. The attempt is counted here, as a failure, so that requests sent
-- together cannot all pass under the limit. Returns the seconds still to wait (0: go on).
create function public.login_attempt_begin(p_email text, p_ip text)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_email text := left(lower(btrim(p_email)), 320);
  v_ip text := left(p_ip, 64);
  v_row private.login_attempts;
begin
  delete from private.login_attempts where last_at < now() - interval '24 hours';
  insert into private.login_attempts (email, ip) values (v_email, v_ip) on conflict do nothing;
  select * into v_row from private.login_attempts where email = v_email and ip = v_ip for update;

  if v_row.locked_until > now() then
    return ceil(extract(epoch from v_row.locked_until - now()))::integer;
  end if;
  if v_row.locked_until is not null then -- the wait is over: 5 new attempts, the next wait is longer
    v_row.failures := 0;
    v_row.locked_until := null;
    v_row.logged := false;
  end if;

  v_row.failures := v_row.failures + 1;
  if v_row.failures >= 5 then
    v_row.level := least(v_row.level + 1, 3);
    v_row.locked_until := now() + make_interval(mins => (array[1, 5, 15])[v_row.level]);
  end if;
  update private.login_attempts
  set failures = v_row.failures, level = v_row.level, locked_until = v_row.locked_until, logged = v_row.logged, last_at = now()
  where email = v_email and ip = v_ip;
  return 0;
end;
$$;

-- The password was wrong. Returns the seconds to wait if this failure closed the door (0 otherwise),
-- and writes that lock to the journal, once.
create function public.login_attempt_failed(p_email text, p_ip text)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_email text := left(lower(btrim(p_email)), 320);
  v_ip text := left(p_ip, 64);
  v_row private.login_attempts;
begin
  select * into v_row from private.login_attempts where email = v_email and ip = v_ip for update;
  if v_row.locked_until is null or v_row.locked_until <= now() then
    return 0;
  end if;
  if not v_row.logged then
    update private.login_attempts set logged = true where email = v_email and ip = v_ip;
    insert into private.admin_log (action, target, details)
    values ('login_locked', v_email, jsonb_build_object('ip', v_ip, 'minutes', (array[1, 5, 15])[v_row.level]));
  end if;
  return ceil(extract(epoch from v_row.locked_until - now()))::integer;
end;
$$;

-- The password was right: everything is forgotten.
create function public.login_attempt_succeeded(p_email text, p_ip text)
returns void
language sql security definer set search_path = ''
as $$
  delete from private.login_attempts where email = left(lower(btrim(p_email)), 320) and ip = left(p_ip, 64);
$$;

-- The password could not be checked (network, Auth busy…): the attempt does not count.
create function public.login_attempt_cancelled(p_email text, p_ip text)
returns void
language sql security definer set search_path = ''
as $$
  update private.login_attempts
  set failures = greatest(failures - 1, 0),
      level = case when failures = 5 and not logged then greatest(level - 1, 0) else level end,
      locked_until = case when failures = 5 and not logged then null else locked_until end
  where email = left(lower(btrim(p_email)), 320) and ip = left(p_ip, 64);
$$;

-- Only the Edge Function (service key). Open to anyone, these would let a stranger lock or unlock accounts.
revoke all on function public.login_attempt_begin(text, text), public.login_attempt_failed(text, text),
  public.login_attempt_succeeded(text, text), public.login_attempt_cancelled(text, text)
  from public, anon, authenticated;
grant execute on function public.login_attempt_begin(text, text), public.login_attempt_failed(text, text),
  public.login_attempt_succeeded(text, text), public.login_attempt_cancelled(text, text) to service_role;

notify pgrst, 'reload schema';
