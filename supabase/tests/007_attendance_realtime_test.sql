-- Dawaï — test of 007_attendance_realtime. Paste into the SQL Editor (after 007) and run.
-- Read-only checks, nothing is written.
select 'attendance is in Realtime' as test,
       case when exists (select 1 from pg_publication_tables
                         where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'attendance')
            then 'نجح' else 'فشل' end as result,
       '' as detail
union all
select 'attendance has RLS (Realtime filters rows with it)',
       case when (select relrowsecurity from pg_class where oid = 'public.attendance'::regclass) then 'نجح' else 'فشل' end,
       ''
union all
select 'citizens (anon) cannot read attendance',
       case when not has_table_privilege('anon', 'public.attendance', 'select') then 'نجح' else 'فشل' end,
       ''
union all
select 'face table still not in Realtime',
       case when not exists (select 1 from pg_publication_tables
                             where pubname = 'supabase_realtime' and tablename = 'face_embeddings')
            then 'نجح' else 'فشل' end,
       '';
