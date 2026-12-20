-- =============================================================================
-- Dawaï — 019_drop_old_import
-- Paste only when the app with the new import (018) is online: the app before it calls this function.
-- bulk_import_stock (009) created shared medicines and wrote barcodes on them, without review.
-- Both parts go: the public wrapper (015) and the original moved to private.
-- =============================================================================
drop function if exists public.bulk_import_stock(uuid, jsonb, text);
drop function if exists private.bulk_import_stock(uuid, jsonb, text);
