-- =============================================================================
-- Dawaï — 042: a viewer (مراقب) never reads a citizen's reservation row.
-- Before: the read policy on public.reservations let every active, paid member of the pharmacy read
-- the rows (customer name, phone), viewers included (and Realtime followed the same policy).
-- After: owner and workers of the pharmacy, and the citizen himself. A viewer reads NO row.
-- Aggregated counts stay available through the security-definer functions (pharmacy_stats: total /
-- collected / cancelled / expired / rejected / open; group summary: pending count) — no names, no phones.
-- Push: private.push_on_reservation (037) already skips viewers.
-- Run once, after 041. Then supabase/tests/042_viewer_no_reservations_test.sql.
-- =============================================================================

drop policy "reservations: own or pharmacy members read" on public.reservations;
create policy "reservations: own or pharmacy members read" on public.reservations for select to authenticated
  using (
    user_id = (select auth.uid())
    or (private.is_paid_member(pharmacy_id) and not private.is_viewer(pharmacy_id))
  );
