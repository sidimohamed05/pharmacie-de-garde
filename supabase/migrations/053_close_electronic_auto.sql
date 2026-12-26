-- =============================================================================
-- Dawaï — 053_close_electronic_auto
--   At the daily closing, what went to an electronic method (not cash) counts itself: counted = expected, unless
--   another amount is typed. A payment corrected after the closing keeps it so: only cash shows a real difference.
--   Each closing also says which sales were corrected after it.
-- Run once, as a whole, after 052. Then supabase/tests/053_close_electronic_auto_test.sql.
-- =============================================================================

-- typed: somebody wrote another amount than the expected one (electronic methods only; cash is always counted).
alter table private.cash_close_lines add column typed boolean not null default false;

-- Closings made before this migration. « Before the corrections of 052 » each line expected: what it expects now
-- minus what those corrections moved. An electronic amount equal to that was not a different amount (052 also added
-- lines with counted 0 and nothing expected): it follows the expected one now.
with moved as (
  select c.id as close_id, d.method, sum(d.amount) as amount
  from private.cash_closes c
  join private.sale_tickets t on t.pharmacy_id = c.pharmacy_id
    and c.day = (t.sold_at at time zone private.stats_time_zone())::date
    and (not c.own_only or c.seller_id = t.sold_by)
    and t.recorded_at <= c.closed_at
  join private.payment_changes h on h.ticket_id = t.id and h.changed_at >= c.closed_at
  cross join lateral (
    select e.value ->> 'method' as method, -((e.value ->> 'amount')::numeric) as amount from jsonb_array_elements(h.old_payments) as e
    union all
    select e.value ->> 'method', (e.value ->> 'amount')::numeric from jsonb_array_elements(h.new_payments) as e
  ) d
  group by c.id, d.method
),
lines as (
  select l.close_id, l.method, l.counted = l.expected - coalesce(m.amount, 0) as automatic
  from private.cash_close_lines l
  left join moved m on m.close_id = l.close_id and m.method = l.method
  where l.method <> 'cash'
)
update private.cash_close_lines l
set typed = not x.automatic,
    counted = case when x.automatic then greatest(0, l.expected) else l.counted end
from lines x
where x.close_id = l.close_id and x.method = l.method;

-- p_counted: [{method, counted}]. Cash is required when expected; an electronic method left out counts itself.
create or replace function public.close_cash(p_pharmacy_id uuid, p_day date, p_counted jsonb, p_note text default null, p_key uuid default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_own boolean;
  v_seller uuid;
  v_id uuid := coalesce(p_key, gen_random_uuid());
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if exists (select 1 from private.cash_closes c where c.id = v_id and c.pharmacy_id = p_pharmacy_id and c.closed_by = v_uid) then
    return v_id;
  end if;
  if p_day is null or p_day > private.today_nkc() or p_day < private.today_nkc() - 31 then
    raise exception 'invalid_period';
  end if;
  if p_counted is null or jsonb_typeof(p_counted) <> 'array' or jsonb_array_length(p_counted) > 20
     or exists (select 1 from jsonb_array_elements(p_counted) as e
                where coalesce(e.value ->> 'counted', '') !~ '^[0-9]{1,10}([.][0-9]{1,2})?$'
                   or not exists (select 1 from private.payment_methods m where m.code = e.value ->> 'method'))
     or (select count(*) <> count(distinct e.value ->> 'method') from jsonb_array_elements(p_counted) as e) then
    raise exception 'invalid_closing';
  end if;
  v_own := not private.is_owner(p_pharmacy_id);
  v_seller := case when v_own then v_uid end;
  -- Cash is counted by hand; and something must be closed.
  if exists (select 1 from private.cash_expected(p_pharmacy_id, p_day, v_seller) x
             where x.method = 'cash' and not exists (select 1 from jsonb_array_elements(p_counted) as e where e.value ->> 'method' = 'cash'))
     or (jsonb_array_length(p_counted) = 0 and not exists (select 1 from private.cash_expected(p_pharmacy_id, p_day, v_seller))) then
    raise exception 'invalid_closing';
  end if;
  insert into private.cash_closes (id, pharmacy_id, day, seller_id, closed_by, own_only, note)
  values (v_id, p_pharmacy_id, p_day, v_seller, v_uid, v_own, left(nullif(btrim(coalesce(p_note, '')), ''), 300));
  insert into private.cash_close_lines (close_id, method, expected, counted, typed)
  select v_id, coalesce(x.method, c.method), coalesce(x.expected, 0), coalesce(c.counted, x.expected),
         coalesce(x.method, c.method) <> 'cash' and c.counted is not null and c.counted <> coalesce(x.expected, 0)
  from private.cash_expected(p_pharmacy_id, p_day, v_seller) x
  full join (select e.value ->> 'method' as method, (e.value ->> 'counted')::numeric as counted
             from jsonb_array_elements(p_counted) as e) c on c.method = x.method;
  return v_id;
end;
$$;

-- A correction on a closed day: an electronic amount nobody typed follows the expected one.
do $patch$
declare
  v_def text := pg_get_functiondef('public.change_sale_payments(uuid,uuid,jsonb,boolean)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, 'values (v_close, v_delta.method, v_delta.amount, 0)
      on conflict (close_id, method) do update set expected = l.expected + excluded.expected;',
    'values (v_close, v_delta.method, v_delta.amount, case when v_delta.method = ''cash'' then 0 else greatest(0, v_delta.amount) end)
      on conflict (close_id, method) do update
        set expected = l.expected + excluded.expected,
            counted = case when l.method <> ''cash'' and not l.typed then greatest(0, l.expected + excluded.expected) else l.counted end;');
  if v_new = v_def then
    raise exception 'patch 053: change_sale_payments not changed';
  end if;
  execute v_new;
end;
$patch$;

-- cash_day: each closing also gives the sales it counted that were corrected afterwards.
do $patch$
declare
  v_def text := pg_get_functiondef('public.cash_day(uuid,date)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, '''own_only'', c.own_only, ''note'', c.note,',
    '''own_only'', c.own_only, ''note'', c.note,
               ''changed_ids'', (select coalesce(jsonb_agg(distinct h.ticket_id), ''[]''::jsonb)
                               from private.payment_changes h
                               join private.sale_tickets t on t.id = h.ticket_id
                               where t.pharmacy_id = c.pharmacy_id and h.changed_at >= c.closed_at and t.recorded_at <= c.closed_at
                                 and (t.sold_at at time zone private.stats_time_zone())::date = c.day
                                 and (not c.own_only or c.seller_id = t.sold_by)),');
  if v_new = v_def then
    raise exception 'patch 053: cash_day not changed';
  end if;
  execute v_new;
end;
$patch$;

notify pgrst, 'reload schema';
