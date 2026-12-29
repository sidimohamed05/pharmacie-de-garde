-- =============================================================================
-- Dawaï — 077_change_sale_price
--   The price of one box of a recorded sale line can be corrected. The line, the sale's total, the profit, the
--   statistics of the day of the sale, the money of the sale and the customer's debt follow. The quantity never changes.
--   Who: the seller, on his own sales; the owner / co-owner, on any sale. Viewer: nothing.
--   The difference goes on the credit part of the sale when there is one (raised: added to it; lowered: taken off it
--   first), else on cash, else on the method used.
--   Refused: a line with boxes given back; a sale with an issued invoice (071); a sale with no recorded payment; a
--   lowering that would pay back more than what is left of a method after returns, or more than the customer still owes.
--   A closed day: the owner / co-owner only, after a confirmation; the closing follows. Every change is kept.
-- Run once, as a whole, after 076. Then supabase/tests/077_change_sale_price_test.sql.
-- =============================================================================

create table private.sale_price_changes (
  id bigint generated always as identity primary key,
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  ticket_id uuid not null references private.sale_tickets (id) on delete cascade,
  sale_id uuid not null,
  quantity integer not null,
  old_price numeric(12, 2) not null,
  new_price numeric(12, 2) not null,
  old_total numeric(14, 2) not null,                     -- of the whole sale
  new_total numeric(14, 2) not null,
  old_payments jsonb not null,
  new_payments jsonb not null,
  closed_day boolean not null default false,
  changed_by uuid references public.profiles (id) on delete set null,
  changed_at timestamptz not null default clock_timestamp()
);
alter table private.sale_price_changes enable row level security;
revoke all on private.sale_price_changes from public, anon, authenticated;
create index sale_price_changes_ticket_idx on private.sale_price_changes (ticket_id);
create index sale_price_changes_pharmacy_idx on private.sale_price_changes (pharmacy_id);
create index sale_price_changes_by_idx on private.sale_price_changes (changed_by) where changed_by is not null;

-- Why the signed-in member may not change any price of this sale (null = he may). A line with returned boxes is
-- refused on top of this.
create function private.price_change_refusal(p_pharmacy_id uuid, p_ticket_id uuid)
returns text
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_ticket private.sale_tickets;
begin
  select * into v_ticket from private.sale_tickets where id = p_ticket_id and pharmacy_id = p_pharmacy_id;
  if not found then
    return 'sale_not_found';
  end if;
  if private.is_viewer(p_pharmacy_id) then
    return 'viewer_read_only';
  end if;
  if not private.is_owner(p_pharmacy_id)
     and (v_ticket.sold_by is distinct from (select auth.uid()) or not private.is_team_member(p_pharmacy_id)) then
    return 'not_your_sale';
  end if;
  if exists (select 1 from private.sale_invoices i where i.pharmacy_id = p_pharmacy_id and i.sale_key = p_ticket_id) then
    return 'sale_invoiced';
  end if;
  if not private.is_owner(p_pharmacy_id) and exists (select 1 from private.ticket_closes(p_ticket_id)) then
    return 'day_closed';
  end if;
  return null;
end;
$$;
revoke all on function private.price_change_refusal(uuid, uuid) from public, anon, authenticated;

-- p_old_price: the price on screen (changed meanwhile: refused). The same new price twice changes nothing.
-- Errors: not_member, viewer_read_only, subscription_inactive, invalid_price, sale_not_found, not_your_sale,
--   sale_invoiced, day_closed, day_closed_confirm, line_returned, price_changed, sale_returned, credit_not_allowed,
--   debt_already_paid, sale_linked_gti, payment_mismatch.
create function public.change_sale_price(
  p_pharmacy_id uuid, p_sale_id uuid, p_old_price numeric, p_new_price numeric, p_confirm_closed boolean default false
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_sale private.sales;
  v_ticket private.sale_tickets;
  v_refusal text;
  v_amount numeric;
  v_delta numeric;
  v_rest numeric;
  v_part numeric;
  v_old jsonb;
  v_new jsonb;
  v_pay record;
  v_customer uuid;
  v_balance numeric;
  v_closed boolean;
  v_close uuid;
  v_move record;
  v_closes integer := 0;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if p_new_price is null or not private.valid_sale_price(p_new_price) then
    raise exception 'invalid_price';
  end if;
  -- The same locks, in the same order, as a return: the two cannot cross.
  lock table private.cash_closes in share row exclusive mode;
  select * into v_sale from private.sales where pharmacy_id = p_pharmacy_id and id = p_sale_id;
  if not found or v_sale.cart_id is null or v_sale.unit_price is null then
    raise exception 'sale_not_found';
  end if;
  perform pg_advisory_xact_lock(hashtext('return:' || v_sale.cart_id::text));
  select * into v_ticket from private.sale_tickets where id = v_sale.cart_id and pharmacy_id = p_pharmacy_id for update;
  v_refusal := private.price_change_refusal(p_pharmacy_id, v_sale.cart_id);
  if v_refusal is not null then
    raise exception '%', v_refusal;
  end if;
  select * into v_sale from private.sales where pharmacy_id = p_pharmacy_id and id = p_sale_id for update;
  if exists (select 1 from private.sale_return_lines l where l.sale_id = p_sale_id) then
    raise exception 'line_returned';
  end if;
  if v_sale.unit_price = p_new_price then
    return jsonb_build_object('changed', false, 'total', v_ticket.total, 'closes', 0);
  end if;
  if v_sale.unit_price is distinct from p_old_price then
    raise exception 'price_changed';
  end if;
  v_amount := round(v_sale.quantity * p_new_price - v_sale.cart_discount, 2);
  if v_amount < 0 then
    raise exception 'invalid_price';
  end if;
  v_delta := v_amount - v_sale.amount;
  v_closed := exists (select 1 from private.ticket_closes(v_ticket.id));
  if v_closed and not coalesce(p_confirm_closed, false) then
    raise exception 'day_closed_confirm';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('method', y.method, 'amount', y.amount) order by y.id), '[]'::jsonb)
  into v_old from private.sale_payments y where y.ticket_id = v_ticket.id;
  if v_old = '[]'::jsonb and v_ticket.total > 0 then
    raise exception 'sale_not_found';
  end if;
  select y.customer_id into v_customer from private.sale_payments y
  where y.ticket_id = v_ticket.id and y.method = 'credit' order by y.id limit 1;
  if v_customer is not null then
    if not private.can_credit(p_pharmacy_id) then
      raise exception 'credit_not_allowed';
    end if;
    perform pg_advisory_xact_lock(hashtext('customer:' || v_customer::text));
    v_balance := private.customer_balance(v_customer);
  end if;

  if v_delta > 0 then
    select y.id, y.method into v_pay from private.sale_payments y
    where y.ticket_id = v_ticket.id
    order by (y.method = 'credit') desc, (y.method = 'cash') desc, y.id limit 1;
    if found then
      update private.sale_payments set amount = amount + v_delta where id = v_pay.id;
    else
      insert into private.sale_payments (ticket_id, method, amount) values (v_ticket.id, 'cash', v_delta);
    end if;
  elsif v_delta < 0 then
    v_rest := -v_delta;
    -- Each method gives up to what it brought in and has not given back.
    for v_pay in
      select y.id, y.method, y.amount, y.customer_id,
             y.amount - coalesce((select sum(f.amount) from private.sale_return_refunds f
                                  join private.sale_returns r on r.id = f.return_id
                                  where r.sale_key = v_ticket.id and f.method = y.method), 0) as free
      from private.sale_payments y where y.ticket_id = v_ticket.id
      order by (y.method = 'credit') desc, (y.method = 'cash') desc, y.id
    loop
      exit when v_rest <= 0;
      v_part := least(v_rest, v_pay.free);
      continue when v_part <= 0;
      if v_part = v_pay.amount then
        -- A credit sale read from GTI as well: without its credit part, the GTI line would count again.
        if v_pay.method = 'credit' and exists (select 1 from private.gti_invoices g where g.sale_ticket_id = v_ticket.id) then
          raise exception 'sale_linked_gti';
        end if;
        delete from private.sale_payments where id = v_pay.id;
      else
        update private.sale_payments set amount = amount - v_part where id = v_pay.id;
      end if;
      v_rest := v_rest - v_part;
    end loop;
    if v_rest > 0 then
      raise exception '%', case when exists (select 1 from private.sale_returns r where r.sale_key = v_ticket.id)
                               then 'sale_returned' else 'payment_mismatch' end;
    end if;
  end if;

  if v_customer is not null and v_delta < 0 then
    if private.customer_balance(v_customer) < least(0, v_balance) then
      raise exception 'debt_already_paid';
    end if;
  end if;

  -- The summaries by day and hour follow by their trigger (sales_to_summary).
  update private.sales set unit_price = p_new_price, price_by = v_uid
  where pharmacy_id = p_pharmacy_id and id = p_sale_id and sold_at = v_sale.sold_at;
  update private.sale_tickets set total = total + v_delta where id = v_ticket.id;

  select coalesce(jsonb_agg(jsonb_build_object('method', y.method, 'amount', y.amount) order by y.id), '[]'::jsonb)
  into v_new from private.sale_payments y where y.ticket_id = v_ticket.id;

  -- What moved, method by method.
  for v_move in
    select d.method, sum(d.amount) as amount
    from (
      select e.value ->> 'method' as method, -((e.value ->> 'amount')::numeric) as amount from jsonb_array_elements(v_old) as e
      union all
      select e.value ->> 'method', (e.value ->> 'amount')::numeric from jsonb_array_elements(v_new) as e
    ) d
    group by d.method
    having sum(d.amount) <> 0
  loop
    -- The money handed over belonged to the old cash part.
    if v_move.method = 'cash' then
      update private.sale_tickets set cash_received = null where id = v_ticket.id;
    end if;
    -- Each closing that counted the sale: what it expected follows; cash keeps what was counted.
    for v_close in select c.close_id from private.ticket_closes(v_ticket.id) c where c.closed_at >= v_ticket.recorded_at loop
      insert into private.cash_close_lines as l (close_id, method, expected, counted)
      values (v_close, v_move.method, v_move.amount, case when v_move.method = 'cash' then 0 else v_move.amount end)
      on conflict (close_id, method) do update
        set expected = l.expected + excluded.expected,
            counted = case when l.method <> 'cash' and not l.typed then l.expected + excluded.expected else l.counted end;
      v_closes := v_closes + 1;
    end loop;
  end loop;

  insert into private.sale_price_changes (pharmacy_id, ticket_id, sale_id, quantity, old_price, new_price, old_total,
                                          new_total, old_payments, new_payments, closed_day, changed_by)
  values (p_pharmacy_id, v_ticket.id, p_sale_id, v_sale.quantity, v_sale.unit_price, p_new_price, v_ticket.total,
          v_ticket.total + v_delta, v_old, v_new, v_closed, v_uid);
  return jsonb_build_object('changed', true, 'total', v_ticket.total + v_delta, 'closes', v_closes);
end;
$$;
revoke all on function public.change_sale_price(uuid, uuid, numeric, numeric, boolean) from public, anon;
grant execute on function public.change_sale_price(uuid, uuid, numeric, numeric, boolean) to authenticated;

-- The log of sales also says: may this person change a price, and what was changed.
do $patch$
declare
  v_def text := pg_get_functiondef('public.sale_tickets(uuid,date,date,uuid,text,integer,integer)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, '''day_closed'', exists (select 1 from private.ticket_closes(p.k)),',
    '''day_closed'', exists (select 1 from private.ticket_closes(p.k)),
          ''price_refusal'', case when private.pharmacy_has_paid_access(p_pharmacy_id)
                                then private.price_change_refusal(p_pharmacy_id, p.k) else ''subscription_inactive'' end,
          ''price_changes'', coalesce((select jsonb_agg(jsonb_build_object(
                                 ''at'', h.changed_at, ''by'', coalesce(nullif(cp.full_name, ''''), cp.email),
                                 ''sale_id'', h.sale_id, ''old'', h.old_price, ''new'', h.new_price,
                                 ''old_total'', h.old_total, ''new_total'', h.new_total, ''closed_day'', h.closed_day) order by h.id desc)
                               from private.sale_price_changes h left join public.profiles cp on cp.id = h.changed_by
                               where h.ticket_id = p.k and h.pharmacy_id = p_pharmacy_id), ''[]''::jsonb),');
  if v_new = v_def then raise exception 'patch 077: sale_tickets'; end if;
  execute v_new;
end;
$patch$;

notify pgrst, 'reload schema';
