-- ZamNexus 063 verification - READ ONLY
-- Run after 063_hide_deleted_listings_STAGING_ONLY.sql.

select
  count(*) filter (where deleted_at is not null) as deleted_rows_exposed,
  count(*) filter (where deleted_at is null) as active_rows
from public.marketplace_listings;

-- Expect deleted_rows_exposed = 0.
