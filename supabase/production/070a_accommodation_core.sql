-- ============================================================================
-- ZamNexus 070a accommodation core - PRODUCTION (part 1 of 3)
-- Project: tznbkieczyxwpyhpxeui
-- PENDING OWNER APPROVAL AND BACKUP. Run in order: 070a -> 070b -> 070c.
-- ============================================================================
-- Part 1 adds the internal validation helpers, the five accommodation tables
-- and the listing save/publish/delete functions. Safe to re-run: tables use
-- IF NOT EXISTS and functions use CREATE OR REPLACE. Nothing is exposed to the
-- app until part 3 adds stage3_capabilities() and the public views.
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
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This migration must be run by a privileged database operator.';
  END IF;
  IF coalesce(current_setting('zammarket.accommodation_070_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION 'Explicit approval missing for production 070.';
  END IF;
END;
$$;
-- 1. Small validation helpers (accommodation only)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.slugify_text(p_text text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT btrim(regexp_replace(lower(coalesce(p_text, '')), '[^a-z0-9]+', '-', 'g'), '-')
$$;

CREATE OR REPLACE FUNCTION public.safe_https_url(p_url text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT p_url IS NULL
      OR (length(p_url) <= 1200 AND p_url ~ '^https://[^[:space:]"<>]+$')
$$;

CREATE OR REPLACE FUNCTION public.clean_text_array(p_value jsonb, p_max integer, p_max_len integer)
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

CREATE OR REPLACE FUNCTION public.clean_url_array(p_value jsonb, p_max integer)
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

CREATE OR REPLACE FUNCTION public.unique_accommodation_slug(p_base text, p_id uuid DEFAULT NULL)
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
CREATE TABLE IF NOT EXISTS public.accommodation_listings (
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
CREATE INDEX IF NOT EXISTS accommodation_listings_owner ON public.accommodation_listings (owner_id, created_at DESC);
CREATE INDEX IF NOT EXISTS accommodation_listings_public ON public.accommodation_listings (status, created_at DESC);
CREATE INDEX IF NOT EXISTS accommodation_listings_city ON public.accommodation_listings (city, price);

CREATE TABLE IF NOT EXISTS public.accommodation_units (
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
CREATE INDEX IF NOT EXISTS accommodation_units_listing ON public.accommodation_units (listing_id, sort_order);

CREATE TABLE IF NOT EXISTS public.accommodation_bookings (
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
CREATE INDEX IF NOT EXISTS accommodation_bookings_listing ON public.accommodation_bookings (listing_id, check_in);
CREATE INDEX IF NOT EXISTS accommodation_bookings_unit ON public.accommodation_bookings (unit_id, check_in);

CREATE TABLE IF NOT EXISTS public.accommodation_tasks (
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
CREATE INDEX IF NOT EXISTS accommodation_tasks_listing ON public.accommodation_tasks (listing_id, status, due_date);

CREATE TABLE IF NOT EXISTS public.accommodation_staff (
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
CREATE OR REPLACE FUNCTION public.save_accommodation_listing(p_payload jsonb)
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

CREATE OR REPLACE FUNCTION public.publish_accommodation_listing(p_listing uuid, p_published boolean)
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

CREATE OR REPLACE FUNCTION public.delete_accommodation_listing(p_listing uuid)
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
COMMIT;
