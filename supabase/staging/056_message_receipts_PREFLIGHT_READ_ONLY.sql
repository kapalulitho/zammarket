-- ============================================================================
-- ZamNexus 056 preflight - READ ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- ============================================================================

SELECT
  to_regclass('public.conversations') IS NOT NULL AS conversations,
  to_regclass('public.messages') IS NOT NULL AS messages,
  EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'messages' AND column_name = 'read_at'
  ) AS read_receipt_already_present,
  to_regclass('public.message_notification_settings') IS NULL AS mute_tables_absent,
  to_regprocedure('public.mark_conversation_read(uuid,timestamptz)') IS NULL AS read_function_absent,
  (SELECT count(*) FROM public.messages) AS message_rows,
  current_user NOT IN ('anon', 'authenticated') AS privileged_operator;

-- Expected: conversations, messages, mute_tables_absent, read_function_absent
-- and privileged_operator true; read_receipt_already_present false.
