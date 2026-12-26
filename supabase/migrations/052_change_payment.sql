-- =============================================================================
-- Dawaï — 052_change_payment
--   The payment method of a recorded sale can be corrected (« cash » said, Bankily paid) without cancelling it.
--   The total never changes, only its split between methods.
--   Owner / co-owner: any sale. Worker: his own sale, the same day, before the till of that day is closed.
--   Viewer: nothing. A closed day: managers only, after a confirmation; the closing's differences follow.
--   Every change is kept (who, when, old and new split) and shown with the sale.
-- Run once, as a whole, after 051. Then supabase/tests/052_change_payment_test.sql.
-- =============================================================================

-- When the server recorded the ticket (sold_at is the phone's hour for a sale made offline): a closing made
-- before that moment does not contain the ticket.
alter table private.sale_tickets add column recorded_at timestamptz;
update private.sale_tickets set recorded_at = sold_at where recorded_at is null;
alter table private.sale_tickets alter column recorded_at set default now();
alter table private.sale_tickets alter column recorded_at set not null;

create table private.payment_changes (
  id bigint generated always as identity primary key,
  ticket_id uuid not null references private.sale_tickets (id) on delete cascade,
  changed_by uuid references public.profiles (id) on delete set null,
  changed_at timestamptz not null default now(),
  old_payments jsonb not null,
  new_payments jsonb not null,
  closed_day boolean not null default false
);
alter table private.payment_changes enable row level security;
revoke all on private.payment_changes from public, anon, authenticated;
create index payment_changes_ticket_idx on private.payment_changes (ticket_id);
create index payment_changes_by_idx on private.payment_changes (changed_by) where changed_by is not null;

-- The closings of the ticket's day that cover its seller: the whole pharmacy's, or the seller's own.
create function private.ticket_closes(p_ticket_id uuid)
returns table (close_id uuid, closed_at timestamptz)
language sql stable security definer set search_path = ''
as $$
  select c.id, c.closed_at
  from private.sale_tickets t
  join private.cash_closes c on c.pharmacy_id = t.pharmacy_id
    and c.day = (t.sold_at at time zone private.stats_time_zone())::date
  where t.id = p_ticket_id and (not c.own_only or c.seller_id = t.sold_by)
$$;

-- Why the signed-in member may not change this ticket's payment (null = he may).
create function private.payment_change_refusal(p_ticket_id uuid)
returns text
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_ticket private.sale_tickets;
begin
  select * into v_ticket from private.sale_tickets where id = p_ticket_id;
  if not found or v_ticket.total <= 0 then
    return 'sale_not_found';
  end if;
  if private.is_viewer(v_ticket.pharmacy_id) then
    return 'viewer_read_only';
  end if;
  if private.is_owner(v_ticket.pharmacy_id) then
    return null;
  end if;
  if v_ticket.sold_by is distinct from (select auth.uid()) then
    return 'not_your_sale';
  end if;
  if (v_ticket.sold_at at time zone private.stats_time_zone())::date <> private.today_nkc() then
    return 'sale_not_today';
  end if;
  if exists (select 1 from private.ticket_closes(p_ticket_id)) then
    return 'day_closed';
  end if;
  return null;
end;
$$;

-- p_payments: [{method, amount, reference?}], their sum = the ticket's total. A method must be accepted by the
-- pharmacy, or be on the ticket already. p_confirm_closed: the manager was told the day is closed.
-- Errors: not_member, viewer_read_only, subscription_inactive, sale_not_found, not_your_sale, sale_not_today,
--   day_closed, day_closed_confirm, invalid_payment, method_not_enabled, payment_mismatch.
create function public.change_sale_payments(
  p_pharmacy_id uuid, p_ticket_id uuid, p_payments jsonb, p_confirm_closed boolean default false
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_ticket private.sale_tickets;
  v_refusal text;
  v_pay jsonb;
  v_amount numeric;
  v_paid numeric := 0;
  v_methods text[] := '{}';
  v_new jsonb := '[]';
  v_old jsonb;
  v_closed boolean;
  v_closes uuid[];
  v_close uuid;
  v_delta record;
  v_old_cash numeric;
  v_new_cash numeric;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  -- A closing being recorded right now waits, then counts the new split.
  lock table private.cash_closes in share row exclusive mode;
  select * into v_ticket from private.sale_tickets where id = p_ticket_id and pharmacy_id = p_pharmacy_id for update;
  if not found then
    raise exception 'sale_not_found';
  end if;
  v_refusal := private.payment_change_refusal(p_ticket_id);
  if v_refusal is not null then
    raise exception '%', v_refusal;
  end if;

  if p_payments is null or jsonb_typeof(p_payments) <> 'array' or jsonb_array_length(p_payments) not between 1 and 10 then
    raise exception 'invalid_payment';
  end if;
  for v_pay in select e.value from jsonb_array_elements(p_payments) as e loop
    begin
      v_amount := (v_pay ->> 'amount')::numeric;
    exception when others then
      raise exception 'invalid_payment';
    end;
    if v_amount is null or v_amount <= 0 or v_amount <> round(v_amount, 2) or v_amount > v_ticket.total
       or (v_pay ->> 'method') is null or (v_pay ->> 'method') = any (v_methods)
       or char_length(btrim(coalesce(v_pay ->> 'reference', ''))) > 60 then
      raise exception 'invalid_payment';
    end if;
    if not exists (
         select 1 from private.payment_methods m
         left join private.pharmacy_payment_methods pm on pm.pharmacy_id = p_pharmacy_id and pm.method = m.code
         where m.code = v_pay ->> 'method' and m.active and (m.code = 'cash' or pm.enabled))
       and not exists (select 1 from private.sale_payments y where y.ticket_id = p_ticket_id and y.method = v_pay ->> 'method') then
      raise exception 'method_not_enabled';
    end if;
    v_methods := array_append(v_methods, v_pay ->> 'method');
    v_paid := v_paid + v_amount;
    v_new := v_new || jsonb_build_array(jsonb_build_object(
      'method', v_pay ->> 'method', 'amount', round(v_amount, 2),
      'reference', nullif(btrim(coalesce(v_pay ->> 'reference', '')), '')));
  end loop;
  if v_paid <> v_ticket.total then
    raise exception 'payment_mismatch';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('method', y.method, 'amount', y.amount, 'reference', y.reference) order by y.id), '[]'::jsonb)
  into v_old from private.sale_payments y where y.ticket_id = p_ticket_id;
  -- Nothing different (whatever the order): nothing written.
  if (select jsonb_agg(e.value order by e.value ->> 'method') from jsonb_array_elements(v_old) as e)
     = (select jsonb_agg(e.value order by e.value ->> 'method') from jsonb_array_elements(v_new) as e) then
    return jsonb_build_object('changed', false, 'closes', 0);
  end if;

  v_closed := exists (select 1 from private.ticket_closes(p_ticket_id));
  if v_closed and not coalesce(p_confirm_closed, false) then
    raise exception 'day_closed_confirm';
  end if;
  -- Only the closings that counted this ticket (made after it was recorded).
  select coalesce(array_agg(c.close_id), '{}') into v_closes
  from private.ticket_closes(p_ticket_id) c where c.closed_at >= v_ticket.recorded_at;

  select coalesce(sum((e.value ->> 'amount')::numeric), 0) into v_old_cash
  from jsonb_array_elements(v_old) as e where e.value ->> 'method' = 'cash';
  select coalesce(sum((e.value ->> 'amount')::numeric), 0) into v_new_cash
  from jsonb_array_elements(v_new) as e where e.value ->> 'method' = 'cash';

  delete from private.sale_payments where ticket_id = p_ticket_id;
  insert into private.sale_payments (ticket_id, method, amount, reference)
  select p_ticket_id, e.value ->> 'method', (e.value ->> 'amount')::numeric, e.value ->> 'reference'
  from jsonb_array_elements(v_new) with ordinality as e(value, n) order by e.n;
  -- The money handed over belonged to the old cash part.
  if v_new_cash <> v_old_cash then
    update private.sale_tickets set cash_received = null where id = p_ticket_id;
  end if;

  -- Each closing that counted the ticket: expected moves by what moved, the counted amounts stay.
  foreach v_close in array v_closes loop
    for v_delta in
      select d.method, sum(d.amount) as amount
      from (
        select e.value ->> 'method' as method, -((e.value ->> 'amount')::numeric) as amount from jsonb_array_elements(v_old) as e
        union all
        select e.value ->> 'method', (e.value ->> 'amount')::numeric from jsonb_array_elements(v_new) as e
      ) d
      group by d.method
      having sum(d.amount) <> 0
    loop
      insert into private.cash_close_lines as l (close_id, method, expected, counted)
      values (v_close, v_delta.method, v_delta.amount, 0)
      on conflict (close_id, method) do update set expected = l.expected + excluded.expected;
    end loop;
  end loop;

  insert into private.payment_changes (ticket_id, changed_by, old_payments, new_payments, closed_day)
  values (p_ticket_id, (select auth.uid()), v_old, v_new, v_closed);
  return jsonb_build_object('changed', true, 'closes', cardinality(v_closes));
end;
$$;

-- The log of sales also says: may this person change the payment, is the day closed, who changed it.
do $patch$
declare
  v_def text := pg_get_functiondef('public.sale_tickets(uuid,date,date,uuid,text,integer,integer)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, '''cash_received'', max(t.cash_received),',
    '''cash_received'', max(t.cash_received),
          ''can_change_payment'', private.payment_change_refusal(p.k) is null and private.pharmacy_has_paid_access(p_pharmacy_id),
          ''day_closed'', exists (select 1 from private.ticket_closes(p.k)),
          ''payment_changes'', coalesce((select jsonb_agg(jsonb_build_object(
                                   ''at'', h.changed_at, ''by'', coalesce(nullif(hp.full_name, ''''), hp.email),
                                   ''old'', h.old_payments, ''new'', h.new_payments, ''closed_day'', h.closed_day) order by h.id desc)
                                 from private.payment_changes h
                                 left join public.profiles hp on hp.id = h.changed_by
                                 where h.ticket_id = p.k), ''[]''::jsonb),');
  if v_new = v_def then
    raise exception 'patch 052: sale_tickets not changed';
  end if;
  execute v_new;
end;
$patch$;

revoke all on function private.ticket_closes(uuid), private.payment_change_refusal(uuid) from public, anon, authenticated;
revoke all on function public.change_sale_payments(uuid, uuid, jsonb, boolean) from public, anon;
grant execute on function public.change_sale_payments(uuid, uuid, jsonb, boolean) to authenticated;

notify pgrst, 'reload schema';
