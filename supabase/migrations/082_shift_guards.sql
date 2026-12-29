-- =============================================================================
-- Dawaï — 082_shift_guards (work shifts, step 4: the closed till, shift by shift)
--   A closing of one shift (081) locks that shift only; a closing of the whole day (shift_no null) locks the day, as
--   before. Three helpers decide it, so returns (067), payment changes (052), price changes (077, 079), added items
--   (078) and cancelled purchase invoices follow without being rewritten:
--     private.ticket_closes      the closings that cover a sale: those of its shift.
--     private.sale_day_closed    a return: closed if the sale's shift is, or the shift open now (the money goes out).
--     private.move_closes        money moving now changes what the closings of the shift open now expected.
-- Run once, as a whole, after 081. Then supabase/tests/082_shift_guards_test.sql.
-- =============================================================================

-- Is the till closed at this moment, for this person's money (the whole pharmacy's closing, or his own)?
create function private.till_is_closed(p_pharmacy_id uuid, p_at timestamptz, p_user uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from private.cash_closes c
    where c.pharmacy_id = p_pharmacy_id and c.day = (p_at at time zone private.stats_time_zone())::date
      and (not c.own_only or c.seller_id = p_user)
      and (c.shift_no is null or c.shift_no = (select s.shift_no from private.shift_of(p_pharmacy_id, p_at) s)))
$$;
revoke all on function private.till_is_closed(uuid, timestamptz, uuid) from public, anon, authenticated;

create or replace function private.ticket_closes(p_ticket_id uuid)
returns table (close_id uuid, closed_at timestamptz)
language sql stable security definer set search_path = ''
as $$
  select c.id, c.closed_at
  from private.sale_tickets t
  join private.cash_closes c on c.pharmacy_id = t.pharmacy_id
    and c.day = (t.sold_at at time zone private.stats_time_zone())::date
  where t.id = p_ticket_id and (not c.own_only or c.seller_id = t.sold_by)
    and (c.shift_no is null or c.shift_no = (select s.shift_no from private.shift_of(t.pharmacy_id, t.sold_at) s))
$$;

create or replace function private.sale_day_closed(p_pharmacy_id uuid, p_sale_key uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from private.sales s
    where s.pharmacy_id = p_pharmacy_id and (s.cart_id = p_sale_key or (s.cart_id is null and s.id = p_sale_key))
      and private.till_is_closed(p_pharmacy_id, s.sold_at, s.sold_by))
    or private.till_is_closed(p_pharmacy_id, now(), (select auth.uid()));
$$;

drop function private.day_is_closed(uuid, date, uuid);

-- Same arguments as before (its callers pass today): of that day's closings, those of the shift open now.
create or replace function private.move_closes(p_pharmacy_id uuid, p_day date, p_user uuid, p_method text, p_delta numeric)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_shift integer;
  v_close uuid;
  v_n integer := 0;
begin
  select s.shift_no into v_shift from private.shift_of(p_pharmacy_id, now()) s;
  for v_close in
    select c.id from private.cash_closes c
    where c.pharmacy_id = p_pharmacy_id and c.day = p_day and (not c.own_only or c.seller_id = p_user)
      and (c.shift_no is null or c.shift_no = v_shift)
  loop
    insert into private.cash_close_lines as l (close_id, method, expected, counted)
    values (v_close, p_method, p_delta, case when p_method = 'cash' then 0 else p_delta end)
    on conflict (close_id, method) do update
      set expected = l.expected + excluded.expected,
          counted = case when l.method <> 'cash' and not l.typed then l.expected + excluded.expected else l.counted end;
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;

notify pgrst, 'reload schema';
