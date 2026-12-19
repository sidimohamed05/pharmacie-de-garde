-- =============================================================================
-- Dawaï — 016_present_count
-- 011 (present_count) was committed but never pasted into Supabase: the /pro tile
-- "people present" has been failing silently since. 015 wrapped every pharmacist RPC
-- that existed then and will not run again, so this creates present_count directly
-- with the anonymous guard in its own body (same rule as the 015 wrappers).
--
-- present_count(pharmacy): how many people are checked in right now. A worker only reads
-- their own attendance rows (RLS), so the number comes from here: active members only, and
-- it returns a number, never who or where.
-- Errors: anonymous_not_allowed, not_member.
-- Run once, as a whole. (Do NOT paste 011 as well: this replaces it.)
-- =============================================================================

create function public.present_count(p_pharmacy_id uuid)
returns integer
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  return (
    select count(*)::integer from public.attendance
    where pharmacy_id = p_pharmacy_id and check_out_at is null
  );
end;
$$;

comment on function public.present_count(uuid) is
  'Refuses anonymous users (016), then counts the open attendance rows of a pharmacy (active members only).';

revoke all on function public.present_count(uuid) from public, anon;
grant execute on function public.present_count(uuid) to authenticated;

notify pgrst, 'reload schema';
