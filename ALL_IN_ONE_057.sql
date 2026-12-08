-- ============================================================================
-- ZamNexus 057 accommodation + business storefronts - ONE-PASTE STAGING BUNDLE
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- Never run this against production tznbkieczyxwpyhpxeui.
-- ============================================================================
-- Use this after 052, 053, 054, 055 and 056 are applied.
-- Contains, in order:
--   1. read-only preflight (confirms the chain and that 057 is absent)
--   2. the 057 migration with its explicit approval flag
--   3. read-only verification and hard guarantees
-- 
-- Paste the whole file into the staging Supabase SQL Editor and run once.
-- Expected final notice: "OK: accommodation and storefront guarantees hold".
-- Nothing is published automatically: a host publishes a place themselves and
-- a storefront can only go live after its business is verified and published.
-- ============================================================================


-- ----------------------------------------------------------------------------
-- PART 1 - PREFLIGHT 057 (READ ONLY)
-- ----------------------------------------------------------------------------
-- ============================================================================
-- ZamNexus 057 preflight - READ ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- ============================================================================

SELECT
  to_regclass('public.business_organisations') IS NOT NULL AS business_foundation,
  to_regprocedure('public.business_is_owner(uuid)') IS NOT NULL AS business_owner_helper,
  to_regprocedure('public.account_suspended(uuid)') IS NOT NULL AS account_state_helper,
  to_regprocedure('public.business_publication_enabled()') IS NOT NULL AS publication_switch,
  to_regclass('public.accommodation_listings') IS NULL AS accommodation_absent,
  to_regclass('public.business_storefronts') IS NULL AS storefronts_absent,
  to_regprocedure('public.save_accommodation_listing(jsonb)') IS NULL AS accommodation_function_absent,
  EXISTS (SELECT 1 FROM storage.buckets WHERE id = 'listing-images' AND public) AS public_image_bucket,
  (SELECT count(*) FROM public.business_organisations) AS business_rows,
  current_user NOT IN ('anon', 'authenticated') AS privileged_operator;

-- Expected: business_foundation, business_owner_helper, account_state_helper,
-- publication_switch, accommodation_absent, storefronts_absent,
-- accommodation_function_absent, public_image_bucket and privileged_operator
-- true.



-- ----------------------------------------------------------------------------
-- PART 2 - APPLY 057
-- ----------------------------------------------------------------------------
set zammarket.accommodation_storefronts_057_approved = 'yes';

-- ============================================================================
-- ZamNexus 057 simple accommodation + branded business storefronts
-- STAGING ONLY. DO NOT RUN AGAINST PRODUCTION.
-- ============================================================================
-- This migration adds the two features the marketplace still needs:
--
--   A. Accommodation that starts simple and can grow.
--      - One complete listing for a house, apartment, cottage, bedroom or
--        spare room. No building/floor/room tree is required.
--      - Optional advanced records (units, bookings, maintenance, staff) are
--        created only when the owner switches advanced mode on.
--      - The public URL (/stay/<slug>) never changes when advanced mode is
--        enabled: the listing keeps its identity, photos and ownership.
--
--   B. A branded storefront for every approved business.
--      - One storefront per business organisation, at /store/<slug>.
--      - Templates, approved colour themes and structured JSON sections.
--      - Collections and featured products point at existing listings. No
--        product row is duplicated.
--      - Nothing is public until the business itself is verified and published
--        and the owner explicitly publishes the storefront.
--
-- Run order:
--   1. 052 -> 053 -> 054 -> 055 -> 056 (already applied)
--   2. This file, in one session after:
--        set zammarket.accommodation_storefronts_057_approved = 'yes';
--   3. 057_accommodation_storefronts_VERIFY_READ_ONLY.sql
--
-- This migration is additive. It drops no table, deletes no row and changes no
-- existing policy. It does not enable payments, advertising or commissions.
-- ============================================================================

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

DO $$
BEGIN
  IF to_regclass('public.business_organisations') IS NULL
     OR to_regprocedure('public.business_is_owner(uuid)') IS NULL THEN
    RAISE EXCEPTION 'Run 022 and 052 first: the business foundation is missing.';
  END IF;
  IF to_regprocedure('public.account_suspended(uuid)') IS NULL
     OR to_regprocedure('public.account_restricted(uuid)') IS NULL THEN
    RAISE EXCEPTION 'Run 052 first: the account-state helpers are missing.';
  END IF;
  IF to_regprocedure('public.business_publication_enabled()') IS NULL THEN
    RAISE EXCEPTION 'Run 054 first: the business publication switch is missing.';
  END IF;
  IF to_regclass('storage.objects') IS NULL OR to_regclass('storage.buckets') IS NULL THEN
    RAISE EXCEPTION 'The storage schema is missing.';
  END IF;
  IF coalesce(current_setting('zammarket.accommodation_storefronts_057_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION
      'Explicit approval missing. Run: set zammarket.accommodation_storefronts_057_approved = ''yes'';';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This migration must be run by a privileged database operator.';
  END IF;
  IF to_regclass('public.accommodation_listings') IS NOT NULL
     OR to_regclass('public.business_storefronts') IS NOT NULL THEN
    RAISE EXCEPTION '057 already applied. Use the verification script.';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 1. Small, shared validation helpers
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

CREATE FUNCTION public.clean_id_array(p_value jsonb, p_max integer)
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
    IF item ~ '^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$' AND NOT (item = ANY (result)) THEN
      result := array_append(result, item);
    END IF;
    EXIT WHEN cardinality(result) >= greatest(p_max, 1);
  END LOOP;
  RETURN result;
END;
$$;

CREATE FUNCTION public.storefront_sections_clean(p_sections jsonb)
RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
DECLARE
  result jsonb := '[]'::jsonb;
  element jsonb;
  obj jsonb;
  kind text;
  image_url text;
  i integer := 0;
BEGIN
  IF p_sections IS NULL OR jsonb_typeof(p_sections) <> 'array' THEN
    RETURN result;
  END IF;
  FOR element IN SELECT * FROM jsonb_array_elements(p_sections) LOOP
    i := i + 1;
    EXIT WHEN i > 12;
    IF jsonb_typeof(element) <> 'object' THEN
      CONTINUE;
    END IF;
    kind := element ->> 'type';
    IF kind NOT IN ('hero', 'featured', 'collections', 'categories', 'banner', 'about', 'contact', 'products') THEN
      CONTINUE;
    END IF;
    obj := jsonb_build_object(
      'id', left(coalesce(nullif(regexp_replace(coalesce(element ->> 'id', ''), '[^a-zA-Z0-9_-]', '', 'g'), ''), 'section-' || i::text), 40),
      'type', kind,
      'title', left(btrim(regexp_replace(coalesce(element ->> 'title', ''), '<[a-zA-Z/!][^>]*>', '', 'g')), 120),
      'body', left(btrim(regexp_replace(coalesce(element ->> 'body', ''), '<[a-zA-Z/!][^>]*>', '', 'g')), 600),
      'collection_slug', left(btrim(coalesce(element ->> 'collection_slug', '')), 60)
    );
    image_url := nullif(btrim(coalesce(element ->> 'image_url', '')), '');
    IF public.safe_https_url(image_url) THEN
      obj := obj || jsonb_build_object('image_url', image_url);
    END IF;
    result := result || jsonb_build_array(obj);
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

CREATE FUNCTION public.unique_storefront_slug(p_base text, p_id uuid DEFAULT NULL)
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
    base := 'store';
  END IF;
  candidate := base;
  LOOP
    IF NOT EXISTS (
      SELECT 1 FROM public.business_storefronts
       WHERE slug = candidate AND (p_id IS NULL OR id <> p_id)
    ) THEN
      RETURN candidate;
    END IF;
    n := n + 1;
    candidate := base || '-' || n::text;
  END LOOP;
END;
$$;

CREATE FUNCTION public.unique_collection_slug(p_storefront uuid, p_base text, p_id uuid DEFAULT NULL)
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
    base := 'collection';
  END IF;
  candidate := base;
  LOOP
    IF NOT EXISTS (
      SELECT 1 FROM public.storefront_collections
       WHERE storefront_id = p_storefront AND slug = candidate AND (p_id IS NULL OR id <> p_id)
    ) THEN
      RETURN candidate;
    END IF;
    n := n + 1;
    candidate := base || '-' || n::text;
  END LOOP;
END;
$$;

-- ---------------------------------------------------------------------------
-- 2. Simple accommodation listing
-- ---------------------------------------------------------------------------
CREATE TABLE public.accommodation_listings (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id         uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  organisation_id  uuid REFERENCES public.business_organisations(id) ON DELETE SET NULL,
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

-- Optional advanced records. They are inert until the owner turns advanced
-- mode on, and they never change the listing's identity or public URL.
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
-- 3. Branded business storefront
-- ---------------------------------------------------------------------------
CREATE TABLE public.business_storefronts (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organisation_id     uuid NOT NULL UNIQUE REFERENCES public.business_organisations(id) ON DELETE CASCADE,
  owner_id            uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  slug                text NOT NULL UNIQUE CHECK (slug ~ '^[a-z0-9][a-z0-9-]{2,79}$'),
  template            text NOT NULL DEFAULT 'retail' CHECK (template IN (
                        'fashion', 'electronics', 'furniture', 'grocery',
                        'beauty', 'retail', 'services', 'food'
                      )),
  theme               text NOT NULL DEFAULT 'navy-gold' CHECK (theme IN (
                        'navy-gold', 'forest-sand', 'terracotta-cream',
                        'slate-blue', 'rose-ivory', 'charcoal-gold'
                      )),
  tagline             text NOT NULL DEFAULT '' CHECK (length(tagline) <= 160),
  about               text NOT NULL DEFAULT '' CHECK (length(about) <= 3000),
  logo_url            text CHECK (public.safe_https_url(logo_url)),
  cover_url           text CHECK (public.safe_https_url(cover_url)),
  sections            jsonb NOT NULL DEFAULT '[]'::jsonb
                        CHECK (jsonb_typeof(sections) = 'array' AND jsonb_array_length(sections) <= 12),
  featured_listing_ids text[] NOT NULL DEFAULT '{}' CHECK (cardinality(featured_listing_ids) <= 24),
  status              text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'published')),
  published_at        timestamptz,
  created_at          timestamptz NOT NULL DEFAULT now(),
  updated_at          timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX business_storefronts_owner ON public.business_storefronts (owner_id);

CREATE TABLE public.storefront_collections (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  storefront_id uuid NOT NULL REFERENCES public.business_storefronts(id) ON DELETE CASCADE,
  title         text NOT NULL CHECK (length(btrim(title)) BETWEEN 2 AND 120),
  slug          text NOT NULL CHECK (slug ~ '^[a-z0-9][a-z0-9-]{1,79}$'),
  description   text NOT NULL DEFAULT '' CHECK (length(description) <= 600),
  listing_ids   text[] NOT NULL DEFAULT '{}' CHECK (cardinality(listing_ids) <= 48),
  sort_order    integer NOT NULL DEFAULT 0,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now(),
  UNIQUE (storefront_id, slug)
);
CREATE INDEX storefront_collections_store ON public.storefront_collections (storefront_id, sort_order);

CREATE TABLE public.storefront_events (
  id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  storefront_id uuid NOT NULL REFERENCES public.business_storefronts(id) ON DELETE CASCADE,
  event_type    text NOT NULL CHECK (event_type IN ('view', 'product_click', 'contact')),
  listing_id    text CHECK (listing_id IS NULL OR listing_id ~ '^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$'),
  viewer_id     uuid,
  created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX storefront_events_store ON public.storefront_events (storefront_id, created_at DESC);

-- ---------------------------------------------------------------------------
-- 4. Accommodation write functions (owner only, validated)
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
  v_org uuid;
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
  IF coalesce(public.account_restricted(caller), false) THEN
    RAISE EXCEPTION 'Your account is restricted. Open Safety to review the reason or appeal.' USING ERRCODE = '42501';
  END IF;
  IF p_payload IS NULL OR jsonb_typeof(p_payload) <> 'object' THEN
    RAISE EXCEPTION 'A listing payload is required.' USING ERRCODE = '22023';
  END IF;

  v_id := nullif(btrim(coalesce(p_payload ->> 'id', '')), '')::uuid;
  v_org := nullif(btrim(coalesce(p_payload ->> 'organisation_id', '')), '')::uuid;
  IF v_org IS NOT NULL AND NOT public.business_is_owner(v_org) THEN
    RAISE EXCEPTION 'You can only attach your own business.' USING ERRCODE = '42501';
  END IF;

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
      owner_id, organisation_id, slug, title, property_type, description,
      province, city, area, price, price_period, capacity_guests,
      bedrooms, beds, bathrooms, facilities, photos, availability_mode,
      available_from, minimum_stay, contact_method, advanced_enabled,
      status, published_at
    ) VALUES (
      caller, v_org, v_slug, v_title, v_type, v_description,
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
       SET organisation_id = v_org,
           title = v_title,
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
-- 5. Storefront write functions (business owner only, validated)
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.save_business_storefront(p_payload jsonb)
RETURNS public.business_storefronts
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  saved public.business_storefronts;
  org public.business_organisations;
  v_id uuid;
  v_org uuid;
  v_slug text;
  v_template text;
  v_theme text;
  v_status text;
  v_logo text;
  v_cover text;
  v_published_at timestamptz;
BEGIN
  IF caller IS NULL THEN
    RAISE EXCEPTION 'Sign in to manage a storefront.' USING ERRCODE = '28000';
  END IF;
  IF p_payload IS NULL OR jsonb_typeof(p_payload) <> 'object' THEN
    RAISE EXCEPTION 'A storefront payload is required.' USING ERRCODE = '22023';
  END IF;
  v_id := nullif(btrim(coalesce(p_payload ->> 'id', '')), '')::uuid;
  v_org := nullif(btrim(coalesce(p_payload ->> 'organisation_id', '')), '')::uuid;
  IF v_org IS NULL THEN
    RAISE EXCEPTION 'Choose the business this storefront belongs to.' USING ERRCODE = '22023';
  END IF;
  SELECT * INTO org FROM public.business_organisations WHERE id = v_org;
  IF org.id IS NULL OR NOT public.business_is_owner(v_org) THEN
    RAISE EXCEPTION 'You can only manage your own business storefront.' USING ERRCODE = '42501';
  END IF;

  v_template := coalesce(nullif(btrim(coalesce(p_payload ->> 'template', '')), ''), 'retail');
  v_theme := coalesce(nullif(btrim(coalesce(p_payload ->> 'theme', '')), ''), 'navy-gold');
  v_status := coalesce(nullif(btrim(coalesce(p_payload ->> 'status', '')), ''), 'draft');
  IF v_template NOT IN ('fashion', 'electronics', 'furniture', 'grocery', 'beauty', 'retail', 'services', 'food') THEN
    RAISE EXCEPTION 'Choose a supported storefront template.' USING ERRCODE = '22023';
  END IF;
  IF v_theme NOT IN ('navy-gold', 'forest-sand', 'terracotta-cream', 'slate-blue', 'rose-ivory', 'charcoal-gold') THEN
    RAISE EXCEPTION 'Choose an approved colour combination.' USING ERRCODE = '22023';
  END IF;
  IF v_status NOT IN ('draft', 'published') THEN
    RAISE EXCEPTION 'Choose a supported storefront status.' USING ERRCODE = '22023';
  END IF;
  IF v_status = 'published' AND (
    org.status <> 'published'
    OR org.verification_state <> 'verified'
    OR NOT public.business_publication_enabled()
  ) THEN
    RAISE EXCEPTION 'Your business must be approved and published before the storefront can go live.' USING ERRCODE = '42501';
  END IF;

  v_logo := nullif(btrim(coalesce(p_payload ->> 'logo_url', '')), '');
  v_cover := nullif(btrim(coalesce(p_payload ->> 'cover_url', '')), '');
  IF v_logo IS NOT NULL AND NOT public.safe_https_url(v_logo) THEN
    RAISE EXCEPTION 'The logo must be a secure image URL.' USING ERRCODE = '22023';
  END IF;
  IF v_cover IS NOT NULL AND NOT public.safe_https_url(v_cover) THEN
    RAISE EXCEPTION 'The cover must be a secure image URL.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO saved
    FROM public.business_storefronts
   WHERE organisation_id = v_org
   FOR UPDATE;
  IF saved.id IS NOT NULL AND v_id IS NOT NULL AND saved.id <> v_id THEN
    RAISE EXCEPTION 'That storefront belongs to another business.' USING ERRCODE = '42501';
  END IF;

  IF saved.id IS NULL THEN
    v_slug := public.unique_storefront_slug(coalesce(nullif(btrim(coalesce(p_payload ->> 'slug', '')), ''), org.name), NULL);
    INSERT INTO public.business_storefronts (
      organisation_id, owner_id, slug, template, theme, tagline, about,
      logo_url, cover_url, sections, featured_listing_ids, status, published_at
    ) VALUES (
      v_org, caller, v_slug, v_template, v_theme,
      left(btrim(regexp_replace(coalesce(p_payload ->> 'tagline', ''), '<[a-zA-Z/!][^>]*>', '', 'g')), 160),
      left(btrim(regexp_replace(coalesce(p_payload ->> 'about', ''), '<[a-zA-Z/!][^>]*>', '', 'g')), 3000),
      v_logo, v_cover,
      public.storefront_sections_clean(p_payload -> 'sections'),
      public.clean_id_array(p_payload -> 'featured_listing_ids', 24),
      v_status,
      CASE WHEN v_status = 'published' THEN now() ELSE NULL END
    ) RETURNING * INTO saved;
  ELSE
    v_published_at := CASE
      WHEN v_status = 'published' THEN coalesce(saved.published_at, now())
      ELSE saved.published_at
    END;
    UPDATE public.business_storefronts
       SET template = v_template,
           theme = v_theme,
           tagline = left(btrim(regexp_replace(coalesce(p_payload ->> 'tagline', ''), '<[a-zA-Z/!][^>]*>', '', 'g')), 160),
           about = left(btrim(regexp_replace(coalesce(p_payload ->> 'about', ''), '<[a-zA-Z/!][^>]*>', '', 'g')), 3000),
           logo_url = v_logo,
           cover_url = v_cover,
           sections = public.storefront_sections_clean(p_payload -> 'sections'),
           featured_listing_ids = public.clean_id_array(p_payload -> 'featured_listing_ids', 24),
           status = v_status,
           published_at = v_published_at,
           updated_at = now()
     WHERE id = saved.id
     RETURNING * INTO saved;
  END IF;
  RETURN saved;
END;
$$;

CREATE FUNCTION public.set_storefront_status(p_storefront uuid, p_published boolean)
RETURNS public.business_storefronts
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  saved public.business_storefronts;
  org public.business_organisations;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in first.' USING ERRCODE = '28000';
  END IF;
  SELECT s.* INTO saved
    FROM public.business_storefronts s
   WHERE s.id = p_storefront
   FOR UPDATE;
  IF saved.id IS NULL OR NOT public.business_is_owner(saved.organisation_id) THEN
    RAISE EXCEPTION 'That storefront was not found.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO org FROM public.business_organisations WHERE id = saved.organisation_id;
  IF coalesce(p_published, false) AND (
    org.status <> 'published'
    OR org.verification_state <> 'verified'
    OR NOT public.business_publication_enabled()
  ) THEN
    RAISE EXCEPTION 'Your business must be approved and published before the storefront can go live.' USING ERRCODE = '42501';
  END IF;
  UPDATE public.business_storefronts
     SET status = CASE WHEN coalesce(p_published, false) THEN 'published' ELSE 'draft' END,
         published_at = CASE WHEN coalesce(p_published, false) THEN coalesce(published_at, now()) ELSE published_at END,
         updated_at = now()
   WHERE id = p_storefront
   RETURNING * INTO saved;
  RETURN saved;
END;
$$;

CREATE FUNCTION public.save_storefront_collection(p_payload jsonb)
RETURNS public.storefront_collections
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  saved public.storefront_collections;
  store public.business_storefronts;
  v_id uuid;
  v_store uuid;
  v_title text;
  v_slug text;
  v_ids text[];
  item text;
BEGIN
  IF caller IS NULL THEN
    RAISE EXCEPTION 'Sign in first.' USING ERRCODE = '28000';
  END IF;
  IF p_payload IS NULL OR jsonb_typeof(p_payload) <> 'object' THEN
    RAISE EXCEPTION 'A collection payload is required.' USING ERRCODE = '22023';
  END IF;
  v_id := nullif(btrim(coalesce(p_payload ->> 'id', '')), '')::uuid;
  v_store := nullif(btrim(coalesce(p_payload ->> 'storefront_id', '')), '')::uuid;
  SELECT * INTO store FROM public.business_storefronts WHERE id = v_store;
  IF store.id IS NULL OR NOT public.business_is_owner(store.organisation_id) THEN
    RAISE EXCEPTION 'You can only manage your own storefront collections.' USING ERRCODE = '42501';
  END IF;
  v_title := btrim(regexp_replace(coalesce(p_payload ->> 'title', ''), '<[a-zA-Z/!][^>]*>', '', 'g'));
  IF length(v_title) < 2 OR length(v_title) > 120 THEN
    RAISE EXCEPTION 'Give the collection a title between 2 and 120 characters.' USING ERRCODE = '22023';
  END IF;
  v_ids := public.clean_id_array(p_payload -> 'listing_ids', 48);
  FOREACH item IN ARRAY v_ids LOOP
    IF NOT EXISTS (
      SELECT 1 FROM public.listings l
       WHERE l.id::text = item
         AND coalesce(l.user_id, l.seller_id) = store.owner_id
         AND l.deleted_at IS NULL
    ) THEN
      RAISE EXCEPTION 'A collection can only contain products from this business.' USING ERRCODE = '42501';
    END IF;
  END LOOP;

  IF v_id IS NULL THEN
    v_slug := public.unique_collection_slug(v_store, coalesce(nullif(btrim(coalesce(p_payload ->> 'slug', '')), ''), v_title), NULL);
    INSERT INTO public.storefront_collections (
      storefront_id, title, slug, description, listing_ids, sort_order
    ) VALUES (
      v_store, v_title, v_slug,
      left(btrim(regexp_replace(coalesce(p_payload ->> 'description', ''), '<[a-zA-Z/!][^>]*>', '', 'g')), 600),
      v_ids,
      coalesce(nullif(btrim(coalesce(p_payload ->> 'sort_order', '')), '')::integer, 0)
    ) RETURNING * INTO saved;
  ELSE
    SELECT c.* INTO saved
      FROM public.storefront_collections c
     WHERE c.id = v_id AND c.storefront_id = v_store
     FOR UPDATE;
    IF saved.id IS NULL THEN
      RAISE EXCEPTION 'That collection was not found.' USING ERRCODE = '42501';
    END IF;
    UPDATE public.storefront_collections
       SET title = v_title,
           description = left(btrim(regexp_replace(coalesce(p_payload ->> 'description', ''), '<[a-zA-Z/!][^>]*>', '', 'g')), 600),
           listing_ids = v_ids,
           sort_order = coalesce(nullif(btrim(coalesce(p_payload ->> 'sort_order', '')), '')::integer, 0),
           updated_at = now()
     WHERE id = v_id
     RETURNING * INTO saved;
  END IF;
  RETURN saved;
END;
$$;

CREATE FUNCTION public.delete_storefront_collection(p_collection uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in first.' USING ERRCODE = '28000';
  END IF;
  DELETE FROM public.storefront_collections c
   USING public.business_storefronts s
   WHERE c.id = p_collection AND s.id = c.storefront_id
     AND public.business_is_owner(s.organisation_id);
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That collection was not found.' USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE FUNCTION public.record_storefront_event(p_slug text, p_event text, p_listing_id text DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  store record;
BEGIN
  IF p_event NOT IN ('view', 'product_click', 'contact') THEN
    RAISE EXCEPTION 'Unsupported storefront event.' USING ERRCODE = '22023';
  END IF;
  SELECT * INTO store FROM public.public_storefronts WHERE slug = lower(btrim(coalesce(p_slug, '')));
  IF store.id IS NULL THEN
    RETURN;
  END IF;
  IF p_event = 'view' AND auth.uid() IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.storefront_events e
     WHERE e.storefront_id = store.id AND e.event_type = 'view'
       AND e.viewer_id = auth.uid() AND e.created_at > now() - interval '30 minutes'
  ) THEN
    RETURN;
  END IF;
  INSERT INTO public.storefront_events (storefront_id, event_type, listing_id, viewer_id)
  VALUES (store.id, p_event, nullif(btrim(coalesce(p_listing_id, '')), ''), auth.uid());
END;
$$;

CREATE FUNCTION public.storefront_analytics(p_storefront uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  store public.business_storefronts;
  v_products integer := 0;
  v_views integer := 0;
  v_clicks integer := 0;
  v_contacts integer := 0;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in first.' USING ERRCODE = '28000';
  END IF;
  SELECT * INTO store FROM public.business_storefronts WHERE id = p_storefront;
  IF store.id IS NULL OR NOT public.business_is_owner(store.organisation_id) THEN
    RAISE EXCEPTION 'That storefront was not found.' USING ERRCODE = '42501';
  END IF;
  SELECT count(*)::integer INTO v_products
    FROM public.listings l
   WHERE coalesce(l.user_id, l.seller_id) = store.owner_id AND l.deleted_at IS NULL;
  SELECT count(*)::integer INTO v_views
    FROM public.storefront_events e
   WHERE e.storefront_id = p_storefront AND e.event_type = 'view' AND e.created_at > now() - interval '30 days';
  SELECT count(*)::integer INTO v_clicks
    FROM public.storefront_events e
   WHERE e.storefront_id = p_storefront AND e.event_type = 'product_click' AND e.created_at > now() - interval '30 days';
  SELECT count(*)::integer INTO v_contacts
    FROM public.storefront_events e
   WHERE e.storefront_id = p_storefront AND e.event_type = 'contact' AND e.created_at > now() - interval '30 days';
  RETURN jsonb_build_object(
    'products', v_products,
    'views_30d', v_views,
    'product_clicks_30d', v_clicks,
    'contacts_30d', v_contacts
  );
END;
$$;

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
  IF coalesce(public.account_suspended(caller), false) OR coalesce(public.account_restricted(caller), false) THEN
    RAISE EXCEPTION 'Your account cannot start a new conversation right now.' USING ERRCODE = '42501';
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

CREATE FUNCTION public.start_storefront_conversation(p_slug text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  store record;
  result uuid;
BEGIN
  IF caller IS NULL THEN
    RAISE EXCEPTION 'Sign in to contact the business.' USING ERRCODE = '28000';
  END IF;
  IF coalesce(public.account_suspended(caller), false) OR coalesce(public.account_restricted(caller), false) THEN
    RAISE EXCEPTION 'Your account cannot start a new conversation right now.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO store FROM public.public_storefronts WHERE slug = lower(btrim(coalesce(p_slug, '')));
  IF store.id IS NULL THEN
    RAISE EXCEPTION 'This storefront is not available.' USING ERRCODE = '42501';
  END IF;
  IF store.owner_id = caller THEN
    RAISE EXCEPTION 'This is your own storefront.' USING ERRCODE = '22023';
  END IF;
  INSERT INTO public.conversations (listing_id, listing_title, buyer_id, seller_id)
  VALUES ('store:' || store.slug, store.business_name, caller, store.owner_id)
  ON CONFLICT (listing_id, buyer_id) DO UPDATE
    SET listing_title = excluded.listing_title
  RETURNING id INTO result;
  RETURN result;
END;
$$;

-- ---------------------------------------------------------------------------
-- 6. Public views: only published, verified, unsuspended content
-- ---------------------------------------------------------------------------
-- Anon may not execute the account-state helpers directly. This small,
-- purpose-built predicate lets the public views hide suspended or restricted
-- owners without widening access to the helpers themselves.
CREATE FUNCTION public.accommodation_owner_visible(p_user uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT NOT coalesce(public.account_suspended(p_user), false)
     AND NOT coalesce(public.account_restricted(p_user), false)
$$;

CREATE VIEW public.public_accommodation_listings AS
SELECT
  l.id,
  l.owner_id,
  l.organisation_id,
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
  o.name AS organisation_name,
  o.logo_path AS organisation_logo_path,
  EXISTS (
    SELECT 1 FROM public.accommodation_units u
     WHERE u.listing_id = l.id AND u.status = 'active'
  ) AS has_units
FROM public.accommodation_listings l
LEFT JOIN public.marketplace_profiles p ON p.id = l.owner_id
LEFT JOIN public.business_organisations o ON o.id = l.organisation_id
WHERE l.status = 'published'
  AND public.accommodation_owner_visible(l.owner_id)
  AND (
    l.organisation_id IS NULL
    OR EXISTS (
      SELECT 1 FROM public.business_organisations b
       WHERE b.id = l.organisation_id
         AND b.status = 'published'
         AND b.verification_state = 'verified'
         AND public.accommodation_owner_visible(b.owner_id)
    )
  );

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

CREATE VIEW public.public_storefronts AS
SELECT
  s.id,
  s.organisation_id,
  s.owner_id,
  s.slug,
  s.template,
  s.theme,
  s.tagline,
  s.about,
  s.logo_url,
  s.cover_url,
  s.sections,
  s.featured_listing_ids,
  s.published_at,
  s.updated_at,
  o.name AS business_name,
  o.kind AS business_kind,
  o.description AS business_description,
  o.location AS business_location,
  o.logo_path AS business_logo_path,
  CASE WHEN o.show_phone THEN o.phone ELSE NULL END AS business_phone,
  CASE WHEN o.show_whatsapp THEN o.whatsapp ELSE NULL END AS business_whatsapp,
  CASE WHEN o.show_public_email THEN o.public_email ELSE NULL END AS business_email
FROM public.business_storefronts s
JOIN public.business_organisations o ON o.id = s.organisation_id
WHERE s.status = 'published'
  AND o.status = 'published'
  AND o.verification_state = 'verified'
  AND public.business_publication_enabled()
  AND public.accommodation_owner_visible(o.owner_id);

CREATE VIEW public.public_storefront_collections AS
SELECT
  c.id,
  c.storefront_id,
  c.title,
  c.slug,
  c.description,
  c.listing_ids,
  c.sort_order
FROM public.storefront_collections c
JOIN public.public_storefronts s ON s.id = c.storefront_id;

-- ---------------------------------------------------------------------------
-- 7. Row-level security and grants
-- ---------------------------------------------------------------------------
ALTER TABLE public.accommodation_listings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.accommodation_units ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.accommodation_bookings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.accommodation_tasks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.accommodation_staff ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.business_storefronts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.storefront_collections ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.storefront_events ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.accommodation_listings, public.accommodation_units,
  public.accommodation_bookings, public.accommodation_tasks,
  public.accommodation_staff, public.business_storefronts,
  public.storefront_collections, public.storefront_events
FROM public, anon, authenticated;

GRANT SELECT ON public.accommodation_listings, public.accommodation_units,
  public.accommodation_bookings, public.accommodation_tasks,
  public.accommodation_staff, public.business_storefronts,
  public.storefront_collections, public.storefront_events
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

CREATE POLICY storefront_owner_read ON public.business_storefronts
  FOR SELECT TO authenticated
  USING (
    owner_id = (SELECT auth.uid())
    AND public.business_is_owner(organisation_id)
  );

CREATE POLICY storefront_collection_owner_read ON public.storefront_collections
  FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.business_storefronts s
     WHERE s.id = storefront_id
       AND s.owner_id = (SELECT auth.uid())
       AND public.business_is_owner(s.organisation_id)
  ));

CREATE POLICY storefront_event_owner_read ON public.storefront_events
  FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.business_storefronts s
     WHERE s.id = storefront_id
       AND s.owner_id = (SELECT auth.uid())
       AND public.business_is_owner(s.organisation_id)
  ));

GRANT SELECT ON public.public_accommodation_listings, public.public_accommodation_units,
  public.public_storefronts, public.public_storefront_collections
TO anon, authenticated;

REVOKE ALL ON FUNCTION public.accommodation_owner_visible(uuid) FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.accommodation_owner_visible(uuid) TO anon, authenticated;

-- Write functions are the only write path. Anonymous visitors can only record
-- a storefront event for a storefront that is already public.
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
REVOKE ALL ON FUNCTION public.save_business_storefront(jsonb) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.set_storefront_status(uuid, boolean) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.save_storefront_collection(jsonb) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.delete_storefront_collection(uuid) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.record_storefront_event(text, text, text) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.storefront_analytics(uuid) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.start_stay_conversation(uuid) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.start_storefront_conversation(text) FROM public, anon, authenticated;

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
GRANT EXECUTE ON FUNCTION public.save_business_storefront(jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_storefront_status(uuid, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_storefront_collection(jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.delete_storefront_collection(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.storefront_analytics(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.start_stay_conversation(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.start_storefront_conversation(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.record_storefront_event(text, text, text) TO anon, authenticated;

-- ---------------------------------------------------------------------------
-- 8. Capability probe used by the app (keep version 2 for compatibility)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.stage3_capabilities()
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT jsonb_build_object(
    'version', 2,
    'private_media', true,
    'modules', true,
    'storefronts', true,
    'accommodation', true,
    'storefront_designer', true,
    'public_storefronts', true
  )
$$;
REVOKE ALL ON FUNCTION public.stage3_capabilities() FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.stage3_capabilities() TO anon, authenticated;

-- ---------------------------------------------------------------------------
-- 9. Hard guarantees
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_def text;
BEGIN
  IF (SELECT count(*) FROM pg_class
       WHERE relnamespace = 'public'::regnamespace
         AND relname IN (
           'accommodation_listings', 'accommodation_units', 'accommodation_bookings',
           'accommodation_tasks', 'accommodation_staff', 'business_storefronts',
           'storefront_collections', 'storefront_events'
         )
         AND relrowsecurity) <> 8 THEN
    RAISE EXCEPTION 'All accommodation and storefront tables must exist with row-level security enabled.';
  END IF;

  IF (SELECT count(*) FROM information_schema.views
       WHERE table_schema = 'public'
         AND table_name IN (
           'public_accommodation_listings', 'public_accommodation_units',
           'public_storefronts', 'public_storefront_collections'
         )) <> 4 THEN
    RAISE EXCEPTION 'The public accommodation and storefront views are incomplete.';
  END IF;

  IF has_table_privilege('anon', 'public.accommodation_listings', 'SELECT')
     OR has_table_privilege('anon', 'public.business_storefronts', 'SELECT')
     OR has_table_privilege('anon', 'public.storefront_collections', 'SELECT') THEN
    RAISE EXCEPTION 'Anonymous users must not read draft accommodation or storefront records.';
  END IF;

  IF NOT has_table_privilege('anon', 'public.public_accommodation_listings', 'SELECT')
     OR NOT has_table_privilege('anon', 'public.public_storefronts', 'SELECT') THEN
    RAISE EXCEPTION 'Anonymous visitors must be able to read public accommodation and storefronts.';
  END IF;

  IF has_function_privilege('anon', 'public.save_accommodation_listing(jsonb)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.save_business_storefront(jsonb)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Anonymous users must not write accommodation or storefronts.';
  END IF;

  IF to_regprocedure('public.save_accommodation_listing(jsonb)') IS NULL
     OR to_regprocedure('public.save_business_storefront(jsonb)') IS NULL
     OR to_regprocedure('public.start_stay_conversation(uuid)') IS NULL THEN
    RAISE EXCEPTION 'The accommodation or storefront write functions are missing.';
  END IF;

  v_def := public.stage3_capabilities()::text;
  IF position('"accommodation": true' IN v_def) = 0
     OR position('"storefront_designer": true' IN v_def) = 0 THEN
    RAISE EXCEPTION 'The capability probe does not advertise accommodation and storefronts.';
  END IF;

  RAISE NOTICE 'OK: accommodation and storefront guarantees hold';
END;
$$;

COMMIT;

-- ============================================================================
-- Rollback (staging only; destroys accommodation and storefront data):
--   begin;
--   drop view if exists public.public_storefront_collections;
--   drop view if exists public.public_storefronts;
--   drop view if exists public.public_accommodation_units;
--   drop view if exists public.public_accommodation_listings;
--   drop function if exists public.accommodation_owner_visible(uuid);
--   drop function if exists public.start_storefront_conversation(text);
--   drop function if exists public.start_stay_conversation(uuid);
--   drop function if exists public.storefront_analytics(uuid);
--   drop function if exists public.record_storefront_event(text,text,text);
--   drop function if exists public.delete_storefront_collection(uuid);
--   drop function if exists public.save_storefront_collection(jsonb);
--   drop function if exists public.set_storefront_status(uuid,boolean);
--   drop function if exists public.save_business_storefront(jsonb);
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
--   drop table if exists public.storefront_events;
--   drop table if exists public.storefront_collections;
--   drop table if exists public.business_storefronts;
--   drop table if exists public.accommodation_staff;
--   drop table if exists public.accommodation_tasks;
--   drop table if exists public.accommodation_bookings;
--   drop table if exists public.accommodation_units;
--   drop table if exists public.accommodation_listings;
--   drop function if exists public.unique_collection_slug(uuid,text,uuid);
--   drop function if exists public.unique_storefront_slug(text,uuid);
--   drop function if exists public.unique_accommodation_slug(text,uuid);
--   drop function if exists public.storefront_sections_clean(jsonb);
--   drop function if exists public.clean_id_array(jsonb,integer);
--   drop function if exists public.clean_url_array(jsonb,integer);
--   drop function if exists public.clean_text_array(jsonb,integer,integer);
--   drop function if exists public.safe_https_url(text);
--   drop function if exists public.slugify_text(text);
--   commit;
-- ============================================================================



-- ----------------------------------------------------------------------------
-- PART 3 - VERIFY 057 (READ ONLY)
-- ----------------------------------------------------------------------------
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

