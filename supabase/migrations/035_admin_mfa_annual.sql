-- Dawaï — 035: separate supervisor account (two-step verification) + annual-only subscription.
--
--   A. Supervisor
--      * private.is_admin() now also asks for an aal2 session once the supervisor has linked an authenticator
--        app (a verified TOTP factor in auth.mfa_factors). Every supervisor function goes through it
--        (assert_admin), so this is the single place. Before a factor is linked, aal1 still works (so the
--        supervisor can reach the page that links it).
--      * public.admin_status(): what the app needs to route a supervisor (member? factor linked? aal2?).
--   B. Annual subscription only
--      * private.subscription_settings.annual_price_mru (default price); private.pharmacy_prices = optional
--        special price per pharmacy, set by a supervisor.
--      * Payments are 12 months only; the amount is the pharmacy's annual price, computed and frozen on the server.
--      * The amount is returned to the pharmacy OWNER only (payment_options, my_subscription).
--      * Existing payment requests, subscriptions and the free trial are untouched.

-- -----------------------------------------------------------------------------
-- A. Supervisor + two-step verification
-- -----------------------------------------------------------------------------
create or replace function private.is_admin()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select not private.is_anonymous()
    and exists (select 1 from private.admins a where a.user_id = (select auth.uid()))
    and (
      coalesce((select auth.jwt()) ->> 'aal', 'aal1') = 'aal2'
      or not exists (select 1 from auth.mfa_factors f
                     where f.user_id = (select auth.uid()) and f.factor_type = 'totp' and f.status = 'verified')
    );
$$;

create function public.admin_status()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_member boolean;
  v_factor boolean;
  v_aal2 boolean := coalesce((select auth.jwt()) ->> 'aal', 'aal1') = 'aal2';
begin
  perform private.assert_not_anonymous();
  v_member := exists (select 1 from private.admins a where a.user_id = (select auth.uid()));
  v_factor := v_member and exists (select 1 from auth.mfa_factors f
                                   where f.user_id = (select auth.uid()) and f.factor_type = 'totp' and f.status = 'verified');
  return jsonb_build_object(
    'is_admin', v_member,
    'mfa_enrolled', v_factor,
    'aal2', v_aal2,
    'allowed', v_member and (v_aal2 or not v_factor),
    'has_pharmacy', exists (select 1 from public.pharmacy_members m
                            where m.user_id = (select auth.uid()) and m.status = 'active'));
end;
$$;

-- -----------------------------------------------------------------------------
-- B. Annual price
-- -----------------------------------------------------------------------------
alter table private.subscription_settings
  add column annual_price_mru numeric(12, 2) not null default 12000 check (annual_price_mru >= 0);
-- Existing monthly price x 12 becomes the default annual price; a code now covers one year.
update private.subscription_settings set annual_price_mru = price_mru * 12, period_days = 365;

create table private.pharmacy_prices (
  pharmacy_id uuid primary key references public.pharmacies (id) on delete cascade,
  annual_price_mru numeric(12, 2) not null check (annual_price_mru >= 0 and annual_price_mru <= 100000000),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
alter table private.pharmacy_prices enable row level security;
revoke all on private.pharmacy_prices from public, anon, authenticated;

create function private.annual_price(p_pharmacy_id uuid)
returns numeric
language sql stable security definer set search_path = ''
as $$
  select coalesce((select p.annual_price_mru from private.pharmacy_prices p where p.pharmacy_id = p_pharmacy_id),
                  (select c.annual_price_mru from private.subscription_settings c));
$$;

-- Supervisor: special price for one pharmacy (null = back to the default price).
create function public.admin_set_pharmacy_price(p_pharmacy_id uuid, p_price numeric)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_pharmacy public.pharmacies;
  v_old numeric;
begin
  perform private.assert_not_anonymous();
  v_pharmacy := private.admin_pharmacy(p_pharmacy_id);
  if p_price is not null and (p_price < 0 or p_price > 100000000) then
    raise exception 'invalid_price';
  end if;
  select annual_price_mru into v_old from private.pharmacy_prices where pharmacy_id = p_pharmacy_id;
  if p_price is null then
    delete from private.pharmacy_prices where pharmacy_id = p_pharmacy_id;
  else
    insert into private.pharmacy_prices (pharmacy_id, annual_price_mru, updated_by)
    values (p_pharmacy_id, round(p_price, 2), (select auth.uid()))
    on conflict (pharmacy_id) do update
      set annual_price_mru = excluded.annual_price_mru, updated_at = now(), updated_by = excluded.updated_by;
  end if;
  if v_old is distinct from (select annual_price_mru from private.pharmacy_prices where pharmacy_id = p_pharmacy_id) then
    perform private.log_admin('pharmacy_price', p_pharmacy_id, v_pharmacy.name,
      jsonb_build_object('before', v_old, 'after', case when p_price is null then null else round(p_price, 2) end));
  end if;
end;
$$;

-- Payment page of the OWNER (the only place the amount is shown).
drop function public.payment_options();
create function public.payment_options(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  return (
    select jsonb_build_object(
      'price_mru', private.annual_price(p_pharmacy_id),
      'months', jsonb_build_array(12),
      'max_pending', private.max_pending_payments(),
      'methods', coalesce((
        select jsonb_agg(jsonb_build_object('method', m.method, 'number', m.number) order by m.k)
        from (values (1, 'bankily', c.bankily_number), (2, 'masrvi', c.masrvi_number), (3, 'sedad', c.sedad_number)) as m(k, method, number)
        where m.number is not null), '[]'::jsonb))
    from private.subscription_settings c);
end;
$$;

-- p_months is kept so the signature does not change: only 12 is accepted (null = 12).
create or replace function private.create_payment_request(p_pharmacy_id uuid, p_method text, p_reference text, p_months integer)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_reference text := private.payment_reference(p_reference);
  v_receiver text;
  v_price numeric := private.annual_price(p_pharmacy_id);
  v_row private.payment_requests;
begin
  if not private.is_owner(p_pharmacy_id) then
    raise exception 'not_owner';
  end if;
  if (select is_demo from public.pharmacies where id = p_pharmacy_id) then
    raise exception 'demo_pharmacy';
  end if;
  if coalesce(p_months, 12) <> 12 then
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
    -- price_mru = amount for the 12 months (annual price, frozen here).
    insert into private.payment_requests (pharmacy_id, method, reference, months, price_mru, amount_mru, receiver, created_by)
    values (p_pharmacy_id, p_method, v_reference, 12, v_price, v_price, v_receiver, (select auth.uid()))
    returning * into v_row;
  exception when unique_violation then
    raise exception 'reference_used';
  end;
  return jsonb_build_object('id', v_row.id, 'amount_mru', v_row.amount_mru, 'months', v_row.months,
                            'receipt_folder', p_pharmacy_id::text || '/' || v_row.id::text);
end;
$$;

-- The price goes to the owner only (a worker gets null).
create or replace function public.my_subscription(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  if not private.is_member(p_pharmacy_id) then
    raise exception 'not_member';
  end if;
  return (
    select jsonb_build_object(
      'status', private.subscription_status(s.plan, s.ends_at),
      'ends_at', s.ends_at,
      'days_left', greatest(0, ceil(extract(epoch from s.ends_at - now()) / 86400))::integer,
      'verified', private.pharmacy_verified(s.pharmacy_id),
      'price_mru', case when private.is_owner(p_pharmacy_id) then private.annual_price(p_pharmacy_id) end,
      'period_days', c.period_days,
      'reminder_days', to_jsonb(c.reminder_days), 'contact_whatsapp', c.contact_whatsapp)
    from private.subscriptions s cross join private.subscription_settings c
    where s.pharmacy_id = p_pharmacy_id);
end;
$$;

-- Supervisor list: default annual price + special price of each pharmacy.
create or replace function public.admin_subscriptions()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  return jsonb_build_object(
    'settings', (select jsonb_build_object('price_mru', c.annual_price_mru, 'period_days', c.period_days, 'trial_days', c.trial_days,
                                           'code_valid_days', c.code_valid_days) from private.subscription_settings c),
    'pharmacies', coalesce((
      select jsonb_agg(jsonb_build_object(
        'pharmacy_id', p.id, 'name', p.name, 'quartier', p.quartier, 'phone', p.phone, 'owner_name', o.full_name, 'owner_email', o.email,
        'status', private.subscription_status(s.plan, s.ends_at), 'ends_at', s.ends_at,
        'days_left', greatest(0, ceil(extract(epoch from s.ends_at - now()) / 86400))::integer,
        'verified_at', s.verified_at,
        'special_price_mru', pp.annual_price_mru,
        'price_mru', private.annual_price(p.id),
        'waiting_code', (select jsonb_build_object('number', a.number, 'expires_at', a.expires_at) from private.activation_codes a
                         where a.pharmacy_id = p.id and a.used_at is null and a.cancelled_at is null and a.expires_at > now()))
        order by s.ends_at, p.name)
      from public.pharmacies p
      join private.subscriptions s on s.pharmacy_id = p.id
      left join public.profiles o on o.id = p.owner_id
      left join private.pharmacy_prices pp on pp.pharmacy_id = p.id
      where not p.is_demo), '[]'::jsonb));
end;
$$;

-- Activation codes (supervisor only): one year, the pharmacy's annual price.
create or replace function public.create_activation_code(p_pharmacy_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_pharmacy public.pharmacies;
  v_code text := private.new_activation_code();
  v_row private.activation_codes;
begin
  perform private.assert_not_anonymous();
  v_pharmacy := private.admin_pharmacy(p_pharmacy_id);
  perform pg_advisory_xact_lock(hashtext('activation:' || p_pharmacy_id::text));
  update private.activation_codes set cancelled_at = now()
  where pharmacy_id = p_pharmacy_id and used_at is null and cancelled_at is null and expires_at > now();
  insert into private.activation_codes (pharmacy_id, pharmacy_name, code_hash, days, price_mru, created_by, expires_at)
  select p_pharmacy_id, v_pharmacy.name, private.activation_code_hash(p_pharmacy_id, v_code), s.period_days,
         private.annual_price(p_pharmacy_id),
         (select auth.uid()), now() + make_interval(days => s.code_valid_days)
  from private.subscription_settings s
  returning * into v_row;
  perform private.log_admin('code_created', p_pharmacy_id, v_pharmacy.name,
    jsonb_build_object('number', v_row.number, 'days', v_row.days, 'price_mru', v_row.price_mru));
  return jsonb_build_object('number', v_row.number, 'code', v_code, 'days', v_row.days, 'price_mru', v_row.price_mru, 'expires_at', v_row.expires_at);
end;
$$;

-- Default annual price + receiving numbers (supervisor). JSON key stays price_mru (now: annual).
create or replace function public.admin_payment_settings()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  return (select jsonb_build_object('price_mru', c.annual_price_mru, 'bankily_number', c.bankily_number,
                                    'masrvi_number', c.masrvi_number, 'sedad_number', c.sedad_number)
          from private.subscription_settings c);
end;
$$;

create or replace function public.admin_set_payment_settings(p_price_mru numeric, p_bankily text, p_masrvi text, p_sedad text)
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
  if p_price_mru is null or p_price_mru < 0 or p_price_mru > 100000000 then
    raise exception 'invalid_price';
  end if;
  if (v_b is not null and v_b !~ '^[0-9]{4,20}$') or (v_m is not null and v_m !~ '^[0-9]{4,20}$')
     or (v_s is not null and v_s !~ '^[0-9]{4,20}$') then
    raise exception 'invalid_number';
  end if;
  select jsonb_build_object('price_mru', annual_price_mru, 'bankily_number', bankily_number, 'masrvi_number', masrvi_number,
                            'sedad_number', sedad_number) into v_old from private.subscription_settings;
  update private.subscription_settings
  set annual_price_mru = round(p_price_mru, 2), bankily_number = v_b, masrvi_number = v_m, sedad_number = v_s;
  v_new := jsonb_build_object('price_mru', round(p_price_mru, 2), 'bankily_number', v_b, 'masrvi_number', v_m, 'sedad_number', v_s);
  if v_new is distinct from v_old then
    perform private.log_admin('payment_settings', null, null, jsonb_build_object('before', v_old, 'after', v_new));
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.annual_price(uuid) from public, anon, authenticated;
revoke all on function public.admin_status(), public.admin_set_pharmacy_price(uuid, numeric), public.payment_options(uuid)
  from public, anon, authenticated;
grant execute on function public.admin_status(), public.admin_set_pharmacy_price(uuid, numeric), public.payment_options(uuid)
  to authenticated;

notify pgrst, 'reload schema';
