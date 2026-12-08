-- ============================================================================
-- ZamNexus 052 + 053 - ONE-PASTE STAGING BUNDLE
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- Never run this against production tznbkieczyxwpyhpxeui.
-- ============================================================================
-- Use this only when neither 052 nor 053 has been applied.
-- Contains, in order:
--   1. 052 read-only preflight
--   2. 052 migration with its approval flag
--   3. 052 read-only verification
--   4. 053 read-only preflight (also stops if 052 failed)
--   5. 053 migration with its approval flag
--   6. 053 read-only verification
-- 
-- Paste the whole file into the staging Supabase SQL Editor and run once.
-- Expected final notice: "OK: support intake and notification guarantees hold".
-- If 052 is already applied, use ALL_IN_ONE_053.sql instead.
-- ============================================================================


-- ----------------------------------------------------------------------------
-- PART 1 - PREFLIGHT 052 (READ ONLY)
-- ----------------------------------------------------------------------------
-- ============================================================================
-- 052 coordination spine — preflight (READ ONLY)
-- Run first in the staging Supabase SQL Editor. Changes nothing.
-- ============================================================================

-- 1. Environment marker: this must be the isolated staging project.
SELECT
  current_database() AS database_name,
  current_user AS database_user,
  current_setting('server_version') AS server_version,
  to_regclass('public.business_organisations') IS NOT NULL AS staging_marker_present,
  to_regclass('public.marketplace_admin_memberships') IS NOT NULL AS control_centre_present;

-- Stop if staging_marker_present or control_centre_present is false.

-- 2. Objects 052 depends on.
SELECT
  to_regclass('public.listings') IS NOT NULL AS listings_present,
  to_regclass('public.messages') IS NOT NULL AS messages_present,
  to_regclass('public.conversations') IS NOT NULL AS conversations_present,
  to_regclass('public.business_organisations') IS NOT NULL AS businesses_present,
  to_regclass('public.public_business_profiles') IS NOT NULL AS public_business_view_present,
  to_regclass('public.marketplace_admin_restrictions') IS NOT NULL AS restrictions_present,
  to_regclass('public.marketplace_business_verifications') IS NOT NULL AS verifications_present,
  to_regclass('public.marketplace_subscription_requests') IS NOT NULL AS subscription_requests_present,
  to_regclass('public.marketplace_plan_catalogue') IS NOT NULL AS plan_catalogue_present;

-- 3. 052 objects must NOT exist yet. If any is true, the migration was already
--    applied (or partially applied) and must not be run again.
SELECT
  EXISTS (SELECT 1 FROM information_schema.columns
           WHERE table_schema = 'public' AND table_name = 'business_organisations'
             AND column_name = 'verification_state') AS verification_state_exists,
  EXISTS (SELECT 1 FROM information_schema.columns
           WHERE table_schema = 'public' AND table_name = 'marketplace_subscription_requests'
             AND column_name = 'plan_label_snapshot') AS plan_snapshot_exists,
  to_regprocedure('public.marketplace_account_state()') IS NOT NULL AS account_state_rpc_exists,
  to_regprocedure('public.marketplace_business_verified(uuid)') IS NOT NULL AS business_verified_rpc_exists,
  EXISTS (SELECT 1 FROM pg_policies
           WHERE schemaname = 'public' AND tablename = 'listings'
             AND policyname = 'account_suspension_visibility') AS suspension_policy_exists;

-- Expect all false before the first run.

-- 4. Current decision volume that 052 will connect.
SELECT
  (SELECT count(*) FROM public.marketplace_admin_restrictions) AS restriction_rows,
  (SELECT count(*) FROM public.marketplace_admin_restrictions r
    WHERE r.state = 'active'
      AND (r.expires_at IS NULL OR r.expires_at > now())
      AND r.kind IN ('restriction', 'suspension')) AS active_restrictions,
  (SELECT count(*) FROM public.marketplace_business_verifications) AS verification_rows,
  (SELECT count(*) FROM public.marketplace_business_verifications WHERE state = 'verified') AS verified_decisions,
  (SELECT count(*) FROM public.business_organisations) AS business_rows,
  (SELECT count(*) FROM public.marketplace_subscription_requests) AS subscription_rows;

-- 5. Settings and publication gates (informational, not changed by 052).
--    Read the settings tables directly so this file also runs under a
--    read-only role that cannot execute business_publication_enabled().
SELECT
  s.enforcement_enabled,
  s.finance_enabled,
  s.support_enabled,
  s.promotions_enabled,
  coalesce((SELECT b.publish_profiles FROM public.business_foundation_settings b WHERE b.singleton), false)
    AS business_profiles_publishable
FROM public.marketplace_admin_settings s
WHERE s.singleton;

-- 6. The business guard 052 will replace must exist.
SELECT
  p.oid::regprocedure AS function_name,
  p.prosecdef AS security_definer,
  coalesce(array_to_string(p.proconfig, '; '), '<none>') AS function_settings,
  md5(pg_get_functiondef(p.oid)) AS definition_hash
FROM pg_proc p
WHERE p.oid = to_regprocedure('public.business_org_guard()');

-- 7. Required approval flag is unset.
SELECT
  coalesce(current_setting('zammarket.coordination_052_approved', true), '<unset>') AS coordination_052_flag;

-- 8. Existing triggers on the affected tables (name collisions would fail the run).
SELECT c.relname AS table_name, t.tgname AS trigger_name
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN ('listings', 'messages', 'conversations',
                    'business_organisations', 'marketplace_business_verifications',
                    'marketplace_subscription_requests')
  AND NOT t.tgisinternal
ORDER BY c.relname, t.tgname;

-- 9. Listing policy inventory. 052 adds one restrictive policy; it must not
--    remove the existing moderation or ownership policies.
SELECT polname, polpermissive, polcmd
FROM pg_policy pol
JOIN pg_class c ON c.oid = pol.polrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relname = 'listings'
ORDER BY polname;



-- ----------------------------------------------------------------------------
-- PART 2 - APPLY 052
-- ----------------------------------------------------------------------------
set zammarket.coordination_052_approved = 'yes';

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



-- ----------------------------------------------------------------------------
-- PART 3 - VERIFY 052 (READ ONLY)
-- ----------------------------------------------------------------------------
-- ============================================================================
-- 052 coordination spine — verification (READ ONLY)
-- Run in the staging SQL Editor after 052. Changes nothing.
-- ============================================================================

-- 1. New columns exist with the intended shape.
SELECT table_name, column_name, data_type, is_nullable, column_default
FROM information_schema.columns
WHERE table_schema = 'public'
  AND (
    (table_name = 'business_organisations' AND column_name = 'verification_state')
    OR (table_name = 'marketplace_subscription_requests'
        AND column_name IN ('plan_label_snapshot', 'monthly_minor_snapshot'))
  )
ORDER BY table_name, column_name;
-- Expect verification_state text not null default 'unverified';
-- plan_label_snapshot text not null; monthly_minor_snapshot bigint not null.

-- 2. Verification values are all in the allowed set.
SELECT verification_state, count(*) AS rows
FROM public.business_organisations
GROUP BY verification_state
ORDER BY verification_state;
-- Expect only unverified/pending/verified/rejected.

-- 3. No subscription request is missing its price snapshot, and every snapshot
--    is non-negative.
SELECT count(*) AS requests,
       count(*) FILTER (WHERE plan_label_snapshot IS NULL) AS missing_label,
       count(*) FILTER (WHERE monthly_minor_snapshot IS NULL) AS missing_amount,
       count(*) FILTER (WHERE monthly_minor_snapshot < 0) AS negative_amount
FROM public.marketplace_subscription_requests;
-- Expect missing_label = 0, missing_amount = 0, negative_amount = 0.

-- 4. Restriction and verification helpers exist, are definer, and pin an empty
--    search_path.
SELECT p.proname AS function_name,
       pg_get_function_identity_arguments(p.oid) AS arguments,
       p.prosecdef AS security_definer,
       coalesce(array_to_string(p.proconfig, '; '), '<none>') AS function_settings
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'account_restriction_kind', 'account_restricted', 'account_suspended',
    'marketplace_account_state', 'marketplace_restriction_guard',
    'marketplace_business_verification_sync', 'marketplace_business_verified',
    'marketplace_subscription_snapshot_guard'
  )
ORDER BY p.proname;
-- Expect security_definer = true and search_path="" for every row.

-- 5. Client execute grants are exactly the intended minimal set.
SELECT p.proname AS function_name,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'account_restriction_kind', 'account_restricted', 'account_suspended',
    'marketplace_account_state', 'marketplace_restriction_guard',
    'marketplace_business_verification_sync', 'marketplace_business_verified',
    'marketplace_subscription_snapshot_guard'
  )
ORDER BY p.proname;
-- Expect:
--   account_suspended:                  anon=true,  authenticated=true
--   marketplace_business_verified:      anon=true,  authenticated=true
--   marketplace_account_state:          anon=false, authenticated=true
--   every other function:               anon=false, authenticated=false

-- 6. Triggers are installed.
SELECT c.relname AS table_name, t.tgname AS trigger_name, t.tgenabled
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND t.tgname IN (
    'a1_marketplace_listing_restriction',
    'a1_marketplace_message_restriction',
    'a1_marketplace_conversation_restriction',
    'a1_business_org_restriction',
    'a1_marketplace_business_verification_sync',
    'a1_marketplace_subscription_snapshot'
  )
ORDER BY c.relname, t.tgname;
-- Expect 6 rows, every tgenabled = 'O'.

-- 7. The suspension visibility policy is restrictive.
SELECT polname, polpermissive, polcmd, pg_get_expr(polqual, polrelid) AS using_expression
FROM pg_policy pol
JOIN pg_class c ON c.oid = pol.polrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relname = 'listings'
  AND polname = 'account_suspension_visibility';
-- Expect one RESTRICTIVE policy referencing account_suspended.

-- 8. The public business view carries verification_state.
SELECT column_name, data_type
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'public_business_profiles'
ORDER BY ordinal_position;
-- Expect verification_state text as the final column.

-- 9. The replaced business guard keeps the 022 checks and adds the sync branch.
SELECT
  position('Verified organisation owner required' in pg_get_functiondef(p.oid)) > 0 AS owner_check_present,
  position('business_verification_sync' in pg_get_functiondef(p.oid)) > 0 AS sync_branch_present,
  p.prosecdef AS security_definer,
  coalesce(array_to_string(p.proconfig, '; '), '<none>') AS function_settings
FROM pg_proc p
WHERE p.oid = to_regprocedure('public.business_org_guard()');
-- Expect true, true, true, search_path="".

-- 10. Hard checks. These raise if a guarantee is broken.
DO $$
DECLARE
  bad integer;
BEGIN
  SELECT count(*) INTO bad
    FROM pg_proc p
   WHERE p.oid IN (
     to_regprocedure('public.account_restriction_kind(uuid)'),
     to_regprocedure('public.account_restricted(uuid)'),
     to_regprocedure('public.marketplace_restriction_guard()'),
     to_regprocedure('public.marketplace_business_verification_sync()'),
     to_regprocedure('public.marketplace_subscription_snapshot_guard()')
   )
     AND has_function_privilege('anon', p.oid, 'EXECUTE');
  IF bad > 0 THEN
    RAISE EXCEPTION 'FINDING: % internal coordination helper(s) are executable by anon', bad;
  END IF;

  SELECT count(*) INTO bad
    FROM public.marketplace_subscription_requests
   WHERE plan_label_snapshot IS NULL OR monthly_minor_snapshot IS NULL;
  IF bad > 0 THEN
    RAISE EXCEPTION 'FINDING: % subscription request(s) lack a price snapshot', bad;
  END IF;

  SELECT count(*) INTO bad
    FROM public.business_organisations
   WHERE verification_state NOT IN ('unverified', 'pending', 'verified', 'rejected');
  IF bad > 0 THEN
    RAISE EXCEPTION 'FINDING: % business row(s) carry an invalid verification state', bad;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public' AND tablename = 'listings'
       AND policyname = 'account_suspension_visibility' AND permissive = 'RESTRICTIVE'
  ) THEN
    RAISE EXCEPTION 'FINDING: the suspension visibility policy is missing or permissive';
  END IF;

  RAISE NOTICE 'OK: coordination spine guarantees hold';
END;
$$;



-- ----------------------------------------------------------------------------
-- PART 4 - PREFLIGHT 053 (READ ONLY)
-- ----------------------------------------------------------------------------
-- ============================================================================
-- 053 support + notifications — preflight (READ ONLY)
-- Run first in the staging Supabase SQL Editor. Changes nothing.
-- ============================================================================

-- 1. Environment marker: this must be the isolated staging project.
SELECT
  current_database() AS database_name,
  current_user AS database_user,
  current_setting('server_version') AS server_version,
  to_regclass('public.marketplace_admin_memberships') IS NOT NULL AS control_centre_present,
  EXISTS (SELECT 1 FROM information_schema.columns
           WHERE table_schema = 'public' AND table_name = 'business_organisations'
             AND column_name = 'verification_state') AS coordination_spine_present;

-- Stop if control_centre_present or coordination_spine_present is false.

-- 2. Objects 053 depends on.
SELECT
  to_regclass('public.listings') IS NOT NULL AS listings_present,
  to_regclass('public.business_organisations') IS NOT NULL AS businesses_present,
  to_regclass('public.marketplace_safety_requests') IS NOT NULL AS safety_requests_present,
  to_regclass('public.marketplace_review_events') IS NOT NULL AS review_events_present,
  to_regclass('public.marketplace_support_tickets') IS NOT NULL AS support_tickets_present,
  to_regclass('public.marketplace_support_events') IS NOT NULL AS support_events_present,
  to_regclass('public.marketplace_admin_restrictions') IS NOT NULL AS restrictions_present,
  to_regclass('public.marketplace_business_verifications') IS NOT NULL AS verifications_present,
  to_regclass('public.marketplace_subscription_requests') IS NOT NULL AS subscription_requests_present,
  to_regclass('public.marketplace_finance_ledger') IS NOT NULL AS finance_ledger_present,
  to_regclass('public.marketplace_listing_moderation') IS NOT NULL AS listing_moderation_present,
  to_regclass('public.marketplace_admin_capabilities') IS NOT NULL AS capabilities_present;

-- 3. 053 objects must NOT exist yet. If any is true, stop and use the
--    verification script instead of running the migration again.
SELECT
  to_regprocedure('public.prepare_safety_submission(text,text,text,text)') IS NOT NULL
    AS safety_intake_exists,
  to_regprocedure('public.support_open(text,text,text)') IS NOT NULL
    AS support_intake_exists,
  to_regprocedure('public.support_reply(uuid,text)') IS NOT NULL
    AS support_reply_exists,
  to_regclass('public.marketplace_notifications') IS NOT NULL
    AS notification_table_exists;

-- Expect all false before the first run. A true notification_table_exists is
-- acceptable only when it came from an earlier draft and has no 053 triggers.

-- 4. Current intake volume that 053 will start serving.
SELECT
  (SELECT count(*) FROM public.marketplace_safety_requests) AS safety_request_rows,
  (SELECT count(*) FROM public.marketplace_safety_requests WHERE state IN ('open','reviewing'))
    AS open_safety_requests,
  (SELECT count(*) FROM public.marketplace_support_tickets) AS support_ticket_rows,
  (SELECT count(*) FROM public.marketplace_support_events) AS support_event_rows,
  (SELECT count(*) FROM public.marketplace_support_tickets WHERE state IN ('open','pending'))
    AS open_support_tickets;

-- 5. Decision volume the new fan-out triggers will notify about going forward.
SELECT
  (SELECT count(*) FROM public.marketplace_admin_restrictions WHERE state = 'active')
    AS active_restrictions,
  (SELECT count(*) FROM public.marketplace_business_verifications) AS verification_rows,
  (SELECT count(*) FROM public.marketplace_subscription_requests) AS subscription_rows,
  (SELECT count(*) FROM public.marketplace_finance_ledger) AS finance_rows,
  (SELECT count(*) FROM public.marketplace_listing_moderation WHERE hidden) AS hidden_listings;

-- 6. Settings gates (informational; 053 changes none of them).
SELECT
  s.enforcement_enabled,
  s.finance_enabled,
  s.support_enabled,
  s.promotions_enabled,
  s.business_profiles_publishable
FROM (
  SELECT a.enforcement_enabled, a.finance_enabled, a.support_enabled, a.promotions_enabled,
         coalesce((SELECT b.publish_profiles FROM public.business_foundation_settings b
                    WHERE b.singleton), false) AS business_profiles_publishable
    FROM public.marketplace_admin_settings a
   WHERE a.singleton
) s;

-- 7. Enabled staff who will receive admin fan-out notifications.
SELECT
  c.capability,
  count(*) AS enabled_staff
FROM public.marketplace_admin_memberships m
JOIN public.marketplace_admin_capabilities c ON c.role = m.role
WHERE m.enabled AND c.capability IN ('support.read', 'reports.read')
GROUP BY c.capability
ORDER BY c.capability;

-- 8. Existing triggers on the tables 053 attaches to (name collisions fail the run).
SELECT c.relname AS table_name, t.tgname AS trigger_name
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN (
    'marketplace_admin_restrictions',
    'marketplace_business_verifications',
    'marketplace_listing_moderation',
    'marketplace_subscription_requests',
    'marketplace_finance_ledger',
    'marketplace_support_events',
    'marketplace_support_tickets',
    'marketplace_safety_requests'
  )
  AND NOT t.tgisinternal
ORDER BY c.relname, t.tgname;

-- 9. Required approval flag is unset.
SELECT
  coalesce(current_setting('zammarket.support_053_approved', true), '<unset>') AS support_053_flag;



-- ----------------------------------------------------------------------------
-- PART 5 - APPLY 053
-- ----------------------------------------------------------------------------
set zammarket.support_053_approved = 'yes';

-- ============================================================================
-- ZamNexus support + notification intake — P1
-- STAGING ONLY. DO NOT RUN AGAINST PRODUCTION.
-- ============================================================================
-- Closes the loop between the marketplace and the Control Centre:
--
--   1. A signed-in user can file a report or a support request, and can read
--      the status of their own records. No user can read another user's.
--   2. Every decision the Control Centre records reaches the affected person
--      as a notification: restrictions, verification, listing moderation,
--      subscription decisions, finance entries, support replies and report
--      outcomes.
--   3. Support replies marked "requester" are readable by the requester; the
--      internal notes stay internal.
--
-- Run order:
--   1. 047 -> owner bootstrap -> 048 -> 049 -> 050 -> 051 (already applied)
--   2. 052 coordination spine (already applied)
--   3. This file, in one session after:
--        set zammarket.support_053_approved = 'yes';
--   4. 053_support_notifications_VERIFY_READ_ONLY.sql
--
-- This migration is additive. It drops no table, deletes no row and changes no
-- feature flag. It does NOT enable listing enforcement, payments or publishing.
-- ============================================================================

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $$
BEGIN
  IF to_regclass('public.marketplace_safety_requests') IS NULL
     OR to_regclass('public.marketplace_support_tickets') IS NULL
     OR to_regclass('public.marketplace_support_events') IS NULL
     OR to_regclass('public.marketplace_admin_restrictions') IS NULL
     OR to_regclass('public.marketplace_business_verifications') IS NULL
     OR to_regclass('public.marketplace_subscription_requests') IS NULL
     OR to_regclass('public.marketplace_finance_ledger') IS NULL
     OR to_regclass('public.marketplace_listing_moderation') IS NULL
     OR to_regclass('public.marketplace_admin_memberships') IS NULL
     OR to_regclass('public.marketplace_admin_capabilities') IS NULL THEN
    RAISE EXCEPTION 'Run 047-050 first: the Control Centre operations schema is incomplete.';
  END IF;
  IF to_regclass('public.business_organisations') IS NULL
     OR to_regclass('public.listings') IS NULL THEN
    RAISE EXCEPTION 'Run 000/009/022 first: the marketplace base schema is missing.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'business_organisations'
       AND column_name = 'verification_state'
  ) THEN
    RAISE EXCEPTION 'Run 052 first: the coordination spine is missing.';
  END IF;
  IF coalesce(current_setting('zammarket.support_053_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION
      'Explicit approval missing. Run: set zammarket.support_053_approved = ''yes'';';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This migration must be run by a privileged database operator.';
  END IF;
  IF to_regprocedure('public.prepare_safety_submission(text,text,text,text)') IS NOT NULL THEN
    RAISE EXCEPTION '053 already applied (prepare_safety_submission exists). Use the verification script.';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 1. Notification store
-- ---------------------------------------------------------------------------
-- The application already expects this table. 013 never reached staging, so it
-- is created here with the full shape the app needs. If an older draft created
-- a narrower table, the missing columns are added without touching its rows.
CREATE TABLE IF NOT EXISTS public.marketplace_notifications (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  recipient_id uuid NOT NULL,
  title       text NOT NULL,
  body        text,
  module      text,
  page        text,
  target_kind text,
  target_id   text,
  dedupe_key  text,
  read_at     timestamptz,
  created_at  timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.marketplace_notifications
  ADD COLUMN IF NOT EXISTS body        text,
  ADD COLUMN IF NOT EXISTS module      text,
  ADD COLUMN IF NOT EXISTS page        text,
  ADD COLUMN IF NOT EXISTS target_kind text,
  ADD COLUMN IF NOT EXISTS target_id   text,
  ADD COLUMN IF NOT EXISTS dedupe_key  text;

ALTER TABLE public.marketplace_notifications ENABLE ROW LEVEL SECURITY;

CREATE INDEX IF NOT EXISTS marketplace_notifications_recipient
  ON public.marketplace_notifications (recipient_id, created_at DESC);

-- Null dedupe keys stay distinct, so rows written without a key never collide.
CREATE UNIQUE INDEX IF NOT EXISTS marketplace_notifications_dedupe
  ON public.marketplace_notifications (recipient_id, dedupe_key);

REVOKE ALL ON public.marketplace_notifications
  FROM public, anon, authenticated, service_role;
GRANT SELECT ON public.marketplace_notifications TO authenticated;
GRANT UPDATE (read_at) ON public.marketplace_notifications TO authenticated;

DROP POLICY IF EXISTS marketplace_notification_read ON public.marketplace_notifications;
CREATE POLICY marketplace_notification_read ON public.marketplace_notifications
  FOR SELECT TO authenticated
  USING (recipient_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS marketplace_notification_mark ON public.marketplace_notifications;
CREATE POLICY marketplace_notification_mark ON public.marketplace_notifications
  FOR UPDATE TO authenticated
  USING (recipient_id = (SELECT auth.uid()))
  WITH CHECK (recipient_id = (SELECT auth.uid()));

-- ---------------------------------------------------------------------------
-- 2. Internal notification helpers
-- ---------------------------------------------------------------------------
-- A notification must never roll back the decision it describes, so a missing
-- recipient account is ignored rather than raised.
CREATE FUNCTION public.marketplace_notify(
  p_recipient uuid,
  p_title text,
  p_body text,
  p_module text,
  p_page text,
  p_target_kind text,
  p_target_id text,
  p_dedupe_key text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF p_recipient IS NULL OR btrim(coalesce(p_title, '')) = '' THEN
    RETURN;
  END IF;

  BEGIN
    INSERT INTO public.marketplace_notifications
      (recipient_id, title, body, module, page, target_kind, target_id, dedupe_key)
    VALUES
      (p_recipient,
       left(btrim(p_title), 160),
       left(coalesce(p_body, ''), 2000),
       nullif(btrim(coalesce(p_module, '')), ''),
       nullif(btrim(coalesce(p_page, '')), ''),
       nullif(btrim(coalesce(p_target_kind, '')), ''),
       nullif(btrim(coalesce(p_target_id, '')), ''),
       nullif(btrim(coalesce(p_dedupe_key, '')), ''))
    ON CONFLICT (recipient_id, dedupe_key) DO NOTHING;
  EXCEPTION
    WHEN foreign_key_violation THEN
      RETURN;
  END;
END;
$$;

-- Fans one event out to every enabled staff member holding a capability.
CREATE FUNCTION public.marketplace_notify_admins(
  p_capability text,
  p_title text,
  p_body text,
  p_module text,
  p_page text,
  p_target_kind text,
  p_target_id text,
  p_dedupe_key text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_user uuid;
BEGIN
  FOR v_user IN
    SELECT m.user_id
      FROM public.marketplace_admin_memberships m
      JOIN public.marketplace_admin_capabilities c
        ON c.role = m.role AND c.capability = p_capability
     WHERE m.enabled
  LOOP
    PERFORM public.marketplace_notify(
      v_user, p_title, p_body, p_module, p_page,
      p_target_kind, p_target_id, p_dedupe_key
    );
  END LOOP;
END;
$$;

-- ---------------------------------------------------------------------------
-- 3. Decision fan-out triggers
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.marketplace_notification_restriction()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_title text;
  v_body  text;
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.state <> 'active' THEN
      RETURN NEW;
    END IF;
    v_title := CASE NEW.kind
      WHEN 'warning'    THEN 'Account warning recorded'
      WHEN 'restriction' THEN 'Account restriction active'
      ELSE 'Account suspended'
    END;
    v_body := CASE NEW.kind
      WHEN 'warning' THEN
        'A warning was recorded on your account. Reason: ' || NEW.reason
      WHEN 'restriction' THEN
        'Your account can browse but cannot create new listings, messages or business profiles. Reason: '
        || NEW.reason || '. If you believe this is a mistake, open a support request from Safety and quote reference '
        || NEW.id::text || '.'
      ELSE
        'Your account is suspended. Existing listings are hidden from other people while the suspension is active. Reason: '
        || NEW.reason || '. If you believe this is a mistake, open a support request from Safety and quote reference '
        || NEW.id::text || '.'
    END;
    PERFORM public.marketplace_notify(
      NEW.user_id, v_title, v_body, 'account', 'Safety',
      'account_restriction', NEW.id::text,
      'restriction:' || NEW.id::text || ':active'
    );
  ELSIF NEW.state IS DISTINCT FROM OLD.state AND NEW.state = 'lifted' THEN
    PERFORM public.marketplace_notify(
      NEW.user_id,
      'Account restriction lifted',
      'The ' || NEW.kind || ' recorded on your account has been lifted. Reason: ' || NEW.reason || '.',
      'account', 'Safety', 'account_restriction', NEW.id::text,
      'restriction:' || NEW.id::text || ':lifted'
    );
  END IF;
  RETURN NEW;
END;
$$;

CREATE FUNCTION public.marketplace_notification_verification()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_owner uuid;
  v_title text;
  v_body  text;
BEGIN
  SELECT o.owner_id INTO v_owner
    FROM public.business_organisations o
   WHERE o.id = NEW.organisation_id;
  IF v_owner IS NULL THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.state IS NOT DISTINCT FROM OLD.state THEN
    RETURN NEW;
  END IF;

  v_title := CASE NEW.state
    WHEN 'verified' THEN 'Business verification approved'
    WHEN 'rejected' THEN 'Business verification declined'
    ELSE 'Business verification under review'
  END;
  v_body := CASE NEW.state
    WHEN 'verified' THEN
      'Your business verification was approved. The verified badge now appears wherever your public business profile is shown.'
    WHEN 'rejected' THEN
      'Your business verification was declined. Open Business to review the decision, or open a support request from Safety if you need a review.'
    ELSE
      'Your business verification is being reviewed. No badge is shown until a decision is recorded.'
  END;
  PERFORM public.marketplace_notify(
    v_owner, v_title, v_body, 'business', 'Business',
    'business_verification', NEW.organisation_id::text,
    'verification:' || NEW.organisation_id::text || ':' || NEW.state
  );
  RETURN NEW;
END;
$$;

CREATE FUNCTION public.marketplace_notification_listing_moderation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_seller uuid;
BEGIN
  IF TG_OP = 'INSERT' AND NOT NEW.hidden THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.hidden IS NOT DISTINCT FROM OLD.hidden THEN
    RETURN NEW;
  END IF;

  SELECT coalesce(l.seller_id, l.user_id) INTO v_seller
    FROM public.listings l
   WHERE l.id::text = NEW.listing_id
   LIMIT 1;
  IF v_seller IS NULL THEN
    RETURN NEW;
  END IF;

  IF NEW.hidden THEN
    PERFORM public.marketplace_notify(
      v_seller,
      'Listing visibility decision recorded',
      'A moderator recorded a visibility decision for listing ' || NEW.listing_id
      || '. It only takes effect when listing enforcement is enabled. If you believe this is a mistake, open a support request from Safety.',
      'listings', 'My Listings', 'listing', NEW.listing_id,
      'listing-moderation:' || NEW.listing_id || ':hidden'
    );
  ELSE
    PERFORM public.marketplace_notify(
      v_seller,
      'Listing visibility restored',
      'Listing ' || NEW.listing_id || ' is no longer marked hidden by moderation.',
      'listings', 'My Listings', 'listing', NEW.listing_id,
      'listing-moderation:' || NEW.listing_id || ':visible'
    );
  END IF;
  RETURN NEW;
END;
$$;

CREATE FUNCTION public.marketplace_notification_subscription()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_title text;
  v_body  text;
BEGIN
  IF NEW.state NOT IN ('approved', 'rejected') THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.state IS NOT DISTINCT FROM OLD.state THEN
    RETURN NEW;
  END IF;

  v_title := CASE NEW.state
    WHEN 'approved' THEN 'Subscription request approved'
    ELSE 'Subscription request declined'
  END;
  v_body := CASE NEW.state
    WHEN 'approved' THEN
      'Your ' || NEW.plan_label_snapshot || ' subscription request was approved at '
      || NEW.monthly_minor_snapshot::text || ' minor units per month. The agreed price is frozen on the request.'
    ELSE
      'Your ' || NEW.plan_label_snapshot || ' subscription request was declined. Open a support request from Safety if you need a review.'
  END;
  PERFORM public.marketplace_notify(
    NEW.owner_id, v_title, v_body, 'business', 'Business',
    'subscription', NEW.id::text,
    'subscription:' || NEW.id::text || ':' || NEW.state
  );
  RETURN NEW;
END;
$$;

CREATE FUNCTION public.marketplace_notification_finance()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_title text;
BEGIN
  v_title := CASE NEW.kind
    WHEN 'credit' THEN 'Account credit recorded'
    WHEN 'refund' THEN 'Refund recorded'
    ELSE 'Account adjustment recorded'
  END;
  PERFORM public.marketplace_notify(
    NEW.user_id,
    v_title,
    'A ' || NEW.kind || ' of ' || NEW.amount_minor::text || ' minor units (' || NEW.currency
    || ') was recorded. Reason: ' || NEW.reason || '. Reference: ' || coalesce(NEW.reference, 'none') || '.',
    'finance', 'History', 'finance_ledger', NEW.id::text,
    'finance:' || NEW.id::text
  );
  RETURN NEW;
END;
$$;

CREATE FUNCTION public.marketplace_notification_support_event()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_requester uuid;
BEGIN
  IF NEW.visibility <> 'requester' THEN
    RETURN NEW;
  END IF;
  SELECT t.requester_id INTO v_requester
    FROM public.marketplace_support_tickets t
   WHERE t.id = NEW.ticket_id;
  IF v_requester IS NULL OR NEW.actor_id IS NOT DISTINCT FROM v_requester THEN
    RETURN NEW;
  END IF;

  PERFORM public.marketplace_notify(
    v_requester,
    'Support replied',
    left(NEW.body, 500),
    'support', 'Safety', 'support_ticket', NEW.ticket_id::text,
    'support-event:' || NEW.id::text
  );
  RETURN NEW;
END;
$$;

CREATE FUNCTION public.marketplace_notification_support_ticket()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    PERFORM public.marketplace_notify(
      NEW.requester_id,
      'Support request received',
      'We recorded your support request "' || NEW.subject || '". Open Safety to view the thread. Reference: '
      || NEW.id::text || '.',
      'support', 'Safety', 'support_ticket', NEW.id::text,
      'support-open:' || NEW.id::text
    );
    PERFORM public.marketplace_notify_admins(
      'support.read',
      'New support request',
      'A new ' || NEW.category || ' support request was received. Reference: ' || NEW.id::text || '.',
      'support', 'Safety', 'support_ticket', NEW.id::text,
      'support-admin:' || NEW.id::text
    );
  ELSIF NEW.state IS DISTINCT FROM OLD.state
        AND auth.uid() IS DISTINCT FROM NEW.requester_id THEN
    PERFORM public.marketplace_notify(
      NEW.requester_id,
      'Support request updated',
      'Your support request is now ' || NEW.state || '. Reference: ' || NEW.id::text || '.',
      'support', 'Safety', 'support_ticket', NEW.id::text,
      'support-state:' || NEW.id::text || ':' || NEW.revision::text
    );
  END IF;
  RETURN NEW;
END;
$$;

CREATE FUNCTION public.marketplace_notification_safety()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    PERFORM public.marketplace_notify_admins(
      'reports.read',
      'New safety report',
      'A new ' || NEW.target_kind || ' report was received. Reference: ' || NEW.id::text || '.',
      'safety', 'Safety', 'safety_request', NEW.id::text,
      'report-admin:' || NEW.id::text
    );
  ELSIF NEW.state IS DISTINCT FROM OLD.state AND NEW.reporter_id IS NOT NULL THEN
    PERFORM public.marketplace_notify(
      NEW.reporter_id,
      'Report status updated',
      'Your report is now ' || NEW.state || '. Reference: ' || NEW.id::text || '.',
      'safety', 'Safety', 'safety_request', NEW.id::text,
      'report-state:' || NEW.id::text || ':' || NEW.revision::text
    );
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS a1_marketplace_notification_restriction ON public.marketplace_admin_restrictions;
CREATE TRIGGER a1_marketplace_notification_restriction
  AFTER INSERT OR UPDATE ON public.marketplace_admin_restrictions
  FOR EACH ROW EXECUTE FUNCTION public.marketplace_notification_restriction();

DROP TRIGGER IF EXISTS a1_marketplace_notification_verification ON public.marketplace_business_verifications;
CREATE TRIGGER a1_marketplace_notification_verification
  AFTER INSERT OR UPDATE ON public.marketplace_business_verifications
  FOR EACH ROW EXECUTE FUNCTION public.marketplace_notification_verification();

DROP TRIGGER IF EXISTS a1_marketplace_notification_listing_moderation ON public.marketplace_listing_moderation;
CREATE TRIGGER a1_marketplace_notification_listing_moderation
  AFTER INSERT OR UPDATE ON public.marketplace_listing_moderation
  FOR EACH ROW EXECUTE FUNCTION public.marketplace_notification_listing_moderation();

DROP TRIGGER IF EXISTS a1_marketplace_notification_subscription ON public.marketplace_subscription_requests;
CREATE TRIGGER a1_marketplace_notification_subscription
  AFTER INSERT OR UPDATE ON public.marketplace_subscription_requests
  FOR EACH ROW EXECUTE FUNCTION public.marketplace_notification_subscription();

DROP TRIGGER IF EXISTS a1_marketplace_notification_finance ON public.marketplace_finance_ledger;
CREATE TRIGGER a1_marketplace_notification_finance
  AFTER INSERT ON public.marketplace_finance_ledger
  FOR EACH ROW EXECUTE FUNCTION public.marketplace_notification_finance();

DROP TRIGGER IF EXISTS a1_marketplace_notification_support_event ON public.marketplace_support_events;
CREATE TRIGGER a1_marketplace_notification_support_event
  AFTER INSERT ON public.marketplace_support_events
  FOR EACH ROW EXECUTE FUNCTION public.marketplace_notification_support_event();

DROP TRIGGER IF EXISTS a1_marketplace_notification_support_ticket ON public.marketplace_support_tickets;
CREATE TRIGGER a1_marketplace_notification_support_ticket
  AFTER INSERT OR UPDATE ON public.marketplace_support_tickets
  FOR EACH ROW EXECUTE FUNCTION public.marketplace_notification_support_ticket();

DROP TRIGGER IF EXISTS a1_marketplace_notification_safety ON public.marketplace_safety_requests;
CREATE TRIGGER a1_marketplace_notification_safety
  AFTER INSERT OR UPDATE ON public.marketplace_safety_requests
  FOR EACH ROW EXECUTE FUNCTION public.marketplace_notification_safety();

-- ---------------------------------------------------------------------------
-- 4. Report intake and status
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.prepare_safety_submission(
  p_kind text,
  p_target text,
  p_reason text,
  p_description text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid      uuid := auth.uid();
  v_kind     text := btrim(coalesce(p_kind, ''));
  v_target   text := btrim(coalesce(p_target, ''));
  v_reason   text := btrim(coalesce(p_reason, ''));
  v_details  text := btrim(coalesce(p_description, ''));
  v_owner    uuid;
  v_existing public.marketplace_safety_requests;
  v_id       uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.' USING ERRCODE = '28000';
  END IF;

  IF v_kind = 'business_verification' THEN
    v_kind := 'business';
  END IF;
  IF v_kind NOT IN ('listing', 'user', 'business', 'message', 'other') THEN
    RAISE EXCEPTION 'Choose a supported request type.' USING ERRCODE = '22023';
  END IF;
  IF length(v_target) < 3 OR length(v_target) > 200 THEN
    RAISE EXCEPTION 'Add a reference of 3 to 200 characters.' USING ERRCODE = '22023';
  END IF;
  IF length(v_reason) < 2 OR length(v_reason) > 120 THEN
    RAISE EXCEPTION 'Add a reason of 2 to 120 characters.' USING ERRCODE = '22023';
  END IF;
  IF length(v_details) < 20 OR length(v_details) > 2000 THEN
    RAISE EXCEPTION 'Add a description of 20 to 2,000 characters.' USING ERRCODE = '22023';
  END IF;
  IF (v_target || ' ' || v_reason || ' ' || v_details)
       ~* '(sb_secret_|eyJ[A-Za-z0-9_-]{15,}|password\s*[:=])' THEN
    RAISE EXCEPTION 'Remove credentials or tokens from the request.' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('safety-intake:' || v_uid::text, 0));

  IF (SELECT count(*) FROM public.marketplace_safety_requests r
       WHERE r.reporter_id = v_uid AND r.created_at > now() - interval '1 hour') >= 10 THEN
    RAISE EXCEPTION 'Please wait before filing another report.' USING ERRCODE = '54000';
  END IF;

  SELECT r.* INTO v_existing
    FROM public.marketplace_safety_requests r
   WHERE r.reporter_id = v_uid
     AND r.target_kind = v_kind
     AND r.target_id = v_target
     AND r.reason = v_reason
     AND r.state IN ('open', 'reviewing')
   ORDER BY r.created_at DESC
   LIMIT 1;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'id', v_existing.id,
      'state', v_existing.state,
      'target_kind', v_existing.target_kind,
      'duplicate', true,
      'created_at', v_existing.created_at
    );
  END IF;

  IF v_kind = 'listing' THEN
    SELECT coalesce(l.seller_id, l.user_id) INTO v_owner
      FROM public.listings l
     WHERE l.id::text = v_target
     LIMIT 1;
  ELSIF v_kind = 'business' THEN
    SELECT o.owner_id INTO v_owner
      FROM public.business_organisations o
     WHERE o.id::text = v_target
     LIMIT 1;
  ELSIF v_kind = 'user'
        AND v_target ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    v_owner := v_target::uuid;
  END IF;

  INSERT INTO public.marketplace_safety_requests
    (reporter_id, target_kind, target_id, owner_id, reason, details, state, priority)
  VALUES
    (v_uid, v_kind, v_target, v_owner, v_reason, v_details, 'open', 'normal')
  RETURNING id INTO v_id;

  RETURN jsonb_build_object(
    'id', v_id,
    'state', 'open',
    'target_kind', v_kind,
    'duplicate', false,
    'created_at', now()
  );
END;
$$;

CREATE FUNCTION public.my_safety_requests(p_limit integer DEFAULT 50)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 100);
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.' USING ERRCODE = '28000';
  END IF;

  RETURN coalesce((
    SELECT jsonb_agg(to_jsonb(t) ORDER BY t.created_at DESC)
      FROM (
        SELECT r.id, r.target_kind, r.target_id, r.reason, r.state, r.priority,
               r.created_at, r.updated_at,
               (SELECT e.action
                  FROM public.marketplace_review_events e
                 WHERE e.report_id = r.id
                 ORDER BY e.created_at DESC
                 LIMIT 1) AS last_action
          FROM public.marketplace_safety_requests r
         WHERE r.reporter_id = v_uid
         ORDER BY r.created_at DESC
         LIMIT v_limit
      ) t
  ), '[]'::jsonb);
END;
$$;

-- ---------------------------------------------------------------------------
-- 5. Support intake and requester thread
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.support_open(
  p_subject text,
  p_category text,
  p_body text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid      uuid := auth.uid();
  v_subject  text := btrim(coalesce(p_subject, ''));
  v_category text := lower(btrim(coalesce(p_category, 'general')));
  v_body     text := btrim(coalesce(p_body, ''));
  v_id       uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.' USING ERRCODE = '28000';
  END IF;
  IF NOT coalesce((SELECT s.support_enabled FROM public.marketplace_admin_settings s WHERE s.singleton), false) THEN
    RAISE EXCEPTION 'Support is currently closed.' USING ERRCODE = '42501';
  END IF;
  IF v_category NOT IN ('general', 'account', 'billing', 'safety', 'technical', 'business') THEN
    RAISE EXCEPTION 'Choose a supported support category.' USING ERRCODE = '22023';
  END IF;
  IF length(v_subject) < 3 OR length(v_subject) > 160 THEN
    RAISE EXCEPTION 'Add a subject of 3 to 160 characters.' USING ERRCODE = '22023';
  END IF;
  IF length(v_body) < 10 OR length(v_body) > 4000 THEN
    RAISE EXCEPTION 'Add a message of 10 to 4,000 characters.' USING ERRCODE = '22023';
  END IF;
  IF (v_subject || ' ' || v_body)
       ~* '(sb_secret_|eyJ[A-Za-z0-9_-]{15,}|password\s*[:=])' THEN
    RAISE EXCEPTION 'Remove credentials or tokens from the request.' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('support-intake:' || v_uid::text, 0));
  IF (SELECT count(*) FROM public.marketplace_support_tickets t
       WHERE t.requester_id = v_uid AND t.created_at > now() - interval '1 hour') >= 5 THEN
    RAISE EXCEPTION 'Please wait before opening another support request.' USING ERRCODE = '54000';
  END IF;

  INSERT INTO public.marketplace_support_tickets
    (requester_id, subject, category, state, priority)
  VALUES
    (v_uid, v_subject, v_category, 'open', 'normal')
  RETURNING id INTO v_id;

  INSERT INTO public.marketplace_support_events
    (ticket_id, actor_id, visibility, body)
  VALUES
    (v_id, v_uid, 'requester', v_body);

  RETURN jsonb_build_object('id', v_id, 'state', 'open');
END;
$$;

CREATE FUNCTION public.support_my_tickets(p_limit integer DEFAULT 50)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 100);
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.' USING ERRCODE = '28000';
  END IF;

  RETURN coalesce((
    SELECT jsonb_agg(to_jsonb(t) ORDER BY t.created_at DESC)
      FROM (
        SELECT s.id, s.subject, s.category, s.state, s.priority,
               s.created_at, s.updated_at,
               (SELECT count(*)
                  FROM public.marketplace_support_events e
                 WHERE e.ticket_id = s.id AND e.visibility = 'requester') AS message_count,
               (SELECT max(e.created_at)
                  FROM public.marketplace_support_events e
                 WHERE e.ticket_id = s.id AND e.visibility = 'requester') AS last_message_at,
               (SELECT left(e.body, 160)
                  FROM public.marketplace_support_events e
                 WHERE e.ticket_id = s.id AND e.visibility = 'requester'
                 ORDER BY e.created_at DESC
                 LIMIT 1) AS last_message
          FROM public.marketplace_support_tickets s
         WHERE s.requester_id = v_uid
         ORDER BY s.created_at DESC
         LIMIT v_limit
      ) t
  ), '[]'::jsonb);
END;
$$;

CREATE FUNCTION public.support_thread(p_ticket uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid    uuid := auth.uid();
  v_ticket public.marketplace_support_tickets;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.' USING ERRCODE = '28000';
  END IF;

  SELECT s.* INTO v_ticket
    FROM public.marketplace_support_tickets s
   WHERE s.id = p_ticket AND s.requester_id = v_uid;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Support ticket not found.' USING ERRCODE = 'P0002';
  END IF;

  RETURN jsonb_build_object(
    'ticket', jsonb_build_object(
      'id', v_ticket.id,
      'subject', v_ticket.subject,
      'category', v_ticket.category,
      'state', v_ticket.state,
      'priority', v_ticket.priority,
      'created_at', v_ticket.created_at,
      'updated_at', v_ticket.updated_at
    ),
    'events', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
               'id', e.id,
               'body', e.body,
               'created_at', e.created_at,
               'mine', e.actor_id = v_uid
             ) ORDER BY e.created_at)
        FROM public.marketplace_support_events e
       WHERE e.ticket_id = v_ticket.id AND e.visibility = 'requester'
    ), '[]'::jsonb)
  );
END;
$$;

CREATE FUNCTION public.support_reply(p_ticket uuid, p_body text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid    uuid := auth.uid();
  v_body   text := btrim(coalesce(p_body, ''));
  v_ticket public.marketplace_support_tickets;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.' USING ERRCODE = '28000';
  END IF;
  IF length(v_body) < 1 OR length(v_body) > 4000 THEN
    RAISE EXCEPTION 'Add a message of 1 to 4,000 characters.' USING ERRCODE = '22023';
  END IF;
  IF v_body ~* '(sb_secret_|eyJ[A-Za-z0-9_-]{15,}|password\s*[:=])' THEN
    RAISE EXCEPTION 'Remove credentials or tokens from the message.' USING ERRCODE = '22023';
  END IF;

  SELECT s.* INTO v_ticket
    FROM public.marketplace_support_tickets s
   WHERE s.id = p_ticket AND s.requester_id = v_uid
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Support ticket not found.' USING ERRCODE = 'P0002';
  END IF;
  IF v_ticket.state = 'closed' THEN
    RAISE EXCEPTION 'This support request is closed. Open a new request if you need more help.'
      USING ERRCODE = '22023';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('support-reply:' || v_uid::text, 0));
  IF (SELECT count(*) FROM public.marketplace_support_events e
       WHERE e.actor_id = v_uid AND e.created_at > now() - interval '1 hour') >= 30 THEN
    RAISE EXCEPTION 'Please wait before sending another support message.' USING ERRCODE = '54000';
  END IF;

  INSERT INTO public.marketplace_support_events
    (ticket_id, actor_id, visibility, body)
  VALUES
    (p_ticket, v_uid, 'requester', v_body);

  UPDATE public.marketplace_support_tickets
     SET state = 'open', revision = revision + 1, updated_at = now()
   WHERE id = p_ticket;

  RETURN jsonb_build_object('ok', true, 'id', p_ticket, 'state', 'open');
END;
$$;

CREATE FUNCTION public.support_close(p_ticket uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid    uuid := auth.uid();
  v_ticket public.marketplace_support_tickets;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.' USING ERRCODE = '28000';
  END IF;

  SELECT s.* INTO v_ticket
    FROM public.marketplace_support_tickets s
   WHERE s.id = p_ticket AND s.requester_id = v_uid
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Support ticket not found.' USING ERRCODE = 'P0002';
  END IF;
  IF v_ticket.state = 'closed' THEN
    RETURN jsonb_build_object('ok', true, 'id', p_ticket, 'state', 'closed');
  END IF;

  INSERT INTO public.marketplace_support_events
    (ticket_id, actor_id, visibility, body)
  VALUES
    (p_ticket, v_uid, 'requester', 'Closed by requester.');

  UPDATE public.marketplace_support_tickets
     SET state = 'closed', revision = revision + 1, updated_at = now()
   WHERE id = p_ticket;

  RETURN jsonb_build_object('ok', true, 'id', p_ticket, 'state', 'closed');
END;
$$;

-- ---------------------------------------------------------------------------
-- 6. Grants: intake RPCs to signed-in users only; internals stay private
-- ---------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.marketplace_notify(uuid,text,text,text,text,text,text,text)
  FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.marketplace_notify_admins(text,text,text,text,text,text,text,text)
  FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.marketplace_notification_restriction()
  FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.marketplace_notification_verification()
  FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.marketplace_notification_listing_moderation()
  FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.marketplace_notification_subscription()
  FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.marketplace_notification_finance()
  FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.marketplace_notification_support_event()
  FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.marketplace_notification_support_ticket()
  FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.marketplace_notification_safety()
  FROM public, anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.prepare_safety_submission(text,text,text,text)
  FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.my_safety_requests(integer)
  FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.support_open(text,text,text)
  FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.support_my_tickets(integer)
  FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.support_thread(uuid)
  FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.support_reply(uuid,text)
  FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.support_close(uuid)
  FROM public, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION public.prepare_safety_submission(text,text,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_safety_requests(integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.support_open(text,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.support_my_tickets(integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.support_thread(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.support_reply(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.support_close(uuid) TO authenticated;

COMMIT;

-- ============================================================================
-- Rollback (staging only, destroys notifications and support intake objects):
--   begin;
--   drop trigger if exists a1_marketplace_notification_safety on public.marketplace_safety_requests;
--   drop trigger if exists a1_marketplace_notification_support_ticket on public.marketplace_support_tickets;
--   drop trigger if exists a1_marketplace_notification_support_event on public.marketplace_support_events;
--   drop trigger if exists a1_marketplace_notification_finance on public.marketplace_finance_ledger;
--   drop trigger if exists a1_marketplace_notification_subscription on public.marketplace_subscription_requests;
--   drop trigger if exists a1_marketplace_notification_listing_moderation on public.marketplace_listing_moderation;
--   drop trigger if exists a1_marketplace_notification_verification on public.marketplace_business_verifications;
--   drop trigger if exists a1_marketplace_notification_restriction on public.marketplace_admin_restrictions;
--   drop function if exists public.support_close(uuid);
--   drop function if exists public.support_reply(uuid,text);
--   drop function if exists public.support_thread(uuid);
--   drop function if exists public.support_my_tickets(integer);
--   drop function if exists public.support_open(text,text,text);
--   drop function if exists public.my_safety_requests(integer);
--   drop function if exists public.prepare_safety_submission(text,text,text,text);
--   drop function if exists public.marketplace_notification_safety();
--   drop function if exists public.marketplace_notification_support_ticket();
--   drop function if exists public.marketplace_notification_support_event();
--   drop function if exists public.marketplace_notification_finance();
--   drop function if exists public.marketplace_notification_subscription();
--   drop function if exists public.marketplace_notification_listing_moderation();
--   drop function if exists public.marketplace_notification_verification();
--   drop function if exists public.marketplace_notification_restriction();
--   drop function if exists public.marketplace_notify_admins(text,text,text,text,text,text,text,text);
--   drop function if exists public.marketplace_notify(uuid,text,text,text,text,text,text,text);
--   drop table if exists public.marketplace_notifications;
--   commit;
-- ============================================================================



-- ----------------------------------------------------------------------------
-- PART 6 - VERIFY 053 (READ ONLY)
-- ----------------------------------------------------------------------------
-- ============================================================================
-- 053 support + notifications — verification (READ ONLY)
-- Run in the staging SQL Editor after 053. Changes nothing.
-- ============================================================================

-- 1. Notification table shape.
SELECT column_name, data_type, is_nullable, column_default
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'marketplace_notifications'
ORDER BY ordinal_position;
-- Expect recipient_id, title, body, module, page, target_kind, target_id,
-- dedupe_key, read_at and created_at.

-- 2. RLS and grants.
SELECT
  c.relrowsecurity AS rls_enabled,
  has_table_privilege('anon', 'public.marketplace_notifications', 'SELECT') AS anon_select,
  has_table_privilege('authenticated', 'public.marketplace_notifications', 'SELECT') AS auth_select,
  has_table_privilege('authenticated', 'public.marketplace_notifications', 'INSERT') AS auth_insert,
  has_column_privilege('authenticated', 'public.marketplace_notifications', 'read_at', 'UPDATE') AS auth_update_read_at,
  has_column_privilege('authenticated', 'public.marketplace_notifications', 'title', 'UPDATE') AS auth_update_title
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relname = 'marketplace_notifications';
-- Expect rls_enabled=true, anon_select=false, auth_select=true,
-- auth_insert=false, auth_update_read_at=true, auth_update_title=false.

SELECT polname, polpermissive, polcmd
FROM pg_policy pol
JOIN pg_class c ON c.oid = pol.polrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relname = 'marketplace_notifications'
ORDER BY polname;
-- Expect marketplace_notification_read (SELECT) and
-- marketplace_notification_mark (UPDATE), both permissive.

-- 3. Intake RPCs exist, are definer, pin an empty search_path, and are callable
--    by signed-in users only.
SELECT p.proname AS function_name,
       pg_get_function_identity_arguments(p.oid) AS arguments,
       p.prosecdef AS security_definer,
       coalesce(array_to_string(p.proconfig, '; '), '<none>') AS function_settings,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'prepare_safety_submission', 'my_safety_requests',
    'support_open', 'support_my_tickets', 'support_thread',
    'support_reply', 'support_close'
  )
ORDER BY p.proname;
-- Expect security_definer=true, search_path="", anon_execute=false,
-- authenticated_execute=true for every row.

-- 4. Internal helpers are not executable by clients.
SELECT p.proname AS function_name,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'marketplace_notify', 'marketplace_notify_admins',
    'marketplace_notification_restriction', 'marketplace_notification_verification',
    'marketplace_notification_listing_moderation', 'marketplace_notification_subscription',
    'marketplace_notification_finance', 'marketplace_notification_support_event',
    'marketplace_notification_support_ticket', 'marketplace_notification_safety'
  )
ORDER BY p.proname;
-- Expect anon_execute=false and authenticated_execute=false for every row.

-- 5. Fan-out triggers are installed.
SELECT c.relname AS table_name, t.tgname AS trigger_name, t.tgenabled
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND t.tgname IN (
    'a1_marketplace_notification_restriction',
    'a1_marketplace_notification_verification',
    'a1_marketplace_notification_listing_moderation',
    'a1_marketplace_notification_subscription',
    'a1_marketplace_notification_finance',
    'a1_marketplace_notification_support_event',
    'a1_marketplace_notification_support_ticket',
    'a1_marketplace_notification_safety'
  )
ORDER BY c.relname, t.tgname;
-- Expect 8 rows, every tgenabled = 'O'.

-- 6. Settings gates are unchanged by 053 (informational).
SELECT enforcement_enabled, finance_enabled, support_enabled, promotions_enabled
FROM public.marketplace_admin_settings
WHERE singleton;

-- 7. Existing intake and notification volume.
SELECT
  (SELECT count(*) FROM public.marketplace_safety_requests) AS safety_requests,
  (SELECT count(*) FROM public.marketplace_support_tickets) AS support_tickets,
  (SELECT count(*) FROM public.marketplace_support_events) AS support_events,
  (SELECT count(*) FROM public.marketplace_notifications) AS notifications;

-- 8. Hard checks. These raise if a guarantee is broken.
DO $$
DECLARE
  bad integer;
BEGIN
  IF to_regclass('public.marketplace_notifications') IS NULL THEN
    RAISE EXCEPTION 'FINDING: the notification table is missing';
  END IF;

  SELECT count(*) INTO bad
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public' AND c.relname = 'marketplace_notifications'
     AND NOT c.relrowsecurity;
  IF bad > 0 THEN
    RAISE EXCEPTION 'FINDING: notification RLS is not enabled';
  END IF;

  SELECT count(*) INTO bad
    FROM pg_proc p
   WHERE p.oid IN (
     to_regprocedure('public.prepare_safety_submission(text,text,text,text)'),
     to_regprocedure('public.my_safety_requests(integer)'),
     to_regprocedure('public.support_open(text,text,text)'),
     to_regprocedure('public.support_my_tickets(integer)'),
     to_regprocedure('public.support_thread(uuid)'),
     to_regprocedure('public.support_reply(uuid,text)'),
     to_regprocedure('public.support_close(uuid)')
   )
     AND (NOT p.prosecdef
          OR coalesce(array_to_string(p.proconfig, ','), '') <> 'search_path=""'
          OR has_function_privilege('anon', p.oid, 'EXECUTE')
          OR NOT has_function_privilege('authenticated', p.oid, 'EXECUTE'));
  IF bad > 0 THEN
    RAISE EXCEPTION 'FINDING: % intake RPC(s) are not definer/pinned or have wrong grants', bad;
  END IF;

  SELECT count(*) INTO bad
    FROM pg_proc p
   WHERE p.oid IN (
     to_regprocedure('public.marketplace_notify(uuid,text,text,text,text,text,text,text)'),
     to_regprocedure('public.marketplace_notify_admins(text,text,text,text,text,text,text,text)'),
     to_regprocedure('public.marketplace_notification_restriction()'),
     to_regprocedure('public.marketplace_notification_verification()'),
     to_regprocedure('public.marketplace_notification_listing_moderation()'),
     to_regprocedure('public.marketplace_notification_subscription()'),
     to_regprocedure('public.marketplace_notification_finance()'),
     to_regprocedure('public.marketplace_notification_support_event()'),
     to_regprocedure('public.marketplace_notification_support_ticket()'),
     to_regprocedure('public.marketplace_notification_safety()')
   )
     AND (has_function_privilege('anon', p.oid, 'EXECUTE')
          OR has_function_privilege('authenticated', p.oid, 'EXECUTE'));
  IF bad > 0 THEN
    RAISE EXCEPTION 'FINDING: % internal notification helper(s) are executable by clients', bad;
  END IF;

  SELECT count(*) INTO bad
    FROM pg_trigger t
   WHERE t.tgname IN (
     'a1_marketplace_notification_restriction',
     'a1_marketplace_notification_verification',
     'a1_marketplace_notification_listing_moderation',
     'a1_marketplace_notification_subscription',
     'a1_marketplace_notification_finance',
     'a1_marketplace_notification_support_event',
     'a1_marketplace_notification_support_ticket',
     'a1_marketplace_notification_safety'
   )
     AND t.tgenabled <> 'O';
  IF bad > 0 THEN
    RAISE EXCEPTION 'FINDING: % notification trigger(s) are disabled', bad;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public' AND tablename = 'marketplace_notifications'
       AND policyname = 'marketplace_notification_read'
  ) THEN
    RAISE EXCEPTION 'FINDING: the notification read policy is missing';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public' AND tablename = 'marketplace_notifications'
       AND policyname = 'marketplace_notification_mark'
  ) THEN
    RAISE EXCEPTION 'FINDING: the notification mark-read policy is missing';
  END IF;

  RAISE NOTICE 'OK: support intake and notification guarantees hold';
END;
$$;

