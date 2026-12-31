-- Dawaï — test of 090_login_guard. Paste into the SQL Editor (after 090) and run.
-- Everything it creates is rolled back; only the result table is returned. Expected: 13 rows, every one « نجح ».
create or replace function pg_temp.test_090()
returns table (test text, result text, detail text)
language plpgsql
as $fn$
declare
  names text[] := '{}';
  oks boolean[] := '{}';
  details text[] := '{}';
  step text := 'setup';
  e constant text := 't090@dawai.test';
  i integer; n integer; w integer;
begin
  begin
    step := 'five failures';
    for i in 1..4 loop
      perform public.login_attempt_begin(e, '192.0.2.1');
      w := public.login_attempt_failed(e, '192.0.2.1');
    end loop;
    names := array_append(names, '4 failures: not locked'::text); oks := array_append(oks, w = 0); details := array_append(details, w::text);
    n := public.login_attempt_begin(e, '192.0.2.1');
    w := public.login_attempt_failed(e, '192.0.2.1');
    names := array_append(names, '5th failure: 1 minute'::text); oks := array_append(oks, n = 0 and w between 55 and 60); details := array_append(details, w::text);
    n := public.login_attempt_begin('  T090@Dawai.test ', '192.0.2.1');
    names := array_append(names, 'locked, whatever the letter case'::text); oks := array_append(oks, n between 55 and 60); details := array_append(details, n::text);
    n := public.login_attempt_begin(e, '198.51.100.7');
    names := array_append(names, 'the same account from another IP is not locked'::text); oks := array_append(oks, n = 0); details := array_append(details, n::text);
    select count(*) into n from private.admin_log l where l.action = 'login_locked' and l.target = e;
    names := array_append(names, 'the lock is in the journal, once'::text); oks := array_append(oks, n = 1); details := array_append(details, n::text);

    step := 'escalation';
    update private.login_attempts set locked_until = now() - interval '1 second' where email = e and ip = '192.0.2.1';
    for i in 1..5 loop
      perform public.login_attempt_begin(e, '192.0.2.1');
      w := public.login_attempt_failed(e, '192.0.2.1');
    end loop;
    names := array_append(names, 'second round: 5 minutes'::text); oks := array_append(oks, w between 295 and 300); details := array_append(details, w::text);
    for n in 1..2 loop
      update private.login_attempts set locked_until = now() - interval '1 second' where email = e and ip = '192.0.2.1';
      for i in 1..5 loop
        perform public.login_attempt_begin(e, '192.0.2.1');
        w := public.login_attempt_failed(e, '192.0.2.1');
      end loop;
      names := array_append(names, format('round %s: 15 minutes, never more', n + 2)); oks := array_append(oks, w between 895 and 900); details := array_append(details, w::text);
    end loop;

    step := 'success resets';
    perform public.login_attempt_succeeded(e, '192.0.2.1');
    n := public.login_attempt_begin(e, '192.0.2.1');
    select a.level * 10 + a.failures into w from private.login_attempts a where a.email = e and a.ip = '192.0.2.1';
    names := array_append(names, 'success clears the count and the level'::text); oks := array_append(oks, n = 0 and w = 1); details := array_append(details, w::text);

    step := 'cancelled attempt';
    for i in 1..4 loop perform public.login_attempt_begin(e, '192.0.2.1'); end loop;
    perform public.login_attempt_cancelled(e, '192.0.2.1');
    select count(*) into n from private.login_attempts a where a.email = e and a.ip = '192.0.2.1' and a.failures = 4 and a.level = 0 and a.locked_until is null;
    names := array_append(names, 'an attempt that was not checked does not count, nor lock'::text); oks := array_append(oks, n = 1); details := array_append(details, n::text);

    step := 'a day later';
    update private.login_attempts set last_at = now() - interval '25 hours' where email = e;
    perform public.login_attempt_begin(e, '192.0.2.1');
    select a.failures into w from private.login_attempts a where a.email = e and a.ip = '192.0.2.1';
    names := array_append(names, 'forgotten after a day'::text); oks := array_append(oks, w = 1); details := array_append(details, w::text);

    step := 'privileges';
    names := array_append(names, 'anon and signed-in users cannot call the guard'::text);
    oks := array_append(oks, not (
      has_function_privilege('anon', 'public.login_attempt_begin(text, text)', 'execute')
      or has_function_privilege('authenticated', 'public.login_attempt_begin(text, text)', 'execute')
      or has_function_privilege('anon', 'public.login_attempt_failed(text, text)', 'execute')
      or has_function_privilege('authenticated', 'public.login_attempt_succeeded(text, text)', 'execute')
      or has_function_privilege('anon', 'public.login_attempt_cancelled(text, text)', 'execute')));
    details := array_append(details, ''::text);
    names := array_append(names, 'the Edge Function can'::text);
    oks := array_append(oks, has_function_privilege('service_role', 'public.login_attempt_begin(text, text)', 'execute'));
    details := array_append(details, ''::text);

    raise exception 'rollback_test';
  exception
    when others then
      if sqlerrm <> 'rollback_test' then
        names := array_append(names, 'UNEXPECTED ERROR (test stopped)'::text);
        oks := array_append(oks, false);
        details := array_append(details, format('SQLSTATE %s: %s (after: %s)', sqlstate, sqlerrm, step));
      end if;
  end;
  return query
    select u.n, case when u.ok then 'نجح' else 'فشل' end, u.d
    from unnest(names, oks, details) as u(n, ok, d);
end;
$fn$;
select * from pg_temp.test_090();
