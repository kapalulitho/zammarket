-- ============================================================================
-- ZamNexus 070 accommodation verification - READ ONLY
-- Run in the PRODUCTION Supabase SQL Editor after 070_accommodation_PENDING_APPROVAL.sql.
-- This file changes nothing.
-- ============================================================================

SELECT
  (SELECT count(*) FROM pg_class
    WHERE relnamespace = 'public'::regnamespace
      AND relname IN (
        'accommodation_listings', 'accommodation_units', 'accommodation_bookings',
        'accommodation_tasks', 'accommodation_staff'
      )
      AND relrowsecurity) AS protected_tables,
  (SELECT count(*) FROM information_schema.views
    WHERE table_schema = 'public'
      AND table_name IN (
        'public_accommodation_listings', 'public_accommodation_units'
      )) AS public_views,
  (SELECT count(*) FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename IN (
        'accommodation_listings', 'accommodation_units', 'accommodation_bookings',
        'accommodation_tasks', 'accommodation_staff'
      )
      AND cmd = 'SELECT') AS owner_read_policies,
  to_regprocedure('public.save_accommodation_listing(jsonb)') IS NOT NULL AS save_stay,
  to_regprocedure('public.publish_accommodation_listing(uuid,boolean)') IS NOT NULL AS publish_stay,
  to_regprocedure('public.delete_accommodation_listing(uuid)') IS NOT NULL AS delete_stay,
  to_regprocedure('public.save_accommodation_unit(jsonb)') IS NOT NULL AS save_unit,
  to_regprocedure('public.delete_accommodation_unit(uuid)') IS NOT NULL AS delete_unit,
  to_regprocedure('public.save_accommodation_booking(jsonb)') IS NOT NULL AS save_booking,
  to_regprocedure('public.set_accommodation_booking_status(uuid,text)') IS NOT NULL AS booking_status,
  to_regprocedure('public.save_accommodation_task(jsonb)') IS NOT NULL AS save_task,
  to_regprocedure('public.delete_accommodation_task(uuid)') IS NOT NULL AS delete_task,
  to_regprocedure('public.save_accommodation_staff(jsonb)') IS NOT NULL AS save_staff,
  to_regprocedure('public.remove_accommodation_staff(uuid,uuid)') IS NOT NULL AS remove_staff,
  to_regprocedure('public.start_stay_conversation(uuid)') IS NOT NULL AS stay_messaging,
  to_regprocedure('public.accommodation_owner_visible(uuid)') IS NOT NULL AS public_owner_predicate,
  has_table_privilege('anon', 'public.public_accommodation_listings', 'SELECT') AS anon_public_stays,
  has_table_privilege('anon', 'public.public_accommodation_units', 'SELECT') AS anon_public_stay_units,
  has_table_privilege('anon', 'public.accommodation_listings', 'SELECT') AS anon_private_stays,
  has_function_privilege('anon', 'public.save_accommodation_listing(jsonb)', 'EXECUTE') AS anon_can_save_stay,
  has_function_privilege('anon', 'public.start_stay_conversation(uuid)', 'EXECUTE') AS anon_can_start_stay_chat,
  has_function_privilege('authenticated', 'public.save_accommodation_listing(jsonb)', 'EXECUTE') AS authenticated_can_save_stay,
  has_function_privilege('authenticated', 'public.start_stay_conversation(uuid)', 'EXECUTE') AS authenticated_can_start_stay_chat,
  (public.stage3_capabilities() ->> 'accommodation') AS accommodation_capability,
  (public.stage3_capabilities() ->> 'modules') AS modules_capability,
  (public.stage3_capabilities() ->> 'private_media') AS private_media_capability,
  (public.stage3_capabilities() ->> 'storefront_designer') AS storefront_capability,
  (SELECT count(*) FROM pg_indexes
    WHERE schemaname = 'public'
      AND indexname = 'accommodation_listings_slug_key') AS unique_url_indexes;

-- Expected:
--   protected_tables = 5
--   public_views = 2
--   owner_read_policies = 5
--   all function flags (save/publish/delete stay, unit, booking, booking_status,
--     task, staff, stay_messaging, public_owner_predicate) = true
--   anon_public_stays = true, anon_public_stay_units = true
--   anon_private_stays = false, anon_can_save_stay = false, anon_can_start_stay_chat = false
--   authenticated_can_save_stay = true, authenticated_can_start_stay_chat = true
--   accommodation_capability = 'true'
--   modules_capability = 'false', private_media_capability = 'false',
--   storefront_capability = 'false'
--   unique_url_indexes = 1
