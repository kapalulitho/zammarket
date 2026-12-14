-- ZamNexus 065 verification - READ ONLY
-- Run after 065_service_type_STAGING_ONLY.sql.

select column_name, data_type
from information_schema.columns
where table_schema = 'public'
  and table_name = 'business_organisations'
  and column_name = 'service_type';

select id, name, kind, service_type
from public.business_organisations
order by created_at desc;

-- Existing rows may show service_type null until the owner saves Edit details.
-- The app still shows a Shop workspace for small_business rows.
