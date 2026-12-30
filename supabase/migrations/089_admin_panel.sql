-- =============================================================================
-- Dawaï — 089_admin_panel
-- Supervisor panel, phase 1. Builds on what exists: private.admins (020, two-step 035) is the supervisor flag,
-- private.admin_log (023) is the audit journal, admin_suspend / admin_unsuspend (039) deactivate a pharmacy.
-- New here: read-only views (memberships, counts, one pharmacy), a backup export, the permanent deletion of a
-- pharmacy and of an account, and the right to remove a deleted pharmacy's photos from storage.
-- Run once, as a whole, after 088. Then supabase/tests/089_admin_panel_test.sql. It deletes nothing by itself.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Read only
-- -----------------------------------------------------------------------------

-- Accounts page: the pharmacies of each account (team member, or viewer who follows it).
create function public.admin_account_memberships(p_user_ids uuid[])
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  return coalesce((
    select jsonb_object_agg(x.user_id, x.items)
    from (
      select l.user_id, jsonb_agg(jsonb_build_object('pharmacy_id', p.id, 'name', p.name, 'role', l.role, 'status', l.status)
                                  order by p.name) as items
      from (
        select m.user_id, m.pharmacy_id, m.role, m.status from public.pharmacy_members m where m.user_id = any (p_user_ids)
        union all
        select v.viewer_id, v.pharmacy_id, 'viewer', v.status from private.viewer_links v where v.viewer_id = any (p_user_ids)
      ) l
      join public.pharmacies p on p.id = l.pharmacy_id
      group by l.user_id) x), '{}'::jsonb);
end;
$$;

-- Pharmacies list: number of sales (one per cart) and of stock items.
create function public.admin_pharmacy_counts(p_pharmacy_ids uuid[])
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  return coalesce((
    select jsonb_object_agg(p.id, jsonb_build_object(
      'sales', (select count(distinct coalesce(s.cart_id, s.id)) from private.sales s where s.pharmacy_id = p.id),
      'items', (select count(*) from public.inventory i where i.pharmacy_id = p.id)))
    from public.pharmacies p where p.id = any (p_pharmacy_ids)), '{}'::jsonb);
end;
$$;

-- One pharmacy, to look at (nothing here changes anything, and the supervisor acts as nobody else).
create function public.admin_pharmacy_overview(p_pharmacy_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_pharmacy public.pharmacies;
begin
  perform private.assert_not_anonymous();
  v_pharmacy := private.admin_pharmacy(p_pharmacy_id);
  return jsonb_build_object(
    'pharmacy_id', v_pharmacy.id, 'name', v_pharmacy.name, 'quartier', v_pharmacy.quartier, 'address', v_pharmacy.address,
    'phone', v_pharmacy.phone, 'whatsapp', v_pharmacy.whatsapp, 'created_at', v_pharmacy.created_at,
    'owner_id', v_pharmacy.owner_id,
    'state', private.pharmacy_state(p_pharmacy_id),
    'ends_at', (select s.ends_at from private.subscriptions s where s.pharmacy_id = p_pharmacy_id),
    'suspended_reason', (select s.suspended_reason from private.subscriptions s where s.pharmacy_id = p_pharmacy_id),
    'members', coalesce((
      select jsonb_agg(jsonb_build_object('user_id', m.user_id, 'name', coalesce(nullif(pr.full_name, ''), pr.email), 'email', pr.email,
                                          'role', m.role, 'status', m.status) order by m.role, pr.full_name)
      from public.pharmacy_members m join public.profiles pr on pr.id = m.user_id where m.pharmacy_id = p_pharmacy_id), '[]'::jsonb),
    'counts', jsonb_build_object(
      'sales', (select count(distinct coalesce(s.cart_id, s.id)) from private.sales s where s.pharmacy_id = p_pharmacy_id),
      'items', (select count(*) from public.inventory i where i.pharmacy_id = p_pharmacy_id),
      'customers', (select count(*) from private.customers c where c.pharmacy_id = p_pharmacy_id),
      'suppliers', (select count(*) from private.suppliers s where s.pharmacy_id = p_pharmacy_id),
      'purchases', (select count(*) from private.purchase_invoices i where i.pharmacy_id = p_pharmacy_id)),
    'recent_sales', coalesce((
      select jsonb_agg(to_jsonb(x) order by x.sold_at desc)
      from (select s.id, s.sold_at, m.name as medicine, s.quantity, s.amount, pr.full_name as seller
            from private.sales s
            join public.medicines m on m.id = s.medicine_id
            left join public.profiles pr on pr.id = s.sold_by
            where s.pharmacy_id = p_pharmacy_id order by s.sold_at desc limit 30) x), '[]'::jsonb),
    'stock', coalesce((
      select jsonb_agg(to_jsonb(x) order by x.medicine)
      from (select i.medicine_id, m.name as medicine, i.quantity
            from public.inventory i join public.medicines m on m.id = i.medicine_id
            where i.pharmacy_id = p_pharmacy_id order by m.name limit 200) x), '[]'::jsonb));
end;
$$;

-- -----------------------------------------------------------------------------
-- 2. Backup: every row of the pharmacy, one list per table
-- -----------------------------------------------------------------------------
create function public.admin_export_pharmacy(p_pharmacy_id uuid)
returns jsonb
language plpgsql security definer set search_path = '' set statement_timeout = '120s'
as $$
declare
  v_pharmacy public.pharmacies;
  v_tables jsonb := '{}';
  v_rows jsonb;
  v_t record;
  -- One row of any table, without secrets, with the medicine's name next to its id.
  v_row constant text := $q$
    select coalesce(jsonb_agg(
      (to_jsonb(x) - 'token_hash' - 'code_hash' - 'token' - 'join_code' - 'client_key')
      || case when to_jsonb(x) ->> 'medicine_id' is null then '{}'::jsonb
              else jsonb_build_object('medicine_name', (select m.name from public.medicines m where m.id = (to_jsonb(x) ->> 'medicine_id')::uuid)) end
    ), '[]'::jsonb) from %s x where %s $q$;
begin
  perform private.assert_not_anonymous();
  v_pharmacy := private.admin_pharmacy(p_pharmacy_id);

  -- Every table that names its pharmacy (so a table added later is in the backup too), except secrets and counters.
  for v_t in
    select n.nspname, c.relname
    from pg_catalog.pg_class c
    join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    join pg_catalog.pg_attribute a on a.attrelid = c.oid and a.attname = 'pharmacy_id' and not a.attisdropped
    where n.nspname in ('public', 'private') and c.relkind in ('r', 'p') and not c.relispartition
      and c.relname not in ('admin_log', 'activation_codes', 'wrong_activation_codes', 'sale_devices', 'push_reminders',
                            'sales_daily', 'sales_hourly', 'viewer_migration_report', 'phone_invites')
    order by c.relname
  loop
    execute format(v_row, format('%I.%I', v_t.nspname, v_t.relname), 'x.pharmacy_id = $1') into v_rows using p_pharmacy_id;
    v_tables := v_tables || jsonb_build_object(v_t.relname, v_rows);
  end loop;

  -- Lines of those tables (they name their pharmacy through their parent).
  for v_t in
    select * from (values
      ('sale_payments', 'ticket_id', 'sale_tickets'), ('payment_changes', 'ticket_id', 'sale_tickets'),
      ('cash_close_lines', 'close_id', 'cash_closes'), ('purchase_lines', 'invoice_id', 'purchase_invoices'),
      ('purchase_return_lines', 'return_id', 'purchase_returns'), ('sale_return_lines', 'return_id', 'sale_returns'),
      ('sale_return_refunds', 'return_id', 'sale_returns')) as c(child, key, parent)
  loop
    execute format(v_row, format('private.%I', v_t.child),
                   format('x.%I in (select p.id from private.%I p where p.pharmacy_id = $1)', v_t.key, v_t.parent))
    into v_rows using p_pharmacy_id;
    v_tables := v_tables || jsonb_build_object(v_t.child, v_rows);
  end loop;

  perform private.log_admin('pharmacy_exported', p_pharmacy_id, v_pharmacy.name);
  return jsonb_build_object(
    'exported_at', now(),
    'pharmacy', to_jsonb(v_pharmacy) - 'join_code',
    'accounts', coalesce((
      select jsonb_agg(jsonb_build_object('user_id', pr.id, 'name', pr.full_name, 'email', pr.email, 'phone', pr.phone, 'role', m.role, 'status', m.status))
      from public.pharmacy_members m join public.profiles pr on pr.id = m.user_id where m.pharmacy_id = p_pharmacy_id), '[]'::jsonb),
    'tables', v_tables);
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. Permanent deletion
-- -----------------------------------------------------------------------------

-- A pharmacy and all its data. p_confirm_name = its name, typed exactly. The accounts stay.
-- Returns the storage objects (photos) the app must then remove through the Storage API.
create function public.admin_delete_pharmacy(p_pharmacy_id uuid, p_confirm_name text)
returns jsonb
language plpgsql security definer set search_path = '' set statement_timeout = '120s'
as $$
declare
  v_pharmacy public.pharmacies;
  v_files jsonb;
  v_details jsonb;
begin
  perform private.assert_not_anonymous();
  v_pharmacy := private.admin_pharmacy(p_pharmacy_id);  -- supervisor only; never the demo pharmacy
  if p_confirm_name is distinct from v_pharmacy.name then
    raise exception 'confirmation_mismatch';
  end if;
  perform 1 from public.pharmacies p where p.id = p_pharmacy_id for update;

  v_details := jsonb_build_object(
    'pharmacy_id', p_pharmacy_id,
    'owner', (select pr.email from public.profiles pr where pr.id = v_pharmacy.owner_id),
    'members', (select count(*) from public.pharmacy_members m where m.pharmacy_id = p_pharmacy_id),
    'sales', (select count(*) from private.sales s where s.pharmacy_id = p_pharmacy_id),
    'items', (select count(*) from public.inventory i where i.pharmacy_id = p_pharmacy_id));
  select coalesce(jsonb_agg(jsonb_build_object('bucket', o.bucket_id, 'name', o.name)), '[]'::jsonb) into v_files
  from storage.objects o
  where o.bucket_id in ('payment-receipts', 'purchase-invoices') and o.name like p_pharmacy_id::text || '/%';

  -- Sales first, while the pharmacy still exists (their trigger keeps the daily totals).
  delete from private.sales where pharmacy_id = p_pharmacy_id;
  delete from private.sales_daily where pharmacy_id = p_pharmacy_id;
  delete from private.sales_hourly where pharmacy_id = p_pharmacy_id;
  -- Tables without a foreign key to the pharmacy. The journals (admin_log, viewer_link_log) stay.
  delete from private.barcode_log where pharmacy_id = p_pharmacy_id;
  delete from private.viewer_migration_report where pharmacy_id = p_pharmacy_id;
  -- Money records in this order: some point at a customer, a supplier or a purchase without « on delete cascade »,
  -- so the pharmacy's own cascade could reach the customer or supplier before what points at it.
  delete from private.sale_returns where pharmacy_id = p_pharmacy_id;
  delete from private.purchase_returns where pharmacy_id = p_pharmacy_id;
  delete from private.gti_invoices where pharmacy_id = p_pharmacy_id;
  delete from private.customer_payments where pharmacy_id = p_pharmacy_id;
  delete from private.supplier_payments where pharmacy_id = p_pharmacy_id;
  delete from private.sale_tickets where pharmacy_id = p_pharmacy_id;
  delete from private.purchase_invoices where pharmacy_id = p_pharmacy_id;
  delete from private.customers where pharmacy_id = p_pharmacy_id;
  delete from private.suppliers where pharmacy_id = p_pharmacy_id;
  -- Everything else goes with the pharmacy (foreign keys).
  delete from public.pharmacies where id = p_pharmacy_id;

  perform private.log_admin('pharmacy_deleted', p_pharmacy_id, v_pharmacy.name, v_details);
  return jsonb_build_object('files', v_files);
end;
$$;

-- One account. p_confirm = its e-mail (its phone, or its id, when it has none).
-- A primary owner is refused: the pharmacy is deleted first, with its own confirmation.
create function public.admin_delete_account(p_user_id uuid, p_confirm text)
returns void
language plpgsql security definer set search_path = '' set statement_timeout = '120s'
as $$
declare
  v_profile public.profiles;
  v_expected text;
begin
  perform private.assert_not_anonymous();
  perform private.assert_admin();
  if p_user_id = (select auth.uid()) or exists (select 1 from private.admins a where a.user_id = p_user_id) then
    raise exception 'admin_account_protected';
  end if;
  select * into v_profile from public.profiles where id = p_user_id;
  if not found then
    raise exception 'user_not_found';
  end if;
  v_expected := coalesce(nullif(v_profile.email, ''), nullif(v_profile.phone, ''), p_user_id::text);
  if lower(btrim(coalesce(p_confirm, ''))) is distinct from lower(v_expected) then
    raise exception 'confirmation_mismatch';
  end if;
  if exists (select 1 from public.pharmacies where owner_id = p_user_id) then
    raise exception 'owner_has_pharmacy';
  end if;

  -- The same cleaning as delete_my_account (049): names copied into journals, invitations to this phone.
  update private.member_departures set name = null where user_id = p_user_id;
  update private.member_departures set by_name = null where by_id = p_user_id;
  update private.viewer_link_log set viewer_name = null where viewer_id = p_user_id;
  update private.ownership_transfers set status = 'cancelled', decided_at = now()
  where status = 'pending' and (from_user = p_user_id or to_user = p_user_id);
  delete from private.viewer_migration_report where user_id = p_user_id;
  delete from private.phone_invites where v_profile.phone is not null and phone = v_profile.phone;
  delete from auth.users where id = p_user_id;

  perform private.log_admin('account_deleted', null, coalesce(nullif(v_profile.full_name, ''), v_expected),
    jsonb_build_object('user_id', p_user_id, 'email', v_profile.email));
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. Photos of a deleted pharmacy: the supervisor may list and remove them
-- -----------------------------------------------------------------------------
create policy admin_pharmacy_files_select on storage.objects
  for select to authenticated
  using (bucket_id in ('payment-receipts', 'purchase-invoices') and private.is_admin());
create policy admin_pharmacy_files_delete on storage.objects
  for delete to authenticated
  using (bucket_id in ('payment-receipts', 'purchase-invoices') and private.is_admin()
         -- only once the pharmacy is gone: the photos of a living pharmacy stay
         and not exists (select 1 from public.pharmacies p where p.id::text = split_part(objects.name, '/', 1)));

-- -----------------------------------------------------------------------------
-- 5. Privileges
-- -----------------------------------------------------------------------------
revoke all on function public.admin_account_memberships(uuid[]), public.admin_pharmacy_counts(uuid[]),
  public.admin_pharmacy_overview(uuid), public.admin_export_pharmacy(uuid), public.admin_delete_pharmacy(uuid, text),
  public.admin_delete_account(uuid, text) from public, anon, authenticated;
grant execute on function public.admin_account_memberships(uuid[]), public.admin_pharmacy_counts(uuid[]),
  public.admin_pharmacy_overview(uuid), public.admin_export_pharmacy(uuid), public.admin_delete_pharmacy(uuid, text),
  public.admin_delete_account(uuid, text) to authenticated;

notify pgrst, 'reload schema';
