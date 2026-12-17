-- ============================================================================
-- ZamNexus 070c accommodation public views, security and capability - PRODUCTION (part 3 of 3)
-- Project: tznbkieczyxwpyhpxeui
-- PENDING OWNER APPROVAL AND BACKUP. Run in order: 070a -> 070b -> 070c.
-- ============================================================================
-- Part 3 adds the read-only public views, RLS policies, grants and the app
-- capability probe (accommodation only). Run this last; it is the step that
-- switches accommodation on for the live app. Safe to re-run.
-- ============================================================================

SET zammarket.accommodation_070_approved = 'yes';

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

DO $$
BEGIN
  IF to_regclass('auth.users') IS NULL
     OR to_regclass('public.marketplace_profiles') IS NULL
     OR to_regclass('public.conversations') IS NULL THEN
    RAISE EXCEPTION 'Production base tables are missing. Run the preflight first.';
  END IF;
  IF to_regprocedure('public.marketplace_complete_member()') IS NULL THEN
    RAISE EXCEPTION 'marketplace_complete_member() is missing.';
  END IF;
  IF to_regclass('public.accommodation_listings') IS NULL
     OR to_regclass('public.accommodation_units') IS NULL
     OR to_regclass('public.accommodation_bookings') IS NULL
     OR to_regclass('public.accommodation_tasks') IS NULL
     OR to_regclass('public.accommodation_staff') IS NULL THEN
    RAISE EXCEPTION 'Run 070a and 070b first: accommodation tables/functions are missing.';
  END IF;
  IF to_regprocedure('public.save_accommodation_listing(jsonb)') IS NULL
     OR to_regprocedure('public.start_stay_conversation(uuid)') IS NULL THEN
    RAISE EXCEPTION 'Run 070a and 070b first: accommodation functions are missing.';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This migration must be run by a privileged database operator.';
  END IF;
  IF coalesce(current_setting('zammarket.accommodation_070_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION 'Explicit approval missing for production 070.';
  END IF;
END;
$$;
-- 5. Public views: only published stays and active units
-- ---------------------------------------------------------------------------
-- Production has no account suspension helpers. Keep the same named predicate
-- so the public view stays stable and can later be tightened in one place.
CREATE OR REPLACE FUNCTION public.accommodation_owner_visible(p_user uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT p_user IS NOT NULL
     AND EXISTS (SELECT 1 FROM auth.users u WHERE u.id = p_user)
$$;

CREATE OR REPLACE VIEW public.public_accommodation_listings AS
SELECT
  l.id,
  l.owner_id,
  l.slug,
  l.title,
  l.property_type,
  l.description,
  l.province,
  l.city,
  l.area,
  l.price,
  l.price_period,
  l.capacity_guests,
  l.bedrooms,
  l.beds,
  l.bathrooms,
  l.facilities,
  l.photos,
  l.availability_mode,
  l.available_from,
  l.minimum_stay,
  l.contact_method,
  l.advanced_enabled,
  l.published_at,
  l.created_at,
  l.updated_at,
  coalesce(p.shop_name, 'ZamNexus host') AS host_name,
  p.avatar_path AS host_avatar_path,
  CASE WHEN p.show_whatsapp THEN p.whatsapp ELSE NULL END AS host_whatsapp,
  CASE WHEN p.show_phone THEN p.phone ELSE NULL END AS host_phone,
  CASE WHEN p.show_public_email THEN p.public_email ELSE NULL END AS host_email,
  EXISTS (
    SELECT 1 FROM public.accommodation_units u
     WHERE u.listing_id = l.id AND u.status = 'active'
  ) AS has_units
FROM public.accommodation_listings l
LEFT JOIN public.marketplace_profiles p ON p.id = l.owner_id
WHERE l.status = 'published'
  AND public.accommodation_owner_visible(l.owner_id);

CREATE OR REPLACE VIEW public.public_accommodation_units AS
SELECT
  u.id,
  u.listing_id,
  u.name,
  u.unit_type,
  u.section,
  u.floor,
  u.capacity,
  u.price,
  u.price_period,
  u.amenities,
  u.photos,
  u.sort_order
FROM public.accommodation_units u
JOIN public.public_accommodation_listings l ON l.id = u.listing_id
WHERE u.status = 'active';

-- ---------------------------------------------------------------------------
-- 6. Row-level security and grants
-- ---------------------------------------------------------------------------
ALTER TABLE public.accommodation_listings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.accommodation_units ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.accommodation_bookings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.accommodation_tasks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.accommodation_staff ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.accommodation_listings, public.accommodation_units,
  public.accommodation_bookings, public.accommodation_tasks,
  public.accommodation_staff
FROM public, anon, authenticated;

GRANT SELECT ON public.accommodation_listings, public.accommodation_units,
  public.accommodation_bookings, public.accommodation_tasks,
  public.accommodation_staff
TO authenticated;

DROP POLICY IF EXISTS accommodation_listing_owner_read ON public.accommodation_listings;
CREATE POLICY accommodation_listing_owner_read ON public.accommodation_listings
  FOR SELECT TO authenticated
  USING (owner_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS accommodation_unit_owner_read ON public.accommodation_units;
CREATE POLICY accommodation_unit_owner_read ON public.accommodation_units
  FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.accommodation_listings l
     WHERE l.id = listing_id AND l.owner_id = (SELECT auth.uid())
  ));

DROP POLICY IF EXISTS accommodation_booking_owner_read ON public.accommodation_bookings;
CREATE POLICY accommodation_booking_owner_read ON public.accommodation_bookings
  FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.accommodation_listings l
     WHERE l.id = listing_id AND l.owner_id = (SELECT auth.uid())
  ));

DROP POLICY IF EXISTS accommodation_task_owner_read ON public.accommodation_tasks;
CREATE POLICY accommodation_task_owner_read ON public.accommodation_tasks
  FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.accommodation_listings l
     WHERE l.id = listing_id AND l.owner_id = (SELECT auth.uid())
  ));

DROP POLICY IF EXISTS accommodation_staff_owner_read ON public.accommodation_staff;
CREATE POLICY accommodation_staff_owner_read ON public.accommodation_staff
  FOR SELECT TO authenticated
  USING (
    user_id = (SELECT auth.uid())
    OR EXISTS (
      SELECT 1 FROM public.accommodation_listings l
       WHERE l.id = listing_id AND l.owner_id = (SELECT auth.uid())
    )
  );

REVOKE ALL ON public.public_accommodation_listings, public.public_accommodation_units
  FROM public, anon, authenticated;
GRANT SELECT ON public.public_accommodation_listings, public.public_accommodation_units
TO anon, authenticated;

-- Apply function privileges through a checked block. It first verifies every
-- function exists (so a copy/paste truncation is reported clearly), then uses
-- dynamic SQL to revoke and grant without repeating fragile signatures.
DO $$
DECLARE
  fn text;
  helper_fns text[] := ARRAY[
    'public.slugify_text(text)',
    'public.safe_https_url(text)',
    'public.clean_text_array(jsonb, integer, integer)',
    'public.clean_url_array(jsonb, integer)',
    'public.unique_accommodation_slug(text, uuid)'
  ];
  public_fns text[] := ARRAY[
    'public.accommodation_owner_visible(uuid)',
    'public.save_accommodation_listing(jsonb)',
    'public.publish_accommodation_listing(uuid, boolean)',
    'public.delete_accommodation_listing(uuid)',
    'public.save_accommodation_unit(jsonb)',
    'public.delete_accommodation_unit(uuid)',
    'public.save_accommodation_booking(jsonb)',
    'public.set_accommodation_booking_status(uuid, text)',
    'public.save_accommodation_task(jsonb)',
    'public.delete_accommodation_task(uuid)',
    'public.save_accommodation_staff(jsonb)',
    'public.remove_accommodation_staff(uuid, uuid)',
    'public.start_stay_conversation(uuid)'
  ];
  write_fns text[] := ARRAY[
    'public.save_accommodation_listing(jsonb)',
    'public.publish_accommodation_listing(uuid, boolean)',
    'public.delete_accommodation_listing(uuid)',
    'public.save_accommodation_unit(jsonb)',
    'public.delete_accommodation_unit(uuid)',
    'public.save_accommodation_booking(jsonb)',
    'public.set_accommodation_booking_status(uuid, text)',
    'public.save_accommodation_task(jsonb)',
    'public.delete_accommodation_task(uuid)',
    'public.save_accommodation_staff(jsonb)',
    'public.remove_accommodation_staff(uuid, uuid)',
    'public.start_stay_conversation(uuid)'
  ];
BEGIN
  FOREACH fn IN ARRAY helper_fns || public_fns LOOP
    IF to_regprocedure(fn) IS NULL THEN
      RAISE EXCEPTION 'Required accommodation function is missing after creation: %', fn;
    END IF;
  END LOOP;

  -- Internal validation helpers are used by SECURITY DEFINER functions only.
  FOREACH fn IN ARRAY helper_fns LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM public, anon, authenticated', fn);
  END LOOP;

  -- Sensitive functions: no public/anon execution.
  FOREACH fn IN ARRAY public_fns LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM public, anon, authenticated', fn);
  END LOOP;

  -- The public view predicate is readable by visitors; write paths need login.
  EXECUTE 'GRANT EXECUTE ON FUNCTION public.accommodation_owner_visible(uuid) TO anon, authenticated';
  FOREACH fn IN ARRAY write_fns LOOP
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', fn);
  END LOOP;
END;
$$;

-- ---------------------------------------------------------------------------
-- 7. Capability probe used by the app (version 2 kept for compatibility)
-- ---------------------------------------------------------------------------
-- Accommodation only. Every other flag stays false so production features that
-- are not installed (modules, storefronts, commerce, property, delivery,
-- operations) keep their existing "not open yet" behaviour.
CREATE OR REPLACE FUNCTION public.stage3_capabilities()
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT jsonb_build_object(
    'version', 2,
    'private_media', false,
    'modules', false,
    'storefronts', false,
    'accommodation', true,
    'storefront_designer', false,
    'public_storefronts', false,
    'commerce', false,
    'property', false,
    'delivery', false,
    'operations', false
  )
$$;
REVOKE ALL ON FUNCTION public.stage3_capabilities() FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.stage3_capabilities() TO anon, authenticated;

-- ---------------------------------------------------------------------------
-- 8. Hard guarantees
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_def text;
BEGIN
  IF (SELECT count(*) FROM pg_class
       WHERE relnamespace = 'public'::regnamespace
         AND relname IN (
           'accommodation_listings', 'accommodation_units', 'accommodation_bookings',
           'accommodation_tasks', 'accommodation_staff'
         )
         AND relrowsecurity) <> 5 THEN
    RAISE EXCEPTION 'All accommodation tables must exist with row-level security enabled.';
  END IF;

  IF (SELECT count(*) FROM information_schema.views
       WHERE table_schema = 'public'
         AND table_name IN (
           'public_accommodation_listings', 'public_accommodation_units'
         )) <> 2 THEN
    RAISE EXCEPTION 'The public accommodation views are incomplete.';
  END IF;

  IF has_table_privilege('anon', 'public.accommodation_listings', 'SELECT')
     OR has_table_privilege('anon', 'public.accommodation_units', 'SELECT')
     OR has_table_privilege('anon', 'public.accommodation_bookings', 'SELECT')
     OR has_table_privilege('anon', 'public.accommodation_tasks', 'SELECT')
     OR has_table_privilege('anon', 'public.accommodation_staff', 'SELECT') THEN
    RAISE EXCEPTION 'Anonymous users must not read private accommodation records.';
  END IF;

  IF NOT has_table_privilege('anon', 'public.public_accommodation_listings', 'SELECT')
     OR NOT has_table_privilege('anon', 'public.public_accommodation_units', 'SELECT') THEN
    RAISE EXCEPTION 'Anonymous visitors must be able to read public accommodation.';
  END IF;

  IF has_function_privilege('anon', 'public.save_accommodation_listing(jsonb)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.start_stay_conversation(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Anonymous users must not write accommodation or start stay conversations.';
  END IF;

  IF to_regprocedure('public.save_accommodation_listing(jsonb)') IS NULL
     OR to_regprocedure('public.publish_accommodation_listing(uuid,boolean)') IS NULL
     OR to_regprocedure('public.delete_accommodation_listing(uuid)') IS NULL
     OR to_regprocedure('public.save_accommodation_unit(jsonb)') IS NULL
     OR to_regprocedure('public.delete_accommodation_unit(uuid)') IS NULL
     OR to_regprocedure('public.save_accommodation_booking(jsonb)') IS NULL
     OR to_regprocedure('public.set_accommodation_booking_status(uuid,text)') IS NULL
     OR to_regprocedure('public.save_accommodation_task(jsonb)') IS NULL
     OR to_regprocedure('public.delete_accommodation_task(uuid)') IS NULL
     OR to_regprocedure('public.save_accommodation_staff(jsonb)') IS NULL
     OR to_regprocedure('public.remove_accommodation_staff(uuid,uuid)') IS NULL
     OR to_regprocedure('public.start_stay_conversation(uuid)') IS NULL
     OR to_regprocedure('public.accommodation_owner_visible(uuid)') IS NULL THEN
    RAISE EXCEPTION 'The accommodation functions are incomplete.';
  END IF;

  v_def := public.stage3_capabilities()::text;
  IF position('"accommodation": true' IN v_def) = 0
     OR position('"storefront_designer": false' IN v_def) = 0
     OR position('"private_media": false' IN v_def) = 0 THEN
    RAISE EXCEPTION 'The capability probe must advertise accommodation only.';
  END IF;

  RAISE NOTICE 'OK: accommodation guarantees hold';
END;
$$;
COMMIT;

-- ============================================================================
-- Rollback for all parts (destroys production accommodation data only):
--   begin;
--   drop view if exists public.public_accommodation_units;
--   drop view if exists public.public_accommodation_listings;
--   drop function if exists public.accommodation_owner_visible(uuid);
--   drop function if exists public.start_stay_conversation(uuid);
--   drop function if exists public.remove_accommodation_staff(uuid,uuid);
--   drop function if exists public.save_accommodation_staff(jsonb);
--   drop function if exists public.delete_accommodation_task(uuid);
--   drop function if exists public.save_accommodation_task(jsonb);
--   drop function if exists public.set_accommodation_booking_status(uuid,text);
--   drop function if exists public.save_accommodation_booking(jsonb);
--   drop function if exists public.delete_accommodation_unit(uuid);
--   drop function if exists public.save_accommodation_unit(jsonb);
--   drop function if exists public.delete_accommodation_listing(uuid);
--   drop function if exists public.publish_accommodation_listing(uuid,boolean);
--   drop function if exists public.save_accommodation_listing(jsonb);
--   drop table if exists public.accommodation_staff;
--   drop table if exists public.accommodation_tasks;
--   drop table if exists public.accommodation_bookings;
--   drop table if exists public.accommodation_units;
--   drop table if exists public.accommodation_listings;
--   drop function if exists public.stage3_capabilities();
--   drop function if exists public.unique_accommodation_slug(text,uuid);
--   drop function if exists public.clean_url_array(jsonb,integer);
--   drop function if exists public.clean_text_array(jsonb,integer,integer);
--   drop function if exists public.safe_https_url(text);
--   drop function if exists public.slugify_text(text);
--   commit;
-- ============================================================================
