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
