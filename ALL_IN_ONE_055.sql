-- ============================================================================
-- ZamNexus 055 community modules - ONE-PASTE STAGING BUNDLE
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- Never run this against production tznbkieczyxwpyhpxeui.
-- ============================================================================
-- Use this after 052 and 053 are applied. 054 is independent.
-- Contains, in order:
--   1. read-only preflight (confirms 052/053 and that 055 is absent)
--   2. the 055 migration with its explicit approval flag
--   3. read-only verification
-- 
-- Paste the whole file into the staging Supabase SQL Editor and run once.
-- Expected final notice: "OK: community module guarantees hold".
-- This turns on Events, Jobs, Services and Learning posting, private
-- enquiries, notifications and the private marketplace-media bucket.
-- It does not publish anything by itself: a listing is public only when its
-- owner chooses "Publish publicly".
-- ============================================================================


-- ----------------------------------------------------------------------------
-- PART 1 - PREFLIGHT 055 (READ ONLY)
-- ----------------------------------------------------------------------------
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



-- ----------------------------------------------------------------------------
-- PART 2 - APPLY 055
-- ----------------------------------------------------------------------------
set zammarket.community_055_approved = 'yes';

-- ============================================================================
-- ZamNexus 055 community modules - events, jobs, services, learning
-- STAGING ONLY. DO NOT RUN AGAINST PRODUCTION.
-- ============================================================================
-- The app already renders Events, Jobs, Services and Learning, but their
-- tables never reached staging: every one of those pages showed "Not open yet".
-- This migration installs the module store the app expects, under the same
-- guarantees as the rest of the marketplace:
--
--   1. A signed-in member with a complete, verified profile can post a module
--      listing. Drafts are private; published listings are public.
--   2. A restricted or suspended account cannot post, reply or send an
--      enquiry. Nothing already published is deleted; the owner can still
--      close their own listing.
--   3. Enquiries are private between sender and recipient. Each side sees only
--      its own thread.
--   4. Enquiries and replies raise a normal in-app notification through the
--      existing notification fan-out, so nothing depends on email.
--   5. Photos stay in a private bucket; only the owner and readers of a
--      published listing can obtain them.
--
-- Run order:
--   1. 047 -> owner bootstrap -> 048 -> 049 -> 050 -> 051 (already applied)
--   2. 052 -> 053 (already applied). 054 is independent and may run before or
--      after this file.
--   3. This file, in one session after:
--        set zammarket.community_055_approved = 'yes';
--   4. 055_community_modules_VERIFY_READ_ONLY.sql
--
-- This migration is additive. It drops no table, deletes no row and changes no
-- existing policy. It does not enable payments or advertising.
-- ============================================================================

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $$
BEGIN
  IF to_regclass('public.marketplace_notifications') IS NULL
     OR to_regprocedure('public.marketplace_notify(uuid,text,text,text,text,text,text,text)') IS NULL THEN
    RAISE EXCEPTION 'Run 053 first: the notification fan-out is missing.';
  END IF;
  IF to_regprocedure('public.account_restricted(uuid)') IS NULL
     OR to_regprocedure('public.account_suspended(uuid)') IS NULL THEN
    RAISE EXCEPTION 'Run 052 first: the account-state helpers are missing.';
  END IF;
  IF to_regprocedure('public.marketplace_complete_member()') IS NULL THEN
    RAISE EXCEPTION 'Run 009/010 first: the member-completeness helper is missing.';
  END IF;
  IF to_regclass('storage.objects') IS NULL OR to_regclass('storage.buckets') IS NULL THEN
    RAISE EXCEPTION 'The storage schema is missing.';
  END IF;
  IF coalesce(current_setting('zammarket.community_055_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION
      'Explicit approval missing. Run: set zammarket.community_055_approved = ''yes'';';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This migration must be run by a privileged database operator.';
  END IF;
  IF to_regclass('public.community_entries') IS NOT NULL THEN
    RAISE EXCEPTION '055 already applied (community_entries exists). Use the verification script.';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 1. Module listings: events, jobs, services, learning
-- ---------------------------------------------------------------------------
CREATE TABLE public.community_entries (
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
CREATE INDEX stage3_entries_discovery ON public.community_entries (kind, status, created_at DESC);
CREATE INDEX stage3_entries_owner ON public.community_entries (owner_id);

-- ---------------------------------------------------------------------------
-- 2. Seller storefront record (used by the seller profile screen)
-- ---------------------------------------------------------------------------
CREATE TABLE public.seller_shops (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id    uuid NOT NULL UNIQUE DEFAULT auth.uid() REFERENCES auth.users(id),
  slug        text NOT NULL UNIQUE CHECK (slug ~ '^[a-z0-9][a-z0-9-]{2,59}$'),
  name        text NOT NULL CHECK (length(trim(name)) BETWEEN 3 AND 80),
  description text NOT NULL CHECK (length(trim(description)) BETWEEN 10 AND 3000),
  location    text NOT NULL CHECK (length(trim(location)) BETWEEN 2 AND 200),
  hours       text NOT NULL DEFAULT '' CHECK (length(hours) <= 500),
  policies    text NOT NULL DEFAULT '' CHECK (length(policies) <= 2000),
  media_paths text[] NOT NULL DEFAULT '{}' CHECK (cardinality(media_paths) <= 1),
  status      text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'published', 'closed')),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- 3. Content guard: identity, completeness, restriction, media ownership
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.stage3_content_guard()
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
  IF coalesce(public.account_restricted(caller), false) AND (tg_op = 'INSERT' OR new.status <> 'closed') THEN
    RAISE EXCEPTION 'Your account is restricted. Open Safety to review the reason or appeal.';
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
CREATE TRIGGER stage3_entry_guard
  BEFORE INSERT OR UPDATE ON public.community_entries
  FOR EACH ROW EXECUTE FUNCTION public.stage3_content_guard();
CREATE TRIGGER stage3_shop_guard
  BEFORE INSERT OR UPDATE ON public.seller_shops
  FOR EACH ROW EXECUTE FUNCTION public.stage3_content_guard();

-- ---------------------------------------------------------------------------
-- 4. Row-level security and column grants
-- ---------------------------------------------------------------------------
ALTER TABLE public.community_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.seller_shops ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.community_entries, public.seller_shops FROM public, anon, authenticated;
GRANT SELECT ON public.community_entries, public.seller_shops TO anon, authenticated;
GRANT INSERT (
  owner_id, kind, title, description, location, category, organisation, format,
  price, price_unit, starts_at, ends_at, deadline, extra, media_paths, status
) ON public.community_entries TO authenticated;
GRANT UPDATE (
  title, description, location, category, organisation, format, price,
  price_unit, starts_at, ends_at, deadline, extra, media_paths, status
) ON public.community_entries TO authenticated;
GRANT INSERT (
  owner_id, slug, name, description, location, hours, policies, media_paths, status
) ON public.seller_shops TO authenticated;
GRANT UPDATE (
  slug, name, description, location, hours, policies, media_paths, status
) ON public.seller_shops TO authenticated;

CREATE POLICY stage3_entry_read ON public.community_entries
  FOR SELECT TO anon, authenticated
  USING (
    (status = 'published' AND NOT coalesce(public.account_suspended(owner_id), false))
    OR owner_id = (SELECT auth.uid())
  );
CREATE POLICY stage3_entry_insert ON public.community_entries
  FOR INSERT TO authenticated
  WITH CHECK (
    owner_id = (SELECT auth.uid())
    AND public.marketplace_complete_member()
  );
CREATE POLICY stage3_entry_update ON public.community_entries
  FOR UPDATE TO authenticated
  USING (owner_id = (SELECT auth.uid()) AND public.marketplace_complete_member())
  WITH CHECK (owner_id = (SELECT auth.uid()));

CREATE POLICY stage3_shop_read ON public.seller_shops
  FOR SELECT TO anon, authenticated
  USING (
    (status = 'published' AND NOT coalesce(public.account_suspended(owner_id), false))
    OR owner_id = (SELECT auth.uid())
  );
CREATE POLICY stage3_shop_insert ON public.seller_shops
  FOR INSERT TO authenticated
  WITH CHECK (
    owner_id = (SELECT auth.uid())
    AND public.marketplace_complete_member()
  );
CREATE POLICY stage3_shop_update ON public.seller_shops
  FOR UPDATE TO authenticated
  USING (owner_id = (SELECT auth.uid()) AND public.marketplace_complete_member())
  WITH CHECK (owner_id = (SELECT auth.uid()));

-- ---------------------------------------------------------------------------
-- 5. Private enquiries between a member and a listing owner
-- ---------------------------------------------------------------------------
CREATE TABLE public.module_enquiries (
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
CREATE INDEX stage3_enquiries_recipient ON public.module_enquiries (recipient_id, created_at DESC);
CREATE INDEX stage3_enquiries_sender ON public.module_enquiries (sender_id, created_at DESC);

CREATE FUNCTION public.stage3_enquiry_guard()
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
  IF coalesce(public.account_restricted(caller), false) THEN
    RAISE EXCEPTION 'Your account is restricted. Open Safety to review the reason or appeal.';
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
CREATE TRIGGER stage3_enquiry_guard
  BEFORE INSERT OR UPDATE ON public.module_enquiries
  FOR EACH ROW EXECUTE FUNCTION public.stage3_enquiry_guard();

CREATE FUNCTION public.stage3_notify_enquiry()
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
    PERFORM public.marketplace_notify(
      new.recipient_id,
      'New enquiry received',
      'Someone asked about "' || coalesce(entry_title, 'your listing')
        || '". Open Enquiries to read it and reply.',
      'enquiries', 'Enquiries', 'module_entry', new.entry_id::text,
      'enquiry:' || new.id::text
    );
  ELSIF new.reply IS DISTINCT FROM old.reply AND length(trim(new.reply)) > 0 THEN
    PERFORM public.marketplace_notify(
      new.sender_id,
      'You received a reply',
      'The owner replied about "' || coalesce(entry_title, 'a listing')
        || '". Open Enquiries to read it.',
      'enquiries', 'Enquiries', 'module_entry', new.entry_id::text,
      'enquiry-reply:' || new.id::text || ':' || length(new.reply)::text
    );
  END IF;
  RETURN new;
END;
$$;
REVOKE ALL ON FUNCTION public.stage3_notify_enquiry() FROM public, anon, authenticated;
CREATE TRIGGER stage3_notify_enquiry
  AFTER INSERT OR UPDATE ON public.module_enquiries
  FOR EACH ROW EXECUTE FUNCTION public.stage3_notify_enquiry();

ALTER TABLE public.module_enquiries ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.module_enquiries FROM public, anon, authenticated;
GRANT SELECT ON public.module_enquiries TO authenticated;
GRANT INSERT (sender_id, entry_id, body) ON public.module_enquiries TO authenticated;
GRANT UPDATE (reply) ON public.module_enquiries TO authenticated;

CREATE POLICY stage3_enquiry_read ON public.module_enquiries
  FOR SELECT TO authenticated
  USING ((SELECT auth.uid()) IN (sender_id, recipient_id));
CREATE POLICY stage3_enquiry_send ON public.module_enquiries
  FOR INSERT TO authenticated
  WITH CHECK (
    sender_id = (SELECT auth.uid())
    AND public.marketplace_complete_member()
  );
CREATE POLICY stage3_enquiry_reply ON public.module_enquiries
  FOR UPDATE TO authenticated
  USING (
    recipient_id = (SELECT auth.uid())
    AND public.marketplace_complete_member()
  )
  WITH CHECK (recipient_id = (SELECT auth.uid()));

-- ---------------------------------------------------------------------------
-- 6. Private module photos
-- ---------------------------------------------------------------------------
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'marketplace-media', 'marketplace-media', false, 5242880,
  ARRAY['image/jpeg', 'image/png', 'image/webp']
)
ON CONFLICT (id) DO NOTHING;

CREATE FUNCTION public.stage3_media_visible(p_path text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.community_entries e
     WHERE p_path = ANY (e.media_paths) AND e.status = 'published'
  ) OR EXISTS (
    SELECT 1 FROM public.seller_shops s
     WHERE p_path = ANY (s.media_paths) AND s.status = 'published'
  )
$$;
REVOKE ALL ON FUNCTION public.stage3_media_visible(text) FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.stage3_media_visible(text) TO anon, authenticated;

CREATE POLICY stage3_media_read ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (
    bucket_id = 'marketplace-media'
    AND (
      (storage.foldername(name))[1] = (SELECT auth.uid())::text
      OR public.stage3_media_visible(name)
    )
  );
CREATE POLICY stage3_media_read_guard ON storage.objects AS RESTRICTIVE
  FOR SELECT TO anon, authenticated
  USING (
    bucket_id <> 'marketplace-media'
    OR (storage.foldername(name))[1] = (SELECT auth.uid())::text
    OR public.stage3_media_visible(name)
  );
CREATE POLICY stage3_media_insert ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'marketplace-media'
    AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
    AND public.marketplace_complete_member()
  );
CREATE POLICY stage3_media_insert_guard ON storage.objects AS RESTRICTIVE
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id <> 'marketplace-media'
    OR (
      (storage.foldername(name))[1] = (SELECT auth.uid())::text
      AND name NOT LIKE '%..%'
      AND public.marketplace_complete_member()
    )
  );
CREATE POLICY stage3_media_no_overwrite ON storage.objects AS RESTRICTIVE
  FOR UPDATE TO authenticated
  USING (bucket_id <> 'marketplace-media')
  WITH CHECK (bucket_id <> 'marketplace-media');
CREATE POLICY stage3_media_no_delete ON storage.objects AS RESTRICTIVE
  FOR DELETE TO authenticated
  USING (bucket_id <> 'marketplace-media');

-- ---------------------------------------------------------------------------
-- 7. Capability probe used by the app
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.stage3_capabilities()
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT jsonb_build_object(
    'version', 2,
    'private_media', true,
    'modules', true,
    'storefronts', true
  )
$$;
REVOKE ALL ON FUNCTION public.stage3_capabilities() FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.stage3_capabilities() TO anon, authenticated;

-- ---------------------------------------------------------------------------
-- 8. Hard guarantees
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_def text;
BEGIN
  IF (SELECT count(*) FROM pg_class
       WHERE relnamespace = 'public'::regnamespace
         AND relname IN ('community_entries', 'seller_shops', 'module_enquiries')
         AND relrowsecurity) <> 3 THEN
    RAISE EXCEPTION 'Module tables must exist with row-level security enabled.';
  END IF;

  IF (SELECT count(*) FROM pg_policies
       WHERE schemaname = 'public'
         AND tablename IN ('community_entries', 'seller_shops', 'module_enquiries')) < 9 THEN
    RAISE EXCEPTION 'Module access policies are incomplete.';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM storage.buckets WHERE id = 'marketplace-media' AND NOT public) THEN
    RAISE EXCEPTION 'The private marketplace-media bucket is missing.';
  END IF;

  IF has_table_privilege('anon', 'public.module_enquiries', 'SELECT')
     OR has_table_privilege('anon', 'public.community_entries', 'INSERT') THEN
    RAISE EXCEPTION 'Anonymous users must not read enquiries or write listings.';
  END IF;

  IF NOT has_column_privilege('authenticated', 'public.community_entries', 'title', 'INSERT') THEN
    RAISE EXCEPTION 'Signed-in members must be able to post listings.';
  END IF;

  v_def := public.stage3_capabilities()::text;
  IF position('"version": 2' IN v_def) = 0 OR position('private_media' IN v_def) = 0 THEN
    RAISE EXCEPTION 'The capability probe does not advertise the installed modules.';
  END IF;

  RAISE NOTICE 'OK: community module guarantees hold';
END;
$$;

COMMIT;

-- ============================================================================
-- Rollback (staging only; destroys module listings, enquiries and photos):
--   begin;
--   drop policy if exists stage3_media_no_delete on storage.objects;
--   drop policy if exists stage3_media_no_overwrite on storage.objects;
--   drop policy if exists stage3_media_insert_guard on storage.objects;
--   drop policy if exists stage3_media_insert on storage.objects;
--   drop policy if exists stage3_media_read_guard on storage.objects;
--   drop policy if exists stage3_media_read on storage.objects;
--   drop function if exists public.stage3_media_visible(text);
--   drop function if exists public.stage3_capabilities();
--   drop table if exists public.module_enquiries;
--   drop table if exists public.seller_shops;
--   drop table if exists public.community_entries;
--   delete from storage.buckets where id = 'marketplace-media';
--   commit;
-- ============================================================================



-- ----------------------------------------------------------------------------
-- PART 3 - VERIFY 055 (READ ONLY)
-- ----------------------------------------------------------------------------
-- ============================================================================
-- ZamNexus 055 verification - READ ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- ============================================================================

SELECT
  to_regclass('public.community_entries') IS NOT NULL AS module_listings,
  to_regclass('public.seller_shops') IS NOT NULL AS storefronts,
  to_regclass('public.module_enquiries') IS NOT NULL AS private_enquiries,
  to_regprocedure('public.stage3_capabilities()') IS NOT NULL AS capability_probe,
  (public.stage3_capabilities() ->> 'version')::int = 2 AS capability_version,
  (public.stage3_capabilities() ->> 'private_media')::boolean AS private_media,
  (SELECT count(*) FROM pg_class
    WHERE relnamespace = 'public'::regnamespace
      AND relname IN ('community_entries', 'seller_shops', 'module_enquiries')
      AND relrowsecurity) AS tables_with_rls,
  (SELECT count(*) FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename IN ('community_entries', 'seller_shops', 'module_enquiries')) AS module_policies,
  EXISTS (SELECT 1 FROM storage.buckets WHERE id = 'marketplace-media' AND NOT public) AS private_bucket,
  (SELECT count(*) FROM pg_policies
    WHERE schemaname = 'storage' AND tablename = 'objects'
      AND policyname LIKE 'stage3_media_%') AS media_policies,
  has_table_privilege('anon', 'public.community_entries', 'INSERT') AS anon_can_post,
  has_column_privilege('authenticated', 'public.community_entries', 'title', 'INSERT') AS member_can_post,
  has_table_privilege('anon', 'public.module_enquiries', 'SELECT') AS anon_reads_enquiries,
  position('marketplace_complete_member' IN pg_get_functiondef(
    'public.stage3_content_guard()'::regprocedure)) > 0 AS guard_requires_complete_profile,
  position('account_restricted' IN pg_get_functiondef(
    'public.stage3_content_guard()'::regprocedure)) > 0 AS guard_blocks_restricted,
  position('account_restricted' IN pg_get_functiondef(
    'public.stage3_enquiry_guard()'::regprocedure)) > 0 AS enquiry_guard_blocks_restricted;

-- Expected: module_listings, storefronts, private_enquiries, capability_probe,
-- capability_version, private_media, private_bucket true; tables_with_rls = 3;
-- module_policies >= 9; media_policies = 6; anon_can_post false;
-- member_can_post true; anon_reads_enquiries false;
-- guard_requires_complete_profile, guard_blocks_restricted and
-- enquiry_guard_blocks_restricted true.

