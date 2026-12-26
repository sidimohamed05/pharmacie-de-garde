-- 068 — Speed only: reading the stock list.
-- Before: the read policy of public.inventory called private.is_paid_member() and private.is_owner()
-- for EVERY row (about 0.2 ms a row: more than a second for a big pharmacy, again after each sale).
-- After: the pharmacies the signed-in member may read are worked out ONCE per query, with the very same
-- two functions. Who reads what does not change. Writing policies and the « no anonymous » policy are untouched.
-- Paste into the SQL Editor (« Run without RLS »), then run supabase/tests/068_stock_read_speed_test.sql.

-- The pharmacies the caller has any link with (member, viewer, owner), kept when the old rule says yes.
create or replace function private.stock_reader_pharmacies()
returns uuid[]
language sql stable security definer set search_path = ''
as $$
  select coalesce(array_agg(c.id), '{}'::uuid[])
  from (
    select m.pharmacy_id as id from public.pharmacy_members m where m.user_id = (select auth.uid())
    union
    select l.pharmacy_id from private.viewer_links l where l.viewer_id = (select auth.uid())
    union
    select p.id from public.pharmacies p where p.owner_id = (select auth.uid())
  ) c
  where private.is_paid_member(c.id) or private.is_owner(c.id)
$$;
revoke all on function private.stock_reader_pharmacies() from public, anon;
grant execute on function private.stock_reader_pharmacies() to authenticated;

-- (select …) makes Postgres run the function once, then use the primary key (pharmacy_id, medicine_id).
alter policy "inventory: members read" on public.inventory
  using (pharmacy_id = any ((select private.stock_reader_pharmacies())::uuid[]));

notify pgrst, 'reload schema';
