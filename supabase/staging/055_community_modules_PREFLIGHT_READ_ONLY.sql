-- ============================================================================
-- ZamNexus 055 preflight - READ ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- ============================================================================
-- Run before 055. It changes nothing.
-- ============================================================================

SELECT
  to_regclass('public.marketplace_notifications') IS NOT NULL AS notifications_ready,
  to_regprocedure('public.marketplace_notify(uuid,text,text,text,text,text,text,text)') IS NOT NULL
    AS notification_fanout,
  to_regprocedure('public.account_restricted(uuid)') IS NOT NULL AS restriction_helper,
  to_regprocedure('public.account_suspended(uuid)') IS NOT NULL AS suspension_helper,
  to_regprocedure('public.marketplace_complete_member()') IS NOT NULL AS member_helper,
  to_regclass('public.community_entries') IS NULL AS modules_not_applied,
  to_regprocedure('public.stage3_capabilities()') IS NULL AS capability_not_applied,
  EXISTS (SELECT 1 FROM storage.buckets WHERE id = 'marketplace-media') AS media_bucket_exists,
  (SELECT count(*) FROM storage.buckets) AS storage_buckets,
  current_user NOT IN ('anon', 'authenticated') AS privileged_operator;

-- Expected: notifications_ready, notification_fanout, restriction_helper,
-- suspension_helper, member_helper true; modules_not_applied and
-- capability_not_applied true; privileged_operator true.
-- media_bucket_exists may be false; 055 creates the private bucket.
