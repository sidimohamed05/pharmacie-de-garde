-- 069 — Speed only: the totals of the transaction log (054, 055, 067).
-- The sale lines of the listed tickets were found with « cart_id = k or (cart_id is null and id = k) ».
-- With an OR, Postgres cannot join the two lists in one pass: long periods took seconds.
-- « coalesce(cart_id, id) = k » selects exactly the same lines and can be joined in one pass.
-- Only that condition is replaced, inside the function as it is in the database: nothing else changes.
-- Paste into the SQL Editor (« Run without RLS »), then run supabase/tests/069_log_totals_speed_test.sql.

do $migration$
declare
  v_old constant text := '(s.cart_id = k.k or (s.cart_id is null and s.id = k.k))';
  v_new constant text := 'coalesce(s.cart_id, s.id) = k.k';
  v_def text := pg_get_functiondef('public.sales_log_totals(uuid,date,date,uuid,text,uuid[])'::regprocedure);
  v_found integer := (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old);
begin
  if v_found = 0 and strpos(v_def, v_new) > 0 then
    return; -- already done
  end if;
  if v_found <> 2 then
    raise exception '069: expected the condition twice in sales_log_totals, found %. Nothing was changed.', v_found;
  end if;
  execute replace(v_def, v_old, v_new);
end
$migration$;

notify pgrst, 'reload schema';
