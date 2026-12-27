-- Dawaï — read only. Run BEFORE pasting 072 and keep the result; nothing is changed.
select 1 as n, 'attendance rows: face' as item, count(*)::text as value from public.attendance where method = 'face'
union all select 2, 'attendance rows: pin', count(*)::text from public.attendance where method = 'pin'
union all select 3, 'open shifts now', count(*)::text from public.attendance where check_out_at is null
union all select 4, 'pharmacies open now', count(*)::text from public.pharmacy_status where is_open
union all select 5, 'pharmacies', count(*)::text from public.pharmacies
union all select 6, 'pharmacies in demo mode', count(*)::text from public.pharmacies where demo_mode
union all select 7, 'pharmacies without a position', count(*)::text from public.pharmacies where lat is null or lng is null
union all select 8, 'attendance radius under 50 m', count(*)::text from public.pharmacies where checkin_radius_m < 50
union all select 9, 'attendance radius over 300 m', count(*)::text from public.pharmacies where checkin_radius_m > 300
union all select 10, 'approved computers', count(*)::text from private.sale_devices where revoked_at is null
union all select 11, 'face references / people', count(*)::text || ' / ' || count(distinct user_id)::text from private.face_embeddings
union all select 12, '072 already applied', (to_regprocedure('public.clock_in_here(uuid,jsonb,text)') is not null)::text
order by n;
