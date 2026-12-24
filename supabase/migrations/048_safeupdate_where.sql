-- 048 — single-row settings updates get an explicit WHERE (Supabase loads pg_safeupdate: « UPDATE requires a WHERE clause », 21000).
-- Production was already fixed by hand for public.admin_set_payment_settings (added « where true »); this file makes the repo match
-- and fixes the same flaw in private.admin_set_pricing (046), the only other function whose UPDATE/DELETE had no WHERE.
-- Audit of 001–047: the other WHERE-less statements are top-level, already-run migration steps (020 « update medicines set name = name »,
-- 035 / 038 « update private.subscription_settings … »), not functions; they are not re-run.
-- Bodies are unchanged except « where true ». create or replace keeps the existing grants.
-- Paste after 047. Test: supabase/tests/048_safeupdate_where_test.sql.

-- public.admin_set_payment_settings (from 035)
create or replace function public.admin_set_payment_settings(p_price_mru numeric, p_bankily text, p_masrvi text, p_sedad text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_old jsonb;
  v_new jsonb;
  v_b text := nullif(regexp_replace(translate(coalesce(p_bankily, ''), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\D', '', 'g'), '');
  v_m text := nullif(regexp_replace(translate(coalesce(p_masrvi, ''), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\D', '', 'g'), '');
  v_s text := nullif(regexp_replace(translate(coalesce(p_sedad, ''), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\D', '', 'g'), '');
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  if p_price_mru is null or p_price_mru < 0 or p_price_mru > 100000000 then
    raise exception 'invalid_price';
  end if;
  if (v_b is not null and v_b !~ '^[0-9]{4,20}$') or (v_m is not null and v_m !~ '^[0-9]{4,20}$')
     or (v_s is not null and v_s !~ '^[0-9]{4,20}$') then
    raise exception 'invalid_number';
  end if;
  select jsonb_build_object('price_mru', annual_price_mru, 'bankily_number', bankily_number, 'masrvi_number', masrvi_number,
                            'sedad_number', sedad_number) into v_old from private.subscription_settings;
  update private.subscription_settings
  set annual_price_mru = round(p_price_mru, 2), bankily_number = v_b, masrvi_number = v_m, sedad_number = v_s
  where true;
  v_new := jsonb_build_object('price_mru', round(p_price_mru, 2), 'bankily_number', v_b, 'masrvi_number', v_m, 'sedad_number', v_s);
  if v_new is distinct from v_old then
    perform private.log_admin('payment_settings', null, null, jsonb_build_object('before', v_old, 'after', v_new));
  end if;
end;
$$;

-- private.admin_set_pricing (from 046; public.admin_set_pricing calls it)
create or replace function private.admin_set_pricing(p_threshold numeric, p_low_rate numeric, p_high_rate numeric, p_rounding numeric)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_before jsonb := private.pricing_rules(null);
begin
  perform private.assert_admin();
  if p_threshold is null or p_threshold <= 0 or p_threshold > 100000000 or p_threshold <> round(p_threshold, 2)
     or p_low_rate is null or p_low_rate < 0 or p_low_rate > 500 or p_low_rate <> round(p_low_rate, 2)
     or p_high_rate is null or p_high_rate < 0 or p_high_rate > 500 or p_high_rate <> round(p_high_rate, 2)
     or p_rounding is null or p_rounding < 0 or p_rounding > 100000 or p_rounding <> round(p_rounding, 2) then
    raise exception 'invalid_rate';
  end if;
  update private.pricing_settings
  set threshold = p_threshold, low_rate = p_low_rate, high_rate = p_high_rate, rounding = p_rounding,
      updated_at = now(), updated_by = (select auth.uid())
  where true;
  perform private.log_admin('pricing_defaults', null, 'global',
    jsonb_build_object('before', v_before, 'after', private.pricing_rules(null)));
  insert into private.pricing_log (scope, user_id, before, after)
  values ('global', (select auth.uid()), v_before, private.pricing_rules(null));
  return private.pricing_rules(null);
end;
$$;

notify pgrst, 'reload schema';
