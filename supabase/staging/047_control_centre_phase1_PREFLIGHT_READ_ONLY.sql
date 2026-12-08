-- ============================================================================
-- Control Centre Phase 1 — preflight (READ ONLY)
-- Run first in the staging Supabase SQL Editor. Changes nothing.
-- ============================================================================

-- 1. Environment marker: this must be the isolated staging project.
SELECT
  current_database() AS database_name,
  current_user AS database_user,
  current_setting('server_version') AS server_version,
  to_regclass('public.business_organisations') IS NOT NULL AS staging_marker_present,
  to_regclass('public.marketplace_admin_memberships') IS NULL AS admin_tables_absent;

-- Stop if staging_marker_present is false or admin_tables_absent is false.

-- 2. Base objects the Phase 1 functions reference.
SELECT
  to_regclass('auth.users') IS NOT NULL AS auth_users_present,
  to_regclass('public.marketplace_profiles') IS NOT NULL AS profiles_present,
  to_regclass('public.listings') IS NOT NULL AS listings_present,
  to_regprocedure('auth.uid()') IS NOT NULL AS auth_uid_present,
  to_regprocedure('auth.jwt()') IS NOT NULL AS auth_jwt_present;

-- 3. Confirmed candidate accounts (review before choosing the owner).
--    Never paste real emails into chat or a ticket.
SELECT
  count(*) FILTER (WHERE email_confirmed_at IS NOT NULL) AS confirmed_accounts,
  count(*) FILTER (WHERE email_confirmed_at IS NULL) AS unconfirmed_accounts
FROM auth.users;

-- 4. Current membership state, if an earlier attempt partially created objects.
SELECT
  to_regtype('public.admin_role') AS admin_role_type,
  to_regclass('public.marketplace_admin_capabilities') AS capabilities_table,
  to_regclass('public.marketplace_admin_audit_log') AS audit_table;

-- 5. Required custom GUC names are free to set. (Informational.)
SELECT
  coalesce(current_setting('zammarket.admin_phase1_approved', true), '<unset>') AS phase1_flag,
  coalesce(current_setting('zammarket.admin_owner_bootstrap', true), '<unset>') AS bootstrap_flag,
  coalesce(current_setting('zammarket.admin_owner_recovery', true), '<unset>') AS recovery_flag;

-- 6. Existing grants that could weaken the new tables (informational). The new
--    objects are not expected to exist yet, so this block fails soft.
DO $$
BEGIN
  IF to_regclass('public.marketplace_admin_memberships') IS NOT NULL THEN
    RAISE NOTICE 'anon SELECT on memberships: %',
      has_table_privilege('anon', 'public.marketplace_admin_memberships', 'SELECT');
  ELSE
    RAISE NOTICE 'Admin tables absent: expected before Phase 1.';
  END IF;
END;
$$;

