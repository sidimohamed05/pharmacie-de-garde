-- =============================================================================
-- Dawaï — 084_owner_non_cash: two owner operations with a physical effect and no money.
--   1. settle_supplier: lowers what is owed to a supplier like a payment, but no money leaves. The row has no
--      payment method, so the till (private.cash_flows: day, shift, closing, report) never sees it.
--   2. withdraw_stock: boxes leave the stock without a sale (nothing in private.sales: no revenue, profit, cash
--      or statistics).
--   Both: owner / co-owner only, a reason is required, and who and when are kept.
-- Run once, as a whole, after 083. Then supabase/tests/084_owner_non_cash_test.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. A settlement is a supplier payment with a reason and no method
-- -----------------------------------------------------------------------------
alter table private.supplier_payments
  add column settle_reason text check (settle_reason in ('credit_note', 'owner_money', 'correction')),
  add column settle_note text check (settle_note is null or char_length(settle_note) <= 300);
alter table private.supplier_payments alter column method drop not null;
alter table private.supplier_payments
  add constraint supplier_payments_method_or_reason check ((method is null) = (settle_reason is not null));

-- The amount is shared over the debts exactly as a payment (pay_supplier, which also refuses whoever is not the
-- owner), then the rows lose their method. One transaction: no reader ever sees them as cash.
-- Errors: those of pay_supplier, and reason_required.
create function public.settle_supplier(
  p_pharmacy_id uuid, p_key uuid, p_supplier_id uuid, p_amount numeric, p_reason text,
  p_note text default null, p_invoice_id uuid default null, p_invoice_ids uuid[] default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_result jsonb;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if p_reason is null or p_reason not in ('credit_note', 'owner_money', 'correction') then
    raise exception 'reason_required';
  end if;
  if char_length(coalesce(v_note, '')) > 300 then
    raise exception 'invalid_input';
  end if;
  v_result := public.pay_supplier(p_pharmacy_id, p_key, p_supplier_id, p_amount, 'cash', p_invoice_id, null, p_invoice_ids);
  -- A key already used stays what it was: a cash payment is never turned into a settlement.
  if not (v_result ->> 'replayed')::boolean then
    update private.supplier_payments set method = null, settle_reason = p_reason, settle_note = v_note
    where pharmacy_id = p_pharmacy_id and group_key = p_key;
  end if;
  return v_result;
end;
$$;

-- -----------------------------------------------------------------------------
-- 2. Stock withdrawals
-- -----------------------------------------------------------------------------
create table private.stock_withdrawals (
  id uuid primary key,                                   -- chosen by the screen: sent twice, recorded once
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  medicine_id uuid not null references public.medicines (id),
  quantity integer not null check (quantity between 1 and 100000),
  reason text not null check (reason in ('owner_withdrawal', 'personal_use')),
  note text check (note is null or char_length(note) <= 300),
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now()
);
alter table private.stock_withdrawals enable row level security;
revoke all on private.stock_withdrawals from public, anon, authenticated;
create index stock_withdrawals_pharmacy_idx on private.stock_withdrawals (pharmacy_id, created_at desc);
create index stock_withdrawals_medicine_idx on private.stock_withdrawals (medicine_id);
create index stock_withdrawals_created_by_idx on private.stock_withdrawals (created_by) where created_by is not null;

-- The boxes leave as in a sale (nearest expiry first, never an expired one: those are thrown away from the batches).
-- Returns the quantity left in stock.
-- Errors: not_member, viewer_read_only, subscription_inactive, not_owner, reason_required, invalid_quantity,
--   invalid_input, not_in_stock_list, insufficient_stock.
create function public.withdraw_stock(
  p_pharmacy_id uuid, p_key uuid, p_medicine_id uuid, p_quantity integer, p_reason text, p_note text default null
)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_reason is null or p_reason not in ('owner_withdrawal', 'personal_use') then
    raise exception 'reason_required';
  end if;
  if p_quantity is null or p_quantity < 1 or p_quantity > 100000 then
    raise exception 'invalid_quantity';
  end if;
  if p_key is null or char_length(coalesce(v_note, '')) > 300 then
    raise exception 'invalid_input';
  end if;
  perform pg_advisory_xact_lock(hashtext('withdrawal:' || p_key::text));
  if not exists (select 1 from private.stock_withdrawals w where w.id = p_key and w.pharmacy_id = p_pharmacy_id) then
    perform private.take_stock(p_pharmacy_id, p_medicine_id, p_quantity);
    -- what take_stock remembers for the sale that follows: there is none here (067)
    perform set_config('dawai.sale_batches', '', true);
    perform set_config('dawai.sale_expiry', '', true);
    insert into private.stock_withdrawals (id, pharmacy_id, medicine_id, quantity, reason, note, created_by)
    values (p_key, p_pharmacy_id, p_medicine_id, p_quantity, p_reason, v_note, (select auth.uid()));
  end if;
  return coalesce((select i.quantity from public.inventory i
                   where i.pharmacy_id = p_pharmacy_id and i.medicine_id = p_medicine_id), 0);
end;
$$;

-- The log. Owner, co-owner, viewer. Newest first.
create function public.list_stock_withdrawals(p_pharmacy_id uuid, p_limit integer default 100, p_offset integer default 0)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_owner_data(p_pharmacy_id);
  if p_limit is null or p_limit < 1 or p_limit > 500 or p_offset is null or p_offset < 0 then
    raise exception 'invalid_limit';
  end if;
  return jsonb_build_object(
    'total_count', (select count(*) from private.stock_withdrawals w where w.pharmacy_id = p_pharmacy_id),
    'rows', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', x.id, 'medicine_id', x.medicine_id, 'name', m.name, 'form', m.form, 'quantity', x.quantity,
               'reason', x.reason, 'note', x.note, 'at', x.created_at,
               'by', (select coalesce(nullif(full_name, ''), email) from public.profiles where id = x.created_by)
             ) order by x.created_at desc, x.id)
      from (select * from private.stock_withdrawals w where w.pharmacy_id = p_pharmacy_id
            order by w.created_at desc, w.id limit p_limit offset p_offset) x
      join public.medicines m on m.id = x.medicine_id), '[]'::jsonb));
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. Where the settlements are read (patches of the live definitions, so nothing else changes)
-- -----------------------------------------------------------------------------
do $patch$
declare
  v_def text;
  v_new text;
begin
  -- « paid » of the purchase statistics is money that left
  v_def := pg_get_functiondef('public.purchase_stats(uuid,date,date)'::regprocedure);
  v_new := replace(v_def, 'and p.voided_at is null and p.day between p_from and p_to',
    'and p.voided_at is null and p.settle_reason is null and p.day between p_from and p_to');
  if v_new = v_def then raise exception 'patch 084: purchase_stats'; end if;
  execute v_new;

  v_def := pg_get_functiondef('public.supplier_statement(uuid,uuid)'::regprocedure);
  v_new := replace(v_def, '(select p.group_key from private.supplier_payments p where p.id = r.seq) end',
    '(select p.group_key from private.supplier_payments p where p.id = r.seq) end,
                 ''settle_reason'', case when r.kind = ''payment'' then
                   (select p.settle_reason from private.supplier_payments p where p.id = r.seq) end,
                 ''settle_note'', case when r.kind = ''payment'' then
                   (select p.settle_note from private.supplier_payments p where p.id = r.seq) end');
  if v_new = v_def then raise exception 'patch 084: supplier_statement'; end if;
  execute v_new;

  v_def := pg_get_functiondef('private.party_moves(uuid)'::regprocedure);
  v_new := replace(v_def, 'min(p.reference), null, null,', 'min(p.reference), min(p.settle_note), null,');
  if v_new = v_def then raise exception 'patch 084: party_moves'; end if;
  execute v_new;

  -- a payment's key is « p:<group_key> », with « :x » when it is outside the balance
  v_def := pg_get_functiondef('public.party_transactions(uuid,date,date,text[],text,uuid,integer,integer)'::regprocedure);
  v_new := replace(v_def, '''due_date'', p.due_date,',
    '''due_date'', p.due_date,
                 ''settle_reason'', case when p.kind = ''payment'' and p.method is null then
                   (select s.settle_reason from private.supplier_payments s
                    where s.pharmacy_id = p_pharmacy_id and s.group_key::text = substr(p.key, 3, 36) limit 1) end,');
  if v_new = v_def then raise exception 'patch 084: party_transactions'; end if;
  execute v_new;

  v_def := pg_get_functiondef('public.get_purchase(uuid,uuid)'::regprocedure);
  v_new := replace(v_def, '''voided'', p.voided_at is not null,',
    '''voided'', p.voided_at is not null, ''settle_reason'', p.settle_reason,');
  if v_new = v_def then raise exception 'patch 084: get_purchase'; end if;
  execute v_new;

  -- two medicines merged: the log follows
  v_def := pg_get_functiondef('private.merge_medicine_core(uuid,uuid)'::regprocedure);
  v_new := replace(v_def, 'update private.supplier_codes set medicine_id',
    'update private.stock_withdrawals set medicine_id = p_into_id where medicine_id = p_medicine_id;
  update private.supplier_codes set medicine_id');
  if v_new = v_def then raise exception 'patch 084: merge_medicine_core'; end if;
  execute v_new;
end;
$patch$;

-- -----------------------------------------------------------------------------
-- 4. Privileges
-- -----------------------------------------------------------------------------
revoke all on function public.settle_supplier(uuid, uuid, uuid, numeric, text, text, uuid, uuid[]),
  public.withdraw_stock(uuid, uuid, uuid, integer, text, text),
  public.list_stock_withdrawals(uuid, integer, integer) from public, anon;
grant execute on function public.settle_supplier(uuid, uuid, uuid, numeric, text, text, uuid, uuid[]),
  public.withdraw_stock(uuid, uuid, uuid, integer, text, text),
  public.list_stock_withdrawals(uuid, integer, integer) to authenticated;

notify pgrst, 'reload schema';
