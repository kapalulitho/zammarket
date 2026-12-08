-- ============================================================================
-- ZamNexus 054 verification - READ ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- ============================================================================

SELECT
  to_regprocedure('public.admin_business_publish(jsonb)') IS NOT NULL AS publish_action,
  to_regprocedure('public.admin_business_channel(jsonb)') IS NOT NULL AS channel_action,
  to_regprocedure('public.admin_business_channel_state()') IS NOT NULL AS channel_state,
  has_function_privilege('authenticated', 'public.admin_business_publish(jsonb)', 'EXECUTE')
    AS authenticated_can_publish,
  has_function_privilege('anon', 'public.admin_business_publish(jsonb)', 'EXECUTE')
    AS anon_cannot_publish,
  coalesce((SELECT publish_profiles FROM public.business_foundation_settings WHERE singleton), false)
    AS public_directory_on,
  position('verified' IN pg_get_viewdef('public.public_business_profiles'::regclass, true)) > 0
    AS view_requires_verification,
  position('account_suspended' IN pg_get_viewdef('public.public_business_profiles'::regclass, true)) > 0
    AS view_hides_suspended;

-- Expected: every column true except public_directory_on, which stays false
-- until the owner deliberately switches the directory on in the Control Centre.
