-- =============================================================================
-- Dawaï — 088_server_limits
--   Limits the screens already apply are now applied by the server, so calling an RPC directly cannot pass them.
--   1. The two hand-over RPCs of before 086 (no customer code) can no longer be executed. collect_reservation is the
--      only way. Nothing is dropped. To undo:
--        grant execute on function public.mark_reservation_collected(uuid),
--          public.mark_reservation_collected_here(uuid, jsonb, text) to authenticated;
--   2. Changing a price, adding a line and changing the payment method: only on a sale of today (Nouakchott), for
--      every role (error sale_not_today).
--   3. Returning or cancelling: 3 calendar days, the day of the sale included, for every role (error
--      return_too_late). A closed till as before: a worker is refused, the owner / co-owner confirms.
--   Functions only; no table and no data is touched.
-- Run once, as a whole, after 087. Then supabase/tests/088_server_limits_test.sql.
-- =============================================================================

-- 1. The old hand-over. Closing it without 086 would leave no way to hand a reservation over: refuse to run then.
do $check$
begin
  if to_regprocedure('public.collect_reservation(uuid,text,text,text,jsonb,text)') is null then
    raise exception '088 needs 086 (collect_reservation): paste 086 first';
  end if;
end;
$check$;

revoke execute on function public.mark_reservation_collected(uuid),
  public.mark_reservation_collected_here(uuid, jsonb, text) from public, anon, authenticated;

-- 2. Today only. Used by change_sale_price and add_sale_item (and the flags of the sales log).
create or replace function private.price_change_refusal(p_pharmacy_id uuid, p_ticket_id uuid)
returns text
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_ticket private.sale_tickets;
begin
  select * into v_ticket from private.sale_tickets where id = p_ticket_id and pharmacy_id = p_pharmacy_id;
  if not found then
    return 'sale_not_found';
  end if;
  if private.is_viewer(p_pharmacy_id) then
    return 'viewer_read_only';
  end if;
  if not private.is_owner(p_pharmacy_id)
     and (v_ticket.sold_by is distinct from (select auth.uid()) or not private.is_team_member(p_pharmacy_id)) then
    return 'not_your_sale';
  end if;
  if (v_ticket.sold_at at time zone private.stats_time_zone())::date <> private.today_nkc() then
    return 'sale_not_today';
  end if;
  if exists (select 1 from private.sale_invoices i where i.pharmacy_id = p_pharmacy_id and i.sale_key = p_ticket_id) then
    return 'sale_invoiced';
  end if;
  if not private.is_owner(p_pharmacy_id) and exists (select 1 from private.ticket_closes(p_ticket_id)) then
    return 'day_closed';
  end if;
  return null;
end;
$$;
revoke all on function private.price_change_refusal(uuid, uuid) from public, anon, authenticated;

-- Used by change_sale_payments (052, with the « given back » rule of 067).
create or replace function private.payment_change_refusal(p_ticket_id uuid)
returns text
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_ticket private.sale_tickets;
begin
  select * into v_ticket from private.sale_tickets where id = p_ticket_id;
  if not found or v_ticket.total <= 0 then
    return 'sale_not_found';
  end if;
  if exists (select 1 from private.sale_returns r where r.sale_key = p_ticket_id) then
    return 'sale_returned';
  end if;
  if private.is_viewer(v_ticket.pharmacy_id) then
    return 'viewer_read_only';
  end if;
  if not private.is_owner(v_ticket.pharmacy_id) and v_ticket.sold_by is distinct from (select auth.uid()) then
    return 'not_your_sale';
  end if;
  if (v_ticket.sold_at at time zone private.stats_time_zone())::date <> private.today_nkc() then
    return 'sale_not_today';
  end if;
  if not private.is_owner(v_ticket.pharmacy_id) and exists (select 1 from private.ticket_closes(p_ticket_id)) then
    return 'day_closed';
  end if;
  return null;
end;
$$;
revoke all on function private.payment_change_refusal(uuid) from public, anon, authenticated;

-- 3. The return window, for every role. Used by return_sale.
create or replace function private.return_refusal(p_pharmacy_id uuid, p_sale_key uuid)
returns text
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_seller uuid;
  v_at timestamptz;
  v_allowed boolean;
  v_owner boolean;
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
  v_owner := private.is_owner(p_pharmacy_id);
  if not v_owner then
    select s.worker_can_return into v_allowed from private.sale_settings s where s.pharmacy_id = p_pharmacy_id;
    if not coalesce(v_allowed, false) or not private.is_team_member(p_pharmacy_id) then
      return 'return_not_allowed';
    end if;
    if v_seller is distinct from (select auth.uid()) then
      return 'not_your_sale';
    end if;
  end if;
  if (v_at at time zone private.stats_time_zone())::date < private.today_nkc() - 2 then
    return 'return_too_late';
  end if;
  -- The owner / co-owner is not refused here: return_sale asks them to confirm.
  if not v_owner and private.sale_day_closed(p_pharmacy_id, p_sale_key) then
    return 'day_closed';
  end if;
  return null;
end;
$$;
revoke all on function private.return_refusal(uuid, uuid) from public, anon, authenticated;

notify pgrst, 'reload schema';
