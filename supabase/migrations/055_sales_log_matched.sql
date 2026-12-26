-- =============================================================================
-- Dawaï — 055_sales_log_matched
--   With a medicine name, sales_log_totals also returns what was sold of the matching medicines alone:
--   boxes, amount and profit (null for a worker), over the same sales as the other totals, which do not change.
-- Read only. Run once, as a whole, after 054. Then supabase/tests/055_sales_log_matched_test.sql.
-- =============================================================================

create or replace function public.sales_log_totals(
  p_pharmacy_id uuid, p_from date, p_to date, p_seller uuid default null, p_query text default null,
  p_ids uuid[] default null
)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_tz constant text := private.stats_time_zone();
  v_profit boolean;
  v_seller uuid := p_seller;
  v_like text;
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_member(p_pharmacy_id);
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from >= private.stats_max_days() then
    raise exception 'invalid_period';
  end if;
  v_profit := private.can_see_profit(p_pharmacy_id);
  if not v_profit then
    v_seller := (select auth.uid());
  end if;
  v_like := case when nullif(btrim(coalesce(p_query, '')), '') is null then null
                 else '%' || replace(replace(replace(btrim(p_query), '\', '\\'), '%', '\%'), '_', '\_') || '%' end;
  return (
    with keys as (
      select coalesce(s.cart_id, s.id) as k, max(s.sold_at) as at
      from private.sales s
      join public.medicines m on m.id = s.medicine_id
      where s.pharmacy_id = p_pharmacy_id
        and s.sold_at >= (p_from::timestamp at time zone v_tz) and s.sold_at < ((p_to + 1)::timestamp at time zone v_tz)
        and (v_seller is null or s.sold_by = v_seller)
        and (v_like is null or m.name ilike v_like escape '\')
        and (p_ids is null or coalesce(s.cart_id, s.id) = any (p_ids))
      group by coalesce(s.cart_id, s.id)
    ),
    tickets as (
      select k.k, (k.at at time zone v_tz)::date as day,
             max(s.source) as source,
             coalesce(sum(s.amount), 0) as total,
             coalesce(sum(s.discount), 0) as discount,
             coalesce(sum(s.amount) filter (where s.cart_id is null), 0) as unrecorded,
             sum(round(s.amount - s.quantity * s.unit_cost, 2))
               filter (where s.unit_cost is not null and s.unit_price is not null) as profit
      from keys k
      join private.sales s on s.pharmacy_id = p_pharmacy_id
        and (s.cart_id = k.k or (s.cart_id is null and s.id = k.k))
      group by k.k, k.at
    ),
    methods as (
      select p.method, sum(p.amount) as amount
      from tickets t
      join private.sale_payments p on p.ticket_id = t.k
      group by p.method
    ),
    days as (
      select t.day, count(*) as operations, sum(t.total) as total from tickets t group by t.day
    ),
    -- The lines of those sales that carry the searched name: what was sold of it alone.
    matched as (
      select count(distinct s.medicine_id) as medicines,
             coalesce(sum(s.quantity), 0) as boxes,
             coalesce(sum(s.amount), 0) as amount,
             sum(round(s.amount - s.quantity * s.unit_cost, 2))
               filter (where s.unit_cost is not null and s.unit_price is not null) as profit
      from keys k
      join private.sales s on s.pharmacy_id = p_pharmacy_id
        and (s.cart_id = k.k or (s.cart_id is null and s.id = k.k))
      join public.medicines m on m.id = s.medicine_id
      where m.name ilike v_like escape '\'
    )
    select jsonb_build_object(
      'operations', count(*),
      'sales', count(*) filter (where t.source <> 'reservation'),
      'reservations', count(*) filter (where t.source = 'reservation'),
      'total', coalesce(sum(t.total), 0),
      'discounts', coalesce(sum(t.discount), 0),
      'unrecorded', coalesce(sum(t.unrecorded), 0),
      'profit', case when v_profit then sum(t.profit) end,
      -- null without a medicine name.
      'matched', case when v_like is not null then (
        select jsonb_build_object('medicines', x.medicines, 'boxes', x.boxes, 'amount', x.amount,
                                  'profit', case when v_profit then x.profit end)
        from matched x) end,
      'methods', coalesce((select jsonb_agg(jsonb_build_object('method', m.method, 'amount', m.amount) order by m.method)
                           from methods m), '[]'::jsonb),
      'days', coalesce((select jsonb_agg(jsonb_build_object('day', d.day, 'operations', d.operations, 'total', d.total)
                                         order by d.day desc) from days d), '[]'::jsonb))
    from tickets t);
end;
$$;

revoke all on function public.sales_log_totals(uuid, date, date, uuid, text, uuid[]) from public, anon;
grant execute on function public.sales_log_totals(uuid, date, date, uuid, text, uuid[]) to authenticated;

notify pgrst, 'reload schema';
