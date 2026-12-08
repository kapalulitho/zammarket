-- ============================================================================
-- 052 coordination spine — preflight (READ ONLY)
-- Run first in the staging Supabase SQL Editor. Changes nothing.
-- ============================================================================

-- 1. Environment marker: this must be the isolated staging project.
SELECT
  current_database() AS database_name,
  current_user AS database_user,
  current_setting('server_version') AS server_version,
  to_regclass('public.business_organisations') IS NOT NULL AS staging_marker_present,
  to_regclass('public.marketplace_admin_memberships') IS NOT NULL AS control_centre_present;

-- Stop if staging_marker_present or control_centre_present is false.

-- 2. Objects 052 depends on.
SELECT
  to_regclass('public.listings') IS NOT NULL AS listings_present,
  to_regclass('public.messages') IS NOT NULL AS messages_present,
  to_regclass('public.conversations') IS NOT NULL AS conversations_present,
  to_regclass('public.business_organisations') IS NOT NULL AS businesses_present,
  to_regclass('public.public_business_profiles') IS NOT NULL AS public_business_view_present,
  to_regclass('public.marketplace_admin_restrictions') IS NOT NULL AS restrictions_present,
  to_regclass('public.marketplace_business_verifications') IS NOT NULL AS verifications_present,
  to_regclass('public.marketplace_subscription_requests') IS NOT NULL AS subscription_requests_present,
  to_regclass('public.marketplace_plan_catalogue') IS NOT NULL AS plan_catalogue_present;

-- 3. 052 objects must NOT exist yet. If any is true, the migration was already
--    applied (or partially applied) and must not be run again.
SELECT
  EXISTS (SELECT 1 FROM information_schema.columns
           WHERE table_schema = 'public' AND table_name = 'business_organisations'
             AND column_name = 'verification_state') AS verification_state_exists,
  EXISTS (SELECT 1 FROM information_schema.columns
           WHERE table_schema = 'public' AND table_name = 'marketplace_subscription_requests'
             AND column_name = 'plan_label_snapshot') AS plan_snapshot_exists,
  to_regprocedure('public.marketplace_account_state()') IS NOT NULL AS account_state_rpc_exists,
  to_regprocedure('public.marketplace_business_verified(uuid)') IS NOT NULL AS business_verified_rpc_exists,
  EXISTS (SELECT 1 FROM pg_policies
           WHERE schemaname = 'public' AND tablename = 'listings'
             AND policyname = 'account_suspension_visibility') AS suspension_policy_exists;

-- Expect all false before the first run.

-- 4. Current decision volume that 052 will connect.
SELECT
  (SELECT count(*) FROM public.marketplace_admin_restrictions) AS restriction_rows,
  (SELECT count(*) FROM public.marketplace_admin_restrictions r
    WHERE r.state = 'active'
      AND (r.expires_at IS NULL OR r.expires_at > now())
      AND r.kind IN ('restriction', 'suspension')) AS active_restrictions,
  (SELECT count(*) FROM public.marketplace_business_verifications) AS verification_rows,
  (SELECT count(*) FROM public.marketplace_business_verifications WHERE state = 'verified') AS verified_decisions,
  (SELECT count(*) FROM public.business_organisations) AS business_rows,
  (SELECT count(*) FROM public.marketplace_subscription_requests) AS subscription_rows;

-- 5. Settings and publication gates (informational, not changed by 052).
--    Read the settings tables directly so this file also runs under a
--    read-only role that cannot execute business_publication_enabled().
SELECT
  s.enforcement_enabled,
  s.finance_enabled,
  s.support_enabled,
  s.promotions_enabled,
  coalesce((SELECT b.publish_profiles FROM public.business_foundation_settings b WHERE b.singleton), false)
    AS business_profiles_publishable
FROM public.marketplace_admin_settings s
WHERE s.singleton;

-- 6. The business guard 052 will replace must exist.
SELECT
  p.oid::regprocedure AS function_name,
  p.prosecdef AS security_definer,
  coalesce(array_to_string(p.proconfig, '; '), '<none>') AS function_settings,
  md5(pg_get_functiondef(p.oid)) AS definition_hash
FROM pg_proc p
WHERE p.oid = to_regprocedure('public.business_org_guard()');

-- 7. Required approval flag is unset.
SELECT
  coalesce(current_setting('zammarket.coordination_052_approved', true), '<unset>') AS coordination_052_flag;

-- 8. Existing triggers on the affected tables (name collisions would fail the run).
SELECT c.relname AS table_name, t.tgname AS trigger_name
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN ('listings', 'messages', 'conversations',
                    'business_organisations', 'marketplace_business_verifications',
                    'marketplace_subscription_requests')
  AND NOT t.tgisinternal
ORDER BY c.relname, t.tgname;

-- 9. Listing policy inventory. 052 adds one restrictive policy; it must not
--    remove the existing moderation or ownership policies.
SELECT polname, polpermissive, polcmd
FROM pg_policy pol
JOIN pg_class c ON c.oid = pol.polrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relname = 'listings'
ORDER BY polname;
