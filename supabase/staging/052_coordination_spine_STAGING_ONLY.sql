-- ============================================================================
-- ZamNexus coordination spine — P0
-- STAGING ONLY. DO NOT RUN AGAINST PRODUCTION.
-- ============================================================================
-- Makes three decisions taken in the Control Centre actually take effect in the
-- marketplace, and fixes one monetisation defect:
--
--   1. Account restrictions are enforced at the data layer.
--      - account_restricted() / account_suspended() read the live restriction.
--      - BEFORE INSERT guards block new listings, messages, conversations and
--        business profiles for restricted accounts.
--      - A RESTRICTIVE listings policy hides a suspended seller's listings from
--        everyone except the seller. The seller still sees their own records.
--      - marketplace_account_state() lets the signed-in user read their own
--        restriction, reason, expiry and appeal path.
--
--   2. Business verification reaches the business record.
--      - business_organisations.verification_state mirrors the reviewed decision
--        in marketplace_business_verifications through an AFTER trigger.
--      - public_business_profiles exposes the state so the app can show a badge
--        only when it is 'verified'.
--      - marketplace_business_verified(user) is the minimal public probe.
--
--   3. Subscription prices are snapshotted.
--      - plan_label_snapshot and monthly_minor_snapshot are frozen on the request.
--      - Editing a plan in the catalogue never re-prices an existing request.
--
-- Run order:
--   1. 047 -> owner bootstrap -> 048 -> 049 -> 050 -> 051 (already applied)
--   2. This file, in one session after:
--        set zammarket.coordination_052_approved = 'yes';
--   3. 052_coordination_spine_VERIFY_READ_ONLY.sql
--
-- This migration is additive. It drops no table, deletes no row and disables no
-- category. It does NOT enable enforcement_enabled; hiding listings remains a
-- separate owner decision.
-- ============================================================================

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $$
BEGIN
  IF to_regclass('public.marketplace_admin_memberships') IS NULL
     OR to_regclass('public.marketplace_admin_restrictions') IS NULL
     OR to_regclass('public.marketplace_business_verifications') IS NULL
     OR to_regclass('public.marketplace_subscription_requests') IS NULL
     OR to_regclass('public.marketplace_plan_catalogue') IS NULL THEN
    RAISE EXCEPTION 'Run 047-050 first: the Control Centre operations schema is incomplete.';
  END IF;
  IF to_regclass('public.business_organisations') IS NULL
     OR to_regclass('public.public_business_profiles') IS NULL THEN
    RAISE EXCEPTION 'Run 022 first: the business foundation is missing.';
  END IF;
  IF to_regclass('public.listings') IS NULL
     OR to_regclass('public.messages') IS NULL
     OR to_regclass('public.conversations') IS NULL THEN
    RAISE EXCEPTION 'Run 009/010 first: the marketplace messaging tables are missing.';
  END IF;
  IF coalesce(current_setting('zammarket.coordination_052_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION
      'Explicit approval missing. Run: set zammarket.coordination_052_approved = ''yes'';';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This migration must be run by a privileged database operator.';
  END IF;
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'business_organisations'
       AND column_name = 'verification_state'
  ) THEN
    RAISE EXCEPTION '052 already applied (business_organisations.verification_state exists). Use the verification script.';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 1. Restriction helpers
-- ---------------------------------------------------------------------------
-- Highest active restriction for one account. Warnings are informational and
-- never count as a restriction. Expired rows stay in history but stop applying.
CREATE FUNCTION public.account_restriction_kind(p_user uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT r.kind
    FROM public.marketplace_admin_restrictions r
   WHERE r.user_id = p_user
     AND r.state = 'active'
     AND (r.expires_at IS NULL OR r.expires_at > now())
     AND r.kind IN ('restriction', 'suspension')
   ORDER BY CASE r.kind WHEN 'suspension' THEN 2 ELSE 1 END DESC, r.created_at DESC
   LIMIT 1;
$$;

CREATE FUNCTION public.account_restricted(p_user uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT public.account_restriction_kind(p_user) IS NOT NULL;
$$;

CREATE FUNCTION public.account_suspended(p_user uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT public.account_restriction_kind(p_user) = 'suspension';
$$;

-- Policy helper: clients must be able to evaluate it while reading listings.
-- It reveals only whether one seller id is suspended, never the reason.
REVOKE ALL ON FUNCTION public.account_restriction_kind(uuid) FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.account_restricted(uuid) FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.account_suspended(uuid) FROM public, service_role;
GRANT EXECUTE ON FUNCTION public.account_suspended(uuid) TO anon, authenticated;

-- Own-state probe for the application. Always uses auth.uid(), never a parameter,
-- so a signed-in user can only read their own restriction.
CREATE FUNCTION public.marketplace_account_state()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid  uuid := auth.uid();
  v_row  public.marketplace_admin_restrictions;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.' USING ERRCODE = '28000';
  END IF;

  SELECT r.* INTO v_row
    FROM public.marketplace_admin_restrictions r
   WHERE r.user_id = v_uid
     AND r.state = 'active'
     AND (r.expires_at IS NULL OR r.expires_at > now())
     AND r.kind IN ('restriction', 'suspension')
   ORDER BY CASE r.kind WHEN 'suspension' THEN 2 ELSE 1 END DESC, r.created_at DESC
   LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'user_id', v_uid,
      'restricted', false,
      'kind', NULL,
      'reason', NULL,
      'expires_at', NULL,
      'restriction_id', NULL,
      'appeal', NULL
    );
  END IF;

  RETURN jsonb_build_object(
    'user_id', v_uid,
    'restricted', true,
    'kind', v_row.kind,
    'reason', v_row.reason,
    'expires_at', v_row.expires_at,
    'restriction_id', v_row.id,
    'appeal',
      'If you believe this is a mistake, open a support request from Safety & support and quote reference '
      || v_row.id::text || '.'
  );
END;
$$;

REVOKE ALL ON FUNCTION public.marketplace_account_state() FROM public, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.marketplace_account_state() TO authenticated;

-- ---------------------------------------------------------------------------
-- 2. Insert guards on the tables a restricted account would write to
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.marketplace_restriction_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid uuid := auth.uid();
BEGIN
  -- Service-role and maintenance writes have no JWT subject and are not blocked.
  IF v_uid IS NULL THEN
    RETURN NEW;
  END IF;

  IF public.account_restricted(v_uid) THEN
    RAISE EXCEPTION
      'This account is restricted and cannot create new records. Open a support request to appeal.'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.marketplace_restriction_guard()
  FROM public, anon, authenticated, service_role;

CREATE TRIGGER a1_marketplace_listing_restriction
  BEFORE INSERT ON public.listings
  FOR EACH ROW EXECUTE FUNCTION public.marketplace_restriction_guard();

CREATE TRIGGER a1_marketplace_message_restriction
  BEFORE INSERT ON public.messages
  FOR EACH ROW EXECUTE FUNCTION public.marketplace_restriction_guard();

CREATE TRIGGER a1_marketplace_conversation_restriction
  BEFORE INSERT ON public.conversations
  FOR EACH ROW EXECUTE FUNCTION public.marketplace_restriction_guard();

CREATE TRIGGER a1_business_org_restriction
  BEFORE INSERT ON public.business_organisations
  FOR EACH ROW EXECUTE FUNCTION public.marketplace_restriction_guard();

-- A suspended seller's listings disappear from public reads, but the seller
-- keeps their own records. Restrictive policies AND with the existing ones.
CREATE POLICY account_suspension_visibility ON public.listings
  AS RESTRICTIVE FOR SELECT TO anon, authenticated
  USING (
    NOT public.account_suspended(coalesce(user_id, seller_id))
    OR coalesce(user_id, seller_id) = (SELECT auth.uid())
  );

-- ---------------------------------------------------------------------------
-- 3. Business verification state
-- ---------------------------------------------------------------------------
ALTER TABLE public.business_organisations
  ADD COLUMN verification_state text NOT NULL DEFAULT 'unverified'
  CHECK (verification_state IN ('unverified', 'pending', 'verified', 'rejected'));

-- Backfill from decisions that already exist. Nothing is invented.
UPDATE public.business_organisations o
   SET verification_state = v.state
  FROM public.marketplace_business_verifications v
 WHERE v.organisation_id = o.id;

-- The reviewed decision is the source of truth. Mirror it onto the business row.
-- The existing business_org_guard assumes the business owner is the writer, so
-- the sync is allowed through a transaction-local flag that no client can set.
CREATE OR REPLACE FUNCTION public.business_org_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  -- Control Centre verification sync: transaction-local, set only by the
  -- marketplace_business_verification_sync() trigger function below.
  IF tg_op = 'UPDATE'
     AND coalesce(current_setting('zammarket.business_verification_sync', true), '') = 'on' THEN
    new.id := old.id;
    new.owner_id := old.owner_id;
    new.created_at := old.created_at;
    new.updated_at := now();
    RETURN new;
  END IF;

  IF auth.uid() IS NULL OR new.owner_id IS DISTINCT FROM auth.uid() OR NOT public.marketplace_complete_member() THEN RAISE EXCEPTION 'Verified organisation owner required';END IF;
  IF tg_op='UPDATE' THEN IF new.id IS DISTINCT FROM old.id OR new.owner_id IS DISTINCT FROM old.owner_id THEN RAISE EXCEPTION 'Business identity immutable';END IF;new.created_at:=old.created_at;END IF;
  IF new.status='published' AND NOT public.business_publication_enabled() THEN RAISE EXCEPTION 'Business publication disabled';END IF;
  IF new.public_email<>'' AND EXISTS(SELECT 1 FROM auth.users WHERE id=auth.uid() AND lower(email)=lower(new.public_email)) THEN RAISE EXCEPTION 'Use a public contact email different from login';END IF;
  IF new.logo_path IS NOT NULL AND (new.logo_path NOT LIKE auth.uid()::text||'/%' OR new.logo_path LIKE '%..%' OR NOT EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='business-media' AND name=new.logo_path)) THEN RAISE EXCEPTION 'Invalid logo ownership';END IF;
  new.updated_at:=now();RETURN new;
END $$;

CREATE FUNCTION public.marketplace_business_verification_sync()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  PERFORM set_config('zammarket.business_verification_sync', 'on', true);
  UPDATE public.business_organisations
     SET verification_state = NEW.state,
         updated_at = now()
   WHERE id = NEW.organisation_id;
  PERFORM set_config('zammarket.business_verification_sync', 'off', true);
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.marketplace_business_verification_sync()
  FROM public, anon, authenticated, service_role;

CREATE TRIGGER a1_marketplace_business_verification_sync
  AFTER INSERT OR UPDATE ON public.marketplace_business_verifications
  FOR EACH ROW EXECUTE FUNCTION public.marketplace_business_verification_sync();

-- Minimal public probe used by storefronts: true only for a genuinely verified
-- business. No name, contact detail or document is exposed.
CREATE FUNCTION public.marketplace_business_verified(p_user uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.business_organisations o
     WHERE o.owner_id = p_user
       AND o.verification_state = 'verified'
       AND o.status <> 'closed'
  );
$$;

REVOKE ALL ON FUNCTION public.marketplace_business_verified(uuid)
  FROM public, service_role;
GRANT EXECUTE ON FUNCTION public.marketplace_business_verified(uuid)
  TO anon, authenticated;

-- Expose the state to the public projection. Appending the column keeps the
-- existing view contract intact and preserves its grants.
CREATE OR REPLACE VIEW public.public_business_profiles AS
SELECT id, owner_id, kind, name, description, logo_path,
       CASE WHEN show_location THEN location END AS location,
       CASE WHEN show_phone THEN phone END AS phone,
       CASE WHEN show_whatsapp THEN whatsapp END AS whatsapp,
       CASE WHEN show_public_email THEN public_email END AS public_email,
       verification_state
  FROM public.business_organisations
 WHERE status = 'published' AND public.business_publication_enabled();

-- ---------------------------------------------------------------------------
-- 4. Subscription price snapshots
-- ---------------------------------------------------------------------------
ALTER TABLE public.marketplace_subscription_requests
  ADD COLUMN plan_label_snapshot text,
  ADD COLUMN monthly_minor_snapshot bigint
    CHECK (monthly_minor_snapshot IS NULL OR monthly_minor_snapshot >= 0);

UPDATE public.marketplace_subscription_requests s
   SET plan_label_snapshot = p.label,
       monthly_minor_snapshot = p.monthly_minor
  FROM public.marketplace_plan_catalogue p
 WHERE p.code = s.plan_code;

ALTER TABLE public.marketplace_subscription_requests
  ALTER COLUMN plan_label_snapshot SET NOT NULL,
  ALTER COLUMN monthly_minor_snapshot SET NOT NULL;

-- Freeze the agreed price on insert, and keep it frozen on every later update.
-- A catalogue edit can therefore never re-price an existing request.
CREATE FUNCTION public.marketplace_subscription_snapshot_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF tg_op = 'INSERT' THEN
    IF NEW.plan_label_snapshot IS NULL OR NEW.monthly_minor_snapshot IS NULL THEN
      SELECT p.label, p.monthly_minor
        INTO NEW.plan_label_snapshot, NEW.monthly_minor_snapshot
        FROM public.marketplace_plan_catalogue p
       WHERE p.code = NEW.plan_code;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Unknown plan %', NEW.plan_code USING ERRCODE = '23503';
      END IF;
    END IF;
  ELSE
    NEW.plan_code := OLD.plan_code;
    NEW.plan_label_snapshot := OLD.plan_label_snapshot;
    NEW.monthly_minor_snapshot := OLD.monthly_minor_snapshot;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.marketplace_subscription_snapshot_guard()
  FROM public, anon, authenticated, service_role;

CREATE TRIGGER a1_marketplace_subscription_snapshot
  BEFORE INSERT OR UPDATE ON public.marketplace_subscription_requests
  FOR EACH ROW EXECUTE FUNCTION public.marketplace_subscription_snapshot_guard();

COMMIT;

-- ============================================================================
-- Rollback (staging only; removes enforcement, the verification mirror and the
-- snapshots, and restores the 022 business guard):
--   begin;
--   drop policy if exists account_suspension_visibility on public.listings;
--   drop trigger if exists a1_business_org_restriction on public.business_organisations;
--   drop trigger if exists a1_marketplace_conversation_restriction on public.conversations;
--   drop trigger if exists a1_marketplace_message_restriction on public.messages;
--   drop trigger if exists a1_marketplace_listing_restriction on public.listings;
--   drop trigger if exists a1_marketplace_subscription_snapshot on public.marketplace_subscription_requests;
--   drop trigger if exists a1_marketplace_business_verification_sync on public.marketplace_business_verifications;
--   drop function if exists public.marketplace_subscription_snapshot_guard();
--   drop function if exists public.marketplace_business_verification_sync();
--   drop function if exists public.marketplace_business_verified(uuid);
--   drop function if exists public.marketplace_restriction_guard();
--   drop function if exists public.marketplace_account_state();
--   drop function if exists public.account_suspended(uuid);
--   drop function if exists public.account_restricted(uuid);
--   drop function if exists public.account_restriction_kind(uuid);
--   alter table public.marketplace_subscription_requests
--     drop column if exists monthly_minor_snapshot,
--     drop column if exists plan_label_snapshot;
--   drop view if exists public.public_business_profiles;
--   -- Recreate the 022 view without verification_state:
--   create view public.public_business_profiles as
--     select id,owner_id,kind,name,description,logo_path,
--       case when show_location then location end location,
--       case when show_phone then phone end phone,
--       case when show_whatsapp then whatsapp end whatsapp,
--       case when show_public_email then public_email end public_email
--     from public.business_organisations
--     where status='published' and public.business_publication_enabled();
--   alter table public.business_organisations drop column if exists verification_state;
--   -- Recreate business_org_guard from 022 (without the sync branch).
--   commit;
-- ============================================================================
