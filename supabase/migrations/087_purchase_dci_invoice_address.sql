-- =============================================================================
-- Dawaï — 087_purchase_dci_invoice_address
--   * A new product typed on a purchase invoice keeps its DCI (active substance): the draft line stores it, and the
--     medicine created at approval receives it.
--   * The header of a sale invoice also carries the pharmacy's address. Invoices already issued are frozen and
--     stay as they are.
--   Later files (061–084) rewrote the purchase functions in place, so this one patches their live definition the same
--   way, and stops without changing anything if a part it expects is not there.
-- Run once, as a whole, after 086. Then supabase/tests/087_purchase_dci_invoice_address_test.sql.
-- =============================================================================

alter table private.purchase_lines
  add column new_dci text check (new_dci is null or char_length(new_dci) <= 200);

-- -----------------------------------------------------------------------------
-- 1. The product created at approval receives the DCI (an existing medicine is never changed)
-- -----------------------------------------------------------------------------
drop function private.purchase_product(uuid, text, text);
create function private.purchase_product(p_pharmacy_id uuid, p_name text, p_form text, p_dci text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_name text := btrim(p_name);
  v_form text := nullif(btrim(coalesce(p_form, '')), '');
  v_id uuid;
begin
  select m.id into v_id from public.medicines m
  where lower(m.name) = lower(v_name) and lower(coalesce(m.form, '')) = lower(coalesce(v_form, ''))
  order by private.medicine_visible(m, p_pharmacy_id) desc, m.verified desc, m.holder_key, m.id limit 1;
  if v_id is null then
    insert into public.medicines (name, dci, form, verified, proposed_by)
    values (v_name, p_dci, v_form, false, p_pharmacy_id)
    on conflict do nothing
    returning id into v_id;
    if v_id is null then
      raise exception 'medicine_exists';
    end if;
  end if;
  return v_id;
end;
$$;
revoke all on function private.purchase_product(uuid, text, text, text) from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 2. The draft keeps the DCI; approval hands it on
-- -----------------------------------------------------------------------------
do $patch$
declare
  -- function, the part to replace, its replacement
  c_patches constant text[] := array[
    ['public.save_purchase_draft(uuid,jsonb)', $a$  v_form text;$a$, $b$  v_form text;
  v_dci text;$b$],
    ['public.save_purchase_draft(uuid,jsonb)', $a$    v_form := null;$a$, $b$    v_form := null;
    v_dci := null;$b$],
    ['public.save_purchase_draft(uuid,jsonb)', $a$      v_form := private.clean_text(v_line ->> 'new_form');$a$, $b$      v_form := private.clean_text(v_line ->> 'new_form');
      v_dci := private.clean_text(v_line ->> 'new_dci');
      if char_length(v_dci) > 200 then
        raise exception 'invalid_input' using detail = v_i::text;
      end if;$b$],
    ['public.save_purchase_draft(uuid,jsonb)', $a$new_name, new_form, barcode, quantity,$a$, $b$new_name, new_form, new_dci, barcode, quantity,$b$],
    ['public.save_purchase_draft(uuid,jsonb)', $a$v_name, v_form, v_barcode, v_qty::integer$a$, $b$v_name, v_form, v_dci, v_barcode, v_qty::integer$b$],
    ['public.get_purchase(uuid,uuid)', $a$'is_new', l.medicine_id is null, $a$, $b$'is_new', l.medicine_id is null, 'dci', case when l.medicine_id is null then l.new_dci end, $b$],
    ['public.approve_purchase(uuid,uuid,integer,text)', $a$v_line.new_name, v_line.new_form)$a$, $b$v_line.new_name, v_line.new_form, v_line.new_dci)$b$]
  ];
  v_patch text[];
  v_def text;
begin
  foreach v_patch slice 1 in array c_patches loop
    v_def := pg_get_functiondef(v_patch[1]::regprocedure);
    -- Exactly once: the text without that part is shorter by exactly its length.
    if length(v_def) - length(replace(v_def, v_patch[2], '')) <> length(v_patch[2]) then
      raise exception 'patch 087: % — %', v_patch[1], v_patch[2];
    end if;
    execute replace(v_def, v_patch[2], v_patch[3]);
  end loop;
end;
$patch$;

-- -----------------------------------------------------------------------------
-- 3. The invoice header
-- -----------------------------------------------------------------------------
create or replace function private.invoice_header(p_pharmacy_id uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'saved', s.pharmacy_id is not null,
    'name', coalesce(s.name, p.name),
    'address', nullif(btrim(p.address), ''),
    'nif', s.nif,
    'phones', to_jsonb(coalesce(s.phones, case when p.phone is null then '{}'::text[] else array[p.phone] end)),
    'bank_name', s.bank_name,
    'bank_account', s.bank_account)
  from public.pharmacies p
  left join private.invoice_settings s on s.pharmacy_id = p.id
  where p.id = p_pharmacy_id;
$$;

revoke all on function private.invoice_header(uuid) from public, anon, authenticated;

notify pgrst, 'reload schema';
