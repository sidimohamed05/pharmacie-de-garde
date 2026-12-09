-- =============================================================================
-- Dawaï — 007_attendance_realtime
-- The owner's "Attendance" tab updates live. Realtime applies the existing RLS
-- policy "attendance: read own or as owner": a worker only receives their own
-- rows, the owner receives their pharmacy's rows, citizens receive nothing.
-- =============================================================================

alter publication supabase_realtime add table public.attendance;
