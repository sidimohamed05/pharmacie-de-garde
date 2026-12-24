-- 047 — pharmacy products are visible at once; « not registered » becomes « excluded »; exclusion per pharmacy.
-- Decisions (2026-12-24):
--   * a pharmacy product (an item of a BGTE file that is not a registry medicine) is shown to citizens like any medicine, with no
--     wait for the supervisor (the pharmacist is trusted); the supervisor's review stays (link / preparation / excluded);
--   * « not registered » is now « excluded » (state 'excluded'): hidden from citizens in EVERY pharmacy, kept at the pharmacy for
--     sales; the supervisor can undo it (decision 'include' -> back to « to review », visible);
--   * the supervisor can also exclude one item in ONE pharmacy only (private.pharmacy_exclusions): its public availability row is
--     removed (so search, pharmacy page and reservations no longer show it there); stock and sales are untouched.
-- Paste after 046. Test: supabase/tests/047_visible_products_exclusions_test.sql.

-- -----------------------------------------------------------------------------
-- 1. State « unregistered » -> « excluded »
-- -----------------------------------------------------------------------------
do $$
declare
  v_name text;
begin
  for v_name in
    select c.conname from pg_constraint c
    where c.conrelid = 'private.private_products'::regclass and c.contype = 'c' and pg_get_constraintdef(c.oid) like '%state%'
  loop
    execute format('alter table private.private_products drop constraint %I', v_name);
  end loop;
end;
$$;
update private.private_products set state = 'excluded' where state = 'unregistered';
alter table private.private_products add constraint private_products_state_check check (state in ('pending', 'preparation', 'excluded'));

-- Pending products (and preparations) become visible now; excluded ones stay hidden.
update public.medicines m set hidden_at = null, hidden_by = null
from private.private_products p
where p.medicine_id = m.id and p.state in ('pending', 'preparation') and m.hidden_at is not null;
update public.medicines m set hidden_at = coalesce(m.hidden_at, now())
from private.private_products p
where p.medicine_id = m.id and p.state = 'excluded';

-- -----------------------------------------------------------------------------
-- 2. A new pharmacy product is visible, unless the supervisor already excluded the same code / name
-- -----------------------------------------------------------------------------
create or replace function private.bgte_private_product(p_pharmacy_id uuid, p_key text, p_name text, p_barcode text, p_distinct boolean default false)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_base text := left(trim(coalesce(p_name, '')), 200);
  v_name text;
  v_code text := private.normalize_barcode(p_barcode);
  v_nkey text;
  v_prev record;
  v_same uuid;
  v_id uuid;
  v_state text := 'pending';
  v_try integer := 0;
begin
  if char_length(v_base) < 2 then
    v_base := left('Produit ' || coalesce(nullif(trim(p_key), ''), '?'), 200);
  end if;
  v_name := v_base;
  v_nkey := coalesce(private.med_key(v_base), lower(regexp_replace(v_base, '\s+', ' ', 'g')));
  if (select count(*) from private.private_products pp where pp.pharmacy_id = p_pharmacy_id) >= 20000 then
    raise exception 'too_many_private_products';
  end if;

  select pp.medicine_id, pp.state into v_prev from private.private_products pp
  where pp.state in ('preparation', 'excluded')
    and ((v_code is not null and pp.code = v_code) or (v_code is null and pp.code is null and pp.name_key = v_nkey))
  order by (pp.state = 'preparation') desc, pp.decided_at desc nulls last, pp.medicine_id limit 1;
  if found then
    if v_prev.state = 'preparation' and not p_distinct then
      return v_prev.medicine_id;
    end if;
    v_state := case when v_prev.state = 'excluded' then 'excluded' else 'pending' end;
  end if;

  loop
    select m.id into v_same from public.medicines m
    where lower(m.name) = lower(v_name) and lower(coalesce(m.form, '')) = '' and m.holder_key = private.holder_key(null);
    exit when not found;
    if not p_distinct and v_try = 0 and exists (select 1 from private.private_products x where x.medicine_id = v_same) then
      return v_same;   -- the same product of another pharmacy: one row (stock is per pharmacy)
    end if;
    v_try := v_try + 1;
    if v_try > 4 then
      raise exception 'private_product_name_clash';
    end if;
    v_name := left(v_base, 180) || ' · ' || case when v_try = 1 then left(coalesce(p_key, ''), 12) else substr(md5(random()::text), 1, 6) end;
  end loop;

  insert into public.medicines (name, verified, proposed_by, hidden_at, hidden_by)
  values (v_name, false, p_pharmacy_id, case when v_state = 'excluded' then now() end, null)
  returning id into v_id;
  insert into private.private_products (medicine_id, pharmacy_id, code, bgte_key, name_key, state, decided_at)
  values (v_id, p_pharmacy_id, v_code, left(p_key, 200), v_nkey, v_state, case when v_state <> 'pending' then now() end);
  return v_id;
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. The supervisor's review: link | preparation | excluded | include
-- -----------------------------------------------------------------------------
create or replace function private.admin_unregistered_groups(p_search text default null, p_state text default 'pending',
                                                  p_limit integer default 30, p_offset integer default 0)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_q text := nullif(lower(trim(coalesce(p_search, ''))), '');
  v_state text := coalesce(p_state, 'pending');
  v_limit integer := least(greatest(coalesce(p_limit, 30), 1), 100);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_total integer;
  v_rows jsonb;
begin
  perform private.assert_admin();
  if v_state not in ('pending', 'preparation', 'excluded', 'all') then
    raise exception 'invalid_state';
  end if;
  with pp as (
    select p.medicine_id, p.code, p.state, m.name, p.created_at, private.private_group_key(p.code, p.name_key) as gkey
    from private.private_products p join public.medicines m on m.id = p.medicine_id
    where v_state = 'all' or p.state = v_state
  ), g as (
    select pp.gkey, min(pp.code) as code, (array_agg(pp.name order by pp.created_at, pp.medicine_id))[1] as label,
           min(pp.state) as state, count(*)::integer as products, array_agg(pp.medicine_id) as ids,
           (array_agg(distinct pp.name))[1:5] as names
    from pp group by pp.gkey
  ), f as (
    select g.gkey, g.code, g.label, g.state, g.products,
           (select count(distinct i.pharmacy_id) from public.inventory i where i.medicine_id = any (g.ids))::integer as pharmacies,
           g.names,
           (select coalesce(array_agg(x.name), '{}') from (
              select distinct ph.name from public.inventory i join public.pharmacies ph on ph.id = i.pharmacy_id
              where i.medicine_id = any (g.ids) order by ph.name limit 5) x) as pharmacy_names
    from g
    where v_q is null or strpos(lower(g.label), v_q) > 0 or strpos(lower(coalesce(g.code, '')), v_q) > 0
          or exists (select 1 from unnest(g.names) n where strpos(lower(n), v_q) > 0)
  )
  select (select count(*) from f),
         coalesce((select jsonb_agg(jsonb_build_object('key', x.gkey, 'code', x.code, 'label', x.label, 'state', x.state,
                     'products', x.products, 'pharmacies', x.pharmacies, 'names', x.names, 'pharmacy_names', x.pharmacy_names)
                   order by x.pharmacies desc, x.products desc, x.label, x.gkey)
                   from (select * from f order by f.pharmacies desc, f.products desc, f.label, f.gkey limit v_limit offset v_offset) x), '[]')
  into v_total, v_rows;
  return jsonb_build_object('total', v_total, 'groups', v_rows);
end;
$$;

create or replace function private.admin_unregistered_counts()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_admin();
  return jsonb_build_object(
    'pending_products', (select count(*) from private.private_products where state = 'pending'),
    'pending_groups', (select count(distinct private.private_group_key(code, name_key)) from private.private_products where state = 'pending'),
    'preparation_products', (select count(*) from private.private_products where state = 'preparation'),
    'excluded_products', (select count(*) from private.private_products where state = 'excluded'));
end;
$$;

-- decision: link (p_target = a registry medicine) | preparation | excluded: apply to the pending products of the group;
-- include: undoes an exclusion (the excluded products of the group go back to « to review » and are visible again).
create or replace function private.admin_review_unregistered(p_group_key text, p_decision text, p_target_id uuid default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_ids uuid[];
  v_id uuid;
  v_canon uuid;
  v_label text;
  v_code text;
  v_target public.medicines;
  v_pharmacies integer;
  v_code_added boolean := false;
  v_n integer;
begin
  perform private.assert_admin();
  if p_decision not in ('link', 'preparation', 'excluded', 'include') then
    raise exception 'invalid_decision';
  end if;
  if p_group_key is null or p_group_key !~ '^[cn]:.+' then
    raise exception 'group_not_found';
  end if;
  select array_agg(p.medicine_id order by p.created_at, p.medicine_id), (array_agg(m.name order by p.created_at, p.medicine_id))[1],
         min(p.code)
  into v_ids, v_label, v_code
  from private.private_products p join public.medicines m on m.id = p.medicine_id
  where p.state = case when p_decision = 'include' then 'excluded' else 'pending' end
    and private.private_group_key(p.code, p.name_key) = p_group_key;
  if v_ids is null then
    raise exception 'group_not_found';
  end if;
  select count(distinct i.pharmacy_id) into v_pharmacies from public.inventory i where i.medicine_id = any (v_ids);
  v_n := cardinality(v_ids);

  if p_decision = 'link' then
    select * into v_target from public.medicines where id = p_target_id;
    if not found or not v_target.verified or v_target.hidden_at is not null then
      raise exception 'not_registry_medicine';
    end if;
    foreach v_id in array v_ids loop
      perform private.merge_medicine_core(v_id, p_target_id);
    end loop;
    if v_code is not null then
      with up as (
        insert into private.barcode_codes as c (code, medicine_id, status, source, decided_by, decided_at, confirmed_at, note)
        values (v_code, p_target_id, 'confirmed', 'admin', (select auth.uid()), now(), now(), 'pharmacy products linked by the supervisor')
        on conflict (code) do update
          set medicine_id = excluded.medicine_id, status = 'confirmed', source = 'admin', decided_by = excluded.decided_by,
              decided_at = excluded.decided_at, confirmed_at = excluded.confirmed_at, updated_at = now()
          where c.status in ('suggested', 'disputed') or c.medicine_id = excluded.medicine_id
        returning 1)
      select exists (select 1 from up) into v_code_added;
      if v_code_added then
        perform private.barcode_log_add(v_code, 'admin_set', null, p_target_id, jsonb_build_object('from', 'pharmacy products'));
      end if;
    end if;
  elsif p_decision = 'preparation' then
    select p.medicine_id into v_canon from private.private_products p
    where p.state = 'preparation' and private.private_group_key(p.code, p.name_key) = p_group_key
    order by p.created_at, p.medicine_id limit 1;
    if v_canon is null then
      v_canon := v_ids[1];
    end if;
    foreach v_id in array v_ids loop
      if v_id <> v_canon then
        perform private.merge_medicine_core(v_id, v_canon);
      end if;
    end loop;
    update private.private_products set state = 'preparation', decided_by = (select auth.uid()), decided_at = now()
    where medicine_id = v_canon;
    update public.medicines set hidden_at = null, hidden_by = null where id = v_canon;
  elsif p_decision = 'excluded' then
    update private.private_products set state = 'excluded', decided_by = (select auth.uid()), decided_at = now()
    where medicine_id = any (v_ids);
    update public.medicines set hidden_at = now(), hidden_by = (select auth.uid()) where id = any (v_ids);
  else
    update private.private_products set state = 'pending', decided_by = (select auth.uid()), decided_at = now()
    where medicine_id = any (v_ids);
    update public.medicines set hidden_at = null, hidden_by = null where id = any (v_ids);
  end if;

  perform private.log_admin('private_product_' || p_decision, null, v_label,
    jsonb_build_object('group', p_group_key, 'products', v_n, 'pharmacies', v_pharmacies, 'target', p_target_id,
                       'code_added', v_code_added));
  return jsonb_build_object('products', v_n, 'pharmacies', v_pharmacies, 'code_added', v_code_added);
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. Exclusion of one item in one pharmacy
-- -----------------------------------------------------------------------------
create table private.pharmacy_exclusions (
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  medicine_id uuid not null references public.medicines (id) on delete cascade,
  excluded_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  primary key (pharmacy_id, medicine_id)
);
alter table private.pharmacy_exclusions enable row level security;
revoke all on private.pharmacy_exclusions from public, anon, authenticated;
create index pharmacy_exclusions_medicine_idx on private.pharmacy_exclusions (medicine_id);
create index pharmacy_exclusions_excluded_by_idx on private.pharmacy_exclusions (excluded_by) where excluded_by is not null;

-- 034's function with one more rule: an item excluded for this pharmacy has no public availability row.
create or replace function private.sync_availability()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_sellable integer;
begin
  if tg_op = 'DELETE' then
    delete from public.availability
    where pharmacy_id = old.pharmacy_id and medicine_id = old.medicine_id;
    return null;
  end if;

  if exists (select 1 from private.pharmacy_exclusions x where x.pharmacy_id = new.pharmacy_id and x.medicine_id = new.medicine_id) then
    delete from public.availability where pharmacy_id = new.pharmacy_id and medicine_id = new.medicine_id;
    return null;
  end if;

  v_sellable := private.sellable_quantity(new.pharmacy_id, new.medicine_id, new.quantity);
  insert into public.availability as a (pharmacy_id, medicine_id, in_stock, level, updated_at)
  values (new.pharmacy_id, new.medicine_id, v_sellable > 0, private.stock_level(v_sellable), now())
  on conflict (pharmacy_id, medicine_id) do update
    set in_stock = excluded.in_stock, level = excluded.level, updated_at = now()
    where a.in_stock is distinct from excluded.in_stock or a.level is distinct from excluded.level;
  return null;
end;
$$;
revoke all on function private.sync_availability() from public, anon, authenticated;

-- Items of a pharmacy for the supervisor: name, form, state of the product (null = registry medicine), excluded for this pharmacy,
-- excluded everywhere. No quantity: only the level a citizen would see.
create function private.admin_pharmacy_items(p_pharmacy_id uuid, p_search text default null, p_only_excluded boolean default false,
                                             p_limit integer default 30, p_offset integer default 0)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_q text := nullif(lower(trim(coalesce(p_search, ''))), '');
  v_limit integer := least(greatest(coalesce(p_limit, 30), 1), 100);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_total integer;
  v_rows jsonb;
begin
  perform private.assert_admin();
  perform private.admin_pharmacy(p_pharmacy_id);
  with f as (
    select m.id, m.name, m.form, m.verified,
           (select pp.state from private.private_products pp where pp.medicine_id = m.id) as product_state,
           (m.hidden_at is not null) as hidden_everywhere,
           exists (select 1 from private.pharmacy_exclusions x where x.pharmacy_id = i.pharmacy_id and x.medicine_id = m.id) as excluded_here,
           private.stock_level(private.sellable_quantity(i.pharmacy_id, i.medicine_id, i.quantity)) as level
    from public.inventory i join public.medicines m on m.id = i.medicine_id
    where i.pharmacy_id = p_pharmacy_id
      and (v_q is null or strpos(lower(m.name), v_q) > 0 or strpos(lower(coalesce(m.dci, '')), v_q) > 0)
  ), g as (
    select * from f where not coalesce(p_only_excluded, false) or f.excluded_here
  )
  select (select count(*) from g),
         coalesce((select jsonb_agg(jsonb_build_object('medicine_id', x.id, 'name', x.name, 'form', x.form, 'registry', x.verified,
                     'product_state', x.product_state, 'hidden_everywhere', x.hidden_everywhere, 'excluded_here', x.excluded_here,
                     'level', x.level) order by x.excluded_here desc, x.name, x.id)
                   from (select * from g order by g.excluded_here desc, g.name, g.id limit v_limit offset v_offset) x), '[]')
  into v_total, v_rows;
  return jsonb_build_object('total', v_total, 'items', v_rows);
end;
$$;

-- Excludes (or brings back) one item for one pharmacy only. The pharmacy keeps its stock and keeps selling it.
create function private.admin_set_pharmacy_exclusion(p_pharmacy_id uuid, p_medicine_id uuid, p_excluded boolean)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_pharmacy public.pharmacies;
  v_inv public.inventory;
  v_name text;
  v_sellable integer;
begin
  perform private.assert_admin();
  v_pharmacy := private.admin_pharmacy(p_pharmacy_id);
  select * into v_inv from public.inventory where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id;
  if not found then
    raise exception 'item_not_found';
  end if;
  select name into v_name from public.medicines where id = p_medicine_id;
  if coalesce(p_excluded, false) then
    insert into private.pharmacy_exclusions (pharmacy_id, medicine_id, excluded_by)
    values (p_pharmacy_id, p_medicine_id, (select auth.uid()))
    on conflict do nothing;
    delete from public.availability where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id;
  else
    delete from private.pharmacy_exclusions where pharmacy_id = p_pharmacy_id and medicine_id = p_medicine_id;
    v_sellable := private.sellable_quantity(p_pharmacy_id, p_medicine_id, v_inv.quantity);
    insert into public.availability as a (pharmacy_id, medicine_id, in_stock, level, updated_at)
    values (p_pharmacy_id, p_medicine_id, v_sellable > 0, private.stock_level(v_sellable), now())
    on conflict (pharmacy_id, medicine_id) do update
      set in_stock = excluded.in_stock, level = excluded.level, updated_at = now();
  end if;
  perform private.log_admin(case when coalesce(p_excluded, false) then 'pharmacy_item_excluded' else 'pharmacy_item_included' end,
    p_pharmacy_id, v_name, jsonb_build_object('medicine_id', p_medicine_id, 'pharmacy', v_pharmacy.name));
  return jsonb_build_object('excluded', coalesce(p_excluded, false));
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. Public wrappers and privileges
-- -----------------------------------------------------------------------------
create function public.admin_pharmacy_items(p_pharmacy_id uuid, p_search text default null, p_only_excluded boolean default false,
                                            p_limit integer default 30, p_offset integer default 0)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.admin_pharmacy_items(p_pharmacy_id, p_search, p_only_excluded, p_limit, p_offset); end; $$;

create function public.admin_set_pharmacy_exclusion(p_pharmacy_id uuid, p_medicine_id uuid, p_excluded boolean)
returns jsonb
language plpgsql security definer set search_path = ''
as $$ begin perform private.assert_not_anonymous(); return private.admin_set_pharmacy_exclusion(p_pharmacy_id, p_medicine_id, p_excluded); end; $$;

revoke all on function private.admin_pharmacy_items(uuid, text, boolean, integer, integer), private.admin_set_pharmacy_exclusion(uuid, uuid, boolean),
  private.bgte_private_product(uuid, text, text, text, boolean), private.admin_unregistered_groups(text, text, integer, integer),
  private.admin_unregistered_counts(), private.admin_review_unregistered(text, text, uuid)
  from public, anon, authenticated;
revoke all on function public.admin_pharmacy_items(uuid, text, boolean, integer, integer), public.admin_set_pharmacy_exclusion(uuid, uuid, boolean)
  from public, anon;
grant execute on function public.admin_pharmacy_items(uuid, text, boolean, integer, integer), public.admin_set_pharmacy_exclusion(uuid, uuid, boolean)
  to authenticated;

notify pgrst, 'reload schema';
