-- =============================================================================
-- Dawaï — 002_pharmacy_rpc
-- Pharmacy creation, joining and membership management (RPC).
-- Errors are raised with a stable machine-readable message (e.g. 'invalid_code')
-- that the front-end translates.
-- =============================================================================

-- Nouakchott's nine moughataas, stored as stable keys (labels live in the translation files).
alter table public.pharmacies
  add constraint pharmacies_quartier_check check (
    quartier is null or quartier in (
      'tevragh_zeina', 'ksar', 'teyarett', 'dar_naim', 'toujounine',
      'sebkha', 'el_mina', 'arafat', 'riyad'
    )
  );

-- One pharmacy per person (owner or worker, pending or active): keeps the pro flow simple.
create unique index pharmacy_members_one_pharmacy_idx on public.pharmacy_members (user_id);

-- Owners see join requests and approvals live; workers see their own approval live.
alter publication supabase_realtime add table public.pharmacy_members;

-- -----------------------------------------------------------------------------
-- create_pharmacy: creates the pharmacy and the owner membership, returns the join code.
-- -----------------------------------------------------------------------------
create function public.create_pharmacy(
  p_name text,
  p_quartier text,
  p_address text,
  p_phone text,
  p_whatsapp text,
  p_lat double precision,
  p_lng double precision,
  p_maps_url text
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_phone text := nullif(regexp_replace(coalesce(p_phone, ''), '[^0-9+]', '', 'g'), '');
  v_whatsapp text := nullif(regexp_replace(coalesce(p_whatsapp, ''), '[^0-9+]', '', 'g'), '');
  v_pharmacy public.pharmacies;
  v_constraint text;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  if exists (select 1 from public.pharmacy_members where user_id = v_uid) then
    raise exception 'already_member';
  end if;
  if p_quartier is null then
    raise exception 'invalid_quartier';
  end if;
  if length(trim(coalesce(p_name, ''))) < 2 then
    raise exception 'invalid_name';
  end if;
  if v_phone is null or v_phone !~ '^\+222[0-9]{8}$' then
    raise exception 'invalid_phone';
  end if;
  if v_whatsapp is not null and v_whatsapp !~ '^\+222[0-9]{8}$' then
    raise exception 'invalid_whatsapp';
  end if;
  if p_lat is null or p_lng is null or p_lat not between -90 and 90 or p_lng not between -180 and 180 then
    raise exception 'location_required';
  end if;

  insert into public.pharmacies (name, quartier, address, phone, whatsapp, lat, lng, maps_url, owner_id)
  values (trim(p_name), p_quartier, nullif(trim(coalesce(p_address, '')), ''), v_phone, v_whatsapp,
          p_lat, p_lng, nullif(trim(coalesce(p_maps_url, '')), ''), v_uid)
  returning * into v_pharmacy;

  insert into public.pharmacy_members (pharmacy_id, user_id, role, status)
  values (v_pharmacy.id, v_uid, 'owner', 'active');

  return jsonb_build_object('id', v_pharmacy.id, 'name', v_pharmacy.name, 'join_code', v_pharmacy.join_code);
exception
  when check_violation then
    get stacked diagnostics v_constraint = constraint_name;
    raise exception '%', case v_constraint
      when 'pharmacies_quartier_check' then 'invalid_quartier'
      when 'pharmacies_name_check' then 'invalid_name'
      else 'invalid_input'
    end;
  when unique_violation then
    raise exception 'already_member';
end;
$$;

-- -----------------------------------------------------------------------------
-- join_pharmacy: asks to join with a code ("PH-4821", "ph 4821" or "4821"); status pending.
-- -----------------------------------------------------------------------------
create function public.join_pharmacy(p_code text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_digits text := regexp_replace(coalesce(p_code, ''), '[^0-9]', '', 'g');
  v_pharmacy public.pharmacies;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  if length(v_digits) <> 4 then
    raise exception 'invalid_code';
  end if;
  select * into v_pharmacy from public.pharmacies where join_code = 'PH-' || v_digits;
  if not found then
    raise exception 'invalid_code';
  end if;
  if exists (select 1 from public.pharmacy_members where user_id = v_uid) then
    raise exception 'already_member';
  end if;

  insert into public.pharmacy_members (pharmacy_id, user_id, role, status)
  values (v_pharmacy.id, v_uid, 'worker', 'pending');

  return jsonb_build_object('pharmacy_id', v_pharmacy.id, 'name', v_pharmacy.name, 'status', 'pending');
exception
  when unique_violation then
    raise exception 'already_member';
end;
$$;

-- -----------------------------------------------------------------------------
-- approve_member / reject_member: owner decides on a pending request.
-- -----------------------------------------------------------------------------
create function public.approve_member(p_pharmacy_id uuid, p_user_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  update public.pharmacy_members
  set status = 'active'
  where pharmacy_id = p_pharmacy_id and user_id = p_user_id and role = 'worker' and status = 'pending';
  if not found then
    raise exception 'request_not_found';
  end if;
end;
$$;

create function public.reject_member(p_pharmacy_id uuid, p_user_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  delete from public.pharmacy_members
  where pharmacy_id = p_pharmacy_id and user_id = p_user_id and role = 'worker' and status = 'pending';
  if not found then
    raise exception 'request_not_found';
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- add_worker_by_email: owner adds an existing account by its exact email (active at once).
-- -----------------------------------------------------------------------------
create function public.add_worker_by_email(p_pharmacy_id uuid, p_email text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_user public.profiles;
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  -- Exact match only (case-insensitive, as emails are): no partial search, no listing.
  select * into v_user from public.profiles where lower(email) = lower(trim(coalesce(p_email, '')));
  if not found then
    raise exception 'user_not_found';
  end if;
  if exists (select 1 from public.pharmacy_members where user_id = v_user.id) then
    raise exception 'already_member';
  end if;

  insert into public.pharmacy_members (pharmacy_id, user_id, role, status)
  values (p_pharmacy_id, v_user.id, 'worker', 'active');

  return jsonb_build_object('user_id', v_user.id, 'full_name', v_user.full_name);
exception
  when unique_violation then
    raise exception 'already_member';
end;
$$;

-- -----------------------------------------------------------------------------
-- get_join_code: the code is hidden from table reads; only the owner gets it.
-- -----------------------------------------------------------------------------
create function public.get_join_code(p_pharmacy_id uuid)
returns text
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  return (select join_code from public.pharmacies where id = p_pharmacy_id);
end;
$$;

-- -----------------------------------------------------------------------------
-- Privileges: signed-in users only.
-- -----------------------------------------------------------------------------
revoke all on function
  public.create_pharmacy(text, text, text, text, text, double precision, double precision, text),
  public.join_pharmacy(text),
  public.approve_member(uuid, uuid),
  public.reject_member(uuid, uuid),
  public.add_worker_by_email(uuid, text),
  public.get_join_code(uuid)
from public, anon;

grant execute on function
  public.create_pharmacy(text, text, text, text, text, double precision, double precision, text),
  public.join_pharmacy(text),
  public.approve_member(uuid, uuid),
  public.reject_member(uuid, uuid),
  public.add_worker_by_email(uuid, text),
  public.get_join_code(uuid)
to authenticated;
