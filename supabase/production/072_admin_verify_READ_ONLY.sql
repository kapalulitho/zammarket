-- ============================================================================
-- ZamNexus Control Centre 072 verification - PRODUCTION READ ONLY
-- Project: tznbkieczyxwpyhpxeui
-- ============================================================================
-- Run after 072a, 072b and the 072c owner bootstrap. Every statement here is a
-- SELECT and changes nothing.
-- ============================================================================

-- 1. Admin tables exist with row-level security enabled.
SELECT c.relname AS table_name,
       c.relrowsecurity AS rls_enabled,
       c.relforcerowsecurity AS force_rls
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public'
   AND c.relname IN (
     'marketplace_admin_memberships',
     'marketplace_admin_audit_log',
     'marketplace_admin_settings',
     'marketplace_listing_moderation'
   )
 ORDER BY c.relname;
-- Expect 4 rows, every row rls_enabled = true.

-- 2. Admin tables must have zero client grants (PUBLIC, anon, authenticated,
--    service_role). Expect zero rows.
SELECT table_name, grantee,
       string_agg(privilege_type, ', ' ORDER BY privilege_type) AS privileges
  FROM information_schema.role_table_grants
 WHERE table_schema = 'public'
   AND table_name IN (
     'marketplace_admin_memberships',
     'marketplace_admin_audit_log',
     'marketplace_admin_settings',
     'marketplace_listing_moderation'
   )
   AND grantee IN ('PUBLIC', 'anon', 'authenticated', 'service_role')
 GROUP BY table_name, grantee
 ORDER BY table_name, grantee;

-- 3. Admin tables must have no RLS policies (access is only through the
--    definer RPCs). Expect zero rows.
SELECT schemaname, tablename, policyname, roles, cmd
  FROM pg_policies
 WHERE schemaname = 'public'
   AND tablename IN (
     'marketplace_admin_memberships',
     'marketplace_admin_audit_log',
     'marketplace_admin_settings',
     'marketplace_listing_moderation'
   )
 ORDER BY tablename, policyname;

-- 4. The restrictive listings visibility policy must exist. Expect one row:
--    permissive = RESTRICTIVE, cmd = SELECT, roles include anon and authenticated,
--    qual = NOT public.moderation_hidden(id::text).
SELECT schemaname, tablename, policyname, permissive, roles, cmd, qual
  FROM pg_policies
 WHERE schemaname = 'public'
   AND tablename = 'listings'
   AND policyname = 'admin_listing_visibility';

-- 5. Append-only audit trigger and owner membership guard trigger exist.
SELECT c.relname AS table_name,
       t.tgname AS trigger_name,
       p.proname AS function_name
  FROM pg_trigger t
  JOIN pg_class c ON c.oid = t.tgrelid
  JOIN pg_namespace n ON n.oid = c.relnamespace
  JOIN pg_proc p ON p.oid = t.tgfoid
 WHERE n.nspname = 'public'
   AND NOT t.tgisinternal
   AND t.tgname IN (
     'marketplace_admin_audit_append_only',
     'marketplace_admin_membership_guard'
   )
 ORDER BY t.tgname;
-- Expect 2 rows.

-- 6. Functions exist, are SECURITY DEFINER and keep an empty search_path.
SELECT p.proname AS function_name,
       p.oid::regprocedure::text AS signature,
       p.prosecdef AS security_definer,
       coalesce(array_to_string(p.proconfig, '; '), '<none>') AS function_settings
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public'
   AND p.proname IN (
     'admin_membership_guard', 'admin_audit_immutable', 'admin_role_of',
     'admin_has', 'admin_require', 'admin_audit', 'admin_access_state',
     'admin_session', 'moderation_hidden', 'admin_require_reason',
     'admin_revision', 'admin_conflict', 'admin_query', 'admin_command',
     'admin_contact_reveal', 'admin_audit_export'
   )
 ORDER BY p.proname;
-- Expect function_settings to include search_path="" for every row and
-- security_definer = true for every row except the three plain validation
-- helpers admin_require_reason, admin_revision and admin_conflict, which are
-- intentionally not SECURITY DEFINER and are revoked from every client role.

-- 7. Function execution privileges.
SELECT p.oid::regprocedure::text AS signature,
       p.prosecdef AS security_definer,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute,
       has_function_privilege('service_role', p.oid, 'EXECUTE') AS service_role_execute
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public'
   AND p.proname IN (
     'admin_membership_guard', 'admin_audit_immutable', 'admin_role_of',
     'admin_has', 'admin_require', 'admin_audit', 'admin_access_state',
     'admin_session', 'moderation_hidden', 'admin_require_reason',
     'admin_revision', 'admin_conflict', 'admin_query', 'admin_command',
     'admin_contact_reveal', 'admin_audit_export'
   )
 ORDER BY signature;
-- Expected:
--   moderation_hidden: anon true, authenticated true, service_role false
--   admin_access_state, admin_session, admin_query, admin_command,
--     admin_contact_reveal, admin_audit_export: anon false, authenticated true,
--     service_role false
--   every other function: all three false

-- 8. Authorisation definitions expose only the supported capability subset and
--    require owner + AAL2. Inspect the output.
SELECT pg_get_functiondef('public.admin_has(text)'::regprocedure) AS admin_has_definition;
SELECT pg_get_functiondef('public.admin_session()'::regprocedure) AS admin_session_definition;
-- Expected: m.role = 'owner', m.enabled, AAL2 check, and capabilities limited to
-- overview.read, users.read, users.contact.read, listings.read,
-- listings.moderate, audit.read, audit.export.

-- 9. Owner membership state (no secrets). Expect one enabled owner with
--    mfa_required = true after 072c.
SELECT role, enabled, mfa_required, revision, created_at, updated_at
  FROM public.marketplace_admin_memberships
 ORDER BY created_at;

-- 10. Singleton settings row. Expect one row; promotions/support/finance remain
--     disabled because those production sections are not supported.
SELECT id, enforcement_enabled, promotions_enabled, support_enabled,
       finance_enabled, categories_version, low_risk_limit_minor,
       export_row_limit, revision, updated_at
  FROM public.marketplace_admin_settings
 WHERE id;

-- 11. Audit trail is present and append-only. Expect recent owner bootstrap /
--     session.access rows and no UPDATE/DELETE paths.
SELECT count(*) AS audit_rows,
       count(*) FILTER (WHERE action = 'owner.bootstrap') AS owner_bootstrap_rows
  FROM public.marketplace_admin_audit_log;

SELECT id, actor_role, capability, action, target_kind, target_id, summary, created_at
  FROM public.marketplace_admin_audit_log
 ORDER BY created_at DESC, id DESC
 LIMIT 20;

-- 12. Feature flags must be unchanged by 072a/072b. Review the returned JSON.
SELECT public.stage3_capabilities();

-- 13. Expected-zero staging-only dependencies. These functions must not exist in
--     production and the admin SQL does not depend on them. Expect zero rows.
SELECT p.proname
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public'
   AND p.proname IN ('account_restricted', 'account_suspended', 'marketplace_notify')
 ORDER BY p.proname;
