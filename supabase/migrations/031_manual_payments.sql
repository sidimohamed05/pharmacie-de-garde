-- =============================================================================
-- Dawaï — 031_manual_payments
-- The owner pays the subscription by phone (Bankily, Masrvi, Sedad) and declares it here;
-- a supervisor checks the transfer and confirms or refuses.
--   * Price: private.subscription_settings.price_mru (023) is the monthly price (default 1000 MRU).
--     The receiving number of each method is a new column of the same single row.
--   * private.payment_requests: one declared transfer. The amount is computed here (price x months),
--     never sent by the client, and frozen in the row (a later price change does not touch it).
--   * Transaction number: normalized (spaces removed, upper case), unique per method among the
--     requests that are not refused (a refused one can be declared again after a typo).
--   * At most 2 requests waiting per pharmacy. Only the owner declares and reads them.
--   * Confirm: adds the months after the current end if it is running, from now if it has ended.
--     Every confirm / refuse / settings change goes to private.admin_log (023).
--   * Receipt (optional): Storage bucket "payment-receipts", private, 2 MB, images only.
--     Path: <pharmacy_id>/<request_id>.<jpg|png|webp>, one per request, only while it waits.
--     The owner reads the receipts of their pharmacy, a supervisor reads all. Never public.
-- Run once, as a whole, after 030.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Settings: where to send the money
-- -----------------------------------------------------------------------------
alter table private.subscription_settings
  add column bankily_number text check (bankily_number ~ '^[0-9]{4,20}$'),
  add column masrvi_number text check (masrvi_number ~ '^[0-9]{4,20}$'),
  add column sedad_number text check (sedad_number ~ '^[0-9]{4,20}$');

-- -----------------------------------------------------------------------------
-- 2. Table (schema private: no client reads or writes it)
-- -----------------------------------------------------------------------------
create table private.payment_requests (
  id uuid primary key default gen_random_uuid(),
  pharmacy_id uuid not null references public.pharmacies (id) on delete cascade,
  method text not null check (method in ('bankily', 'masrvi', 'sedad')),
  reference text not null check (reference ~ '^[A-Z0-9-]{4,40}$'),
  months integer not null check (months in (1, 3, 6, 12)),
  price_mru numeric(12, 2) not null check (price_mru >= 0),
  amount_mru numeric(12, 2) not null check (amount_mru >= 0),
  receiver text,                                        -- the number shown when it was declared
  receipt_path text,
  status text not null default 'pending' check (status in ('pending', 'confirmed', 'rejected')),
  reject_reason text,
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  decided_by uuid references auth.users (id) on delete set null,
  decided_at timestamptz,
  ends_at_after timestamptz,                            -- end of the subscription after the confirm
  check ((status = 'rejected') = (reject_reason is not null))
);
alter table private.payment_requests enable row level security;
revoke all on private.payment_requests from public, anon, authenticated;
create unique index payment_requests_reference_key
  on private.payment_requests (method, reference) where status <> 'rejected';
create index payment_requests_pharmacy_idx on private.payment_requests (pharmacy_id, created_at desc);
create index payment_requests_pending_idx on private.payment_requests (created_at) where status = 'pending';

create function private.max_pending_payments()
returns integer
language sql immutable set search_path = ''
as $$ select 2 $$;

create function private.payment_reference(p_reference text)
returns text
language sql immutable set search_path = ''
as $$
  select nullif(upper(regexp_replace(translate(coalesce(p_reference, ''), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\s', '', 'g')), '');
$$;

-- Adds whole months: after the current end if it is running, from now if it has ended.
create function private.extend_subscription_months(p_pharmacy_id uuid, p_months integer)
returns timestamptz
language sql set search_path = ''
as $$
  update private.subscriptions
  set plan = 'paid', ends_at = greatest(ends_at, now()) + make_interval(months => p_months)
  where pharmacy_id = p_pharmacy_id
  returning ends_at;
$$;

-- The receipt of a request, if one was uploaded (null when Storage is not there).
create function private.payment_receipt(p_pharmacy_id uuid, p_request_id uuid)
returns text
language sql stable security definer set search_path = ''
as $$
  select o.name from storage.objects o
  where o.bucket_id = 'payment-receipts' and o.name like p_pharmacy_id::text || '/' || p_request_id::text || '.%'
  order by o.created_at limit 1;
$$;

-- -----------------------------------------------------------------------------
-- 3. Owner
-- -----------------------------------------------------------------------------
-- Price and receiving numbers (only the methods that have a number).
create function public.payment_options()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return (
    select jsonb_build_object(
      'price_mru', c.price_mru,
      'months', jsonb_build_array(1, 3, 6, 12),
      'max_pending', private.max_pending_payments(),
      'methods', coalesce((
        select jsonb_agg(jsonb_build_object('method', m.method, 'number', m.number) order by m.k)
        from (values (1, 'bankily', c.bankily_number), (2, 'masrvi', c.masrvi_number), (3, 'sedad', c.sedad_number)) as m(k, method, number)
        where m.number is not null), '[]'::jsonb))
    from private.subscription_settings c);
end;
$$;

create function private.create_payment_request(p_pharmacy_id uuid, p_method text, p_reference text, p_months integer)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_reference text := private.payment_reference(p_reference);
  v_receiver text;
  v_row private.payment_requests;
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if (select is_demo from public.pharmacies where id = p_pharmacy_id) then
    raise exception 'demo_pharmacy';
  end if;
  if p_months is null or p_months not in (1, 3, 6, 12) then
    raise exception 'invalid_months';
  end if;
  select case p_method when 'bankily' then c.bankily_number when 'masrvi' then c.masrvi_number when 'sedad' then c.sedad_number end
  into v_receiver from private.subscription_settings c;
  if v_receiver is null then
    raise exception 'invalid_method';
  end if;
  if v_reference is null or v_reference !~ '^[A-Z0-9-]{4,40}$' then
    raise exception 'invalid_reference';
  end if;
  perform pg_advisory_xact_lock(hashtext('payment:' || p_pharmacy_id::text));
  if (select count(*) from private.payment_requests r where r.pharmacy_id = p_pharmacy_id and r.status = 'pending')
     >= private.max_pending_payments() then
    raise exception 'too_many_pending';
  end if;
  begin
    insert into private.payment_requests (pharmacy_id, method, reference, months, price_mru, amount_mru, receiver, created_by)
    select p_pharmacy_id, p_method, v_reference, p_months, c.price_mru, c.price_mru * p_months, v_receiver, (select auth.uid())
    from private.subscription_settings c
    returning * into v_row;
  exception when unique_violation then
    raise exception 'reference_used';
  end;
  return jsonb_build_object('id', v_row.id, 'amount_mru', v_row.amount_mru, 'months', v_row.months,
                            'receipt_folder', p_pharmacy_id::text || '/' || v_row.id::text);
end;
$$;

create function public.create_payment_request(p_pharmacy_id uuid, p_method text, p_reference text, p_months integer)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  return private.create_payment_request(p_pharmacy_id, p_method, p_reference, p_months);
end;
$$;

-- History of the pharmacy, newest first.
create function public.my_payment_requests(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', r.id, 'method', r.method, 'reference', r.reference, 'months', r.months, 'amount_mru', r.amount_mru,
      'status', r.status, 'reject_reason', r.reject_reason, 'created_at', r.created_at, 'decided_at', r.decided_at,
      'ends_at_after', r.ends_at_after, 'receipt_path', private.payment_receipt(r.pharmacy_id, r.id))
      order by r.created_at desc)
    from private.payment_requests r where r.pharmacy_id = p_pharmacy_id), '[]'::jsonb);
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. Supervisor
-- -----------------------------------------------------------------------------
-- Waiting first (oldest first: first come, first served), then the decided ones, newest first.
create function public.admin_payment_requests(p_limit integer default 100, p_offset integer default 0)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  return jsonb_build_object(
    'pending', (select count(*) from private.payment_requests where status = 'pending'),
    'items', coalesce((
      select jsonb_agg(x.item order by x.waiting desc, x.k)
      from (
        select r.status = 'pending' as waiting,
               case when r.status = 'pending' then extract(epoch from r.created_at) else -extract(epoch from coalesce(r.decided_at, r.created_at)) end as k,
               jsonb_build_object(
                 'id', r.id, 'pharmacy_id', r.pharmacy_id, 'pharmacy_name', p.name, 'quartier', p.quartier,
                 'owner_name', o.full_name, 'owner_phone', o.phone, 'method', r.method, 'receiver', r.receiver,
                 'reference', r.reference, 'months', r.months, 'amount_mru', r.amount_mru, 'status', r.status,
                 'reject_reason', r.reject_reason, 'created_at', r.created_at, 'decided_at', r.decided_at,
                 'decided_by_name', d.full_name, 'ends_at_after', r.ends_at_after,
                 'ends_at', s.ends_at, 'receipt_path', private.payment_receipt(r.pharmacy_id, r.id)) as item
        from private.payment_requests r
        join public.pharmacies p on p.id = r.pharmacy_id
        left join private.subscriptions s on s.pharmacy_id = r.pharmacy_id
        left join public.profiles o on o.id = p.owner_id
        left join public.profiles d on d.id = r.decided_by
        order by r.status = 'pending' desc,
                 case when r.status = 'pending' then extract(epoch from r.created_at) else -extract(epoch from coalesce(r.decided_at, r.created_at)) end
        limit greatest(1, least(coalesce(p_limit, 100), 500)) offset greatest(0, coalesce(p_offset, 0))) x), '[]'::jsonb));
end;
$$;

-- The request a supervisor decides on, locked; only a waiting one.
create function private.pending_payment(p_request_id uuid)
returns private.payment_requests
language plpgsql security definer set search_path = ''
as $$
declare
  v_row private.payment_requests;
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  select * into v_row from private.payment_requests where id = p_request_id for update;
  if not found then
    raise exception 'payment_not_found';
  end if;
  if v_row.status <> 'pending' then
    raise exception 'payment_already_decided';
  end if;
  return v_row;
end;
$$;

create function public.admin_confirm_payment(p_request_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_row private.payment_requests;
  v_ends timestamptz;
begin
  perform private.assert_not_anonymous();
  v_row := private.pending_payment(p_request_id);
  v_ends := private.extend_subscription_months(v_row.pharmacy_id, v_row.months);
  if v_ends is null then
    raise exception 'subscription_not_found';
  end if;
  update private.payment_requests
  set status = 'confirmed', decided_by = (select auth.uid()), decided_at = now(), ends_at_after = v_ends
  where id = p_request_id;
  perform private.log_admin('payment_confirmed', v_row.pharmacy_id, (select name from public.pharmacies where id = v_row.pharmacy_id),
    jsonb_build_object('request_id', v_row.id, 'method', v_row.method, 'reference', v_row.reference, 'months', v_row.months,
                       'amount_mru', v_row.amount_mru, 'ends_at', v_ends));
  return jsonb_build_object('ends_at', v_ends);
end;
$$;

create function public.admin_reject_payment(p_request_id uuid, p_reason text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_row private.payment_requests;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  perform private.assert_not_anonymous();
  if v_reason is null or char_length(v_reason) > 300 then
    raise exception 'reason_required';
  end if;
  v_row := private.pending_payment(p_request_id);
  update private.payment_requests
  set status = 'rejected', reject_reason = v_reason, decided_by = (select auth.uid()), decided_at = now()
  where id = p_request_id;
  perform private.log_admin('payment_rejected', v_row.pharmacy_id, (select name from public.pharmacies where id = v_row.pharmacy_id),
    jsonb_build_object('request_id', v_row.id, 'method', v_row.method, 'reference', v_row.reference, 'months', v_row.months,
                       'amount_mru', v_row.amount_mru, 'reason', v_reason));
end;
$$;

-- Monthly price and receiving numbers. A null or empty number hides the method from the owners.
create function public.admin_payment_settings()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  return (select jsonb_build_object('price_mru', c.price_mru, 'bankily_number', c.bankily_number,
                                    'masrvi_number', c.masrvi_number, 'sedad_number', c.sedad_number)
          from private.subscription_settings c);
end;
$$;

create function public.admin_set_payment_settings(p_price_mru numeric, p_bankily text, p_masrvi text, p_sedad text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_old jsonb;
  v_new jsonb;
  v_b text := nullif(regexp_replace(translate(coalesce(p_bankily, ''), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\D', '', 'g'), '');
  v_m text := nullif(regexp_replace(translate(coalesce(p_masrvi, ''), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\D', '', 'g'), '');
  v_s text := nullif(regexp_replace(translate(coalesce(p_sedad, ''), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\D', '', 'g'), '');
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  if p_price_mru is null or p_price_mru < 0 or p_price_mru > 1000000 then
    raise exception 'invalid_price';
  end if;
  if (v_b is not null and v_b !~ '^[0-9]{4,20}$') or (v_m is not null and v_m !~ '^[0-9]{4,20}$')
     or (v_s is not null and v_s !~ '^[0-9]{4,20}$') then
    raise exception 'invalid_number';
  end if;
  select jsonb_build_object('price_mru', price_mru, 'bankily_number', bankily_number, 'masrvi_number', masrvi_number,
                            'sedad_number', sedad_number) into v_old from private.subscription_settings;
  update private.subscription_settings
  set price_mru = p_price_mru, bankily_number = v_b, masrvi_number = v_m, sedad_number = v_s;
  v_new := jsonb_build_object('price_mru', p_price_mru, 'bankily_number', v_b, 'masrvi_number', v_m, 'sedad_number', v_s);
  if v_new is distinct from v_old then
    perform private.log_admin('payment_settings', null, null, jsonb_build_object('before', v_old, 'after', v_new));
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. Storage: receipts
-- -----------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('payment-receipts', 'payment-receipts', false, 2097152, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update
set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- Upload: the owner, for a request of their pharmacy that still waits, once.
create function private.receipt_upload_allowed(p_name text)
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_parts text[] := regexp_match(coalesce(p_name, ''),
    '^([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.(jpg|png|webp)$');
begin
  if v_parts is null or private.is_anonymous() then
    return false;
  end if;
  return private.is_owner(v_parts[1]::uuid)
    and exists (select 1 from private.payment_requests r
                where r.id = v_parts[2]::uuid and r.pharmacy_id = v_parts[1]::uuid and r.status = 'pending')
    and private.payment_receipt(v_parts[1]::uuid, v_parts[2]::uuid) is null;
end;
$$;

-- Read: the owner of the pharmacy of the folder, or a supervisor.
create function private.receipt_read_allowed(p_name text)
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_folder text := substring(coalesce(p_name, '') from '^([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})/');
begin
  if private.is_anonymous() then
    return false;
  end if;
  return private.is_admin() or (v_folder is not null and private.is_owner(v_folder::uuid));
end;
$$;

revoke all on function private.receipt_upload_allowed(text), private.receipt_read_allowed(text) from public, anon;
grant execute on function private.receipt_upload_allowed(text), private.receipt_read_allowed(text) to authenticated;

create policy payment_receipts_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'payment-receipts' and private.receipt_upload_allowed(name));
create policy payment_receipts_select on storage.objects
  for select to authenticated
  using (bucket_id = 'payment-receipts' and private.receipt_read_allowed(name));
-- No update / delete policy: a receipt cannot be replaced or removed from the app.

-- -----------------------------------------------------------------------------
-- 6. Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.max_pending_payments(), private.payment_reference(text),
  private.extend_subscription_months(uuid, integer), private.payment_receipt(uuid, uuid),
  private.create_payment_request(uuid, text, text, integer), private.pending_payment(uuid)
  from public, anon, authenticated;
revoke all on function public.payment_options(), public.create_payment_request(uuid, text, text, integer),
  public.my_payment_requests(uuid), public.admin_payment_requests(integer, integer), public.admin_confirm_payment(uuid),
  public.admin_reject_payment(uuid, text), public.admin_payment_settings(), public.admin_set_payment_settings(numeric, text, text, text)
  from public, anon, authenticated;
grant execute on function public.payment_options(), public.create_payment_request(uuid, text, text, integer),
  public.my_payment_requests(uuid), public.admin_payment_requests(integer, integer), public.admin_confirm_payment(uuid),
  public.admin_reject_payment(uuid, text), public.admin_payment_settings(), public.admin_set_payment_settings(numeric, text, text, text)
  to authenticated;

notify pgrst, 'reload schema';
