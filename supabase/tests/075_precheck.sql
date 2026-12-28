-- Read only. Run BEFORE 075 and keep the result; after 075 run it again: only reads_net changes (false -> true).
select
  strpos(pg_get_functiondef('private.queue_viewer_daily()'::regprocedure), 'private.sales_daily_net') > 0 as reads_net,
  (select count(*) from private.viewer_prefs where daily_summary) as viewers_with_summary,
  (select count(*) from public.push_outbox where kind = 'viewer_daily') as summaries_in_outbox,
  (select count(*) from private.sale_returns) as returns,
  (select coalesce(sum(total), 0) from private.sale_returns) as returns_amount,
  (select count(*) from pg_extension where extname = 'pg_cron') as pg_cron_installed;
