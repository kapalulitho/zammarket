-- ============================================================================
-- Control Centre Phase 2+ verification (READ ONLY)
-- Run in the staging SQL Editor after 049 and 050. Changes nothing.
-- ============================================================================

-- 1. Admin tables and RLS.
SELECT c.relname AS table_name,
       c.relrowsecurity AS rls_enabled,
       pg_get_userbyid(c.relowner) AS table_owner
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN (
    'marketplace_admin_settings', 'marketplace_admin_categories',
    'marketplace_safety_requests', 'marketplace_review_events',
    'marketplace_business_verifications', 'marketplace_admin_restrictions',
    'marketplace_admin_user_notes', 'marketplace_support_tickets',
    'marketplace_support_events', 'marketplace_support_excerpts',
    'marketplace_plan_catalogue', 'marketplace_subscription_requests',
    'marketplace_promotion_reviews', 'marketplace_finance_ledger',
    'marketplace_commission_entries', 'marketplace_listing_moderation'
  )
ORDER BY c.relname;
-- Expect 16 rows, every rls_enabled = true.

-- 2. No direct client grants on the new administrative tables.
SELECT table_name, grantee, string_agg(privilege_type, ', ' ORDER BY privilege_type) AS privileges
FROM information_schema.role_table_grants
WHERE table_schema = 'public'
  AND table_name IN (
    'marketplace_admin_settings', 'marketplace_admin_categories',
    'marketplace_safety_requests', 'marketplace_review_events',
    'marketplace_business_verifications', 'marketplace_admin_restrictions',
    'marketplace_admin_user_notes', 'marketplace_support_tickets',
    'marketplace_support_events', 'marketplace_support_excerpts',
    'marketplace_plan_catalogue', 'marketplace_subscription_requests',
    'marketplace_promotion_reviews', 'marketplace_finance_ledger',
    'marketplace_commission_entries', 'marketplace_listing_moderation'
  )
  AND grantee IN ('PUBLIC', 'anon', 'authenticated', 'service_role')
GROUP BY table_name, grantee
ORDER BY table_name, grantee;
-- Expect ZERO rows.

-- 3. Operational RPCs exist, are definer, and set an empty search_path.
SELECT p.proname AS function_name,
       pg_get_function_identity_arguments(p.oid) AS arguments,
       p.prosecdef AS security_definer,
       coalesce(array_to_string(p.proconfig, '; '), '<none>') AS function_settings
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'admin_query', 'admin_command', 'admin_support_thread',
    'admin_contact_reveal', 'admin_audit_export',
    'admin_role_of', 'admin_is_owner', 'admin_settings_row',
    'admin_require', 'admin_audit', 'moderation_hidden'
  )
ORDER BY p.proname;
-- Expect security_definer = true and search_path="" for every row.

-- 4. Client execute grants: only the intended RPCs, authenticated only.
SELECT p.proname AS function_name,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'admin_query', 'admin_command', 'admin_support_thread',
    'admin_contact_reveal', 'admin_audit_export'
  )
ORDER BY p.proname;
-- Expect anon=false and authenticated=true for all five.

-- 5. Defaults are fail-closed.
SELECT enforcement_enabled, finance_enabled, promotions_enabled,
       support_enabled, categories_version, low_risk_limit_minor,
       export_row_limit, revision
FROM public.marketplace_admin_settings;
-- Expect enforcement_enabled=false and finance_enabled=false.

-- 6. Seed data.
SELECT count(*) AS categories FROM public.marketplace_admin_categories;
SELECT code, label, monthly_minor, active FROM public.marketplace_plan_catalogue ORDER BY position;
-- Expect 12 categories and three plans.

-- 7. Append-only triggers.
SELECT c.relname AS table_name, t.tgname AS trigger_name
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN ('marketplace_review_events', 'marketplace_finance_ledger', 'marketplace_support_excerpts')
  AND NOT t.tgisinternal
ORDER BY c.relname;
-- Expect one append-only trigger per table.

-- 8. Public listing visibility policy exists and is restrictive.
SELECT polname, polpermissive, pg_get_expr(polqual, polrelid) AS using_expression
FROM pg_policy pol
JOIN pg_class c ON c.oid = pol.polrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relname = 'listings' AND polname = 'admin_listing_visibility';
-- Expect one restrictive policy referencing moderation_hidden.

-- 8b. Only the policy helper is callable by clients.
SELECT has_function_privilege('anon', 'public.moderation_hidden(text)', 'EXECUTE') AS anon_policy_helper,
       has_function_privilege('authenticated', 'public.moderation_hidden(text)', 'EXECUTE') AS authenticated_policy_helper,
       has_function_privilege('anon', 'public.admin_settings_row()', 'EXECUTE') AS anon_settings_row,
       has_function_privilege('authenticated', 'public.admin_audit(text,text,text,text,text,jsonb)', 'EXECUTE') AS authenticated_audit_write;
-- Expect true, true, false, false.

-- 9. Revision column on memberships (used by staff management).
SELECT column_name, data_type, column_default
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name = 'marketplace_admin_memberships'
  AND column_name = 'revision';
-- Expect bigint, default 1.

-- 10. Capability matrix must still match Phase 1.
SELECT role, count(*) AS capabilities
FROM public.marketplace_admin_capabilities
GROUP BY role
ORDER BY role;
-- Expected: owner 26, administrator 23, moderator 9, support 9, finance 12.

-- 11. No section RPC should be executable by anon.
DO $$
DECLARE
  bad integer;
BEGIN
  SELECT count(*) INTO bad
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname IN ('admin_query','admin_command','admin_support_thread','admin_contact_reveal','admin_audit_export')
    AND has_function_privilege('anon', p.oid, 'EXECUTE');
  IF bad > 0 THEN
    RAISE EXCEPTION 'FINDING: % operational RPC(s) are executable by anon', bad;
  END IF;
  RAISE NOTICE 'OK: no operational RPC is executable by anon';
END;
$$;
