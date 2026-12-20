-- Dawaï — test of 008_demo_seed. Paste into the SQL Editor (after 008) and run.
-- Read-only checks, nothing is written.
with demo as (
  select p.* from public.pharmacies p
  where p.owner_id = '00000000-0000-4000-8000-00000000d3a0'
),
checks(test, ok, detail) as (
  select 'demo pharmacies created', count(*) > 0, count(*)::text from demo
  union all
  select 'all have coordinates in Nouakchott',
         bool_and(lat between 17.9 and 18.25 and lng between -16.1 and -15.8),
         coalesce(string_agg(name, ', ') filter (where not (lat between 17.9 and 18.25 and lng between -16.1 and -15.8)), '')
  from demo
  union all
  select 'no member in demo pharmacies',
         not exists (select 1 from public.pharmacy_members m join demo d on d.id = m.pharmacy_id), ''
  union all
  select 'each has a status row',
         (select count(*) from public.pharmacy_status s join demo d on d.id = s.pharmacy_id) = (select count(*) from demo), ''
  union all
  select 'some are open now',
         exists (select 1 from public.pharmacy_status s join demo d on d.id = s.pharmacy_id where s.is_open),
         (select count(*)::text from public.pharmacy_status s join demo d on d.id = s.pharmacy_id where s.is_open)
  union all
  select 'stock is varied (in stock / out)',
         exists (select 1 from public.availability a join demo d on d.id = a.pharmacy_id where a.in_stock)
         and exists (select 1 from public.availability a join demo d on d.id = a.pharmacy_id where not a.in_stock),
         (select count(*) filter (where a.in_stock) || ' in stock, ' || count(*) filter (where not a.in_stock) || ' out'
          from public.availability a join demo d on d.id = a.pharmacy_id)
  union all
  select 'availability matches inventory',
         not exists (
           select 1 from public.inventory i join demo d on d.id = i.pharmacy_id
           left join public.availability a on a.pharmacy_id = i.pharmacy_id and a.medicine_id = i.medicine_id
           where a.in_stock is distinct from (i.quantity > 0)
         ), ''
  union all
  select 'exactly 6 demo pharmacies, all flagged is_demo', count(*) = 6 and bool_and(is_demo), count(*)::text from demo
  union all
  select 'real pharmacies are not flagged demo',
         not exists (select 1 from public.pharmacies where is_demo and owner_id <> '00000000-0000-4000-8000-00000000d3a0'), ''
  union all
  select 'quartiers as expected',
         (select string_agg(quartier, ',' order by quartier collate "C") from demo) = 'arafat,dar_naim,ksar,sebkha,tevragh_zeina,teyarett',
         (select string_agg(quartier, ',' order by quartier collate "C") from demo)
  union all
  select '3 open now, 2 on duty',
         (select count(*) filter (where s.is_open) = 3 and count(*) filter (where s.on_duty_today) = 2
          from public.pharmacy_status s join demo d on d.id = s.pharmacy_id), ''
  union all
  select 'no phone or WhatsApp', bool_and(phone is null and whatsapp is null), '' from demo
  union all
  select 'no Omiz or Tanganil in demo stock',
         not exists (select 1 from public.inventory i join demo d on d.id = i.pharmacy_id
                     join public.medicines m on m.id = i.medicine_id
                     where m.name ilike 'omiz%' or m.name ilike 'tanganil%'), ''
  union all
  select 'citizens can read is_demo', has_column_privilege('anon', 'public.pharmacies', 'is_demo', 'select'), ''
  union all
  select 'demo owner cannot sign in (banned, no password)',
         exists (select 1 from auth.users where id = '00000000-0000-4000-8000-00000000d3a0'
                 and banned_until > now() and coalesce(encrypted_password, '') = ''), ''
)
select test, case when ok then 'نجح' else 'فشل' end as result, detail from checks;
