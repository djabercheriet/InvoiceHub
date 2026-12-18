-- Phase 0 additive fix: create a business workspace for Bntec registrations.
-- Applied to the shared Supabase project as phase0_business_signup_workspace_trigger.
-- Portal customers do not send company_name metadata and are deliberately skipped.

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
