-- ============================================================================
-- ZamNexus 057 preflight - READ ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- ============================================================================

SELECT
  to_regclass('public.business_organisations') IS NOT NULL AS business_foundation,
  to_regprocedure('public.business_is_owner(uuid)') IS NOT NULL AS business_owner_helper,
  to_regprocedure('public.account_suspended(uuid)') IS NOT NULL AS account_state_helper,
  to_regprocedure('public.business_publication_enabled()') IS NOT NULL AS publication_switch,
  to_regclass('public.accommodation_listings') IS NULL AS accommodation_absent,
  to_regclass('public.business_storefronts') IS NULL AS storefronts_absent,
  to_regprocedure('public.save_accommodation_listing(jsonb)') IS NULL AS accommodation_function_absent,
  EXISTS (SELECT 1 FROM storage.buckets WHERE id = 'listing-images' AND public) AS public_image_bucket,
  (SELECT count(*) FROM public.business_organisations) AS business_rows,
  current_user NOT IN ('anon', 'authenticated') AS privileged_operator;

-- Expected: business_foundation, business_owner_helper, account_state_helper,
-- publication_switch, accommodation_absent, storefronts_absent,
-- accommodation_function_absent, public_image_bucket and privileged_operator
-- true.
