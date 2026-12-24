-- =============================================================================
-- Dawaï — 043: a worker may enter the sale price when receiving a batch.
-- Before: add_stock_batch refused a worker who passed a sale price (not_owner).
-- After: any member allowed to write (owner, worker; never a viewer, never an outsider) can pass
-- p_sale_price; it becomes the pharmacy's sale price of the medicine (what citizens see and what
-- sales use). Everything else is unchanged (membership / write guard, subscription lock, validation).
-- Profit stays hidden from the worker (can_see_profit, unchanged).
-- Run once, after 042. Then supabase/tests/043_worker_sets_sale_price_on_receive_test.sql.
-- =============================================================================

do $patch$
declare
  r record;
  v_def text;
  v_new text;
begin
  for r in
    select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'add_stock_batch'
  loop
    v_def := pg_get_functiondef(r.oid);
    v_new := regexp_replace(v_def,
      'if p_sale_price is not null and not private\.is_owner\(p_pharmacy_id\) then\s*raise exception ''not_owner'';\s*end if;\s*',
      '');
    if v_new = v_def then
      raise exception 'patch 043: add_stock_batch not changed';
    end if;
    execute v_new;
  end loop;
end
$patch$;
