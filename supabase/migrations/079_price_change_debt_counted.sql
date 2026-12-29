-- =============================================================================
-- Dawaï — 079_price_change_debt_counted
--   Fix of 077: a credit sale older than the customer's opening balance does not count in the debt, so a price change
--   there moved the ticket and left the debt as it was. It is now refused (debt_not_counted, as 078 does) and nothing
--   moves. The rule: the debt must change by exactly what the credit part of the sale changes by.
-- Run once, as a whole, after 077 and 078. Then supabase/tests/079_price_change_debt_counted_test.sql.
-- =============================================================================
do $patch$
declare
  v_def text := pg_get_functiondef('public.change_sale_price(uuid,uuid,numeric,numeric,boolean)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, '-- The summaries by day and hour follow by their trigger (sales_to_summary).',
    '-- A sale older than the customer''s opening balance would not count: the debt must follow the credit part.
  if v_customer is not null and private.customer_balance(v_customer) - v_balance <>
       coalesce((select sum(y.amount) from private.sale_payments y
                 where y.ticket_id = v_ticket.id and y.method = ''credit''), 0)
     - coalesce((select sum((e.value ->> ''amount'')::numeric) from jsonb_array_elements(v_old) as e
                 where e.value ->> ''method'' = ''credit''), 0) then
    raise exception ''debt_not_counted'';
  end if;

  -- The summaries by day and hour follow by their trigger (sales_to_summary).');
  if v_new = v_def then raise exception 'patch 079: change_sale_price'; end if;
  execute v_new;
end;
$patch$;

notify pgrst, 'reload schema';
