-- ============================================================================
-- ZamNexus 066 - Remove the temporary service-dashboard test account
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- Never run this against production tznbkieczyxwpyhpxeui.
-- ============================================================================
-- Deletes only the test business and profile created for the service-dashboard
-- check. The auth user is removed separately through the Auth admin API after
-- this runs. Safe to re-run.
-- ============================================================================

begin;

delete from public.business_organisations
where owner_id = 'a13c315c-e008-42fa-a88c-854d12a8d696';

delete from public.marketplace_profiles
where id = 'a13c315c-e008-42fa-a88c-854d12a8d696';

commit;
