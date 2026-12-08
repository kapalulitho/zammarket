-- PENDING APPROVAL — revision 2. Additive message read receipts and notification muting.
-- Requires the existing conversations/messages tables and participant RLS from 001/010.
-- It does not alter message bodies, conversation membership, listing data or any
-- existing policy. Nothing here is applied to production or staging.
--
-- Revision 2 changes:
--   1. The read RPC accepts an optional "seen through" cutoff, so a message that
--      arrives between rendering and the RPC call is not silently marked read.
--   2. A participant check prevents muting a conversation the caller is not in.
--   3. An extra partial index supports the global unread badge query.
--   4. updated_at is maintained by trigger on both notification tables.
--   5. Verification queries cover policies, indexes and function security.
--
-- Apply order: run the read-only preflight below first, confirm a backup, then
-- run this file as one transaction in the Supabase SQL Editor.

-- Read-only preflight (run separately, not part of the transaction):
--   select column_name, data_type from information_schema.columns
--    where table_schema='public' and table_name='messages' order by ordinal_position;
--   select to_regclass('public.conversations'), to_regclass('public.messages');
--   select count(*) as messages_total from public.messages; -- read_at is expected to be absent
--   select has_table_privilege('authenticated','public.messages','UPDATE') as client_update,
--          has_table_privilege('authenticated','public.conversations','SELECT') as client_read;

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- 1. Read receipt column. NULL means "not yet opened by the recipient".
--    Clients already hold table-level SELECT plus a column-scoped INSERT grant and
--    no UPDATE grant, so read_at can only be written by the definer function below.
ALTER TABLE public.messages ADD COLUMN IF NOT EXISTS read_at timestamptz;

-- Per-conversation unread lookup (the thread badge and mark-read call).
CREATE INDEX IF NOT EXISTS messages_unread_by_recipient
  ON public.messages(conversation_id, sender_id, created_at)
  WHERE read_at IS NULL;
-- Global unread badge lookup (newest unread rows across every conversation).
CREATE INDEX IF NOT EXISTS messages_unread_recent
  ON public.messages(created_at DESC)
  WHERE read_at IS NULL;

-- 2. Mark every message the caller received in one conversation as read.
--    Only a participant may mark a thread, and only the other side's messages
--    change. The caller's own sent messages are never rewritten.
--    p_through defaults to now() but the client can pass the newest message time
--    it actually rendered; later arrivals then stay unread.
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

-- 3. Per-conversation notification mute. Muting only affects alerts; the
--    conversation and its messages stay fully available.
CREATE TABLE IF NOT EXISTS public.message_notification_settings (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
  muted boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, conversation_id)
);

ALTER TABLE public.message_notification_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.message_notification_settings FROM public, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.message_notification_settings TO authenticated;

DROP POLICY IF EXISTS message_notification_owner ON public.message_notification_settings;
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

-- 4. Master mute for every message alert. Messages still arrive.
CREATE TABLE IF NOT EXISTS public.message_notification_preferences (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  muted boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.message_notification_preferences ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.message_notification_preferences FROM public, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.message_notification_preferences TO authenticated;

DROP POLICY IF EXISTS message_notification_preference_owner ON public.message_notification_preferences;
CREATE POLICY message_notification_preference_owner ON public.message_notification_preferences
  FOR ALL TO authenticated
  USING (user_id = (SELECT auth.uid()))
  WITH CHECK (user_id = (SELECT auth.uid()));

-- 5. Keep updated_at honest regardless of which client writes the row.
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

DROP TRIGGER IF EXISTS touch_message_notification_settings ON public.message_notification_settings;
CREATE TRIGGER touch_message_notification_settings
  BEFORE UPDATE ON public.message_notification_settings
  FOR EACH ROW EXECUTE FUNCTION public.touch_message_notification_row();

DROP TRIGGER IF EXISTS touch_message_notification_preferences ON public.message_notification_preferences;
CREATE TRIGGER touch_message_notification_preferences
  BEFORE UPDATE ON public.message_notification_preferences
  FOR EACH ROW EXECUTE FUNCTION public.touch_message_notification_row();

COMMIT;

-- Verification after commit (read-only):
--   select column_name from information_schema.columns
--    where table_schema='public' and table_name='messages' and column_name='read_at';
--   select p.proname, p.prosecdef, pg_get_function_identity_arguments(p.oid) as args
--    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
--    where n.nspname='public' and p.proname='mark_conversation_read';
--   select indexname from pg_indexes
--    where schemaname='public' and tablename='messages' and indexname like 'messages_unread%';
--   select tablename, rowsecurity from pg_tables
--    where schemaname='public' and tablename like 'message_notification%';
--   select policyname, cmd, qual, with_check from pg_policies
--    where schemaname='public' and tablename like 'message_notification%';
--   select has_function_privilege('anon','public.mark_conversation_read(uuid,timestamptz)','EXECUTE') as anon_exec,
--          has_function_privilege('authenticated','public.mark_conversation_read(uuid,timestamptz)','EXECUTE') as auth_exec;
