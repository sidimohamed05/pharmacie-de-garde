-- =============================================================================
-- Dawaï — 017_face_devices
-- The same face seen by a phone and by a laptop webcam can fall under the match
-- threshold, and enroll_face replaced every reference: enrolling on one device broke the
-- other. References are now kept per device, 3 devices at most.
--
-- - enroll_face(embeddings, consent, device, kind): replaces the references of THIS device
--   only. The two new arguments have defaults, so the app already online keeps working.
--   References saved before 017 have no device (null): they are kept, as one more device.
-- - my_face_status() also returns the devices (id, kind, date, never the face data).
-- - delete_my_face_device(device): removes one device (null = the references from before 017).
--   delete_my_face() is unchanged: it still removes everything.
-- - check_in / check_out are unchanged: they already take the best match among all the
--   user's references. The threshold stays at 0.65.
-- Run once, as a whole.
-- =============================================================================

alter table private.face_embeddings
  add column device_id uuid,  -- random id made by the browser, not a hardware identifier
  add column device_kind text check (device_kind in ('phone', 'computer'));

create function private.max_face_devices()
returns integer
language sql immutable set search_path = ''
as $$ select 3 $$;
revoke all on function private.max_face_devices() from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- enroll_face: new arguments, so the 015 wrapper and its original are replaced by one
-- function with the anonymous guard in its own body (same rule as 016).
-- Errors: anonymous_not_allowed, not_authenticated, consent_required, not_member,
-- invalid_embedding, invalid_device, too_many_devices.
-- -----------------------------------------------------------------------------
drop function public.enroll_face(jsonb, boolean);
drop function private.enroll_face(jsonb, boolean);

create function public.enroll_face(
  p_embeddings jsonb,
  p_consent boolean,
  p_device_id uuid default null,
  p_device_kind text default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_item jsonb;
  v_vectors extensions.vector[] := '{}';
  v_vector extensions.vector;
  v_others integer;
begin
  perform private.assert_not_anonymous();
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  if p_consent is distinct from true then
    raise exception 'consent_required';
  end if;
  if private.my_active_pharmacy() is null then
    raise exception 'not_member';
  end if;
  if p_device_kind is not null and p_device_kind not in ('phone', 'computer') then
    raise exception 'invalid_device';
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
    v_vectors := array_append(v_vectors, v_vector);
  end loop;

  -- One enrollment at a time per person, so two devices cannot both take the last place.
  perform 1 from public.profiles where id = v_uid for update;

  select count(*) into v_others
  from (select distinct device_id from private.face_embeddings
        where user_id = v_uid and device_id is distinct from p_device_id) as d;
  if v_others >= private.max_face_devices() then
    raise exception 'too_many_devices';
  end if;

  delete from private.face_embeddings
  where user_id = v_uid and device_id is not distinct from p_device_id;
  insert into private.face_embeddings (user_id, embedding, device_id, device_kind)
  select v_uid, v, p_device_id, p_device_kind from unnest(v_vectors) as v;

  return jsonb_build_object('references', cardinality(v_vectors), 'devices', v_others + 1);
end;
$$;

comment on function public.enroll_face(jsonb, boolean, uuid, text) is
  'Refuses anonymous users (017), then saves the face references of one device (3 devices at most).';

revoke all on function public.enroll_face(jsonb, boolean, uuid, text) from public, anon;
grant execute on function public.enroll_face(jsonb, boolean, uuid, text) to authenticated;

-- -----------------------------------------------------------------------------
-- my_face_status: same signature, so the 015 wrapper stays. Adds `devices`, `max_devices`.
-- -----------------------------------------------------------------------------
create or replace function private.my_face_status()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  with d as (
    select device_id, max(device_kind) as kind, count(*) as refs, max(created_at) as enrolled_at
    from private.face_embeddings
    where user_id = (select auth.uid())
    group by device_id
  )
  select jsonb_build_object(
    'enrolled', count(*) > 0,
    'references', coalesce(sum(refs), 0),
    'enrolled_at', max(enrolled_at),
    'devices', coalesce(
      jsonb_agg(jsonb_build_object('device_id', device_id, 'kind', kind, 'enrolled_at', enrolled_at) order by enrolled_at),
      '[]'::jsonb),
    'max_devices', private.max_face_devices()
  )
  from d;
$$;

-- -----------------------------------------------------------------------------
-- delete_my_face_device: returns how many references were removed (0 = unknown device).
-- -----------------------------------------------------------------------------
create function public.delete_my_face_device(p_device_id uuid)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_count integer;
begin
  perform private.assert_not_anonymous();
  if (select auth.uid()) is null then
    raise exception 'not_authenticated';
  end if;
  delete from private.face_embeddings
  where user_id = (select auth.uid()) and device_id is not distinct from p_device_id;
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

comment on function public.delete_my_face_device(uuid) is
  'Refuses anonymous users (017), then removes the caller''s face references of one device.';

revoke all on function public.delete_my_face_device(uuid) from public, anon;
grant execute on function public.delete_my_face_device(uuid) to authenticated;

notify pgrst, 'reload schema';
