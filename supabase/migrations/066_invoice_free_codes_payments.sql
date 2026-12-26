-- Dawaï — 066: free boxes, the supplier's code of a medicine, the public price, one payment on several invoices, the
-- receipt photo and the return delay. Paste into the Supabase SQL Editor after 065, then run
-- tests/066_invoice_free_codes_payments_test.sql.

-- -----------------------------------------------------------------------------
-- 1. Invoice lines
-- -----------------------------------------------------------------------------
-- quantity stays « every box of the line » (what enters the stock); free_quantity says how many of them were not paid,
-- so the cost of a box is the amount over all of them.
alter table private.purchase_lines
  add column free_quantity integer not null default 0,
  add column supplier_code text check (supplier_code is null or char_length(supplier_code) <= 40),
  add column public_price numeric(12, 2) check (public_price is null or (public_price > 0 and public_price <= 1000000)),
  add constraint purchase_lines_free check (free_quantity >= 0 and free_quantity <= quantity);

-- -----------------------------------------------------------------------------
-- 2. The supplier's code of a medicine, learnt once, proposed to everyone
-- -----------------------------------------------------------------------------
-- scope: the directory entry (shared), else the pharmacy's own supplier (its own only).
create table private.supplier_codes (
  scope uuid not null,
  code text not null check (char_length(code) between 1 and 40),
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  medicine_id uuid not null references public.medicines (id) on delete cascade,
  at timestamptz not null default clock_timestamp(),
  primary key (scope, code, pharmacy_id)
);
alter table private.supplier_codes enable row level security;
revoke all on private.supplier_codes from public, anon, authenticated;
create index supplier_codes_pharmacy_idx on private.supplier_codes (pharmacy_id);
create index supplier_codes_medicine_idx on private.supplier_codes (medicine_id);

create function private.clean_supplier_code(p_code text)
returns text
language sql immutable set search_path = ''
as $$ select nullif(left(upper(regexp_replace(coalesce(p_code, ''), '\s', '', 'g')), 40), '') $$;

create function private.supplier_scope(p_supplier_id uuid)
returns uuid
language sql stable security definer set search_path = ''
as $$ select coalesce(s.directory_id, s.id) from private.suppliers s where s.id = p_supplier_id $$;

-- The pharmacy's own link first, else what most pharmacies linked (only a medicine this pharmacy may see).
create function private.supplier_code_medicine(p_pharmacy_id uuid, p_supplier_id uuid, p_code text)
returns uuid
language sql stable security definer set search_path = ''
as $$
  select c.medicine_id
  from private.supplier_codes c join public.medicines m on m.id = c.medicine_id
  where c.scope = private.supplier_scope(p_supplier_id) and c.code = private.clean_supplier_code(p_code)
    and private.medicine_visible(m, p_pharmacy_id)
  group by c.medicine_id
  order by bool_or(c.pharmacy_id = p_pharmacy_id) desc, count(*) desc, max(c.at) desc
  limit 1;
$$;

revoke all on function private.clean_supplier_code(text), private.supplier_scope(uuid),
  private.supplier_code_medicine(uuid, uuid, text) from public, anon, authenticated;

do $patch$
declare
  v_def text := pg_get_functiondef('public.save_purchase_draft(uuid,jsonb)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, 'v_gross numeric;', 'v_gross numeric;
  v_free text;
  v_public numeric;');
  v_new := replace(v_new, 'v_batch := nullif(btrim(coalesce(v_line ->> ''batch_no'', '''')), '''');',
    'v_batch := nullif(btrim(coalesce(v_line ->> ''batch_no'', '''')), '''');
    v_free := coalesce(nullif(btrim(coalesce(v_line ->> ''free_quantity'', '''')), ''''), ''0'');
    if v_free !~ ''^[0-9]{1,6}$'' or v_free::integer > v_qty::integer then
      raise exception ''invalid_quantity'' using detail = v_i::text;
    end if;
    begin
      v_public := nullif(private.purchase_amount(v_line ->> ''public_price'', 1000000, ''invalid_price''), 0);
    exception when raise_exception then
      raise exception ''%'', sqlerrm using detail = v_i::text;
    end;');
  v_new := replace(v_new, 'gross_total, discount_kind, discount_value)', 'gross_total, discount_kind, discount_value,
                                          free_quantity, supplier_code, public_price)');
  v_new := replace(v_new, 'v_gross, v_kind, v_value);',
    'v_gross, v_kind, v_value, v_free::integer, private.clean_supplier_code(v_line ->> ''supplier_code''), v_public);');
  if position('v_public numeric' in v_new) = 0 or position('v_free := coalesce' in v_new) = 0
     or position('free_quantity, supplier_code, public_price)' in v_new) = 0 or position('v_free::integer' in v_new) = 0 then
    raise exception 'patch 066: save_purchase_draft';
  end if;
  execute v_new;

  -- Approval teaches the code; a code that is a barcode also teaches the shared dictionary.
  v_def := pg_get_functiondef('public.approve_purchase(uuid,uuid,integer,text)'::regprocedure);
  v_new := replace(v_def, 'update private.purchase_lines set medicine_id = v_medicine, net_total = v_net',
    'if v_line.supplier_code is not null then
      insert into private.supplier_codes (scope, code, pharmacy_id, medicine_id)
      values (private.supplier_scope(v_inv.supplier_id), v_line.supplier_code, p_pharmacy_id, v_medicine)
      on conflict (scope, code, pharmacy_id) do update set medicine_id = excluded.medicine_id, at = clock_timestamp();
      if v_line.barcode is null and v_line.supplier_code ~ ''^([0-9]{8}|[0-9]{12,14})$''
         and not (length(v_line.supplier_code) = 13 and left(v_line.supplier_code, 1) = ''2'') then
        perform private.barcode_cast_vote(p_pharmacy_id, v_line.supplier_code, v_medicine, v_uid, false);
      end if;
    end if;
    update private.purchase_lines set medicine_id = v_medicine, net_total = v_net');
  if v_new = v_def then raise exception 'patch 066: approve_purchase'; end if;
  execute v_new;

  v_def := pg_get_functiondef('private.merge_medicine_core(uuid,uuid)'::regprocedure);
  v_new := replace(v_def, 'update private.purchase_lines set medicine_id = p_into_id where medicine_id = p_medicine_id;',
    'update private.purchase_lines set medicine_id = p_into_id where medicine_id = p_medicine_id;
  update private.supplier_codes set medicine_id = p_into_id where medicine_id = p_medicine_id;');
  if v_new = v_def then raise exception 'patch 066: merge_medicine_core'; end if;
  execute v_new;
end;
$patch$;

-- -----------------------------------------------------------------------------
-- 3. Rows of a supplier's file -> medicines
-- -----------------------------------------------------------------------------
-- p_rows: [{name, codes: [barcodes], supplier_code}], 300 at most. In order: the supplier's code, a barcode, the name of
-- the pharmacy's file import, then exactly the same name — also without what is in brackets, or only what is in them
-- (« BISOCOR 5 MG (Cardensiel) » → « Cardensiel 5 MG »). Never a resemblance.
drop function public.match_purchase_rows(uuid, jsonb);
create function public.match_purchase_rows(p_pharmacy_id uuid, p_rows jsonb, p_supplier_id uuid default null)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) > 300 then
    raise exception 'invalid_input';
  end if;
  if p_supplier_id is not null
     and not exists (select 1 from private.suppliers s where s.id = p_supplier_id and s.pharmacy_id = p_pharmacy_id) then
    raise exception 'supplier_not_found';
  end if;
  return (
    with q as (
      select e.ordinality as i,
             upper(regexp_replace(btrim(coalesce(e.value ->> 'name', '')), '\s+', ' ', 'g')) as upper_name,
             e.value ->> 'supplier_code' as supplier_code,
             case when jsonb_typeof(e.value -> 'codes') = 'array' then e.value -> 'codes' else '[]'::jsonb end as codes,
             private.plain(e.value ->> 'name') as key,
             private.plain(regexp_replace(coalesce(e.value ->> 'name', ''), '\([^)]*\)', ' ', 'g')) as outside,
             private.plain(substring(coalesce(e.value ->> 'name', '') from '\(([^)]*)\)')) as inside
      from jsonb_array_elements(p_rows) with ordinality as e
    ),
    mine as (
      select m.id, private.plain(m.name) as key, private.plain(concat_ws(' ', m.name, m.form)) as long_key
      from public.inventory i join public.medicines m on m.id = i.medicine_id where i.pharmacy_id = p_pharmacy_id
    ),
    catalog as (
      select m.id, private.plain(m.name) as key, private.plain(concat_ws(' ', m.name, m.form)) as long_key
      from public.medicines m where private.medicine_visible(m, p_pharmacy_id)
    ),
    found as (
      select q.i, coalesce(
        case when p_supplier_id is not null then private.supplier_code_medicine(p_pharmacy_id, p_supplier_id, q.supplier_code) end,
        (select x.id from jsonb_array_elements_text(q.codes) with ordinality as c(code, n)
         cross join lateral (
           select coalesce(
             private.barcode_medicine(p_pharmacy_id, c.code),
             (select m.id from public.medicines m where m.barcode = private.normalize_barcode(c.code)),
             (select b.medicine_id from public.pharmacy_barcodes b
              where b.pharmacy_id = p_pharmacy_id and b.barcode = private.normalize_barcode(c.code))) as id) x
         where x.id is not null order by c.n limit 1),
        (select b.medicine_id from private.bgte_links b
         where b.pharmacy_id = p_pharmacy_id and b.bgte_key = left('n:' || q.upper_name, 200) and b.medicine_id is not null limit 1),
        -- the writings of the name, the most complete first
        (select hit.id
         from unnest(array[q.key,
                           case when q.inside <> '' then q.outside end,
                           -- the name in brackets with the strength written outside them
                           case when q.inside <> '' then btrim(q.inside || ' ' || regexp_replace(q.outside, '^\S+\s*', '')) end,
                           nullif(q.inside, '')]) with ordinality as v(key, n)
         cross join lateral (
           select coalesce(
             (select min(m.id::text)::uuid from mine m where m.long_key = v.key or m.key = v.key having count(*) = 1),
             (select min(c.id::text)::uuid from catalog c where c.long_key = v.key having count(*) = 1),
             (select min(c.id::text)::uuid from catalog c where c.key = v.key having count(*) = 1)) as id) hit
         where v.key <> '' and hit.id is not null order by v.n limit 1)
      ) as id
      from q
    )
    select coalesce(jsonb_agg(jsonb_build_object(
             'medicine_id', m.id, 'name', m.name, 'form', m.form,
             'sale_price', (select v.sale_price from public.inventory v where v.pharmacy_id = p_pharmacy_id and v.medicine_id = m.id)
           ) order by f.i), '[]'::jsonb)
    from found f left join public.medicines m on m.id = f.id and private.medicine_visible(m, p_pharmacy_id));
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. One payment over several invoices
-- -----------------------------------------------------------------------------
-- p_invoice_ids: the invoices chosen (the oldest due paid first). Neither: the opening balance, then the oldest.
-- p_invoice_id is kept for an app not yet updated. Errors: as before, and invoice_not_found for a foreign one.
drop function public.pay_supplier(uuid, uuid, uuid, numeric, text, uuid, text);
create function public.pay_supplier(
  p_pharmacy_id uuid, p_key uuid, p_supplier_id uuid, p_amount numeric, p_method text,
  p_invoice_id uuid default null, p_reference text default null, p_invoice_ids uuid[] default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_reference text := nullif(btrim(coalesce(p_reference, '')), '');
  v_ids uuid[] := case when cardinality(p_invoice_ids) > 0 then p_invoice_ids
                       when p_invoice_id is not null then array[p_invoice_id] end;
  v_due numeric;
  v_left numeric;
  v_part numeric;
  v_opening numeric := 0;
  v_inv record;
  v_n integer := 0;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_key is null or p_amount is null or p_amount <= 0 or p_amount > 100000000 or p_amount <> round(p_amount, 2) then
    raise exception 'invalid_amount';
  end if;
  if not exists (select 1 from private.payment_methods m where m.code = p_method and m.active and m.code <> 'credit')
     or char_length(coalesce(v_reference, '')) > 60 then
    raise exception 'invalid_payment';
  end if;
  if not exists (select 1 from private.suppliers s where s.id = p_supplier_id and s.pharmacy_id = p_pharmacy_id) then
    raise exception 'supplier_not_found';
  end if;
  -- One payment (or return) at a time per supplier: two phones cannot pay the same debt twice.
  perform pg_advisory_xact_lock(hashtext('supplier:' || p_supplier_id::text));
  if exists (select 1 from private.supplier_payments p where p.group_key = p_key and p.pharmacy_id = p_pharmacy_id) then
    return jsonb_build_object('replayed', true);
  end if;
  if cardinality(v_ids) > 200 or exists (
       select 1 from unnest(v_ids) x(id) where not exists (
         select 1 from private.purchase_invoices i where i.id = x.id and i.supplier_id = p_supplier_id and i.status = 'approved')) then
    raise exception 'invoice_not_found';
  end if;
  if v_ids is null then
    v_opening := greatest(0, private.opening_outstanding(p_supplier_id));
  end if;
  select v_opening + coalesce(sum(greatest(0, private.invoice_outstanding(i.id))), 0) into v_due
  from private.purchase_invoices i
  where i.supplier_id = p_supplier_id and i.status = 'approved' and (v_ids is null or i.id = any (v_ids));
  if v_due <= 0 then
    raise exception 'nothing_due';
  end if;
  if p_amount > v_due then
    raise exception 'amount_too_high';
  end if;
  v_left := p_amount;
  if v_opening > 0 then
    v_part := least(v_left, v_opening);
    insert into private.supplier_payments (group_key, pharmacy_id, supplier_id, invoice_id, method, amount, day, reference, created_by)
    values (p_key, p_pharmacy_id, p_supplier_id, null, p_method, v_part, private.today_nkc(), v_reference, v_uid);
    v_left := v_left - v_part;
  end if;
  for v_inv in
    select i.id, private.invoice_outstanding(i.id) as due from private.purchase_invoices i
    where i.supplier_id = p_supplier_id and i.status = 'approved' and (v_ids is null or i.id = any (v_ids))
    order by i.due_date nulls last, i.invoice_date, i.created_at, i.id
  loop
    exit when v_left <= 0;
    continue when v_inv.due <= 0;
    v_part := least(v_left, v_inv.due);
    insert into private.supplier_payments (group_key, pharmacy_id, supplier_id, invoice_id, method, amount, day, reference, created_by)
    values (p_key, p_pharmacy_id, p_supplier_id, v_inv.id, p_method, v_part, private.today_nkc(), v_reference, v_uid);
    v_left := v_left - v_part;
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('replayed', false, 'invoices', v_n, 'remaining', v_due - p_amount);
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. The receipt of a payment: photos beside the invoice photos, at <pharmacy>/<payment key>/<photo>.jpg
-- -----------------------------------------------------------------------------
create or replace function private.invoice_file_allowed(p_name text, p_action text)
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_pharmacy uuid;
  v_invoice uuid;
  v_status text;
  v_count integer;
begin
  if coalesce(p_name, '') !~ '^[0-9a-f-]{36}/[0-9a-f-]{36}/[0-9a-f-]{36}\.jpg$' then
    return false;
  end if;
  v_pharmacy := split_part(p_name, '/', 1)::uuid;
  v_invoice := split_part(p_name, '/', 2)::uuid;
  if not private.is_member(v_pharmacy) or not private.pharmacy_has_paid_access(v_pharmacy) then
    return false;
  end if;
  select i.status into v_status from private.purchase_invoices i where i.id = v_invoice and i.pharmacy_id = v_pharmacy;
  if not found then
    if not exists (select 1 from private.supplier_payments p where p.group_key = v_invoice and p.pharmacy_id = v_pharmacy) then
      return false;
    end if;
    v_status := 'payment';
  end if;
  if p_action = 'read' then
    return private.can_see_profit(v_pharmacy) or (v_status <> 'payment' and private.can_approve_purchases(v_pharmacy));
  end if;
  if private.is_viewer(v_pharmacy)
     or not (private.is_owner(v_pharmacy) or (v_status <> 'payment' and private.can_approve_purchases(v_pharmacy))) then
    return false;
  end if;
  if p_action = 'add' then
    select count(*) into v_count from storage.objects o
    where o.bucket_id = 'purchase-invoices' and o.name like v_pharmacy::text || '/' || v_invoice::text || '/%';
    return v_count < 10;
  end if;
  return p_action = 'remove' and (private.is_owner(v_pharmacy) or v_status = 'draft');
end;
$$;

-- -----------------------------------------------------------------------------
-- 6. Return delay, and what the screens read
-- -----------------------------------------------------------------------------
-- The pharmacy's own delay, else the directory's for where the pharmacy is (Nouakchott or inland).
create function private.return_hours(p_supplier_id uuid)
returns integer
language sql stable security definer set search_path = ''
as $$
  select coalesce(s.return_hours,
           case when p.lat is null or (p.lat between 17.85 and 18.30 and p.lng between -16.10 and -15.80)
                then d.return_hours_nktt else d.return_hours_interior end)
  from private.suppliers s
  join public.pharmacies p on p.id = s.pharmacy_id
  left join private.supplier_directory d on d.id = s.directory_id
  where s.id = p_supplier_id;
$$;
revoke all on function private.return_hours(uuid) from public, anon, authenticated;

do $patch$
declare
  v_def text := pg_get_functiondef('public.get_purchase(uuid,uuid)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, '''sees_costs'', v_costs,',
    '''sees_costs'', v_costs, ''return_hours'', private.return_hours(v_inv.supplier_id),
    ''return_until'', v_inv.invoice_date + ceil(private.return_hours(v_inv.supplier_id) / 24.0)::integer,');
  v_new := replace(v_new, '''quantity'', l.quantity,',
    '''quantity'', l.quantity, ''free_quantity'', l.free_quantity, ''supplier_code'', l.supplier_code,
               ''public_price'', l.public_price,');
  if position('return_until' in v_new) = 0 or position('l.free_quantity' in v_new) = 0 then
    raise exception 'patch 066: get_purchase';
  end if;
  execute v_new;

  v_def := pg_get_functiondef('public.supplier_statement(uuid,uuid)'::regprocedure);
  v_new := replace(v_def, '''balance'', r.balance, ''counted'', r.counted',
    '''balance'', r.balance, ''counted'', r.counted,
                 ''payment_key'', case when r.kind = ''payment'' then
                   (select p.group_key from private.supplier_payments p where p.id = r.seq) end');
  if v_new = v_def then raise exception 'patch 066: supplier_statement'; end if;
  execute v_new;
end;
$patch$;

revoke all on function public.match_purchase_rows(uuid, jsonb, uuid),
  public.pay_supplier(uuid, uuid, uuid, numeric, text, uuid, text, uuid[]) from public, anon;
grant execute on function public.match_purchase_rows(uuid, jsonb, uuid),
  public.pay_supplier(uuid, uuid, uuid, numeric, text, uuid, text, uuid[]) to authenticated;

notify pgrst, 'reload schema';
