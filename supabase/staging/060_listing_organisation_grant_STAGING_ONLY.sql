-- ============================================================================
-- ZamNexus 060 - Listing organisation insert grant - STAGING ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- Never run this against production tznbkieczyxwpyhpxeui.
-- ============================================================================
-- Why this exists
--   059 added public.listings.organisation_id, but the table's column-level
--   INSERT grants were not extended. Posting from a business workspace sends
--   organisation_id, so PostgREST rejects the insert with:
--     permission denied for table listings
--
--   This migration grants INSERT on that one column to authenticated users.
--   The existing listings_organisation_guard trigger still checks that the
--   organisation belongs to the listing's user_id or seller_id, so a user
--   cannot attach a listing to somebody else's business.
--
-- Safe to re-run.
-- ============================================================================

begin;

grant insert (organisation_id) on public.listings to authenticated;

commit;
