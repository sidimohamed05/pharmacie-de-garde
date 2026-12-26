-- Dawaï — test of 019_drop_old_import. Paste into the SQL Editor (after 019) and run. Read-only.
with f as (
  select s.nspname, p.proname, p.prosrc, p.oid
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace
  where s.nspname in ('public', 'private')
),
checks(i, test, ok, detail) as (
  select 1, 'old import gone (public and private)', count(*) = 0, 'functions left = ' || count(*)
  from f where proname = 'bulk_import_stock'
  union all
  select 2, 'new import still there', count(*) = 5, 'functions = ' || count(*)
  from f where nspname = 'public' and has_function_privilege('authenticated', oid, 'execute')
    and proname in ('match_import_rows', 'start_stock_import', 'import_stock_batch', 'last_stock_import', 'undo_stock_import')
  union all
  select 3, 'only the supervisor writes on the shared catalog (apply_registry_release 020, set_medicine_hidden 026, 045 barcodes, 046 review)', count(*) = 0, coalesce(string_agg(nspname || '.' || proname, ', '), 'none')
  from f where proname not in ('approve_medicine', 'apply_registry_release', 'set_medicine_hidden', 'admin_set_barcode', 'admin_delete_barcode', 'admin_review_unregistered', 'clear_registry',
    'rename_product') -- 051: private, only a pharmacy's own nameless product (name_item, file import)
    and prosrc ~* 'update\s+public\.medicines'
)
select test, case when ok then 'نجح' else 'فشل' end as result, detail from checks order by i;
