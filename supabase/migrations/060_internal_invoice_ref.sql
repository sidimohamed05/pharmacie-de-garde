-- =============================================================================
-- Dawaï — 060_internal_invoice_ref
--   A supplier invoice without a number: the « no number » button takes an internal one, INT-<year>-0001, counted per
--   pharmacy and year. It is never given twice, so the duplicate check (same supplier, same number) only ever
--   concerns real numbers. A number taken for a draft that is dropped is not reused.
-- Run once, as a whole, after 059. Then supabase/tests/060_internal_invoice_ref_test.sql.
-- =============================================================================

create table private.invoice_ref_counters (
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  year integer not null,
  last integer not null,
  primary key (pharmacy_id, year)
);
alter table private.invoice_ref_counters enable row level security;
revoke all on private.invoice_ref_counters from public, anon, authenticated;

-- Any member who writes drafts. Errors: not_member, viewer_read_only, subscription_inactive.
create function public.next_invoice_ref(p_pharmacy_id uuid)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_year integer := extract(year from private.today_nkc())::integer;
  v_n integer;
  v_ref text;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  loop
    -- The row is locked until the end: two devices never get the same number.
    insert into private.invoice_ref_counters as c (pharmacy_id, year, last)
    values (p_pharmacy_id, v_year, 1)
    on conflict (pharmacy_id, year) do update set last = c.last + 1
    returning c.last into v_n;
    v_ref := 'INT-' || v_year || '-' || lpad(v_n::text, greatest(4, length(v_n::text)), '0');
    -- Somebody may have typed this very number by hand: skip it.
    exit when not exists (
      select 1 from private.purchase_invoices i
      where i.pharmacy_id = p_pharmacy_id and i.ref_key = private.invoice_ref_key(v_ref));
  end loop;
  return v_ref;
end;
$$;

revoke all on function public.next_invoice_ref(uuid) from public, anon;
grant execute on function public.next_invoice_ref(uuid) to authenticated;

notify pgrst, 'reload schema';
