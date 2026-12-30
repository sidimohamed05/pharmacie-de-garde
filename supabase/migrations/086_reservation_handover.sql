-- Dawaï — 086: handing over a reservation.
--   The customer's code (DW-XXXX) is checked by the server; handing over without it needs a reason, kept with who
--   and when. The payment method chosen at the counter replaces the « cash » the sale trigger (050) writes, so the
--   money is counted in the right place (till, day, shift). The older RPCs stay: the live app still calls them.

create table private.reservation_handovers (
  reservation_id uuid primary key references public.reservations (id) on delete cascade,
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  handed_by uuid references public.profiles (id) on delete set null,
  handed_at timestamptz not null default now(),
  -- null: the customer gave the code.
  no_code_reason text check (no_code_reason is null or char_length(no_code_reason) between 3 and 200)
);
alter table private.reservation_handovers enable row level security;
revoke all on private.reservation_handovers from public, anon, authenticated;
create index reservation_handovers_pharmacy_idx on private.reservation_handovers (pharmacy_id, handed_at);
create index reservation_handovers_handed_by_idx on private.reservation_handovers (handed_by) where handed_by is not null;

create function public.collect_reservation(
  p_reservation_id uuid, p_method text default 'cash', p_code text default null, p_no_code_reason text default null,
  p_location jsonb default null, p_device text default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_res public.reservations;
  v_reason text := nullif(btrim(coalesce(p_no_code_reason, '')), '');
  v_result jsonb;
  v_ticket uuid;
  v_paid boolean := false;
begin
  perform private.assert_not_anonymous();
  -- Refuses a stranger and a viewer, and locks the row.
  v_res := private.member_reservation(p_reservation_id);

  if v_reason is null then
    if upper(regexp_replace(coalesce(p_code, ''), '[^0-9A-Za-z]', '', 'g')) <> replace(v_res.code, '-', '') then
      raise exception 'wrong_code';
    end if;
  elsif char_length(v_reason) not between 3 and 200 then
    raise exception 'invalid_reason';
  end if;

  -- Same methods as a sale, except credit (it needs a customer account).
  if not exists (
       select 1 from private.payment_methods m
       left join private.pharmacy_payment_methods pm on pm.pharmacy_id = v_res.pharmacy_id and pm.method = m.code
       where m.code = p_method and m.code <> 'credit' and m.active and (m.code = 'cash' or pm.enabled)) then
    raise exception 'method_not_enabled';
  end if;

  -- Status, stock, sale and the position rule, as before.
  v_result := private.collect_reservation_located(v_res.id, p_location, p_device);

  select s.cart_id into v_ticket from private.sales s
  where s.reservation_id = v_res.id and s.pharmacy_id = v_res.pharmacy_id limit 1;
  -- No ticket: the medicine has no sale price, so no money is recorded.
  if v_ticket is not null then
    update private.sale_payments set method = p_method where ticket_id = v_ticket;
    v_paid := found;
  end if;

  insert into private.reservation_handovers (reservation_id, pharmacy_id, handed_by, no_code_reason)
  values (v_res.id, v_res.pharmacy_id, (select auth.uid()), v_reason);

  return v_result || jsonb_build_object('paid', v_paid);
end;
$$;

-- What the requests screen shows after the hand-over: the method(s) for every member, and « without code »
-- (reason, who, when) for the owner, co-owner and viewer only.
create function public.reservation_handovers(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_oversight boolean;
begin
  perform private.assert_not_anonymous();
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  v_oversight := private.can_see_owner_data(p_pharmacy_id);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', r.id,
             'methods', coalesce((select jsonb_agg(distinct y.method)
                                  from private.sales s join private.sale_payments y on y.ticket_id = s.cart_id
                                  where s.reservation_id = r.id and s.pharmacy_id = p_pharmacy_id), '[]'::jsonb),
             'no_code', case when v_oversight and h.no_code_reason is not null then jsonb_build_object(
                          'reason', h.no_code_reason, 'by', coalesce(nullif(p.full_name, ''), p.email), 'at', h.handed_at) end))
    from public.reservations r
    left join private.reservation_handovers h on h.reservation_id = r.id
    left join public.profiles p on p.id = h.handed_by
    where r.pharmacy_id = p_pharmacy_id and r.collected_at is not null and r.created_at >= now() - interval '48 hours'
  ), '[]'::jsonb);
end;
$$;

revoke all on function public.collect_reservation(uuid, text, text, text, jsonb, text), public.reservation_handovers(uuid)
  from public, anon;
grant execute on function public.collect_reservation(uuid, text, text, text, jsonb, text), public.reservation_handovers(uuid)
  to authenticated;
