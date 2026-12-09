-- =============================================================================
-- Dawaï — 003_inventory
-- Initial medicine catalog + stock management RPCs for the pharmacy owner.
-- Public availability is kept in sync by the inventory trigger from 001.
-- Errors are stable keys translated by the front-end.
-- =============================================================================

-- One catalog entry per (name, form): avoids duplicates when owners add medicines.
create unique index medicines_name_form_idx on public.medicines (lower(name), lower(coalesce(form, '')));

-- Members see stock changes live (Realtime applies the "inventory: members read" policy).
alter publication supabase_realtime add table public.inventory;

-- -----------------------------------------------------------------------------
-- Initial catalog: common medicines in Nouakchott pharmacies.
-- Barcodes are left empty: they are filled in later by scanning the box.
-- -----------------------------------------------------------------------------
insert into public.medicines (name, dci, form) values
  ('Doliprane',            'Paracétamol',                              'Comprimé 500 mg'),
  ('Doliprane',            'Paracétamol',                              'Comprimé 1000 mg'),
  ('Doliprane',            'Paracétamol',                              'Suspension buvable enfant 2,4 %'),
  ('Efferalgan',           'Paracétamol',                              'Comprimé effervescent 500 mg'),
  ('Advil',                'Ibuprofène',                               'Comprimé 400 mg'),
  ('Nurofen',              'Ibuprofène',                               'Suspension buvable enfant 100 mg/5 ml'),
  ('Aspégic',              'Acétylsalicylate de lysine',               'Poudre 1000 mg'),
  ('Kardégic',             'Acétylsalicylate de lysine',               'Poudre 75 mg'),
  ('Spasfon',              'Phloroglucinol',                           'Comprimé 80 mg'),
  ('Augmentin',            'Amoxicilline + acide clavulanique',        'Comprimé 1 g/125 mg'),
  ('Augmentin',            'Amoxicilline + acide clavulanique',        'Suspension buvable enfant 100 mg/12,5 mg/ml'),
  ('Clamoxyl',             'Amoxicilline',                             'Gélule 500 mg'),
  ('Flagyl',               'Métronidazole',                            'Comprimé 500 mg'),
  ('Bactrim Forte',        'Sulfaméthoxazole + triméthoprime',         'Comprimé 800 mg/160 mg'),
  ('Ciflox',               'Ciprofloxacine',                           'Comprimé 500 mg'),
  ('Coartem',              'Artéméther + luméfantrine',                'Comprimé 20 mg/120 mg'),
  ('Amlor',                'Amlodipine',                               'Gélule 5 mg'),
  ('Glucophage',           'Metformine',                               'Comprimé 850 mg'),
  ('Diamicron',            'Gliclazide',                               'Comprimé LM 60 mg'),
  ('Lasilix',              'Furosémide',                               'Comprimé 40 mg'),
  ('Mopral',               'Oméprazole',                               'Gélule 20 mg'),
  ('Maalox',               'Hydroxyde d''aluminium + hydroxyde de magnésium', 'Suspension buvable'),
  ('Smecta',               'Diosmectite',                              'Poudre 3 g'),
  ('Imodium',              'Lopéramide',                               'Gélule 2 mg'),
  ('Primpéran',            'Métoclopramide',                           'Comprimé 10 mg'),
  ('Ventoline',            'Salbutamol',                               'Aérosol 100 µg/dose'),
  ('Clarityne',            'Loratadine',                               'Comprimé 10 mg'),
  ('Célestène',            'Bétaméthasone',                            'Solution buvable 0,05 %'),
  ('Tardyferon',           'Sulfate ferreux',                          'Comprimé 80 mg'),
  ('SRO',                  'Sels de réhydratation orale',              'Poudre sachet'),
  ('Toplexil',             'Oxomémazine',                              'Sirop 0,33 mg/ml'),
  ('Vitamine C UPSA',      'Acide ascorbique',                         'Comprimé effervescent 1000 mg')
on conflict do nothing;

-- -----------------------------------------------------------------------------
-- Helpers
-- -----------------------------------------------------------------------------
create function private.clean_barcode(p_barcode text)
returns text
language sql immutable set search_path = ''
as $$
  select nullif(regexp_replace(coalesce(p_barcode, ''), '\s', '', 'g'), '');
$$;
revoke all on function private.clean_barcode(text) from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- set_stock: owner sets the quantity of a medicine (adds it to the stock if needed).
-- -----------------------------------------------------------------------------
create function public.set_stock(p_pharmacy_id uuid, p_medicine_id uuid, p_quantity integer)
returns integer
language plpgsql security definer set search_path = ''
as $$
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_quantity is null or p_quantity < 0 or p_quantity > 100000 then
    raise exception 'invalid_quantity';
  end if;
  if not exists (select 1 from public.medicines where id = p_medicine_id) then
    raise exception 'medicine_not_found';
  end if;

  insert into public.inventory (pharmacy_id, medicine_id, quantity)
  values (p_pharmacy_id, p_medicine_id, p_quantity)
  on conflict (pharmacy_id, medicine_id) do update set quantity = excluded.quantity;
  return p_quantity;
end;
$$;

-- -----------------------------------------------------------------------------
-- adjust_stock: owner adds or removes units atomically (+/- buttons); never below 0.
-- -----------------------------------------------------------------------------
create function public.adjust_stock(p_pharmacy_id uuid, p_medicine_id uuid, p_delta integer)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_quantity integer;
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_delta is null or p_delta = 0 or abs(p_delta) > 100000 then
    raise exception 'invalid_quantity';
  end if;

  update public.inventory
  set quantity = quantity + p_delta
  where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id and quantity + p_delta between 0 and 100000
  returning quantity into v_quantity;

  if not found then
    if exists (select 1 from public.inventory where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id) then
      raise exception 'invalid_quantity';
    end if;
    raise exception 'not_in_stock_list';
  end if;
  return v_quantity;
end;
$$;

-- -----------------------------------------------------------------------------
-- remove_from_stock: owner removes a medicine from the stock list (and from public availability).
-- -----------------------------------------------------------------------------
create function public.remove_from_stock(p_pharmacy_id uuid, p_medicine_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  delete from public.inventory where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id;
  if not found then
    raise exception 'not_in_stock_list';
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- add_medicine: owner adds a medicine missing from the shared catalog, and stocks it.
-- -----------------------------------------------------------------------------
create function public.add_medicine(
  p_pharmacy_id uuid,
  p_name text,
  p_dci text,
  p_form text,
  p_barcode text,
  p_quantity integer
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_name text := trim(coalesce(p_name, ''));
  v_form text := nullif(trim(coalesce(p_form, '')), '');
  v_barcode text := private.clean_barcode(p_barcode);
  v_id uuid;
  v_constraint text;
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if length(v_name) < 2 or length(v_name) > 200 then
    raise exception 'invalid_medicine_name';
  end if;
  if v_barcode is not null and v_barcode !~ '^[0-9A-Za-z-]{4,64}$' then
    raise exception 'invalid_barcode';
  end if;
  if p_quantity is null or p_quantity < 0 or p_quantity > 100000 then
    raise exception 'invalid_quantity';
  end if;
  if exists (select 1 from public.medicines
             where lower(name) = lower(v_name) and lower(coalesce(form, '')) = lower(coalesce(v_form, ''))) then
    raise exception 'medicine_exists';
  end if;

  insert into public.medicines (name, dci, form, barcode)
  values (v_name, nullif(trim(coalesce(p_dci, '')), ''), v_form, v_barcode)
  returning id into v_id;

  insert into public.inventory (pharmacy_id, medicine_id, quantity)
  values (p_pharmacy_id, v_id, p_quantity);

  return jsonb_build_object('id', v_id, 'name', v_name);
exception
  when unique_violation then
    get stacked diagnostics v_constraint = constraint_name;
    raise exception '%', case v_constraint
      when 'medicines_barcode_key' then 'barcode_taken'
      else 'medicine_exists'
    end;
end;
$$;

-- -----------------------------------------------------------------------------
-- Privileges: signed-in users only (each function checks ownership itself).
-- Stock writes now go through these RPCs only.
-- -----------------------------------------------------------------------------
revoke insert, update, delete on public.inventory from authenticated;
revoke insert on public.medicines from authenticated;

revoke all on function
  public.set_stock(uuid, uuid, integer),
  public.adjust_stock(uuid, uuid, integer),
  public.remove_from_stock(uuid, uuid),
  public.add_medicine(uuid, text, text, text, text, integer)
from public, anon;

grant execute on function
  public.set_stock(uuid, uuid, integer),
  public.adjust_stock(uuid, uuid, integer),
  public.remove_from_stock(uuid, uuid),
  public.add_medicine(uuid, text, text, text, text, integer)
to authenticated;
