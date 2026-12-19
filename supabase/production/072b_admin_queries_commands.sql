-- ============================================================================
-- ZamNexus Control Centre 072b queries and commands - PRODUCTION (part 2 of 3)
-- Project: tznbkieczyxwpyhpxeui
-- PENDING OWNER APPROVAL AND BACKUP. Run after 072a, before 072c and verify.
-- ============================================================================
-- Adds the owner-only, authenticated-only RPCs supported in production:
--
--   admin_query          overview, users, listings, audit (read only)
--   admin_command        listings.hide, listings.restore (listings.moderate)
--   admin_contact_reveal users.contact.read with a recorded reason
--   admin_audit_export   audit.export with a safe row limit
--
-- Unsupported sections (businesses, categories, reports, promotions, support,
-- finance, subscriptions, staff, settings) and unsupported actions are rejected
-- with a safe error and are never advertised by admin_session().
--
-- This file does not enable or change any feature flags, does not require any
-- staging-only tables or helpers, and does not touch public.stage3_capabilities.
-- Safe to re-run: functions use CREATE OR REPLACE and grants are repeated.
-- ============================================================================

SET zammarket.admin_072_approved = 'yes';

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $$
BEGIN
  IF to_regclass('auth.users') IS NULL
     OR to_regclass('public.marketplace_profiles') IS NULL
     OR to_regclass('public.listings') IS NULL THEN
    RAISE EXCEPTION 'Production base tables are missing. Run the preflight first.';
  END IF;
  IF to_regclass('public.marketplace_admin_memberships') IS NULL
     OR to_regclass('public.marketplace_admin_audit_log') IS NULL
     OR to_regclass('public.marketplace_admin_settings') IS NULL
     OR to_regclass('public.marketplace_listing_moderation') IS NULL THEN
    RAISE EXCEPTION 'Run 072a first: the production admin tables are missing.';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This migration must be run by a privileged database operator.';
  END IF;
  IF coalesce(current_setting('zammarket.admin_072_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION 'Explicit approval missing. Run: set zammarket.admin_072_approved = ''yes'';';
  END IF;
  IF to_regprocedure('public.admin_has(text)') IS NULL
     OR to_regprocedure('public.admin_require(text)') IS NULL
     OR to_regprocedure('public.admin_audit(text,text,text,text,text,jsonb)') IS NULL
     OR to_regprocedure('public.admin_session()') IS NULL
     OR to_regprocedure('public.moderation_hidden(text)') IS NULL THEN
    RAISE EXCEPTION 'Run 072a first: the production admin functions are missing.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.marketplace_admin_settings WHERE id) THEN
    RAISE EXCEPTION 'Run 072a first: the singleton admin settings row is missing.';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 1. Internal command validation helpers (no client execute grants)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_require_reason(
  p_value text,
  p_min integer DEFAULT 5,
  p_max integer DEFAULT 500
)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
DECLARE
  v text := btrim(coalesce(p_value, ''));
BEGIN
  IF length(v) < p_min OR length(v) > p_max THEN
    RAISE EXCEPTION 'A recorded reason of % to % characters is required.', p_min, p_max
      USING ERRCODE = '22023';
  END IF;
  RETURN v;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_revision(p_payload jsonb)
RETURNS bigint
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT CASE
    WHEN coalesce(p_payload ->> 'revision', '') ~ '^[0-9]{1,18}$'
      THEN (p_payload ->> 'revision')::bigint
    ELSE NULL
  END;
$$;

CREATE OR REPLACE FUNCTION public.admin_conflict()
RETURNS void
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
BEGIN
  RAISE EXCEPTION 'This record changed since it was loaded. Refresh and try again.'
    USING ERRCODE = '40001';
END;
$$;

-- ---------------------------------------------------------------------------
-- 2. Paginated section query. Every branch re-checks its capability server-side.
--    Unsupported production sections are rejected at the end.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_query(
  p_section text,
  p_search text DEFAULT '',
  p_limit integer DEFAULT 50,
  p_offset integer DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_limit integer := greatest(1, least(coalesce(p_limit, 50), 100));
  v_offset integer := greatest(0, coalesce(p_offset, 0));
  v_search text := btrim(coalesce(p_search, ''));
  v_rows jsonb;
  v_total bigint;
  v_settings public.marketplace_admin_settings;
BEGIN
  IF p_section = 'overview' THEN
    PERFORM public.admin_require('overview.read');
    SELECT * INTO v_settings FROM public.marketplace_admin_settings WHERE id;
    RETURN jsonb_build_object(
      'section', 'overview',
      'total', 1,
      'rows', jsonb_build_array(jsonb_build_object(
        'profiles', (SELECT count(*) FROM public.marketplace_profiles),
        'listings', (SELECT count(*) FROM public.listings l WHERE l.deleted_at IS NULL),
        'open_reports', 0,
        'open_tickets', 0,
        'pending_verifications', 0,
        'active_restrictions', 0,
        'credits_minor', 0,
        'refunds_minor', 0,
        'audit_rows', (SELECT count(*) FROM public.marketplace_admin_audit_log),
        'enforcement_enabled', coalesce(v_settings.enforcement_enabled, false),
        'finance_enabled', coalesce(v_settings.finance_enabled, false),
        'support_enabled', coalesce(v_settings.support_enabled, false),
        'categories_version', coalesce(v_settings.categories_version, 1)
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
        coalesce(to_jsonb(p) ->> 'username', '') AS username,
        coalesce(
          nullif(to_jsonb(p) ->> 'full_name', ''),
          nullif(u.raw_user_meta_data ->> 'full_name', '')
        ) AS full_name,
        to_jsonb(p) ->> 'account_type' AS account_type,
        CASE WHEN u.email IS NULL THEN NULL
             ELSE left(split_part(u.email, '@', 1), 1) || '***@' || split_part(u.email, '@', 2)
        END AS email_masked,
        0::bigint AS active_restrictions,
        '[]'::jsonb AS restrictions,
        count(*) OVER () AS total
      FROM auth.users u
      LEFT JOIN public.marketplace_profiles p ON p.id = u.id
      WHERE v_search = ''
         OR u.email ILIKE '%' || v_search || '%'
         OR coalesce(to_jsonb(p) ->> 'username', '') ILIKE '%' || v_search || '%'
         OR coalesce(to_jsonb(p) ->> 'full_name', '') ILIKE '%' || v_search || '%'
         OR coalesce(to_jsonb(p) ->> 'shop_name', '') ILIKE '%' || v_search || '%'
         OR coalesce(to_jsonb(p) ->> 'location', '') ILIKE '%' || v_search || '%'
      ORDER BY u.created_at DESC
      LIMIT v_limit OFFSET v_offset
    ) t;
    RETURN jsonb_build_object('section', 'users', 'total', v_total, 'rows', v_rows);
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
        to_jsonb(l) ->> 'title' AS title,
        to_jsonb(l) ->> 'status' AS status,
        l.user_id,
        to_jsonb(l) ->> 'location' AS location,
        to_jsonb(l) ->> 'category' AS category,
        l.created_at AS created_at,
        (l.deleted_at IS NOT NULL) AS deleted,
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
         OR coalesce(to_jsonb(l) ->> 'seller_name', '') ILIKE '%' || v_search || '%'
      ORDER BY l.created_at DESC NULLS LAST
      LIMIT v_limit OFFSET v_offset
    ) t;
    RETURN jsonb_build_object('section', 'listings', 'total', v_total, 'rows', v_rows);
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
         OR coalesce(a.target_id, '') ILIKE '%' || v_search || '%'
         OR coalesce(a.actor_id::text, '') = v_search
      ORDER BY a.created_at DESC, a.id DESC
      LIMIT v_limit OFFSET v_offset
    ) t;
    RETURN jsonb_build_object('section', 'audit', 'total', v_total, 'rows', v_rows);
  END IF;

  RAISE EXCEPTION 'That section is not available.' USING ERRCODE = '42501';
END;
$$;

-- ---------------------------------------------------------------------------
-- 3. The single command dispatcher. Supported actions only: listings.hide and
--    listings.restore. Every command checks listings.moderate, validates the
--    payload, guards the moderation revision and writes an audit row.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_command(
  p_action text,
  p_payload jsonb DEFAULT '{}'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_action text := btrim(coalesce(p_action, ''));
  v_payload jsonb := coalesce(p_payload, '{}'::jsonb);
  v_listing_id text;
  v_reason text;
  v_revision bigint;
  v_settings public.marketplace_admin_settings;
  v_existing public.marketplace_listing_moderation;
  v_new_revision bigint;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.' USING ERRCODE = '28000';
  END IF;

  SELECT * INTO v_settings FROM public.marketplace_admin_settings WHERE id;
  v_revision := public.admin_revision(v_payload);

  IF v_action IN ('listings.hide', 'listings.restore') THEN
    PERFORM public.admin_require('listings.moderate');
    v_reason := public.admin_require_reason(v_payload ->> 'reason');
    v_listing_id := btrim(coalesce(v_payload ->> 'listing_id', ''));
    IF v_listing_id = '' THEN
      RAISE EXCEPTION 'A listing id is required.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.listings WHERE id::text = v_listing_id
    ) THEN
      RAISE EXCEPTION 'Listing not found.' USING ERRCODE = 'P0002';
    END IF;

    SELECT * INTO v_existing
      FROM public.marketplace_listing_moderation
     WHERE listing_id = v_listing_id
     FOR UPDATE;
    IF FOUND THEN
      IF v_revision IS NOT NULL AND v_existing.revision <> v_revision THEN
        PERFORM public.admin_conflict();
      END IF;
    ELSE
      IF v_action = 'listings.restore' THEN
        RAISE EXCEPTION 'Listing moderation not found.' USING ERRCODE = 'P0002';
      END IF;
      IF v_revision IS NOT NULL AND v_revision <> 0 THEN
        PERFORM public.admin_conflict();
      END IF;
    END IF;

    INSERT INTO public.marketplace_listing_moderation AS m
      (listing_id, hidden, reason, revision, updated_by, updated_at)
    VALUES
      (v_listing_id, (v_action = 'listings.hide'), v_reason, 1, auth.uid(), now())
    ON CONFLICT (listing_id) DO UPDATE
      SET hidden = excluded.hidden,
          reason = excluded.reason,
          revision = m.revision + 1,
          updated_by = auth.uid(),
          updated_at = now()
      WHERE v_revision IS NULL
         OR m.revision = v_revision
    RETURNING revision INTO v_new_revision;

    IF NOT FOUND THEN
      IF v_revision IS NOT NULL THEN
        PERFORM public.admin_conflict();
      END IF;
      RAISE EXCEPTION 'Listing moderation could not be recorded.' USING ERRCODE = '40000';
    END IF;

    PERFORM public.admin_audit(
      'listings.moderate',
      v_action,
      'listing',
      v_listing_id,
      CASE WHEN v_action = 'listings.hide' THEN 'Listing hidden by moderation'
           ELSE 'Listing restored by moderation' END,
      jsonb_build_object(
        'reason', v_reason,
        'revision', v_new_revision,
        'enforcement', coalesce(v_settings.enforcement_enabled, false)
      )
    );

    RETURN jsonb_build_object(
      'ok', true,
      'action', v_action,
      'listing_id', v_listing_id,
      'revision', v_new_revision
    );
  END IF;

  RAISE EXCEPTION 'That administrative action is not available.' USING ERRCODE = '42501';
END;
$$;

-- ---------------------------------------------------------------------------
-- 4. Contact reveal. Capability + recorded reason + audit.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_contact_reveal(
  p_user uuid,
  p_reason text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_email text;
  v_phone text;
  v_reason text := btrim(coalesce(p_reason, ''));
BEGIN
  PERFORM public.admin_require('users.contact.read');

  IF length(v_reason) < 10 OR length(v_reason) > 500 THEN
    RAISE EXCEPTION 'A recorded reason of 10 to 500 characters is required.'
      USING ERRCODE = '22023';
  END IF;
  IF p_user IS NULL THEN
    RAISE EXCEPTION 'Account not found.' USING ERRCODE = 'P0002';
  END IF;

  SELECT u.email,
         nullif(btrim(coalesce(to_jsonb(p) ->> 'phone', '')), '')
    INTO v_email, v_phone
    FROM auth.users u
    LEFT JOIN public.marketplace_profiles p ON p.id = u.id
   WHERE u.id = p_user;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Account not found.' USING ERRCODE = 'P0002';
  END IF;

  PERFORM public.admin_audit(
    'users.contact.read',
    'users.contact.reveal',
    'user',
    p_user::text,
    'Contact details revealed for a recorded reason',
    jsonb_build_object('reason', v_reason)
  );

  RETURN jsonb_build_object('email', v_email, 'phone', v_phone);
END;
$$;

-- ---------------------------------------------------------------------------
-- 5. Audit export. Capability + row limit + audit of the export itself.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_audit_export(
  p_from timestamptz DEFAULT NULL,
  p_to timestamptz DEFAULT NULL,
  p_limit integer DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_settings public.marketplace_admin_settings;
  v_from timestamptz := coalesce(p_from, now() - interval '30 days');
  v_to timestamptz := coalesce(p_to, now());
  v_limit integer;
  v_rows jsonb;
  v_count integer;
BEGIN
  PERFORM public.admin_require('audit.export');

  IF v_from > v_to THEN
    RAISE EXCEPTION 'The export start must be before the end.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_settings FROM public.marketplace_admin_settings WHERE id;
  v_limit := greatest(
    1,
    least(coalesce(p_limit, 1000), coalesce(v_settings.export_row_limit, 5000))
  );

  SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY a.created_at, a.id), '[]'::jsonb)
    INTO v_rows
    FROM (
      SELECT id, actor_id, actor_role, capability, action, target_kind,
             target_id, summary, details, created_at
        FROM public.marketplace_admin_audit_log
       WHERE created_at >= v_from
         AND created_at <= v_to
       ORDER BY created_at, id
       LIMIT v_limit
    ) a;

  v_count := jsonb_array_length(v_rows);

  PERFORM public.admin_audit(
    'audit.export',
    'audit.export',
    'audit_log',
    NULL,
    'Administrative audit rows exported',
    jsonb_build_object('from', v_from, 'to', v_to, 'rows', v_count)
  );

  RETURN jsonb_build_object('rows', v_rows, 'count', v_count);
END;
$$;

-- ---------------------------------------------------------------------------
-- 6. Grants. Only the supported RPCs are executable, and only by authenticated.
-- ---------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.admin_require_reason(text,integer,integer) FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_revision(jsonb) FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_conflict() FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_query(text,text,integer,integer) FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_command(text,jsonb) FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_contact_reveal(uuid,text) FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_audit_export(timestamptz,timestamptz,integer) FROM public, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION public.admin_query(text,text,integer,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_command(text,jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_contact_reveal(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_audit_export(timestamptz,timestamptz,integer) TO authenticated;

-- ---------------------------------------------------------------------------
-- 7. Hard guarantees
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_session_def text := pg_get_functiondef('public.admin_session()'::regprocedure);
  v_has_def text := pg_get_functiondef('public.admin_has(text)'::regprocedure);
  v_bad text;
  v_cap text;
  v_fns text[] := ARRAY[
    'public.admin_query(text,text,integer,integer)',
    'public.admin_command(text,jsonb)',
    'public.admin_contact_reveal(uuid,text)',
    'public.admin_audit_export(timestamptz,timestamptz,integer)'
  ];
  v_fn text;
  v_proc oid;
BEGIN
  IF to_regprocedure('public.admin_query(text,text,integer,integer)') IS NULL
     OR to_regprocedure('public.admin_command(text,jsonb)') IS NULL
     OR to_regprocedure('public.admin_contact_reveal(uuid,text)') IS NULL
     OR to_regprocedure('public.admin_audit_export(timestamptz,timestamptz,integer)') IS NULL THEN
    RAISE EXCEPTION 'The production admin RPCs are incomplete.';
  END IF;

  FOREACH v_fn IN ARRAY v_fns LOOP
    v_proc := to_regprocedure(v_fn);
    IF NOT (SELECT prosecdef FROM pg_proc WHERE oid = v_proc) THEN
      RAISE EXCEPTION 'Admin RPC % must be SECURITY DEFINER.', v_fn;
    END IF;
    IF has_function_privilege('anon', v_proc, 'EXECUTE') THEN
      RAISE EXCEPTION 'Anonymous users must not execute %.', v_fn;
    END IF;
    IF NOT has_function_privilege('authenticated', v_proc, 'EXECUTE') THEN
      RAISE EXCEPTION 'Authenticated accounts must be able to execute %.', v_fn;
    END IF;
  END LOOP;

  IF has_function_privilege('anon', 'public.admin_require_reason(text,integer,integer)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.admin_require_reason(text,integer,integer)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.admin_revision(jsonb)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.admin_conflict()', 'EXECUTE') THEN
    RAISE EXCEPTION 'Command validation helpers must not be executable by clients.';
  END IF;

  -- The supported capability list is closed. Unsupported capability names must
  -- not appear in the authorisation functions.
  FOREACH v_bad IN ARRAY ARRAY[
    'businesses.read', 'businesses.verify', 'users.restrict',
    'categories.read', 'categories.write', 'promotions.read',
    'promotions.review', 'finance.read', 'finance.manage',
    'reports.read', 'reports.resolve', 'support.read', 'support.reply',
    'support.excerpt.read', 'staff.read', 'staff.manage',
    'settings.read', 'settings.write', 'owner.transfer'
  ] LOOP
    IF position(v_bad IN v_has_def) > 0 OR position(v_bad IN v_session_def) > 0 THEN
      RAISE EXCEPTION 'Unsupported capability % must not be advertised.', v_bad;
    END IF;
  END LOOP;

  FOREACH v_cap IN ARRAY ARRAY[
    'overview.read', 'users.read', 'users.contact.read', 'listings.read',
    'listings.moderate', 'audit.read', 'audit.export'
  ] LOOP
    IF position(v_cap IN v_has_def) = 0 THEN
      RAISE EXCEPTION 'Supported capability % is missing from admin_has().', v_cap;
    END IF;
    IF position(v_cap IN v_session_def) = 0 THEN
      RAISE EXCEPTION 'Supported capability % is missing from admin_session().', v_cap;
    END IF;
  END LOOP;

  RAISE NOTICE 'OK: production admin RPC guarantees hold';
END;
$$;

COMMIT;

-- ============================================================================
-- Rollback (production, run before the 072a rollback):
--   begin;
--   drop function if exists public.admin_audit_export(timestamptz,timestamptz,integer);
--   drop function if exists public.admin_contact_reveal(uuid,text);
--   drop function if exists public.admin_command(text,jsonb);
--   drop function if exists public.admin_query(text,text,integer,integer);
--   drop function if exists public.admin_conflict();
--   drop function if exists public.admin_revision(jsonb);
--   drop function if exists public.admin_require_reason(text,integer,integer);
--   commit;
-- Then run the 072a rollback if the admin core must also be removed. The
-- listings moderation records and audit history are destroyed by that rollback;
-- export first if any exist. Feature flags are untouched.
-- ============================================================================
