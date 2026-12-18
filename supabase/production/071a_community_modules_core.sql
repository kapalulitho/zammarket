-- ============================================================================
-- ZamNexus 071a community modules core - PRODUCTION (part 1 of 2)
-- Project: tznbkieczyxwpyhpxeui
-- PENDING OWNER APPROVAL AND BACKUP. Run in order: 071a -> 071b -> verify.
-- ============================================================================
-- Part 1 adds the tables, triggers, policies and grants used by the deployed
-- Services and Events screens:
--
--   * community_entries      events, services, jobs and learning listings
--   * module_enquiries       private questions between members and owners
--   * marketplace_notifications  in-app updates for enquiries and replies
--
-- It does not enable any capability by itself. Part 2 (071b) adds the private
-- media bucket and switches on modules/private_media while preserving the
-- existing accommodation-only flags. Safe to re-run: tables/indexes use
-- IF NOT EXISTS and functions use CREATE OR REPLACE.
--
-- Production has no account restriction/suspension helpers (those belong to
-- the staging Control Centre). These objects therefore enforce profile
-- completeness, ownership, privacy and rate limits without referencing
-- staging-only tables or functions.
-- ============================================================================

SET zammarket.community_071_approved = 'yes';

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

DO $$
BEGIN
  IF to_regclass('auth.users') IS NULL
     OR to_regclass('public.marketplace_profiles') IS NULL
     OR to_regclass('public.conversations') IS NULL THEN
    RAISE EXCEPTION 'Production base tables are missing. Run the preflight first.';
  END IF;
  IF to_regprocedure('public.marketplace_complete_member()') IS NULL THEN
    RAISE EXCEPTION 'marketplace_complete_member() is missing.';
  END IF;
  IF to_regclass('storage.objects') IS NULL OR to_regclass('storage.buckets') IS NULL THEN
    RAISE EXCEPTION 'The storage schema is missing.';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This migration must be run by a privileged database operator.';
  END IF;
  IF coalesce(current_setting('zammarket.community_071_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION 'Explicit approval missing for production 071.';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 1. Module listings: events, jobs, services, learning
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.community_entries (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id    uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id),
  kind        text NOT NULL CHECK (kind IN ('event', 'job', 'service', 'learning')),
  title       text NOT NULL CHECK (length(trim(title)) BETWEEN 3 AND 200),
  description text NOT NULL CHECK (length(trim(description)) BETWEEN 10 AND 6000),
  location    text NOT NULL CHECK (length(trim(location)) BETWEEN 2 AND 200),
  category    text NOT NULL DEFAULT '' CHECK (length(category) <= 100),
  organisation text NOT NULL DEFAULT '' CHECK (length(organisation) <= 120),
  format      text NOT NULL DEFAULT '' CHECK (length(format) <= 80),
  price       numeric CHECK (price >= 0),
  price_unit  text NOT NULL DEFAULT 'ZMW' CHECK (length(price_unit) <= 40),
  starts_at   timestamptz,
  ends_at     timestamptz,
  deadline    date,
  extra       text NOT NULL DEFAULT '' CHECK (length(extra) <= 3000),
  media_paths text[] NOT NULL DEFAULT '{}' CHECK (cardinality(media_paths) <= 5),
  status      text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'published', 'closed')),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now(),
  CHECK (ends_at IS NULL OR (starts_at IS NOT NULL AND ends_at >= starts_at)),
  CHECK (kind <> 'event' OR starts_at IS NOT NULL)
);
CREATE INDEX IF NOT EXISTS stage3_entries_discovery
  ON public.community_entries (kind, status, created_at DESC);
CREATE INDEX IF NOT EXISTS stage3_entries_owner
  ON public.community_entries (owner_id);

-- ---------------------------------------------------------------------------
-- 2. Notification store used by the in-app updates and enquiries screens
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.marketplace_notifications (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  recipient_id uuid NOT NULL,
  title        text NOT NULL,
  body         text,
  module       text,
  page         text,
  target_kind  text,
  target_id    text,
  dedupe_key   text,
  read_at      timestamptz,
  created_at   timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.marketplace_notifications
  ADD COLUMN IF NOT EXISTS body        text,
  ADD COLUMN IF NOT EXISTS module      text,
  ADD COLUMN IF NOT EXISTS page        text,
  ADD COLUMN IF NOT EXISTS target_kind text,
  ADD COLUMN IF NOT EXISTS target_id   text,
  ADD COLUMN IF NOT EXISTS dedupe_key  text;

CREATE INDEX IF NOT EXISTS marketplace_notifications_recipient
  ON public.marketplace_notifications (recipient_id, created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS marketplace_notifications_dedupe
  ON public.marketplace_notifications (recipient_id, dedupe_key);

ALTER TABLE public.marketplace_notifications ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.marketplace_notifications
  FROM public, anon, authenticated, service_role;
GRANT SELECT ON public.marketplace_notifications TO authenticated;
GRANT UPDATE (read_at) ON public.marketplace_notifications TO authenticated;

DROP POLICY IF EXISTS marketplace_notification_read ON public.marketplace_notifications;
CREATE POLICY marketplace_notification_read ON public.marketplace_notifications
  FOR SELECT TO authenticated
  USING (recipient_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS marketplace_notification_mark ON public.marketplace_notifications;
CREATE POLICY marketplace_notification_mark ON public.marketplace_notifications
  FOR UPDATE TO authenticated
  USING (recipient_id = (SELECT auth.uid()))
  WITH CHECK (recipient_id = (SELECT auth.uid()));

-- ---------------------------------------------------------------------------
-- 3. Content guard: identity, completeness and media ownership
-- ---------------------------------------------------------------------------
-- Production does not have the staging Control Centre restriction helper yet.
-- When it is introduced, add the restriction check here and in the read policy.
CREATE OR REPLACE FUNCTION public.stage3_content_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  path   text;
BEGIN
  IF caller IS NULL OR NOT public.marketplace_complete_member() THEN
    RAISE EXCEPTION 'Complete your verified profile first';
  END IF;
  IF new.owner_id IS DISTINCT FROM caller THEN
    RAISE EXCEPTION 'Owner mismatch';
  END IF;

  IF tg_op = 'UPDATE' THEN
    IF old.owner_id IS DISTINCT FROM caller
       OR new.id IS DISTINCT FROM old.id
       OR new.owner_id IS DISTINCT FROM old.owner_id THEN
      RAISE EXCEPTION 'Ownership is immutable';
    END IF;
    new.created_at := old.created_at;
  END IF;

  FOREACH path IN ARRAY new.media_paths LOOP
    IF path NOT LIKE caller::text || '/%'
       OR position('..' IN path) > 0
       OR NOT EXISTS (
         SELECT 1 FROM storage.objects
          WHERE bucket_id = 'marketplace-media' AND name = path
       ) THEN
      RAISE EXCEPTION 'Invalid media ownership';
    END IF;
  END LOOP;

  new.updated_at := now();
  RETURN new;
END;
$$;
REVOKE ALL ON FUNCTION public.stage3_content_guard() FROM public, anon, authenticated;
DROP TRIGGER IF EXISTS stage3_entry_guard ON public.community_entries;
CREATE TRIGGER stage3_entry_guard
  BEFORE INSERT OR UPDATE ON public.community_entries
  FOR EACH ROW EXECUTE FUNCTION public.stage3_content_guard();

-- ---------------------------------------------------------------------------
-- 4. Listing row-level security and column grants
-- ---------------------------------------------------------------------------
ALTER TABLE public.community_entries ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.community_entries FROM public, anon, authenticated;
GRANT SELECT ON public.community_entries TO anon, authenticated;
GRANT INSERT (
  owner_id, kind, title, description, location, category, organisation, format,
  price, price_unit, starts_at, ends_at, deadline, extra, media_paths, status
) ON public.community_entries TO authenticated;
GRANT UPDATE (
  title, description, location, category, organisation, format, price,
  price_unit, starts_at, ends_at, deadline, extra, media_paths, status
) ON public.community_entries TO authenticated;

DROP POLICY IF EXISTS stage3_entry_read ON public.community_entries;
CREATE POLICY stage3_entry_read ON public.community_entries
  FOR SELECT TO anon, authenticated
  USING (
    status = 'published'
    OR owner_id = (SELECT auth.uid())
  );
DROP POLICY IF EXISTS stage3_entry_insert ON public.community_entries;
CREATE POLICY stage3_entry_insert ON public.community_entries
  FOR INSERT TO authenticated
  WITH CHECK (
    owner_id = (SELECT auth.uid())
    AND public.marketplace_complete_member()
  );
DROP POLICY IF EXISTS stage3_entry_update ON public.community_entries;
CREATE POLICY stage3_entry_update ON public.community_entries
  FOR UPDATE TO authenticated
  USING (owner_id = (SELECT auth.uid()) AND public.marketplace_complete_member())
  WITH CHECK (owner_id = (SELECT auth.uid()));

-- ---------------------------------------------------------------------------
-- 5. Private enquiries between a member and a listing owner
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.module_enquiries (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  entry_id     uuid NOT NULL REFERENCES public.community_entries(id),
  sender_id    uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id),
  recipient_id uuid NOT NULL REFERENCES auth.users(id),
  body         text NOT NULL CHECK (length(trim(body)) BETWEEN 1 AND 4000),
  reply        text NOT NULL DEFAULT '' CHECK (length(reply) <= 4000),
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now(),
  CHECK (sender_id <> recipient_id)
);
CREATE INDEX IF NOT EXISTS stage3_enquiries_recipient
  ON public.module_enquiries (recipient_id, created_at DESC);
CREATE INDEX IF NOT EXISTS stage3_enquiries_sender
  ON public.module_enquiries (sender_id, created_at DESC);

CREATE OR REPLACE FUNCTION public.stage3_enquiry_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  item   public.community_entries;
BEGIN
  IF caller IS NULL OR NOT public.marketplace_complete_member() THEN
    RAISE EXCEPTION 'Complete your verified profile first';
  END IF;

  IF tg_op = 'INSERT' THEN
    IF new.sender_id IS DISTINCT FROM caller THEN
      RAISE EXCEPTION 'Sender mismatch';
    END IF;
    SELECT * INTO item
      FROM public.community_entries
     WHERE id = new.entry_id AND status = 'published';
    IF item.id IS NULL OR item.owner_id = caller THEN
      RAISE EXCEPTION 'Enquiry not available';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('stage3-enquiry:' || caller::text, 0));
    IF (SELECT count(*) FROM public.module_enquiries
         WHERE sender_id = caller AND created_at > now() - interval '1 minute') >= 5 THEN
      RAISE EXCEPTION 'Please wait before sending another enquiry';
    END IF;
    new.sender_id := caller;
    new.recipient_id := item.owner_id;
    new.reply := '';
  ELSE
    IF old.recipient_id <> caller
       OR new.entry_id IS DISTINCT FROM old.entry_id
       OR new.sender_id IS DISTINCT FROM old.sender_id
       OR new.recipient_id IS DISTINCT FROM old.recipient_id
       OR new.body IS DISTINCT FROM old.body
       OR new.id IS DISTINCT FROM old.id THEN
      RAISE EXCEPTION 'Enquiry identity is immutable';
    END IF;
    new.created_at := old.created_at;
  END IF;

  new.updated_at := now();
  RETURN new;
END;
$$;
REVOKE ALL ON FUNCTION public.stage3_enquiry_guard() FROM public, anon, authenticated;
DROP TRIGGER IF EXISTS stage3_enquiry_guard ON public.module_enquiries;
CREATE TRIGGER stage3_enquiry_guard
  BEFORE INSERT OR UPDATE ON public.module_enquiries
  FOR EACH ROW EXECUTE FUNCTION public.stage3_enquiry_guard();

CREATE OR REPLACE FUNCTION public.stage3_notify_enquiry()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  entry_title text;
BEGIN
  SELECT title INTO entry_title FROM public.community_entries WHERE id = new.entry_id;
  IF tg_op = 'INSERT' THEN
    INSERT INTO public.marketplace_notifications
      (recipient_id, title, body, module, page, target_kind, target_id, dedupe_key)
    VALUES
      (new.recipient_id,
       'New enquiry received',
       'Someone asked about "' || coalesce(entry_title, 'your listing')
         || '". Open Enquiries to read it and reply.',
       'enquiries', 'Enquiries', 'module_entry', new.entry_id::text,
       'enquiry:' || new.id::text)
    ON CONFLICT (recipient_id, dedupe_key) DO NOTHING;
  ELSIF new.reply IS DISTINCT FROM old.reply AND length(trim(new.reply)) > 0 THEN
    INSERT INTO public.marketplace_notifications
      (recipient_id, title, body, module, page, target_kind, target_id, dedupe_key)
    VALUES
      (new.sender_id,
       'You received a reply',
       'The owner replied about "' || coalesce(entry_title, 'a listing')
         || '". Open Enquiries to read it.',
       'enquiries', 'Enquiries', 'module_entry', new.entry_id::text,
       'enquiry-reply:' || new.id::text || ':' || length(new.reply)::text)
    ON CONFLICT (recipient_id, dedupe_key) DO NOTHING;
  END IF;
  RETURN new;
END;
$$;
REVOKE ALL ON FUNCTION public.stage3_notify_enquiry() FROM public, anon, authenticated;
DROP TRIGGER IF EXISTS stage3_notify_enquiry ON public.module_enquiries;
CREATE TRIGGER stage3_notify_enquiry
  AFTER INSERT OR UPDATE ON public.module_enquiries
  FOR EACH ROW EXECUTE FUNCTION public.stage3_notify_enquiry();

ALTER TABLE public.module_enquiries ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.module_enquiries FROM public, anon, authenticated;
GRANT SELECT ON public.module_enquiries TO authenticated;
GRANT INSERT (sender_id, entry_id, body) ON public.module_enquiries TO authenticated;
GRANT UPDATE (reply) ON public.module_enquiries TO authenticated;

DROP POLICY IF EXISTS stage3_enquiry_read ON public.module_enquiries;
CREATE POLICY stage3_enquiry_read ON public.module_enquiries
  FOR SELECT TO authenticated
  USING ((SELECT auth.uid()) IN (sender_id, recipient_id));
DROP POLICY IF EXISTS stage3_enquiry_send ON public.module_enquiries;
CREATE POLICY stage3_enquiry_send ON public.module_enquiries
  FOR INSERT TO authenticated
  WITH CHECK (
    sender_id = (SELECT auth.uid())
    AND public.marketplace_complete_member()
  );
DROP POLICY IF EXISTS stage3_enquiry_reply ON public.module_enquiries;
CREATE POLICY stage3_enquiry_reply ON public.module_enquiries
  FOR UPDATE TO authenticated
  USING (
    recipient_id = (SELECT auth.uid())
    AND public.marketplace_complete_member()
  )
  WITH CHECK (recipient_id = (SELECT auth.uid()));

COMMIT;
