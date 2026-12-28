-- Read only. Run BEFORE 074 and keep the result; after 074, run it again:
-- lines, boxes and amount must be identical, negative_* must be 0.
select
  (select count(*) from private.sales) as lines,
  (select coalesce(sum(quantity), 0) from private.sales) as boxes,
  (select coalesce(sum(amount), 0) from private.sales) as amount,
  (select coalesce(sum(discount), 0) from private.sales) as discount,
  (select count(*) from private.sales where discount < 0) as negative_sales,
  (select coalesce(sum(discount), 0) from private.sales where discount < 0) as negative_discount,
  (select count(*) from private.sale_return_lines where discount < 0) as negative_returns,
  (select count(*) from private.sale_settings where worker_can_edit_price) as pharmacies_workers_may_discount;
