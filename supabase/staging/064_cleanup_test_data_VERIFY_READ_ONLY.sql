-- ZamNexus 064 verification - READ ONLY
-- Run after 064_cleanup_test_data_STAGING_ONLY.sql and after deleting the
-- temporary auth user.

select
  (select count(*) from public.messages
    where conversation_id = '3f211257-e0cb-4f25-bf7d-82e1f69338f0') as messages_left,
  (select count(*) from public.conversations
    where id = '3f211257-e0cb-4f25-bf7d-82e1f69338f0') as conversations_left,
  (select count(*) from public.listings
    where id in (
      '5daa45e1-22f8-4bb2-b94a-fbfaf08b6a3c',
      '89dd2f3d-9099-416b-aeab-8c2821a2b177'
    )) as test_listings_left,
  (select count(*) from public.marketplace_profiles
    where id = '8a27397d-59e0-446c-9d66-36fa25c864bc') as test_profiles_left;
