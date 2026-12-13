-- ============================================================================
-- ZamNexus 063 - Hide deleted listings from the public view - STAGING ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- Never run this against production tznbkieczyxwpyhpxeui.
-- ============================================================================
-- Why this exists
--   Deleting a listing only sets listings.deleted_at. The public
--   marketplace_listings view did not filter deleted rows, so the API still
--   returned them and labelled them "Available".
--
--   The application already filters deleted_at in its own queries. This makes
--   the public view match the application and keeps deleted listings private.
--
-- Safe to re-run. Deleted rows are kept in public.listings for recovery.
-- ============================================================================

begin;

create or replace view public.marketplace_listings as
select
  id,
  seller_id,
  title,
  description,
  price,
  category,
  location,
  image_url,
  status,
  created_at,
  seller_name,
  seller_rating,
  seller_review_count,
  condition,
  joined_at,
  image_urls,
  user_id,
  available_from,
  sold_at,
  deleted_at,
  image_paths,
  photos_deleted_at,
  cleanup_token,
  cleanup_started_at,
  revision,
  case
    when status = 'sold' then 'Sold'
    when status = 'temporarily_unavailable' then 'Temporarily Unavailable'
    when available_from > (now() at time zone 'Africa/Lusaka')::date then 'Coming Soon'
    else 'Available'
  end as effective_status,
  organisation_id
from public.listings l
where l.deleted_at is null;

grant select on public.marketplace_listings to anon, authenticated;

commit;
