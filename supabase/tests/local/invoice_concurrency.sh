#!/usr/bin/env bash
# 071: many devices press « invoice » at the same instant, each on its own connection.
# 60 sales, 2 devices on each = 120 sessions held at a barrier and released together.
#   bash supabase/tests/local/invoice_concurrency.sh
source "$(dirname "$0")/db.sh"
SALES=60
db_start
db_migrate 001 999

q >/dev/null <<SQL
insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data)
values ('00000000-0000-4000-8000-000000000071', 'c071@dawai.test', 'authenticated', 'authenticated', false, '{"full_name":"C 071"}');
insert into public.pharmacies (id, name, quartier, owner_id)
values ('00000000-0000-4000-8000-0000000000a1', 'Concurrency 071', 'ksar', '00000000-0000-4000-8000-000000000071');
insert into public.pharmacy_members (pharmacy_id, user_id, role, status)
values ('00000000-0000-4000-8000-0000000000a1', '00000000-0000-4000-8000-000000000071', 'owner', 'active')
on conflict (pharmacy_id, user_id) do nothing;
update private.subscriptions set plan = 'paid', ends_at = now() + interval '100 days', suspended_at = null;
insert into public.medicines (id, name, verified) values ('00000000-0000-4000-8000-0000000000b1', 'CONCURRENCY 071', true);
insert into public.inventory (pharmacy_id, medicine_id, quantity, sale_price)
values ('00000000-0000-4000-8000-0000000000a1', '00000000-0000-4000-8000-0000000000b1', 100000, 100);
create table public.c071_keys as select g as n, gen_random_uuid() as k from generate_series(1, $SALES) g;
create table public.c071_got (sale integer, number text);
grant select on public.c071_keys to authenticated;
grant insert on public.c071_got to authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000071","role":"authenticated"}', false);
set role authenticated;
select public.sell_cart('00000000-0000-4000-8000-0000000000a1', k,
  '[{"medicine_id":"00000000-0000-4000-8000-0000000000b1","quantity":1}]', 0, '[{"method":"cash","amount":100}]')
from public.c071_keys;
SQL

# The barrier: one session holds the lock until every device is waiting on it.
q >/dev/null <<SQL &
select pg_advisory_lock(71);
do \$\$ begin
  while (select count(*) from pg_locks where locktype = 'advisory' and objid = 71 and not granted) < $((SALES * 2)) loop
    perform pg_sleep(0.05);
  end loop;
end \$\$;
select pg_advisory_unlock(71);
SQL
until [[ "$(q -A -t -c "select count(*) from pg_locks where locktype = 'advisory' and objid = 71 and granted")" == 1 ]]; do sleep 0.1; done

for n in $(seq 1 $SALES); do
  for device in 1 2; do
    q >/dev/null <<SQL &
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000071","role":"authenticated"}', false);
set role authenticated;
select pg_advisory_lock_shared(71);
insert into public.c071_got
select $n, public.create_sale_invoice('00000000-0000-4000-8000-0000000000a1', k) ->> 'number' from public.c071_keys where n = $n;
SQL
  done
done
wait

q -A -t -F '|' <<SQL
with inv as (select * from private.sale_invoices where pharmacy_id = '00000000-0000-4000-8000-0000000000a1')
select 'answers received', (select count(*) from public.c071_got), $((SALES * 2))
union all select 'invoices stored', (select count(*) from inv), $SALES
union all select 'different numbers', (select count(distinct number) from inv), $SALES
union all select 'first .. last (no hole)', (select max(seq) - min(seq) + 1 from inv), $SALES
union all select 'counter', (select last from private.sale_invoice_counters), $SALES
union all select 'sales where both devices got one same number',
  (select count(*) from (select sale from public.c071_got group by sale having count(*) = 2 and count(distinct number) = 1) s), $SALES;
SQL
