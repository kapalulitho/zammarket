-- ============================================================================
-- 053 support + notifications — verification (READ ONLY)
-- Run in the staging SQL Editor after 053. Changes nothing.
-- ============================================================================

-- 1. Notification table shape.
SELECT column_name, data_type, is_nullable, column_default
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'marketplace_notifications'
ORDER BY ordinal_position;
-- Expect recipient_id, title, body, module, page, target_kind, target_id,
-- dedupe_key, read_at and created_at.

-- 2. RLS and grants.
SELECT
  c.relrowsecurity AS rls_enabled,
  has_table_privilege('anon', 'public.marketplace_notifications', 'SELECT') AS anon_select,
  has_table_privilege('authenticated', 'public.marketplace_notifications', 'SELECT') AS auth_select,
  has_table_privilege('authenticated', 'public.marketplace_notifications', 'INSERT') AS auth_insert,
  has_column_privilege('authenticated', 'public.marketplace_notifications', 'read_at', 'UPDATE') AS auth_update_read_at,
  has_column_privilege('authenticated', 'public.marketplace_notifications', 'title', 'UPDATE') AS auth_update_title
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relname = 'marketplace_notifications';
-- Expect rls_enabled=true, anon_select=false, auth_select=true,
-- auth_insert=false, auth_update_read_at=true, auth_update_title=false.

SELECT polname, polpermissive, polcmd
FROM pg_policy pol
JOIN pg_class c ON c.oid = pol.polrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relname = 'marketplace_notifications'
ORDER BY polname;
-- Expect marketplace_notification_read (SELECT) and
-- marketplace_notification_mark (UPDATE), both permissive.

-- 3. Intake RPCs exist, are definer, pin an empty search_path, and are callable
--    by signed-in users only.
SELECT p.proname AS function_name,
       pg_get_function_identity_arguments(p.oid) AS arguments,
       p.prosecdef AS security_definer,
       coalesce(array_to_string(p.proconfig, '; '), '<none>') AS function_settings,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'prepare_safety_submission', 'my_safety_requests',
    'support_open', 'support_my_tickets', 'support_thread',
    'support_reply', 'support_close'
  )
ORDER BY p.proname;
-- Expect security_definer=true, search_path="", anon_execute=false,
-- authenticated_execute=true for every row.

-- 4. Internal helpers are not executable by clients.
SELECT p.proname AS function_name,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'marketplace_notify', 'marketplace_notify_admins',
    'marketplace_notification_restriction', 'marketplace_notification_verification',
    'marketplace_notification_listing_moderation', 'marketplace_notification_subscription',
    'marketplace_notification_finance', 'marketplace_notification_support_event',
    'marketplace_notification_support_ticket', 'marketplace_notification_safety'
  )
ORDER BY p.proname;
-- Expect anon_execute=false and authenticated_execute=false for every row.

-- 5. Fan-out triggers are installed.
SELECT c.relname AS table_name, t.tgname AS trigger_name, t.tgenabled
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND t.tgname IN (
    'a1_marketplace_notification_restriction',
    'a1_marketplace_notification_verification',
    'a1_marketplace_notification_listing_moderation',
    'a1_marketplace_notification_subscription',
    'a1_marketplace_notification_finance',
    'a1_marketplace_notification_support_event',
    'a1_marketplace_notification_support_ticket',
    'a1_marketplace_notification_safety'
  )
ORDER BY c.relname, t.tgname;
-- Expect 8 rows, every tgenabled = 'O'.

-- 6. Settings gates are unchanged by 053 (informational).
SELECT enforcement_enabled, finance_enabled, support_enabled, promotions_enabled
FROM public.marketplace_admin_settings
WHERE singleton;

-- 7. Existing intake and notification volume.
SELECT
  (SELECT count(*) FROM public.marketplace_safety_requests) AS safety_requests,
  (SELECT count(*) FROM public.marketplace_support_tickets) AS support_tickets,
  (SELECT count(*) FROM public.marketplace_support_events) AS support_events,
  (SELECT count(*) FROM public.marketplace_notifications) AS notifications;

-- 8. Hard checks. These raise if a guarantee is broken.
DO $$
DECLARE
  bad integer;
BEGIN
  IF to_regclass('public.marketplace_notifications') IS NULL THEN
    RAISE EXCEPTION 'FINDING: the notification table is missing';
  END IF;

  SELECT count(*) INTO bad
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public' AND c.relname = 'marketplace_notifications'
     AND NOT c.relrowsecurity;
  IF bad > 0 THEN
    RAISE EXCEPTION 'FINDING: notification RLS is not enabled';
  END IF;

  SELECT count(*) INTO bad
    FROM pg_proc p
   WHERE p.oid IN (
     to_regprocedure('public.prepare_safety_submission(text,text,text,text)'),
     to_regprocedure('public.my_safety_requests(integer)'),
     to_regprocedure('public.support_open(text,text,text)'),
     to_regprocedure('public.support_my_tickets(integer)'),
     to_regprocedure('public.support_thread(uuid)'),
     to_regprocedure('public.support_reply(uuid,text)'),
     to_regprocedure('public.support_close(uuid)')
   )
     AND (NOT p.prosecdef
          OR coalesce(array_to_string(p.proconfig, ','), '') <> 'search_path=""'
          OR has_function_privilege('anon', p.oid, 'EXECUTE')
          OR NOT has_function_privilege('authenticated', p.oid, 'EXECUTE'));
  IF bad > 0 THEN
    RAISE EXCEPTION 'FINDING: % intake RPC(s) are not definer/pinned or have wrong grants', bad;
  END IF;

  SELECT count(*) INTO bad
    FROM pg_proc p
   WHERE p.oid IN (
     to_regprocedure('public.marketplace_notify(uuid,text,text,text,text,text,text,text)'),
     to_regprocedure('public.marketplace_notify_admins(text,text,text,text,text,text,text,text)'),
     to_regprocedure('public.marketplace_notification_restriction()'),
     to_regprocedure('public.marketplace_notification_verification()'),
     to_regprocedure('public.marketplace_notification_listing_moderation()'),
     to_regprocedure('public.marketplace_notification_subscription()'),
     to_regprocedure('public.marketplace_notification_finance()'),
     to_regprocedure('public.marketplace_notification_support_event()'),
     to_regprocedure('public.marketplace_notification_support_ticket()'),
     to_regprocedure('public.marketplace_notification_safety()')
   )
     AND (has_function_privilege('anon', p.oid, 'EXECUTE')
          OR has_function_privilege('authenticated', p.oid, 'EXECUTE'));
  IF bad > 0 THEN
    RAISE EXCEPTION 'FINDING: % internal notification helper(s) are executable by clients', bad;
  END IF;

  SELECT count(*) INTO bad
    FROM pg_trigger t
   WHERE t.tgname IN (
     'a1_marketplace_notification_restriction',
     'a1_marketplace_notification_verification',
     'a1_marketplace_notification_listing_moderation',
     'a1_marketplace_notification_subscription',
     'a1_marketplace_notification_finance',
     'a1_marketplace_notification_support_event',
     'a1_marketplace_notification_support_ticket',
     'a1_marketplace_notification_safety'
   )
     AND t.tgenabled <> 'O';
  IF bad > 0 THEN
    RAISE EXCEPTION 'FINDING: % notification trigger(s) are disabled', bad;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public' AND tablename = 'marketplace_notifications'
       AND policyname = 'marketplace_notification_read'
  ) THEN
    RAISE EXCEPTION 'FINDING: the notification read policy is missing';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public' AND tablename = 'marketplace_notifications'
       AND policyname = 'marketplace_notification_mark'
  ) THEN
    RAISE EXCEPTION 'FINDING: the notification mark-read policy is missing';
  END IF;

  RAISE NOTICE 'OK: support intake and notification guarantees hold';
END;
$$;
