-- =============================================================================
-- Dawaï — 040_group_dashboard
-- For a supervisor (viewer) or an owner of several pharmacies:
--   1. pharmacy_transactions: read-only sales log (sales + collected reservations), filters by period,
--      seller and medicine name, paged. Every active member reads it; purchase price and profit only
--      where private.can_see_profit (owner, viewer) — a worker gets nulls.
--   2. pharmacy_sellers: who sold in the period (the seller filter).
--   3. pharmacies_group_summary(from, to): one row per active pharmacy of the account, for a period.
--      A pharmacy without paid access (none / expired / suspended) is listed with its state and NO
--      figure (every number is null). Money only for owner / viewer (private.can_see_profit).
--   4. my_pharmacies_summary (037) is replaced: same columns + state / has_access, and a locked pharmacy
--      returns no figure (037 returned today's revenue whatever the state).
-- Run once, as a whole, after 039. Then supabase/tests/040_group_dashboard_test.sql.
-- Errors: not_member, subscription_inactive, invalid_period, invalid_limit (DataError 'rejected').
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Transactions log
-- -----------------------------------------------------------------------------
create function private.pharmacy_transactions(
  p_pharmacy_id uuid, p_from date, p_to date,
  p_seller uuid default null, p_query text default null, p_limit integer default 100, p_offset integer default 0
)
returns table (sale_id uuid, sold_at timestamptz, medicine_id uuid, name text, form text, quantity integer,
               unit_price numeric, amount numeric, source text, seller_id uuid, seller text,
               unit_cost numeric, cost numeric, profit numeric, total_count bigint)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_tz constant text := private.stats_time_zone();
  v_profit boolean;
  v_like text;
begin
  perform private.assert_paid_member(p_pharmacy_id);
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from >= private.stats_max_days() then
    raise exception 'invalid_period';
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 500 or p_offset is null or p_offset < 0 then
    raise exception 'invalid_limit';
  end if;
  v_profit := private.can_see_profit(p_pharmacy_id);
  v_like := case when nullif(btrim(coalesce(p_query, '')), '') is null then null
                 else '%' || replace(replace(replace(btrim(p_query), '\', '\\'), '%', '\%'), '_', '\_') || '%' end;
  return query
    select s.id, s.sold_at, s.medicine_id, m.name, m.form, s.quantity, s.unit_price, s.amount, s.source,
           s.sold_by, coalesce(nullif(pr.full_name, ''), pr.email),
           case when v_profit then s.unit_cost end,
           case when v_profit and s.unit_cost is not null then round(s.quantity * s.unit_cost, 2) end,
           case when v_profit and s.unit_cost is not null and s.unit_price is not null
                then round(s.amount - s.quantity * s.unit_cost, 2) end,
           count(*) over ()
    from private.sales s
    join public.medicines m on m.id = s.medicine_id
    left join public.profiles pr on pr.id = s.sold_by
    where s.pharmacy_id = p_pharmacy_id
      and s.sold_at >= (p_from::timestamp at time zone v_tz) and s.sold_at < ((p_to + 1)::timestamp at time zone v_tz)
      and (p_seller is null or s.sold_by = p_seller)
      and (v_like is null or m.name ilike v_like escape '\')
    order by s.sold_at desc, s.id
    limit p_limit offset p_offset;
end;
$$;

create function public.pharmacy_transactions(
  p_pharmacy_id uuid, p_from date, p_to date,
  p_seller uuid default null, p_query text default null, p_limit integer default 100, p_offset integer default 0
)
returns table (sale_id uuid, sold_at timestamptz, medicine_id uuid, name text, form text, quantity integer,
               unit_price numeric, amount numeric, source text, seller_id uuid, seller text,
               unit_cost numeric, cost numeric, profit numeric, total_count bigint)
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return query select * from private.pharmacy_transactions(p_pharmacy_id, p_from, p_to, p_seller, p_query, p_limit, p_offset);
end;
$$;
comment on function public.pharmacy_transactions(uuid, date, date, uuid, text, integer, integer) is
  'Read-only sales log, newest first. Any active member of a pharmacy with paid access; cost and profit only for owner / viewer.';

-- Who sold in the period (summary table: cheap even with millions of sales). Names for the filter.
create function private.pharmacy_sellers(p_pharmacy_id uuid, p_from date, p_to date)
returns table (user_id uuid, name text, sales integer)
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_paid_member(p_pharmacy_id);
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from >= private.stats_max_days() then
    raise exception 'invalid_period';
  end if;
  return query
    select h.sold_by, coalesce(nullif(pr.full_name, ''), pr.email), sum(h.sales_count)::integer
    from private.sales_hourly h
    left join public.profiles pr on pr.id = h.sold_by
    where h.pharmacy_id = p_pharmacy_id and h.day between p_from and p_to and h.sold_by is not null
    group by h.sold_by, pr.full_name, pr.email
    order by 3 desc, 2, 1;
end;
$$;

create function public.pharmacy_sellers(p_pharmacy_id uuid, p_from date, p_to date)
returns table (user_id uuid, name text, sales integer)
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return query select * from private.pharmacy_sellers(p_pharmacy_id, p_from, p_to);
end;
$$;

-- -----------------------------------------------------------------------------
-- 2. Group dashboard
-- -----------------------------------------------------------------------------
create function private.pharmacies_group_summary(p_from date, p_to date)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_low constant integer := private.pro_low_stock();
  v_soon date := private.today_nkc() + make_interval(months => private.expiry_soon_months());
  v_tz constant text := private.stats_time_zone();
  v_start timestamptz;
  v_end timestamptz;
begin
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from >= private.stats_max_days() then
    raise exception 'invalid_period';
  end if;
  v_start := p_from::timestamp at time zone v_tz;
  v_end := (p_to + 1)::timestamp at time zone v_tz;

  return coalesce((
    select jsonb_agg(row_json order by sort_profit desc nulls last, sort_name, sort_id)
    from (
      select
        coalesce(case when st.has_access and st.money then c.profit end, -1e18) as sort_profit, p.name as sort_name, p.id as sort_id,
        jsonb_build_object(
          'pharmacy_id', p.id, 'name', p.name, 'quartier', p.quartier, 'role', m.role,
          'state', st.state, 'has_access', st.has_access,
          'subscription_ends_at', case when st.state in ('trial', 'active', 'grace') then sub.ends_at end,
          'is_open', coalesce(s.is_open, false),
          -- Figures: only with paid access. Money: only where profit is visible (owner, viewer).
          'sales', case when st.has_access then coalesce(c.sales, 0) end,
          'boxes', case when st.has_access then coalesce(c.boxes, 0) end,
          'revenue', case when st.has_access and st.money then coalesce(c.revenue, 0) end,
          'profit', case when st.has_access and st.money then coalesce(c.profit, 0) end,
          'cost', case when st.has_access and st.money then coalesce(c.cost, 0) end,
          'uncosted_sales', case when st.has_access and st.money then coalesce(c.uncosted, 0) end,
          'reservations', case when st.has_access then coalesce(r.total, 0) end,
          'reservations_collected', case when st.has_access then coalesce(r.collected, 0) end,
          'low_stock', case when st.has_access then coalesce(k.low, 0) end,
          'out_stock', case when st.has_access then coalesce(k.out, 0) end,
          'expiring_soon', case when st.has_access then coalesce(e.soon, 0) end,
          'expired', case when st.has_access then coalesce(e.expired, 0) end,
          'present_now', case when st.has_access
                              then (select count(*) from public.attendance a where a.pharmacy_id = p.id and a.check_out_at is null) end
        ) as row_json
      from public.pharmacy_members m
      join public.pharmacies p on p.id = m.pharmacy_id
      left join public.pharmacy_status s on s.pharmacy_id = p.id
      left join private.subscriptions sub on sub.pharmacy_id = p.id
      cross join lateral (
        select private.pharmacy_state(p.id) as state,
               private.pharmacy_has_paid_access(p.id) as has_access,
               private.can_see_profit(p.id) as money
      ) st
      left join lateral (
        select sum(d.sales_count)::integer as sales, sum(d.units)::integer as boxes,
               coalesce(sum(d.revenue) filter (where d.sales_count > d.unpriced_count), 0) as revenue,
               coalesce(sum(d.costed_revenue) - sum(d.cost), 0) as profit,
               coalesce(sum(d.cost), 0) as cost,
               coalesce(sum(d.sales_count - d.costed_count), 0)::integer as uncosted
        from private.sales_daily d
        where st.has_access and d.pharmacy_id = p.id and d.day between p_from and p_to
      ) c on true
      left join lateral (
        select count(*)::integer as total,
               (count(*) filter (where private.reservation_status(x.status, x.expires_at) = 'collected'))::integer as collected
        from public.reservations x
        where st.has_access and x.pharmacy_id = p.id and x.created_at >= v_start and x.created_at < v_end
      ) r on true
      left join lateral (
        select (count(*) filter (where i.quantity between 1 and v_low))::integer as low,
               (count(*) filter (where i.quantity = 0))::integer as out
        from public.inventory i where st.has_access and i.pharmacy_id = p.id
      ) k on true
      left join lateral (
        select (count(distinct b.medicine_id) filter (where b.expires_on >= private.today_nkc() and b.expires_on <= v_soon))::integer as soon,
               (count(distinct b.medicine_id) filter (where b.expires_on < private.today_nkc()))::integer as expired
        from private.stock_batches b where st.has_access and b.pharmacy_id = p.id and b.quantity > 0
      ) e on true
      where m.user_id = (select auth.uid()) and m.status = 'active'
    ) x
  ), '[]'::jsonb);
end;
$$;

create function public.pharmacies_group_summary(p_from date, p_to date)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.pharmacies_group_summary(p_from, p_to);
end;
$$;
comment on function public.pharmacies_group_summary(date, date) is
  'One row per active pharmacy of the account. No paid access = state only, every figure null. Money: owner / viewer only.';

-- -----------------------------------------------------------------------------
-- 3. Today's summary (037): a locked pharmacy returns no figure
-- -----------------------------------------------------------------------------
create or replace function private.my_pharmacies_summary()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'pharmacy_id', p.id, 'name', p.name, 'role', m.role,
      'state', private.pharmacy_state(p.id), 'has_access', private.pharmacy_has_paid_access(p.id),
      'is_open', coalesce(s.is_open, false),
      'sales_today', case when private.pharmacy_has_paid_access(p.id) then coalesce(d.sales_count, 0) end,
      'units_today', case when private.pharmacy_has_paid_access(p.id) then coalesce(d.units, 0) end,
      'revenue_today', case when private.pharmacy_has_paid_access(p.id) and private.can_see_owner_data(p.id) then coalesce(d.revenue, 0) end,
      'present_now', case when private.pharmacy_has_paid_access(p.id)
                          then (select count(*) from public.attendance a where a.pharmacy_id = p.id and a.check_out_at is null) end,
      'pending_reservations', case when private.pharmacy_has_paid_access(p.id)
                                   then (select count(*) from public.reservations r
                                         where r.pharmacy_id = p.id and r.status = 'pending'
                                           and private.reservation_status(r.status, r.expires_at) = 'pending') end)
    order by (m.role = 'owner') desc, p.name, p.id), '[]'::jsonb)
  from public.pharmacy_members m
  join public.pharmacies p on p.id = m.pharmacy_id
  left join public.pharmacy_status s on s.pharmacy_id = p.id
  left join lateral (
    select sum(x.sales_count)::integer as sales_count, sum(x.units)::integer as units, sum(x.revenue) as revenue
    from private.sales_daily x where x.pharmacy_id = p.id and x.day = private.today_nkc()) d on true
  where m.user_id = (select auth.uid()) and m.status = 'active';
$$;

-- -----------------------------------------------------------------------------
-- 4. Grants
-- -----------------------------------------------------------------------------
revoke all on function private.pharmacy_transactions(uuid, date, date, uuid, text, integer, integer),
  private.pharmacy_sellers(uuid, date, date), private.pharmacies_group_summary(date, date) from public, anon, authenticated;
revoke all on function public.pharmacy_transactions(uuid, date, date, uuid, text, integer, integer),
  public.pharmacy_sellers(uuid, date, date), public.pharmacies_group_summary(date, date) from public, anon;
grant execute on function public.pharmacy_transactions(uuid, date, date, uuid, text, integer, integer),
  public.pharmacy_sellers(uuid, date, date), public.pharmacies_group_summary(date, date) to authenticated;
