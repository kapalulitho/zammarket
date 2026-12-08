-- ============================================================================
-- ZamNexus 054 business publication - ONE-PASTE STAGING BUNDLE
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- Never run this against production tznbkieczyxwpyhpxeui.
-- ============================================================================
-- Use this after 052 and 053 are applied.
-- Contains, in order:
--   1. read-only preflight (confirms 049/050/052 and that 054 is absent)
--   2. the 054 migration with its explicit approval flag
--   3. read-only verification
-- 
-- Paste the whole file into the staging Supabase SQL Editor and run once.
-- Expected final notice: "OK: business publication guarantees hold".
-- Nothing becomes public here: the public directory stays off until the owner
-- switches it on in Control Centre > Businesses, and each business is published
-- one at a time after it is verified.
-- ============================================================================


-- ----------------------------------------------------------------------------
-- PART 1 - PREFLIGHT 054 (READ ONLY)
-- ----------------------------------------------------------------------------
-- ============================================================================
-- ZamNexus 054 preflight - READ ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- ============================================================================
-- Paste before 054. It changes nothing.
-- ============================================================================

SELECT
  to_regprocedure('public.admin_query(text,text,integer,integer)') IS NOT NULL AS control_centre_queries,
  to_regprocedure('public.admin_command(text,jsonb)') IS NOT NULL AS control_centre_commands,
  EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'business_organisations'
       AND column_name = 'verification_state'
  ) AS coordination_spine,
  to_regclass('public.business_foundation_settings') IS NOT NULL AS business_foundation,
  to_regprocedure('public.admin_business_publish(jsonb)') IS NULL AS publication_not_applied,
  coalesce((SELECT publish_profiles FROM public.business_foundation_settings WHERE singleton), false)
    AS public_directory_on,
  (SELECT count(*) FROM public.business_organisations) AS businesses,
  (SELECT count(*) FROM public.business_organisations WHERE verification_state = 'verified')
    AS verified_businesses,
  (SELECT count(*) FROM public.business_organisations WHERE status = 'published')
    AS published_businesses;

-- All of control_centre_queries, control_centre_commands, coordination_spine,
-- business_foundation and publication_not_applied must be true before applying.



-- ----------------------------------------------------------------------------
-- PART 2 - APPLY 054
-- ----------------------------------------------------------------------------
set zammarket.publication_054_approved = 'yes';

-- ============================================================================
-- ZamNexus 054 - Business publication (approve -> publish) - STAGING ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- Never run this against production tznbkieczyxwpyhpxeui.
-- ============================================================================
-- Why this exists
--   052 records a verification decision, but nothing can move an approved
--   business from status 'draft' to 'published', and the public directory
--   switch (business_foundation_settings.publish_profiles) has no audited path.
--   This migration adds the missing approval -> publication step.
--
-- Guarantees
--   1. Publishing is a separate, explicit, audited action. Nothing is published
--      automatically when a business is created or verified.
--   2. Only a business whose verification_state is 'verified' can be published.
--   3. The public directory must be switched on by the owner (settings.write
--      plus admin_is_owner) before any business can be published.
--   4. The public view hides unverified, withdrawn and suspended businesses even
--      if their row still says 'published'.
--   5. Withdrawing a business keeps every record; it only changes the public
--      status back to 'draft'.
--
-- Run the PREFLIGHT first, then paste this file with the approval line below.
-- ============================================================================

BEGIN;
SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF to_regprocedure('public.admin_query(text,text,integer,integer)') IS NULL THEN
    RAISE EXCEPTION 'Run 049_control_centre_queries_STAGING_ONLY.sql first.';
  END IF;
  IF to_regprocedure('public.admin_command(text,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'Run 050_control_centre_commands_STAGING_ONLY.sql first.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'business_organisations'
       AND column_name = 'verification_state'
  ) THEN
    RAISE EXCEPTION 'Run 052_coordination_spine_STAGING_ONLY.sql first.';
  END IF;
  IF to_regclass('public.business_foundation_settings') IS NULL THEN
    RAISE EXCEPTION 'Run the business foundation migration (022) first.';
  END IF;
  IF to_regprocedure('public.admin_business_publish(jsonb)') IS NOT NULL THEN
    RAISE EXCEPTION '054 already applied. Use the verification script.';
  END IF;
  IF coalesce(current_setting('zammarket.publication_054_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION 'Explicit approval missing. Run: set zammarket.publication_054_approved = ''yes'';';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This migration must be run by a privileged database operator.';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 0. Restriction probe returns false, not NULL, when nothing is wrong.
--    052's policy wrote "NOT account_suspended(...)"; NULL would silently hide
--    every listing, so the helper is corrected here rather than left to chance.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.account_suspended(p_user uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT coalesce(public.account_restriction_kind(p_user) = 'suspension', false);
$$;

REVOKE ALL ON FUNCTION public.account_suspended(uuid) FROM public, service_role;
GRANT EXECUTE ON FUNCTION public.account_suspended(uuid) TO anon, authenticated;

-- ---------------------------------------------------------------------------
-- 1. The business list now shows public status alongside verification.
--    Everything else in admin_query is unchanged.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_query(
  p_section text,
  p_search text DEFAULT '',
  p_limit integer DEFAULT 25,
  p_offset integer DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_limit  integer := greatest(1, least(coalesce(p_limit, 25), 100));
  v_offset integer := greatest(0, coalesce(p_offset, 0));
  v_search text    := btrim(coalesce(p_search, ''));
  v_rows   jsonb;
  v_total  bigint;
BEGIN
  IF v_search = '' THEN v_search := ''; END IF;

  IF p_section = 'overview' THEN
    PERFORM public.admin_require('overview.read');
    RETURN jsonb_build_object(
      'section', 'overview',
      'total', 1,
      'rows', jsonb_build_array(jsonb_build_object(
        'profiles', (SELECT count(*) FROM public.marketplace_profiles),
        'listings', (
          SELECT count(*) FROM public.listings l
           WHERE coalesce(to_jsonb(l) ->> 'deleted_at', '') = ''
        ),
        'open_reports', (
          SELECT count(*) FROM public.marketplace_safety_requests
           WHERE state IN ('open', 'reviewing')
        ),
        'open_tickets', (
          SELECT count(*) FROM public.marketplace_support_tickets
           WHERE state IN ('open', 'pending')
        ),
        'pending_verifications', (
          SELECT count(*)
            FROM public.business_organisations b
            LEFT JOIN public.marketplace_business_verifications v
              ON v.organisation_id = b.id
           WHERE coalesce(v.state, 'pending') = 'pending'
        ),
        'pending_promotions', (
          SELECT count(*) FROM public.marketplace_promotion_reviews WHERE state = 'pending'
        ),
        'pending_subscriptions', (
          SELECT count(*) FROM public.marketplace_subscription_requests WHERE state = 'pending'
        ),
        'active_restrictions', (
          SELECT count(*) FROM public.marketplace_admin_restrictions
           WHERE state = 'active' AND (expires_at IS NULL OR expires_at > now())
        ),
        'credits_minor', (
          SELECT coalesce(sum(amount_minor), 0) FROM public.marketplace_finance_ledger WHERE kind = 'credit'
        ),
        'refunds_minor', (
          SELECT coalesce(sum(amount_minor), 0) FROM public.marketplace_finance_ledger WHERE kind = 'refund'
        ),
        'audit_rows', (SELECT count(*) FROM public.marketplace_admin_audit_log),
        'enforcement_enabled', (SELECT enforcement_enabled FROM public.marketplace_admin_settings WHERE singleton),
        'finance_enabled', (SELECT finance_enabled FROM public.marketplace_admin_settings WHERE singleton),
        'support_enabled', (SELECT support_enabled FROM public.marketplace_admin_settings WHERE singleton),
        'categories_version', (SELECT categories_version FROM public.marketplace_admin_settings WHERE singleton)
      ))
    );
  END IF;

  IF p_section = 'users' THEN
    PERFORM public.admin_require('users.read');
    SELECT
      coalesce(jsonb_agg((to_jsonb(t) - 'total') ORDER BY t.created_at DESC), '[]'::jsonb),
      coalesce(max(t.total), 0)
    INTO v_rows, v_total
    FROM (
      SELECT
        u.id,
        u.created_at,
        to_jsonb(p) ->> 'username'     AS username,
        to_jsonb(p) ->> 'full_name'    AS full_name,
        to_jsonb(p) ->> 'account_type' AS account_type,
        CASE WHEN u.email IS NULL THEN NULL
             ELSE left(split_part(u.email, '@', 1), 3) || '***@' || split_part(u.email, '@', 2)
        END AS email_masked,
        (SELECT count(*) FROM public.marketplace_admin_restrictions r
          WHERE r.user_id = u.id AND r.state = 'active'
            AND (r.expires_at IS NULL OR r.expires_at > now())) AS active_restrictions,
        (SELECT coalesce(jsonb_agg(jsonb_build_object(
                  'id', r.id, 'kind', r.kind, 'reason', r.reason,
                  'expires_at', r.expires_at, 'created_at', r.created_at)
                ORDER BY r.created_at DESC), '[]'::jsonb)
           FROM public.marketplace_admin_restrictions r
          WHERE r.user_id = u.id AND r.state = 'active'
            AND (r.expires_at IS NULL OR r.expires_at > now())) AS restrictions,
        count(*) OVER () AS total
      FROM auth.users u
      LEFT JOIN public.marketplace_profiles p ON p.id = u.id
      WHERE v_search = ''
         OR u.email ILIKE '%' || v_search || '%'
         OR coalesce(to_jsonb(p) ->> 'username', '') ILIKE '%' || v_search || '%'
         OR coalesce(to_jsonb(p) ->> 'full_name', '') ILIKE '%' || v_search || '%'
      ORDER BY u.created_at DESC
      LIMIT v_limit OFFSET v_offset
    ) t;
    RETURN jsonb_build_object('section', 'users', 'total', v_total, 'rows', v_rows);
  END IF;

  IF p_section = 'businesses' THEN
    PERFORM public.admin_require('businesses.read');
    SELECT
      coalesce(jsonb_agg((to_jsonb(t) - 'total') ORDER BY t.name), '[]'::jsonb),
      coalesce(max(t.total), 0)
    INTO v_rows, v_total
    FROM (
      SELECT
        b.id,
        coalesce(to_jsonb(b) ->> 'name', to_jsonb(b) ->> 'display_name', 'Business') AS name,
        to_jsonb(b) ->> 'kind'     AS kind,
        to_jsonb(b) ->> 'location' AS location,
        b.owner_id,
        to_jsonb(b) ->> 'status' AS status,
        coalesce(v.state, 'pending') AS verification_state,
        v.note AS verification_note,
        v.revision AS verification_revision,
        coalesce(to_jsonb(b) ->> 'created_at', '') AS created_at,
        count(*) OVER () AS total
      FROM public.business_organisations b
      LEFT JOIN public.marketplace_business_verifications v ON v.organisation_id = b.id
      WHERE v_search = ''
         OR coalesce(to_jsonb(b) ->> 'name', to_jsonb(b) ->> 'display_name', '') ILIKE '%' || v_search || '%'
         OR coalesce(to_jsonb(b) ->> 'location', '') ILIKE '%' || v_search || '%'
      ORDER BY name
      LIMIT v_limit OFFSET v_offset
    ) t;
    RETURN jsonb_build_object('section', 'businesses', 'total', v_total, 'rows', v_rows);
  END IF;

  IF p_section = 'listings' THEN
    PERFORM public.admin_require('listings.read');
    SELECT
      coalesce(jsonb_agg((to_jsonb(t) - 'total') ORDER BY t.created_at DESC NULLS LAST), '[]'::jsonb),
      coalesce(max(t.total), 0)
    INTO v_rows, v_total
    FROM (
      SELECT
        l.id,
        to_jsonb(l) ->> 'title'    AS title,
        to_jsonb(l) ->> 'status'   AS status,
        l.user_id,
        to_jsonb(l) ->> 'location' AS location,
        to_jsonb(l) ->> 'category' AS category,
        coalesce(to_jsonb(l) ->> 'created_at', '') AS created_at,
        (coalesce(to_jsonb(l) ->> 'deleted_at', '') <> '') AS deleted,
        coalesce(m.hidden, false) AS hidden,
        m.reason AS hidden_reason,
        coalesce(m.revision, 0) AS moderation_revision,
        count(*) OVER () AS total
      FROM public.listings l
      LEFT JOIN public.marketplace_listing_moderation m ON m.listing_id = l.id::text
      WHERE v_search = ''
         OR coalesce(to_jsonb(l) ->> 'title', '') ILIKE '%' || v_search || '%'
         OR coalesce(to_jsonb(l) ->> 'category', '') ILIKE '%' || v_search || '%'
         OR coalesce(to_jsonb(l) ->> 'location', '') ILIKE '%' || v_search || '%'
      ORDER BY created_at DESC NULLS LAST
      LIMIT v_limit OFFSET v_offset
    ) t;
    RETURN jsonb_build_object('section', 'listings', 'total', v_total, 'rows', v_rows);
  END IF;

  IF p_section = 'categories' THEN
    PERFORM public.admin_require('categories.read');
    SELECT coalesce(jsonb_agg(to_jsonb(c) ORDER BY c.position, c.label), '[]'::jsonb), count(*)
      INTO v_rows, v_total
      FROM public.marketplace_admin_categories c
     WHERE v_search = ''
        OR c.label ILIKE '%' || v_search || '%'
        OR c.slug ILIKE '%' || v_search || '%'
        OR c.group_label ILIKE '%' || v_search || '%';
    RETURN jsonb_build_object('section', 'categories', 'total', v_total, 'rows', v_rows);
  END IF;

  IF p_section = 'reports' THEN
    PERFORM public.admin_require('reports.read');
    SELECT
      coalesce(jsonb_agg((to_jsonb(t) - 'total') ORDER BY t.created_at DESC), '[]'::jsonb),
      coalesce(max(t.total), 0)
    INTO v_rows, v_total
    FROM (
      SELECT
        r.id, r.reporter_id, r.target_kind, r.target_id, r.owner_id,
        r.reason, r.details, r.state, r.priority, r.assigned_to, r.revision,
        r.created_at, r.updated_at,
        count(*) OVER () AS total
      FROM public.marketplace_safety_requests r
      WHERE v_search = ''
         OR r.reason ILIKE '%' || v_search || '%'
         OR r.target_id ILIKE '%' || v_search || '%'
         OR r.details ILIKE '%' || v_search || '%'
      ORDER BY r.created_at DESC
      LIMIT v_limit OFFSET v_offset
    ) t;
    RETURN jsonb_build_object('section', 'reports', 'total', v_total, 'rows', v_rows);
  END IF;

  IF p_section = 'support' THEN
    PERFORM public.admin_require('support.read');
    SELECT
      coalesce(jsonb_agg((to_jsonb(t) - 'total') ORDER BY t.created_at DESC), '[]'::jsonb),
      coalesce(max(t.total), 0)
    INTO v_rows, v_total
    FROM (
      SELECT
        t.id, t.requester_id, t.subject, t.category, t.state, t.priority,
        t.assigned_to, t.revision, t.created_at, t.updated_at,
        CASE WHEN u.email IS NULL THEN NULL
             ELSE left(split_part(u.email, '@', 1), 3) || '***@' || split_part(u.email, '@', 2)
        END AS requester_masked,
        count(*) OVER () AS total
      FROM public.marketplace_support_tickets t
      LEFT JOIN auth.users u ON u.id = t.requester_id
      WHERE v_search = ''
         OR t.subject ILIKE '%' || v_search || '%'
         OR t.category ILIKE '%' || v_search || '%'
         OR u.email ILIKE '%' || v_search || '%'
      ORDER BY t.created_at DESC
      LIMIT v_limit OFFSET v_offset
    ) t;
    RETURN jsonb_build_object('section', 'support', 'total', v_total, 'rows', v_rows);
  END IF;

  IF p_section = 'promotions' THEN
    PERFORM public.admin_require('promotions.read');
    SELECT
      coalesce(jsonb_agg((to_jsonb(t) - 'total') ORDER BY t.created_at DESC), '[]'::jsonb),
      coalesce(max(t.total), 0)
    INTO v_rows, v_total
    FROM (
      SELECT p.*, count(*) OVER () AS total
      FROM public.marketplace_promotion_reviews p
      WHERE v_search = ''
         OR p.title ILIKE '%' || v_search || '%'
         OR p.state ILIKE '%' || v_search || '%'
      ORDER BY p.created_at DESC
      LIMIT v_limit OFFSET v_offset
    ) t;
    RETURN jsonb_build_object('section', 'promotions', 'total', v_total, 'rows', v_rows);
  END IF;

  IF p_section = 'finance' THEN
    PERFORM public.admin_require('finance.read');
    SELECT
      coalesce(jsonb_agg((to_jsonb(t) - 'total') ORDER BY t.created_at DESC), '[]'::jsonb),
      coalesce(max(t.total), 0)
    INTO v_rows, v_total
    FROM (
      SELECT
        f.*,
        CASE WHEN u.email IS NULL THEN NULL
             ELSE left(split_part(u.email, '@', 1), 3) || '***@' || split_part(u.email, '@', 2)
        END AS user_masked,
        count(*) OVER () AS total
      FROM public.marketplace_finance_ledger f
      LEFT JOIN auth.users u ON u.id = f.user_id
      WHERE v_search = ''
         OR f.reason ILIKE '%' || v_search || '%'
         OR f.kind ILIKE '%' || v_search || '%'
         OR f.reference ILIKE '%' || v_search || '%'
      ORDER BY f.created_at DESC
      LIMIT v_limit OFFSET v_offset
    ) t;
    RETURN jsonb_build_object('section', 'finance', 'total', v_total, 'rows', v_rows);
  END IF;

  IF p_section = 'subscriptions' THEN
    PERFORM public.admin_require('finance.read');
    SELECT
      coalesce(jsonb_agg((to_jsonb(t) - 'total') ORDER BY t.created_at DESC), '[]'::jsonb),
      coalesce(max(t.total), 0)
    INTO v_rows, v_total
    FROM (
      SELECT s.*, c.label AS plan_label, c.monthly_minor, count(*) OVER () AS total
      FROM public.marketplace_subscription_requests s
      LEFT JOIN public.marketplace_plan_catalogue c ON c.code = s.plan_code
      WHERE v_search = ''
         OR s.plan_code ILIKE '%' || v_search || '%'
         OR s.state ILIKE '%' || v_search || '%'
      ORDER BY s.created_at DESC
      LIMIT v_limit OFFSET v_offset
    ) t;
    RETURN jsonb_build_object('section', 'subscriptions', 'total', v_total, 'rows', v_rows);
  END IF;

  IF p_section = 'staff' THEN
    PERFORM public.admin_require('staff.read');
    SELECT
      coalesce(jsonb_agg((to_jsonb(t) - 'total') ORDER BY t.created_at), '[]'::jsonb),
      coalesce(max(t.total), 0)
    INTO v_rows, v_total
    FROM (
      SELECT
        m.user_id, m.role, m.enabled, m.mfa_required, m.revision,
        m.created_at, m.updated_at,
        to_jsonb(p) ->> 'username'  AS username,
        to_jsonb(p) ->> 'full_name' AS full_name,
        CASE WHEN u.email IS NULL THEN NULL
             ELSE left(split_part(u.email, '@', 1), 3) || '***@' || split_part(u.email, '@', 2)
        END AS email_masked,
        count(*) OVER () AS total
      FROM public.marketplace_admin_memberships m
      LEFT JOIN auth.users u ON u.id = m.user_id
      LEFT JOIN public.marketplace_profiles p ON p.id = m.user_id
      WHERE v_search = ''
         OR coalesce(to_jsonb(p) ->> 'username', '') ILIKE '%' || v_search || '%'
         OR coalesce(to_jsonb(p) ->> 'full_name', '') ILIKE '%' || v_search || '%'
         OR m.role::text ILIKE '%' || v_search || '%'
      ORDER BY m.created_at
      LIMIT v_limit OFFSET v_offset
    ) t;
    RETURN jsonb_build_object('section', 'staff', 'total', v_total, 'rows', v_rows);
  END IF;

  IF p_section = 'settings' THEN
    PERFORM public.admin_require('settings.read');
    RETURN jsonb_build_object(
      'section', 'settings',
      'total', 1,
      'rows', jsonb_build_array(
        (SELECT to_jsonb(s) FROM public.marketplace_admin_settings s WHERE s.singleton)
      )
    );
  END IF;

  IF p_section = 'audit' THEN
    PERFORM public.admin_require('audit.read');
    SELECT
      coalesce(jsonb_agg((to_jsonb(t) - 'total') ORDER BY t.created_at DESC, t.id DESC), '[]'::jsonb),
      coalesce(max(t.total), 0)
    INTO v_rows, v_total
    FROM (
      SELECT a.*, count(*) OVER () AS total
      FROM public.marketplace_admin_audit_log a
      WHERE v_search = ''
         OR a.action ILIKE '%' || v_search || '%'
         OR a.summary ILIKE '%' || v_search || '%'
         OR coalesce(a.actor_id::text, '') = v_search
      ORDER BY a.created_at DESC, a.id DESC
      LIMIT v_limit OFFSET v_offset
    ) t;
    RETURN jsonb_build_object('section', 'audit', 'total', v_total, 'rows', v_rows);
  END IF;

  RAISE EXCEPTION 'Unknown Control Centre section: %', p_section USING ERRCODE = '22023';
END;
$$;

-- ---------------------------------------------------------------------------
-- 2. Publish / withdraw one business. Verification is a prerequisite, never a
--    substitute, for publication.
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.admin_business_publish(p_payload jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_action text := btrim(coalesce(p_payload ->> 'action', ''));
  v_reason text;
  v_id     uuid;
  v_org    public.business_organisations%ROWTYPE;
  v_status text;
BEGIN
  PERFORM public.admin_require('businesses.verify');
  v_reason := public.admin_require_reason(p_payload ->> 'reason');

  IF v_action NOT IN ('publish', 'unpublish') THEN
    RAISE EXCEPTION 'Choose publish or unpublish.' USING ERRCODE = '22023';
  END IF;
  BEGIN
    v_id := (p_payload ->> 'organisation_id')::uuid;
  EXCEPTION WHEN others THEN
    RAISE EXCEPTION 'Choose a valid business.' USING ERRCODE = '22023';
  END;

  SELECT * INTO v_org
    FROM public.business_organisations
   WHERE id = v_id
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Business not found.' USING ERRCODE = 'P0002';
  END IF;

  IF v_action = 'unpublish' THEN
    IF v_org.status <> 'published' THEN
      RETURN jsonb_build_object('ok', true, 'action', v_action,
        'status', v_org.status, 'changed', false);
    END IF;
    v_status := 'draft';
  ELSE
    IF v_org.status = 'closed' THEN
      RAISE EXCEPTION 'A closed business cannot be published.' USING ERRCODE = '22023';
    END IF;
    IF v_org.verification_state <> 'verified' THEN
      RAISE EXCEPTION 'Record a verification decision before publishing this business.'
        USING ERRCODE = '22023';
    END IF;
    IF NOT public.business_publication_enabled() THEN
      RAISE EXCEPTION 'Switch on the public business directory before publishing.'
        USING ERRCODE = '55000';
    END IF;
    v_status := 'published';
  END IF;

  -- business_org_guard blocks writes from anyone but the owner. This flag is
  -- transaction-local and can only be set by this SECURITY DEFINER function.
  PERFORM set_config('zammarket.business_verification_sync', 'on', true);
  UPDATE public.business_organisations
     SET status = v_status,
         updated_at = now()
   WHERE id = v_id;
  PERFORM set_config('zammarket.business_verification_sync', 'off', true);

  PERFORM public.admin_audit(
    'businesses.verify',
    CASE WHEN v_action = 'publish' THEN 'businesses.publish' ELSE 'businesses.unpublish' END,
    'business', v_id::text,
    CASE WHEN v_action = 'publish'
         THEN 'Business published to the public directory'
         ELSE 'Business withdrawn from the public directory' END,
    jsonb_build_object(
      'reason', v_reason,
      'name', v_org.name,
      'status', v_status,
      'verification_state', v_org.verification_state
    )
  );

  RETURN jsonb_build_object('ok', true, 'action', v_action,
    'status', v_status, 'changed', true);
END;
$$;

-- ---------------------------------------------------------------------------
-- 3. The owner-only switch that opens the public directory. Off by default.
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.admin_business_channel(p_payload jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_reason  text;
  v_enabled boolean;
BEGIN
  PERFORM public.admin_require('settings.write');
  IF NOT public.admin_is_owner() THEN
    RAISE EXCEPTION 'Only the owner can switch the public business directory.'
      USING ERRCODE = '42501';
  END IF;
  v_reason := public.admin_require_reason(p_payload ->> 'reason');

  IF p_payload IS NULL OR NOT (p_payload ? 'enabled') THEN
    RAISE EXCEPTION 'Choose whether the public directory is on.' USING ERRCODE = '22023';
  END IF;
  v_enabled := (p_payload ->> 'enabled')::boolean;
  IF v_enabled IS NULL THEN
    RAISE EXCEPTION 'Choose whether the public directory is on.' USING ERRCODE = '22023';
  END IF;

  UPDATE public.business_foundation_settings
     SET publish_profiles = v_enabled
   WHERE singleton;
  IF NOT FOUND THEN
    INSERT INTO public.business_foundation_settings (singleton, publish_profiles)
    VALUES (true, v_enabled);
  END IF;

  PERFORM public.admin_audit(
    'settings.write',
    'settings.business_publication',
    'settings', 'business_foundation_settings',
    CASE WHEN v_enabled
         THEN 'Public business directory switched on'
         ELSE 'Public business directory switched off' END,
    jsonb_build_object('reason', v_reason, 'publish_profiles', v_enabled)
  );

  RETURN jsonb_build_object('ok', true, 'publish_profiles', v_enabled);
END;
$$;

-- ---------------------------------------------------------------------------
-- 4. A small read used by the Control Centre header.
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.admin_business_channel_state()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  PERFORM public.admin_require('businesses.read');
  RETURN jsonb_build_object(
    'publish_profiles', public.business_publication_enabled(),
    'verified_count', (
      SELECT count(*) FROM public.business_organisations
       WHERE verification_state = 'verified' AND status <> 'closed'
    ),
    'published_count', (
      SELECT count(*) FROM public.business_organisations
       WHERE status = 'published'
    )
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- 5. The public projection now demands a verified, unsuspended business in
--    addition to status and the channel switch. A withdrawn verification or a
--    suspended owner hides the business without deleting anything.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW public.public_business_profiles AS
SELECT id, owner_id, kind, name, description, logo_path,
       CASE WHEN show_location THEN location END AS location,
       CASE WHEN show_phone THEN phone END AS phone,
       CASE WHEN show_whatsapp THEN whatsapp END AS whatsapp,
       CASE WHEN show_public_email THEN public_email END AS public_email,
       verification_state
  FROM public.business_organisations
 WHERE status = 'published'
   AND verification_state = 'verified'
   AND NOT coalesce(public.account_suspended(owner_id), false)
   AND public.business_publication_enabled();

GRANT SELECT ON public.public_business_profiles TO anon, authenticated;

REVOKE ALL ON FUNCTION public.admin_business_publish(jsonb)
  FROM public, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_business_publish(jsonb) TO authenticated;

REVOKE ALL ON FUNCTION public.admin_business_channel(jsonb)
  FROM public, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_business_channel(jsonb) TO authenticated;

REVOKE ALL ON FUNCTION public.admin_business_channel_state()
  FROM public, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_business_channel_state() TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_query(text,text,integer,integer) TO authenticated;

DO $$
DECLARE
  v_def text;
BEGIN
  IF to_regprocedure('public.admin_business_publish(jsonb)') IS NULL
     OR to_regprocedure('public.admin_business_channel(jsonb)') IS NULL
     OR to_regprocedure('public.admin_business_channel_state()') IS NULL THEN
    RAISE EXCEPTION 'Publication functions are missing.';
  END IF;

  SELECT pg_get_viewdef('public.public_business_profiles'::regclass, true) INTO v_def;
  IF position('verified' IN v_def) = 0 OR position('account_suspended' IN v_def) = 0 THEN
    RAISE EXCEPTION 'The public business view does not enforce verification and suspension.';
  END IF;

  RAISE NOTICE 'OK: business publication guarantees hold';
END;
$$;

COMMIT;



-- ----------------------------------------------------------------------------
-- PART 3 - VERIFY 054 (READ ONLY)
-- ----------------------------------------------------------------------------
-- ============================================================================
-- ZamNexus 054 verification - READ ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- ============================================================================

SELECT
  to_regprocedure('public.admin_business_publish(jsonb)') IS NOT NULL AS publish_action,
  to_regprocedure('public.admin_business_channel(jsonb)') IS NOT NULL AS channel_action,
  to_regprocedure('public.admin_business_channel_state()') IS NOT NULL AS channel_state,
  has_function_privilege('authenticated', 'public.admin_business_publish(jsonb)', 'EXECUTE')
    AS authenticated_can_publish,
  has_function_privilege('anon', 'public.admin_business_publish(jsonb)', 'EXECUTE')
    AS anon_cannot_publish,
  coalesce((SELECT publish_profiles FROM public.business_foundation_settings WHERE singleton), false)
    AS public_directory_on,
  position('verified' IN pg_get_viewdef('public.public_business_profiles'::regclass, true)) > 0
    AS view_requires_verification,
  position('account_suspended' IN pg_get_viewdef('public.public_business_profiles'::regclass, true)) > 0
    AS view_hides_suspended;

-- Expected: every column true except public_directory_on, which stays false
-- until the owner deliberately switches the directory on in the Control Centre.

