-- ============================================================================
-- ZamNexus 056 verification - READ ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- ============================================================================

SELECT
  EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'messages' AND column_name = 'read_at'
  ) AS read_receipt_column,
  to_regprocedure('public.mark_conversation_read(uuid,timestamptz)') IS NOT NULL
    AS read_function,
  (SELECT count(*) FROM pg_class
    WHERE relnamespace = 'public'::regnamespace
      AND relname IN ('message_notification_settings', 'message_notification_preferences')
      AND relrowsecurity) AS mute_tables_with_rls,
  (SELECT count(*) FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename IN ('message_notification_settings', 'message_notification_preferences')) AS mute_policies,
  (SELECT count(*) FROM pg_indexes
    WHERE schemaname = 'public' AND tablename = 'messages'
      AND indexname LIKE 'messages_unread%') AS unread_indexes,
  has_function_privilege('anon', 'public.mark_conversation_read(uuid,timestamptz)', 'EXECUTE')
    AS anon_can_mark_read,
  has_function_privilege('authenticated', 'public.mark_conversation_read(uuid,timestamptz)', 'EXECUTE')
    AS member_can_mark_read,
  position('c.buyer_id = caller OR c.seller_id = caller' IN pg_get_functiondef(
    'public.mark_conversation_read(uuid,timestamptz)'::regprocedure)) > 0
    AS participant_check_present;

-- Expected: read_receipt_column, read_function and member_can_mark_read true;
-- mute_tables_with_rls = 2; mute_policies = 2; unread_indexes = 2;
-- anon_can_mark_read false; participant_check_present true.
