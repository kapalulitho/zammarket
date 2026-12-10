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
