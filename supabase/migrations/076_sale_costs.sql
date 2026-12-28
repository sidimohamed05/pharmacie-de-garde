-- =============================================================================
-- Dawaï — 076_sale_costs
-- The sell screen shows the purchase price of each medicine to EVERY member who sells (owner and worker), so that
-- nobody sells under cost without knowing it. Read only: no table, no sale, stock or profit rule changes.
-- stock_costs (049), the log and the statistics still give a worker no purchase price.
-- Price of one box: the last purchase price of the item (private.inventory_costs); without one, the price of the
-- latest dated batch that has one (a dated reception typed by hand writes only the batch).
-- Same guard as sell_catalog: not_member, viewer_read_only, subscription_inactive.
-- =============================================================================

create function public.sale_costs(p_pharmacy_id uuid)
returns table (medicine_id uuid, unit_cost numeric)
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  return query
    select i.medicine_id, coalesce(c.unit_cost, b.unit_cost)
    from public.inventory i
    left join private.inventory_costs c on c.pharmacy_id = i.pharmacy_id and c.medicine_id = i.medicine_id
    left join lateral (
      select s.unit_cost from private.stock_batches s
      where s.pharmacy_id = i.pharmacy_id and s.medicine_id = i.medicine_id and s.unit_cost is not null
      order by s.id desc limit 1
    ) b on true
    where i.pharmacy_id = p_pharmacy_id and coalesce(c.unit_cost, b.unit_cost) is not null
    order by i.medicine_id;
end;
$$;
revoke all on function public.sale_costs(uuid) from public, anon;
grant execute on function public.sale_costs(uuid) to authenticated;

notify pgrst, 'reload schema';
