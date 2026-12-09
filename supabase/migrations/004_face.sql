-- =============================================================================
-- Dawaï — 004_face
-- Face references (pgvector), enrollment, and clock-in / clock-out with
-- server-side distance and 1:1 face comparison. Pharmacy settings for the owner.
--
-- Privacy: face embeddings live in the private schema (not exposed by the API),
-- RLS enabled with no policy, no privilege for anon/authenticated. They are only
-- read inside the security definer functions below. No photo is ever stored.
-- Clock-in/out return a result code ({"result": "ok" | "too_far" | ...}) instead of
-- raising, so the app can explain what happened.
-- =============================================================================

create extension if not exists vector with schema extensions;

create table private.face_embeddings (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  embedding extensions.vector(1024) not null,
  created_at timestamptz not null default now()
);
create index face_embeddings_user_id_idx on private.face_embeddings (user_id);

alter table private.face_embeddings enable row level security;
-- No policy on purpose: no client can read or write this table.
revoke all on table private.face_embeddings from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- Constants and helpers (private, not callable from the API)
-- -----------------------------------------------------------------------------

-- Minimum cosine similarity to accept a face. Measured on 2026-12-09 (see docs/PLAN.md):
-- same person 0.71–0.98, other person 0.52.
create function private.face_match_threshold()
returns double precision
language sql immutable set search_path = ''
as $$ select 0.65::double precision $$;

create function private.max_face_references()
returns integer
language sql immutable set search_path = ''
as $$ select 10 $$;

-- Great-circle distance in meters.
create function private.distance_m(lat1 double precision, lng1 double precision, lat2 double precision, lng2 double precision)
returns double precision
language sql immutable set search_path = ''
as $$
  select 2 * 6371000 * asin(sqrt(
    power(sin(radians(lat2 - lat1) / 2), 2)
    + cos(radians(lat1)) * cos(radians(lat2)) * power(sin(radians(lng2 - lng1) / 2), 2)
  ));
$$;

-- JSON array of 1024 numbers → vector. Null when the input is not a valid embedding.
create function private.to_embedding(p_value jsonb)
returns extensions.vector
language plpgsql immutable set search_path = ''
as $$
begin
  if p_value is null or jsonb_typeof(p_value) <> 'array' or jsonb_array_length(p_value) <> 1024 then
    return null;
  end if;
  return (p_value::text)::extensions.vector(1024);
exception
  when others then
    return null;
end;
$$;

-- The current user's active pharmacy (one per person, see 002).
create function private.my_active_pharmacy()
returns uuid
language sql stable security definer set search_path = ''
as $$
  select pharmacy_id from public.pharmacy_members
  where user_id = (select auth.uid()) and status = 'active'
  limit 1;
$$;

-- Distance + face checks shared by check_in and check_out.
-- Returns {"result": "ok", "distance_m": ...} or a failure code.
create function private.verify_presence(
  p_uid uuid,
  p_pharmacy_id uuid,
  p_embedding jsonb,
  p_lat double precision,
  p_lng double precision
)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_pharmacy public.pharmacies;
  v_embedding extensions.vector;
  v_distance integer;
  v_best double precision;
begin
  select * into v_pharmacy from public.pharmacies where id = p_pharmacy_id;

  if not exists (select 1 from private.face_embeddings where user_id = p_uid) then
    return jsonb_build_object('result', 'no_face_enrolled');
  end if;

  v_embedding := private.to_embedding(p_embedding);
  if v_embedding is null then
    return jsonb_build_object('result', 'invalid_embedding');
  end if;

  -- 1. Location (computed here, never trusted from the client). demo_mode skips the radius.
  if p_lat is not null and p_lng is not null and p_lat between -90 and 90 and p_lng between -180 and 180
     and v_pharmacy.lat is not null and v_pharmacy.lng is not null then
    v_distance := round(private.distance_m(p_lat, p_lng, v_pharmacy.lat, v_pharmacy.lng));
  end if;

  if not v_pharmacy.demo_mode then
    if p_lat is null or p_lng is null or p_lat not between -90 and 90 or p_lng not between -180 and 180 then
      return jsonb_build_object('result', 'location_required');
    end if;
    if v_pharmacy.lat is null or v_pharmacy.lng is null then
      return jsonb_build_object('result', 'pharmacy_location_missing');
    end if;
    if v_distance > v_pharmacy.checkin_radius_m then
      return jsonb_build_object('result', 'too_far', 'distance_m', v_distance, 'radius_m', v_pharmacy.checkin_radius_m);
    end if;
  end if;

  -- 2. Face, 1:1 against this person's own references only: best cosine similarity.
  select max(1 - (f.embedding operator(extensions.<=>) v_embedding))
  into v_best
  from private.face_embeddings f
  where f.user_id = p_uid;

  if v_best is null or v_best < private.face_match_threshold() then
    return jsonb_build_object('result', 'face_mismatch');
  end if;

  return jsonb_build_object('result', 'ok', 'distance_m', v_distance, 'demo_mode', v_pharmacy.demo_mode);
end;
$$;

revoke all on function
  private.face_match_threshold(),
  private.max_face_references(),
  private.distance_m(double precision, double precision, double precision, double precision),
  private.to_embedding(jsonb),
  private.my_active_pharmacy(),
  private.verify_presence(uuid, uuid, jsonb, double precision, double precision)
from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- enroll_face: saves the current user's references (replaces the previous ones).
-- p_embeddings: JSON array of 1 to 10 arrays of 1024 numbers. Requires explicit consent.
-- -----------------------------------------------------------------------------
create function public.enroll_face(p_embeddings jsonb, p_consent boolean)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_item jsonb;
  v_vectors extensions.vector[] := '{}';
  v_vector extensions.vector;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  if p_consent is distinct from true then
    raise exception 'consent_required';
  end if;
  if private.my_active_pharmacy() is null then
    raise exception 'not_member';
  end if;
  if p_embeddings is null or jsonb_typeof(p_embeddings) <> 'array'
     or jsonb_array_length(p_embeddings) not between 1 and private.max_face_references() then
    raise exception 'invalid_embedding';
  end if;

  for v_item in select value from jsonb_array_elements(p_embeddings) loop
    v_vector := private.to_embedding(v_item);
    if v_vector is null then
      raise exception 'invalid_embedding';
    end if;
    v_vectors := v_vectors || v_vector;
  end loop;

  delete from private.face_embeddings where user_id = v_uid;
  insert into private.face_embeddings (user_id, embedding)
  select v_uid, v from unnest(v_vectors) as v;

  return jsonb_build_object('references', cardinality(v_vectors));
end;
$$;

-- -----------------------------------------------------------------------------
-- my_face_status: whether the current user has enrolled (never returns the data).
-- -----------------------------------------------------------------------------
create function public.my_face_status()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'enrolled', count(*) > 0,
    'references', count(*),
    'enrolled_at', max(created_at)
  )
  from private.face_embeddings
  where user_id = (select auth.uid());
$$;

-- -----------------------------------------------------------------------------
-- delete_my_face: removes all the current user's face data.
-- -----------------------------------------------------------------------------
create function public.delete_my_face()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_count integer;
begin
  if (select auth.uid()) is null then
    raise exception 'not_authenticated';
  end if;
  delete from private.face_embeddings where user_id = (select auth.uid());
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

-- -----------------------------------------------------------------------------
-- check_in / check_out: any active member (owner included), at their own pharmacy.
-- -----------------------------------------------------------------------------
create function public.check_in(p_embedding jsonb, p_lat double precision, p_lng double precision)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_pharmacy_id uuid;
  v_check jsonb;
  v_at timestamptz;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  v_pharmacy_id := private.my_active_pharmacy();
  if v_pharmacy_id is null then
    raise exception 'not_member';
  end if;
  if exists (select 1 from public.attendance
             where pharmacy_id = v_pharmacy_id and user_id = v_uid and check_out_at is null) then
    return jsonb_build_object('result', 'already_checked_in');
  end if;

  v_check := private.verify_presence(v_uid, v_pharmacy_id, p_embedding, p_lat, p_lng);
  if v_check ->> 'result' <> 'ok' then
    return v_check;
  end if;

  insert into public.attendance (pharmacy_id, user_id, lat, lng, distance_m, method)
  values (v_pharmacy_id, v_uid, p_lat, p_lng, (v_check ->> 'distance_m')::integer, 'face')
  returning check_in_at into v_at;

  -- The attendance trigger has just set pharmacy_status.is_open (Realtime → citizens).
  return v_check || jsonb_build_object('check_in_at', v_at);
exception
  when unique_violation then
    return jsonb_build_object('result', 'already_checked_in');
end;
$$;

create function public.check_out(p_embedding jsonb, p_lat double precision, p_lng double precision)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_pharmacy_id uuid;
  v_attendance_id uuid;
  v_check jsonb;
  v_at timestamptz;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  v_pharmacy_id := private.my_active_pharmacy();
  if v_pharmacy_id is null then
    raise exception 'not_member';
  end if;
  select id into v_attendance_id from public.attendance
  where pharmacy_id = v_pharmacy_id and user_id = v_uid and check_out_at is null;
  if v_attendance_id is null then
    return jsonb_build_object('result', 'not_checked_in');
  end if;

  v_check := private.verify_presence(v_uid, v_pharmacy_id, p_embedding, p_lat, p_lng);
  if v_check ->> 'result' <> 'ok' then
    return v_check;
  end if;

  update public.attendance set check_out_at = now()
  where id = v_attendance_id
  returning check_out_at into v_at;

  return v_check || jsonb_build_object('check_out_at', v_at);
end;
$$;

-- -----------------------------------------------------------------------------
-- set_pharmacy_settings: owner sets the clock-in radius and demo mode.
-- -----------------------------------------------------------------------------
create function public.set_pharmacy_settings(p_pharmacy_id uuid, p_checkin_radius_m integer, p_demo_mode boolean)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_checkin_radius_m is null or p_checkin_radius_m not between 10 and 5000 then
    raise exception 'invalid_radius';
  end if;
  if p_demo_mode is null then
    raise exception 'invalid_input';
  end if;

  update public.pharmacies
  set checkin_radius_m = p_checkin_radius_m, demo_mode = p_demo_mode
  where id = p_pharmacy_id;

  return jsonb_build_object('checkin_radius_m', p_checkin_radius_m, 'demo_mode', p_demo_mode);
end;
$$;

-- -----------------------------------------------------------------------------
-- Privileges: signed-in users only (each function checks the caller itself).
-- -----------------------------------------------------------------------------
revoke all on function
  public.enroll_face(jsonb, boolean),
  public.my_face_status(),
  public.delete_my_face(),
  public.check_in(jsonb, double precision, double precision),
  public.check_out(jsonb, double precision, double precision),
  public.set_pharmacy_settings(uuid, integer, boolean)
from public, anon;

grant execute on function
  public.enroll_face(jsonb, boolean),
  public.my_face_status(),
  public.delete_my_face(),
  public.check_in(jsonb, double precision, double precision),
  public.check_out(jsonb, double precision, double precision),
  public.set_pharmacy_settings(uuid, integer, boolean)
to authenticated;
