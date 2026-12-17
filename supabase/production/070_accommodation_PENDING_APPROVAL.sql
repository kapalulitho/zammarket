-- ============================================================================
-- ZamNexus 070 accommodation-only migration - PRODUCTION
-- Project: tznbkieczyxwpyhpxeui (production)
-- PENDING OWNER APPROVAL AND BACKUP.
-- ============================================================================
-- This is the production-safe, accommodation-only adaptation of staging 057.
-- It intentionally does NOT create business storefronts, collections or
-- events: those depend on the business foundation that production does not
-- have yet. Storefront capability stays false.
--
-- What this adds:
--   1. Five accommodation tables with row-level security (listings, units,
--      bookings, tasks, staff).
--   2. Owner-only, server-authorised write functions (SECURITY DEFINER).
--   3. Two read-only public views that expose only published stays and active
--      units, with host contact details only when the host allows them.
--   4. start_stay_conversation(), which creates a normal conversation row in
--      the existing production conversations table (listing_id 'stay:<id>').
--   5. stage3_capabilities() advertising accommodation ONLY. Every other
--      feature flag is false so modules, commerce, storefronts, property,
--      delivery and operations remain switched off exactly as before.
--
-- Prerequisites (already present in production):
--   auth.users, public.marketplace_profiles, public.conversations,
--   public.marketplace_complete_member(), storage.objects, storage.buckets.
--
-- Run order:
--   0. Confirm a current production backup / restore point first.
--   1. Paste this entire file in the PRODUCTION SQL Editor and Run. The file
--      sets its own explicit approval variable and runs in one transaction.
--   2. Run 070_accommodation_verify_READ_ONLY.sql and compare with the
--      expected row at the bottom of that file.
--
-- This migration is additive. It drops no existing table, changes no existing
-- row or policy, and enables no payments, advertising or commissions.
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
  IF to_regclass('storage.objects') IS NULL OR to_regclass('storage.buckets') IS NULL THEN
    RAISE EXCEPTION 'The storage schema is missing.';
  END IF;
  IF coalesce(current_setting('zammarket.accommodation_070_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION 'Explicit approval missing for production 070.';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This migration must be run by a privileged database operator.';
  END IF;
  IF to_regclass('public.accommodation_listings') IS NOT NULL THEN
    RAISE EXCEPTION '070 already applied. Use the read-only verification script.';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 1. Small validation helpers (accommodation only)
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.slugify_text(p_text text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT btrim(regexp_replace(lower(coalesce(p_text, '')), '[^a-z0-9]+', '-', 'g'), '-')
$$;

CREATE FUNCTION public.safe_https_url(p_url text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT p_url IS NULL
      OR (length(p_url) <= 1200 AND p_url ~ '^https://[^[:space:]"<>]+$')
$$;

CREATE FUNCTION public.clean_text_array(p_value jsonb, p_max integer, p_max_len integer)
RETURNS text[]
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
DECLARE
  result text[] := '{}';
  item text;
  element jsonb;
BEGIN
  IF p_value IS NULL OR jsonb_typeof(p_value) <> 'array' THEN
    RETURN result;
  END IF;
  FOR element IN SELECT * FROM jsonb_array_elements(p_value) LOOP
    IF jsonb_typeof(element) <> 'string' THEN
      CONTINUE;
    END IF;
    item := btrim(regexp_replace(element #>> '{}', '[[:cntrl:]]', '', 'g'));
    item := left(item, greatest(p_max_len, 1));
    IF item <> '' AND NOT (item = ANY (result)) THEN
      result := array_append(result, item);
    END IF;
    EXIT WHEN cardinality(result) >= greatest(p_max, 1);
  END LOOP;
  RETURN result;
END;
$$;

CREATE FUNCTION public.clean_url_array(p_value jsonb, p_max integer)
RETURNS text[]
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
DECLARE
  result text[] := '{}';
  item text;
  element jsonb;
BEGIN
  IF p_value IS NULL OR jsonb_typeof(p_value) <> 'array' THEN
    RETURN result;
  END IF;
  FOR element IN SELECT * FROM jsonb_array_elements(p_value) LOOP
    IF jsonb_typeof(element) <> 'string' THEN
      CONTINUE;
    END IF;
    item := btrim(element #>> '{}');
    IF public.safe_https_url(item) AND NOT (item = ANY (result)) THEN
      result := array_append(result, item);
    END IF;
    EXIT WHEN cardinality(result) >= greatest(p_max, 1);
  END LOOP;
  RETURN result;
END;
$$;

CREATE FUNCTION public.unique_accommodation_slug(p_base text, p_id uuid DEFAULT NULL)
RETURNS text
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
DECLARE
  base text := left(nullif(public.slugify_text(p_base), ''), 54);
  candidate text;
  n integer := 1;
BEGIN
  IF base IS NULL THEN
    base := 'stay';
  END IF;
  candidate := base;
  LOOP
    IF NOT EXISTS (
      SELECT 1 FROM public.accommodation_listings
       WHERE slug = candidate AND (p_id IS NULL OR id <> p_id)
    ) THEN
      RETURN candidate;
    END IF;
    n := n + 1;
    candidate := base || '-' || n::text;
  END LOOP;
END;
$$;

-- ---------------------------------------------------------------------------
-- 2. Accommodation tables (no business organisation attachment yet)
-- ---------------------------------------------------------------------------
CREATE TABLE public.accommodation_listings (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id         uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  slug             text NOT NULL UNIQUE CHECK (slug ~ '^[a-z0-9][a-z0-9-]{2,79}$'),
  title            text NOT NULL CHECK (length(btrim(title)) BETWEEN 3 AND 140),
  property_type    text NOT NULL CHECK (property_type IN (
                     'entire_house', 'apartment', 'holiday_home', 'cottage',
                     'bedroom', 'spare_room', 'shared_space', 'other'
                   )),
  description      text NOT NULL CHECK (length(btrim(description)) BETWEEN 20 AND 6000),
  province         text NOT NULL DEFAULT '' CHECK (length(province) <= 80),
  city             text NOT NULL CHECK (length(btrim(city)) BETWEEN 2 AND 120),
  area             text NOT NULL DEFAULT '' CHECK (length(area) <= 120),
  price            numeric(12,2) NOT NULL CHECK (price >= 0),
  price_period     text NOT NULL DEFAULT 'night' CHECK (price_period IN ('night', 'week', 'month', 'total')),
  capacity_guests  integer NOT NULL DEFAULT 1 CHECK (capacity_guests BETWEEN 1 AND 50),
  bedrooms         integer NOT NULL DEFAULT 0 CHECK (bedrooms BETWEEN 0 AND 50),
  beds             integer NOT NULL DEFAULT 0 CHECK (beds BETWEEN 0 AND 100),
  bathrooms        integer NOT NULL DEFAULT 0 CHECK (bathrooms BETWEEN 0 AND 50),
  facilities       text[] NOT NULL DEFAULT '{}' CHECK (cardinality(facilities) <= 30),
  photos           text[] NOT NULL DEFAULT '{}' CHECK (cardinality(photos) <= 12),
  availability_mode text NOT NULL DEFAULT 'contact' CHECK (availability_mode IN ('always', 'dates', 'contact')),
  available_from   date,
  minimum_stay     integer NOT NULL DEFAULT 1 CHECK (minimum_stay BETWEEN 1 AND 365),
  contact_method   text NOT NULL DEFAULT 'message' CHECK (contact_method IN ('message', 'whatsapp', 'phone', 'email')),
  advanced_enabled boolean NOT NULL DEFAULT false,
  status           text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'published', 'paused')),
  published_at     timestamptz,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX accommodation_listings_owner ON public.accommodation_listings (owner_id, created_at DESC);
CREATE INDEX accommodation_listings_public ON public.accommodation_listings (status, created_at DESC);
CREATE INDEX accommodation_listings_city ON public.accommodation_listings (city, price);

CREATE TABLE public.accommodation_units (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  listing_id    uuid NOT NULL REFERENCES public.accommodation_listings(id) ON DELETE CASCADE,
  name          text NOT NULL CHECK (length(btrim(name)) BETWEEN 2 AND 120),
  unit_type     text NOT NULL DEFAULT 'room' CHECK (unit_type IN ('room', 'suite', 'apartment', 'bed', 'whole_property', 'pitch')),
  section       text NOT NULL DEFAULT '' CHECK (length(section) <= 100),
  floor         text NOT NULL DEFAULT '' CHECK (length(floor) <= 60),
  capacity      integer NOT NULL DEFAULT 1 CHECK (capacity BETWEEN 1 AND 30),
  price         numeric(12,2) NOT NULL DEFAULT 0 CHECK (price >= 0),
  price_period  text NOT NULL DEFAULT 'night' CHECK (price_period IN ('night', 'week', 'month', 'total')),
  amenities     text[] NOT NULL DEFAULT '{}' CHECK (cardinality(amenities) <= 30),
  photos        text[] NOT NULL DEFAULT '{}' CHECK (cardinality(photos) <= 10),
  status        text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'inactive')),
  sort_order    integer NOT NULL DEFAULT 0,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX accommodation_units_listing ON public.accommodation_units (listing_id, sort_order);

CREATE TABLE public.accommodation_bookings (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  listing_id  uuid NOT NULL REFERENCES public.accommodation_listings(id) ON DELETE CASCADE,
  unit_id     uuid REFERENCES public.accommodation_units(id) ON DELETE SET NULL,
  guest_name  text NOT NULL CHECK (length(btrim(guest_name)) BETWEEN 2 AND 120),
  guest_phone text NOT NULL DEFAULT '' CHECK (length(guest_phone) <= 40),
  check_in    date NOT NULL,
  check_out   date NOT NULL,
  guests      integer NOT NULL DEFAULT 1 CHECK (guests BETWEEN 1 AND 30),
  status      text NOT NULL DEFAULT 'enquiry' CHECK (status IN ('enquiry', 'confirmed', 'checked_in', 'checked_out', 'cancelled')),
  notes       text NOT NULL DEFAULT '' CHECK (length(notes) <= 1200),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now(),
  CHECK (check_out > check_in)
);
CREATE INDEX accommodation_bookings_listing ON public.accommodation_bookings (listing_id, check_in);
CREATE INDEX accommodation_bookings_unit ON public.accommodation_bookings (unit_id, check_in);

CREATE TABLE public.accommodation_tasks (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  listing_id  uuid NOT NULL REFERENCES public.accommodation_listings(id) ON DELETE CASCADE,
  unit_id     uuid REFERENCES public.accommodation_units(id) ON DELETE SET NULL,
  title       text NOT NULL CHECK (length(btrim(title)) BETWEEN 2 AND 160),
  details     text NOT NULL DEFAULT '' CHECK (length(details) <= 2000),
  due_date    date,
  priority    text NOT NULL DEFAULT 'normal' CHECK (priority IN ('low', 'normal', 'high')),
  status      text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'in_progress', 'done')),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX accommodation_tasks_listing ON public.accommodation_tasks (listing_id, status, due_date);

CREATE TABLE public.accommodation_staff (
  listing_id  uuid NOT NULL REFERENCES public.accommodation_listings(id) ON DELETE CASCADE,
  user_id     uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role        text NOT NULL DEFAULT 'viewer' CHECK (role IN ('manager', 'front_desk', 'housekeeping', 'maintenance', 'viewer')),
  active      boolean NOT NULL DEFAULT true,
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (listing_id, user_id)
);

-- ---------------------------------------------------------------------------
-- 3. Accommodation write functions (owner only, validated)
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.save_accommodation_listing(p_payload jsonb)
RETURNS public.accommodation_listings
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  saved public.accommodation_listings;
  v_id uuid;
  v_slug text;
  v_title text;
  v_type text;
  v_description text;
  v_province text;
  v_city text;
  v_area text;
  v_price numeric;
  v_period text;
  v_guests integer;
  v_bedrooms integer;
  v_beds integer;
  v_bathrooms integer;
  v_facilities text[];
  v_photos text[];
  v_availability text;
  v_available_from date;
  v_minimum integer;
  v_contact text;
  v_advanced boolean;
  v_status text;
  v_published_at timestamptz;
BEGIN
  IF caller IS NULL THEN
    RAISE EXCEPTION 'Sign in to publish accommodation.' USING ERRCODE = '28000';
  END IF;
  IF NOT public.marketplace_complete_member() THEN
    RAISE EXCEPTION 'Complete your verified profile first.' USING ERRCODE = '42501';
  END IF;
  IF p_payload IS NULL OR jsonb_typeof(p_payload) <> 'object' THEN
    RAISE EXCEPTION 'A listing payload is required.' USING ERRCODE = '22023';
  END IF;

  v_id := nullif(btrim(coalesce(p_payload ->> 'id', '')), '')::uuid;

  v_title := btrim(coalesce(p_payload ->> 'title', ''));
  v_type := btrim(coalesce(p_payload ->> 'property_type', ''));
  v_description := btrim(coalesce(p_payload ->> 'description', ''));
  v_province := btrim(coalesce(p_payload ->> 'province', ''));
  v_city := btrim(coalesce(p_payload ->> 'city', ''));
  v_area := btrim(coalesce(p_payload ->> 'area', ''));
  v_period := coalesce(nullif(btrim(coalesce(p_payload ->> 'price_period', '')), ''), 'night');
  v_availability := coalesce(nullif(btrim(coalesce(p_payload ->> 'availability_mode', '')), ''), 'contact');
  v_contact := coalesce(nullif(btrim(coalesce(p_payload ->> 'contact_method', '')), ''), 'message');
  v_status := coalesce(nullif(btrim(coalesce(p_payload ->> 'status', '')), ''), 'draft');
  v_advanced := coalesce(nullif(p_payload ->> 'advanced_enabled', '')::boolean, false);
  v_price := nullif(btrim(coalesce(p_payload ->> 'price', '')), '')::numeric;
  v_guests := coalesce(nullif(btrim(coalesce(p_payload ->> 'capacity_guests', '')), '')::integer, 1);
  v_bedrooms := coalesce(nullif(btrim(coalesce(p_payload ->> 'bedrooms', '')), '')::integer, 0);
  v_beds := coalesce(nullif(btrim(coalesce(p_payload ->> 'beds', '')), '')::integer, 0);
  v_bathrooms := coalesce(nullif(btrim(coalesce(p_payload ->> 'bathrooms', '')), '')::integer, 0);
  v_minimum := coalesce(nullif(btrim(coalesce(p_payload ->> 'minimum_stay', '')), '')::integer, 1);
  v_available_from := nullif(btrim(coalesce(p_payload ->> 'available_from', '')), '')::date;

  IF length(v_title) < 3 OR length(v_title) > 140 THEN
    RAISE EXCEPTION 'Give the place a title between 3 and 140 characters.' USING ERRCODE = '22023';
  END IF;
  IF v_type NOT IN ('entire_house', 'apartment', 'holiday_home', 'cottage', 'bedroom', 'spare_room', 'shared_space', 'other') THEN
    RAISE EXCEPTION 'Choose a supported accommodation type.' USING ERRCODE = '22023';
  END IF;
  IF length(v_description) < 20 OR length(v_description) > 6000 THEN
    RAISE EXCEPTION 'Describe the place in 20 to 6,000 characters.' USING ERRCODE = '22023';
  END IF;
  IF length(v_city) < 2 OR length(v_city) > 120 THEN
    RAISE EXCEPTION 'Enter the town or city.' USING ERRCODE = '22023';
  END IF;
  IF v_price IS NULL OR v_price < 0 THEN
    RAISE EXCEPTION 'Enter a valid price.' USING ERRCODE = '22023';
  END IF;
  IF v_period NOT IN ('night', 'week', 'month', 'total') THEN
    RAISE EXCEPTION 'Choose a supported price period.' USING ERRCODE = '22023';
  END IF;
  IF v_availability NOT IN ('always', 'dates', 'contact') THEN
    RAISE EXCEPTION 'Choose a supported availability arrangement.' USING ERRCODE = '22023';
  END IF;
  IF v_contact NOT IN ('message', 'whatsapp', 'phone', 'email') THEN
    RAISE EXCEPTION 'Choose a supported contact method.' USING ERRCODE = '22023';
  END IF;
  IF v_status NOT IN ('draft', 'published', 'paused') THEN
    RAISE EXCEPTION 'Choose a supported listing status.' USING ERRCODE = '22023';
  END IF;

  v_facilities := public.clean_text_array(p_payload -> 'facilities', 30, 60);
  v_photos := public.clean_url_array(p_payload -> 'photos', 12);

  IF v_status = 'published' AND cardinality(v_photos) = 0 THEN
    RAISE EXCEPTION 'Add at least one photo before publishing.' USING ERRCODE = '22023';
  END IF;
  IF v_status = 'published' AND v_availability = 'dates' AND v_available_from IS NULL THEN
    RAISE EXCEPTION 'Choose the first available date.' USING ERRCODE = '22023';
  END IF;

  IF v_id IS NULL THEN
    v_slug := public.unique_accommodation_slug(v_title, NULL);
    INSERT INTO public.accommodation_listings (
      owner_id, slug, title, property_type, description,
      province, city, area, price, price_period, capacity_guests,
      bedrooms, beds, bathrooms, facilities, photos, availability_mode,
      available_from, minimum_stay, contact_method, advanced_enabled,
      status, published_at
    ) VALUES (
      caller, v_slug, v_title, v_type, v_description,
      left(v_province, 80), v_city, left(v_area, 120), v_price, v_period, v_guests,
      v_bedrooms, v_beds, v_bathrooms, v_facilities, v_photos, v_availability,
      v_available_from, v_minimum, v_contact, v_advanced,
      v_status, CASE WHEN v_status = 'published' THEN now() ELSE NULL END
    ) RETURNING * INTO saved;
  ELSE
    SELECT * INTO saved
      FROM public.accommodation_listings
     WHERE id = v_id AND owner_id = caller
     FOR UPDATE;
    IF saved.id IS NULL THEN
      RAISE EXCEPTION 'That accommodation listing was not found.' USING ERRCODE = '42501';
    END IF;
    v_published_at := CASE
      WHEN v_status = 'published' THEN coalesce(saved.published_at, now())
      ELSE saved.published_at
    END;
    UPDATE public.accommodation_listings
       SET title = v_title,
           property_type = v_type,
           description = v_description,
           province = left(v_province, 80),
           city = v_city,
           area = left(v_area, 120),
           price = v_price,
           price_period = v_period,
           capacity_guests = v_guests,
           bedrooms = v_bedrooms,
           beds = v_beds,
           bathrooms = v_bathrooms,
           facilities = v_facilities,
           photos = v_photos,
           availability_mode = v_availability,
           available_from = v_available_from,
           minimum_stay = v_minimum,
           contact_method = v_contact,
           advanced_enabled = v_advanced,
           status = v_status,
           published_at = v_published_at,
           updated_at = now()
     WHERE id = v_id
     RETURNING * INTO saved;
  END IF;
  RETURN saved;
END;
$$;

CREATE FUNCTION public.publish_accommodation_listing(p_listing uuid, p_published boolean)
RETURNS public.accommodation_listings
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  saved public.accommodation_listings;
BEGIN
  IF caller IS NULL THEN
    RAISE EXCEPTION 'Sign in first.' USING ERRCODE = '28000';
  END IF;
  SELECT * INTO saved
    FROM public.accommodation_listings
   WHERE id = p_listing AND owner_id = caller
   FOR UPDATE;
  IF saved.id IS NULL THEN
    RAISE EXCEPTION 'That accommodation listing was not found.' USING ERRCODE = '42501';
  END IF;
  IF coalesce(p_published, false) AND cardinality(saved.photos) = 0 THEN
    RAISE EXCEPTION 'Add at least one photo before publishing.' USING ERRCODE = '22023';
  END IF;
  UPDATE public.accommodation_listings
     SET status = CASE WHEN coalesce(p_published, false) THEN 'published' ELSE 'paused' END,
         published_at = CASE WHEN coalesce(p_published, false) THEN coalesce(published_at, now()) ELSE published_at END,
         updated_at = now()
   WHERE id = p_listing
   RETURNING * INTO saved;
  RETURN saved;
END;
$$;

CREATE FUNCTION public.delete_accommodation_listing(p_listing uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in first.' USING ERRCODE = '28000';
  END IF;
  DELETE FROM public.accommodation_listings
   WHERE id = p_listing AND owner_id = auth.uid();
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That accommodation listing was not found.' USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE FUNCTION public.save_accommodation_unit(p_payload jsonb)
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

CREATE FUNCTION public.delete_accommodation_unit(p_unit uuid)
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

CREATE FUNCTION public.save_accommodation_booking(p_payload jsonb)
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

CREATE FUNCTION public.set_accommodation_booking_status(p_booking uuid, p_status text)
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

CREATE FUNCTION public.save_accommodation_task(p_payload jsonb)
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

CREATE FUNCTION public.delete_accommodation_task(p_task uuid)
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

CREATE FUNCTION public.save_accommodation_staff(p_payload jsonb)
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

CREATE FUNCTION public.remove_accommodation_staff(p_listing uuid, p_user uuid)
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
CREATE FUNCTION public.start_stay_conversation(p_listing uuid)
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

-- ---------------------------------------------------------------------------
-- 5. Public views: only published stays and active units
-- ---------------------------------------------------------------------------
-- Production has no account suspension helpers. Keep the same named predicate
-- so the public view stays stable and can later be tightened in one place.
CREATE FUNCTION public.accommodation_owner_visible(p_user uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT p_user IS NOT NULL
     AND EXISTS (SELECT 1 FROM auth.users u WHERE u.id = p_user)
$$;

CREATE VIEW public.public_accommodation_listings AS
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

CREATE VIEW public.public_accommodation_units AS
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

CREATE POLICY accommodation_listing_owner_read ON public.accommodation_listings
  FOR SELECT TO authenticated
  USING (owner_id = (SELECT auth.uid()));

CREATE POLICY accommodation_unit_owner_read ON public.accommodation_units
  FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.accommodation_listings l
     WHERE l.id = listing_id AND l.owner_id = (SELECT auth.uid())
  ));

CREATE POLICY accommodation_booking_owner_read ON public.accommodation_bookings
  FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.accommodation_listings l
     WHERE l.id = listing_id AND l.owner_id = (SELECT auth.uid())
  ));

CREATE POLICY accommodation_task_owner_read ON public.accommodation_tasks
  FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.accommodation_listings l
     WHERE l.id = listing_id AND l.owner_id = (SELECT auth.uid())
  ));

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

REVOKE ALL ON FUNCTION public.accommodation_owner_visible(uuid) FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.accommodation_owner_visible(uuid) TO anon, authenticated;

-- Internal validation helpers are used by the SECURITY DEFINER write functions
-- and need no direct browser execution.
REVOKE ALL ON FUNCTION public.slugify_text(text) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.safe_https_url(text) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.clean_text_array(jsonb, integer, integer) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.clean_url_array(jsonb, integer) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.unique_accommodation_slug(text, uuid) FROM public, anon, authenticated;

REVOKE ALL ON FUNCTION public.save_accommodation_listing(jsonb) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.publish_accommodation_listing(uuid, boolean) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.delete_accommodation_listing(uuid) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.save_accommodation_unit(jsonb) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.delete_accommodation_unit(uuid) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.save_accommodation_booking(jsonb) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.set_accommodation_booking_status(uuid, text) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.save_accommodation_task(jsonb) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.delete_accommodation_task(uuid) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.save_accommodation_staff(jsonb) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.remove_accommodation_staff(uuid, uuid) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.start_stay_conversation(uuid) FROM public, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.save_accommodation_listing(jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.publish_accommodation_listing(uuid, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.delete_accommodation_listing(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_accommodation_unit(jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.delete_accommodation_unit(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_accommodation_booking(jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_accommodation_booking_status(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_accommodation_task(jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.delete_accommodation_task(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_accommodation_staff(jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.remove_accommodation_staff(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.start_stay_conversation(uuid) TO authenticated;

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
-- Rollback (destroys production accommodation data only; confirm backup):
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
