-- ============================================================================
-- ZamNexus 054 + 055 + 056 - ONE-PASTE STAGING BUNDLE
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- Never run this against production tznbkieczyxwpyhpxeui.
-- ============================================================================
-- Use this after 052 and 053 are applied.
-- Contains, in order:
--   1. 054 business publication, with preflight and verification
--   2. 055 community modules, with preflight and verification
--   3. 056 message receipts and alert muting, with preflight and verification
-- 
-- Paste the whole file into the staging Supabase SQL Editor and run once.
-- Expected final notice: "OK: message receipt and alert guarantees hold".
-- Nothing becomes public automatically: the business directory stays off and
-- module listings stay private until their owner publishes them.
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



-- ----------------------------------------------------------------------------
-- PART 4 - PREFLIGHT 055 (READ ONLY)
-- ----------------------------------------------------------------------------
-- ============================================================================
-- ZamNexus 055 preflight - READ ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- ============================================================================
-- Run before 055. It changes nothing.
-- ============================================================================

SELECT
  to_regclass('public.marketplace_notifications') IS NOT NULL AS notifications_ready,
  to_regprocedure('public.marketplace_notify(uuid,text,text,text,text,text,text,text)') IS NOT NULL
    AS notification_fanout,
  to_regprocedure('public.account_restricted(uuid)') IS NOT NULL AS restriction_helper,
  to_regprocedure('public.account_suspended(uuid)') IS NOT NULL AS suspension_helper,
  to_regprocedure('public.marketplace_complete_member()') IS NOT NULL AS member_helper,
  to_regclass('public.community_entries') IS NULL AS modules_not_applied,
  to_regprocedure('public.stage3_capabilities()') IS NULL AS capability_not_applied,
  EXISTS (SELECT 1 FROM storage.buckets WHERE id = 'marketplace-media') AS media_bucket_exists,
  (SELECT count(*) FROM storage.buckets) AS storage_buckets,
  current_user NOT IN ('anon', 'authenticated') AS privileged_operator;

-- Expected: notifications_ready, notification_fanout, restriction_helper,
-- suspension_helper, member_helper true; modules_not_applied and
-- capability_not_applied true; privileged_operator true.
-- media_bucket_exists may be false; 055 creates the private bucket.



-- ----------------------------------------------------------------------------
-- PART 5 - APPLY 055
-- ----------------------------------------------------------------------------
set zammarket.community_055_approved = 'yes';

-- ============================================================================
-- ZamNexus 055 community modules - events, jobs, services, learning
-- STAGING ONLY. DO NOT RUN AGAINST PRODUCTION.
-- ============================================================================
-- The app already renders Events, Jobs, Services and Learning, but their
-- tables never reached staging: every one of those pages showed "Not open yet".
-- This migration installs the module store the app expects, under the same
-- guarantees as the rest of the marketplace:
--
--   1. A signed-in member with a complete, verified profile can post a module
--      listing. Drafts are private; published listings are public.
--   2. A restricted or suspended account cannot post, reply or send an
--      enquiry. Nothing already published is deleted; the owner can still
--      close their own listing.
--   3. Enquiries are private between sender and recipient. Each side sees only
--      its own thread.
--   4. Enquiries and replies raise a normal in-app notification through the
--      existing notification fan-out, so nothing depends on email.
--   5. Photos stay in a private bucket; only the owner and readers of a
--      published listing can obtain them.
--
-- Run order:
--   1. 047 -> owner bootstrap -> 048 -> 049 -> 050 -> 051 (already applied)
--   2. 052 -> 053 (already applied). 054 is independent and may run before or
--      after this file.
--   3. This file, in one session after:
--        set zammarket.community_055_approved = 'yes';
--   4. 055_community_modules_VERIFY_READ_ONLY.sql
--
-- This migration is additive. It drops no table, deletes no row and changes no
-- existing policy. It does not enable payments or advertising.
-- ============================================================================

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $$
BEGIN
  IF to_regclass('public.marketplace_notifications') IS NULL
     OR to_regprocedure('public.marketplace_notify(uuid,text,text,text,text,text,text,text)') IS NULL THEN
    RAISE EXCEPTION 'Run 053 first: the notification fan-out is missing.';
  END IF;
  IF to_regprocedure('public.account_restricted(uuid)') IS NULL
     OR to_regprocedure('public.account_suspended(uuid)') IS NULL THEN
    RAISE EXCEPTION 'Run 052 first: the account-state helpers are missing.';
  END IF;
  IF to_regprocedure('public.marketplace_complete_member()') IS NULL THEN
    RAISE EXCEPTION 'Run 009/010 first: the member-completeness helper is missing.';
  END IF;
  IF to_regclass('storage.objects') IS NULL OR to_regclass('storage.buckets') IS NULL THEN
    RAISE EXCEPTION 'The storage schema is missing.';
  END IF;
  IF coalesce(current_setting('zammarket.community_055_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION
      'Explicit approval missing. Run: set zammarket.community_055_approved = ''yes'';';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This migration must be run by a privileged database operator.';
  END IF;
  IF to_regclass('public.community_entries') IS NOT NULL THEN
    RAISE EXCEPTION '055 already applied (community_entries exists). Use the verification script.';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 1. Module listings: events, jobs, services, learning
-- ---------------------------------------------------------------------------
CREATE TABLE public.community_entries (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id    uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id),
  kind        text NOT NULL CHECK (kind IN ('event', 'job', 'service', 'learning')),
  title       text NOT NULL CHECK (length(trim(title)) BETWEEN 3 AND 200),
  description text NOT NULL CHECK (length(trim(description)) BETWEEN 10 AND 6000),
  location    text NOT NULL CHECK (length(trim(location)) BETWEEN 2 AND 200),
  category    text NOT NULL DEFAULT '' CHECK (length(category) <= 100),
  organisation text NOT NULL DEFAULT '' CHECK (length(organisation) <= 120),
  format      text NOT NULL DEFAULT '' CHECK (length(format) <= 80),
  price       numeric CHECK (price >= 0),
  price_unit  text NOT NULL DEFAULT 'ZMW' CHECK (length(price_unit) <= 40),
  starts_at   timestamptz,
  ends_at     timestamptz,
  deadline    date,
  extra       text NOT NULL DEFAULT '' CHECK (length(extra) <= 3000),
  media_paths text[] NOT NULL DEFAULT '{}' CHECK (cardinality(media_paths) <= 5),
  status      text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'published', 'closed')),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now(),
  CHECK (ends_at IS NULL OR (starts_at IS NOT NULL AND ends_at >= starts_at)),
  CHECK (kind <> 'event' OR starts_at IS NOT NULL)
);
CREATE INDEX stage3_entries_discovery ON public.community_entries (kind, status, created_at DESC);
CREATE INDEX stage3_entries_owner ON public.community_entries (owner_id);

-- ---------------------------------------------------------------------------
-- 2. Seller storefront record (used by the seller profile screen)
-- ---------------------------------------------------------------------------
CREATE TABLE public.seller_shops (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id    uuid NOT NULL UNIQUE DEFAULT auth.uid() REFERENCES auth.users(id),
  slug        text NOT NULL UNIQUE CHECK (slug ~ '^[a-z0-9][a-z0-9-]{2,59}$'),
  name        text NOT NULL CHECK (length(trim(name)) BETWEEN 3 AND 80),
  description text NOT NULL CHECK (length(trim(description)) BETWEEN 10 AND 3000),
  location    text NOT NULL CHECK (length(trim(location)) BETWEEN 2 AND 200),
  hours       text NOT NULL DEFAULT '' CHECK (length(hours) <= 500),
  policies    text NOT NULL DEFAULT '' CHECK (length(policies) <= 2000),
  media_paths text[] NOT NULL DEFAULT '{}' CHECK (cardinality(media_paths) <= 1),
  status      text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'published', 'closed')),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- 3. Content guard: identity, completeness, restriction, media ownership
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.stage3_content_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  path   text;
BEGIN
  IF caller IS NULL OR NOT public.marketplace_complete_member() THEN
    RAISE EXCEPTION 'Complete your verified profile first';
  END IF;
  IF new.owner_id IS DISTINCT FROM caller THEN
    RAISE EXCEPTION 'Owner mismatch';
  END IF;
  IF coalesce(public.account_restricted(caller), false) AND (tg_op = 'INSERT' OR new.status <> 'closed') THEN
    RAISE EXCEPTION 'Your account is restricted. Open Safety to review the reason or appeal.';
  END IF;

  IF tg_op = 'UPDATE' THEN
    IF old.owner_id IS DISTINCT FROM caller
       OR new.id IS DISTINCT FROM old.id
       OR new.owner_id IS DISTINCT FROM old.owner_id THEN
      RAISE EXCEPTION 'Ownership is immutable';
    END IF;
    new.created_at := old.created_at;
  END IF;

  FOREACH path IN ARRAY new.media_paths LOOP
    IF path NOT LIKE caller::text || '/%'
       OR position('..' IN path) > 0
       OR NOT EXISTS (
         SELECT 1 FROM storage.objects
          WHERE bucket_id = 'marketplace-media' AND name = path
       ) THEN
      RAISE EXCEPTION 'Invalid media ownership';
    END IF;
  END LOOP;

  new.updated_at := now();
  RETURN new;
END;
$$;

REVOKE ALL ON FUNCTION public.stage3_content_guard() FROM public, anon, authenticated;
CREATE TRIGGER stage3_entry_guard
  BEFORE INSERT OR UPDATE ON public.community_entries
  FOR EACH ROW EXECUTE FUNCTION public.stage3_content_guard();
CREATE TRIGGER stage3_shop_guard
  BEFORE INSERT OR UPDATE ON public.seller_shops
  FOR EACH ROW EXECUTE FUNCTION public.stage3_content_guard();

-- ---------------------------------------------------------------------------
-- 4. Row-level security and column grants
-- ---------------------------------------------------------------------------
ALTER TABLE public.community_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.seller_shops ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.community_entries, public.seller_shops FROM public, anon, authenticated;
GRANT SELECT ON public.community_entries, public.seller_shops TO anon, authenticated;
GRANT INSERT (
  owner_id, kind, title, description, location, category, organisation, format,
  price, price_unit, starts_at, ends_at, deadline, extra, media_paths, status
) ON public.community_entries TO authenticated;
GRANT UPDATE (
  title, description, location, category, organisation, format, price,
  price_unit, starts_at, ends_at, deadline, extra, media_paths, status
) ON public.community_entries TO authenticated;
GRANT INSERT (
  owner_id, slug, name, description, location, hours, policies, media_paths, status
) ON public.seller_shops TO authenticated;
GRANT UPDATE (
  slug, name, description, location, hours, policies, media_paths, status
) ON public.seller_shops TO authenticated;

CREATE POLICY stage3_entry_read ON public.community_entries
  FOR SELECT TO anon, authenticated
  USING (
    (status = 'published' AND NOT coalesce(public.account_suspended(owner_id), false))
    OR owner_id = (SELECT auth.uid())
  );
CREATE POLICY stage3_entry_insert ON public.community_entries
  FOR INSERT TO authenticated
  WITH CHECK (
    owner_id = (SELECT auth.uid())
    AND public.marketplace_complete_member()
  );
CREATE POLICY stage3_entry_update ON public.community_entries
  FOR UPDATE TO authenticated
  USING (owner_id = (SELECT auth.uid()) AND public.marketplace_complete_member())
  WITH CHECK (owner_id = (SELECT auth.uid()));

CREATE POLICY stage3_shop_read ON public.seller_shops
  FOR SELECT TO anon, authenticated
  USING (
    (status = 'published' AND NOT coalesce(public.account_suspended(owner_id), false))
    OR owner_id = (SELECT auth.uid())
  );
CREATE POLICY stage3_shop_insert ON public.seller_shops
  FOR INSERT TO authenticated
  WITH CHECK (
    owner_id = (SELECT auth.uid())
    AND public.marketplace_complete_member()
  );
CREATE POLICY stage3_shop_update ON public.seller_shops
  FOR UPDATE TO authenticated
  USING (owner_id = (SELECT auth.uid()) AND public.marketplace_complete_member())
  WITH CHECK (owner_id = (SELECT auth.uid()));

-- ---------------------------------------------------------------------------
-- 5. Private enquiries between a member and a listing owner
-- ---------------------------------------------------------------------------
CREATE TABLE public.module_enquiries (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  entry_id     uuid NOT NULL REFERENCES public.community_entries(id),
  sender_id    uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id),
  recipient_id uuid NOT NULL REFERENCES auth.users(id),
  body         text NOT NULL CHECK (length(trim(body)) BETWEEN 1 AND 4000),
  reply        text NOT NULL DEFAULT '' CHECK (length(reply) <= 4000),
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now(),
  CHECK (sender_id <> recipient_id)
);
CREATE INDEX stage3_enquiries_recipient ON public.module_enquiries (recipient_id, created_at DESC);
CREATE INDEX stage3_enquiries_sender ON public.module_enquiries (sender_id, created_at DESC);

CREATE FUNCTION public.stage3_enquiry_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  item   public.community_entries;
BEGIN
  IF caller IS NULL OR NOT public.marketplace_complete_member() THEN
    RAISE EXCEPTION 'Complete your verified profile first';
  END IF;
  IF coalesce(public.account_restricted(caller), false) THEN
    RAISE EXCEPTION 'Your account is restricted. Open Safety to review the reason or appeal.';
  END IF;

  IF tg_op = 'INSERT' THEN
    IF new.sender_id IS DISTINCT FROM caller THEN
      RAISE EXCEPTION 'Sender mismatch';
    END IF;
    SELECT * INTO item
      FROM public.community_entries
     WHERE id = new.entry_id AND status = 'published';
    IF item.id IS NULL OR item.owner_id = caller THEN
      RAISE EXCEPTION 'Enquiry not available';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('stage3-enquiry:' || caller::text, 0));
    IF (SELECT count(*) FROM public.module_enquiries
         WHERE sender_id = caller AND created_at > now() - interval '1 minute') >= 5 THEN
      RAISE EXCEPTION 'Please wait before sending another enquiry';
    END IF;
    new.sender_id := caller;
    new.recipient_id := item.owner_id;
    new.reply := '';
  ELSE
    IF old.recipient_id <> caller
       OR new.entry_id IS DISTINCT FROM old.entry_id
       OR new.sender_id IS DISTINCT FROM old.sender_id
       OR new.recipient_id IS DISTINCT FROM old.recipient_id
       OR new.body IS DISTINCT FROM old.body
       OR new.id IS DISTINCT FROM old.id THEN
      RAISE EXCEPTION 'Enquiry identity is immutable';
    END IF;
    new.created_at := old.created_at;
  END IF;

  new.updated_at := now();
  RETURN new;
END;
$$;
REVOKE ALL ON FUNCTION public.stage3_enquiry_guard() FROM public, anon, authenticated;
CREATE TRIGGER stage3_enquiry_guard
  BEFORE INSERT OR UPDATE ON public.module_enquiries
  FOR EACH ROW EXECUTE FUNCTION public.stage3_enquiry_guard();

CREATE FUNCTION public.stage3_notify_enquiry()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  entry_title text;
BEGIN
  SELECT title INTO entry_title FROM public.community_entries WHERE id = new.entry_id;
  IF tg_op = 'INSERT' THEN
    PERFORM public.marketplace_notify(
      new.recipient_id,
      'New enquiry received',
      'Someone asked about "' || coalesce(entry_title, 'your listing')
        || '". Open Enquiries to read it and reply.',
      'enquiries', 'Enquiries', 'module_entry', new.entry_id::text,
      'enquiry:' || new.id::text
    );
  ELSIF new.reply IS DISTINCT FROM old.reply AND length(trim(new.reply)) > 0 THEN
    PERFORM public.marketplace_notify(
      new.sender_id,
      'You received a reply',
      'The owner replied about "' || coalesce(entry_title, 'a listing')
        || '". Open Enquiries to read it.',
      'enquiries', 'Enquiries', 'module_entry', new.entry_id::text,
      'enquiry-reply:' || new.id::text || ':' || length(new.reply)::text
    );
  END IF;
  RETURN new;
END;
$$;
REVOKE ALL ON FUNCTION public.stage3_notify_enquiry() FROM public, anon, authenticated;
CREATE TRIGGER stage3_notify_enquiry
  AFTER INSERT OR UPDATE ON public.module_enquiries
  FOR EACH ROW EXECUTE FUNCTION public.stage3_notify_enquiry();

ALTER TABLE public.module_enquiries ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.module_enquiries FROM public, anon, authenticated;
GRANT SELECT ON public.module_enquiries TO authenticated;
GRANT INSERT (sender_id, entry_id, body) ON public.module_enquiries TO authenticated;
GRANT UPDATE (reply) ON public.module_enquiries TO authenticated;

CREATE POLICY stage3_enquiry_read ON public.module_enquiries
  FOR SELECT TO authenticated
  USING ((SELECT auth.uid()) IN (sender_id, recipient_id));
CREATE POLICY stage3_enquiry_send ON public.module_enquiries
  FOR INSERT TO authenticated
  WITH CHECK (
    sender_id = (SELECT auth.uid())
    AND public.marketplace_complete_member()
  );
CREATE POLICY stage3_enquiry_reply ON public.module_enquiries
  FOR UPDATE TO authenticated
  USING (
    recipient_id = (SELECT auth.uid())
    AND public.marketplace_complete_member()
  )
  WITH CHECK (recipient_id = (SELECT auth.uid()));

-- ---------------------------------------------------------------------------
-- 6. Private module photos
-- ---------------------------------------------------------------------------
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'marketplace-media', 'marketplace-media', false, 5242880,
  ARRAY['image/jpeg', 'image/png', 'image/webp']
)
ON CONFLICT (id) DO NOTHING;

CREATE FUNCTION public.stage3_media_visible(p_path text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.community_entries e
     WHERE p_path = ANY (e.media_paths) AND e.status = 'published'
  ) OR EXISTS (
    SELECT 1 FROM public.seller_shops s
     WHERE p_path = ANY (s.media_paths) AND s.status = 'published'
  )
$$;
REVOKE ALL ON FUNCTION public.stage3_media_visible(text) FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.stage3_media_visible(text) TO anon, authenticated;

CREATE POLICY stage3_media_read ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (
    bucket_id = 'marketplace-media'
    AND (
      (storage.foldername(name))[1] = (SELECT auth.uid())::text
      OR public.stage3_media_visible(name)
    )
  );
CREATE POLICY stage3_media_read_guard ON storage.objects AS RESTRICTIVE
  FOR SELECT TO anon, authenticated
  USING (
    bucket_id <> 'marketplace-media'
    OR (storage.foldername(name))[1] = (SELECT auth.uid())::text
    OR public.stage3_media_visible(name)
  );
CREATE POLICY stage3_media_insert ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'marketplace-media'
    AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
    AND public.marketplace_complete_member()
  );
CREATE POLICY stage3_media_insert_guard ON storage.objects AS RESTRICTIVE
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id <> 'marketplace-media'
    OR (
      (storage.foldername(name))[1] = (SELECT auth.uid())::text
      AND name NOT LIKE '%..%'
      AND public.marketplace_complete_member()
    )
  );
CREATE POLICY stage3_media_no_overwrite ON storage.objects AS RESTRICTIVE
  FOR UPDATE TO authenticated
  USING (bucket_id <> 'marketplace-media')
  WITH CHECK (bucket_id <> 'marketplace-media');
CREATE POLICY stage3_media_no_delete ON storage.objects AS RESTRICTIVE
  FOR DELETE TO authenticated
  USING (bucket_id <> 'marketplace-media');

-- ---------------------------------------------------------------------------
-- 7. Capability probe used by the app
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.stage3_capabilities()
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT jsonb_build_object(
    'version', 2,
    'private_media', true,
    'modules', true,
    'storefronts', true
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
         AND relname IN ('community_entries', 'seller_shops', 'module_enquiries')
         AND relrowsecurity) <> 3 THEN
    RAISE EXCEPTION 'Module tables must exist with row-level security enabled.';
  END IF;

  IF (SELECT count(*) FROM pg_policies
       WHERE schemaname = 'public'
         AND tablename IN ('community_entries', 'seller_shops', 'module_enquiries')) < 9 THEN
    RAISE EXCEPTION 'Module access policies are incomplete.';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM storage.buckets WHERE id = 'marketplace-media' AND NOT public) THEN
    RAISE EXCEPTION 'The private marketplace-media bucket is missing.';
  END IF;

  IF has_table_privilege('anon', 'public.module_enquiries', 'SELECT')
     OR has_table_privilege('anon', 'public.community_entries', 'INSERT') THEN
    RAISE EXCEPTION 'Anonymous users must not read enquiries or write listings.';
  END IF;

  IF NOT has_column_privilege('authenticated', 'public.community_entries', 'title', 'INSERT') THEN
    RAISE EXCEPTION 'Signed-in members must be able to post listings.';
  END IF;

  v_def := public.stage3_capabilities()::text;
  IF position('"version": 2' IN v_def) = 0 OR position('private_media' IN v_def) = 0 THEN
    RAISE EXCEPTION 'The capability probe does not advertise the installed modules.';
  END IF;

  RAISE NOTICE 'OK: community module guarantees hold';
END;
$$;

COMMIT;

-- ============================================================================
-- Rollback (staging only; destroys module listings, enquiries and photos):
--   begin;
--   drop policy if exists stage3_media_no_delete on storage.objects;
--   drop policy if exists stage3_media_no_overwrite on storage.objects;
--   drop policy if exists stage3_media_insert_guard on storage.objects;
--   drop policy if exists stage3_media_insert on storage.objects;
--   drop policy if exists stage3_media_read_guard on storage.objects;
--   drop policy if exists stage3_media_read on storage.objects;
--   drop function if exists public.stage3_media_visible(text);
--   drop function if exists public.stage3_capabilities();
--   drop table if exists public.module_enquiries;
--   drop table if exists public.seller_shops;
--   drop table if exists public.community_entries;
--   delete from storage.buckets where id = 'marketplace-media';
--   commit;
-- ============================================================================



-- ----------------------------------------------------------------------------
-- PART 6 - VERIFY 055 (READ ONLY)
-- ----------------------------------------------------------------------------
-- ============================================================================
-- ZamNexus 055 verification - READ ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- ============================================================================

SELECT
  to_regclass('public.community_entries') IS NOT NULL AS module_listings,
  to_regclass('public.seller_shops') IS NOT NULL AS storefronts,
  to_regclass('public.module_enquiries') IS NOT NULL AS private_enquiries,
  to_regprocedure('public.stage3_capabilities()') IS NOT NULL AS capability_probe,
  (public.stage3_capabilities() ->> 'version')::int = 2 AS capability_version,
  (public.stage3_capabilities() ->> 'private_media')::boolean AS private_media,
  (SELECT count(*) FROM pg_class
    WHERE relnamespace = 'public'::regnamespace
      AND relname IN ('community_entries', 'seller_shops', 'module_enquiries')
      AND relrowsecurity) AS tables_with_rls,
  (SELECT count(*) FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename IN ('community_entries', 'seller_shops', 'module_enquiries')) AS module_policies,
  EXISTS (SELECT 1 FROM storage.buckets WHERE id = 'marketplace-media' AND NOT public) AS private_bucket,
  (SELECT count(*) FROM pg_policies
    WHERE schemaname = 'storage' AND tablename = 'objects'
      AND policyname LIKE 'stage3_media_%') AS media_policies,
  has_table_privilege('anon', 'public.community_entries', 'INSERT') AS anon_can_post,
  has_column_privilege('authenticated', 'public.community_entries', 'title', 'INSERT') AS member_can_post,
  has_table_privilege('anon', 'public.module_enquiries', 'SELECT') AS anon_reads_enquiries,
  position('marketplace_complete_member' IN pg_get_functiondef(
    'public.stage3_content_guard()'::regprocedure)) > 0 AS guard_requires_complete_profile,
  position('account_restricted' IN pg_get_functiondef(
    'public.stage3_content_guard()'::regprocedure)) > 0 AS guard_blocks_restricted,
  position('account_restricted' IN pg_get_functiondef(
    'public.stage3_enquiry_guard()'::regprocedure)) > 0 AS enquiry_guard_blocks_restricted;

-- Expected: module_listings, storefronts, private_enquiries, capability_probe,
-- capability_version, private_media, private_bucket true; tables_with_rls = 3;
-- module_policies >= 9; media_policies = 6; anon_can_post false;
-- member_can_post true; anon_reads_enquiries false;
-- guard_requires_complete_profile, guard_blocks_restricted and
-- enquiry_guard_blocks_restricted true.



-- ----------------------------------------------------------------------------
-- PART 7 - PREFLIGHT 056 (READ ONLY)
-- ----------------------------------------------------------------------------
-- ============================================================================
-- ZamNexus 056 preflight - READ ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- ============================================================================

SELECT
  to_regclass('public.conversations') IS NOT NULL AS conversations,
  to_regclass('public.messages') IS NOT NULL AS messages,
  EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'messages' AND column_name = 'read_at'
  ) AS read_receipt_already_present,
  to_regclass('public.message_notification_settings') IS NULL AS mute_tables_absent,
  to_regprocedure('public.mark_conversation_read(uuid,timestamptz)') IS NULL AS read_function_absent,
  (SELECT count(*) FROM public.messages) AS message_rows,
  current_user NOT IN ('anon', 'authenticated') AS privileged_operator;

-- Expected: conversations, messages, mute_tables_absent, read_function_absent
-- and privileged_operator true; read_receipt_already_present false.



-- ----------------------------------------------------------------------------
-- PART 8 - APPLY 056
-- ----------------------------------------------------------------------------
set zammarket.messages_056_approved = 'yes';

-- ============================================================================
-- ZamNexus 056 message receipts and alert muting
-- STAGING ONLY. DO NOT RUN AGAINST PRODUCTION.
-- ============================================================================
-- The Messages screen already reads message receipts and alert preferences, but
-- those objects never reached staging. Every inbox load therefore logged 404s
-- and the mute switches could not save. This migration installs the missing,
-- additive pieces:
--
--   1. messages.read_at records when the recipient opened a message. Only the
--      recipient can set it, and only through a definer function.
--   2. message_notification_settings lets a participant mute one conversation.
--   3. message_notification_preferences is the master mute for message alerts.
--      Messages are never suppressed; only the alert is.
--   4. updated_at is maintained by trigger on both preference tables.
--
-- Run order:
--   1. 047 -> owner bootstrap -> 048 -> 049 -> 050 -> 051 (already applied)
--   2. 052 -> 053 (already applied). 054/055 are independent.
--   3. This file, in one session after:
--        set zammarket.messages_056_approved = 'yes';
--   4. 056_message_receipts_VERIFY_READ_ONLY.sql
--
-- This migration is additive. It does not alter message bodies, conversation
-- membership, listing data or any existing policy.
-- ============================================================================

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $$
BEGIN
  IF to_regclass('public.conversations') IS NULL OR to_regclass('public.messages') IS NULL THEN
    RAISE EXCEPTION 'Run 009/010 first: the messaging tables are missing.';
  END IF;
  IF coalesce(current_setting('zammarket.messages_056_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION
      'Explicit approval missing. Run: set zammarket.messages_056_approved = ''yes'';';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This migration must be run by a privileged database operator.';
  END IF;
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'messages' AND column_name = 'read_at'
  ) OR to_regclass('public.message_notification_settings') IS NOT NULL THEN
    RAISE EXCEPTION '056 already applied. Use the verification script.';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 1. Read receipt column and unread indexes
-- ---------------------------------------------------------------------------
ALTER TABLE public.messages ADD COLUMN IF NOT EXISTS read_at timestamptz;

CREATE INDEX IF NOT EXISTS messages_unread_by_recipient
  ON public.messages (conversation_id, sender_id, created_at)
  WHERE read_at IS NULL;
CREATE INDEX IF NOT EXISTS messages_unread_recent
  ON public.messages (created_at DESC)
  WHERE read_at IS NULL;

-- ---------------------------------------------------------------------------
-- 2. Mark a thread read as the recipient only
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.mark_conversation_read(
  p_conversation_id uuid,
  p_through timestamptz DEFAULT now()
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := (SELECT auth.uid());
  cutoff timestamptz := least(coalesce(p_through, now()), now());
  changed integer := 0;
BEGIN
  IF caller IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.' USING ERRCODE = '28000';
  END IF;
  IF p_conversation_id IS NULL THEN
    RAISE EXCEPTION 'Conversation is required.' USING ERRCODE = '22023';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.conversations c
     WHERE c.id = p_conversation_id
       AND (c.buyer_id = caller OR c.seller_id = caller)
  ) THEN
    RAISE EXCEPTION 'You are not part of this conversation.' USING ERRCODE = '42501';
  END IF;

  UPDATE public.messages
     SET read_at = now()
   WHERE conversation_id = p_conversation_id
     AND sender_id <> caller
     AND read_at IS NULL
     AND created_at <= cutoff;

  GET DIAGNOSTICS changed = ROW_COUNT;
  RETURN changed;
END;
$$;

REVOKE ALL ON FUNCTION public.mark_conversation_read(uuid, timestamptz) FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.mark_conversation_read(uuid, timestamptz) TO authenticated;

-- ---------------------------------------------------------------------------
-- 3. Per-conversation mute
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.message_notification_settings (
  user_id         uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
  muted           boolean NOT NULL DEFAULT false,
  updated_at      timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, conversation_id)
);

ALTER TABLE public.message_notification_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.message_notification_settings FROM public, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.message_notification_settings TO authenticated;

CREATE POLICY message_notification_owner ON public.message_notification_settings
  FOR ALL TO authenticated
  USING (
    user_id = (SELECT auth.uid())
    AND EXISTS (
      SELECT 1 FROM public.conversations c
       WHERE c.id = conversation_id
         AND (SELECT auth.uid()) IN (c.buyer_id, c.seller_id)
    )
  )
  WITH CHECK (
    user_id = (SELECT auth.uid())
    AND EXISTS (
      SELECT 1 FROM public.conversations c
       WHERE c.id = conversation_id
         AND (SELECT auth.uid()) IN (c.buyer_id, c.seller_id)
    )
  );

-- ---------------------------------------------------------------------------
-- 4. Master mute for message alerts
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.message_notification_preferences (
  user_id    uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  muted      boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.message_notification_preferences ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.message_notification_preferences FROM public, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.message_notification_preferences TO authenticated;

CREATE POLICY message_notification_preference_owner ON public.message_notification_preferences
  FOR ALL TO authenticated
  USING (user_id = (SELECT auth.uid()))
  WITH CHECK (user_id = (SELECT auth.uid()));

-- ---------------------------------------------------------------------------
-- 5. Keep updated_at honest
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.touch_message_notification_row()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.touch_message_notification_row() FROM public, anon, authenticated;

CREATE TRIGGER touch_message_notification_settings
  BEFORE UPDATE ON public.message_notification_settings
  FOR EACH ROW EXECUTE FUNCTION public.touch_message_notification_row();
CREATE TRIGGER touch_message_notification_preferences
  BEFORE UPDATE ON public.message_notification_preferences
  FOR EACH ROW EXECUTE FUNCTION public.touch_message_notification_row();

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'messages' AND column_name = 'read_at'
  ) THEN
    RAISE EXCEPTION 'read_at was not added.';
  END IF;
  IF (SELECT count(*) FROM pg_class
       WHERE relnamespace = 'public'::regnamespace
         AND relname IN ('message_notification_settings', 'message_notification_preferences')
         AND relrowsecurity) <> 2 THEN
    RAISE EXCEPTION 'Message preference tables must exist with RLS enabled.';
  END IF;
  IF has_function_privilege('anon', 'public.mark_conversation_read(uuid,timestamptz)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Anonymous users must not mark messages read.';
  END IF;
  RAISE NOTICE 'OK: message receipt and alert guarantees hold';
END;
$$;

COMMIT;

-- ============================================================================
-- Rollback (staging only; removes receipts and alert preferences, not messages):
--   begin;
--   drop trigger if exists touch_message_notification_preferences on public.message_notification_preferences;
--   drop trigger if exists touch_message_notification_settings on public.message_notification_settings;
--   drop function if exists public.touch_message_notification_row();
--   drop table if exists public.message_notification_preferences;
--   drop table if exists public.message_notification_settings;
--   drop function if exists public.mark_conversation_read(uuid,timestamptz);
--   drop index if exists public.messages_unread_recent;
--   drop index if exists public.messages_unread_by_recipient;
--   alter table public.messages drop column if exists read_at;
--   commit;
-- ============================================================================



-- ----------------------------------------------------------------------------
-- PART 9 - VERIFY 056 (READ ONLY)
-- ----------------------------------------------------------------------------
-- ============================================================================
-- ZamNexus 056 verification - READ ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- ============================================================================

SELECT
  EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'messages' AND column_name = 'read_at'
  ) AS read_receipt_column,
  to_regprocedure('public.mark_conversation_read(uuid,timestamptz)') IS NOT NULL
    AS read_function,
  (SELECT count(*) FROM pg_class
    WHERE relnamespace = 'public'::regnamespace
      AND relname IN ('message_notification_settings', 'message_notification_preferences')
      AND relrowsecurity) AS mute_tables_with_rls,
  (SELECT count(*) FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename IN ('message_notification_settings', 'message_notification_preferences')) AS mute_policies,
  (SELECT count(*) FROM pg_indexes
    WHERE schemaname = 'public' AND tablename = 'messages'
      AND indexname LIKE 'messages_unread%') AS unread_indexes,
  has_function_privilege('anon', 'public.mark_conversation_read(uuid,timestamptz)', 'EXECUTE')
    AS anon_can_mark_read,
  has_function_privilege('authenticated', 'public.mark_conversation_read(uuid,timestamptz)', 'EXECUTE')
    AS member_can_mark_read,
  position('c.buyer_id = caller OR c.seller_id = caller' IN pg_get_functiondef(
    'public.mark_conversation_read(uuid,timestamptz)'::regprocedure)) > 0
    AS participant_check_present;

-- Expected: read_receipt_column, read_function and member_can_mark_read true;
-- mute_tables_with_rls = 2; mute_policies = 2; unread_indexes = 2;
-- anon_can_mark_read false; participant_check_present true.

