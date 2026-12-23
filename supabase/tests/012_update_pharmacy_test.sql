-- Dawaï — test of 012_update_pharmacy. Paste into the SQL Editor (after 012) and run.
-- Everything it creates is rolled back; only the result table is returned.
create or replace function pg_temp.test_012()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  a uuid := gen_random_uuid();  -- owner
  w uuid := gen_random_uuid();  -- active worker
  x uuid := gen_random_uuid();  -- owner of another pharmacy
  ph uuid;
  r jsonb;
  got text;
  v public.pharmacies;
  n int;
begin
  begin
    update private.subscription_settings set trial_days = 90;   -- 038: new sign-ups start without a trial; these tests need one
    insert into auth.users (id, email, aud, role, raw_user_meta_data) values
      (a, 't012.owner@dawai.test',  'authenticated', 'authenticated', '{"full_name":"Owner"}'),
      (w, 't012.worker@dawai.test', 'authenticated', 'authenticated', '{"full_name":"Worker"}'),
      (x, 't012.other@dawai.test',  'authenticated', 'authenticated', '{"full_name":"Other"}');

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    ph := (public.create_pharmacy('Pharmacie Test 012', 'ksar', 'Rue 1', '+22222456789', null, 18.1, -15.98, null) ->> 'id')::uuid;

    perform set_config('role', 'postgres', true);
    insert into public.pharmacy_members (pharmacy_id, user_id, role, status) values (ph, w, 'worker', 'active');
    perform set_config('role', 'authenticated', true);

    -- ---------- owner edits ----------
    r := public.update_pharmacy(ph, '  Pharmacie Renommée  ', 'tevragh_zeina', '   ', '+222 22 11 22 33', '+222 44 55 66 77',
                                18.0995, -15.9725, ' https://maps.app.goo.gl/abc ');
    perform set_config('role', 'postgres', true);
    select * into v from public.pharmacies where id = ph;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'owner saves new details'::text); oks := array_append(oks, v.name = 'Pharmacie Renommée' and v.quartier = 'tevragh_zeina' and v.lat = 18.0995 and v.lng = -15.9725);
    details := array_append(details, (r::text)::text);
    names := array_append(names, 'phone and WhatsApp cleaned to +222XXXXXXXX'::text); oks := array_append(oks, v.phone = '+22222112233' and v.whatsapp = '+22244556677'); details := array_append(details, (v.phone || ' / ' || v.whatsapp)::text);
    names := array_append(names, 'blank address -> empty, link trimmed'::text); oks := array_append(oks, v.address is null and v.maps_url = 'https://maps.app.goo.gl/abc'); details := array_append(details, (coalesce(v.maps_url, 'null'))::text);

    r := public.update_pharmacy(ph, 'Pharmacie Renommée', 'tevragh_zeina', null, '+22222112233', null, 18.0995, -15.9725, null);
    names := array_append(names, 'WhatsApp can be removed'::text); oks := array_append(oks, r -> 'whatsapp' = 'null'::jsonb); details := array_append(details, (r::text)::text);

    -- ---------- same rules as creation ----------
    begin perform public.update_pharmacy(ph, ' a ', 'ksar', null, '+22222112233', null, 18.1, -15.98, null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'name too short'::text); oks := array_append(oks, got = 'invalid_name'); details := array_append(details, got::text);

    begin perform public.update_pharmacy(ph, repeat('n', 121), 'ksar', null, '+22222112233', null, 18.1, -15.98, null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'name too long'::text); oks := array_append(oks, got = 'invalid_name'); details := array_append(details, got::text);

    begin perform public.update_pharmacy(ph, 'Pharmacie X', 'paris', null, '+22222112233', null, 18.1, -15.98, null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'unknown quartier'::text); oks := array_append(oks, got = 'invalid_quartier'); details := array_append(details, got::text);

    begin perform public.update_pharmacy(ph, 'Pharmacie X', null, null, '+22222112233', null, 18.1, -15.98, null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'missing quartier'::text); oks := array_append(oks, got = 'invalid_quartier'); details := array_append(details, got::text);

    begin perform public.update_pharmacy(ph, 'Pharmacie X', 'ksar', null, '2211223', null, 18.1, -15.98, null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'invalid phone'::text); oks := array_append(oks, got = 'invalid_phone'); details := array_append(details, got::text);

    begin perform public.update_pharmacy(ph, 'Pharmacie X', 'ksar', null, null, null, 18.1, -15.98, null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'phone required'::text); oks := array_append(oks, got = 'invalid_phone'); details := array_append(details, got::text);

    begin perform public.update_pharmacy(ph, 'Pharmacie X', 'ksar', null, '+22222112233', '+2224455', 18.1, -15.98, null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'invalid WhatsApp'::text); oks := array_append(oks, got = 'invalid_whatsapp'); details := array_append(details, got::text);

    begin perform public.update_pharmacy(ph, 'Pharmacie X', 'ksar', null, '+22222112233', null, null, -15.98, null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'location required'::text); oks := array_append(oks, got = 'location_required'); details := array_append(details, got::text);

    begin perform public.update_pharmacy(ph, 'Pharmacie X', 'ksar', null, '+22222112233', null, 95, -15.98, null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'latitude out of range'::text); oks := array_append(oks, got = 'location_required'); details := array_append(details, got::text);

    -- ---------- who may edit ----------
    perform set_config('request.jwt.claims', json_build_object('sub', w, 'role', 'authenticated')::text, true);
    begin perform public.update_pharmacy(ph, 'Hack', 'ksar', null, '+22222112233', null, 18.1, -15.98, null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'worker cannot edit'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got::text);

    perform set_config('request.jwt.claims', json_build_object('sub', x, 'role', 'authenticated')::text, true);
    perform public.create_pharmacy('Other 012', 'ksar', null, '+22222456780', null, 18.1, -15.98, null);
    begin perform public.update_pharmacy(ph, 'Hack', 'ksar', null, '+22222112233', null, 18.1, -15.98, null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'another owner cannot edit'::text); oks := array_append(oks, got = 'not_owner'); details := array_append(details, got::text);

    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    begin update public.pharmacies set phone = 'not a phone' where id = ph; got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'direct UPDATE refused (only the RPC)'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got::text);

    perform public.set_pharmacy_settings(ph, 150, false);
    perform set_config('role', 'postgres', true);
    select * into v from public.pharmacies where id = ph;
    perform set_config('role', 'authenticated', true);
    names := array_append(names, 'settings RPC still works (radius 150)'::text); oks := array_append(oks, v.checkin_radius_m = 150); details := array_append(details, (v.checkin_radius_m::text)::text);

    -- ---------- citizens ----------
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    select count(*) into n from public.pharmacies where id = ph and name = 'Pharmacie Renommée' and quartier = 'tevragh_zeina';
    names := array_append(names, 'citizens see the new details'::text); oks := array_append(oks, n = 1); details := array_append(details, (n::text)::text);
    begin perform public.update_pharmacy(ph, 'Hack', 'ksar', null, '+22222112233', null, 18.1, -15.98, null); got := 'no error'; exception when others then got := sqlerrm; end;
    names := array_append(names, 'anon cannot edit'::text); oks := array_append(oks, got like 'permission denied%'); details := array_append(details, got::text);

    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text); oks := array_append(oks, false); details := array_append(details, sqlerrm::text);
    end if;
  end;

  return query
    select t.t_name, case when t.t_ok then 'نجح' else 'فشل' end, t.t_detail
    from unnest(names, oks, details) with ordinality as t(t_name, t_ok, t_detail, t_i)
    order by t.t_i;
end;
$fn$;

select * from pg_temp.test_012();
