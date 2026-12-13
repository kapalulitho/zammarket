-- ZamNexus 061 verification - READ ONLY
-- Run after 061_listing_business_name_STAGING_ONLY.sql.

select pg_get_functiondef('public.marketplace_listing_membership_guard()'::regprocedure)
       ilike '%business_organisations%' as uses_business_name;
-- Expect: true
