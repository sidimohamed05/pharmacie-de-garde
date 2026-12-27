-- Dawaï — 070: the rows of the « expired / out of stock » Excel file. Read only: no table, no data change.
-- One row per expired or soon-expiring batch, and one per medicine of the stock list with no box left.
-- Supplier: for a batch, the approved purchase invoices that brought this medicine with this date and batch
-- number (none: the boxes were typed by hand); for a medicine that ran out, its latest approved invoice.
create function public.stock_alert_export(p_pharmacy_id uuid, p_months integer default 3)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_today date := private.today_nkc();
  v_until date := private.today_nkc() + make_interval(months => least(greatest(coalesce(p_months, 3), 1), 12));
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_member(p_pharmacy_id);
  return coalesce((
    with alerts as (
      select b.medicine_id, b.quantity as batch_quantity, b.expires_on, b.batch_no,
             case when b.expires_on < v_today then 'expired' else 'soon' end as status
      from private.stock_batches b
      where b.pharmacy_id = p_pharmacy_id and b.expires_on <= v_until
      union all
      select i.medicine_id, null, null, null, 'out'
      from public.inventory i
      where i.pharmacy_id = p_pharmacy_id and i.quantity = 0
    ),
    bought as (
      select l.medicine_id, l.expires_on, coalesce(l.batch_no, '') as batch_no, s.name, v.invoice_date, v.approved_at
      from private.purchase_lines l
      join private.purchase_invoices v on v.id = l.invoice_id
      join private.suppliers s on s.id = v.supplier_id
      where v.pharmacy_id = p_pharmacy_id and v.status = 'approved'
    ),
    codes as (
      select c.id, string_agg(distinct c.code, ' / ' order by c.code) as list from (
        select m.id, private.normalize_barcode(m.barcode) as code from public.medicines m
          where m.id in (select a.medicine_id from alerts a)
        union all
        select b.medicine_id, b.barcode from public.pharmacy_barcodes b where b.pharmacy_id = p_pharmacy_id
        union all
        select d.medicine_id, d.code from private.barcode_codes d where d.status in ('official', 'confirmed')
        union all
        select t.medicine_id, t.code from private.barcode_votes t where t.pharmacy_id = p_pharmacy_id
      ) c
      where c.code is not null and c.id in (select a.medicine_id from alerts a)
      group by c.id
    )
    select jsonb_agg(jsonb_build_object(
             'medicine_id', a.medicine_id, 'name', m.name, 'form', m.form, 'barcode', c.list,
             'quantity', i.quantity, 'batch_quantity', a.batch_quantity,
             'expires_on', a.expires_on, 'batch_no', a.batch_no, 'status', a.status,
             'supplier', case
               when a.status = 'out' then
                 (select p.name from bought p where p.medicine_id = a.medicine_id
                  order by p.invoice_date desc, p.approved_at desc, p.name limit 1)
               else
                 (select string_agg(distinct p.name, ' / ' order by p.name) from bought p
                  where p.medicine_id = a.medicine_id and p.expires_on = a.expires_on
                    and p.batch_no = coalesce(a.batch_no, ''))
             end)
           order by case a.status when 'expired' then 1 when 'soon' then 2 else 3 end,
                    a.expires_on, m.name, a.medicine_id, a.batch_no)
    from alerts a
    join public.medicines m on m.id = a.medicine_id
    join public.inventory i on i.pharmacy_id = p_pharmacy_id and i.medicine_id = a.medicine_id
    left join codes c on c.id = a.medicine_id), '[]'::jsonb);
end;
$$;

revoke all on function public.stock_alert_export(uuid, integer) from public, anon, authenticated;
grant execute on function public.stock_alert_export(uuid, integer) to authenticated;
