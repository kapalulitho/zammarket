-- ============================================================================
-- Control Centre Phase 1 — verification (READ ONLY)
-- Run after 047 and the owner bootstrap. Changes nothing.
-- ============================================================================

-- 1. Role enum.
SELECT enumlabel AS role
FROM pg_enum e
JOIN pg_type t ON t.oid = e.enumtypid
JOIN pg_namespace n ON n.oid = t.typnamespace
WHERE n.nspname = 'public' AND t.typname = 'admin_role'
ORDER BY e.enumsortorder;
-- Expect exactly: owner, administrator, moderator, support, finance.

-- 2. Tables, RLS and ownership.
SELECT
  c.relname AS table_name,
  c.relrowsecurity AS rls_enabled,
  pg_get_userbyid(c.relowner) AS table_owner
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN (
    'marketplace_admin_memberships',
    'marketplace_admin_capabilities',
    'marketplace_admin_audit_log'
  )
ORDER BY c.relname;
-- Expect rls_enabled = true for all three.

-- 3. No direct client grants on administrative tables.
SELECT
  table_name,
  grantee,
  string_agg(privilege_type, ', ' ORDER BY privilege_type) AS privileges
FROM information_schema.role_table_grants
WHERE table_schema = 'public'
  AND table_name IN (
    'marketplace_admin_memberships',
    'marketplace_admin_capabilities',
    'marketplace_admin_audit_log'
  )
  AND grantee IN ('PUBLIC', 'anon', 'authenticated', 'service_role')
GROUP BY table_name, grantee
ORDER BY table_name, grantee;
-- Expect ZERO rows. Any row is a finding.

-- 4. Function security and search_path.
SELECT
  p.proname AS function_name,
  pg_get_function_identity_arguments(p.oid) AS arguments,
  p.prosecdef AS security_definer,
  coalesce(array_to_string(p.proconfig, '; '), '<none>') AS function_settings,
  pg_get_userbyid(p.proowner) AS function_owner
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'admin_has',
    'admin_access_state',
    'admin_session',
    'admin_transfer_owner',
    'admin_membership_guard',
    'admin_audit_immutable'
  )
ORDER BY p.proname;
-- Expect security_definer = true for admin_has/access_state/session/transfer/guard,
-- and every function_settings value to include search_path="".

-- 5. Client execute grants.
SELECT
  p.proname AS function_name,
  pg_get_function_identity_arguments(p.oid) AS arguments,
  has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
  has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute,
  has_function_privilege('service_role', p.oid, 'EXECUTE') AS service_role_execute
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'admin_has', 'admin_access_state', 'admin_session', 'admin_transfer_owner',
    'admin_membership_guard', 'admin_audit_immutable'
  )
ORDER BY p.proname;
-- Expected:
--   admin_has:                       anon=false, authenticated=false, service_role=false
--   admin_access_state:              anon=false, authenticated=true,  service_role=false
--   admin_session:                   anon=false, authenticated=true,  service_role=false
--   admin_transfer_owner:            anon=false, authenticated=true,  service_role=false
--   admin_membership_guard:          all false (trigger-only)
--   admin_audit_immutable:           all false (trigger-only)

-- 6. Capability matrix counts.
SELECT role, count(*) AS capabilities
FROM public.marketplace_admin_capabilities
GROUP BY role
ORDER BY role;
-- Expected: owner 26, administrator 23, moderator 9, support 9, finance 12.

-- 7. Owner state. There must be zero or one owner row; after bootstrap, exactly
--    one enabled owner with MFA required.
SELECT count(*) AS owner_rows,
       count(*) FILTER (WHERE enabled) AS enabled_owners,
       count(*) FILTER (WHERE mfa_required) AS mfa_required_owners
FROM public.marketplace_admin_memberships
WHERE role = 'owner';
-- Expected after bootstrap: 1, 1, 1.

-- 8. Owner rows themselves (no emails, no tokens).
SELECT user_id, role, enabled, mfa_required, created_at
FROM public.marketplace_admin_memberships
WHERE role = 'owner';

-- 9. Partial unique index and guard trigger.
SELECT indexname, indexdef
FROM pg_indexes
WHERE schemaname = 'public'
  AND tablename = 'marketplace_admin_memberships'
  AND indexname = 'marketplace_admin_single_owner';

SELECT tgname AS trigger_name, pg_get_triggerdef(t.oid) AS definition
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname = 'marketplace_admin_memberships'
  AND NOT t.tgisinternal;

-- 10. Audit append-only trigger.
SELECT tgname AS trigger_name
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname = 'marketplace_admin_audit_log'
  AND NOT t.tgisinternal;

-- 11. Audit rows so far (bootstrap should have written one).
SELECT id, actor_id, actor_role, action, summary, created_at
FROM public.marketplace_admin_audit_log
ORDER BY id DESC
LIMIT 10;

-- 12. Negative-access sanity checks from SQL. These call the functions as the
--     current operator, not as a browser user; they confirm the fail-closed shape.
SELECT
  public.admin_access_state() ->> 'authenticated' AS state_authenticated,
  public.admin_access_state() ->> 'authorized' AS state_authorized;
-- Expect false / false for an operator session with no JWT.
