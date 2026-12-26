-- Dawaï — 065: one directory of the distributors, shared by every pharmacy.
-- Paste into the Supabase SQL Editor after 064, then run tests/065_supplier_directory_test.sql.
-- Then paste manual/fournisseurs_seed.sql (the first entries).
--
-- The directory holds public facts (names, phones, address, payment accounts, return delay) and is kept by the
-- supervisor. What a pharmacy has with a distributor (its number there, terms, rep, balance, invoices) stays in its
-- own private.suppliers row, which only points to the entry. Customers on credit are never shared.

-- -----------------------------------------------------------------------------
-- 1. Tables
-- -----------------------------------------------------------------------------
create table private.supplier_directory (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 2 and 120),
  name_key text not null unique,
  aliases text[] not null default '{}' check (cardinality(aliases) <= 20),
  keys text[] not null default '{}',                     -- name and aliases, compared without spaces or accents
  kind text not null default 'medicines' check (kind in ('medicines', 'care', 'baby')),
  activity text check (activity is null or char_length(activity) <= 200),
  address text check (address is null or char_length(address) <= 200),
  phones text[] not null default '{}' check (cardinality(phones) <= 12),
  whatsapp text check (whatsapp is null or char_length(whatsapp) <= 40),
  email text check (email is null or char_length(email) <= 120),
  website text check (website is null or char_length(website) <= 200),
  nif text check (nif is null or char_length(nif) <= 40),
  rc text check (rc is null or char_length(rc) <= 40),
  payment_accounts text[] not null default '{}' check (cardinality(payment_accounts) <= 12),
  return_hours_nktt integer check (return_hours_nktt is null or return_hours_nktt between 1 and 2160),
  return_hours_interior integer check (return_hours_interior is null or return_hours_interior between 1 and 2160),
  check_note text check (check_note is null or char_length(check_note) <= 300),   -- for the supervisor only
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table private.supplier_directory enable row level security;
revoke all on private.supplier_directory from public, anon, authenticated;
create index supplier_directory_keys_idx on private.supplier_directory using gin (keys);

-- Names of pharmacies' own suppliers the supervisor chose not to add.
create table private.supplier_directory_dismissed (
  key text primary key,
  at timestamptz not null default now()
);
alter table private.supplier_directory_dismissed enable row level security;
revoke all on private.supplier_directory_dismissed from public, anon, authenticated;

alter table private.suppliers
  add column directory_id uuid references private.supplier_directory (id) on delete set null,
  add column return_hours integer check (return_hours is null or return_hours between 1 and 2160);
create index suppliers_directory_idx on private.suppliers (directory_id) where directory_id is not null;

-- -----------------------------------------------------------------------------
-- 2. Names
-- -----------------------------------------------------------------------------
-- « GKDIS PHARMA S.A » = « GKDISPHARMA »: no accents, no company suffix, no spaces or punctuation.
create function private.directory_key(p_name text)
returns text
language sql immutable set search_path = ''
as $$
  select regexp_replace(
    regexp_replace(private.plain(p_name), '\s+s\.?\s?a\.?(\s?r\.?\s?l\.?)?\s*$', ''),
    '[^a-z0-9\u0621-\u064a]', '', 'g');
$$;

create function private.directory_of(p_name text)
returns uuid
language sql stable security definer set search_path = ''
as $$
  select d.id from private.supplier_directory d
  where d.archived_at is null and private.directory_key(p_name) <> '' and d.keys @> array[private.directory_key(p_name)]
  order by d.name_key limit 1;
$$;

create function private.directory_before_write()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  new.name_key := private.directory_key(new.name);
  new.keys := coalesce((select array_agg(distinct private.directory_key(x.n))
                        from unnest(array[new.name] || new.aliases) as x(n) where private.directory_key(x.n) <> ''), '{}');
  new.updated_at := now();
  return new;
end;
$$;
create trigger supplier_directory_keys before insert or update on private.supplier_directory
  for each row execute function private.directory_before_write();

-- A new or renamed entry takes the pharmacies' suppliers that carry one of its names.
create function private.directory_after_write()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.archived_at is null then
    update private.suppliers set directory_id = new.id
    where directory_id is null and new.keys @> array[private.directory_key(name)];
  end if;
  return null;
end;
$$;
create trigger supplier_directory_link after insert or update on private.supplier_directory
  for each row execute function private.directory_after_write();

create function private.supplier_find_directory()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.directory_id is null then
    new.directory_id := private.directory_of(new.name);
  end if;
  return new;
end;
$$;
create trigger suppliers_directory before insert or update of name on private.suppliers
  for each row execute function private.supplier_find_directory();

-- What any pharmacy may read of an entry.
create function private.directory_public(d private.supplier_directory)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'id', d.id, 'name', d.name, 'aliases', to_jsonb(d.aliases), 'kind', d.kind, 'activity', d.activity, 'address', d.address,
    'phones', to_jsonb(d.phones), 'whatsapp', d.whatsapp, 'email', d.email, 'website', d.website, 'nif', d.nif, 'rc', d.rc,
    'payment_accounts', to_jsonb(d.payment_accounts), 'return_hours_nktt', d.return_hours_nktt,
    'return_hours_interior', d.return_hours_interior);
$$;

revoke all on function private.directory_key(text), private.directory_of(text), private.directory_before_write(),
  private.directory_after_write(), private.supplier_find_directory(), private.directory_public(private.supplier_directory)
  from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 3. The pharmacy
-- -----------------------------------------------------------------------------
-- The directory as a pharmacy sees it; « supplier_id » when it already has that one.
create function public.list_supplier_directory(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_paid_member(p_pharmacy_id);
  return coalesce((
    select jsonb_agg(private.directory_public(d) || jsonb_build_object('supplier_id',
             (select s.id from private.suppliers s where s.pharmacy_id = p_pharmacy_id and s.directory_id = d.id
              order by s.archived_at nulls first, s.created_at limit 1)) order by d.name_key)
    from private.supplier_directory d where d.archived_at is null), '[]'::jsonb);
end;
$$;

-- The pharmacy's own return delay for a supplier (null = the directory's). Errors: not_owner, supplier_not_found,
-- invalid_input.
create function public.set_supplier_return_hours(p_pharmacy_id uuid, p_supplier_id uuid, p_hours integer)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_hours is not null and p_hours not between 1 and 2160 then
    raise exception 'invalid_input';
  end if;
  update private.suppliers set return_hours = p_hours, updated_at = now()
  where id = p_supplier_id and pharmacy_id = p_pharmacy_id;
  if not found then
    raise exception 'supplier_not_found';
  end if;
end;
$$;

-- « My numbers at the suppliers », read from a CSV in the browser. p_rows: [{name, customer_no, terms, credit_days}].
-- Nothing is written when p_apply is false. A name is matched with the pharmacy's suppliers, then the directory; else it
-- becomes a supplier of the pharmacy. Empty values change nothing. Errors: not_owner, invalid_input.
create function public.import_supplier_accounts(p_pharmacy_id uuid, p_rows jsonb, p_apply boolean default false)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_row record;
  v_name text;
  v_key text;
  v_entry private.supplier_directory;
  v_id uuid;
  v_match text;
  v_shown text;
  v_no text;
  v_days integer;
  v_out jsonb := '[]';
begin
  perform private.assert_not_anonymous();
  perform private.assert_can_write(p_pharmacy_id);
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) not between 1 and 500 then
    raise exception 'invalid_input';
  end if;
  for v_row in select e.value as v from jsonb_array_elements(p_rows) with ordinality as e(value, n) order by e.n loop
    v_name := btrim(regexp_replace(coalesce(v_row.v ->> 'name', ''), '\s+', ' ', 'g'));
    v_key := private.directory_key(v_name);
    v_no := nullif(left(btrim(coalesce(v_row.v ->> 'customer_no', '')), 40), '');
    v_days := case when coalesce(v_row.v ->> 'credit_days', '') ~ '^[0-9]{1,3}$' then (v_row.v ->> 'credit_days')::integer end;
    if char_length(v_name) not between 2 and 120 or v_key = '' then
      v_out := v_out || jsonb_build_object('name', v_name, 'match', 'invalid', 'supplier', null);
      continue;
    end if;
    select * into v_entry from private.supplier_directory d where d.id = private.directory_of(v_name);
    select s.id, s.name into v_id, v_shown from private.suppliers s
    where s.pharmacy_id = p_pharmacy_id
      and (private.directory_key(s.name) = v_key or (v_entry.id is not null and s.directory_id = v_entry.id))
    order by (private.directory_key(s.name) = v_key) desc, s.archived_at nulls first, s.created_at limit 1;
    v_match := case when v_id is not null then 'mine' when v_entry.id is not null then 'directory' else 'new' end;
    v_shown := coalesce(v_shown, v_entry.name, v_name);
    if p_apply then
      if v_id is null then
        insert into private.suppliers (pharmacy_id, name, name_key, directory_id, created_by)
        values (p_pharmacy_id, v_shown, private.supplier_key(v_shown), v_entry.id, (select auth.uid()))
        returning id into v_id;
      end if;
      update private.suppliers s
      set customer_no = coalesce(v_no, s.customer_no),
          terms = case when v_row.v ->> 'terms' = 'cash' then 'cash'
                       when v_row.v ->> 'terms' = 'credit' and coalesce(v_days, s.credit_days) between 1 and 365 then 'credit'
                       else s.terms end,
          credit_days = case when v_row.v ->> 'terms' = 'cash' then null
                             when v_row.v ->> 'terms' = 'credit' and v_days between 1 and 365 then v_days
                             else s.credit_days end,
          updated_at = now()
      where s.id = v_id;
    end if;
    v_out := v_out || jsonb_build_object('name', v_name, 'match', v_match, 'supplier', v_shown);
  end loop;
  return v_out;
end;
$$;

-- list_suppliers says which entry each supplier is, and the delays.
do $patch$
declare
  v_def text := pg_get_functiondef('public.list_suppliers(uuid)'::regprocedure);
  v_new text;
begin
  v_new := replace(v_def, '''archived''', '''return_hours'', s.return_hours,
           ''directory'', (select private.directory_public(d) from private.supplier_directory d where d.id = s.directory_id),
           ''archived''');
  if v_new = v_def then raise exception 'patch 065: list_suppliers'; end if;
  execute v_new;

  -- GTI: a name of the file that is a distributor of the directory is proposed as a supplier; a supplier the pharmacy
  -- already has under another of its names is the same one.
  v_def := pg_get_functiondef('public.gti_preview(uuid,jsonb)'::regprocedure);
  v_new := replace(v_def, '''unchanged'', d.unchanged, ''kind'', k.kind,',
    '''unchanged'', d.unchanged, ''kind'', k.kind,
                 ''directory'', (select x.name from private.supplier_directory x where x.id = private.directory_of(d.name)),');
  v_new := replace(v_new, 'case
                   when exists', 'case
                   when private.directory_of(d.name) is not null then ''supplier''
                   when exists');
  if v_new = v_def or position('''directory''' in v_new) = 0 or position('then ''supplier''
                   when exists' in v_new) = 0 then
    raise exception 'patch 065: gti_preview';
  end if;
  execute v_new;

  v_def := pg_get_functiondef('public.gti_apply(uuid,uuid,text,jsonb,jsonb)'::regprocedure);
  v_new := replace(v_def, 's.name_key = v_party.name_key)) into v_id;',
    's.name_key = v_party.name_key),
        (select s.id from private.suppliers s where s.pharmacy_id = p_pharmacy_id and v_party.kind = ''supplier''
           and s.directory_id = private.directory_of(v_party.name) order by s.archived_at nulls first, s.created_at limit 1)) into v_id;');
  if v_new = v_def then raise exception 'patch 065: gti_apply'; end if;
  execute v_new;
end;
$patch$;

-- -----------------------------------------------------------------------------
-- 4. The supervisor
-- -----------------------------------------------------------------------------
-- Entries, the pharmacies' own suppliers that are in none, and how many customers on credit there are (a count only).
create function public.admin_supplier_directory()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  return jsonb_build_object(
    'customers', (select count(*) from private.customers),
    'entries', coalesce((
      select jsonb_agg(private.directory_public(d) || jsonb_build_object(
               'check_note', d.check_note, 'archived', d.archived_at is not null,
               'pharmacies', (select count(distinct s.pharmacy_id) from private.suppliers s where s.directory_id = d.id))
             order by d.archived_at is not null, d.name_key)
      from private.supplier_directory d), '[]'::jsonb),
    'unlinked', coalesce((
      select jsonb_agg(x.item order by x.pharmacies desc, x.key)
      from (
        select private.directory_key(s.name) as key, count(distinct s.pharmacy_id) as pharmacies,
               jsonb_build_object('name', min(s.name), 'pharmacies', count(distinct s.pharmacy_id),
                                  'phone', min(s.phone), 'address', min(s.address)) as item
        from private.suppliers s
        where s.directory_id is null and private.directory_key(s.name) <> ''
          and not exists (select 1 from private.supplier_directory_dismissed x where x.key = private.directory_key(s.name))
        group by 1 order by 2 desc, 1 limit 200
      ) x), '[]'::jsonb));
end;
$$;

-- p_id null = a new entry. p_data: name, aliases[], kind, activity, address, phones[], whatsapp, email, website, nif,
-- rc, payment_accounts[], return_hours_nktt, return_hours_interior, check_note.
-- Errors: not_admin, invalid_supplier_name, invalid_input, directory_exists, supplier_not_found.
create function public.admin_save_supplier_directory(p_id uuid, p_data jsonb)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_new private.supplier_directory;
  v_keys text[];
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  if p_data is null or jsonb_typeof(p_data) <> 'object' then
    raise exception 'invalid_input';
  end if;
  v_new.name := btrim(regexp_replace(coalesce(p_data ->> 'name', ''), '\s+', ' ', 'g'));
  if char_length(v_new.name) not between 2 and 120 or private.directory_key(v_new.name) = '' then
    raise exception 'invalid_supplier_name';
  end if;
  v_new.aliases := coalesce((select array_agg(btrim(x)) from jsonb_array_elements_text(
      case when jsonb_typeof(p_data -> 'aliases') = 'array' then p_data -> 'aliases' else '[]' end) x where btrim(x) <> ''), '{}');
  v_new.phones := coalesce((select array_agg(btrim(x)) from jsonb_array_elements_text(
      case when jsonb_typeof(p_data -> 'phones') = 'array' then p_data -> 'phones' else '[]' end) x where btrim(x) <> ''), '{}');
  v_new.payment_accounts := coalesce((select array_agg(btrim(x)) from jsonb_array_elements_text(
      case when jsonb_typeof(p_data -> 'payment_accounts') = 'array' then p_data -> 'payment_accounts' else '[]' end) x
      where btrim(x) <> ''), '{}');
  v_keys := coalesce((select array_agg(private.directory_key(x.n)) from unnest(array[v_new.name] || v_new.aliases) as x(n)
                      where private.directory_key(x.n) <> ''), '{}');
  if exists (select 1 from private.supplier_directory d where d.id is distinct from p_id and d.keys && v_keys) then
    raise exception 'directory_exists';
  end if;
  begin
    if p_id is null then
      insert into private.supplier_directory (name, name_key, aliases, kind, activity, address, phones, whatsapp, email,
        website, nif, rc, payment_accounts, return_hours_nktt, return_hours_interior, check_note)
      values (v_new.name, '', v_new.aliases, coalesce(nullif(p_data ->> 'kind', ''), 'medicines'),
        nullif(btrim(p_data ->> 'activity'), ''), nullif(btrim(p_data ->> 'address'), ''), v_new.phones,
        nullif(btrim(p_data ->> 'whatsapp'), ''), nullif(btrim(p_data ->> 'email'), ''), nullif(btrim(p_data ->> 'website'), ''),
        nullif(btrim(p_data ->> 'nif'), ''), nullif(btrim(p_data ->> 'rc'), ''), v_new.payment_accounts,
        (p_data ->> 'return_hours_nktt')::integer, (p_data ->> 'return_hours_interior')::integer,
        nullif(btrim(p_data ->> 'check_note'), ''))
      returning id into v_new.id;
    else
      update private.supplier_directory set name = v_new.name, aliases = v_new.aliases,
        kind = coalesce(nullif(p_data ->> 'kind', ''), 'medicines'), activity = nullif(btrim(p_data ->> 'activity'), ''),
        address = nullif(btrim(p_data ->> 'address'), ''), phones = v_new.phones,
        whatsapp = nullif(btrim(p_data ->> 'whatsapp'), ''), email = nullif(btrim(p_data ->> 'email'), ''),
        website = nullif(btrim(p_data ->> 'website'), ''), nif = nullif(btrim(p_data ->> 'nif'), ''),
        rc = nullif(btrim(p_data ->> 'rc'), ''), payment_accounts = v_new.payment_accounts,
        return_hours_nktt = (p_data ->> 'return_hours_nktt')::integer,
        return_hours_interior = (p_data ->> 'return_hours_interior')::integer,
        check_note = nullif(btrim(p_data ->> 'check_note'), '')
      where id = p_id returning id into v_new.id;
      if v_new.id is null then
        raise exception 'supplier_not_found';
      end if;
    end if;
  exception
    when unique_violation then raise exception 'directory_exists';
    when check_violation or invalid_text_representation then raise exception 'invalid_input';
  end;
  return v_new.id;
end;
$$;

create function public.admin_archive_supplier_directory(p_id uuid, p_archived boolean)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  update private.supplier_directory set archived_at = case when p_archived then coalesce(archived_at, now()) end where id = p_id;
  if not found then
    raise exception 'supplier_not_found';
  end if;
end;
$$;

-- A pharmacy's own supplier that is another writing of an entry (p_id), or that should not be proposed (p_id null).
create function public.admin_resolve_supplier_name(p_name text, p_id uuid default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_key text := private.directory_key(p_name);
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  if v_key = '' or char_length(v_name) > 120 then
    raise exception 'invalid_supplier_name';
  end if;
  if p_id is null then
    insert into private.supplier_directory_dismissed (key) values (v_key) on conflict (key) do nothing;
  else
    if exists (select 1 from private.supplier_directory d where d.id <> p_id and d.keys @> array[v_key]) then
      raise exception 'directory_exists';
    end if;
    update private.supplier_directory set aliases = array_append(aliases, v_name) where id = p_id;
    if not found then
      raise exception 'supplier_not_found';
    end if;
  end if;
end;
$$;

revoke all on function public.list_supplier_directory(uuid), public.set_supplier_return_hours(uuid, uuid, integer),
  public.import_supplier_accounts(uuid, jsonb, boolean), public.admin_supplier_directory(),
  public.admin_save_supplier_directory(uuid, jsonb), public.admin_archive_supplier_directory(uuid, boolean),
  public.admin_resolve_supplier_name(text, uuid) from public, anon;
grant execute on function public.list_supplier_directory(uuid), public.set_supplier_return_hours(uuid, uuid, integer),
  public.import_supplier_accounts(uuid, jsonb, boolean), public.admin_supplier_directory(),
  public.admin_save_supplier_directory(uuid, jsonb), public.admin_archive_supplier_directory(uuid, boolean),
  public.admin_resolve_supplier_name(text, uuid) to authenticated;

notify pgrst, 'reload schema';
