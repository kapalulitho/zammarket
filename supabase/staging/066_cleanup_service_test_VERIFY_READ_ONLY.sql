-- ZamNexus 066 verification - READ ONLY
-- Run after 066_cleanup_service_test_STAGING_ONLY.sql.

select 'organisations' as item, count(*)::int as rows
from public.business_organisations
where owner_id = 'a13c315c-e008-42fa-a88c-854d12a8d696'
union all
select 'profiles', count(*)::int
from public.marketplace_profiles
where id = 'a13c315c-e008-42fa-a88c-854d12a8d696';

-- Expect zero for both.
