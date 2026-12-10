-- ============================================================================
-- 053 support + notifications — preflight (READ ONLY)
-- Run first in the staging Supabase SQL Editor. Changes nothing.
-- ============================================================================

-- 1. Environment marker: this must be the isolated staging project.
SELECT
  current_database() AS database_name,
  current_user AS database_user,
  current_setting('server_version') AS server_version,
  to_regclass('public.marketplace_admin_memberships') IS NOT NULL AS control_centre_present,
  EXISTS (SELECT 1 FROM information_schema.columns
           WHERE table_schema = 'public' AND table_name = 'business_organisations'
             AND column_name = 'verification_state') AS coordination_spine_present;

-- Stop if control_centre_present or coordination_spine_present is false.

-- 2. Objects 053 depends on.
SELECT
  to_regclass('public.listings') IS NOT NULL AS listings_present,
  to_regclass('public.business_organisations') IS NOT NULL AS businesses_present,
  to_regclass('public.marketplace_safety_requests') IS NOT NULL AS safety_requests_present,
  to_regclass('public.marketplace_review_events') IS NOT NULL AS review_events_present,
  to_regclass('public.marketplace_support_tickets') IS NOT NULL AS support_tickets_present,
  to_regclass('public.marketplace_support_events') IS NOT NULL AS support_events_present,
  to_regclass('public.marketplace_admin_restrictions') IS NOT NULL AS restrictions_present,
  to_regclass('public.marketplace_business_verifications') IS NOT NULL AS verifications_present,
  to_regclass('public.marketplace_subscription_requests') IS NOT NULL AS subscription_requests_present,
  to_regclass('public.marketplace_finance_ledger') IS NOT NULL AS finance_ledger_present,
  to_regclass('public.marketplace_listing_moderation') IS NOT NULL AS listing_moderation_present,
  to_regclass('public.marketplace_admin_capabilities') IS NOT NULL AS capabilities_present;

-- 3. 053 objects must NOT exist yet. If any is true, stop and use the
--    verification script instead of running the migration again.
SELECT
  to_regprocedure('public.prepare_safety_submission(text,text,text,text)') IS NOT NULL
    AS safety_intake_exists,
  to_regprocedure('public.support_open(text,text,text)') IS NOT NULL
    AS support_intake_exists,
  to_regprocedure('public.support_reply(uuid,text)') IS NOT NULL
    AS support_reply_exists,
  to_regclass('public.marketplace_notifications') IS NOT NULL
    AS notification_table_exists;

-- Expect all false before the first run. A true notification_table_exists is
-- acceptable only when it came from an earlier draft and has no 053 triggers.

-- 4. Current intake volume that 053 will start serving.
SELECT
  (SELECT count(*) FROM public.marketplace_safety_requests) AS safety_request_rows,
  (SELECT count(*) FROM public.marketplace_safety_requests WHERE state IN ('open','reviewing'))
    AS open_safety_requests,
  (SELECT count(*) FROM public.marketplace_support_tickets) AS support_ticket_rows,
  (SELECT count(*) FROM public.marketplace_support_events) AS support_event_rows,
  (SELECT count(*) FROM public.marketplace_support_tickets WHERE state IN ('open','pending'))
    AS open_support_tickets;

-- 5. Decision volume the new fan-out triggers will notify about going forward.
SELECT
  (SELECT count(*) FROM public.marketplace_admin_restrictions WHERE state = 'active')
    AS active_restrictions,
  (SELECT count(*) FROM public.marketplace_business_verifications) AS verification_rows,
  (SELECT count(*) FROM public.marketplace_subscription_requests) AS subscription_rows,
  (SELECT count(*) FROM public.marketplace_finance_ledger) AS finance_rows,
  (SELECT count(*) FROM public.marketplace_listing_moderation WHERE hidden) AS hidden_listings;

-- 6. Settings gates (informational; 053 changes none of them).
SELECT
  s.enforcement_enabled,
  s.finance_enabled,
  s.support_enabled,
  s.promotions_enabled,
  s.business_profiles_publishable
FROM (
  SELECT a.enforcement_enabled, a.finance_enabled, a.support_enabled, a.promotions_enabled,
         coalesce((SELECT b.publish_profiles FROM public.business_foundation_settings b
                    WHERE b.singleton), false) AS business_profiles_publishable
    FROM public.marketplace_admin_settings a
   WHERE a.singleton
) s;

-- 7. Enabled staff who will receive admin fan-out notifications.
SELECT
  c.capability,
  count(*) AS enabled_staff
FROM public.marketplace_admin_memberships m
JOIN public.marketplace_admin_capabilities c ON c.role = m.role
WHERE m.enabled AND c.capability IN ('support.read', 'reports.read')
GROUP BY c.capability
ORDER BY c.capability;

-- 8. Existing triggers on the tables 053 attaches to (name collisions fail the run).
SELECT c.relname AS table_name, t.tgname AS trigger_name
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN (
    'marketplace_admin_restrictions',
    'marketplace_business_verifications',
    'marketplace_listing_moderation',
    'marketplace_subscription_requests',
    'marketplace_finance_ledger',
    'marketplace_support_events',
    'marketplace_support_tickets',
    'marketplace_safety_requests'
  )
  AND NOT t.tgisinternal
ORDER BY c.relname, t.tgname;

-- 9. Required approval flag is unset.
SELECT
  coalesce(current_setting('zammarket.support_053_approved', true), '<unset>') AS support_053_flag;
