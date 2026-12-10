-- ============================================================================
-- ZamNexus Control Centre - production preflight (READ ONLY)
-- Run in the PRODUCTION Supabase SQL Editor. This file changes nothing.
-- Project: tznbkieczyxwpyhpxeui
-- ============================================================================
-- Purpose: prove the production schema is (or is not) ready before anyone runs
-- the Phase 1/2 migrations. Review every result before proceeding.
--
-- Do NOT paste real emails, UUIDs or secrets into chat or a ticket. The owner
-- UUID is selected locally in the SQL Editor and only recorded in the migration.
-- ============================================================================

-- 1. Environment identity. Confirm in the dashboard that this SQL Editor is the
--    production project (tznbkieczyxwpyhpxeui), not staging, and that the admin
--    tables are still absent.
SELECT
  current_database()                                AS database_name,
  current_user                                      AS database_user,
  current_setting('server_version')                 AS server_version,
  to_regclass('public.listings') IS NOT NULL        AS listings_present,
  to_regclass('public.marketplace_profiles') IS NOT NULL AS profiles_present,
  to_regclass('public.business_organisations') IS NOT NULL AS business_foundation_present,
  to_regclass('public.marketplace_admin_memberships') IS NULL AS admin_tables_absent;
-- Expected for production enablement:
--   listings_present = true
--   profiles_present = true
--   admin_tables_absent = true
--   business_foundation_present = false until the business-foundation prerequisite is applied.

-- 2. Base objects the Control Centre functions reference.
SELECT
  to_regclass('auth.users') IS NOT NULL              AS auth_users_present,
  to_regclass('public.marketplace_profiles') IS NOT NULL AS profiles_present,
  to_regclass('public.listings') IS NOT NULL         AS listings_present,
  to_regclass('public.conversations') IS NOT NULL    AS conversations_present,
  to_regclass('public.messages') IS NOT NULL         AS messages_present,
  to_regclass('public.business_organisations') IS NOT NULL AS business_organisations_present,
  to_regprocedure('public.marketplace_complete_member()') IS NOT NULL AS complete_member_helper_present,
  to_regprocedure('auth.uid()') IS NOT NULL          AS auth_uid_present,
  to_regprocedure('auth.jwt()') IS NOT NULL          AS auth_jwt_present;
-- Expected: auth_users, profiles, listings, conversations, messages and
-- complete_member_helper = true. business_organisations is the known gap.

-- 3. Phase 1/2 objects must not exist yet on a first enablement.
SELECT
  to_regtype('public.admin_role')                    AS admin_role_type,
  to_regclass('public.marketplace_admin_memberships') AS memberships_table,
  to_regclass('public.marketplace_admin_capabilities') AS capabilities_table,
  to_regclass('public.marketplace_admin_audit_log') AS audit_table,
  to_regclass('public.marketplace_admin_settings')  AS settings_table;
-- Expected: all NULL before the first run. If any exist, stop and use the
-- verification/recovery path instead of re-running the migrations.

-- 4. Confirmed production accounts available to become the first owner.
--    Review counts only here; select the actual UUID privately later.
SELECT
  count(*) FILTER (WHERE email_confirmed_at IS NOT NULL) AS confirmed_accounts,
  count(*) FILTER (WHERE email_confirmed_at IS NULL)     AS unconfirmed_accounts,
  count(*)                                               AS total_accounts
FROM auth.users;
-- Expected: at least one confirmed account. Never copy staging users.

-- 5. Column contracts used by 049/050. These are metadata reads, not data reads.
SELECT table_name, column_name, data_type, is_nullable
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name IN ('marketplace_profiles', 'listings', 'conversations', 'messages', 'business_organisations')
ORDER BY table_name, ordinal_position;
-- Required by 049/050:
--   marketplace_profiles: id (uuid). username/full_name/account_type/shop_name are
--     read through to_jsonb() and degrade to NULL if absent.
--   listings: id (uuid or text), title, status, created_at, deleted_at (optional).
--   conversations: id, buyer_id, seller_id.
--   messages: conversation_id, sender_id, body, created_at.
--   business_organisations: id, owner_id, name (or display_name), kind, location, created_at.

-- 6. RLS state on the base tables. The Control Centre RPCs are SECURITY DEFINER,
--    so they read these tables as the function owner, not as the browser role.
SELECT c.relname AS table_name, c.relrowsecurity AS rls_enabled
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN ('marketplace_profiles', 'listings', 'conversations', 'messages', 'business_organisations')
ORDER BY c.relname;

-- 7. Existing listing policies that could interact with the new restrictive
--    admin_listing_visibility policy.
SELECT polname, polpermissive, pg_get_expr(polqual, polrelid) AS using_expression
FROM pg_policy pol
JOIN pg_class c ON c.oid = pol.polrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relname = 'listings'
ORDER BY polname;

-- 8. Conflicting administrative objects from an earlier partial attempt.
--    Expected: zero rows. Any row means stop and inspect before migrating.
SELECT n.nspname AS schema_name, c.relname AS object_name, c.relkind AS object_kind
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

-- 9. Existing RPC names that must be absent before the first run.
SELECT p.proname AS function_name, pg_get_function_identity_arguments(p.oid) AS arguments
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'admin_session', 'admin_access_state', 'admin_transfer_owner',
    'admin_query', 'admin_command', 'admin_support_thread',
    'admin_contact_reveal', 'admin_audit_export',
    'admin_has', 'admin_role_of', 'admin_is_owner', 'admin_settings_row',
    'admin_require', 'admin_audit', 'moderation_hidden'
  )
ORDER BY p.proname;

-- 10. Object inventory for the backup/rollback record. Capture this output with
--     the backup reference. Auth settings (email enabled, confirmation required,
--     anonymous sign-in disabled, TOTP available) are checked in the dashboard,
--     not through SQL.
SELECT n.nspname AS schema_name, c.relname AS object_name, c.relkind AS object_kind
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN ('listings', 'marketplace_profiles', 'conversations', 'messages', 'business_organisations')
ORDER BY c.relname;
