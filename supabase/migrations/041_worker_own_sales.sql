-- =============================================================================
-- Dawaï — 041: a worker sees only HIS OWN sales in the transactions log.
-- Decision (2026-12-24): owner and viewer read every sale; a worker reads only the rows he sold.
--   * pharmacy_transactions: for a worker the seller filter is forced to auth.uid()
--     (whatever p_seller says, a worker can never read another seller's rows).
--   * pharmacy_sellers: a worker gets only himself (no list of colleagues).
-- Same signatures as 040 (create or replace): grants are kept. Run once, after 040.
-- Then supabase/tests/041_worker_own_sales_test.sql.
-- =============================================================================

create or replace function private.pharmacy_transactions(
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
  v_seller uuid := p_seller;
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
  -- Not owner / viewer = a worker: only his own sales.
  if not v_profit then
    v_seller := (select auth.uid());
  end if;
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
      and (v_seller is null or s.sold_by = v_seller)
      and (v_like is null or m.name ilike v_like escape '\')
    order by s.sold_at desc, s.id
    limit p_limit offset p_offset;
end;
$$;

create or replace function private.pharmacy_sellers(p_pharmacy_id uuid, p_from date, p_to date)
returns table (user_id uuid, name text, sales integer)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_own uuid;
begin
  perform private.assert_paid_member(p_pharmacy_id);
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from >= private.stats_max_days() then
    raise exception 'invalid_period';
  end if;
  if not private.can_see_profit(p_pharmacy_id) then
    v_own := (select auth.uid());
  end if;
  return query
    select h.sold_by, coalesce(nullif(pr.full_name, ''), pr.email), sum(h.sales_count)::integer
    from private.sales_hourly h
    left join public.profiles pr on pr.id = h.sold_by
    where h.pharmacy_id = p_pharmacy_id and h.day between p_from and p_to and h.sold_by is not null
      and (v_own is null or h.sold_by = v_own)
    group by h.sold_by, pr.full_name, pr.email
    order by 3 desc, 2, 1;
end;
$$;
