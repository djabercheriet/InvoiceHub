-- Phase 0 — production RLS and Data API hardening.
--
-- Deployment order:
-- 1) Deploy the application code containing the public invoice RPC calls and
--    Platform Admin RPC calls to Production.
-- 2) Apply this migration.
-- 3) Run scripts/020_phase0_security_verification.sql.
--
-- The licensing HTTP routes, POS sync routes, RPC names/signatures, response
-- payloads, signing keys, and POS telemetry table contract are preserved.
-- POS server routes continue to use SUPABASE_SERVICE_ROLE_KEY. This migration
-- retains all existing service_role table grants and BYPASSRLS behavior.

BEGIN;

-- ---------------------------------------------------------------------------
-- A. Private implementation schema and trusted tenant helpers.
-- ---------------------------------------------------------------------------

CREATE SCHEMA IF NOT EXISTS private;
REVOKE ALL ON SCHEMA private FROM PUBLIC;
GRANT USAGE ON SCHEMA private TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION private.is_super_admin_impl()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT COALESCE(
    (
      (
        auth.jwt() ->> 'email' = 'djabercheriet@gmail.com'
        OR auth.jwt() -> 'app_metadata' ->> 'role' = 'super_admin'
      )
      AND auth.jwt() -> 'app_metadata' ->> 'invoicehub_access_disabled'
          IS DISTINCT FROM 'true'
    ),
    false
  );
$function$;

CREATE OR REPLACE FUNCTION private.get_my_company_id_impl()
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_company_id uuid;
  v_is_active boolean;
BEGIN
  IF auth.uid() IS NULL
     OR auth.jwt() -> 'app_metadata' ->> 'invoicehub_access_disabled' = 'true' THEN
    RETURN NULL;
  END IF;

  SELECT p.company_id, p.is_active
    INTO v_company_id, v_is_active
    FROM public.profiles AS p
   WHERE p.id = auth.uid()
   LIMIT 1;

  IF FOUND THEN
    IF NOT COALESCE(v_is_active, false) THEN
      RETURN NULL;
    END IF;

    IF v_company_id IS NOT NULL THEN
      RETURN v_company_id;
    END IF;
  END IF;

  SELECT u.company_id
    INTO v_company_id
    FROM public.users AS u
   WHERE u.id = auth.uid()
   LIMIT 1;

  RETURN v_company_id;
END;
$function$;

CREATE OR REPLACE FUNCTION private.is_my_company_admin_impl()
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_role text;
  v_is_active boolean;
BEGIN
  IF auth.uid() IS NULL
     OR auth.jwt() -> 'app_metadata' ->> 'invoicehub_access_disabled' = 'true' THEN
    RETURN false;
  END IF;

  SELECT p.role, p.is_active
    INTO v_role, v_is_active
    FROM public.profiles AS p
   WHERE p.id = auth.uid()
   LIMIT 1;

  IF FOUND THEN
    RETURN COALESCE(v_is_active, false)
       AND v_role IN ('owner', 'admin');
  END IF;

  SELECT u.role
    INTO v_role
    FROM public.users AS u
   WHERE u.id = auth.uid()
   LIMIT 1;

  RETURN COALESCE(v_role IN ('owner', 'admin', 'manager'), false);
END;
$function$;

-- Tenant-facing invoker wrappers used by existing app code and RLS policies.
CREATE OR REPLACE FUNCTION public.is_super_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT private.is_super_admin_impl();
$function$;

CREATE OR REPLACE FUNCTION public.get_my_company_id()
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT private.get_my_company_id_impl();
$function$;

CREATE OR REPLACE FUNCTION public.is_my_company_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT private.is_my_company_admin_impl();
$function$;

-- ---------------------------------------------------------------------------
-- B. Narrow privileged operations behind private SECURITY DEFINER functions.
-- Public RPC names, argument types, return types, defaults, and payloads remain
-- stable for the app and existing POS integrations.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION private.get_public_invoice_by_token_impl(p_token uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT pg_catalog.jsonb_build_object(
    'id', i.id,
    'invoice_number', i.invoice_number,
    'status', i.status,
    'issue_date', i.issue_date,
    'due_date', i.due_date,
    'subtotal', i.subtotal,
    'tax_amount', i.tax_amount,
    'discount_amount', i.discount_amount,
    'total', i.total,
    'notes', i.notes,
    'currency', i.currency,
    'tax_rate', i.tax_rate,
    'exchange_rate', i.exchange_rate,
    'base_currency_total', i.base_currency_total,
    'invoice_type', i.invoice_type,
    'sent_at', i.sent_at,
    'viewed_at', i.viewed_at,
    'customers', CASE
      WHEN c.id IS NULL THEN NULL
      ELSE pg_catalog.jsonb_build_object(
        'name', c.name,
        'email', c.email,
        'phone', c.phone,
        'address', c.address
      )
    END,
    'invoice_items', COALESCE(
      (
        SELECT pg_catalog.jsonb_agg(
          pg_catalog.jsonb_build_object(
            'id', ii.id,
            'designation', COALESCE(ii.designation, ii.description),
            'description', ii.description,
            'quantity', ii.quantity,
            'unit_price', ii.unit_price,
            'total', ii.total,
            'unit_type', ii.unit_type,
            'products', CASE
              WHEN p.id IS NULL THEN NULL
              ELSE pg_catalog.jsonb_build_object('name', p.name, 'sku', p.sku)
            END
          )
          ORDER BY ii.created_at, ii.id
        )
        FROM public.invoice_items AS ii
        LEFT JOIN public.products AS p
          ON p.id = ii.product_id
         AND p.company_id = i.company_id
        WHERE ii.invoice_id = i.id
      ),
      '[]'::jsonb
    )
  )
  FROM public.invoices AS i
  LEFT JOIN public.customers AS c
    ON c.id = i.customer_id
   AND c.company_id = i.company_id
  WHERE i.public_token = p_token
  LIMIT 1;
$function$;

CREATE OR REPLACE FUNCTION private.mark_public_invoice_viewed_by_token_impl(p_token uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_invoice_id uuid;
BEGIN
  UPDATE public.invoices AS i
     SET status = 'viewed',
         viewed_at = COALESCE(i.viewed_at, pg_catalog.now()),
         updated_at = pg_catalog.now()
   WHERE i.public_token = p_token
     AND i.status IN ('draft', 'sent')
  RETURNING i.id INTO v_invoice_id;

  RETURN pg_catalog.jsonb_build_object('updated', v_invoice_id IS NOT NULL);
END;
$function$;

CREATE OR REPLACE FUNCTION private.platform_users_directory_impl()
RETURNS TABLE (
  id uuid,
  full_name text,
  role text,
  company_id uuid,
  created_at timestamptz,
  email text,
  company_name text,
  is_active boolean
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF NOT private.is_super_admin_impl() THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    p.id,
    p.full_name::text,
    p.role::text,
    p.company_id,
    p.created_at,
    au.email::text,
    c.name::text AS company_name,
    p.is_active
  FROM public.profiles AS p
  LEFT JOIN auth.users AS au ON au.id = p.id
  LEFT JOIN public.companies AS c ON c.id = p.company_id
  ORDER BY p.created_at DESC NULLS LAST;
END;
$function$;

CREATE OR REPLACE FUNCTION private.platform_update_user_profile_impl(
  p_user_id uuid,
  p_full_name text,
  p_role text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_email text;
  v_app_metadata jsonb;
  v_profile_role text;
  v_rows integer;
BEGIN
  IF NOT private.is_super_admin_impl() THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;

  IF NOT public.phase0_rls_is_active() THEN
    RAISE EXCEPTION 'Role changes are paused until the Phase 0 RLS migration is deployed' USING ERRCODE = '55000';
  END IF;

  IF p_user_id IS NULL
     OR p_full_name IS NULL
     OR pg_catalog.length(pg_catalog.btrim(p_full_name)) NOT BETWEEN 1 AND 120
     OR p_role IS NULL
     OR p_role NOT IN ('owner', 'admin', 'staff') THEN
    RAISE EXCEPTION 'Invalid user profile input' USING ERRCODE = '22023';
  END IF;

  SELECT au.email, au.raw_app_meta_data, p.role
    INTO v_email, v_app_metadata, v_profile_role
    FROM auth.users AS au
    LEFT JOIN public.profiles AS p ON p.id = au.id
   WHERE au.id = p_user_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'User not found' USING ERRCODE = 'P0002';
  END IF;

  IF pg_catalog.lower(COALESCE(v_email, '')) = 'djabercheriet@gmail.com'
     OR v_app_metadata ->> 'role' = 'super_admin'
     OR v_profile_role = 'super_admin' THEN
    RAISE EXCEPTION 'Platform administrator identity is protected' USING ERRCODE = '42501';
  END IF;

  UPDATE public.profiles
     SET full_name = pg_catalog.btrim(p_full_name),
         role = p_role
   WHERE id = p_user_id
     AND is_active = true;

  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows = 0 THEN
    RAISE EXCEPTION 'Active profile not found' USING ERRCODE = 'P0002';
  END IF;

  UPDATE public.users
     SET full_name = pg_catalog.btrim(p_full_name),
         role = CASE WHEN p_role = 'staff' THEN 'staff' ELSE 'admin' END
   WHERE id = p_user_id;

  RETURN pg_catalog.jsonb_build_object(
    'success', true,
    'user_id', p_user_id,
    'role', p_role
  );
END;
$function$;

CREATE OR REPLACE FUNCTION private.platform_revoke_user_access_impl(p_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_email text;
  v_app_metadata jsonb;
  v_profile_role text;
  v_rows integer;
BEGIN
  IF NOT private.is_super_admin_impl() THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;

  IF NOT public.phase0_rls_is_active() THEN
    RAISE EXCEPTION 'Access revocation is paused until the Phase 0 RLS migration is deployed' USING ERRCODE = '55000';
  END IF;

  IF p_user_id IS NULL OR p_user_id = auth.uid() THEN
    RAISE EXCEPTION 'Invalid target user' USING ERRCODE = '42501';
  END IF;

  SELECT au.email, au.raw_app_meta_data, p.role
    INTO v_email, v_app_metadata, v_profile_role
    FROM auth.users AS au
    LEFT JOIN public.profiles AS p ON p.id = au.id
   WHERE au.id = p_user_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'User not found' USING ERRCODE = 'P0002';
  END IF;

  IF pg_catalog.lower(COALESCE(v_email, '')) = 'djabercheriet@gmail.com'
     OR v_app_metadata ->> 'role' = 'super_admin'
     OR v_profile_role = 'super_admin' THEN
    RAISE EXCEPTION 'Platform administrator identity is protected' USING ERRCODE = '42501';
  END IF;

  UPDATE public.profiles
     SET is_active = false,
         updated_at = pg_catalog.now()
   WHERE id = p_user_id;

  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows = 0 THEN
    RAISE EXCEPTION 'Profile not found' USING ERRCODE = 'P0002';
  END IF;

  RETURN pg_catalog.jsonb_build_object(
    'success', true,
    'user_id', p_user_id,
    'is_active', false,
    'message', 'InvoiceHub access revoked; Auth identity retained'
  );
END;
$function$;

CREATE OR REPLACE FUNCTION private.increment_usage_impl(
  p_subscription_id uuid,
  p_metric_name text,
  p_amount integer
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_company_id uuid;
  v_caller_role text := auth.jwt() ->> 'role';
BEGIN
  IF p_subscription_id IS NULL
     OR p_metric_name NOT IN ('invoices', 'customers', 'products', 'users')
     OR p_amount IS NULL
     OR p_amount < 1
     OR p_amount > 10000 THEN
    RAISE EXCEPTION 'Invalid usage increment' USING ERRCODE = '22023';
  END IF;

  IF v_caller_role = 'service_role' THEN
    NULL;
  ELSIF private.is_super_admin_impl() THEN
    NULL;
  ELSE
    IF auth.uid() IS NULL THEN
      RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
    END IF;

    SELECT s.company_id
      INTO v_company_id
      FROM public.subscriptions AS s
     WHERE s.id = p_subscription_id;

    IF v_company_id IS NULL
       OR v_company_id IS DISTINCT FROM private.get_my_company_id_impl() THEN
      RAISE EXCEPTION 'Subscription does not belong to the current tenant' USING ERRCODE = '42501';
    END IF;
  END IF;

  INSERT INTO public.subscription_usage (
    subscription_id, metric_name, current_usage, reset_date
  )
  VALUES (
    p_subscription_id, p_metric_name, p_amount,
    CURRENT_DATE + INTERVAL '1 month'
  )
  ON CONFLICT (subscription_id, metric_name)
  DO UPDATE SET
    current_usage = public.subscription_usage.current_usage + EXCLUDED.current_usage;
END;
$function$;

-- Existing two-argument legacy activation contract.
CREATE OR REPLACE FUNCTION private.activate_pos_license_v1_impl(
  p_license_key text,
  p_device_id text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_license record;
  v_activation_id uuid;
  v_normalized_key text;
BEGIN
  IF p_license_key IS NULL OR p_device_id IS NULL
     OR pg_catalog.length(pg_catalog.btrim(p_license_key)) = 0
     OR pg_catalog.length(pg_catalog.btrim(p_device_id)) = 0
     OR pg_catalog.length(p_device_id) > 256 THEN
    RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'licenseKey and deviceId are required');
  END IF;

  v_normalized_key := pg_catalog.upper(pg_catalog.btrim(p_license_key));

  SELECT *
    INTO v_license
    FROM public.licenses
   WHERE pg_catalog.upper(pg_catalog.btrim(license_key)) = v_normalized_key
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'Invalid license key');
  END IF;

  IF v_license.status <> 'active' THEN
    RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'License is ' || v_license.status);
  END IF;

  IF v_license.expiry_date IS NOT NULL AND v_license.expiry_date < pg_catalog.now() THEN
    UPDATE public.licenses
       SET status = 'expired'
     WHERE id = v_license.id;
    RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'License has expired');
  END IF;

  SELECT a.id
    INTO v_activation_id
    FROM public.activations AS a
   WHERE a.license_id = v_license.id
     AND a.device_id = p_device_id;

  IF v_activation_id IS NOT NULL THEN
    RETURN pg_catalog.jsonb_build_object(
      'success', true,
      'message', 'Device already activated',
      'expiry_date', v_license.expiry_date
    );
  END IF;

  IF COALESCE(v_license.used_devices, 0) >= COALESCE(v_license.max_devices, 1) THEN
    RETURN pg_catalog.jsonb_build_object(
      'success', false,
      'error', 'Maximum device limit reached (' || v_license.max_devices || ')'
    );
  END IF;

  -- The existing on_activation_changed trigger maintains used_devices.
  -- Do not also increment here (that would double-count each new activation).
  INSERT INTO public.activations (license_id, device_id)
  VALUES (v_license.id, p_device_id);

  RETURN pg_catalog.jsonb_build_object(
    'success', true,
    'message', 'License activated successfully',
    'expiry_date', v_license.expiry_date
  );
END;
$function$;

-- Existing three-argument MIZANE POS activation contract.
CREATE OR REPLACE FUNCTION private.activate_pos_license_v2_impl(
  p_license_key text,
  p_device_id text,
  p_device_name text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_license_id uuid;
  v_max_dev integer;
  v_curr_dev integer;
  v_is_lifetime boolean;
  v_expiry timestamptz;
  v_status text;
BEGIN
  IF p_license_key IS NULL OR p_device_id IS NULL
     OR pg_catalog.length(pg_catalog.btrim(p_license_key)) = 0
     OR pg_catalog.length(pg_catalog.btrim(p_device_id)) = 0
     OR pg_catalog.length(p_device_id) > 256 THEN
    RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'licenseKey and deviceId are required');
  END IF;

  SELECT l.id, l.max_devices, l.is_lifetime, l.expiry_date, l.status
    INTO v_license_id, v_max_dev, v_is_lifetime, v_expiry, v_status
    FROM public.licenses AS l
   WHERE l.license_key = p_license_key
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'Invalid license key');
  END IF;

  IF v_status <> 'active' THEN
    RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'License is ' || v_status);
  END IF;

  IF NOT COALESCE(v_is_lifetime, false)
     AND v_expiry IS NOT NULL
     AND v_expiry < pg_catalog.now() THEN
    UPDATE public.licenses SET status = 'expired' WHERE id = v_license_id;
    RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'License has expired');
  END IF;

  IF EXISTS (
    SELECT 1
      FROM public.activations AS a
     WHERE a.license_id = v_license_id
       AND a.device_id = p_device_id
  ) THEN
    UPDATE public.activations
       SET device_name = p_device_name,
           last_sync = pg_catalog.now()
     WHERE license_id = v_license_id
       AND device_id = p_device_id;

    RETURN pg_catalog.jsonb_build_object(
      'success', true,
      'is_lifetime', v_is_lifetime,
      'expiry_date', v_expiry,
      'message', 'Device already activated'
    );
  END IF;

  SELECT count(*)
    INTO v_curr_dev
    FROM public.activations AS a
   WHERE a.license_id = v_license_id;

  IF v_curr_dev >= COALESCE(v_max_dev, 1) THEN
    RETURN pg_catalog.jsonb_build_object(
      'success', false,
      'error', 'Maximum device limit reached (' || v_max_dev || ')'
    );
  END IF;

  INSERT INTO public.activations (license_id, device_id, device_name)
  VALUES (v_license_id, p_device_id, p_device_name);

  RETURN pg_catalog.jsonb_build_object(
    'success', true,
    'is_lifetime', v_is_lifetime,
    'expiry_date', v_expiry,
    'message', 'Activation successful'
  );
END;
$function$;

CREATE OR REPLACE FUNCTION private.allocate_pos_sync_cursors_impl(
  p_store_id text,
  p_count integer
)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_start_cursor bigint;
  v_store_company uuid;
  v_caller_role text := auth.jwt() ->> 'role';
BEGIN
  IF p_store_id IS NULL OR pg_catalog.length(pg_catalog.btrim(p_store_id)) = 0
     OR p_count IS NULL OR p_count > 10000 THEN
    RAISE EXCEPTION 'Invalid cursor allocation request' USING ERRCODE = '22023';
  END IF;

  -- POS sync servers use service_role. A signed-in dashboard caller may only
  -- allocate cursors for a store inside their own tenant. Anonymous callers
  -- cannot mutate sync cursors even if a store_id is guessed or leaked.
  IF v_caller_role IS DISTINCT FROM 'service_role' THEN
    IF auth.uid() IS NULL THEN
      RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
    END IF;

    SELECT s.company_id
      INTO v_store_company
      FROM public.pos_stores AS s
     WHERE s.store_id = p_store_id;

    IF v_store_company IS NULL
       OR v_store_company IS DISTINCT FROM private.get_my_company_id_impl() THEN
      RAISE EXCEPTION 'Store is not owned by the current tenant' USING ERRCODE = '42501';
    END IF;
  END IF;

  IF p_count <= 0 THEN
    SELECT s.last_cursor
      INTO v_start_cursor
      FROM public.pos_stores AS s
     WHERE s.store_id = p_store_id;
    RETURN COALESCE(v_start_cursor, 0);
  END IF;

  SELECT s.last_cursor
    INTO v_start_cursor
    FROM public.pos_stores AS s
   WHERE s.store_id = p_store_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Store % not found in pos_stores', p_store_id;
  END IF;

  UPDATE public.pos_stores
     SET last_cursor = last_cursor + p_count,
         updated_at = pg_catalog.now()
   WHERE store_id = p_store_id;

  RETURN v_start_cursor;
END;
$function$;

-- ---------------------------------------------------------------------------
-- C. Revoke the old permissive policy set and all direct anonymous access.
-- service_role is deliberately omitted from every table REVOKE below.
-- ---------------------------------------------------------------------------

DO $drop_phase0_policies$
DECLARE
  v_policy record;
BEGIN
  FOR v_policy IN
    SELECT schemaname, tablename, policyname
      FROM pg_catalog.pg_policies
     WHERE schemaname = 'public'
       AND tablename = ANY (ARRAY[
         'activations','activities','automation_logs','automation_rules',
         'categories','clients','companies','company_kpi_snapshots',
         'customers','expenses','invoice_items','invoices','licenses',
         'payments','platform_settings','pos_entities','pos_stores',
         'pos_sync_log','pos_telemetry','products','profiles',
         'purchase_order_items','purchase_orders','quote_items','quotes',
         'stock_movements','subscription_plans','subscription_usage',
         'subscriptions','suppliers','users'
       ])
  LOOP
    EXECUTE pg_catalog.format(
      'DROP POLICY IF EXISTS %I ON public.%I',
      v_policy.policyname,
      v_policy.tablename
    );
  END LOOP;
END;
$drop_phase0_policies$;

REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA public
  FROM PUBLIC, anon, authenticated;

GRANT USAGE ON SCHEMA public TO anon, authenticated;

-- Public website data and active pricing catalogue only.
GRANT SELECT ON public.platform_settings, public.subscription_plans TO anon, authenticated;

-- Authenticated tenant tables. RLS below restricts every row.
GRANT SELECT, INSERT, UPDATE, DELETE ON
  public.customers,
  public.invoices,
  public.invoice_items,
  public.products,
  public.categories,
  public.stock_movements,
  public.suppliers,
  public.purchase_orders,
  public.purchase_order_items,
  public.quotes,
  public.quote_items,
  public.expenses,
  public.clients,
  public.automation_rules
TO authenticated;

GRANT SELECT, INSERT ON public.activities, public.automation_logs TO authenticated;
GRANT SELECT, INSERT ON public.payments TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.subscriptions TO authenticated;
GRANT SELECT ON public.subscription_usage, public.company_kpi_snapshots TO authenticated;

-- Identity columns are immutable to API clients. Profile creation/role changes
-- are handled by trusted Auth triggers and the protected Platform Admin RPCs.
GRANT SELECT ON public.profiles, public.users TO authenticated;
GRANT UPDATE (full_name, avatar_url, updated_at) ON public.profiles TO authenticated;
GRANT UPDATE (full_name, avatar_url, updated_at) ON public.users TO authenticated;

-- Company settings can be edited only through explicitly permitted columns.
GRANT SELECT, INSERT ON public.companies TO authenticated;
GRANT UPDATE (
  name, email, phone, address, logo_url, currency, tax_rate, tax_id, website,
  bank_name, iban, swift_code, billing_email, preferences, domain, updated_at
) ON public.companies TO authenticated;

-- License metadata is read-only for company administrators. All writes and POS
-- device/telemetry access remain on the existing server-side service_role path.
GRANT SELECT ON public.licenses, public.activations TO authenticated;
GRANT INSERT, UPDATE, DELETE ON public.subscription_plans TO authenticated;

-- These POS tables intentionally have no anon/authenticated Data API grants.
-- Existing service_role table grants are retained and service_role continues
-- to BYPASSRLS. This preserves /api/license/* and /api/sync/* implementations.
-- (Do not add SERVICE_ROLE to the REVOKE statements above.)

-- ---------------------------------------------------------------------------
-- D. Canonical tenant policies.
-- ---------------------------------------------------------------------------

-- Companies: member reads, company-admin updates, platform-admin management.
CREATE POLICY companies_tenant_select
  ON public.companies FOR SELECT TO authenticated
  USING (
    id = public.get_my_company_id()
    OR user_id = (SELECT auth.uid())
    OR public.is_super_admin()
  );

CREATE POLICY companies_own_insert
  ON public.companies FOR INSERT TO authenticated
  WITH CHECK (
    user_id = (SELECT auth.uid())
    OR public.is_super_admin()
  );

CREATE POLICY companies_tenant_admin_update
  ON public.companies FOR UPDATE TO authenticated
  USING (
    (id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  )
  WITH CHECK (
    (id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY companies_platform_admin_delete
  ON public.companies FOR DELETE TO authenticated
  USING (public.is_super_admin());

-- Profiles and legacy users: read self/team; only safe self-edit columns.
CREATE POLICY profiles_tenant_select
  ON public.profiles FOR SELECT TO authenticated
  USING (
    id = (SELECT auth.uid())
    OR company_id = public.get_my_company_id()
    OR public.is_super_admin()
  );

CREATE POLICY profiles_self_update
  ON public.profiles FOR UPDATE TO authenticated
  USING (id = (SELECT auth.uid()) AND is_active = true)
  WITH CHECK (id = (SELECT auth.uid()) AND is_active = true);

CREATE POLICY users_tenant_select
  ON public.users FOR SELECT TO authenticated
  USING (
    id = (SELECT auth.uid())
    OR company_id = public.get_my_company_id()
    OR public.is_super_admin()
  );

CREATE POLICY users_self_update
  ON public.users FOR UPDATE TO authenticated
  USING (id = (SELECT auth.uid()) AND public.get_my_company_id() IS NOT NULL)
  WITH CHECK (id = (SELECT auth.uid()) AND public.get_my_company_id() IS NOT NULL);

-- Customers: tenants see their own records; portal accounts see linked customers.
CREATE POLICY customers_tenant_select
  ON public.customers FOR SELECT TO authenticated
  USING (
    company_id = public.get_my_company_id()
    OR auth_user_id = (SELECT auth.uid())
    OR public.is_super_admin()
  );

CREATE POLICY customers_tenant_insert
  ON public.customers FOR INSERT TO authenticated
  WITH CHECK (
    company_id = public.get_my_company_id()
    OR public.is_super_admin()
  );

CREATE POLICY customers_tenant_update
  ON public.customers FOR UPDATE TO authenticated
  USING (
    company_id = public.get_my_company_id()
    OR public.is_super_admin()
  )
  WITH CHECK (
    company_id = public.get_my_company_id()
    OR public.is_super_admin()
  );

CREATE POLICY customers_tenant_admin_delete
  ON public.customers FOR DELETE TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

-- Invoices: public access is token-only through get_public_invoice_by_token().
CREATE POLICY invoices_tenant_select
  ON public.invoices FOR SELECT TO authenticated
  USING (
    company_id = public.get_my_company_id()
    OR customer_id IN (
      SELECT c.id
        FROM public.customers AS c
       WHERE c.auth_user_id = (SELECT auth.uid())
    )
    OR public.is_super_admin()
  );

CREATE POLICY invoices_tenant_insert
  ON public.invoices FOR INSERT TO authenticated
  WITH CHECK (
    (
      company_id = public.get_my_company_id()
      AND (created_by IS NULL OR created_by = (SELECT auth.uid()))
      AND (
        customer_id IS NULL
        OR EXISTS (
          SELECT 1 FROM public.customers AS c
           WHERE c.id = invoices.customer_id
             AND c.company_id = invoices.company_id
        )
      )
    )
    OR public.is_super_admin()
  );

CREATE POLICY invoices_tenant_update
  ON public.invoices FOR UPDATE TO authenticated
  USING (
    company_id = public.get_my_company_id()
    OR public.is_super_admin()
  )
  WITH CHECK (
    (
      company_id = public.get_my_company_id()
      AND (
        customer_id IS NULL
        OR EXISTS (
          SELECT 1 FROM public.customers AS c
           WHERE c.id = invoices.customer_id
             AND c.company_id = invoices.company_id
        )
      )
    )
    OR public.is_super_admin()
  );

CREATE POLICY invoices_tenant_admin_delete
  ON public.invoices FOR DELETE TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

-- Invoice lines inherit access from the parent invoice, never from a caller-
-- supplied company_id alone. Customer portal accounts can read their own lines.
CREATE POLICY invoice_items_tenant_select
  ON public.invoice_items FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1
        FROM public.invoices AS i
       WHERE i.id = invoice_items.invoice_id
         AND (
           i.company_id = public.get_my_company_id()
           OR i.customer_id IN (
             SELECT c.id FROM public.customers AS c
              WHERE c.auth_user_id = (SELECT auth.uid())
           )
           OR public.is_super_admin()
         )
    )
  );

CREATE POLICY invoice_items_tenant_insert
  ON public.invoice_items FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1
        FROM public.invoices AS i
       WHERE i.id = invoice_items.invoice_id
         AND (
           i.company_id = public.get_my_company_id()
           OR public.is_super_admin()
         )
         AND (
           invoice_items.company_id IS NULL
           OR invoice_items.company_id = i.company_id
         )
    )
    AND (
      invoice_items.product_id IS NULL
      OR EXISTS (
        SELECT 1 FROM public.products AS p
         WHERE p.id = invoice_items.product_id
           AND (
             p.company_id = public.get_my_company_id()
             OR public.is_super_admin()
           )
      )
    )
  );

CREATE POLICY invoice_items_tenant_update
  ON public.invoice_items FOR UPDATE TO authenticated
  USING (
    EXISTS (
      SELECT 1
        FROM public.invoices AS i
       WHERE i.id = invoice_items.invoice_id
         AND (
           i.company_id = public.get_my_company_id()
           OR public.is_super_admin()
         )
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1
        FROM public.invoices AS i
       WHERE i.id = invoice_items.invoice_id
         AND (
           i.company_id = public.get_my_company_id()
           OR public.is_super_admin()
         )
         AND (
           invoice_items.company_id IS NULL
           OR invoice_items.company_id = i.company_id
         )
    )
    AND (
      invoice_items.product_id IS NULL
      OR EXISTS (
        SELECT 1 FROM public.products AS p
         WHERE p.id = invoice_items.product_id
           AND (
             p.company_id = public.get_my_company_id()
             OR public.is_super_admin()
           )
      )
    )
  );

CREATE POLICY invoice_items_tenant_admin_delete
  ON public.invoice_items FOR DELETE TO authenticated
  USING (
    EXISTS (
      SELECT 1
        FROM public.invoices AS i
       WHERE i.id = invoice_items.invoice_id
         AND (
           (i.company_id = public.get_my_company_id() AND public.is_my_company_admin())
           OR public.is_super_admin()
         )
    )
  );

-- Inventory catalog.
CREATE POLICY products_tenant_select
  ON public.products FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY products_tenant_insert
  ON public.products FOR INSERT TO authenticated
  WITH CHECK (
    company_id = public.get_my_company_id()
    AND (
      category_id IS NULL OR EXISTS (
        SELECT 1 FROM public.categories c
         WHERE c.id = products.category_id
           AND c.company_id = products.company_id
      )
    )
    AND (
      supplier_id IS NULL OR EXISTS (
        SELECT 1 FROM public.suppliers s
         WHERE s.id = products.supplier_id
           AND s.company_id = products.company_id
      )
    )
    OR public.is_super_admin()
  );

CREATE POLICY products_tenant_update
  ON public.products FOR UPDATE TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin())
  WITH CHECK (
    (
      company_id = public.get_my_company_id()
      AND (
        category_id IS NULL OR EXISTS (
          SELECT 1 FROM public.categories c
           WHERE c.id = products.category_id
             AND c.company_id = products.company_id
        )
      )
      AND (
        supplier_id IS NULL OR EXISTS (
          SELECT 1 FROM public.suppliers s
           WHERE s.id = products.supplier_id
             AND s.company_id = products.company_id
        )
      )
    )
    OR public.is_super_admin()
  );

CREATE POLICY products_tenant_admin_delete
  ON public.products FOR DELETE TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY categories_tenant_select
  ON public.categories FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY categories_tenant_insert
  ON public.categories FOR INSERT TO authenticated
  WITH CHECK (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY categories_tenant_update
  ON public.categories FOR UPDATE TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin())
  WITH CHECK (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY categories_tenant_admin_delete
  ON public.categories FOR DELETE TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY stock_movements_tenant_select
  ON public.stock_movements FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY stock_movements_tenant_insert
  ON public.stock_movements FOR INSERT TO authenticated
  WITH CHECK (
    (
      company_id = public.get_my_company_id()
      AND (
        product_id IS NULL OR EXISTS (
          SELECT 1 FROM public.products p
           WHERE p.id = stock_movements.product_id
             AND p.company_id = stock_movements.company_id
        )
      )
      AND (
        invoice_id IS NULL OR EXISTS (
          SELECT 1 FROM public.invoices i
           WHERE i.id = stock_movements.invoice_id
             AND i.company_id = stock_movements.company_id
        )
      )
    )
    OR public.is_super_admin()
  );

CREATE POLICY stock_movements_tenant_admin_update
  ON public.stock_movements FOR UPDATE TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  )
  WITH CHECK (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY stock_movements_tenant_admin_delete
  ON public.stock_movements FOR DELETE TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

-- Suppliers and purchase orders.
CREATE POLICY suppliers_tenant_select
  ON public.suppliers FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY suppliers_tenant_insert
  ON public.suppliers FOR INSERT TO authenticated
  WITH CHECK (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY suppliers_tenant_update
  ON public.suppliers FOR UPDATE TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin())
  WITH CHECK (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY suppliers_tenant_admin_delete
  ON public.suppliers FOR DELETE TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY purchase_orders_tenant_select
  ON public.purchase_orders FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY purchase_orders_tenant_insert
  ON public.purchase_orders FOR INSERT TO authenticated
  WITH CHECK (
    company_id = public.get_my_company_id()
    AND (
      supplier_id IS NULL OR EXISTS (
        SELECT 1 FROM public.suppliers s
         WHERE s.id = purchase_orders.supplier_id
           AND s.company_id = purchase_orders.company_id
      )
    )
    OR public.is_super_admin()
  );

CREATE POLICY purchase_orders_tenant_update
  ON public.purchase_orders FOR UPDATE TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin())
  WITH CHECK (
    (
      company_id = public.get_my_company_id()
      AND (
        supplier_id IS NULL OR EXISTS (
          SELECT 1 FROM public.suppliers s
           WHERE s.id = purchase_orders.supplier_id
             AND s.company_id = purchase_orders.company_id
        )
      )
    )
    OR public.is_super_admin()
  );

CREATE POLICY purchase_orders_tenant_admin_delete
  ON public.purchase_orders FOR DELETE TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY purchase_order_items_tenant_select
  ON public.purchase_order_items FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.purchase_orders po
       WHERE po.id = purchase_order_items.purchase_order_id
         AND (
           po.company_id = public.get_my_company_id()
           OR public.is_super_admin()
         )
    )
  );

CREATE POLICY purchase_order_items_tenant_insert
  ON public.purchase_order_items FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.purchase_orders po
       WHERE po.id = purchase_order_items.purchase_order_id
         AND (
           po.company_id = public.get_my_company_id()
           OR public.is_super_admin()
         )
         AND (
           purchase_order_items.product_id IS NULL OR EXISTS (
             SELECT 1 FROM public.products p
              WHERE p.id = purchase_order_items.product_id
                AND p.company_id = po.company_id
           )
         )
    )
  );

CREATE POLICY purchase_order_items_tenant_update
  ON public.purchase_order_items FOR UPDATE TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.purchase_orders po
       WHERE po.id = purchase_order_items.purchase_order_id
         AND (
           po.company_id = public.get_my_company_id()
           OR public.is_super_admin()
         )
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.purchase_orders po
       WHERE po.id = purchase_order_items.purchase_order_id
         AND (
           po.company_id = public.get_my_company_id()
           OR public.is_super_admin()
         )
         AND (
           purchase_order_items.product_id IS NULL OR EXISTS (
             SELECT 1 FROM public.products p
              WHERE p.id = purchase_order_items.product_id
                AND p.company_id = po.company_id
           )
         )
    )
  );

CREATE POLICY purchase_order_items_tenant_admin_delete
  ON public.purchase_order_items FOR DELETE TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.purchase_orders po
       WHERE po.id = purchase_order_items.purchase_order_id
         AND (
           (po.company_id = public.get_my_company_id() AND public.is_my_company_admin())
           OR public.is_super_admin()
         )
    )
  );

-- Quotes and quote lines.
CREATE POLICY quotes_tenant_select
  ON public.quotes FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY quotes_tenant_insert
  ON public.quotes FOR INSERT TO authenticated
  WITH CHECK (
    company_id = public.get_my_company_id()
    AND (
      customer_id IS NULL OR EXISTS (
        SELECT 1 FROM public.customers c
         WHERE c.id = quotes.customer_id
           AND c.company_id = quotes.company_id
      )
    )
    OR public.is_super_admin()
  );

CREATE POLICY quotes_tenant_update
  ON public.quotes FOR UPDATE TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin())
  WITH CHECK (
    (
      company_id = public.get_my_company_id()
      AND (
        customer_id IS NULL OR EXISTS (
          SELECT 1 FROM public.customers c
           WHERE c.id = quotes.customer_id
             AND c.company_id = quotes.company_id
        )
      )
    )
    OR public.is_super_admin()
  );

CREATE POLICY quotes_tenant_admin_delete
  ON public.quotes FOR DELETE TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY quote_items_tenant_select
  ON public.quote_items FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.quotes q
       WHERE q.id = quote_items.quote_id
         AND (
           q.company_id = public.get_my_company_id()
           OR public.is_super_admin()
         )
    )
  );

CREATE POLICY quote_items_tenant_insert
  ON public.quote_items FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.quotes q
       WHERE q.id = quote_items.quote_id
         AND (
           q.company_id = public.get_my_company_id()
           OR public.is_super_admin()
         )
         AND (
           quote_items.product_id IS NULL OR EXISTS (
             SELECT 1 FROM public.products p
              WHERE p.id = quote_items.product_id
                AND p.company_id = q.company_id
           )
         )
    )
  );

CREATE POLICY quote_items_tenant_update
  ON public.quote_items FOR UPDATE TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.quotes q
       WHERE q.id = quote_items.quote_id
         AND (
           q.company_id = public.get_my_company_id()
           OR public.is_super_admin()
         )
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.quotes q
       WHERE q.id = quote_items.quote_id
         AND (
           q.company_id = public.get_my_company_id()
           OR public.is_super_admin()
         )
         AND (
           quote_items.product_id IS NULL OR EXISTS (
             SELECT 1 FROM public.products p
              WHERE p.id = quote_items.product_id
                AND p.company_id = q.company_id
           )
         )
    )
  );

CREATE POLICY quote_items_tenant_admin_delete
  ON public.quote_items FOR DELETE TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.quotes q
       WHERE q.id = quote_items.quote_id
         AND (
           (q.company_id = public.get_my_company_id() AND public.is_my_company_admin())
           OR public.is_super_admin()
         )
    )
  );

-- Finance and payment records.
CREATE POLICY expenses_tenant_select
  ON public.expenses FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY expenses_tenant_insert
  ON public.expenses FOR INSERT TO authenticated
  WITH CHECK (
    (
      company_id = public.get_my_company_id()
      AND (created_by IS NULL OR created_by = (SELECT auth.uid()))
    )
    OR public.is_super_admin()
  );

CREATE POLICY expenses_tenant_update
  ON public.expenses FOR UPDATE TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin())
  WITH CHECK (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY expenses_tenant_admin_delete
  ON public.expenses FOR DELETE TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY payments_tenant_select
  ON public.payments FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY payments_tenant_insert
  ON public.payments FOR INSERT TO authenticated
  WITH CHECK (
    (
      company_id = public.get_my_company_id()
      AND EXISTS (
        SELECT 1 FROM public.invoices i
         WHERE i.id = payments.invoice_id
           AND i.company_id = payments.company_id
      )
      AND (
        customer_id IS NULL OR EXISTS (
          SELECT 1 FROM public.customers c
           WHERE c.id = payments.customer_id
             AND c.company_id = payments.company_id
        )
      )
      AND (created_by IS NULL OR created_by = (SELECT auth.uid()))
    )
    OR public.is_super_admin()
  );

-- Tenant activity and analytics snapshots are append/read only.
CREATE POLICY activities_tenant_select
  ON public.activities FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY activities_tenant_insert
  ON public.activities FOR INSERT TO authenticated
  WITH CHECK (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY company_kpi_snapshots_tenant_select
  ON public.company_kpi_snapshots FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

-- Client CRM.
CREATE POLICY clients_tenant_select
  ON public.clients FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY clients_tenant_insert
  ON public.clients FOR INSERT TO authenticated
  WITH CHECK (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY clients_tenant_update
  ON public.clients FOR UPDATE TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin())
  WITH CHECK (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY clients_tenant_admin_delete
  ON public.clients FOR DELETE TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

-- Automation: company members read logs; admins manage rules and append logs.
CREATE POLICY automation_rules_tenant_select
  ON public.automation_rules FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY automation_rules_tenant_admin_insert
  ON public.automation_rules FOR INSERT TO authenticated
  WITH CHECK (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY automation_rules_tenant_admin_update
  ON public.automation_rules FOR UPDATE TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  )
  WITH CHECK (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY automation_rules_tenant_admin_delete
  ON public.automation_rules FOR DELETE TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY automation_logs_tenant_select
  ON public.automation_logs FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY automation_logs_tenant_insert
  ON public.automation_logs FOR INSERT TO authenticated
  WITH CHECK (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

-- Subscription data and platform catalog.
CREATE POLICY subscription_plans_public_active_select
  ON public.subscription_plans FOR SELECT TO anon, authenticated
  USING (is_active = true OR public.is_super_admin());

CREATE POLICY subscription_plans_platform_admin_insert
  ON public.subscription_plans FOR INSERT TO authenticated
  WITH CHECK (public.is_super_admin());

CREATE POLICY subscription_plans_platform_admin_update
  ON public.subscription_plans FOR UPDATE TO authenticated
  USING (public.is_super_admin())
  WITH CHECK (public.is_super_admin());

CREATE POLICY subscription_plans_platform_admin_delete
  ON public.subscription_plans FOR DELETE TO authenticated
  USING (public.is_super_admin());

CREATE POLICY subscriptions_tenant_select
  ON public.subscriptions FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY subscriptions_tenant_admin_insert
  ON public.subscriptions FOR INSERT TO authenticated
  WITH CHECK (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY subscriptions_tenant_admin_update
  ON public.subscriptions FOR UPDATE TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  )
  WITH CHECK (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY subscription_usage_tenant_select
  ON public.subscription_usage FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1
        FROM public.subscriptions AS s
       WHERE s.id = subscription_usage.subscription_id
         AND (
           s.company_id = public.get_my_company_id()
           OR public.is_super_admin()
         )
    )
  );

CREATE POLICY platform_settings_public_select
  ON public.platform_settings FOR SELECT TO anon, authenticated
  USING (true);

CREATE POLICY platform_settings_platform_admin_insert
  ON public.platform_settings FOR INSERT TO authenticated
  WITH CHECK (public.is_super_admin());

CREATE POLICY platform_settings_platform_admin_update
  ON public.platform_settings FOR UPDATE TO authenticated
  USING (public.is_super_admin())
  WITH CHECK (public.is_super_admin());

CREATE POLICY platform_settings_platform_admin_delete
  ON public.platform_settings FOR DELETE TO authenticated
  USING (public.is_super_admin());

-- License metadata is readable only by company administrators. No direct
-- authenticated writes; all key creation/revocation uses the existing server
-- API and service_role. POS activation/sync functions keep their contracts.
CREATE POLICY licenses_company_admin_select
  ON public.licenses FOR SELECT TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY activations_company_admin_select
  ON public.activations FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1
        FROM public.licenses AS l
       WHERE l.id = activations.license_id
         AND (
           (l.company_id = public.get_my_company_id() AND public.is_my_company_admin())
           OR public.is_super_admin()
         )
    )
  );

-- POS sync and telemetry are exclusively backend-mediated. The app's license
-- and sync HTTP routes use service_role; all existing service_role table grants
-- and BYPASSRLS are preserved.
CREATE POLICY pos_entities_service_role_all
  ON public.pos_entities FOR ALL TO service_role
  USING (true) WITH CHECK (true);

CREATE POLICY pos_stores_service_role_all
  ON public.pos_stores FOR ALL TO service_role
  USING (true) WITH CHECK (true);

CREATE POLICY pos_sync_log_service_role_all
  ON public.pos_sync_log FOR ALL TO service_role
  USING (true) WITH CHECK (true);

CREATE POLICY pos_telemetry_service_role_all
  ON public.pos_telemetry FOR ALL TO service_role
  USING (true) WITH CHECK (true);

-- ---------------------------------------------------------------------------
-- E. Enable RLS on all exposed application tables.
-- ---------------------------------------------------------------------------

ALTER TABLE public.activations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.activities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.automation_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.automation_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.clients ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.companies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.company_kpi_snapshots ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.expenses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoice_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.licenses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pos_entities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pos_stores ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pos_sync_log ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pos_telemetry ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.products ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.purchase_order_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.purchase_orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quote_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quotes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.stock_movements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.subscription_plans ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.subscription_usage ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.subscriptions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.suppliers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;

-- ---------------------------------------------------------------------------
-- F. Stable public wrappers. These keep the existing RPC names/contracts while
--    moving privileged execution into the private, non-Data-API schema.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_public_invoice_by_token(p_token uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT private.get_public_invoice_by_token_impl(p_token);
$function$;

CREATE OR REPLACE FUNCTION public.mark_public_invoice_viewed_by_token(p_token uuid)
RETURNS jsonb
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT private.mark_public_invoice_viewed_by_token_impl(p_token);
$function$;

CREATE OR REPLACE FUNCTION public.platform_users_directory()
RETURNS TABLE (
  id uuid,
  full_name text,
  role text,
  company_id uuid,
  created_at timestamptz,
  email text,
  company_name text,
  is_active boolean
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT * FROM private.platform_users_directory_impl();
$function$;

CREATE OR REPLACE FUNCTION public.platform_update_user_profile(
  p_user_id uuid,
  p_full_name text,
  p_role text
)
RETURNS jsonb
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT private.platform_update_user_profile_impl(p_user_id, p_full_name, p_role);
$function$;

CREATE OR REPLACE FUNCTION public.platform_revoke_user_access(p_user_id uuid)
RETURNS jsonb
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT private.platform_revoke_user_access_impl(p_user_id);
$function$;

CREATE OR REPLACE FUNCTION public.phase0_rls_is_active()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT
    NOT pg_catalog.has_table_privilege('anon', 'public.invoices', 'SELECT')
    AND EXISTS (
      SELECT 1
        FROM pg_catalog.pg_policies AS p
       WHERE p.schemaname = 'public'
         AND p.tablename = 'invoices'
         AND p.policyname = 'invoices_tenant_select'
    )
    AND EXISTS (
      SELECT 1
        FROM pg_catalog.pg_class AS c
        JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
       WHERE n.nspname = 'public'
         AND c.relname = 'invoices'
         AND c.relrowsecurity = true
    );
$function$;

CREATE OR REPLACE FUNCTION public.increment_usage(
  p_subscription_id uuid,
  p_metric_name text,
  p_amount integer DEFAULT 1
)
RETURNS void
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT private.increment_usage_impl(p_subscription_id, p_metric_name, p_amount);
$function$;

-- Exact legacy licensing function overloads preserved.
CREATE OR REPLACE FUNCTION public.activate_pos_license(
  p_license_key text,
  p_device_id text
)
RETURNS jsonb
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT private.activate_pos_license_v1_impl(p_license_key, p_device_id);
$function$;

CREATE OR REPLACE FUNCTION public.activate_pos_license(
  p_license_key text,
  p_device_id text,
  p_device_name text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT private.activate_pos_license_v2_impl(p_license_key, p_device_id, p_device_name);
$function$;

CREATE OR REPLACE FUNCTION public.allocate_pos_sync_cursors(
  p_store_id text,
  p_count integer
)
RETURNS bigint
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT private.allocate_pos_sync_cursors_impl(p_store_id, p_count);
$function$;

-- ---------------------------------------------------------------------------
-- G. Privilege allowlists for private implementations and public RPC wrappers.
-- Explicitly revoke from PUBLIC AND anon; Supabase grants EXECUTE directly to
-- anon/authenticated by default, so REVOKE FROM PUBLIC alone is insufficient.
-- ---------------------------------------------------------------------------

REVOKE ALL ON FUNCTION private.is_super_admin_impl() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION private.get_my_company_id_impl() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION private.is_my_company_admin_impl() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION private.get_public_invoice_by_token_impl(uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION private.mark_public_invoice_viewed_by_token_impl(uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION private.platform_users_directory_impl() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION private.platform_update_user_profile_impl(uuid, text, text) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION private.platform_revoke_user_access_impl(uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION private.increment_usage_impl(uuid, text, integer) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION private.activate_pos_license_v1_impl(text, text) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION private.activate_pos_license_v2_impl(text, text, text) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION private.allocate_pos_sync_cursors_impl(text, integer) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION private.is_super_admin_impl() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.get_my_company_id_impl() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.is_my_company_admin_impl() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.get_public_invoice_by_token_impl(uuid) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.mark_public_invoice_viewed_by_token_impl(uuid) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.platform_users_directory_impl() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.platform_update_user_profile_impl(uuid, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.platform_revoke_user_access_impl(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.increment_usage_impl(uuid, text, integer) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.activate_pos_license_v1_impl(text, text) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.activate_pos_license_v2_impl(text, text, text) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.allocate_pos_sync_cursors_impl(text, integer) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.is_super_admin() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.get_my_company_id() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.is_my_company_admin() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.get_public_invoice_by_token(uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.mark_public_invoice_viewed_by_token(uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.platform_users_directory() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.platform_update_user_profile(uuid, text, text) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.platform_revoke_user_access(uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.phase0_rls_is_active() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.increment_usage(uuid, text, integer) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.activate_pos_license(text, text) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.activate_pos_license(text, text, text) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.allocate_pos_sync_cursors(text, integer) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION public.is_super_admin() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_my_company_id() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_my_company_admin() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_public_invoice_by_token(uuid) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.mark_public_invoice_viewed_by_token(uuid) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.platform_users_directory() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.platform_update_user_profile(uuid, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.platform_revoke_user_access(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.phase0_rls_is_active() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.increment_usage(uuid, text, integer) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.activate_pos_license(text, text) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.activate_pos_license(text, text, text) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.allocate_pos_sync_cursors(text, integer) TO authenticated, service_role;

-- Trigger-only functions are not RPC endpoints.
CREATE OR REPLACE FUNCTION public.update_updated_at_column()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
BEGIN
  NEW.updated_at := pg_catalog.now();
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.update_updated_at_column() FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  new_company_id uuid;
  metadata jsonb;
BEGIN
  metadata := COALESCE(NEW.raw_user_meta_data, '{}'::jsonb);

  -- Portal registrations omit company_name and are linked by the separate
  -- handle_new_portal_user trigger. Only business registration provisions a tenant.
  IF NOT (metadata ? 'company_name') THEN
    RETURN NEW;
  END IF;

  INSERT INTO public.companies (user_id, name, email)
  VALUES (
    NEW.id,
    COALESCE(NULLIF(pg_catalog.btrim(metadata ->> 'company_name'), ''), 'My Company'),
    NEW.email
  )
  RETURNING id INTO new_company_id;

  INSERT INTO public.profiles (id, company_id, full_name, role)
  VALUES (
    NEW.id,
    new_company_id,
    COALESCE(NULLIF(pg_catalog.btrim(metadata ->> 'full_name'), ''), ''),
    'owner'
  )
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.users (id, company_id, email, full_name, role)
  VALUES (
    NEW.id,
    new_company_id,
    NEW.email,
    COALESCE(NULLIF(pg_catalog.btrim(metadata ->> 'full_name'), ''), ''),
    'admin'
  )
  ON CONFLICT (id) DO NOTHING;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.handle_new_portal_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  UPDATE public.customers
     SET auth_user_id = NEW.id
   WHERE email = NEW.email
     AND auth_user_id IS NULL;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_license_device_count()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF TG_OP = 'INSERT' THEN
    UPDATE public.licenses
       SET used_devices = used_devices + 1,
           updated_at = pg_catalog.now()
     WHERE id = NEW.license_id;
  ELSIF TG_OP = 'DELETE' THEN
    UPDATE public.licenses
       SET used_devices = GREATEST(0, used_devices - 1),
           updated_at = pg_catalog.now()
     WHERE id = OLD.license_id;
  END IF;

  RETURN NULL;
END;
$function$;

REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.handle_new_portal_user() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.update_license_device_count() FROM PUBLIC, anon, authenticated, service_role;

-- Keep the existing trigger names, timing, events and target tables intact.
-- Re-assert them idempotently in case a prior setup omitted either trigger.
DROP TRIGGER IF EXISTS on_auth_user_created_workspace ON auth.users;
CREATE TRIGGER on_auth_user_created_workspace
AFTER INSERT ON auth.users
FOR EACH ROW
EXECUTE FUNCTION public.handle_new_user();

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
AFTER INSERT ON auth.users
FOR EACH ROW
EXECUTE FUNCTION public.handle_new_portal_user();

DROP TRIGGER IF EXISTS on_activation_changed ON public.activations;
CREATE TRIGGER on_activation_changed
AFTER INSERT OR DELETE ON public.activations
FOR EACH ROW
EXECUTE FUNCTION public.update_license_device_count();

-- ---------------------------------------------------------------------------
-- H. Default privileges: future public objects are opt-in for API exposure.
-- Keep service_role default privileges intact for existing backend services.
-- ---------------------------------------------------------------------------

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  REVOKE ALL ON TABLES FROM anon, authenticated;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC, anon, authenticated;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA private
  REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC, anon, authenticated;

COMMIT;
