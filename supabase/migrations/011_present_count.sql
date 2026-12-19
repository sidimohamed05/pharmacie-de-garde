-- Dawaï — 011: how many people are checked in right now, for the /pro summary.
-- ⚠️ Never pasted into Supabase (found by 015). Replaced by 016_present_count: do not paste this file.
-- A worker can only read their own attendance rows (RLS), so the count comes from
-- this function: active members only, and it returns a number, never who or where.

create function public.present_count(p_pharmacy_id uuid)
returns integer
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  return (
    select count(*)::integer from public.attendance
    where pharmacy_id = p_pharmacy_id and check_out_at is null
  );
end;
$$;

revoke all on function public.present_count(uuid) from public, anon;
grant execute on function public.present_count(uuid) to authenticated;
