-- =============================================================================
-- Dawaï — 073_gti_accounts_import
--   One bulk entry of suppliers and customers with their opening balance, from GTI's « Liste de comptes »
--   (web/scripts/gti-accounts-sql.ts writes the call). SQL Editor only: no client role may run it.
--   A party is found by name_key and never created twice. One that already has an opening balance (typed by the
--   owner, or by a first run) is left as it is; so is an archived one. A phone is only added where there is none.
-- Run once, as a whole, after 072. Then supabase/tests/073_gti_accounts_import_test.sql.
-- =============================================================================

-- p_rows: [{kind: supplier|customer, name, phone, balance > 0}]. p_apply = false: counts only, nothing written.
-- Errors: pharmacy_not_found, invalid_date, invalid_rows, duplicate_party (the same name twice in one kind).
create function private.import_gti_accounts(p_pharmacy_id uuid, p_date date, p_rows jsonb, p_apply boolean default false)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_owner uuid;
  v_row record;
  v_id uuid;
  v_set_at timestamptz;
  v_archived timestamptz;
  v_counts jsonb := jsonb_build_object(
    'supplier', jsonb_build_object('created', 0, 'balance_added', 0, 'kept', 0, 'archived', 0),
    'customer', jsonb_build_object('created', 0, 'balance_added', 0, 'kept', 0, 'archived', 0));
  v_what text;
begin
  select owner_id into v_owner from public.pharmacies where id = p_pharmacy_id;
  if not found then
    raise exception 'pharmacy_not_found';
  end if;
  if p_date is null or p_date > private.today_nkc() or p_date < date '2000-01-01' then
    raise exception 'invalid_date';
  end if;
  if p_apply is null or p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) not between 1 and 5000 then
    raise exception 'invalid_rows';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_rows) e
    where coalesce(e.value ->> 'kind', '') not in ('supplier', 'customer')
       or char_length(btrim(regexp_replace(coalesce(e.value ->> 'name', ''), '\s+', ' ', 'g'))) not between 2 and 120
       or private.supplier_key(e.value ->> 'name') = ''
       or coalesce(e.value ->> 'phone', '') !~ '^(\+222[234][0-9]{7})?$'
       or case when coalesce(e.value ->> 'balance', '') ~ '^[0-9]{1,9}([.][0-9]{1,2})?$'
               then (e.value ->> 'balance')::numeric not between 0.01 and 100000000 else true end
  ) then
    raise exception 'invalid_rows';
  end if;
  if exists (select 1 from jsonb_array_elements(p_rows) e
             group by e.value ->> 'kind', private.supplier_key(e.value ->> 'name') having count(*) > 1) then
    raise exception 'duplicate_party';
  end if;

  perform pg_advisory_xact_lock(hashtext('gti:' || p_pharmacy_id::text));
  for v_row in
    select e.value ->> 'kind' as kind,
           btrim(regexp_replace(e.value ->> 'name', '\s+', ' ', 'g')) as name,
           nullif(e.value ->> 'phone', '') as phone,
           (e.value ->> 'balance')::numeric as balance
    from jsonb_array_elements(p_rows) with ordinality as e(value, n)
    order by e.n
  loop
    v_id := null;
    if v_row.kind = 'supplier' then
      select id, opening_set_at, archived_at into v_id, v_set_at, v_archived
      from private.suppliers where pharmacy_id = p_pharmacy_id and name_key = private.supplier_key(v_row.name);
    else
      select id, opening_set_at, archived_at into v_id, v_set_at, v_archived
      from private.customers where pharmacy_id = p_pharmacy_id and name_key = private.supplier_key(v_row.name);
    end if;
    v_what := case when v_id is null then 'created' when v_archived is not null then 'archived'
                   when v_set_at is not null then 'kept' else 'balance_added' end;
    v_counts := jsonb_set(v_counts, array[v_row.kind, v_what], to_jsonb((v_counts -> v_row.kind ->> v_what)::integer + 1));
    continue when not p_apply or v_what in ('kept', 'archived');

    if v_row.kind = 'supplier' then
      if v_id is null then
        insert into private.suppliers (pharmacy_id, name, name_key, phone, opening_balance, opening_date, opening_set_at, created_by)
        values (p_pharmacy_id, v_row.name, private.supplier_key(v_row.name), v_row.phone, v_row.balance, p_date, clock_timestamp(), v_owner);
      else
        update private.suppliers
        set opening_balance = v_row.balance, opening_date = p_date, opening_set_at = clock_timestamp(),
            phone = coalesce(phone, v_row.phone), updated_at = now()
        where id = v_id;
      end if;
    else
      if v_id is null then
        insert into private.customers (pharmacy_id, name, name_key, phone, opening_balance, opening_date, opening_set_at, created_by)
        values (p_pharmacy_id, v_row.name, private.supplier_key(v_row.name), v_row.phone, v_row.balance, p_date, clock_timestamp(), v_owner);
      else
        update private.customers
        set opening_balance = v_row.balance, opening_date = p_date, opening_set_at = clock_timestamp(),
            phone = coalesce(phone, v_row.phone), updated_at = now()
        where id = v_id;
      end if;
    end if;
  end loop;
  return v_counts || jsonb_build_object('applied', p_apply);
end;
$$;

revoke all on function private.import_gti_accounts(uuid, date, jsonb, boolean) from public, anon, authenticated;
