-- ============================================================================
-- ZamNexus 057 verification - READ ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- ============================================================================

SELECT
  (SELECT count(*) FROM pg_class
    WHERE relnamespace = 'public'::regnamespace
      AND relname IN (
        'accommodation_listings', 'accommodation_units', 'accommodation_bookings',
        'accommodation_tasks', 'accommodation_staff', 'business_storefronts',
        'storefront_collections', 'storefront_events'
      )
      AND relrowsecurity) AS protected_tables,
  (SELECT count(*) FROM information_schema.views
    WHERE table_schema = 'public'
      AND table_name IN (
        'public_accommodation_listings', 'public_accommodation_units',
        'public_storefronts', 'public_storefront_collections'
      )) AS public_views,
  to_regprocedure('public.save_accommodation_listing(jsonb)') IS NOT NULL AS save_stay,
  to_regprocedure('public.publish_accommodation_listing(uuid,boolean)') IS NOT NULL AS publish_stay,
  to_regprocedure('public.save_accommodation_unit(jsonb)') IS NOT NULL AS save_unit,
  to_regprocedure('public.save_accommodation_booking(jsonb)') IS NOT NULL AS save_booking,
  to_regprocedure('public.save_accommodation_task(jsonb)') IS NOT NULL AS save_task,
  to_regprocedure('public.save_accommodation_staff(jsonb)') IS NOT NULL AS save_staff,
  to_regprocedure('public.save_business_storefront(jsonb)') IS NOT NULL AS save_storefront,
  to_regprocedure('public.save_storefront_collection(jsonb)') IS NOT NULL AS save_collection,
  to_regprocedure('public.start_stay_conversation(uuid)') IS NOT NULL AS stay_messaging,
  to_regprocedure('public.start_storefront_conversation(text)') IS NOT NULL AS storefront_messaging,
  to_regprocedure('public.accommodation_owner_visible(uuid)') IS NOT NULL AS public_owner_predicate,
  has_table_privilege('anon', 'public.public_accommodation_listings', 'SELECT') AS anon_public_stays,
  has_table_privilege('anon', 'public.public_storefronts', 'SELECT') AS anon_public_storefronts,
  has_table_privilege('anon', 'public.accommodation_listings', 'SELECT') AS anon_private_stays,
  has_table_privilege('anon', 'public.business_storefronts', 'SELECT') AS anon_private_storefronts,
  has_function_privilege('anon', 'public.save_accommodation_listing(jsonb)', 'EXECUTE') AS anon_can_save_stay,
  has_function_privilege('anon', 'public.save_business_storefront(jsonb)', 'EXECUTE') AS anon_can_save_storefront,
  (public.stage3_capabilities() ->> 'accommodation') AS accommodation_capability,
  (public.stage3_capabilities() ->> 'storefront_designer') AS storefront_capability,
  (SELECT count(*) FROM pg_indexes
    WHERE schemaname = 'public'
      AND indexname IN (
        'accommodation_listings_slug_key', 'business_storefronts_slug_key',
        'storefront_collections_storefront_id_slug_key'
      )) AS unique_url_indexes;

-- Expected: protected_tables = 8; public_views = 4; all function flags true;
-- anon_public_stays and anon_public_storefronts true; anon_private_stays,
-- anon_private_storefronts, anon_can_save_stay and anon_can_save_storefront
-- false; accommodation_capability and storefront_capability 'true';
-- unique_url_indexes = 3.
