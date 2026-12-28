-- =============================================================================
-- Dawaï — 074_free_sale_price
--   1. A sale accepts any positive price per box, above or below the registered one, from every member who sells.
--      The owner's two settings keep applying to the discount on the whole ticket (right and largest percentage).
--   2. « discount » is what was taken off: a box sold above the registered price is not a negative discount.
-- Stock, quantities, amounts and profit are not changed. Run once, as a whole, after 073.
-- Then supabase/tests/074_free_sale_price_test.sql.
-- =============================================================================
do $patch$
declare
  v_def text := pg_get_functiondef('private.sell_cart(uuid,uuid,jsonb,numeric,jsonb,numeric,timestamptz)'::regprocedure);
  v_new text;
begin
  v_new := regexp_replace(v_def,
    'if v_unit <> v_list and not v_manager[^\n]*then\s+raise exception ''price_not_allowed''[^;]*;\s+end if;\s*', '');
  if v_new = v_def then raise exception 'patch 074: sell_cart line price'; end if;
  v_def := v_new;
  v_new := replace(v_def, 'if v_list_total - v_total > round(v_list_total * v_max / 100, 2) then',
    'if v_discount > round(v_subtotal * v_max / 100, 2) then');
  if v_new = v_def then raise exception 'patch 074: sell_cart discount limit'; end if;
  execute v_new;
end;
$patch$;

-- amount (what was paid) is untouched; only the column « discount » is computed again.
alter table private.sales alter column discount set expression as
  (greatest(coalesce(quantity * (list_price - unit_price), 0), 0) + cart_discount);

-- Returns already recorded on a box sold above the registered price.
update private.sale_return_lines l
set discount = round(s.discount * l.quantity / s.quantity, 2)
from private.sales s
where s.id = l.sale_id and l.discount < 0;

notify pgrst, 'reload schema';
