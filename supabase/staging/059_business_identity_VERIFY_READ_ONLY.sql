-- ============================================================================
-- ZamNexus 059 verification - READ ONLY
-- Staging project only: smikvwjgvuyiyxemsgzz
-- ============================================================================

-- 1. Both link columns exist and are nullable.
select table_name, column_name, is_nullable, data_type
from information_schema.columns
where table_schema = 'public'
  and table_name in ('listings', 'conversations')
  and column_name = 'organisation_id'
order by table_name;

-- 2. The public listing view exposes organisation_id.
select column_name
from information_schema.columns
where table_schema = 'public'
  and table_name = 'marketplace_listings'
  and column_name = 'organisation_id';

-- 3. Indexes exist.
select tablename, indexname
from pg_indexes
where schemaname = 'public'
  and indexname in ('listings_organisation_id_idx', 'conversations_organisation_id_idx')
order by indexname;

-- 4. Linked rows and unlinked rows (NULL is valid for personal sellers).
select 'listings' as entity,
       count(*) filter (where organisation_id is not null) as linked,
       count(*) filter (where organisation_id is null) as unlinked
from public.listings
union all
select 'conversations',
       count(*) filter (where organisation_id is not null),
       count(*) filter (where organisation_id is null)
from public.conversations;

-- 5. Every linked listing points at a real business profile.
select count(*) as broken_listing_links
from public.listings l
left join public.business_organisations o on o.id = l.organisation_id
where l.organisation_id is not null and o.id is null;

-- 6. start_conversation writes the business link.
select pg_get_functiondef('public.start_conversation(text)'::regprocedure) like '%organisation_id%'
  as start_conversation_updated;

-- 7. Guards reject forged business links on direct client writes.
select tgname, tgenabled
from pg_trigger
where not tgisinternal
  and tgname in ('listings_organisation_guard', 'conversations_organisation_guard')
order by tgname;

select has_function_privilege('authenticated', 'public.listings_organisation_guard()', 'EXECUTE')
  as authenticated_can_call_listing_guard;
select has_function_privilege('authenticated', 'public.conversations_organisation_guard()', 'EXECUTE')
  as authenticated_can_call_conversation_guard;

-- 8. Participants can resolve their own conversation business identities.
select to_regprocedure('public.my_conversation_businesses()') is not null
  as conversation_business_helper_exists;
select has_function_privilege('authenticated', 'public.my_conversation_businesses()', 'EXECUTE')
  as authenticated_can_resolve;
select has_function_privilege('anon', 'public.my_conversation_businesses()', 'EXECUTE')
  as anon_can_resolve;
