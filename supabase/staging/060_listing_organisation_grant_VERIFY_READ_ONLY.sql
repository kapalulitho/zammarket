-- ZamNexus 060 verification - READ ONLY
-- Run after 060_listing_organisation_grant_STAGING_ONLY.sql.

select grantee, privilege_type, column_name
from information_schema.column_privileges
where table_schema = 'public'
  and table_name = 'listings'
  and column_name = 'organisation_id'
order by grantee, privilege_type;

-- Expect a row: authenticated | INSERT | organisation_id
