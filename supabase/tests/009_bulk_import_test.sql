-- Dawaï — 009_bulk_import : قديم، لا يُشغّل (OLD, nothing to run).
-- bulk_import_stock is replaced by the import of 018 and dropped by 019.
-- What this file tested (access, modes, limits, bad rows, all or nothing, replace / add, matching,
-- barcodes, availability) is now in 018_smart_import_test.sql. Its old content is in the git history.
select '009: old file, replaced by 018_smart_import_test.sql'::text as test,
       'قديم، لا يُشغّل'::text as result,
       'run 018_smart_import_test.sql instead'::text as detail;
