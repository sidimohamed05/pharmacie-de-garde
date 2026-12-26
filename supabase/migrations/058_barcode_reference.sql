-- =============================================================================
-- Dawaï — 058_barcode_reference
--   Recognising a barcode, exact number only (never a guess, never a search by name):
--     1. the shared dictionary (045: supervisor decisions and confirmed codes first), 2. the pharmacy's own stock,
--     3. the French public database BDPM (private.reference_codes, filled by supabase/manual/bdpm_reference_part*.sql),
--     4. Open Beauty Facts (answers kept by the Edge Function lookup-product in private.external_products).
--   An outside source never writes by itself and never changes a confirmed code: the pharmacist confirms once, the
--   product is added to his pharmacy and the code enters the dictionary as his vote (045).
--   BDPM rows are NOT medicines of the catalog: they are only read to recognise a code.
-- Run once, as a whole, after 057. Then supabase/tests/058_barcode_reference_test.sql, then the BDPM parts.
-- =============================================================================

create table private.reference_codes (
  cip13 text primary key check (cip13 ~ '^[0-9]{13}$'),
  name text not null check (char_length(name) between 2 and 200),
  dci text check (dci is null or char_length(dci) <= 200),
  form text check (form is null or char_length(form) <= 200),
  source text not null default 'BDPM'
);
alter table private.reference_codes enable row level security;
revoke all on private.reference_codes from public, anon, authenticated;

create table private.external_products (
  code text primary key check (code ~ '^[0-9]{8,14}$'),
  found boolean not null,
  name text check (name is null or char_length(name) <= 200),
  brand text check (brand is null or char_length(brand) <= 100),
  source text not null default 'openbeautyfacts',
  fetched_at timestamptz not null default now()
);
alter table private.external_products enable row level security;
revoke all on private.external_products from public, anon, authenticated;

-- What an outside source says about a code, or null. A « not found » answer is trusted for 30 days.
create function private.reference_of(p_code text)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    (select jsonb_build_object('source', 'bdpm', 'name', r.name, 'dci', r.dci, 'form', r.form, 'brand', null)
     from private.reference_codes r where r.cip13 = p_code),
    (select jsonb_build_object('source', x.source, 'name', x.name, 'dci', null, 'form', null, 'brand', x.brand)
     from private.external_products x where x.code = p_code and x.found and x.name is not null));
$$;
revoke all on function private.reference_of(text) from public, anon, authenticated;

-- What a scan of an unknown code shows. Same states as resolve_barcode (045), plus:
--   'reference' (an outside source knows it: ask to confirm), and ask_external on 'unknown'
--   (Open Beauty Facts has not been asked yet for this code).
create function public.identify_barcode(p_pharmacy_id uuid, p_code text)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_result jsonb;
  v_code text;
  v_mine uuid;
  v_reference jsonb;
begin
  perform private.assert_not_anonymous();
  v_result := private.resolve_barcode(p_pharmacy_id, p_code);   -- checks the right to write
  if v_result ->> 'state' <> 'unknown' then
    return v_result;
  end if;
  v_code := v_result ->> 'code';

  -- The pharmacy's own stock (a code of the catalog or of the pharmacy).
  select m.id into v_mine
  from public.inventory i
  join public.medicines m on m.id = i.medicine_id
  where i.pharmacy_id = p_pharmacy_id and private.medicine_visible(m, p_pharmacy_id)
    and (m.barcode = v_code or exists (select 1 from public.pharmacy_barcodes b
                                       where b.pharmacy_id = p_pharmacy_id and b.barcode = v_code and b.medicine_id = m.id))
  order by m.id limit 1;
  if v_mine is not null then
    return jsonb_build_object('code', v_code, 'state', 'mine', 'status', 'suggested', 'medicine', private.medicine_card(v_mine),
                              'pharmacies', 1, 'linked_at', now());
  end if;

  v_reference := private.reference_of(v_code);
  if v_reference is not null then
    return jsonb_build_object('code', v_code, 'state', 'reference') || v_reference;
  end if;
  return v_result || jsonb_build_object('ask_external',
    v_code ~ '^([0-9]{8}|[0-9]{12,14})$' and not (length(v_code) = 13 and left(v_code, 1) = '2')
    and not exists (select 1 from private.external_products x
                    where x.code = v_code and x.fetched_at > now() - interval '30 days'));
end;
$$;

-- One confirmation: the product is added to the pharmacy and the code enters the dictionary.
-- p_name null: the name of the outside source (read here, never taken from the client). p_name given: typed by the
-- pharmacist for a code nobody knows. Errors: invalid_barcode, barcode_unknown, invalid_medicine_name,
-- barcode_official, daily_limit_reached, viewer_read_only, subscription_inactive, not_member.
create function public.add_barcode_product(p_pharmacy_id uuid, p_code text, p_name text default null, p_form text default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_code text := private.normalize_barcode(p_code);
  v_name text := private.clean_text(p_name);
  v_form text := private.clean_text(p_form);
  v_dci text;
  v_reference jsonb;
  v_med public.medicines;
  v_id uuid;
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if v_code is null then
    raise exception 'invalid_barcode';
  end if;
  if v_name is null then
    v_reference := private.reference_of(v_code);
    if v_reference is null then
      raise exception 'barcode_unknown';
    end if;
    v_name := btrim(concat_ws(' — ', v_reference ->> 'name', v_reference ->> 'brand'));
    v_name := left(v_name, 200);
    v_form := v_reference ->> 'form';
    v_dci := v_reference ->> 'dci';
  end if;
  if char_length(v_name) not between 2 and 200 or char_length(coalesce(v_form, '')) > 200 then
    raise exception 'invalid_medicine_name';
  end if;

  -- Exactly the same name and form already in the catalog: that medicine; else a new product of the pharmacy.
  perform pg_advisory_xact_lock(hashtext('add_medicine:' || p_pharmacy_id::text));
  select * into v_med from public.medicines m
  where lower(m.name) = lower(v_name) and lower(coalesce(m.form, '')) = lower(coalesce(v_form, ''))
  order by private.medicine_visible(m, p_pharmacy_id) desc, m.verified desc, m.holder_key, m.id limit 1;
  if found then
    v_id := v_med.id;
  else
    if (select count(*) from public.medicines m
        where m.proposed_by = p_pharmacy_id and m.created_at > now() - interval '24 hours'
          and not exists (select 1 from public.stock_import_items s where s.medicine_id = m.id and s.created_medicine))
       >= private.manual_medicines_per_day() then
      raise exception 'daily_limit_reached';
    end if;
    insert into public.medicines (name, dci, form, verified, proposed_by)
    values (v_name, v_dci, v_form, false, p_pharmacy_id)
    returning id into v_id;
  end if;

  perform private.set_barcode_link(p_pharmacy_id, v_code, v_id);
  insert into public.inventory (pharmacy_id, medicine_id, quantity) values (p_pharmacy_id, v_id, 0)
  on conflict (pharmacy_id, medicine_id) do nothing;
  return private.medicine_card(v_id);
end;
$$;

-- Written by the Edge Function only (server key), never by a client.
create function public.store_external_product(p_code text, p_found boolean, p_name text default null, p_brand text default null)
returns void
language sql security definer set search_path = ''
as $$
  insert into private.external_products (code, found, name, brand, fetched_at)
  values (p_code, p_found, left(nullif(btrim(coalesce(p_name, '')), ''), 200), left(nullif(btrim(coalesce(p_brand, '')), ''), 100), now())
  on conflict (code) do update
    set found = excluded.found, name = excluded.name, brand = excluded.brand, fetched_at = excluded.fetched_at;
$$;

revoke all on function public.identify_barcode(uuid, text), public.add_barcode_product(uuid, text, text, text),
  public.store_external_product(text, boolean, text, text) from public, anon, authenticated;
grant execute on function public.identify_barcode(uuid, text), public.add_barcode_product(uuid, text, text, text) to authenticated;
grant execute on function public.store_external_product(text, boolean, text, text) to service_role;

notify pgrst, 'reload schema';
