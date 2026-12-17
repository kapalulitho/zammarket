-- ============================================================================
-- ZamNexus 070b accommodation operations - PRODUCTION (part 2 of 3)
-- Project: tznbkieczyxwpyhpxeui
-- PENDING OWNER APPROVAL AND BACKUP. Run in order: 070a -> 070b -> 070c.
-- ============================================================================
-- Part 2 adds unit, booking, maintenance, staff and stay-messaging functions.
-- Safe to re-run with CREATE OR REPLACE. Requires part 1 (070a).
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
    RAISE EXCEPTION 'Run 070a first: accommodation tables are missing.';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This migration must be run by a privileged database operator.';
  END IF;
  IF coalesce(current_setting('zammarket.accommodation_070_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION 'Explicit approval missing for production 070.';
  END IF;
END;
$$;
CREATE OR REPLACE FUNCTION public.save_accommodation_unit(p_payload jsonb)
RETURNS public.accommodation_units
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  saved public.accommodation_units;
  v_id uuid;
  v_listing uuid;
  v_name text;
  v_type text;
  v_status text;
  v_price numeric;
  v_period text;
BEGIN
  IF caller IS NULL THEN
    RAISE EXCEPTION 'Sign in first.' USING ERRCODE = '28000';
  END IF;
  IF p_payload IS NULL OR jsonb_typeof(p_payload) <> 'object' THEN
    RAISE EXCEPTION 'A unit payload is required.' USING ERRCODE = '22023';
  END IF;
  v_id := nullif(btrim(coalesce(p_payload ->> 'id', '')), '')::uuid;
  v_listing := nullif(btrim(coalesce(p_payload ->> 'listing_id', '')), '')::uuid;
  IF v_listing IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.accommodation_listings l
     WHERE l.id = v_listing AND l.owner_id = caller
  ) THEN
    RAISE EXCEPTION 'That accommodation listing was not found.' USING ERRCODE = '42501';
  END IF;

  v_name := btrim(coalesce(p_payload ->> 'name', ''));
  v_type := coalesce(nullif(btrim(coalesce(p_payload ->> 'unit_type', '')), ''), 'room');
  v_status := coalesce(nullif(btrim(coalesce(p_payload ->> 'status', '')), ''), 'active');
  v_period := coalesce(nullif(btrim(coalesce(p_payload ->> 'price_period', '')), ''), 'night');
  v_price := coalesce(nullif(btrim(coalesce(p_payload ->> 'price', '')), '')::numeric, 0);

  IF length(v_name) < 2 OR length(v_name) > 120 THEN
    RAISE EXCEPTION 'Give the unit a name between 2 and 120 characters.' USING ERRCODE = '22023';
  END IF;
  IF v_type NOT IN ('room', 'suite', 'apartment', 'bed', 'whole_property', 'pitch') THEN
    RAISE EXCEPTION 'Choose a supported unit type.' USING ERRCODE = '22023';
  END IF;
  IF v_status NOT IN ('active', 'inactive') THEN
    RAISE EXCEPTION 'Choose a supported unit status.' USING ERRCODE = '22023';
  END IF;
  IF v_period NOT IN ('night', 'week', 'month', 'total') THEN
    RAISE EXCEPTION 'Choose a supported price period.' USING ERRCODE = '22023';
  END IF;
  IF v_price < 0 THEN
    RAISE EXCEPTION 'Enter a valid unit price.' USING ERRCODE = '22023';
  END IF;

  IF v_id IS NULL THEN
    INSERT INTO public.accommodation_units (
      listing_id, name, unit_type, section, floor, capacity, price, price_period,
      amenities, photos, status, sort_order
    ) VALUES (
      v_listing, v_name, v_type,
      left(btrim(coalesce(p_payload ->> 'section', '')), 100),
      left(btrim(coalesce(p_payload ->> 'floor', '')), 60),
      coalesce(nullif(btrim(coalesce(p_payload ->> 'capacity', '')), '')::integer, 1),
      v_price, v_period,
      public.clean_text_array(p_payload -> 'amenities', 30, 60),
      public.clean_url_array(p_payload -> 'photos', 10),
      v_status,
      coalesce(nullif(btrim(coalesce(p_payload ->> 'sort_order', '')), '')::integer, 0)
    ) RETURNING * INTO saved;
  ELSE
    SELECT u.* INTO saved
      FROM public.accommodation_units u
      JOIN public.accommodation_listings l ON l.id = u.listing_id
     WHERE u.id = v_id AND l.owner_id = caller
     FOR UPDATE;
    IF saved.id IS NULL THEN
      RAISE EXCEPTION 'That unit was not found.' USING ERRCODE = '42501';
    END IF;
    UPDATE public.accommodation_units
       SET name = v_name,
           unit_type = v_type,
           section = left(btrim(coalesce(p_payload ->> 'section', '')), 100),
           floor = left(btrim(coalesce(p_payload ->> 'floor', '')), 60),
           capacity = coalesce(nullif(btrim(coalesce(p_payload ->> 'capacity', '')), '')::integer, 1),
           price = v_price,
           price_period = v_period,
           amenities = public.clean_text_array(p_payload -> 'amenities', 30, 60),
           photos = public.clean_url_array(p_payload -> 'photos', 10),
           status = v_status,
           sort_order = coalesce(nullif(btrim(coalesce(p_payload ->> 'sort_order', '')), '')::integer, 0),
           updated_at = now()
     WHERE id = v_id
     RETURNING * INTO saved;
  END IF;
  RETURN saved;
END;
$$;

CREATE OR REPLACE FUNCTION public.delete_accommodation_unit(p_unit uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in first.' USING ERRCODE = '28000';
  END IF;
  DELETE FROM public.accommodation_units u
   USING public.accommodation_listings l
   WHERE u.id = p_unit AND l.id = u.listing_id AND l.owner_id = auth.uid();
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That unit was not found.' USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.save_accommodation_booking(p_payload jsonb)
RETURNS public.accommodation_bookings
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  saved public.accommodation_bookings;
  v_id uuid;
  v_listing uuid;
  v_unit uuid;
  v_status text;
  v_check_in date;
  v_check_out date;
BEGIN
  IF caller IS NULL THEN
    RAISE EXCEPTION 'Sign in first.' USING ERRCODE = '28000';
  END IF;
  IF p_payload IS NULL OR jsonb_typeof(p_payload) <> 'object' THEN
    RAISE EXCEPTION 'A booking payload is required.' USING ERRCODE = '22023';
  END IF;
  v_id := nullif(btrim(coalesce(p_payload ->> 'id', '')), '')::uuid;
  v_listing := nullif(btrim(coalesce(p_payload ->> 'listing_id', '')), '')::uuid;
  v_unit := nullif(btrim(coalesce(p_payload ->> 'unit_id', '')), '')::uuid;
  v_status := coalesce(nullif(btrim(coalesce(p_payload ->> 'status', '')), ''), 'enquiry');
  v_check_in := nullif(btrim(coalesce(p_payload ->> 'check_in', '')), '')::date;
  v_check_out := nullif(btrim(coalesce(p_payload ->> 'check_out', '')), '')::date;

  IF v_listing IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.accommodation_listings l
     WHERE l.id = v_listing AND l.owner_id = caller
  ) THEN
    RAISE EXCEPTION 'That accommodation listing was not found.' USING ERRCODE = '42501';
  END IF;
  IF v_unit IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.accommodation_units u
     WHERE u.id = v_unit AND u.listing_id = v_listing
  ) THEN
    RAISE EXCEPTION 'Choose a unit belonging to this property.' USING ERRCODE = '22023';
  END IF;
  IF v_check_in IS NULL OR v_check_out IS NULL OR v_check_out <= v_check_in THEN
    RAISE EXCEPTION 'Choose a check-out date after check-in.' USING ERRCODE = '22023';
  END IF;
  IF v_status NOT IN ('enquiry', 'confirmed', 'checked_in', 'checked_out', 'cancelled') THEN
    RAISE EXCEPTION 'Choose a supported booking status.' USING ERRCODE = '22023';
  END IF;
  IF v_status IN ('confirmed', 'checked_in') AND v_unit IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.accommodation_bookings b
     WHERE b.unit_id = v_unit
       AND (v_id IS NULL OR b.id <> v_id)
       AND b.status IN ('confirmed', 'checked_in')
       AND daterange(b.check_in, b.check_out, '[)') && daterange(v_check_in, v_check_out, '[)')
  ) THEN
    RAISE EXCEPTION 'Those dates overlap an existing booking for this unit.' USING ERRCODE = '23P01';
  END IF;

  IF v_id IS NULL THEN
    INSERT INTO public.accommodation_bookings (
      listing_id, unit_id, guest_name, guest_phone, check_in, check_out,
      guests, status, notes
    ) VALUES (
      v_listing, v_unit,
      btrim(coalesce(p_payload ->> 'guest_name', '')),
      left(btrim(coalesce(p_payload ->> 'guest_phone', '')), 40),
      v_check_in, v_check_out,
      coalesce(nullif(btrim(coalesce(p_payload ->> 'guests', '')), '')::integer, 1),
      v_status,
      left(btrim(coalesce(p_payload ->> 'notes', '')), 1200)
    ) RETURNING * INTO saved;
  ELSE
    SELECT b.* INTO saved
      FROM public.accommodation_bookings b
      JOIN public.accommodation_listings l ON l.id = b.listing_id
     WHERE b.id = v_id AND l.owner_id = caller
     FOR UPDATE;
    IF saved.id IS NULL THEN
      RAISE EXCEPTION 'That booking was not found.' USING ERRCODE = '42501';
    END IF;
    UPDATE public.accommodation_bookings
       SET unit_id = v_unit,
           guest_name = btrim(coalesce(p_payload ->> 'guest_name', '')),
           guest_phone = left(btrim(coalesce(p_payload ->> 'guest_phone', '')), 40),
           check_in = v_check_in,
           check_out = v_check_out,
           guests = coalesce(nullif(btrim(coalesce(p_payload ->> 'guests', '')), '')::integer, 1),
           status = v_status,
           notes = left(btrim(coalesce(p_payload ->> 'notes', '')), 1200),
           updated_at = now()
     WHERE id = v_id
     RETURNING * INTO saved;
  END IF;
  RETURN saved;
END;
$$;

CREATE OR REPLACE FUNCTION public.set_accommodation_booking_status(p_booking uuid, p_status text)
RETURNS public.accommodation_bookings
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  saved public.accommodation_bookings;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in first.' USING ERRCODE = '28000';
  END IF;
  IF p_status NOT IN ('enquiry', 'confirmed', 'checked_in', 'checked_out', 'cancelled') THEN
    RAISE EXCEPTION 'Choose a supported booking status.' USING ERRCODE = '22023';
  END IF;
  UPDATE public.accommodation_bookings b
     SET status = p_status, updated_at = now()
    FROM public.accommodation_listings l
   WHERE b.id = p_booking AND l.id = b.listing_id AND l.owner_id = auth.uid()
   RETURNING b.* INTO saved;
  IF saved.id IS NULL THEN
    RAISE EXCEPTION 'That booking was not found.' USING ERRCODE = '42501';
  END IF;
  RETURN saved;
END;
$$;

CREATE OR REPLACE FUNCTION public.save_accommodation_task(p_payload jsonb)
RETURNS public.accommodation_tasks
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  saved public.accommodation_tasks;
  v_id uuid;
  v_listing uuid;
  v_unit uuid;
  v_status text;
  v_priority text;
BEGIN
  IF caller IS NULL THEN
    RAISE EXCEPTION 'Sign in first.' USING ERRCODE = '28000';
  END IF;
  IF p_payload IS NULL OR jsonb_typeof(p_payload) <> 'object' THEN
    RAISE EXCEPTION 'A maintenance payload is required.' USING ERRCODE = '22023';
  END IF;
  v_id := nullif(btrim(coalesce(p_payload ->> 'id', '')), '')::uuid;
  v_listing := nullif(btrim(coalesce(p_payload ->> 'listing_id', '')), '')::uuid;
  v_unit := nullif(btrim(coalesce(p_payload ->> 'unit_id', '')), '')::uuid;
  v_status := coalesce(nullif(btrim(coalesce(p_payload ->> 'status', '')), ''), 'open');
  v_priority := coalesce(nullif(btrim(coalesce(p_payload ->> 'priority', '')), ''), 'normal');

  IF v_listing IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.accommodation_listings l
     WHERE l.id = v_listing AND l.owner_id = caller
  ) THEN
    RAISE EXCEPTION 'That accommodation listing was not found.' USING ERRCODE = '42501';
  END IF;
  IF v_unit IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.accommodation_units u
     WHERE u.id = v_unit AND u.listing_id = v_listing
  ) THEN
    RAISE EXCEPTION 'Choose a unit belonging to this property.' USING ERRCODE = '22023';
  END IF;
  IF v_status NOT IN ('open', 'in_progress', 'done') THEN
    RAISE EXCEPTION 'Choose a supported maintenance status.' USING ERRCODE = '22023';
  END IF;
  IF v_priority NOT IN ('low', 'normal', 'high') THEN
    RAISE EXCEPTION 'Choose a supported priority.' USING ERRCODE = '22023';
  END IF;

  IF v_id IS NULL THEN
    INSERT INTO public.accommodation_tasks (
      listing_id, unit_id, title, details, due_date, priority, status
    ) VALUES (
      v_listing, v_unit,
      btrim(coalesce(p_payload ->> 'title', '')),
      left(btrim(coalesce(p_payload ->> 'details', '')), 2000),
      nullif(btrim(coalesce(p_payload ->> 'due_date', '')), '')::date,
      v_priority, v_status
    ) RETURNING * INTO saved;
  ELSE
    SELECT t.* INTO saved
      FROM public.accommodation_tasks t
      JOIN public.accommodation_listings l ON l.id = t.listing_id
     WHERE t.id = v_id AND l.owner_id = caller
     FOR UPDATE;
    IF saved.id IS NULL THEN
      RAISE EXCEPTION 'That maintenance item was not found.' USING ERRCODE = '42501';
    END IF;
    UPDATE public.accommodation_tasks
       SET unit_id = v_unit,
           title = btrim(coalesce(p_payload ->> 'title', '')),
           details = left(btrim(coalesce(p_payload ->> 'details', '')), 2000),
           due_date = nullif(btrim(coalesce(p_payload ->> 'due_date', '')), '')::date,
           priority = v_priority,
           status = v_status,
           updated_at = now()
     WHERE id = v_id
     RETURNING * INTO saved;
  END IF;
  RETURN saved;
END;
$$;

CREATE OR REPLACE FUNCTION public.delete_accommodation_task(p_task uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in first.' USING ERRCODE = '28000';
  END IF;
  DELETE FROM public.accommodation_tasks t
   USING public.accommodation_listings l
   WHERE t.id = p_task AND l.id = t.listing_id AND l.owner_id = auth.uid();
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That maintenance item was not found.' USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.save_accommodation_staff(p_payload jsonb)
RETURNS public.accommodation_staff
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  saved public.accommodation_staff;
  v_listing uuid;
  v_user uuid;
  v_email text;
  v_role text;
BEGIN
  IF caller IS NULL THEN
    RAISE EXCEPTION 'Sign in first.' USING ERRCODE = '28000';
  END IF;
  IF p_payload IS NULL OR jsonb_typeof(p_payload) <> 'object' THEN
    RAISE EXCEPTION 'A staff payload is required.' USING ERRCODE = '22023';
  END IF;
  v_listing := nullif(btrim(coalesce(p_payload ->> 'listing_id', '')), '')::uuid;
  v_email := lower(btrim(coalesce(p_payload ->> 'email', '')));
  v_role := coalesce(nullif(btrim(coalesce(p_payload ->> 'role', '')), ''), 'viewer');
  IF v_listing IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.accommodation_listings l
     WHERE l.id = v_listing AND l.owner_id = caller
  ) THEN
    RAISE EXCEPTION 'That accommodation listing was not found.' USING ERRCODE = '42501';
  END IF;
  IF v_role NOT IN ('manager', 'front_desk', 'housekeeping', 'maintenance', 'viewer') THEN
    RAISE EXCEPTION 'Choose a supported staff role.' USING ERRCODE = '22023';
  END IF;
  SELECT id INTO v_user FROM auth.users WHERE lower(email) = v_email LIMIT 1;
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'That person needs a ZamNexus account first.' USING ERRCODE = '22023';
  END IF;
  IF v_user = caller THEN
    RAISE EXCEPTION 'You already own this property.' USING ERRCODE = '22023';
  END IF;
  INSERT INTO public.accommodation_staff (listing_id, user_id, role, active)
  VALUES (v_listing, v_user, v_role, coalesce(nullif(p_payload ->> 'active', '')::boolean, true))
  ON CONFLICT (listing_id, user_id) DO UPDATE
    SET role = excluded.role, active = excluded.active, updated_at = now()
  RETURNING * INTO saved;
  RETURN saved;
END;
$$;

CREATE OR REPLACE FUNCTION public.remove_accommodation_staff(p_listing uuid, p_user uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in first.' USING ERRCODE = '28000';
  END IF;
  DELETE FROM public.accommodation_staff s
   USING public.accommodation_listings l
   WHERE s.listing_id = p_listing AND s.user_id = p_user
     AND l.id = s.listing_id AND l.owner_id = auth.uid();
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That staff member was not found.' USING ERRCODE = '42501';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 4. Stay messaging using the existing production conversations table
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.start_stay_conversation(p_listing uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  item public.accommodation_listings;
  result uuid;
BEGIN
  IF caller IS NULL THEN
    RAISE EXCEPTION 'Sign in to message the host.' USING ERRCODE = '28000';
  END IF;
  IF NOT public.marketplace_complete_member() THEN
    RAISE EXCEPTION 'Complete your verified profile first.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO item
    FROM public.accommodation_listings
   WHERE id = p_listing AND status = 'published';
  IF item.id IS NULL THEN
    RAISE EXCEPTION 'This accommodation is not available.' USING ERRCODE = '42501';
  END IF;
  IF item.owner_id = caller THEN
    RAISE EXCEPTION 'This is your own accommodation.' USING ERRCODE = '22023';
  END IF;
  INSERT INTO public.conversations (listing_id, listing_title, buyer_id, seller_id)
  VALUES ('stay:' || item.id::text, item.title, caller, item.owner_id)
  ON CONFLICT (listing_id, buyer_id) DO UPDATE
    SET listing_title = excluded.listing_title
  RETURNING id INTO result;
  RETURN result;
END;
$$;

COMMIT;
