-- Dawaï — test of 048_safeupdate_where. Paste into the SQL Editor (after 048) and run.
-- Everything it changes is rolled back; only the result table is returned. Expected: every row « نجح ».
-- It runs the two functions as a supervisor (so an UPDATE without WHERE would fail here only if safeupdate is active in the
-- session); it also checks the function source, which proves the fix whether or not safeupdate is loaded.
create or replace function pg_temp.test_048()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  adm uuid := gen_random_uuid();
  usr uuid := gen_random_uuid();
  as_adm text; as_usr text;
  j jsonb;
  got text;
  n int;
  src text;
begin
  begin
    insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data) values
      (adm, 't048.admin@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"Admin 048"}'),
      (usr, 't048.user@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"User 048"}');
    insert into private.admins (user_id) values (adm);
    as_adm := json_build_object('sub', adm, 'role', 'authenticated', 'is_anonymous', false, 'aal', 'aal2')::text;
    as_usr := json_build_object('sub', usr, 'role', 'authenticated', 'is_anonymous', false)::text;

    -- A. source check
    foreach src in array array['public.admin_set_payment_settings(numeric,text,text,text)', 'private.admin_set_pricing(numeric,numeric,numeric,text)'] loop
      names := array_append(names, ('source of ' || src || ' has an explicit WHERE on its UPDATE')::text);
      oks := array_append(oks, pg_get_functiondef(src::regprocedure) ~* 'where\s+true');
      details := array_append(details, src);
    end loop;

    -- B. payment settings, as the supervisor
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_adm, true);
    perform public.admin_set_payment_settings(1234.5, '22 45 67 89', '33445566', '44556677');
    j := public.admin_payment_settings();
    names := array_append(names, 'admin_set_payment_settings updates the single row (price and numbers read back)'::text);
    oks := array_append(oks, (j->>'price_mru')::numeric = 1234.5 and j->>'bankily_number' = '22456789'
                        and j->>'masrvi_number' = '33445566' and j->>'sedad_number' = '44556677');
    details := array_append(details, j::text);

    perform public.admin_set_payment_settings(1500, null, null, null);
    j := public.admin_payment_settings();
    names := array_append(names, 'a second call overwrites the same row (numbers cleared, still one row)'::text);
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.subscription_settings;
    oks := array_append(oks, (j->>'price_mru')::numeric = 1500 and j->>'bankily_number' is null and n = 1);
    details := array_append(details, j::text || ' / rows ' || n);

    -- C. pricing settings, as the supervisor
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_adm, true);
    perform public.admin_set_pricing(3000, 30, 12, 'up10');
    perform set_config('role', 'postgres', true);
    select count(*) into n from private.pricing_settings where threshold = 3000 and low_rate = 30 and high_rate = 12 and rounding_mode = 'up10'
      and updated_by = adm;
    names := array_append(names, 'admin_set_pricing updates the single row and records the supervisor'::text);
    oks := array_append(oks, n = 1 and (select count(*) from private.pricing_settings) = 1);
    details := array_append(details, 'matching rows ' || n);

    select count(*) into n from private.pricing_log where user_id = adm and scope = 'global';
    names := array_append(names, 'the global change is written to the pricing log'::text);
    oks := array_append(oks, n >= 1); details := array_append(details, 'log rows ' || n);

    -- D. still guarded
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', as_usr, true);
    got := '';
    begin perform public.admin_set_payment_settings(1, null, null, null); got := 'ok'; exception when others then got := sqlerrm; end;
    begin perform public.admin_set_pricing(3000, 30, 12, 'up10'); got := got || ' / ok'; exception when others then got := got || ' / ' || sqlerrm; end;
    names := array_append(names, 'a non-supervisor is still refused by both'::text);
    oks := array_append(oks, got = 'not_admin / not_admin'); details := array_append(details, got);

    perform set_config('role', 'postgres', true);
    raise exception 'test_rollback';
  exception when others then
    if sqlerrm <> 'test_rollback' then
      names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
      oks := array_append(oks, false);
      details := array_append(details, format('SQLSTATE %s: %s (after: %s)', sqlstate, sqlerrm,
        coalesce(names[array_length(names, 1)], 'setup')));
    end if;
  end;

  return query
    select t.t_name, case when t.t_ok then 'نجح' else 'فشل' end, t.t_detail
    from unnest(names, oks, details) with ordinality as t(t_name, t_ok, t_detail, t_i)
    order by t.t_i;
end;
$fn$;

select * from pg_temp.test_048();
