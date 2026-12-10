-- ============================================================================
-- Control Centre owner-only verification (READ ONLY)
-- Run in the staging SQL Editor after 058. Changes nothing.
-- ============================================================================

-- 1. Both authorisation functions exist, are definer, and keep an empty
--    search_path.
SELECT p.proname AS function_name,
       p.prosecdef AS security_definer,
       coalesce(array_to_string(p.proconfig, '; '), '<none>') AS function_settings
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN ('admin_has', 'admin_access_state', 'admin_session')
ORDER BY p.proname;
-- Expect security_definer = true and search_path="" for every row.

-- 2. admin_has() must require the owner role explicitly.
SELECT pg_get_functiondef('public.admin_has(text)'::regprocedure) AS definition;
-- Expect the body to contain: m.role = 'owner'

-- 3. admin_access_state() must require enabled owner + AAL2.
SELECT pg_get_functiondef('public.admin_access_state()'::regprocedure) AS definition;
-- Expect: member_record.enabled AND member_record.role = 'owner' AND mfa_ok

-- 4. The owner-only probe is callable by authenticated accounts and nobody else.
SELECT has_function_privilege('authenticated', 'public.admin_access_state()', 'EXECUTE') AS authenticated_can_probe,
       has_function_privilege('anon', 'public.admin_access_state()', 'EXECUTE') AS anon_can_probe,
       has_function_privilege('authenticated', 'public.admin_has(text)', 'EXECUTE') AS authenticated_can_call_admin_has;
-- Expect: true, false, false

-- 5. Staff structures are retained. Exactly one enabled owner should exist.
SELECT role, enabled, count(*) AS memberships
FROM public.marketplace_admin_memberships
GROUP BY role, enabled
ORDER BY role, enabled;
-- Expect at most one enabled owner. Other roles may remain; they no longer enter.

-- 6. Every administrative table is still RLS-enabled and revoked from clients.
SELECT c.relname AS table_name,
       c.relrowsecurity AS rls_enabled,
       c.relforcerowsecurity AS force_rls
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname LIKE 'marketplace_admin_%'
ORDER BY c.relname;
-- Expect rls_enabled = true for every row.

SELECT table_name, grantee, string_agg(privilege_type, ', ' ORDER BY privilege_type) AS privileges
FROM information_schema.role_table_grants
WHERE table_schema = 'public'
  AND table_name LIKE 'marketplace_admin_%'
  AND grantee IN ('PUBLIC', 'anon', 'authenticated', 'service_role')
GROUP BY table_name, grantee
ORDER BY table_name, grantee;
-- Expect ZERO rows.

-- 7. The audit trail is still append-only and client-readable only through the
--    definer RPC.
SELECT p.proname AS function_name,
       p.prosecdef AS security_definer
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN ('admin_audit', 'admin_audit_immutable', 'admin_query', 'admin_command')
ORDER BY p.proname;
-- Expect security_definer = true.
