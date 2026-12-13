-- ============================================================================
-- ZamNexus 064 - Remove staging messaging test data - STAGING ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- Never run this against production tznbkieczyxwpyhpxeui.
-- ============================================================================
-- Removes only the temporary buyer test records created on 2026-12-13:
--   buyer user  8a27397d-59e0-446c-9d66-36fa25c864bc
--   conversation 3f211257-e0cb-4f25-bf7d-82e1f69338f0
--   two soft-deleted TEST listings
--
-- The auth user must be deleted after this script, because the conversation
-- foreign key does not cascade. Run 064 first, then delete the auth user.
-- ============================================================================

begin;

delete from public.messages
where conversation_id = '3f211257-e0cb-4f25-bf7d-82e1f69338f0'
   or sender_id = '8a27397d-59e0-446c-9d66-36fa25c864bc';

delete from public.conversations
where id = '3f211257-e0cb-4f25-bf7d-82e1f69338f0'
  and buyer_id = '8a27397d-59e0-446c-9d66-36fa25c864bc';

delete from public.listings
where id in (
  '5daa45e1-22f8-4bb2-b94a-fbfaf08b6a3c',
  '89dd2f3d-9099-416b-aeab-8c2821a2b177'
)
  and deleted_at is not null
  and title like 'TEST - %';

delete from public.marketplace_profiles
where id = '8a27397d-59e0-446c-9d66-36fa25c864bc';

commit;
