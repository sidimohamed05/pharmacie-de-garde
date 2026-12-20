-- =============================================================================
-- Dawaï — 022_reservation_manufacturer
-- The same name and form now exist from several manufacturers (021): a reservation must say
-- which one, or the pharmacist may prepare the wrong box.
-- reservation_details gets one more column, at the end: medicine_holder (null when unknown).
-- Same rows, same rights (security_invoker: the RLS of reservations applies). No data change.
-- Run once, as a whole, after 021.
-- =============================================================================

create or replace view public.reservation_details
with (security_invoker = true) as
select
  r.id, r.code, r.status,
  case when r.status in ('pending', 'accepted') and r.expires_at <= now() then 'expired' else r.status end as effective_status,
  r.pharmacy_id, p.name as pharmacy_name, p.phone as pharmacy_phone, p.quartier as pharmacy_quartier,
  p.lat as pharmacy_lat, p.lng as pharmacy_lng, p.maps_url as pharmacy_maps_url,
  r.medicine_id, m.name as medicine_name, m.dci as medicine_dci, m.form as medicine_form,
  r.quantity, r.customer_name, r.customer_phone, r.note, r.reject_reason,
  r.created_at, r.accepted_at, r.expires_at, r.rejected_at, r.cancelled_at, r.collected_at, r.updated_at,
  r.user_id,
  m.holder as medicine_holder
from public.reservations r
join public.pharmacies p on p.id = r.pharmacy_id
join public.medicines m on m.id = r.medicine_id;

revoke all on public.reservation_details from public, anon, authenticated;
grant select on public.reservation_details to authenticated;

notify pgrst, 'reload schema';
