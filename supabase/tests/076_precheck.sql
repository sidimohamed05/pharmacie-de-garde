-- Read only. Run BEFORE 076 and keep the result; after 076, run it again:
-- only has_sale_costs changes (false -> true), every other number must be identical.
select
  to_regprocedure('public.sale_costs(uuid)') is not null as has_sale_costs,
  (select count(*) from public.inventory) as stock_items,
  (select coalesce(sum(quantity), 0) from public.inventory) as boxes,
  (select count(*) from private.inventory_costs) as item_costs,
  (select count(*) from private.stock_batches where unit_cost is not null) as batches_with_cost,
  (select count(*) from private.sales) as sale_lines,
  (select coalesce(sum(amount), 0) from private.sales) as sales_amount;
