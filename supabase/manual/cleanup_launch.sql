-- =============================================================================
-- Dawaï — cleanup before the public launch.   ⚠ NEVER RUN BY CLAUDE ⚠
-- Run by the owner, in the Supabase SQL Editor, ONE SECTION AT A TIME, in order:
--   1. PREVIEW  — counts what will be deleted. Deletes nothing.
--   2. DELETE   — one single transaction (a DO block): all or nothing.
--   3. CHECK    — every count must be zero, except the registry and the supervisor.
--
-- KEPT:    the national registry and its editions · subscription and payment settings
--          (prices, Bankily / Masrvi / Sedad numbers, trial and grace days) · the global margin rule
--          (private.pricing_settings) · the barcode dictionary lines that come from the registry or from
--          the French BDPM file (source registry / bdpm) · the structure (tables, functions, policies,
--          partitions) · cron jobs and the webhook · the supervisor account (dawai.mrapp@gmail.com),
--          its supervisor row and its MFA factor.
-- DELETED: every other account (anonymous ones too) and everything that depends on them or on a
--          pharmacy: pharmacies (demo ones too), members, stock, batches, sales and their summaries,
--          reservations, attendance, face data, push tokens and inbox, payments and receipts,
--          manual medicines that are not in the registry, the old supervisor journal.
--          Since 044–046: viewer accounts, their links and requests (and the link journal), co-owner rows
--          and the ownership journal / transfers, the BGTE links, layouts and uploads (and what each upload
--          changed), the purchase prices of imported items, the pharmacy products (and the supervisor's
--          decisions on them), each pharmacy's own margin rates and the margin journal, and the barcode
--          dictionary lines linked by pharmacies or by the supervisor (votes and journal too).
--          The « demo mode » (no distance check at clock-in) is switched off, then goes with its pharmacies.
--
-- ⚠ Payment receipt FILES: deleting rows of storage.objects does not free the files on disk.
--   After section 2, also empty the bucket « payment-receipts » in Dashboard → Storage.
-- =============================================================================


-- ===== SECTION 1 — PREVIEW (deletes nothing) ==================================
select 'accounts to delete' as what, count(*) as n
  from auth.users where email is distinct from 'dawai.mrapp@gmail.com'
union all select 'accounts kept (expected 1)', count(*) from auth.users where email = 'dawai.mrapp@gmail.com'
union all select 'pharmacies (demo included)', count(*) from public.pharmacies
union all select 'pharmacy members', count(*) from public.pharmacy_members
union all select 'inventory rows', count(*) from public.inventory
union all select 'availability rows', count(*) from public.availability
union all select 'expiry batches', count(*) from private.stock_batches
union all select 'sales', count(*) from private.sales
union all select 'daily / hourly sales summaries', (select count(*) from private.sales_daily) + (select count(*) from private.sales_hourly)
union all select 'reservations', count(*) from public.reservations
union all select 'attendance rows', count(*) from public.attendance
union all select 'work schedule rows', count(*) from public.work_schedule
union all select 'face data (embeddings)', count(*) from private.face_embeddings
union all select 'push tokens', count(*) from private.push_tokens
union all select 'push inbox rows', count(*) from public.push_outbox
union all select 'payment requests', count(*) from private.payment_requests
union all select 'activation codes', count(*) from private.activation_codes
union all select 'receipts (storage rows)', count(*) from storage.objects where bucket_id = 'payment-receipts'
union all select 'imports (and their items)', (select count(*) from public.stock_imports) + (select count(*) from public.stock_import_items)
union all select 'manual medicines not in the registry', count(*) from public.medicines where registry_status is null
union all select 'old supervisor journal rows', count(*) from private.admin_log
union all select 'viewer accounts', count(*) from public.profiles where account_kind = 'viewer'
union all select 'viewer links and requests', count(*) from private.viewer_links
union all select 'viewer link journal / prefs / daily marks', (select count(*) from private.viewer_link_log) + (select count(*) from private.viewer_prefs) + (select count(*) from private.viewer_daily_sent) + (select count(*) from private.viewer_migration_report)
union all select 'co-owners', count(*) from public.pharmacy_members where role = 'co_owner'
union all select 'ownership journal / transfers', (select count(*) from private.ownership_log) + (select count(*) from private.ownership_transfers)
union all select 'BGTE links (and ignored items)', count(*) from private.bgte_links
union all select 'BGTE column layouts', count(*) from private.bgte_layouts
union all select 'BGTE uploads and what they changed', (select count(*) from private.bgte_syncs) + (select count(*) from private.bgte_sync_seen) + (select count(*) from private.bgte_sync_items)
union all select 'purchase prices of imported items (Pump)', count(*) from private.inventory_costs
union all select 'pharmacy products (all states)', count(*) from private.private_products
union all select 'pharmacy products already reviewed', count(*) from private.private_products where state <> 'pending'
union all select 'pharmacies with their own margin rates', count(*) from private.pharmacy_pricing
union all select 'margin journal rows', count(*) from private.pricing_log
union all select 'barcode dictionary lines to delete (not registry / BDPM)', count(*) from private.barcode_codes where source not in ('registry', 'bdpm')
union all select 'barcode votes and journal rows', (select count(*) from private.barcode_votes) + (select count(*) from private.barcode_log)
union all select 'KEPT: registry medicines', count(*) from public.medicines where registry_status is not null
union all select 'KEPT: registry editions', count(*) from public.registry_releases
union all select 'KEPT: barcode dictionary lines (registry / BDPM)', count(*) from private.barcode_codes where source in ('registry', 'bdpm')
union all select 'KEPT: global margin rule (expected 1)', count(*) from private.pricing_settings
union all select 'KEPT: supervisors (expected 1)', count(*) from private.admins
union all select 'KEPT: supervisor MFA factors', count(*)
  from auth.mfa_factors f join auth.users u on u.id = f.user_id where u.email = 'dawai.mrapp@gmail.com';


-- ===== SECTION 2 — DELETE (one transaction: all or nothing) ====================
do $cleanup$
declare
  v_keep uuid;
begin
  -- Safety: the supervisor account must exist and be a supervisor, or nothing is touched.
  select u.id into v_keep from auth.users u where u.email = 'dawai.mrapp@gmail.com';
  if v_keep is null then
    raise exception 'cleanup stopped: the account dawai.mrapp@gmail.com does not exist';
  end if;
  if not exists (select 1 from private.admins a where a.user_id = v_keep) then
    raise exception 'cleanup stopped: dawai.mrapp@gmail.com is not a supervisor (run supabase/manual/make_admin.sql first)';
  end if;

  -- Demo mode (no distance check) off everywhere first.
  update public.pharmacies set demo_mode = false where demo_mode;

  -- Money, files and reminders first (some rows only point to a pharmacy loosely).
  delete from storage.objects where bucket_id = 'payment-receipts';
  delete from private.payment_requests;
  delete from private.activation_codes;
  delete from private.wrong_activation_codes;
  delete from private.expiry_reminders;
  delete from private.push_reminders;

  -- Everything that belongs to a pharmacy goes with it (cascade): members, inventory, availability,
  -- batches, sales and summaries, reservations, attendance, schedule, status, subscription rows,
  -- special prices, invitations, departures, barcodes, imports.
  delete from public.pharmacies;
  delete from public.work_schedule;
  delete from private.stock_batches;
  delete from private.sales;
  delete from private.sales_daily;
  delete from private.sales_hourly;
  delete from public.stock_imports;
  delete from public.stock_import_items;

  -- Every account except the supervisor (anonymous ones included): profiles, face data, push tokens,
  -- push inbox and the rest follow by cascade.
  delete from auth.users where id <> v_keep;
  delete from private.face_embeddings;
  delete from private.push_tokens;
  delete from public.push_outbox;

  -- Manual medicines that are not in the national registry (the pharmacy products included).
  delete from public.medicines where registry_status is null;

  -- 044–046: viewer links and their journal, ownership journal, BGTE data, pharmacy products, margin journal and each
  -- pharmacy's own rates (most already went with the pharmacies and accounts; this makes sure nothing is left).
  delete from private.viewer_links;
  delete from private.viewer_link_log;
  delete from private.viewer_prefs;
  delete from private.viewer_daily_sent;
  delete from private.viewer_migration_report;
  delete from private.ownership_transfers;
  delete from private.ownership_log;
  delete from private.bgte_sync_items;
  delete from private.bgte_sync_seen;
  delete from private.bgte_syncs;
  delete from private.bgte_links;
  delete from private.bgte_layouts;
  delete from private.inventory_costs;
  delete from private.private_products;
  delete from private.pharmacy_pricing;
  delete from private.pricing_log;
  -- The barcode dictionary keeps the registry and the French BDPM lines; what pharmacies or the supervisor linked goes.
  delete from private.barcode_votes;
  delete from private.barcode_log;
  delete from private.barcode_codes where source not in ('registry', 'bdpm');
  update public.profiles set account_kind = 'pharmacist' where id = v_keep;

  -- The old supervisor journal.
  delete from private.admin_log;
end
$cleanup$;


-- ===== SECTION 3 — CHECK (every line must say OK) ==============================
select what, n, case when n = expected then 'OK' else 'PROBLEM' end as result
from (
  select 'accounts (expected 1: the supervisor)' as what, (select count(*) from auth.users)::bigint as n, 1::bigint as expected
  union all select 'profiles', (select count(*) from public.profiles), 1
  union all select 'pharmacies', (select count(*) from public.pharmacies), 0
  union all select 'pharmacy members', (select count(*) from public.pharmacy_members), 0
  union all select 'inventory', (select count(*) from public.inventory), 0
  union all select 'availability', (select count(*) from public.availability), 0
  union all select 'batches', (select count(*) from private.stock_batches), 0
  union all select 'sales', (select count(*) from private.sales), 0
  union all select 'sales summaries', (select count(*) from private.sales_daily) + (select count(*) from private.sales_hourly), 0
  union all select 'reservations', (select count(*) from public.reservations), 0
  union all select 'attendance', (select count(*) from public.attendance), 0
  union all select 'work schedule', (select count(*) from public.work_schedule), 0
  union all select 'face data', (select count(*) from private.face_embeddings), 0
  union all select 'push tokens', (select count(*) from private.push_tokens), 0
  union all select 'push inbox', (select count(*) from public.push_outbox), 0
  union all select 'payments', (select count(*) from private.payment_requests), 0
  union all select 'activation codes', (select count(*) from private.activation_codes), 0
  union all select 'receipts', (select count(*) from storage.objects where bucket_id = 'payment-receipts'), 0
  union all select 'imports', (select count(*) from public.stock_imports) + (select count(*) from public.stock_import_items), 0
  union all select 'manual medicines', (select count(*) from public.medicines where registry_status is null), 0
  union all select 'supervisor journal', (select count(*) from private.admin_log), 0
  union all select 'viewer accounts', (select count(*) from public.profiles where account_kind = 'viewer'), 0
  union all select 'viewer links / journal', (select count(*) from private.viewer_links) + (select count(*) from private.viewer_link_log) + (select count(*) from private.viewer_prefs) + (select count(*) from private.viewer_daily_sent) + (select count(*) from private.viewer_migration_report), 0
  union all select 'co-owners', (select count(*) from public.pharmacy_members where role = 'co_owner'), 0
  union all select 'ownership journal / transfers', (select count(*) from private.ownership_log) + (select count(*) from private.ownership_transfers), 0
  union all select 'BGTE data', (select count(*) from private.bgte_links) + (select count(*) from private.bgte_layouts) + (select count(*) from private.bgte_syncs) + (select count(*) from private.bgte_sync_seen) + (select count(*) from private.bgte_sync_items), 0
  union all select 'purchase prices of imported items', (select count(*) from private.inventory_costs), 0
  union all select 'pharmacy products', (select count(*) from private.private_products), 0
  union all select 'pharmacy margin rates / margin journal', (select count(*) from private.pharmacy_pricing) + (select count(*) from private.pricing_log), 0
  union all select 'barcode lines not from registry / BDPM, votes, journal', (select count(*) from private.barcode_codes where source not in ('registry', 'bdpm')) + (select count(*) from private.barcode_votes) + (select count(*) from private.barcode_log), 0
  union all select 'global margin rule kept', (select count(*) from private.pricing_settings), 1
  union all select 'demo mode left on', (select count(*) from public.pharmacies where demo_mode), 0
  union all select 'supervisors (kept)', (select count(*) from private.admins), 1
  union all select 'supervisor account is a supervisor',
    (select count(*) from private.admins a join auth.users u on u.id = a.user_id where u.email = 'dawai.mrapp@gmail.com'), 1
) c
order by (n = expected), what;
-- The registry (medicines with registry_status, registry_releases), the settings, the BDPM / registry barcode lines and
-- the cron jobs are not listed above on purpose: they must still be there. Compare with the « KEPT » lines of section 1.
