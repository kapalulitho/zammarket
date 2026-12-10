-- ============================================================================
-- ZamNexus Control Centre — Phase 2+ read operations
-- STAGING ONLY. Run after 048. Read-only RPCs; mutations live in 050.
-- ============================================================================

BEGIN;
SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF to_regclass('public.marketplace_admin_settings') IS NULL THEN
    RAISE EXCEPTION 'Run 048_control_centre_schema_STAGING_ONLY.sql first.';
  END IF;
  IF coalesce(current_setting('zammarket.admin_phase2_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION 'Explicit approval missing. Run: set zammarket.admin_phase2_approved = ''yes'';';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This migration must be run by a privileged database operator.';
  END IF;
  IF to_regprocedure('public.admin_query(text,text,integer,integer)') IS NOT NULL THEN
    RAISE EXCEPTION 'Read operations already exist. Use the verification script.';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 1. Paginated section query. Every branch re-checks its capability server-side.
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.admin_query(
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
-- 2. Support thread (ticket + events). Support read only.
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.admin_support_thread(p_ticket uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_ticket jsonb;
  v_events jsonb;
BEGIN
  PERFORM public.admin_require('support.read');

  SELECT jsonb_build_object(
           'id', t.id, 'requester_id', t.requester_id, 'subject', t.subject,
           'category', t.category, 'state', t.state, 'priority', t.priority,
           'assigned_to', t.assigned_to, 'revision', t.revision,
           'created_at', t.created_at, 'updated_at', t.updated_at,
           'requester_masked', CASE WHEN u.email IS NULL THEN NULL
             ELSE left(split_part(u.email, '@', 1), 3) || '***@' || split_part(u.email, '@', 2) END,
           'restrictions', (
             SELECT count(*) FROM public.marketplace_admin_restrictions r
              WHERE r.user_id = t.requester_id AND r.state = 'active'
                AND (r.expires_at IS NULL OR r.expires_at > now())
           )
         )
    INTO v_ticket
    FROM public.marketplace_support_tickets t
    LEFT JOIN auth.users u ON u.id = t.requester_id
   WHERE t.id = p_ticket;

  IF v_ticket IS NULL THEN
    RAISE EXCEPTION 'Support ticket not found.' USING ERRCODE = 'P0002';
  END IF;

  SELECT coalesce(jsonb_agg(to_jsonb(e) ORDER BY e.created_at), '[]'::jsonb)
    INTO v_events
    FROM public.marketplace_support_events e
   WHERE e.ticket_id = p_ticket;

  RETURN jsonb_build_object('ticket', v_ticket, 'events', v_events);
END;
$$;

-- ---------------------------------------------------------------------------
-- 3. Contact reveal. Capability + recorded reason + audit.
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.admin_contact_reveal(p_user uuid, p_reason text)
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

  SELECT u.email, coalesce(u.phone, to_jsonb(p) ->> 'phone')
    INTO v_email, v_phone
    FROM auth.users u
    LEFT JOIN public.marketplace_profiles p ON p.id = u.id
   WHERE u.id = p_user;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Account not found.' USING ERRCODE = 'P0002';
  END IF;

  PERFORM public.admin_audit(
    'users.contact.read', 'users.contact.reveal', 'user', p_user::text,
    'Contact details revealed for a recorded support reason',
    jsonb_build_object('reason', v_reason)
  );

  RETURN jsonb_build_object('email', v_email, 'phone', v_phone);
END;
$$;

-- ---------------------------------------------------------------------------
-- 4. Audit export. Capability + row limit + audit of the export itself.
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.admin_audit_export(
  p_from timestamptz DEFAULT now() - interval '30 days',
  p_to timestamptz DEFAULT now(),
  p_limit integer DEFAULT 1000
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_settings public.marketplace_admin_settings;
  v_limit integer;
  v_rows jsonb;
BEGIN
  PERFORM public.admin_require('audit.export');
  SELECT * INTO v_settings FROM public.marketplace_admin_settings WHERE singleton;
  v_limit := greatest(1, least(coalesce(p_limit, 1000), coalesce(v_settings.export_row_limit, 5000)));

  SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY a.created_at, a.id), '[]'::jsonb)
    INTO v_rows
    FROM (
      SELECT *
        FROM public.marketplace_admin_audit_log
       WHERE created_at >= coalesce(p_from, now() - interval '30 days')
         AND created_at <= coalesce(p_to, now())
       ORDER BY created_at, id
       LIMIT v_limit
    ) a;

  PERFORM public.admin_audit(
    'audit.export', 'audit.export', 'audit_log', NULL,
    'Administrative audit rows exported',
    jsonb_build_object('from', p_from, 'to', p_to, 'rows', jsonb_array_length(v_rows))
  );

  RETURN jsonb_build_object('rows', v_rows, 'count', jsonb_array_length(v_rows));
END;
$$;

REVOKE ALL ON FUNCTION public.admin_query(text,text,integer,integer) FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_support_thread(uuid) FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_contact_reveal(uuid,text) FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_audit_export(timestamptz,timestamptz,integer) FROM public, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION public.admin_query(text,text,integer,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_support_thread(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_contact_reveal(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_audit_export(timestamptz,timestamptz,integer) TO authenticated;

COMMIT;
