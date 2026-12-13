-- ============================================================================
-- ZamNexus 062 - Backfill business names on linked listings - STAGING ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- Never run this against production tznbkieczyxwpyhpxeui.
-- ============================================================================
-- Why this exists
--   Before migration 061, listings posted from a business workspace kept the
--   owner's personal marketplace name in seller_name. The six live listings
--   linked to Kapalu Home & Hardware still show "Kapalu".
--
--   This copies the organisation's public name onto active listings that are
--   linked to it and owned by the same user. Personal listings are untouched.
--
-- Safe to re-run.
-- ============================================================================

begin;

update public.listings l
set seller_name = b.name
from public.business_organisations b
where l.organisation_id = b.id
  and b.owner_id = l.user_id
  and l.deleted_at is null
  and btrim(b.name) <> ''
  and l.seller_name is distinct from b.name;

commit;
