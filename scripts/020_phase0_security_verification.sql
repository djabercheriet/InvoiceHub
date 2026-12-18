-- Phase 0 read-only verification. Run after scripts/019_phase0_rls_hardening.sql.

SELECT
  tablename,
  rowsecurity AS rls_enabled,
  CASE WHEN tablename IN (
    'pos_entities','pos_stores','pos_sync_log','pos_telemetry'
  ) THEN 'service_role only'
  WHEN tablename IN ('platform_settings','subscription_plans')
       THEN 'public read only (active plans filter)'
  ELSE 'authenticated tenant-scoped'
  END AS expected_access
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
  has_table_privilege('anon', 'public.pos_telemetry', 'SELECT') AS anon_can_read_pos_telemetry,
  has_table_privilege('anon', 'public.pos_entities', 'SELECT') AS anon_can_read_pos_entities,
  has_table_privilege('authenticated', 'public.profiles', 'UPDATE') AS profile_table_update_granted,
  has_column_privilege('authenticated', 'public.profiles', 'role', 'UPDATE') AS profile_role_update_granted,
  has_column_privilege('authenticated', 'public.profiles', 'company_id', 'UPDATE') AS profile_company_update_granted,
  has_column_privilege('authenticated', 'public.users', 'role', 'UPDATE') AS users_role_update_granted,
  has_column_privilege('authenticated', 'public.users', 'company_id', 'UPDATE') AS users_company_update_granted,
  has_table_privilege('service_role', 'public.pos_telemetry', 'SELECT') AS service_can_read_telemetry,
  has_table_privilege('service_role', 'public.pos_telemetry', 'INSERT') AS service_can_insert_telemetry,
  has_table_privilege('service_role', 'public.pos_telemetry', 'UPDATE') AS service_can_update_telemetry,
  has_table_privilege('service_role', 'public.pos_entities', 'INSERT') AS service_can_insert_pos_entities,
  has_table_privilege('service_role', 'public.pos_stores', 'UPDATE') AS service_can_update_pos_stores,
  has_table_privilege('service_role', 'public.pos_sync_log', 'INSERT') AS service_can_insert_sync_log;

SELECT
  p.proname,
  pg_get_function_identity_arguments(p.oid) AS args,
  p.prosecdef AS security_definer,
  has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
  has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute,
  has_function_privilege('service_role', p.oid, 'EXECUTE') AS service_execute
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'get_my_company_id','is_my_company_admin','is_super_admin',
    'get_public_invoice_by_token','mark_public_invoice_viewed_by_token',
    'platform_users_directory','platform_update_user_profile',
    'platform_revoke_user_access','activate_pos_license',
    'allocate_pos_sync_cursors','increment_usage'
  )
ORDER BY p.proname,args;

SELECT tablename, policyname, roles, cmd, qual, with_check
FROM pg_policies
WHERE schemaname = 'public'
ORDER BY tablename, policyname;

SELECT
  (SELECT count(*) FROM information_schema.triggers
    WHERE event_object_schema = 'auth'
      AND event_object_table = 'users'
      AND trigger_name = 'on_auth_user_created_workspace') AS business_workspace_trigger_count,
  (SELECT count(*) FROM information_schema.triggers
    WHERE event_object_schema = 'public'
      AND event_object_table = 'activations'
      AND trigger_name = 'on_activation_changed') AS license_device_counter_trigger_count,
  public.phase0_rls_is_active() AS phase0_rls_active;
