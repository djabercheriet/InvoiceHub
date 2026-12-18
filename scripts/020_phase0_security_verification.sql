-- Phase 0 verification. Read-only; run after applying 019_phase0_rls_hardening.sql.

SELECT
  tablename,
  rowsecurity AS rls_enabled
FROM pg_tables
WHERE schemaname = 'public'
  AND tablename = ANY (ARRAY[
    'activations','activities','automation_logs','automation_rules','categories',
    'clients','companies','company_kpi_snapshots','customers','expenses',
    'invoice_items','invoices','licenses','payments','platform_settings',
    'pos_entities','pos_stores','pos_sync_log','pos_telemetry','products',
    'profiles','purchase_order_items','purchase_orders','quote_items','quotes',
    'stock_movements','subscription_plans','subscription_usage','subscriptions',
    'suppliers','users'
  ])
ORDER BY tablename;

SELECT
  has_table_privilege('anon', 'public.invoices', 'SELECT') AS anon_can_read_invoices,
  has_table_privilege('anon', 'public.customers', 'SELECT') AS anon_can_read_customers,
  has_table_privilege('anon', 'public.invoice_items', 'SELECT') AS anon_can_read_invoice_items,
  has_table_privilege('anon', 'public.licenses', 'SELECT') AS anon_can_read_licenses,
  has_table_privilege('anon', 'public.subscription_plans', 'SELECT') AS anon_can_read_active_plans,
  has_table_privilege('anon', 'public.platform_settings', 'SELECT') AS anon_can_read_public_settings;

SELECT
  has_table_privilege('authenticated', 'public.profiles', 'UPDATE') AS profile_table_update_granted,
  has_column_privilege('authenticated', 'public.profiles', 'role', 'UPDATE') AS profile_role_update_granted,
  has_column_privilege('authenticated', 'public.profiles', 'company_id', 'UPDATE') AS profile_company_update_granted,
  has_table_privilege('authenticated', 'public.users', 'UPDATE') AS users_table_update_granted,
  has_column_privilege('authenticated', 'public.users', 'role', 'UPDATE') AS users_role_update_granted,
  has_column_privilege('authenticated', 'public.users', 'company_id', 'UPDATE') AS users_company_update_granted;

SELECT
  p.proname,
  p.prosecdef AS security_definer,
  pg_catalog.has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_can_execute,
  pg_catalog.has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_can_execute
FROM pg_proc AS p
JOIN pg_namespace AS n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'get_public_invoice_by_token',
    'mark_public_invoice_viewed_by_token',
    'platform_users_directory',
    'platform_update_user_profile',
    'platform_revoke_user_access'
  )
ORDER BY p.proname;

SELECT tablename, policyname, roles, cmd, qual, with_check
FROM pg_policies
WHERE schemaname = 'public'
  AND tablename IN (
    'companies','customers','invoices','invoice_items','profiles','users',
    'licenses','activations','subscription_plans','platform_settings'
  )
ORDER BY tablename, policyname;


SELECT
  (SELECT count(*)
     FROM information_schema.triggers
    WHERE event_object_schema = 'auth'
      AND event_object_table = 'users'
      AND trigger_name = 'on_auth_user_created_workspace') AS business_workspace_trigger_count,
  (SELECT count(*)
     FROM pg_proc AS p
     JOIN pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname = 'handle_new_user') AS business_workspace_function_count,
  public.phase0_rls_is_active() AS phase0_rls_active;
