-- ============================================================================
-- ZamNexus 056 message receipts + alert muting - ONE-PASTE STAGING BUNDLE
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- Never run this against production tznbkieczyxwpyhpxeui.
-- ============================================================================
-- Use this after 052 and 053 are applied. 054/055 are independent.
-- Contains, in order:
--   1. read-only preflight (confirms the messaging tables and that 056 is absent)
--   2. the 056 migration with its explicit approval flag
--   3. read-only verification
-- 
-- Paste the whole file into the staging Supabase SQL Editor and run once.
-- Expected final notice: "OK: message receipt and alert guarantees hold".
-- This adds read receipts and per-conversation / master alert mutes.
-- It does not change message bodies, conversations or existing policies.
-- ============================================================================


-- ----------------------------------------------------------------------------
-- PART 1 - PREFLIGHT 056 (READ ONLY)
-- ----------------------------------------------------------------------------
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



-- ----------------------------------------------------------------------------
-- PART 2 - APPLY 056
-- ----------------------------------------------------------------------------
set zammarket.messages_056_approved = 'yes';

-- ============================================================================
-- ZamNexus 056 message receipts and alert muting
-- STAGING ONLY. DO NOT RUN AGAINST PRODUCTION.
-- ============================================================================
-- The Messages screen already reads message receipts and alert preferences, but
-- those objects never reached staging. Every inbox load therefore logged 404s
-- and the mute switches could not save. This migration installs the missing,
-- additive pieces:
--
--   1. messages.read_at records when the recipient opened a message. Only the
--      recipient can set it, and only through a definer function.
--   2. message_notification_settings lets a participant mute one conversation.
--   3. message_notification_preferences is the master mute for message alerts.
--      Messages are never suppressed; only the alert is.
--   4. updated_at is maintained by trigger on both preference tables.
--
-- Run order:
--   1. 047 -> owner bootstrap -> 048 -> 049 -> 050 -> 051 (already applied)
--   2. 052 -> 053 (already applied). 054/055 are independent.
--   3. This file, in one session after:
--        set zammarket.messages_056_approved = 'yes';
--   4. 056_message_receipts_VERIFY_READ_ONLY.sql
--
-- This migration is additive. It does not alter message bodies, conversation
-- membership, listing data or any existing policy.
-- ============================================================================

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $$
BEGIN
  IF to_regclass('public.conversations') IS NULL OR to_regclass('public.messages') IS NULL THEN
    RAISE EXCEPTION 'Run 009/010 first: the messaging tables are missing.';
  END IF;
  IF coalesce(current_setting('zammarket.messages_056_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION
      'Explicit approval missing. Run: set zammarket.messages_056_approved = ''yes'';';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This migration must be run by a privileged database operator.';
  END IF;
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'messages' AND column_name = 'read_at'
  ) OR to_regclass('public.message_notification_settings') IS NOT NULL THEN
    RAISE EXCEPTION '056 already applied. Use the verification script.';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 1. Read receipt column and unread indexes
-- ---------------------------------------------------------------------------
ALTER TABLE public.messages ADD COLUMN IF NOT EXISTS read_at timestamptz;

CREATE INDEX IF NOT EXISTS messages_unread_by_recipient
  ON public.messages (conversation_id, sender_id, created_at)
  WHERE read_at IS NULL;
CREATE INDEX IF NOT EXISTS messages_unread_recent
  ON public.messages (created_at DESC)
  WHERE read_at IS NULL;

-- ---------------------------------------------------------------------------
-- 2. Mark a thread read as the recipient only
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.mark_conversation_read(
  p_conversation_id uuid,
  p_through timestamptz DEFAULT now()
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := (SELECT auth.uid());
  cutoff timestamptz := least(coalesce(p_through, now()), now());
  changed integer := 0;
BEGIN
  IF caller IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.' USING ERRCODE = '28000';
  END IF;
  IF p_conversation_id IS NULL THEN
    RAISE EXCEPTION 'Conversation is required.' USING ERRCODE = '22023';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.conversations c
     WHERE c.id = p_conversation_id
       AND (c.buyer_id = caller OR c.seller_id = caller)
  ) THEN
    RAISE EXCEPTION 'You are not part of this conversation.' USING ERRCODE = '42501';
  END IF;

  UPDATE public.messages
     SET read_at = now()
   WHERE conversation_id = p_conversation_id
     AND sender_id <> caller
     AND read_at IS NULL
     AND created_at <= cutoff;

  GET DIAGNOSTICS changed = ROW_COUNT;
  RETURN changed;
END;
$$;

REVOKE ALL ON FUNCTION public.mark_conversation_read(uuid, timestamptz) FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.mark_conversation_read(uuid, timestamptz) TO authenticated;

-- ---------------------------------------------------------------------------
-- 3. Per-conversation mute
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.message_notification_settings (
  user_id         uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
  muted           boolean NOT NULL DEFAULT false,
  updated_at      timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, conversation_id)
);

ALTER TABLE public.message_notification_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.message_notification_settings FROM public, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.message_notification_settings TO authenticated;

CREATE POLICY message_notification_owner ON public.message_notification_settings
  FOR ALL TO authenticated
  USING (
    user_id = (SELECT auth.uid())
    AND EXISTS (
      SELECT 1 FROM public.conversations c
       WHERE c.id = conversation_id
         AND (SELECT auth.uid()) IN (c.buyer_id, c.seller_id)
    )
  )
  WITH CHECK (
    user_id = (SELECT auth.uid())
    AND EXISTS (
      SELECT 1 FROM public.conversations c
       WHERE c.id = conversation_id
         AND (SELECT auth.uid()) IN (c.buyer_id, c.seller_id)
    )
  );

-- ---------------------------------------------------------------------------
-- 4. Master mute for message alerts
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.message_notification_preferences (
  user_id    uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  muted      boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.message_notification_preferences ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.message_notification_preferences FROM public, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.message_notification_preferences TO authenticated;

CREATE POLICY message_notification_preference_owner ON public.message_notification_preferences
  FOR ALL TO authenticated
  USING (user_id = (SELECT auth.uid()))
  WITH CHECK (user_id = (SELECT auth.uid()));

-- ---------------------------------------------------------------------------
-- 5. Keep updated_at honest
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.touch_message_notification_row()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.touch_message_notification_row() FROM public, anon, authenticated;

CREATE TRIGGER touch_message_notification_settings
  BEFORE UPDATE ON public.message_notification_settings
  FOR EACH ROW EXECUTE FUNCTION public.touch_message_notification_row();
CREATE TRIGGER touch_message_notification_preferences
  BEFORE UPDATE ON public.message_notification_preferences
  FOR EACH ROW EXECUTE FUNCTION public.touch_message_notification_row();

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'messages' AND column_name = 'read_at'
  ) THEN
    RAISE EXCEPTION 'read_at was not added.';
  END IF;
  IF (SELECT count(*) FROM pg_class
       WHERE relnamespace = 'public'::regnamespace
         AND relname IN ('message_notification_settings', 'message_notification_preferences')
         AND relrowsecurity) <> 2 THEN
    RAISE EXCEPTION 'Message preference tables must exist with RLS enabled.';
  END IF;
  IF has_function_privilege('anon', 'public.mark_conversation_read(uuid,timestamptz)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Anonymous users must not mark messages read.';
  END IF;
  RAISE NOTICE 'OK: message receipt and alert guarantees hold';
END;
$$;

COMMIT;

-- ============================================================================
-- Rollback (staging only; removes receipts and alert preferences, not messages):
--   begin;
--   drop trigger if exists touch_message_notification_preferences on public.message_notification_preferences;
--   drop trigger if exists touch_message_notification_settings on public.message_notification_settings;
--   drop function if exists public.touch_message_notification_row();
--   drop table if exists public.message_notification_preferences;
--   drop table if exists public.message_notification_settings;
--   drop function if exists public.mark_conversation_read(uuid,timestamptz);
--   drop index if exists public.messages_unread_recent;
--   drop index if exists public.messages_unread_by_recipient;
--   alter table public.messages drop column if exists read_at;
--   commit;
-- ============================================================================



-- ----------------------------------------------------------------------------
-- PART 3 - VERIFY 056 (READ ONLY)
-- ----------------------------------------------------------------------------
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

