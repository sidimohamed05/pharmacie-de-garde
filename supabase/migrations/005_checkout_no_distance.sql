-- =============================================================================
-- Dawaï — 005_checkout_no_distance
-- Clocking out no longer requires being near the pharmacy (someone who forgot
-- could otherwise leave the pharmacy shown "open"). The face is still required.
-- check_in is unchanged (distance + face).
-- =============================================================================

-- Face-only check (1:1 against the person's own references, best cosine similarity).
create function private.verify_face(p_uid uuid, p_embedding jsonb)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_embedding extensions.vector;
  v_best double precision;
begin
  if not exists (select 1 from private.face_embeddings where user_id = p_uid) then
    return jsonb_build_object('result', 'no_face_enrolled');
  end if;
  v_embedding := private.to_embedding(p_embedding);
  if v_embedding is null then
    return jsonb_build_object('result', 'invalid_embedding');
  end if;

  select max(1 - (f.embedding operator(extensions.<=>) v_embedding))
  into v_best
  from private.face_embeddings f
  where f.user_id = p_uid;

  if v_best is null or v_best < private.face_match_threshold() then
    return jsonb_build_object('result', 'face_mismatch');
  end if;
  return jsonb_build_object('result', 'ok');
end;
$$;

revoke all on function private.verify_face(uuid, jsonb) from public, anon, authenticated;

-- Same signature as 004 (p_lat / p_lng are accepted and ignored), so the app needs no change.
create or replace function public.check_out(p_embedding jsonb, p_lat double precision, p_lng double precision)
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

  v_check := private.verify_face(v_uid, p_embedding);
  if v_check ->> 'result' <> 'ok' then
    return v_check;
  end if;

  update public.attendance set check_out_at = now()
  where id = v_attendance_id
  returning check_out_at into v_at;

  return v_check || jsonb_build_object('check_out_at', v_at);
end;
$$;

-- create or replace keeps the existing grants; restated for clarity.
revoke all on function public.check_out(jsonb, double precision, double precision) from public, anon;
grant execute on function public.check_out(jsonb, double precision, double precision) to authenticated;
