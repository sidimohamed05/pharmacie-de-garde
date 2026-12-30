-- =============================================================================
-- Dawaï — 085_return_window
--   A worker may return or cancel his own sale for 3 calendar days, the day of the sale included (Nouakchott),
--   instead of the number of hours of the setting (24 by default). Unchanged: the owner and the co-owner, the
--   permission « workers may return », own sales only, and the closed till (a worker is still refused).
--   One function replaced; no table and no data is touched.
-- Run once, as a whole, after 084. Then supabase/tests/085_return_window_test.sql.
-- =============================================================================

create or replace function private.return_refusal(p_pharmacy_id uuid, p_sale_key uuid)
returns text
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_seller uuid;
  v_at timestamptz;
  v_allowed boolean;
begin
  select s.sold_by, s.sold_at into v_seller, v_at from private.sales s
  where s.pharmacy_id = p_pharmacy_id and (s.cart_id = p_sale_key or (s.cart_id is null and s.id = p_sale_key))
  limit 1;
  if not found then
    return 'sale_not_found';
  end if;
  if private.is_viewer(p_pharmacy_id) then
    return 'viewer_read_only';
  end if;
  if private.is_owner(p_pharmacy_id) then
    return null;
  end if;
  select s.worker_can_return into v_allowed from private.sale_settings s where s.pharmacy_id = p_pharmacy_id;
  if not coalesce(v_allowed, false) or not private.is_team_member(p_pharmacy_id) then
    return 'return_not_allowed';
  end if;
  if v_seller is distinct from (select auth.uid()) then
    return 'not_your_sale';
  end if;
  if (v_at at time zone private.stats_time_zone())::date < private.today_nkc() - 2 then
    return 'return_too_late';
  end if;
  if private.sale_day_closed(p_pharmacy_id, p_sale_key) then
    return 'day_closed';
  end if;
  return null;
end;
$$;
revoke all on function private.return_refusal(uuid, uuid) from public, anon, authenticated;

notify pgrst, 'reload schema';
