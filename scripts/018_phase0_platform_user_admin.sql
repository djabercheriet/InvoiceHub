-- Phase 0A: Safe Platform Admin user directory and access controls.
-- Applied to Supabase as phase0_platform_user_admin_rpcs.
-- This migration is additive. It does not use or expose the service-role key.

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS is_active boolean NOT NULL DEFAULT true;

CREATE OR REPLACE FUNCTION public.phase0_rls_is_active()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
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
    );
$function$;

REVOKE ALL ON FUNCTION public.phase0_rls_is_active() FROM PUBLIC;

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
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF NOT public.is_super_admin() THEN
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

CREATE OR REPLACE FUNCTION public.platform_update_user_profile(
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
  IF NOT public.is_super_admin() THEN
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
   WHERE id = p_user_id;

  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows = 0 THEN
    RAISE EXCEPTION 'Profile not found' USING ERRCODE = 'P0002';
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

CREATE OR REPLACE FUNCTION public.platform_revoke_user_access(p_user_id uuid)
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
  IF NOT public.is_super_admin() THEN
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
     SET is_active = false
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

REVOKE ALL ON FUNCTION public.platform_users_directory() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.platform_update_user_profile(uuid, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.platform_revoke_user_access(uuid) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.platform_users_directory() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.platform_update_user_profile(uuid, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.platform_revoke_user_access(uuid) TO authenticated, service_role;
