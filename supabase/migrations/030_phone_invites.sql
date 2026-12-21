-- =============================================================================
-- Dawaï — 030_phone_invites
-- Pharmacists' phone numbers, and inviting a worker by phone (WhatsApp).
--
--   1. profiles.phone: Mauritanian number (+222XXXXXXXX, rule of 024), given at sign-up (user
--      metadata "phone", copied by the trigger of 001; a wrong number is dropped, never blocking the
--      account). Read by the person and by the OWNER of a pharmacy, for its members and join
--      requests only: never by colleagues, never by the API directly (column privilege removed).
--   2. set_my_phone / my_phone: the person's own number (accounts made before 030 give it when they
--      ask to join a pharmacy).
--   3. invite_by_phone(pharmacy, phone): the owner records that this number was invited (the app opens
--      WhatsApp with the join link itself: the server sends nothing). Never adds anyone: the person
--      signs up from the link and the request waits for the owner, as before (no SMS check).
--   4. team_phones(pharmacy): owner only, phone of every member / request + « this is the number
--      you invited ».
--
-- Every new public function refuses anonymous users (015).
-- Run once, as a whole, after 029. Then supabase/tests/030_phone_invites_test.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Phone of the person
-- -----------------------------------------------------------------------------
alter table public.profiles
  add column phone text check (phone is null or phone ~ '^\+222[234][0-9]{7}$');

-- Clients keep reading names and emails (RLS of 001 unchanged), never the phone column.
revoke select on public.profiles from authenticated;
grant select (id, full_name, email, created_at) on public.profiles to authenticated;

-- Sign-up (001) + the phone of the metadata, normalized; a number that is not Mauritanian is dropped.
create or replace function private.handle_new_user()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.profiles (id, email, full_name, phone)
  values (new.id, new.email, nullif(trim(new.raw_user_meta_data ->> 'full_name'), ''),
          private.mr_phone(new.raw_user_meta_data ->> 'phone'))
  on conflict (id) do nothing;
  return new;
end;
$$;

create function private.set_my_phone(p_phone text)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_phone text := private.mr_phone(p_phone);
begin
  if (select auth.uid()) is null then
    raise exception 'not_authenticated';
  end if;
  if v_phone is null then
    raise exception 'invalid_phone';
  end if;
  update public.profiles set phone = v_phone where id = (select auth.uid());
  return v_phone;
end;
$$;

create function public.set_my_phone(p_phone text)
returns text
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.set_my_phone(p_phone);
end;
$$;
comment on function public.set_my_phone(text) is 'Refuses anonymous users (015), then runs private.set_my_phone.';

create function public.my_phone()
returns text
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return (select phone from public.profiles where id = (select auth.uid()));
end;
$$;

-- -----------------------------------------------------------------------------
-- 2. Numbers invited by an owner
-- -----------------------------------------------------------------------------
create table private.phone_invites (
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  phone text not null check (phone ~ '^\+222[234][0-9]{7}$'),
  invited_by uuid references public.profiles (id) on delete set null,
  invited_at timestamptz not null default now(),
  primary key (pharmacy_id, phone)
);
alter table private.phone_invites enable row level security;
revoke all on private.phone_invites from public, anon, authenticated;

-- At most this many invitations a day per pharmacy (the app opens WhatsApp; this only stops a loop).
create function private.phone_invites_per_day()
returns integer
language sql immutable set search_path = ''
as $$ select 50 $$;

-- Returns what the app needs for the WhatsApp message: the number, the pharmacy's name and join code.
create function private.invite_by_phone(p_pharmacy_id uuid, p_phone text)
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
  if v_phone is null then
    raise exception 'invalid_phone';
  end if;
  perform pg_advisory_xact_lock(hashtext('invite_by_phone:' || p_pharmacy_id::text));
  if (select count(*) from private.phone_invites
      where pharmacy_id = p_pharmacy_id and invited_at > now() - interval '24 hours') >= private.phone_invites_per_day() then
    raise exception 'daily_limit_reached';
  end if;
  select * into v_pharmacy from public.pharmacies where id = p_pharmacy_id;

  insert into private.phone_invites (pharmacy_id, phone, invited_by)
  values (p_pharmacy_id, v_phone, (select auth.uid()))
  on conflict (pharmacy_id, phone) do update set invited_at = now(), invited_by = excluded.invited_by;

  return jsonb_build_object('phone', v_phone, 'name', v_pharmacy.name, 'join_code', v_pharmacy.join_code);
end;
$$;

create function public.invite_by_phone(p_pharmacy_id uuid, p_phone text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.invite_by_phone(p_pharmacy_id => p_pharmacy_id, p_phone => p_phone);
end;
$$;
comment on function public.invite_by_phone(uuid, text) is 'Refuses anonymous users (015), then runs private.invite_by_phone.';

-- Owner: phone of every member and join request of the pharmacy, and whether it was invited.
create function private.team_phones(p_pharmacy_id uuid)
returns table (user_id uuid, phone text, invited boolean)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  return query
    select m.user_id, pr.phone,
           exists (select 1 from private.phone_invites i where i.pharmacy_id = p_pharmacy_id and i.phone = pr.phone)
    from public.pharmacy_members m
    join public.profiles pr on pr.id = m.user_id
    where m.pharmacy_id = p_pharmacy_id;
end;
$$;

create function public.team_phones(p_pharmacy_id uuid)
returns table (user_id uuid, phone text, invited boolean)
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return query select * from private.team_phones(p_pharmacy_id);
end;
$$;
comment on function public.team_phones(uuid) is 'Refuses anonymous users (015), then runs private.team_phones.';

-- -----------------------------------------------------------------------------
-- 3. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.set_my_phone(text), private.phone_invites_per_day(), private.invite_by_phone(uuid, text),
  private.team_phones(uuid) from public, anon, authenticated;
revoke all on function public.set_my_phone(text), public.my_phone(), public.invite_by_phone(uuid, text), public.team_phones(uuid)
  from public, anon, authenticated;
grant execute on function public.set_my_phone(text), public.my_phone(), public.invite_by_phone(uuid, text), public.team_phones(uuid)
  to authenticated;

notify pgrst, 'reload schema';
