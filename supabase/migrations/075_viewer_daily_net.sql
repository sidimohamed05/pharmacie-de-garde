-- =============================================================================
-- Dawaï — 075_viewer_daily_net
--   The viewer's daily summary (044) read private.sales_daily: its revenue did not take returns off. It now reads
--   private.sales_daily_net (067), as the statistics screens do. Only that source is replaced, inside the function
--   as it is in the database: nothing else changes (no data, no privilege).
-- Run once, as a whole (running it again does nothing), after 074. Then supabase/tests/075_viewer_daily_net_test.sql.
-- =============================================================================
do $patch$
declare
  v_old constant text := 'from private.sales_daily x';
  v_new constant text := 'from private.sales_daily_net x';
  v_def text := pg_get_functiondef('private.queue_viewer_daily()'::regprocedure);
begin
  if strpos(v_def, v_new) > 0 then
    return; -- already done
  end if;
  if strpos(v_def, v_old) = 0 then
    raise exception '075: source not found in queue_viewer_daily. Nothing was changed.';
  end if;
  execute replace(v_def, v_old, v_new);
end;
$patch$;
