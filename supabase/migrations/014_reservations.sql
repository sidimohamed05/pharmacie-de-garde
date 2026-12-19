-- =============================================================================
-- Dawaï — 014_reservations
-- A citizen (anonymous Supabase user, created on the first reservation) asks an OPEN
-- pharmacy to hold a medicine. The pharmacy accepts (held 45 min) or rejects (with a
-- reason); at pick-up a member marks it collected, which takes the boxes out of stock
-- (same atomic rule as sell_medicine).
--
-- * No cron: an accepted reservation past expires_at is "expired" when read
--   (view reservation_details.effective_status, and every RPC checks it).
-- * Who sees a reservation (and the phone number in it): the citizen who made it and
--   the active members of that pharmacy. Nobody else (RLS). Writes only through RPCs.
-- * Limit: 2 active reservations (pending, or accepted and not expired) per user.
-- * Realtime: the table is published; Realtime applies the same RLS.
-- Run once, as a whole.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Settings (one place each)
-- -----------------------------------------------------------------------------

create function private.reservation_hold_minutes()
returns integer language sql immutable set search_path = '' as $$ select 45 $$;

create function private.max_active_reservations()
returns integer language sql immutable set search_path = '' as $$ select 2 $$;

-- Status as the citizen and the pharmacy see it: accepted + past expires_at = expired.
create function private.reservation_status(p_status text, p_expires_at timestamptz)
returns text
language sql stable set search_path = ''
as $$
  select case when p_status = 'accepted' and p_expires_at <= now() then 'expired' else p_status end;
$$;

-- Short code read aloud at the counter: DW- + 4 characters without look-alikes (no 0/O, 1/I/L).
create function private.new_reservation_code()
returns text
language plpgsql volatile set search_path = ''
as $$
declare
  alphabet constant text := '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
  candidate text;
begin
  loop
    candidate := 'DW-' || (
      select string_agg(substr(alphabet, 1 + floor(random() * length(alphabet))::int, 1), '')
      from generate_series(1, 4)
    );
    exit when not exists (select 1 from public.reservations where code = candidate);
  end loop;
  return candidate;
end;
$$;

-- -----------------------------------------------------------------------------
-- Table
-- -----------------------------------------------------------------------------

create table public.reservations (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  medicine_id uuid not null references public.medicines (id) on delete cascade,
  quantity integer not null check (quantity between 1 and 3),
  user_id uuid not null references auth.users (id) on delete cascade,
  customer_name text not null check (length(customer_name) between 2 and 80),
  customer_phone text not null check (customer_phone ~ '^\+222[0-9]{8}$'),
  note text check (note is null or length(note) <= 300),
  status text not null default 'pending'
    check (status in ('pending', 'accepted', 'rejected', 'cancelled', 'collected')),
  reject_reason text check (reject_reason is null or length(reject_reason) between 2 and 200),
  handled_by uuid references public.profiles (id) on delete set null, -- member who accepted / rejected / handed over
  created_at timestamptz not null default now(),
  accepted_at timestamptz,
  expires_at timestamptz,
  rejected_at timestamptz,
  cancelled_at timestamptz,
  collected_at timestamptz,
  updated_at timestamptz not null default now(),
  check (status <> 'accepted' or expires_at is not null),
  check (status <> 'rejected' or reject_reason is not null)
);
create index reservations_user_idx on public.reservations (user_id, created_at desc);
create index reservations_pharmacy_idx on public.reservations (pharmacy_id, created_at desc);
create index reservations_medicine_idx on public.reservations (medicine_id);

create trigger reservations_set_updated_at
  before update on public.reservations
  for each row execute function private.set_updated_at();

alter table public.reservations enable row level security;

create policy "reservations: own or pharmacy members read" on public.reservations
  for select to authenticated
  using (user_id = (select auth.uid()) or private.is_member(pharmacy_id));

-- Read only; every write goes through the RPCs below.
revoke all on public.reservations from anon, authenticated;
grant select on public.reservations to authenticated;
grant all on public.reservations to service_role;

alter publication supabase_realtime add table public.reservations;

-- -----------------------------------------------------------------------------
-- Read model: reservation + pharmacy + medicine + effective status (expired).
-- security_invoker: the RLS of reservations applies to whoever reads it.
-- -----------------------------------------------------------------------------

create view public.reservation_details
with (security_invoker = true) as
select
  r.id, r.code, r.status,
  case when r.status = 'accepted' and r.expires_at <= now() then 'expired' else r.status end as effective_status,
  r.pharmacy_id, p.name as pharmacy_name, p.phone as pharmacy_phone, p.quartier as pharmacy_quartier,
  p.lat as pharmacy_lat, p.lng as pharmacy_lng, p.maps_url as pharmacy_maps_url,
  r.medicine_id, m.name as medicine_name, m.dci as medicine_dci, m.form as medicine_form,
  r.quantity, r.customer_name, r.customer_phone, r.note, r.reject_reason,
  r.created_at, r.accepted_at, r.expires_at, r.rejected_at, r.cancelled_at, r.collected_at, r.updated_at,
  r.user_id
from public.reservations r
join public.pharmacies p on p.id = r.pharmacy_id
join public.medicines m on m.id = r.medicine_id;

revoke all on public.reservation_details from anon, authenticated;
grant select on public.reservation_details to authenticated;

-- -----------------------------------------------------------------------------
-- RPCs. Errors are stable keys (the app translates them).
-- -----------------------------------------------------------------------------

-- create_reservation (any signed-in user, anonymous included)
-- Errors: not_authenticated, invalid_quantity, invalid_name, invalid_phone, invalid_note,
--   pharmacy_not_found, demo_pharmacy, pharmacy_closed, medicine_not_found, out_of_stock, too_many_active.
-- Returns {id, code}.
create function public.create_reservation(
  p_pharmacy_id uuid,
  p_medicine_id uuid,
  p_quantity integer,
  p_name text,
  p_phone text,
  p_note text default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_name text := private.clean_text(p_name);
  v_phone text := regexp_replace(coalesce(p_phone, ''), '[\s.-]', '', 'g');
  v_note text := private.clean_text(p_note);
  v_pharmacy public.pharmacies;
  v_active integer;
  v_id uuid;
  v_code text;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  if p_quantity is null or p_quantity < 1 or p_quantity > 3 then
    raise exception 'invalid_quantity';
  end if;
  if v_name is null or length(v_name) not between 2 and 80 then
    raise exception 'invalid_name';
  end if;
  if v_phone ~ '^[0-9]{8}$' then
    v_phone := '+222' || v_phone; -- 8 digits typed without the country code
  end if;
  if v_phone !~ '^\+222[0-9]{8}$' then
    raise exception 'invalid_phone';
  end if;
  if v_note is not null and length(v_note) > 300 then
    raise exception 'invalid_note';
  end if;

  select * into v_pharmacy from public.pharmacies where id = p_pharmacy_id;
  if not found then
    raise exception 'pharmacy_not_found';
  end if;
  if v_pharmacy.is_demo then
    raise exception 'demo_pharmacy'; -- nobody works there to answer
  end if;
  if not exists (select 1 from public.pharmacy_status where pharmacy_id = p_pharmacy_id and is_open) then
    raise exception 'pharmacy_closed';
  end if;
  if not exists (select 1 from public.medicines where id = p_medicine_id) then
    raise exception 'medicine_not_found';
  end if;
  if not exists (
    select 1 from public.availability
    where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id and level in ('available', 'low')
  ) then
    raise exception 'out_of_stock';
  end if;

  -- One user at a time: two quick taps cannot both pass the limit.
  perform pg_advisory_xact_lock(hashtext('reservations:' || v_uid::text));
  select count(*) into v_active
  from public.reservations
  where user_id = v_uid
    and private.reservation_status(status, expires_at) in ('pending', 'accepted');
  if v_active >= private.max_active_reservations() then
    raise exception 'too_many_active';
  end if;

  v_code := private.new_reservation_code();
  insert into public.reservations (code, pharmacy_id, medicine_id, quantity, user_id, customer_name, customer_phone, note)
  values (v_code, p_pharmacy_id, p_medicine_id, p_quantity, v_uid, v_name, v_phone, v_note)
  returning id into v_id;

  return jsonb_build_object('id', v_id, 'code', v_code);
end;
$$;

-- cancel_reservation (the citizen who made it, while pending or accepted and not expired)
-- Errors: not_found (also: not yours), not_active.
create function public.cancel_reservation(p_reservation_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_res public.reservations;
begin
  select * into v_res from public.reservations
  where id = p_reservation_id and user_id = (select auth.uid())
  for update;
  if not found then
    raise exception 'not_found';
  end if;
  if private.reservation_status(v_res.status, v_res.expires_at) not in ('pending', 'accepted') then
    raise exception 'not_active';
  end if;
  update public.reservations set status = 'cancelled', cancelled_at = now() where id = v_res.id;
end;
$$;

-- Shared by the pharmacy RPCs: the reservation, locked, if the caller is an active member.
-- Errors: not_found, not_member.
create function private.member_reservation(p_reservation_id uuid)
returns public.reservations
language plpgsql security definer set search_path = ''
as $$
declare
  v_res public.reservations;
begin
  select * into v_res from public.reservations where id = p_reservation_id for update;
  if not found then
    raise exception 'not_found';
  end if;
  if not private.is_member(v_res.pharmacy_id) then
    raise exception 'not_member';
  end if;
  return v_res;
end;
$$;

-- accept_reservation (active members): pending → accepted, held 45 min.
-- Errors: not_found, not_member, not_pending. Returns {expires_at}.
create function public.accept_reservation(p_reservation_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_res public.reservations := private.member_reservation(p_reservation_id);
  v_expires timestamptz := now() + make_interval(mins => private.reservation_hold_minutes());
begin
  if v_res.status <> 'pending' then
    raise exception 'not_pending';
  end if;
  update public.reservations
  set status = 'accepted', accepted_at = now(), expires_at = v_expires, handled_by = (select auth.uid())
  where id = v_res.id;
  return jsonb_build_object('expires_at', v_expires);
end;
$$;

-- reject_reservation (active members): pending or accepted (not expired) → rejected, with a reason.
-- Errors: not_found, not_member, invalid_reason, not_active.
create function public.reject_reservation(p_reservation_id uuid, p_reason text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_res public.reservations := private.member_reservation(p_reservation_id);
  v_reason text := private.clean_text(p_reason);
begin
  if v_reason is null or length(v_reason) not between 2 and 200 then
    raise exception 'invalid_reason';
  end if;
  if private.reservation_status(v_res.status, v_res.expires_at) not in ('pending', 'accepted') then
    raise exception 'not_active';
  end if;
  update public.reservations
  set status = 'rejected', reject_reason = v_reason, rejected_at = now(), handled_by = (select auth.uid())
  where id = v_res.id;
end;
$$;

-- mark_reservation_collected (active members): accepted and not expired → collected,
-- and the boxes leave the stock atomically (same rule as sell_medicine).
-- Errors: not_found, not_member, reservation_expired, not_accepted, insufficient_stock, not_in_stock_list.
-- Returns {medicine_id, quantity (left)}.
create function public.mark_reservation_collected(p_reservation_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_res public.reservations := private.member_reservation(p_reservation_id);
  v_left integer;
begin
  if private.reservation_status(v_res.status, v_res.expires_at) = 'expired' then
    raise exception 'reservation_expired';
  end if;
  if v_res.status <> 'accepted' then
    raise exception 'not_accepted';
  end if;

  update public.inventory
  set quantity = quantity - v_res.quantity
  where pharmacy_id = v_res.pharmacy_id and medicine_id = v_res.medicine_id and quantity >= v_res.quantity
  returning quantity into v_left;
  if not found then
    if exists (select 1 from public.inventory where pharmacy_id = v_res.pharmacy_id and medicine_id = v_res.medicine_id) then
      raise exception 'insufficient_stock';
    end if;
    raise exception 'not_in_stock_list';
  end if;

  update public.reservations
  set status = 'collected', collected_at = now(), handled_by = (select auth.uid())
  where id = v_res.id;
  return jsonb_build_object('medicine_id', v_res.medicine_id, 'quantity', v_left);
end;
$$;

-- -----------------------------------------------------------------------------
-- Function privileges
-- -----------------------------------------------------------------------------

revoke all on function private.reservation_hold_minutes(), private.max_active_reservations(),
  private.reservation_status(text, timestamptz), private.new_reservation_code(),
  private.member_reservation(uuid) from public, anon, authenticated;

revoke all on function public.create_reservation(uuid, uuid, integer, text, text, text),
  public.cancel_reservation(uuid), public.accept_reservation(uuid),
  public.reject_reservation(uuid, text), public.mark_reservation_collected(uuid) from public, anon;
grant execute on function public.create_reservation(uuid, uuid, integer, text, text, text),
  public.cancel_reservation(uuid), public.accept_reservation(uuid),
  public.reject_reservation(uuid, text), public.mark_reservation_collected(uuid) to authenticated;
