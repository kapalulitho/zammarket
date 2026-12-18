-- ============================================================================
-- ZamNexus 071b community modules media and capability - PRODUCTION (part 2 of 2)
-- Project: tznbkieczyxwpyhpxeui
-- PENDING OWNER APPROVAL AND BACKUP. Run 071a first, then this file.
-- ============================================================================
-- Part 2 adds the private marketplace-media bucket, its storage policies and
-- the capability flags read by the deployed app. It preserves the existing
-- accommodation capability and leaves storefronts, commerce, property,
-- delivery and operations switched off:
--
--   version 2, private_media true, modules true, accommodation true,
--   storefronts false, storefront_designer false, public_storefronts false,
--   commerce false, property false, delivery false, operations false.
--
-- IMPORTANT: do not re-run 070c after this file. 070c rewrites
-- stage3_capabilities() with modules/private_media false and would switch
-- Services and Events off again.
--
-- Safe to re-run: functions use CREATE OR REPLACE and policies are recreated.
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
  IF to_regprocedure('public.stage3_capabilities()') IS NULL THEN
    RAISE EXCEPTION 'stage3_capabilities() is missing. Run 070c first.';
  END IF;
  IF position('"accommodation": true' IN public.stage3_capabilities()::text) = 0 THEN
    RAISE EXCEPTION 'Accommodation capability is not active. Run 070c before 071b.';
  END IF;
  IF to_regclass('public.community_entries') IS NULL
     OR to_regclass('public.module_enquiries') IS NULL
     OR to_regclass('public.marketplace_notifications') IS NULL THEN
    RAISE EXCEPTION 'Run 071a first: community module tables are missing.';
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
-- 1. Private module photos
-- ---------------------------------------------------------------------------
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'marketplace-media', 'marketplace-media', false, 5242880,
  ARRAY['image/jpeg', 'image/png', 'image/webp']
)
ON CONFLICT (id) DO NOTHING;

CREATE OR REPLACE FUNCTION public.stage3_media_visible(p_path text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.community_entries e
     WHERE p_path = ANY (e.media_paths) AND e.status = 'published'
  )
$$;
REVOKE ALL ON FUNCTION public.stage3_media_visible(text) FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.stage3_media_visible(text) TO anon, authenticated;

DROP POLICY IF EXISTS stage3_media_read ON storage.objects;
CREATE POLICY stage3_media_read ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (
    bucket_id = 'marketplace-media'
    AND (
      (storage.foldername(name))[1] = (SELECT auth.uid())::text
      OR public.stage3_media_visible(name)
    )
  );
DROP POLICY IF EXISTS stage3_media_read_guard ON storage.objects;
CREATE POLICY stage3_media_read_guard ON storage.objects AS RESTRICTIVE
  FOR SELECT TO anon, authenticated
  USING (
    bucket_id <> 'marketplace-media'
    OR (storage.foldername(name))[1] = (SELECT auth.uid())::text
    OR public.stage3_media_visible(name)
  );
DROP POLICY IF EXISTS stage3_media_insert ON storage.objects;
CREATE POLICY stage3_media_insert ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'marketplace-media'
    AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
    AND public.marketplace_complete_member()
  );
DROP POLICY IF EXISTS stage3_media_insert_guard ON storage.objects;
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
DROP POLICY IF EXISTS stage3_media_no_overwrite ON storage.objects;
CREATE POLICY stage3_media_no_overwrite ON storage.objects AS RESTRICTIVE
  FOR UPDATE TO authenticated
  USING (bucket_id <> 'marketplace-media')
  WITH CHECK (bucket_id <> 'marketplace-media');
DROP POLICY IF EXISTS stage3_media_no_delete ON storage.objects;
CREATE POLICY stage3_media_no_delete ON storage.objects AS RESTRICTIVE
  FOR DELETE TO authenticated
  USING (bucket_id <> 'marketplace-media');

-- ---------------------------------------------------------------------------
-- 2. Capability probe used by the app (version 2 kept for compatibility)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.stage3_capabilities()
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT jsonb_build_object(
    'version', 2,
    'private_media', true,
    'modules', true,
    'storefronts', false,
    'accommodation', true,
    'storefront_designer', false,
    'public_storefronts', false,
    'commerce', false,
    'property', false,
    'delivery', false,
    'operations', false
  )
$$;
REVOKE ALL ON FUNCTION public.stage3_capabilities() FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.stage3_capabilities() TO anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. Hard guarantees
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_def text;
BEGIN
  IF (SELECT count(*) FROM pg_class
       WHERE relnamespace = 'public'::regnamespace
         AND relname IN ('community_entries', 'module_enquiries', 'marketplace_notifications')
         AND relrowsecurity) <> 3 THEN
    RAISE EXCEPTION 'Module tables must exist with row-level security enabled.';
  END IF;

  IF (SELECT count(*) FROM pg_policies
       WHERE schemaname = 'public'
         AND tablename IN ('community_entries', 'module_enquiries', 'marketplace_notifications')) < 8 THEN
    RAISE EXCEPTION 'Module access policies are incomplete.';
  END IF;

  IF to_regprocedure('public.stage3_content_guard()') IS NULL
     OR to_regprocedure('public.stage3_enquiry_guard()') IS NULL
     OR to_regprocedure('public.stage3_notify_enquiry()') IS NULL THEN
    RAISE EXCEPTION 'Module trigger functions are incomplete.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM storage.buckets
     WHERE id = 'marketplace-media' AND NOT public
       AND file_size_limit = 5242880
  ) THEN
    RAISE EXCEPTION 'The private marketplace-media bucket is missing.';
  END IF;

  IF has_table_privilege('anon', 'public.marketplace_notifications', 'SELECT')
     OR has_table_privilege('anon', 'public.module_enquiries', 'SELECT')
     OR has_table_privilege('anon', 'public.community_entries', 'INSERT') THEN
    RAISE EXCEPTION 'Anonymous users must not read private records or write listings.';
  END IF;

  IF NOT has_column_privilege('authenticated', 'public.community_entries', 'title', 'INSERT') THEN
    RAISE EXCEPTION 'Signed-in members must be able to post listings.';
  END IF;

  v_def := public.stage3_capabilities()::text;
  IF position('"version": 2' IN v_def) = 0
     OR position('"private_media": true' IN v_def) = 0
     OR position('"modules": true' IN v_def) = 0
     OR position('"accommodation": true' IN v_def) = 0
     OR position('"storefronts": false' IN v_def) = 0
     OR position('"commerce": false' IN v_def) = 0
     OR position('"property": false' IN v_def) = 0
     OR position('"delivery": false' IN v_def) = 0
     OR position('"operations": false' IN v_def) = 0 THEN
    RAISE EXCEPTION 'The capability probe must advertise modules with accommodation only.';
  END IF;

  RAISE NOTICE 'OK: community module guarantees hold';
END;
$$;

COMMIT;

-- ============================================================================
-- Rollback notes
--
-- To switch Services/Events off WITHOUT deleting any listings or messages,
-- restore the 070c capability probe (or run the capability section of 070c).
-- Re-running all of 070c is safe for accommodation but resets modules false.
--
-- Full rollback removes all module listings, enquiries, notifications and
-- private module photos:
--   begin;
--   drop policy if exists stage3_media_no_delete on storage.objects;
--   drop policy if exists stage3_media_no_overwrite on storage.objects;
--   drop policy if exists stage3_media_insert_guard on storage.objects;
--   drop policy if exists stage3_media_insert on storage.objects;
--   drop policy if exists stage3_media_read_guard on storage.objects;
--   drop policy if exists stage3_media_read on storage.objects;
--   drop function if exists public.stage3_media_visible(text);
--   drop function if exists public.stage3_notify_enquiry();
--   drop function if exists public.stage3_enquiry_guard();
--   drop function if exists public.stage3_content_guard();
--   drop table if exists public.module_enquiries;
--   drop table if exists public.marketplace_notifications;
--   drop table if exists public.community_entries;
--   delete from storage.buckets where id = 'marketplace-media';
--   -- then restore stage3_capabilities() with the 070c definition
--   commit;
-- ============================================================================
