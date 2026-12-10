-- ============================================================================
-- ZamNexus Control Centre - strict owner-only access
-- STAGING ONLY. DO NOT RUN AGAINST PRODUCTION.
-- ============================================================================
-- The role, membership and capability tables stay in place for future staff
-- use, but authorisation now requires the single enabled owner at AAL2. Every
-- administrative RPC calls admin_has()/admin_require(), so this one change
-- gates reads and writes together.
--
-- Run order:
--   1. 047-050 and 054 applied, 051 verified.
--   2. In the staging SQL Editor:
--        set zammarket.admin_owner_only_approved = 'yes';
--   3. Run this file as ONE transaction.
--   4. Run 058_control_centre_owner_only_VERIFY_READ_ONLY.sql.
--
-- Rollback (staging only): re-apply the admin_has() and admin_access_state()
-- definitions from 047_control_centre_phase1_STAGING_ONLY.sql. No table data is
-- touched by this migration.
-- ============================================================================

BEGIN;
SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF to_regclass('public.marketplace_admin_memberships') IS NULL
     OR to_regprocedure('public.admin_has(text)') IS NULL
     OR to_regprocedure('public.admin_access_state()') IS NULL
     OR to_regprocedure('public.admin_session()') IS NULL THEN
    RAISE EXCEPTION 'Run 047-050 first: the Control Centre foundation is missing.';
  END IF;
  IF coalesce(current_setting('zammarket.admin_owner_only_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION 'Explicit approval missing. Run: set zammarket.admin_owner_only_approved = ''yes'';';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This migration must be run by a privileged database operator.';
  END IF;
END;
$$;

-- The owner still needs the capability (the owner role has all of them), but
-- every other role is rejected before the capability is considered.
CREATE OR REPLACE FUNCTION public.admin_has(p_capability text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT
    auth.uid() IS NOT NULL
    AND coalesce(auth.jwt() ->> 'aal', '') = 'aal2'
    AND EXISTS (
      SELECT 1
        FROM public.marketplace_admin_memberships m
        JOIN public.marketplace_admin_capabilities c ON c.role = m.role
       WHERE m.user_id = auth.uid()
         AND m.enabled
         AND m.role = 'owner'
         AND c.capability = p_capability
    );
$$;

-- The own-state probe stays safe to call at AAL1, but it no longer reports a
-- non-owner staff membership as authorised.
CREATE OR REPLACE FUNCTION public.admin_access_state()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  member_record record;
  mfa_ok boolean := coalesce(auth.jwt() ->> 'aal', '') = 'aal2';
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN jsonb_build_object(
      'authenticated', false,
      'member', false,
      'authorized', false,
      'mfa_satisfied', false,
      'owner_only', true,
      'capabilities', '[]'::jsonb
    );
  END IF;

  SELECT role, enabled, mfa_required
    INTO member_record
    FROM public.marketplace_admin_memberships
   WHERE user_id = auth.uid();

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'authenticated', true,
      'member', false,
      'authorized', false,
      'mfa_satisfied', mfa_ok,
      'owner_only', true,
      'capabilities', '[]'::jsonb
    );
  END IF;

  RETURN jsonb_build_object(
    'authenticated', true,
    'member', true,
    'enabled', member_record.enabled,
    'role', member_record.role,
    'mfa_required', member_record.mfa_required,
    'mfa_satisfied', mfa_ok,
    'owner_only', true,
    'authorized', member_record.enabled AND member_record.role = 'owner' AND mfa_ok,
    'capabilities', '[]'::jsonb
  );
END;
$$;

-- Internal helpers stay private. Only the caller's own state probe is callable
-- by authenticated accounts; it never returns capabilities unless the server
-- has already authorised the owner.
REVOKE ALL ON FUNCTION public.admin_has(text) FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_access_state() FROM public, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_access_state() TO authenticated;

COMMIT;
