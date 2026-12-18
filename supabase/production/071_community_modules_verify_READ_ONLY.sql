-- ============================================================================
-- ZamNexus 071 community modules verification - PRODUCTION READ ONLY
-- Project: tznbkieczyxwpyhpxeui
-- ============================================================================
-- Run after 071a and 071b. Every statement here is a SELECT and changes nothing.
-- ============================================================================

-- 1. Tables, row-level security and storage bucket
SELECT c.relname AS table_name, c.relrowsecurity AS rls_enabled
  FROM pg_class c
 WHERE c.relnamespace = 'public'::regnamespace
   AND c.relname IN ('community_entries', 'module_enquiries', 'marketplace_notifications')
 ORDER BY c.relname;

SELECT id, name, public AS is_public, file_size_limit, allowed_mime_types
  FROM storage.buckets
 WHERE id = 'marketplace-media';

-- 2. Policies
SELECT tablename, policyname, cmd, roles, permissive
  FROM pg_policies
 WHERE schemaname = 'public'
   AND tablename IN ('community_entries', 'module_enquiries', 'marketplace_notifications')
 ORDER BY tablename, policyname;

SELECT policyname, cmd, permissive
  FROM pg_policies
 WHERE schemaname = 'storage'
   AND tablename = 'objects'
   AND policyname LIKE 'stage3_media%'
 ORDER BY policyname;

-- 3. Trigger functions and media helper
SELECT p.proname, p.oid::regprocedure::text AS signature,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public'
   AND p.proname IN (
     'stage3_content_guard', 'stage3_enquiry_guard',
     'stage3_notify_enquiry', 'stage3_media_visible',
     'stage3_capabilities'
   )
 ORDER BY p.proname;

-- 4. App-facing privileges (all should match the comments)
SELECT
  has_table_privilege('anon', 'public.community_entries', 'SELECT') AS anon_reads_public_listings,
  has_table_privilege('anon', 'public.community_entries', 'INSERT') AS anon_inserts_listings,
  has_table_privilege('anon', 'public.module_enquiries', 'SELECT') AS anon_reads_enquiries,
  has_table_privilege('anon', 'public.marketplace_notifications', 'SELECT') AS anon_reads_notifications,
  has_column_privilege('authenticated', 'public.community_entries', 'title', 'INSERT') AS member_inserts_listings,
  has_column_privilege('authenticated', 'public.module_enquiries', 'body', 'INSERT') AS member_sends_enquiries,
  has_column_privilege('authenticated', 'public.marketplace_notifications', 'read_at', 'UPDATE') AS member_marks_notifications;

-- 5. Capability probe (must be modules true, private_media true, accommodation true;
--    storefronts/commerce/property/delivery/operations false)
SELECT public.stage3_capabilities();

-- 6. Expected: zero rows. These would indicate a staging-only dependency.
SELECT p.proname
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public'
   AND p.proname IN ('account_restricted', 'account_suspended')
 ORDER BY p.proname;
