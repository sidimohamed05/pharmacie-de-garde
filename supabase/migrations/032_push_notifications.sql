-- =============================================================================
-- Dawaï — 032_push_notifications
-- Notifications on the Android app (Firebase Cloud Messaging), prepared on the database side:
--   * private.push_tokens: the devices of each account (pharmacist, or anonymous citizen who reserved).
--     Written only by register_push_token / unregister_push_token; never readable by a client.
--   * public.push_outbox: one row per notification to send. In schema public only so that a Database
--     Webhook (dashboard) can call the Edge Function send-push on each insert; RLS on, no policy,
--     no privilege for anon / authenticated: clients can neither read nor write it.
--   * What is queued (only for accounts that have a device):
--       - new reservation        -> every ACTIVE member of the pharmacy (owner and workers; the simplest:
--                                   whoever is on duty, the phone that rings is answered),
--       - reservation accepted / rejected -> the citizen who made it,
--       - subscription ends in 3 days     -> the owner (private.queue_subscription_reminders, once a day
--                                   with pg_cron, see docs/PUSH.md; once per end date).
--   * send-push (service role only) takes a batch with push_claim, sends, and reports with push_done.
--     The texts (ar / fr / en, language of each device) are written by the function, not here.
-- Run once, as a whole, after 031.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Tables
-- -----------------------------------------------------------------------------
create table private.push_tokens (
  token text primary key check (char_length(token) between 20 and 4096),
  user_id uuid not null references auth.users (id) on delete cascade,
  platform text not null default 'android' check (platform in ('android')),
  lang text not null default 'ar' check (lang in ('ar', 'fr', 'en')),
  created_at timestamptz not null default now(),
  seen_at timestamptz not null default now()
);
alter table private.push_tokens enable row level security;
revoke all on private.push_tokens from public, anon, authenticated;
create index push_tokens_user_idx on private.push_tokens (user_id, seen_at desc);

create table public.push_outbox (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  kind text not null check (kind in ('reservation_new', 'reservation_accepted', 'reservation_rejected', 'subscription_ending')),
  args jsonb not null default '{}',
  created_at timestamptz not null default now(),
  claimed_at timestamptz,
  sent_at timestamptz,
  attempts integer not null default 0,
  last_error text
);
alter table public.push_outbox enable row level security;
revoke all on public.push_outbox from public, anon, authenticated;
create index push_outbox_waiting_idx on public.push_outbox (id) where sent_at is null;

-- Reminders already queued: one per pharmacy and end date.
create table private.push_reminders (
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  ends_at timestamptz not null,
  queued_at timestamptz not null default now(),
  primary key (pharmacy_id, ends_at)
);
alter table private.push_reminders enable row level security;
revoke all on private.push_reminders from public, anon, authenticated;

create function private.push_tokens_per_user()
returns integer
language sql immutable set search_path = ''
as $$ select 5 $$;

-- -----------------------------------------------------------------------------
-- 2. Devices (any signed-in account, anonymous citizens included: they are told when the pharmacy answers)
-- -----------------------------------------------------------------------------
create function public.register_push_token(p_token text, p_lang text default 'ar')
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
  v_token text := btrim(coalesce(p_token, ''));
begin
  if v_user is null then
    raise exception 'not_authenticated';
  end if;
  if char_length(v_token) not between 20 and 4096 or v_token ~ '\s' then
    raise exception 'invalid_token';
  end if;
  -- A device belongs to the last account that signed in on it.
  insert into private.push_tokens (token, user_id, lang)
  values (v_token, v_user, case when p_lang in ('ar', 'fr', 'en') then p_lang else 'ar' end)
  on conflict (token) do update set user_id = excluded.user_id, lang = excluded.lang, seen_at = now();
  -- At most a few devices per account: the oldest are forgotten.
  delete from private.push_tokens t
  where t.user_id = v_user
    and t.token not in (select k.token from private.push_tokens k where k.user_id = v_user
                        order by k.seen_at desc limit private.push_tokens_per_user());
end;
$$;

-- Sign-out: this device stops receiving the notifications of this account.
create function public.unregister_push_token(p_token text)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if (select auth.uid()) is null then
    raise exception 'not_authenticated';
  end if;
  delete from private.push_tokens where token = btrim(coalesce(p_token, '')) and user_id = (select auth.uid());
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. What is queued
-- -----------------------------------------------------------------------------
-- Only for an account that has a device (web users have none: nothing piles up).
create function private.queue_push(p_user_id uuid, p_kind text, p_args jsonb)
returns void
language sql security definer set search_path = ''
as $$
  insert into public.push_outbox (user_id, kind, args)
  select p_user_id, p_kind, coalesce(p_args, '{}')
  where exists (select 1 from private.push_tokens t where t.user_id = p_user_id);
$$;

create function private.push_on_reservation()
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
        jsonb_build_object('reservation_id', new.id, 'code', new.code, 'medicine', v_medicine, 'quantity', new.quantity))
      from public.pharmacy_members m
      where m.pharmacy_id = new.pharmacy_id and m.status = 'active' and m.user_id <> new.user_id;
    end if;
  elsif old.status = 'pending' and new.status in ('accepted', 'rejected') then
    perform private.queue_push(new.user_id, 'reservation_' || new.status,
      jsonb_build_object('reservation_id', new.id, 'code', new.code, 'medicine', v_medicine, 'pharmacy', v_pharmacy,
                         'expires_at', new.expires_at, 'reason', new.reject_reason));
  end if;
  return null;
end;
$$;
create trigger reservations_push
  after insert or update of status on public.reservations
  for each row execute function private.push_on_reservation();

-- Owners whose subscription ends in 3 days (rounded up, as my_subscription shows it). Run once a day
-- (pg_cron, docs/PUSH.md); twice the same day queues nothing more. Returns how many were queued.
create function private.queue_subscription_reminders()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_row record;
  v_count integer := 0;
begin
  for v_row in
    select s.pharmacy_id, s.ends_at, p.owner_id, p.name
    from private.subscriptions s
    join public.pharmacies p on p.id = s.pharmacy_id
    where not p.is_demo and p.owner_id is not null
      and s.ends_at > now() + interval '2 days' and s.ends_at <= now() + interval '3 days'
  loop
    insert into private.push_reminders (pharmacy_id, ends_at) values (v_row.pharmacy_id, v_row.ends_at)
    on conflict do nothing;
    if found then
      perform private.queue_push(v_row.owner_id, 'subscription_ending',
        jsonb_build_object('pharmacy', v_row.name, 'days', 3, 'ends_at', v_row.ends_at));
      v_count := v_count + 1;
    end if;
  end loop;
  delete from private.push_reminders where ends_at < now() - interval '60 days';
  return v_count;
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. For send-push (service role only)
-- -----------------------------------------------------------------------------
-- Takes up to p_limit waiting notifications with the devices of their account. A row taken and not
-- reported within 2 minutes is taken again; after 5 tries it is left with its last error.
create function public.push_claim(p_limit integer default 50)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_items jsonb;
begin
  delete from public.push_outbox where sent_at < now() - interval '7 days' or created_at < now() - interval '7 days';
  with picked as (
    select o.id from public.push_outbox o
    where o.sent_at is null and o.attempts < 5 and (o.claimed_at is null or o.claimed_at < now() - interval '2 minutes')
    order by o.id
    limit greatest(1, least(coalesce(p_limit, 50), 500))
    for update skip locked
  ), taken as (
    update public.push_outbox o set claimed_at = now(), attempts = o.attempts + 1
    from picked where o.id = picked.id
    returning o.id, o.user_id, o.kind, o.args
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', t.id, 'kind', t.kind, 'args', t.args,
           'devices', coalesce((select jsonb_agg(jsonb_build_object('token', k.token, 'lang', k.lang))
                                from private.push_tokens k where k.user_id = t.user_id), '[]'::jsonb))
           order by t.id), '[]'::jsonb)
  into v_items
  from taken t;
  return v_items;
end;
$$;

-- p_results: [{ "id": 1, "ok": true }, { "id": 2, "ok": false, "error": "..." }, ...]
-- p_dead_tokens: devices that Firebase no longer knows (app removed): forgotten.
create function public.push_done(p_results jsonb, p_dead_tokens text[] default '{}')
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  update public.push_outbox o
  set sent_at = case when (r ->> 'ok')::boolean then now() end,
      claimed_at = null,
      last_error = case when (r ->> 'ok')::boolean then null else left(r ->> 'error', 500) end
  from jsonb_array_elements(coalesce(p_results, '[]'::jsonb)) as r
  where o.id = (r ->> 'id')::bigint;
  delete from private.push_tokens where token = any (coalesce(p_dead_tokens, '{}'));
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.push_tokens_per_user(), private.queue_push(uuid, text, jsonb),
  private.push_on_reservation(), private.queue_subscription_reminders() from public, anon, authenticated;
revoke all on function public.register_push_token(text, text), public.unregister_push_token(text) from public, anon;
grant execute on function public.register_push_token(text, text), public.unregister_push_token(text) to authenticated;
revoke all on function public.push_claim(integer), public.push_done(jsonb, text[]) from public, anon, authenticated;
grant execute on function public.push_claim(integer), public.push_done(jsonb, text[]) to service_role;

notify pgrst, 'reload schema';
