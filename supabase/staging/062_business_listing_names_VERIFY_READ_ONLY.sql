-- ZamNexus 062 verification - READ ONLY
-- Run after 062_business_listing_names_STAGING_ONLY.sql.

select l.id, l.title, l.seller_name, b.name as business_name
from public.listings l
join public.business_organisations b on b.id = l.organisation_id
where l.deleted_at is null
order by l.created_at desc;

-- Expect seller_name = business_name on every row.
