-- =============================================================================
-- Dawaï — cleanup before the public launch.   ⚠ NEVER RUN BY CLAUDE ⚠
-- Run by the owner, in the Supabase SQL Editor, ONE SECTION AT A TIME, in order:
--   1. PREVIEW  — counts what will be deleted. Deletes nothing.
--   2. DELETE   — one single transaction (a DO block): all or nothing.
--   3. CHECK    — every count must be zero, except the registry and the supervisor.
--
-- KEPT:    the national registry and its editions · subscription and payment settings
--          (prices, Bankily / Masrvi / Sedad numbers, trial and grace days) · the structure
--          (tables, functions, policies, partitions) · cron jobs and the webhook ·
--          the supervisor account (dawai.mrapp@gmail.com), its supervisor row and its MFA factor.
-- DELETED: every other account (anonymous ones too) and everything that depends on them or on a
--          pharmacy: pharmacies (demo ones too), members, stock, batches, sales and their summaries,
--          reservations, attendance, face data, push tokens and inbox, payments and receipts,
--          manual medicines that are not in the registry, the old supervisor journal.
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
union all select 'KEPT: registry medicines', count(*) from public.medicines where registry_status is not null
union all select 'KEPT: registry editions', count(*) from public.registry_releases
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

  -- Manual medicines that are not in the national registry.
  delete from public.medicines where registry_status is null;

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
  union all select 'demo mode left on', (select count(*) from public.pharmacies where demo_mode), 0
  union all select 'supervisors (kept)', (select count(*) from private.admins), 1
  union all select 'supervisor account is a supervisor',
    (select count(*) from private.admins a join auth.users u on u.id = a.user_id where u.email = 'dawai.mrapp@gmail.com'), 1
) c
order by (n = expected), what;
-- The registry (medicines with registry_status, registry_releases), the settings and the cron jobs are not
-- listed above on purpose: they must still be there. Compare with the « KEPT » lines of section 1.
