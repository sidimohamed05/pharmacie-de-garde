-- =============================================================================
-- Dawaï — 013_medicine_availability
-- Availability in 3 levels, never a quantity: available (> 3), low (1–3), out (0).
-- 1. public.availability gets a `level` column, kept by the inventory trigger
--    (Realtime already publishes this table, so level changes reach citizens live).
-- 2. public.get_medicine_availability(medicine): the pharmacies OPEN NOW that have the
--    medicine (level available or low), with their public details and, when a schedule
--    says so, until when they are open. No quantity, no pharmacy at 0.
-- RLS is unchanged. Run once, as a whole.
-- =============================================================================

-- Quantity → level. The only place where the threshold (3) lives.
create function private.stock_level(p_quantity integer)
returns text
language sql immutable set search_path = ''
as $$
  select case
    when p_quantity is null or p_quantity <= 0 then 'out'
    when p_quantity <= 3 then 'low'
    else 'available'
  end;
$$;

revoke all on function private.stock_level(integer) from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 1. Level column, filled from the current stock
-- -----------------------------------------------------------------------------

alter table public.availability
  add column level text not null default 'out'
  check (level in ('available', 'low', 'out'));

update public.availability a
set level = private.stock_level(i.quantity)
from public.inventory i
where i.pharmacy_id = a.pharmacy_id and i.medicine_id = a.medicine_id;

-- Same trigger function as 001, now also writing the level.
-- Writes (and broadcasts) only when in_stock or level actually changes.
create or replace function private.sync_availability()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    delete from public.availability
    where pharmacy_id = old.pharmacy_id and medicine_id = old.medicine_id;
    return null;
  end if;

  insert into public.availability as a (pharmacy_id, medicine_id, in_stock, level, updated_at)
  values (new.pharmacy_id, new.medicine_id, new.quantity > 0, private.stock_level(new.quantity), now())
  on conflict (pharmacy_id, medicine_id) do update
    set in_stock = excluded.in_stock, level = excluded.level, updated_at = now()
    where a.in_stock is distinct from excluded.in_stock or a.level is distinct from excluded.level;
  return null;
end;
$$;

revoke all on function private.sync_availability() from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 2. Public read: open pharmacies that have one medicine
-- -----------------------------------------------------------------------------

-- security definer: work_schedule is private to members (RLS); only the end of the
-- current shift is exposed (opening hours are public information), never who works.
create function public.get_medicine_availability(p_medicine_id uuid)
returns table (
  pharmacy_id uuid,
  name text,
  quartier text,
  address text,
  phone text,
  whatsapp text,
  lat double precision,
  lng double precision,
  maps_url text,
  is_demo boolean,
  on_duty_today boolean,
  level text,
  open_until timestamptz
)
language sql stable security definer set search_path = ''
as $$
  with now_local as (
    select (now() at time zone 'Africa/Nouakchott')::date as today
  )
  select
    p.id, p.name, p.quartier, p.address, p.phone, p.whatsapp, p.lat, p.lng, p.maps_url, p.is_demo,
    s.on_duty_today,
    a.level,
    (
      -- End of the shift running right now (a shift may end after midnight).
      select max(shift.ends_at)
      from public.work_schedule w
      cross join lateral (
        select
          (w.date + w.start_time) at time zone 'Africa/Nouakchott' as starts_at,
          (case when w.end_time > w.start_time then w.date + w.end_time
                else w.date + 1 + w.end_time end) at time zone 'Africa/Nouakchott' as ends_at
      ) shift
      where w.pharmacy_id = p.id
        and w.date between (select today from now_local) - 1 and (select today from now_local)
        and now() >= shift.starts_at
        and now() < shift.ends_at
    ) as open_until
  from public.availability a
  join public.pharmacies p on p.id = a.pharmacy_id
  join public.pharmacy_status s on s.pharmacy_id = a.pharmacy_id
  where a.medicine_id = p_medicine_id
    and a.level in ('available', 'low')
    and s.is_open
  order by p.name;
$$;

revoke all on function public.get_medicine_availability(uuid) from public;
grant execute on function public.get_medicine_availability(uuid) to anon, authenticated;
