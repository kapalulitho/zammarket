-- ============================================================================
-- ZamNexus 059 - Business identity for listings and conversations
-- STAGING ONLY. DO NOT RUN AGAINST PRODUCTION.
-- ============================================================================
-- Why this exists
--   054 introduced business organisations, but a product listing and its
--   conversation were only linked to the login that owned them. One login can
--   own several businesses, so the app could not tell which business a product
--   or enquiry belonged to.
--
-- This migration adds one nullable link in each place:
--   - public.listings.organisation_id
--   - public.conversations.organisation_id
--
-- Nothing is deleted or recreated. Personal sellers keep NULL and continue to
-- use their personal profile exactly as before.
--
-- Run order:
--   1. 054 applied and verified.
--   2. In the staging SQL Editor:
--        set zammarket.business_identity_059_approved = 'yes';
--   3. Run this file as ONE transaction.
--   4. Run 059_business_identity_VERIFY_READ_ONLY.sql.
--
-- Rollback (staging only):
--   drop the two columns and re-create the marketplace_listings view without
--   organisation_id. No row is deleted by the rollback.
-- ============================================================================

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

DO $$
BEGIN
  IF to_regclass('public.business_organisations') IS NULL THEN
    RAISE EXCEPTION 'Run 054 first: business_organisations is missing.';
  END IF;
  IF to_regclass('public.listings') IS NULL
     OR to_regclass('public.conversations') IS NULL THEN
    RAISE EXCEPTION 'Marketplace listing or conversation table is missing.';
  END IF;
  IF coalesce(current_setting('zammarket.business_identity_059_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION 'Explicit approval missing. Run: set zammarket.business_identity_059_approved = ''yes'';';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 1. Product listings belong to a business profile when posted there.
-- ---------------------------------------------------------------------------
ALTER TABLE public.listings
  ADD COLUMN IF NOT EXISTS organisation_id uuid
  REFERENCES public.business_organisations(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS listings_organisation_id_idx
  ON public.listings (organisation_id);

-- The public marketplace is a view, so expose the new column explicitly.
-- organisation_id is appended last because CREATE OR REPLACE VIEW can only add
-- columns at the end.
CREATE OR REPLACE VIEW public.marketplace_listings AS
 SELECT id,
    seller_id,
    title,
    description,
    price,
    category,
    location,
    image_url,
    status,
    created_at,
    seller_name,
    seller_rating,
    seller_review_count,
    condition,
    joined_at,
    image_urls,
    user_id,
    available_from,
    sold_at,
    deleted_at,
    image_paths,
    photos_deleted_at,
    cleanup_token,
    cleanup_started_at,
    revision,
    CASE
      WHEN status = 'sold' THEN 'Sold'
      WHEN status = 'temporarily_unavailable' THEN 'Temporarily Unavailable'
      WHEN available_from > (now() AT TIME ZONE 'Africa/Lusaka')::date THEN 'Coming Soon'
      ELSE 'Available'
    END AS effective_status,
    organisation_id
   FROM public.listings l;

GRANT SELECT ON public.marketplace_listings TO anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. Conversations keep the business identity chosen by the listing.
-- ---------------------------------------------------------------------------
ALTER TABLE public.conversations
  ADD COLUMN IF NOT EXISTS organisation_id uuid
  REFERENCES public.business_organisations(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS conversations_organisation_id_idx
  ON public.conversations (organisation_id);

-- ---------------------------------------------------------------------------
-- 3. Safe backfill for staging data.
--    Only owners with exactly one business profile are linked automatically.
--    Owners with several businesses are left NULL so no listing is guessed
--    into the wrong business. They can be assigned from the workspace later.
-- ---------------------------------------------------------------------------
UPDATE public.listings l
SET organisation_id = o.id
FROM public.business_organisations o
WHERE l.organisation_id IS NULL
  AND l.user_id IS NOT NULL
  AND o.owner_id = l.user_id
  AND (SELECT count(*) FROM public.business_organisations other
       WHERE other.owner_id = l.user_id) = 1;

UPDATE public.conversations c
SET organisation_id = l.organisation_id
FROM public.listings l
WHERE c.organisation_id IS NULL
  AND c.listing_id = l.id::text
  AND l.organisation_id IS NOT NULL;

-- ---------------------------------------------------------------------------
-- 4. New conversations inherit the listing's business profile.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.start_conversation(p_listing_id text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare item public.listings; result uuid;
begin
  if auth.uid() is null then raise exception 'Sign in to message sellers'; end if;
  select * into item from public.listings
    where id::text = p_listing_id and deleted_at is null;
  if item.id is null or item.user_id is null then
    raise exception 'Seller unavailable';
  end if;
  if item.user_id = auth.uid() then
    raise exception 'This is your own listing';
  end if;
  insert into public.conversations(listing_id, listing_title, buyer_id, seller_id, organisation_id)
    values(p_listing_id, item.title, auth.uid(), item.user_id, item.organisation_id)
    on conflict(listing_id, buyer_id) do update
      set listing_id = excluded.listing_id,
          organisation_id = coalesce(public.conversations.organisation_id, excluded.organisation_id)
    returning id into result;
  return result;
end $function$;

-- ---------------------------------------------------------------------------
-- 5. A listing may only be linked to a business owned by its seller.
--    This runs for direct client writes too, so a forged organisation_id is
--    rejected instead of attributing a product to someone else's business.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.listings_organisation_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare business_owner uuid;
begin
  if new.organisation_id is null then
    return new;
  end if;
  select owner_id into business_owner
  from public.business_organisations
  where id = new.organisation_id;
  if business_owner is null then
    raise exception 'Business profile not found';
  end if;
  if business_owner <> new.user_id and business_owner <> new.seller_id then
    raise exception 'This business does not belong to the seller';
  end if;
  return new;
end $function$;

REVOKE ALL ON FUNCTION public.listings_organisation_guard() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.listings_organisation_guard() FROM anon, authenticated;

DROP TRIGGER IF EXISTS listings_organisation_guard ON public.listings;
CREATE TRIGGER listings_organisation_guard
  BEFORE INSERT OR UPDATE OF organisation_id, user_id, seller_id
  ON public.listings
  FOR EACH ROW EXECUTE FUNCTION public.listings_organisation_guard();

-- A conversation may only carry the business of its own listing.
CREATE OR REPLACE FUNCTION public.conversations_organisation_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if new.organisation_id is null then
    return new;
  end if;
  if not exists (
    select 1 from public.listings l
    where l.id::text = new.listing_id
      and l.organisation_id = new.organisation_id
  ) then
    raise exception 'Conversation business does not match the listing';
  end if;
  return new;
end $function$;

REVOKE ALL ON FUNCTION public.conversations_organisation_guard() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.conversations_organisation_guard() FROM anon, authenticated;

DROP TRIGGER IF EXISTS conversations_organisation_guard ON public.conversations;
CREATE TRIGGER conversations_organisation_guard
  BEFORE INSERT OR UPDATE OF organisation_id, listing_id
  ON public.conversations
  FOR EACH ROW EXECUTE FUNCTION public.conversations_organisation_guard();

-- ---------------------------------------------------------------------------
-- 6. A participant can read the business identity of their own conversations.
--    This is a narrow SECURITY DEFINER read: it returns only the name and logo
--    of a business linked to a conversation the caller is already part of.
--    Draft businesses stay private to everyone else.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.my_conversation_businesses()
 RETURNS TABLE(conversation_id uuid, organisation_id uuid, name text, logo_path text)
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select c.id, o.id, o.name, o.logo_path
  from public.conversations c
  join public.business_organisations o on o.id = c.organisation_id
  where auth.uid() is not null
    and (c.buyer_id = auth.uid() or c.seller_id = auth.uid())
    and not coalesce(public.account_suspended(o.owner_id), false);
$function$;

REVOKE ALL ON FUNCTION public.my_conversation_businesses() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.my_conversation_businesses() TO authenticated;

COMMIT;
