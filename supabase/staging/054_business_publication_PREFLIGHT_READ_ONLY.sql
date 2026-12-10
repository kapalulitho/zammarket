-- ============================================================================
-- ZamNexus 054 preflight - READ ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- ============================================================================
-- Paste before 054. It changes nothing.
-- ============================================================================

SELECT
  to_regprocedure('public.admin_query(text,text,integer,integer)') IS NOT NULL AS control_centre_queries,
  to_regprocedure('public.admin_command(text,jsonb)') IS NOT NULL AS control_centre_commands,
  EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'business_organisations'
       AND column_name = 'verification_state'
  ) AS coordination_spine,
  to_regclass('public.business_foundation_settings') IS NOT NULL AS business_foundation,
  to_regprocedure('public.admin_business_publish(jsonb)') IS NULL AS publication_not_applied,
  coalesce((SELECT publish_profiles FROM public.business_foundation_settings WHERE singleton), false)
    AS public_directory_on,
  (SELECT count(*) FROM public.business_organisations) AS businesses,
  (SELECT count(*) FROM public.business_organisations WHERE verification_state = 'verified')
    AS verified_businesses,
  (SELECT count(*) FROM public.business_organisations WHERE status = 'published')
    AS published_businesses;

-- All of control_centre_queries, control_centre_commands, coordination_spine,
-- business_foundation and publication_not_applied must be true before applying.
