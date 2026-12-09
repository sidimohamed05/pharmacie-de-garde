-- =============================================================================
-- Dawaï — 001_core
-- Core schema: tables, RLS, helpers, triggers, Realtime.
-- No RPC here (next step). face_embeddings comes in 002 with pgvector.
-- Run once, as a whole.
-- =============================================================================

-- Helpers and trigger functions live in a non-exposed schema (not callable as RPC).
create schema if not exists private;
grant usage on schema private to authenticated;

-- -----------------------------------------------------------------------------
-- Tables
-- -----------------------------------------------------------------------------

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  full_name text,
  email text,
  created_at timestamptz not null default now()
);

create table public.pharmacies (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) between 2 and 120),
  quartier text,
  address text,
  phone text check (phone ~ '^\+222[0-9]{8}$'),
  whatsapp text check (whatsapp ~ '^\+222[0-9]{8}$'),
  lat double precision check (lat between -90 and 90),
  lng double precision check (lng between -180 and 180),
  maps_url text,
  owner_id uuid not null references public.profiles (id) on delete cascade,
  join_code text not null unique,
  checkin_radius_m integer not null default 100 check (checkin_radius_m between 10 and 5000),
  demo_mode boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index pharmacies_owner_id_idx on public.pharmacies (owner_id);

create table public.pharmacy_members (
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  role text not null default 'worker' check (role in ('owner', 'worker')),
  status text not null default 'pending' check (status in ('pending', 'active')),
  created_at timestamptz not null default now(),
  primary key (pharmacy_id, user_id)
);
create index pharmacy_members_user_id_idx on public.pharmacy_members (user_id);

create table public.work_schedule (
  id uuid primary key default gen_random_uuid(),
  pharmacy_id uuid not null,
  user_id uuid not null,
  date date not null,
  start_time time not null,
  end_time time not null, -- may be < start_time for an overnight garde
  is_garde boolean not null default false,
  created_at timestamptz not null default now(),
  foreign key (pharmacy_id, user_id) references public.pharmacy_members (pharmacy_id, user_id) on delete cascade
);
create index work_schedule_pharmacy_date_idx on public.work_schedule (pharmacy_id, date);
create index work_schedule_user_id_idx on public.work_schedule (user_id);

create table public.attendance (
  id uuid primary key default gen_random_uuid(),
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  check_in_at timestamptz not null default now(),
  check_out_at timestamptz,
  lat double precision,
  lng double precision,
  distance_m integer check (distance_m >= 0),
  method text not null check (method in ('face', 'pin')),
  check (check_out_at is null or check_out_at >= check_in_at)
);
-- At most one open shift per person and pharmacy.
create unique index attendance_one_open_idx on public.attendance (pharmacy_id, user_id) where check_out_at is null;
create index attendance_pharmacy_idx on public.attendance (pharmacy_id, check_in_at desc);
create index attendance_user_id_idx on public.attendance (user_id);

create table public.pharmacy_status (
  pharmacy_id uuid primary key references public.pharmacies (id) on delete cascade,
  is_open boolean not null default false,
  on_duty_today boolean not null default false,
  updated_at timestamptz not null default now()
);

create table public.medicines (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) between 2 and 200),
  dci text,
  form text,
  barcode text unique,
  created_at timestamptz not null default now()
);
create index medicines_name_idx on public.medicines (lower(name));

create table public.inventory (
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  medicine_id uuid not null references public.medicines (id) on delete cascade,
  quantity integer not null default 0 check (quantity >= 0),
  updated_at timestamptz not null default now(),
  primary key (pharmacy_id, medicine_id)
);
create index inventory_medicine_id_idx on public.inventory (medicine_id);

create table public.availability (
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  medicine_id uuid not null references public.medicines (id) on delete cascade,
  in_stock boolean not null,
  updated_at timestamptz not null default now(),
  primary key (pharmacy_id, medicine_id)
);
create index availability_medicine_id_idx on public.availability (medicine_id);

-- -----------------------------------------------------------------------------
-- Helper functions (security definer: they read membership without RLS recursion)
-- -----------------------------------------------------------------------------

-- Active member (owner or worker) of the pharmacy.
create function private.is_member(p_pharmacy_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.pharmacy_members m
    where m.pharmacy_id = p_pharmacy_id
      and m.user_id = (select auth.uid())
      and m.status = 'active'
  );
$$;

create function private.is_owner(p_pharmacy_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.pharmacies p
    where p.id = p_pharmacy_id and p.owner_id = (select auth.uid())
  );
$$;

-- The current user may see this profile: owner of a pharmacy the person belongs to (any status),
-- or both are active members of the same pharmacy.
create function private.can_see_profile(p_user_id uuid)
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
          and exists (
            select 1 from public.pharmacy_members me
            where me.pharmacy_id = other.pharmacy_id
              and me.user_id = (select auth.uid())
              and me.status = 'active'
          )
        )
      )
  );
$$;

-- The current user owns at least one pharmacy (may add to the shared catalog).
create function private.owns_any_pharmacy()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.pharmacies p where p.owner_id = (select auth.uid()));
$$;

revoke all on function private.is_member(uuid), private.is_owner(uuid),
  private.can_see_profile(uuid), private.owns_any_pharmacy() from public, anon;
grant execute on function private.is_member(uuid), private.is_owner(uuid),
  private.can_see_profile(uuid), private.owns_any_pharmacy() to authenticated;

-- -----------------------------------------------------------------------------
-- Trigger functions
-- -----------------------------------------------------------------------------

create function private.set_updated_at()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

-- New auth user → profile.
create function private.handle_new_user()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.profiles (id, email, full_name)
  values (new.id, new.email, nullif(trim(new.raw_user_meta_data ->> 'full_name'), ''))
  on conflict (id) do nothing;
  return new;
end;
$$;

-- Keep profiles.email in sync when the user changes it.
create function private.handle_user_email_change()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  update public.profiles set email = new.email where id = new.id;
  return new;
end;
$$;

-- Unique join code like PH-4821 (owners approve every join request, so 4 digits are enough).
create function private.set_join_code()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  candidate text;
begin
  if new.join_code is not null then
    return new;
  end if;
  loop
    candidate := 'PH-' || lpad((floor(random() * 10000))::int::text, 4, '0');
    exit when not exists (select 1 from public.pharmacies where join_code = candidate);
  end loop;
  new.join_code := candidate;
  return new;
end;
$$;

-- New pharmacy → its public status row.
create function private.create_pharmacy_status()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.pharmacy_status (pharmacy_id) values (new.id) on conflict do nothing;
  return new;
end;
$$;

-- Recompute the public status of one pharmacy.
-- is_open: someone is checked in right now. on_duty_today: a garde is scheduled today (Nouakchott time).
create function private.refresh_pharmacy_status(p_pharmacy_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_open boolean;
  v_duty boolean;
begin
  select exists (
    select 1 from public.attendance a
    where a.pharmacy_id = p_pharmacy_id and a.check_out_at is null
  ) into v_open;

  select exists (
    select 1 from public.work_schedule w
    where w.pharmacy_id = p_pharmacy_id
      and w.is_garde
      and w.date = (now() at time zone 'Africa/Nouakchott')::date
  ) into v_duty;

  -- Only write (and broadcast via Realtime) when something actually changed.
  update public.pharmacy_status s
  set is_open = v_open, on_duty_today = v_duty, updated_at = now()
  where s.pharmacy_id = p_pharmacy_id
    and (s.is_open is distinct from v_open or s.on_duty_today is distinct from v_duty);
end;
$$;

create function private.on_attendance_or_schedule_change()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op in ('UPDATE', 'DELETE') then
    perform private.refresh_pharmacy_status(old.pharmacy_id);
  end if;
  if tg_op in ('INSERT', 'UPDATE') and (tg_op = 'INSERT' or new.pharmacy_id is distinct from old.pharmacy_id) then
    perform private.refresh_pharmacy_status(new.pharmacy_id);
  end if;
  return null;
end;
$$;

-- inventory → public availability (in stock or not, never the quantity).
create function private.sync_availability()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    delete from public.availability
    where pharmacy_id = old.pharmacy_id and medicine_id = old.medicine_id;
    return null;
  end if;

  insert into public.availability as a (pharmacy_id, medicine_id, in_stock, updated_at)
  values (new.pharmacy_id, new.medicine_id, new.quantity > 0, now())
  on conflict (pharmacy_id, medicine_id) do update
    set in_stock = excluded.in_stock, updated_at = now()
    where a.in_stock is distinct from excluded.in_stock;
  return null;
end;
$$;

revoke all on function private.set_updated_at(), private.handle_new_user(),
  private.handle_user_email_change(), private.set_join_code(), private.create_pharmacy_status(),
  private.refresh_pharmacy_status(uuid), private.on_attendance_or_schedule_change(),
  private.sync_availability() from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- Triggers
-- -----------------------------------------------------------------------------

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function private.handle_new_user();

create trigger on_auth_user_email_changed
  after update of email on auth.users
  for each row when (old.email is distinct from new.email)
  execute function private.handle_user_email_change();

create trigger pharmacies_set_join_code
  before insert on public.pharmacies
  for each row execute function private.set_join_code();

create trigger pharmacies_set_updated_at
  before update on public.pharmacies
  for each row execute function private.set_updated_at();

create trigger pharmacies_create_status
  after insert on public.pharmacies
  for each row execute function private.create_pharmacy_status();

create trigger inventory_set_updated_at
  before update on public.inventory
  for each row execute function private.set_updated_at();

create trigger inventory_sync_availability
  after insert or update of quantity or delete on public.inventory
  for each row execute function private.sync_availability();

-- A changed pharmacy_id on UPDATE refreshes both pharmacies; otherwise only the old one.
create trigger attendance_refresh_status
  after insert or update or delete on public.attendance
  for each row execute function private.on_attendance_or_schedule_change();

create trigger work_schedule_refresh_status
  after insert or update or delete on public.work_schedule
  for each row execute function private.on_attendance_or_schedule_change();

-- -----------------------------------------------------------------------------
-- Row Level Security
-- -----------------------------------------------------------------------------

alter table public.profiles enable row level security;
alter table public.pharmacies enable row level security;
alter table public.pharmacy_members enable row level security;
alter table public.work_schedule enable row level security;
alter table public.attendance enable row level security;
alter table public.pharmacy_status enable row level security;
alter table public.medicines enable row level security;
alter table public.inventory enable row level security;
alter table public.availability enable row level security;

-- profiles: yourself, plus people of your pharmacies. Writes: own name only (rows come from the trigger).
create policy "profiles: read self and pharmacy colleagues" on public.profiles
  for select to authenticated
  using (id = (select auth.uid()) or private.can_see_profile(id));
create policy "profiles: update own" on public.profiles
  for update to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));

-- pharmacies: public directory. join_code is hidden by column privileges (see Privileges; owner gets it via RPC).
-- Creation goes through the create_pharmacy RPC (next step). Only the owner edits or deletes.
create policy "pharmacies: public read" on public.pharmacies
  for select to anon, authenticated
  using (true);
create policy "pharmacies: owner update" on public.pharmacies
  for update to authenticated
  using (private.is_owner(id)) with check (private.is_owner(id));
create policy "pharmacies: owner delete" on public.pharmacies
  for delete to authenticated
  using (private.is_owner(id));

-- pharmacy_members: you see your own requests and the members of your pharmacies.
-- join / approve / add-by-email go through RPCs. The owner can remove a worker; a worker can leave.
create policy "members: read own and same pharmacy" on public.pharmacy_members
  for select to authenticated
  using (user_id = (select auth.uid()) or private.is_member(pharmacy_id) or private.is_owner(pharmacy_id));
create policy "members: owner removes worker, worker leaves" on public.pharmacy_members
  for delete to authenticated
  using (role = 'worker' and (private.is_owner(pharmacy_id) or user_id = (select auth.uid())));

-- work_schedule: members read; owner writes.
create policy "schedule: members read" on public.work_schedule
  for select to authenticated
  using (private.is_member(pharmacy_id));
create policy "schedule: owner insert" on public.work_schedule
  for insert to authenticated
  with check (private.is_owner(pharmacy_id));
create policy "schedule: owner update" on public.work_schedule
  for update to authenticated
  using (private.is_owner(pharmacy_id)) with check (private.is_owner(pharmacy_id));
create policy "schedule: owner delete" on public.work_schedule
  for delete to authenticated
  using (private.is_owner(pharmacy_id));

-- attendance: you see your own shifts, the owner sees everyone's. Writes only via check_in/check_out RPCs.
create policy "attendance: read own or as owner" on public.attendance
  for select to authenticated
  using (user_id = (select auth.uid()) or private.is_owner(pharmacy_id));

-- pharmacy_status: public, written only by triggers.
create policy "status: public read" on public.pharmacy_status
  for select to anon, authenticated
  using (true);

-- medicines: public catalog; pharmacy owners may add entries.
create policy "medicines: public read" on public.medicines
  for select to anon, authenticated
  using (true);
create policy "medicines: owners add" on public.medicines
  for insert to authenticated
  with check (private.owns_any_pharmacy());

-- inventory: private to active members; only the owner writes (sales go through sell_medicine RPC).
create policy "inventory: members read" on public.inventory
  for select to authenticated
  using (private.is_member(pharmacy_id));
create policy "inventory: owner insert" on public.inventory
  for insert to authenticated
  with check (private.is_owner(pharmacy_id));
create policy "inventory: owner update" on public.inventory
  for update to authenticated
  using (private.is_owner(pharmacy_id)) with check (private.is_owner(pharmacy_id));
create policy "inventory: owner delete" on public.inventory
  for delete to authenticated
  using (private.is_owner(pharmacy_id));

-- availability: public (in stock yes/no), written only by the inventory trigger.
create policy "availability: public read" on public.availability
  for select to anon, authenticated
  using (true);

-- -----------------------------------------------------------------------------
-- Privileges
-- This project grants nothing on new tables by default (and gives anon/authenticated
-- TRUNCATE, which bypasses RLS): reset, then grant exactly what the policies need.
-- (Applied remotely as the follow-up migration 001_core_grants.)
-- -----------------------------------------------------------------------------

revoke all on all tables in schema public from anon, authenticated;
grant all on all tables in schema public to service_role;

grant select on public.profiles to authenticated;
grant update (full_name) on public.profiles to authenticated;

-- join_code is deliberately absent from the readable columns.
grant select (id, name, quartier, address, phone, whatsapp, lat, lng, maps_url, owner_id,
  checkin_radius_m, demo_mode, created_at, updated_at) on public.pharmacies to anon, authenticated;
grant update (name, quartier, address, phone, whatsapp, lat, lng, maps_url, checkin_radius_m, demo_mode)
  on public.pharmacies to authenticated;
grant delete on public.pharmacies to authenticated;

grant select, delete on public.pharmacy_members to authenticated;
grant select, insert, update, delete on public.work_schedule to authenticated;
grant select on public.attendance to authenticated;
grant select on public.pharmacy_status to anon, authenticated;
grant select on public.medicines to anon, authenticated;
grant insert on public.medicines to authenticated;
grant select, insert, update, delete on public.inventory to authenticated;
grant select on public.availability to anon, authenticated;

-- -----------------------------------------------------------------------------
-- Realtime
-- -----------------------------------------------------------------------------

do $$
begin
  if not exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    create publication supabase_realtime;
  end if;
end;
$$;

alter publication supabase_realtime add table public.pharmacy_status, public.availability;
