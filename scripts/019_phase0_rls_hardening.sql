-- Phase 0B: Unified tenant isolation and privilege hardening.
--
-- IMPORTANT DEPLOYMENT ORDER:
-- 1. Deploy the Phase 0 application code that reads public invoices through
--    get_public_invoice_by_token(), records views through its RPC, and manages
--    Platform Admin users through platform_* RPCs.
-- 2. Confirm that code is deployed to Production.
-- 3. Only then apply this migration to the shared Production database.
--
-- This script is intentionally NOT applied by the current development pass:
-- the Production app must be updated first, otherwise its old public invoice
-- query and direct Admin Users role updates will stop working.
--
-- License generation, activation, validation, signing functions, key material,
-- request contracts, response payloads, and endpoint paths are not modified.

BEGIN;

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS is_active boolean NOT NULL DEFAULT true;

-- ---------------------------------------------------------------------------
-- 1. Trusted helpers. Never trust user_metadata for authorization.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.is_super_admin()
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

CREATE OR REPLACE FUNCTION public.get_my_company_id()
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
  SELECT p.company_id, p.is_active
    INTO v_company_id, v_is_active
    FROM public.profiles AS p
   WHERE p.id = auth.uid()
   LIMIT 1;

  IF FOUND THEN
    IF COALESCE(v_is_active, false) THEN
      RETURN v_company_id;
    END IF;
    RETURN NULL;
  END IF;

  SELECT u.company_id
    INTO v_company_id
    FROM public.users AS u
   WHERE u.id = auth.uid()
   LIMIT 1;

  RETURN v_company_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.is_my_company_admin()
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

REVOKE ALL ON FUNCTION public.is_super_admin() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_my_company_id() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.is_my_company_admin() FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.is_super_admin() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_my_company_id() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_my_company_admin() TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. Remove legacy permissive policies before creating the canonical policy set.
-- ---------------------------------------------------------------------------

DO $drop_old_policies$
DECLARE
  v_policy record;
BEGIN
  FOR v_policy IN
    SELECT schemaname, tablename, policyname
      FROM pg_policies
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
$drop_old_policies$;

-- ---------------------------------------------------------------------------
-- 3. Revoke broad API grants, then grant only the table/column operations used
--    by the application. RLS below provides the row-level boundary.
-- ---------------------------------------------------------------------------

REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA public
  FROM PUBLIC, anon, authenticated;

GRANT USAGE ON SCHEMA public TO anon, authenticated;

-- Workspace and business data
GRANT SELECT, INSERT ON public.companies TO authenticated;
GRANT UPDATE (
  name, email, phone, address, logo_url, currency, tax_rate, tax_id, website,
  bank_name, iban, swift_code, billing_email, preferences, domain, updated_at
) ON public.companies TO authenticated;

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

GRANT SELECT, INSERT ON
  public.activities,
  public.automation_logs,
  public.payments
TO authenticated;

GRANT SELECT, INSERT, UPDATE ON public.subscriptions TO authenticated;
GRANT SELECT ON public.subscription_usage, public.company_kpi_snapshots TO authenticated;

-- Identity tables: self-service edits only; privileged columns are not client-writable.
REVOKE UPDATE ON public.profiles, public.users FROM PUBLIC, anon, authenticated;
REVOKE UPDATE (
  id, company_id, full_name, role, avatar_url, created_at, updated_at, is_active
) ON public.profiles FROM PUBLIC, anon, authenticated;
REVOKE UPDATE (
  id, company_id, email, full_name, role, avatar_url, created_at, updated_at
) ON public.users FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.profiles, public.users TO authenticated;
GRANT UPDATE (full_name, avatar_url, updated_at) ON public.profiles TO authenticated;
GRANT UPDATE (full_name, avatar_url, updated_at) ON public.users TO authenticated;

-- Publicly readable catalogs/configuration; all mutations remain RLS-protected.
GRANT SELECT ON public.subscription_plans, public.platform_settings TO anon, authenticated;
GRANT INSERT, UPDATE, DELETE ON public.subscription_plans, public.platform_settings TO authenticated;

-- Licensing metadata is read-only to authenticated company admins. All
-- generation/revocation/activation/signing writes remain server-side.
GRANT SELECT ON public.licenses, public.activations TO authenticated;

-- POS synchronization/telemetry tables are backend-only.
-- Existing service_role grants are not revoked above.

-- ---------------------------------------------------------------------------
-- 4. Enable RLS across every public application table.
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
-- 4. Business workspace bootstrap on business sign-up.
-- The Auth trigger only creates a tenant for registrations whose user metadata
-- explicitly contains company_name. Portal customers do not send that field.
-- ---------------------------------------------------------------------------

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
    CASE
      WHEN pg_catalog.lower(COALESCE(NEW.email, '')) = 'djabercheriet@gmail.com'
        THEN 'super_admin'
      ELSE 'owner'
    END
  )
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.users (id, company_id, email, full_name, role)
  VALUES (
    NEW.id,
    new_company_id,
    NEW.email,
    COALESCE(NULLIF(pg_catalog.btrim(metadata ->> 'full_name'), ''), ''),
    CASE
      WHEN pg_catalog.lower(COALESCE(NEW.email, '')) = 'djabercheriet@gmail.com'
        THEN 'super_admin'
      ELSE 'admin'
    END
  )
  ON CONFLICT (id) DO NOTHING;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS on_auth_user_created_workspace ON auth.users;

CREATE TRIGGER on_auth_user_created_workspace
AFTER INSERT ON auth.users
FOR EACH ROW
EXECUTE FUNCTION public.handle_new_user();

REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC;

-- ---------------------------------------------------------------------------
-- 5. Platform identity and tenant membership.
-- ---------------------------------------------------------------------------

CREATE POLICY companies_tenant_select
  ON public.companies FOR SELECT TO authenticated
  USING (id = public.get_my_company_id() OR public.is_super_admin());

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

CREATE POLICY companies_platform_admin_all
  ON public.companies FOR ALL TO authenticated
  USING (public.is_super_admin())
  WITH CHECK (public.is_super_admin());

CREATE POLICY profiles_tenant_select
  ON public.profiles FOR SELECT TO authenticated
  USING (
    id = (SELECT auth.uid())
    OR company_id = public.get_my_company_id()
    OR public.is_super_admin()
  );

CREATE POLICY profiles_self_update
  ON public.profiles FOR UPDATE TO authenticated
  USING (id = (SELECT auth.uid()))
  WITH CHECK (id = (SELECT auth.uid()));

CREATE POLICY users_tenant_select
  ON public.users FOR SELECT TO authenticated
  USING (
    id = (SELECT auth.uid())
    OR company_id = public.get_my_company_id()
    OR public.is_super_admin()
  );

CREATE POLICY users_self_update
  ON public.users FOR UPDATE TO authenticated
  USING (id = (SELECT auth.uid()))
  WITH CHECK (id = (SELECT auth.uid()));

-- ---------------------------------------------------------------------------
-- 6. Customer, invoice, and document access.
-- ---------------------------------------------------------------------------

CREATE POLICY customers_tenant_select
  ON public.customers FOR SELECT TO authenticated
  USING (
    company_id = public.get_my_company_id()
    OR auth_user_id = (SELECT auth.uid())
    OR public.is_super_admin()
  );

CREATE POLICY customers_tenant_admin_all
  ON public.customers FOR ALL TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  )
  WITH CHECK (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

-- Public invoice links must use get_public_invoice_by_token(uuid), not table SELECT.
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

CREATE POLICY invoices_tenant_admin_all
  ON public.invoices FOR ALL TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  )
  WITH CHECK (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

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
             SELECT c.id
               FROM public.customers AS c
              WHERE c.auth_user_id = (SELECT auth.uid())
           )
           OR public.is_super_admin()
         )
    )
  );

CREATE POLICY invoice_items_tenant_admin_all
  ON public.invoice_items FOR ALL TO authenticated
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
  )
  WITH CHECK (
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

CREATE POLICY quotes_tenant_select
  ON public.quotes FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY quotes_tenant_admin_all
  ON public.quotes FOR ALL TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  )
  WITH CHECK (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY quote_items_tenant_select
  ON public.quote_items FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1
        FROM public.quotes AS q
       WHERE q.id = quote_items.quote_id
         AND (q.company_id = public.get_my_company_id() OR public.is_super_admin())
    )
  );

CREATE POLICY quote_items_tenant_admin_all
  ON public.quote_items FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1
        FROM public.quotes AS q
       WHERE q.id = quote_items.quote_id
         AND (
           (q.company_id = public.get_my_company_id() AND public.is_my_company_admin())
           OR public.is_super_admin()
         )
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1
        FROM public.quotes AS q
       WHERE q.id = quote_items.quote_id
         AND (
           (q.company_id = public.get_my_company_id() AND public.is_my_company_admin())
           OR public.is_super_admin()
         )
    )
  );

-- ---------------------------------------------------------------------------
-- 7. Inventory, suppliers, purchasing, and operations.
-- ---------------------------------------------------------------------------

CREATE POLICY products_tenant_select
  ON public.products FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY products_tenant_admin_all
  ON public.products FOR ALL TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  )
  WITH CHECK (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY categories_tenant_select
  ON public.categories FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY categories_tenant_admin_all
  ON public.categories FOR ALL TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  )
  WITH CHECK (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY stock_movements_tenant_select
  ON public.stock_movements FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY stock_movements_tenant_admin_all
  ON public.stock_movements FOR ALL TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  )
  WITH CHECK (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY suppliers_tenant_select
  ON public.suppliers FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY suppliers_tenant_admin_all
  ON public.suppliers FOR ALL TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  )
  WITH CHECK (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY purchase_orders_tenant_select
  ON public.purchase_orders FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY purchase_orders_tenant_admin_all
  ON public.purchase_orders FOR ALL TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  )
  WITH CHECK (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY purchase_order_items_tenant_select
  ON public.purchase_order_items FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1
        FROM public.purchase_orders AS po
       WHERE po.id = purchase_order_items.purchase_order_id
         AND (po.company_id = public.get_my_company_id() OR public.is_super_admin())
    )
  );

CREATE POLICY purchase_order_items_tenant_admin_all
  ON public.purchase_order_items FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1
        FROM public.purchase_orders AS po
       WHERE po.id = purchase_order_items.purchase_order_id
         AND (
           (po.company_id = public.get_my_company_id() AND public.is_my_company_admin())
           OR public.is_super_admin()
         )
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1
        FROM public.purchase_orders AS po
       WHERE po.id = purchase_order_items.purchase_order_id
         AND (
           (po.company_id = public.get_my_company_id() AND public.is_my_company_admin())
           OR public.is_super_admin()
         )
    )
  );

CREATE POLICY clients_tenant_select
  ON public.clients FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY clients_tenant_admin_all
  ON public.clients FOR ALL TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  )
  WITH CHECK (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

-- ---------------------------------------------------------------------------
-- 8. Finance, subscriptions, audit, and automation.
-- ---------------------------------------------------------------------------

CREATE POLICY expenses_tenant_select
  ON public.expenses FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY expenses_tenant_admin_all
  ON public.expenses FOR ALL TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  )
  WITH CHECK (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY payments_tenant_select
  ON public.payments FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY payments_tenant_insert
  ON public.payments FOR INSERT TO authenticated
  WITH CHECK (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY activities_tenant_select
  ON public.activities FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY activities_tenant_insert
  ON public.activities FOR INSERT TO authenticated
  WITH CHECK (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY company_kpi_snapshots_tenant_select
  ON public.company_kpi_snapshots FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY automation_rules_tenant_select
  ON public.automation_rules FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY automation_rules_tenant_admin_all
  ON public.automation_rules FOR ALL TO authenticated
  USING (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  )
  WITH CHECK (
    (company_id = public.get_my_company_id() AND public.is_my_company_admin())
    OR public.is_super_admin()
  );

CREATE POLICY automation_logs_tenant_select
  ON public.automation_logs FOR SELECT TO authenticated
  USING (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY automation_logs_tenant_insert
  ON public.automation_logs FOR INSERT TO authenticated
  WITH CHECK (company_id = public.get_my_company_id() OR public.is_super_admin());

CREATE POLICY subscription_plans_public_active_select
  ON public.subscription_plans FOR SELECT TO anon, authenticated
  USING (is_active = true OR public.is_super_admin());

CREATE POLICY subscription_plans_platform_admin_all
  ON public.subscription_plans FOR ALL TO authenticated
  USING (public.is_super_admin())
  WITH CHECK (public.is_super_admin());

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

CREATE POLICY subscriptions_platform_admin_all
  ON public.subscriptions FOR ALL TO authenticated
  USING (public.is_super_admin())
  WITH CHECK (public.is_super_admin());

CREATE POLICY subscription_usage_tenant_select
  ON public.subscription_usage FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1
        FROM public.subscriptions AS s
       WHERE s.id = subscription_usage.subscription_id
         AND (s.company_id = public.get_my_company_id() OR public.is_super_admin())
    )
  );

CREATE POLICY platform_settings_public_select
  ON public.platform_settings FOR SELECT TO anon, authenticated
  USING (true);

CREATE POLICY platform_settings_platform_admin_all
  ON public.platform_settings FOR ALL TO authenticated
  USING (public.is_super_admin())
  WITH CHECK (public.is_super_admin());

-- ---------------------------------------------------------------------------
-- 9. Product licensing and POS backend access.
--    Existing license API contracts, functions, and signing keys stay intact.
-- ---------------------------------------------------------------------------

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

CREATE POLICY pos_entities_service_role_all
  ON public.pos_entities FOR ALL TO service_role
  USING (true)
  WITH CHECK (true);

CREATE POLICY pos_stores_service_role_all
  ON public.pos_stores FOR ALL TO service_role
  USING (true)
  WITH CHECK (true);

CREATE POLICY pos_sync_log_service_role_all
  ON public.pos_sync_log FOR ALL TO service_role
  USING (true)
  WITH CHECK (true);

CREATE POLICY pos_telemetry_service_role_all
  ON public.pos_telemetry FOR ALL TO service_role
  USING (true)
  WITH CHECK (true);

COMMIT;
