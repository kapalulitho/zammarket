-- ============================================================================
-- ZamNexus Control Centre — Phase 2+ commands
-- STAGING ONLY. Run after 049. Every action re-checks capability, aal2,
-- revision, feature flag and business rules, then writes an audit row.
-- ============================================================================

BEGIN;
SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF to_regprocedure('public.admin_query(text,text,integer,integer)') IS NULL THEN
    RAISE EXCEPTION 'Run 049_control_centre_queries_STAGING_ONLY.sql first.';
  END IF;
  IF coalesce(current_setting('zammarket.admin_phase2_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION 'Explicit approval missing. Run: set zammarket.admin_phase2_approved = ''yes'';';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This migration must be run by a privileged database operator.';
  END IF;
  IF to_regprocedure('public.admin_command(text,jsonb)') IS NOT NULL THEN
    RAISE EXCEPTION 'Commands already exist. Use the verification script.';
  END IF;
END;
$$;

CREATE FUNCTION public.admin_require_reason(p_value text, p_min integer DEFAULT 5, p_max integer DEFAULT 500)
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

CREATE FUNCTION public.admin_revision(p_payload jsonb)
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

CREATE FUNCTION public.admin_conflict()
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
-- The single administrative command entry point.
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.admin_command(p_action text, p_payload jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_action   text := btrim(coalesce(p_action, ''));
  v_payload  jsonb := coalesce(p_payload, '{}'::jsonb);
  v_reason   text;
  v_revision bigint;
  v_settings public.marketplace_admin_settings;
  v_rowcount integer := 0;
  v_id       uuid;
  v_previous jsonb;
  v_role     public.admin_role;
  v_amount   bigint;
  v_currency text;
  v_key      text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.' USING ERRCODE = '28000';
  END IF;
  SELECT * INTO v_settings FROM public.marketplace_admin_settings WHERE singleton;
  v_revision := public.admin_revision(v_payload);

  -- ======================= USERS =========================================
  IF v_action = 'users.restrict' THEN
    PERFORM public.admin_require('users.restrict');
    v_reason := public.admin_require_reason(v_payload ->> 'reason');
    IF (v_payload ->> 'kind') NOT IN ('warning', 'restriction', 'suspension') THEN
      RAISE EXCEPTION 'Choose warning, restriction or suspension.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM auth.users WHERE id = (v_payload ->> 'user_id')::uuid) THEN
      RAISE EXCEPTION 'Account not found.' USING ERRCODE = 'P0002';
    END IF;
    v_id := gen_random_uuid();
    INSERT INTO public.marketplace_admin_restrictions
      (id, user_id, kind, reason, expires_at, created_by)
    VALUES
      (v_id, (v_payload ->> 'user_id')::uuid, v_payload ->> 'kind', v_reason,
       nullif(v_payload ->> 'expires_at', '')::timestamptz, auth.uid());
    PERFORM public.admin_audit(
      'users.restrict', 'users.restrict', 'user', v_payload ->> 'user_id',
      'Account restriction recorded',
      jsonb_build_object('kind', v_payload ->> 'kind', 'restriction_id', v_id, 'reason', v_reason)
    );
    RETURN jsonb_build_object('ok', true, 'action', v_action, 'id', v_id);
  END IF;

  IF v_action = 'users.restriction.lift' THEN
    PERFORM public.admin_require('users.restrict');
    v_reason := public.admin_require_reason(v_payload ->> 'reason');
    SELECT user_id INTO v_id
      FROM public.marketplace_admin_restrictions
     WHERE id = (v_payload ->> 'restriction_id')::uuid AND state = 'active'
     FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Active restriction not found.' USING ERRCODE = 'P0002';
    END IF;
    UPDATE public.marketplace_admin_restrictions
       SET state = 'lifted', lifted_by = auth.uid(), lifted_at = now(),
           revision = revision + 1
     WHERE id = (v_payload ->> 'restriction_id')::uuid;
    PERFORM public.admin_audit(
      'users.restrict', 'users.restriction.lift', 'user', v_id::text,
      'Account restriction lifted', jsonb_build_object('reason', v_reason)
    );
    RETURN jsonb_build_object('ok', true, 'action', v_action);
  END IF;

  IF v_action = 'users.note' THEN
    PERFORM public.admin_require('users.restrict');
    v_reason := public.admin_require_reason(v_payload ->> 'note', 3, 2000);
    INSERT INTO public.marketplace_admin_user_notes (user_id, note, created_by)
    VALUES ((v_payload ->> 'user_id')::uuid, v_reason, auth.uid())
    RETURNING id INTO v_id;
    PERFORM public.admin_audit(
      'users.restrict', 'users.note', 'user', v_payload ->> 'user_id',
      'Internal account note added', jsonb_build_object('note_id', v_id)
    );
    RETURN jsonb_build_object('ok', true, 'action', v_action, 'id', v_id);
  END IF;

  -- ======================= BUSINESSES ====================================
  IF v_action = 'businesses.verify' THEN
    PERFORM public.admin_require('businesses.verify');
    v_reason := public.admin_require_reason(v_payload ->> 'reason');
    IF (v_payload ->> 'decision') NOT IN ('verified', 'rejected') THEN
      RAISE EXCEPTION 'Choose verified or rejected.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.business_organisations
       WHERE id = (v_payload ->> 'organisation_id')::uuid
    ) THEN
      RAISE EXCEPTION 'Business not found.' USING ERRCODE = 'P0002';
    END IF;

    INSERT INTO public.marketplace_business_verifications
      (organisation_id, state, note, reviewer_id, revision)
    VALUES
      ((v_payload ->> 'organisation_id')::uuid, v_payload ->> 'decision', v_reason, auth.uid(), 1)
    ON CONFLICT (organisation_id) DO UPDATE
      SET state = excluded.state, note = excluded.note, reviewer_id = excluded.reviewer_id,
          revision = public.marketplace_business_verifications.revision + 1, updated_at = now()
      WHERE v_revision IS NOT NULL
        AND public.marketplace_business_verifications.revision = v_revision;
    GET DIAGNOSTICS v_rowcount = ROW_COUNT;
    IF v_rowcount = 0 THEN
      IF v_revision IS NOT NULL AND v_revision <> 0 THEN
        PERFORM public.admin_conflict();
      END IF;
      RAISE EXCEPTION 'Verification could not be recorded.' USING ERRCODE = '40000';
    END IF;

    PERFORM public.admin_audit(
      'businesses.verify', 'businesses.verify', 'business', v_payload ->> 'organisation_id',
      'Business verification decision recorded',
      jsonb_build_object('decision', v_payload ->> 'decision', 'reason', v_reason)
    );
    RETURN jsonb_build_object('ok', true, 'action', v_action);
  END IF;

  -- ======================= LISTINGS ======================================
  IF v_action IN ('listings.hide', 'listings.restore') THEN
    PERFORM public.admin_require('listings.moderate');
    v_reason := public.admin_require_reason(v_payload ->> 'reason');
    IF NOT EXISTS (
      SELECT 1 FROM public.listings WHERE id::text = (v_payload ->> 'listing_id')
    ) THEN
      RAISE EXCEPTION 'Listing not found.' USING ERRCODE = 'P0002';
    END IF;

    INSERT INTO public.marketplace_listing_moderation
      (listing_id, hidden, reason, revision, updated_by)
    VALUES
      (v_payload ->> 'listing_id', v_action = 'listings.hide', v_reason, 1, auth.uid())
    ON CONFLICT (listing_id) DO UPDATE
      SET hidden = excluded.hidden, reason = excluded.reason, updated_by = auth.uid(),
          revision = public.marketplace_listing_moderation.revision + 1, updated_at = now()
      WHERE v_revision IS NOT NULL
        AND public.marketplace_listing_moderation.revision = v_revision;
    GET DIAGNOSTICS v_rowcount = ROW_COUNT;
    IF v_rowcount = 0 THEN
      IF v_revision IS NOT NULL AND v_revision <> 0 THEN
        PERFORM public.admin_conflict();
      END IF;
      RAISE EXCEPTION 'Listing moderation could not be recorded.' USING ERRCODE = '40000';
    END IF;

    PERFORM public.admin_audit(
      'listings.moderate', v_action, 'listing', v_payload ->> 'listing_id',
      CASE WHEN v_action = 'listings.hide' THEN 'Listing hidden by moderation'
           ELSE 'Listing restored by moderation' END,
      jsonb_build_object('reason', v_reason, 'enforcement', v_settings.enforcement_enabled)
    );
    RETURN jsonb_build_object('ok', true, 'action', v_action);
  END IF;

  -- ======================= CATEGORIES ====================================
  IF v_action = 'categories.upsert' THEN
    PERFORM public.admin_require('categories.write');
    IF to_jsonb(v_payload) ->> 'id' IS NULL OR btrim(v_payload ->> 'id') = '' THEN
      INSERT INTO public.marketplace_admin_categories
        (slug, label, group_label, position, created_by)
      VALUES
        (lower(btrim(v_payload ->> 'slug')), btrim(v_payload ->> 'label'),
         coalesce(nullif(btrim(v_payload ->> 'group_label'), ''), 'Marketplace'),
         coalesce(nullif(v_payload ->> 'position', '')::integer, 100), auth.uid())
      RETURNING id INTO v_id;
    ELSE
      SELECT to_jsonb(c) INTO v_previous
        FROM public.marketplace_admin_categories c
       WHERE c.id = (v_payload ->> 'id')::uuid
       FOR UPDATE;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Category not found.' USING ERRCODE = 'P0002';
      END IF;
      IF v_revision IS NOT NULL AND (v_previous ->> 'revision')::bigint <> v_revision THEN
        PERFORM public.admin_conflict();
      END IF;
      UPDATE public.marketplace_admin_categories
         SET slug = lower(btrim(v_payload ->> 'slug')),
             label = btrim(v_payload ->> 'label'),
             group_label = coalesce(nullif(btrim(v_payload ->> 'group_label'), ''), group_label),
             position = coalesce(nullif(v_payload ->> 'position', '')::integer, position),
             revision = revision + 1,
             updated_at = now()
       WHERE id = (v_payload ->> 'id')::uuid;
      v_id := (v_payload ->> 'id')::uuid;
    END IF;

    UPDATE public.marketplace_admin_settings
       SET categories_version = categories_version + 1
     WHERE singleton;

    PERFORM public.admin_audit(
      'categories.write', 'categories.upsert', 'category', v_id::text,
      'Category saved', jsonb_build_object('slug', v_payload ->> 'slug')
    );
    RETURN jsonb_build_object('ok', true, 'action', v_action, 'id', v_id);
  END IF;

  IF v_action = 'categories.archive' THEN
    PERFORM public.admin_require('categories.write');
    SELECT to_jsonb(c) INTO v_previous
      FROM public.marketplace_admin_categories c
     WHERE c.id = (v_payload ->> 'id')::uuid
     FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Category not found.' USING ERRCODE = 'P0002';
    END IF;
    IF v_revision IS NOT NULL AND (v_previous ->> 'revision')::bigint <> v_revision THEN
      PERFORM public.admin_conflict();
    END IF;
    UPDATE public.marketplace_admin_categories
       SET active = false, revision = revision + 1, updated_at = now()
     WHERE id = (v_payload ->> 'id')::uuid;
    UPDATE public.marketplace_admin_settings
       SET categories_version = categories_version + 1
     WHERE singleton;
    PERFORM public.admin_audit(
      'categories.write', 'categories.archive', 'category', v_payload ->> 'id',
      'Category archived', '{}'::jsonb
    );
    RETURN jsonb_build_object('ok', true, 'action', v_action);
  END IF;

  -- ======================= REPORTS =======================================
  IF v_action IN ('reports.claim', 'reports.resolve', 'reports.dismiss') THEN
    PERFORM public.admin_require('reports.resolve');
    v_reason := public.admin_require_reason(
      v_payload ->> 'reason',
      CASE WHEN v_action = 'reports.claim' THEN 3 ELSE 5 END,
      1000
    );
    SELECT r.revision INTO v_revision
      FROM public.marketplace_safety_requests r
     WHERE r.id = (v_payload ->> 'report_id')::uuid
     FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Report not found.' USING ERRCODE = 'P0002';
    END IF;
    IF public.admin_revision(v_payload) IS NOT NULL
       AND v_revision <> public.admin_revision(v_payload) THEN
      PERFORM public.admin_conflict();
    END IF;

    UPDATE public.marketplace_safety_requests
       SET state = CASE v_action
                     WHEN 'reports.claim' THEN 'reviewing'
                     WHEN 'reports.resolve' THEN 'resolved'
                     ELSE 'dismissed' END,
           assigned_to = CASE WHEN v_action = 'reports.claim' THEN auth.uid() ELSE assigned_to END,
           revision = revision + 1,
           updated_at = now()
     WHERE id = (v_payload ->> 'report_id')::uuid;

    INSERT INTO public.marketplace_review_events
      (report_id, revision, actor_id, action, note)
    VALUES
      ((v_payload ->> 'report_id')::uuid, v_revision + 1, auth.uid(), v_action, v_reason);

    PERFORM public.admin_audit(
      'reports.resolve', v_action, 'report', v_payload ->> 'report_id',
      'Report decision recorded', jsonb_build_object('reason', v_reason)
    );
    RETURN jsonb_build_object('ok', true, 'action', v_action);
  END IF;

  -- ======================= SUPPORT =======================================
  IF v_action = 'support.reply' THEN
    PERFORM public.admin_require('support.reply');
    IF NOT v_settings.support_enabled THEN
      RAISE EXCEPTION 'Support operations are disabled in Settings.' USING ERRCODE = '42501';
    END IF;
    v_reason := public.admin_require_reason(v_payload ->> 'body', 1, 4000);
    IF (v_payload ->> 'visibility') NOT IN ('internal', 'requester') THEN
      RAISE EXCEPTION 'Choose internal or requester visibility.' USING ERRCODE = '22023';
    END IF;
    SELECT revision INTO v_revision
      FROM public.marketplace_support_tickets
     WHERE id = (v_payload ->> 'ticket_id')::uuid
     FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Support ticket not found.' USING ERRCODE = 'P0002';
    END IF;
    IF public.admin_revision(v_payload) IS NOT NULL
       AND v_revision <> public.admin_revision(v_payload) THEN
      PERFORM public.admin_conflict();
    END IF;
    INSERT INTO public.marketplace_support_events (ticket_id, actor_id, visibility, body)
    VALUES ((v_payload ->> 'ticket_id')::uuid, auth.uid(), v_payload ->> 'visibility', v_reason);
    UPDATE public.marketplace_support_tickets
       SET revision = revision + 1, updated_at = now()
     WHERE id = (v_payload ->> 'ticket_id')::uuid;
    PERFORM public.admin_audit(
      'support.reply', 'support.reply', 'support_ticket', v_payload ->> 'ticket_id',
      'Support reply recorded', jsonb_build_object('visibility', v_payload ->> 'visibility')
    );
    RETURN jsonb_build_object('ok', true, 'action', v_action);
  END IF;

  IF v_action = 'support.status' THEN
    PERFORM public.admin_require('support.reply');
    IF NOT v_settings.support_enabled THEN
      RAISE EXCEPTION 'Support operations are disabled in Settings.' USING ERRCODE = '42501';
    END IF;
    v_reason := public.admin_require_reason(v_payload ->> 'reason');
    IF (v_payload ->> 'state') NOT IN ('open', 'pending', 'resolved', 'closed') THEN
      RAISE EXCEPTION 'Unknown support state.' USING ERRCODE = '22023';
    END IF;
    SELECT revision INTO v_revision
      FROM public.marketplace_support_tickets
     WHERE id = (v_payload ->> 'ticket_id')::uuid
     FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Support ticket not found.' USING ERRCODE = 'P0002';
    END IF;
    IF public.admin_revision(v_payload) IS NOT NULL
       AND v_revision <> public.admin_revision(v_payload) THEN
      PERFORM public.admin_conflict();
    END IF;
    UPDATE public.marketplace_support_tickets
       SET state = v_payload ->> 'state', revision = revision + 1, updated_at = now()
     WHERE id = (v_payload ->> 'ticket_id')::uuid;
    INSERT INTO public.marketplace_support_events (ticket_id, actor_id, visibility, body)
    VALUES ((v_payload ->> 'ticket_id')::uuid, auth.uid(), 'internal',
            'Status changed to ' || (v_payload ->> 'state') || '. Reason: ' || v_reason);
    PERFORM public.admin_audit(
      'support.reply', 'support.status', 'support_ticket', v_payload ->> 'ticket_id',
      'Support status changed',
      jsonb_build_object('state', v_payload ->> 'state', 'reason', v_reason)
    );
    RETURN jsonb_build_object('ok', true, 'action', v_action);
  END IF;

  IF v_action = 'support.assign' THEN
    PERFORM public.admin_require('support.reply');
    IF NOT v_settings.support_enabled THEN
      RAISE EXCEPTION 'Support operations are disabled in Settings.' USING ERRCODE = '42501';
    END IF;
    v_reason := public.admin_require_reason(v_payload ->> 'reason');
    IF NOT EXISTS (
      SELECT 1 FROM public.marketplace_support_tickets
       WHERE id = (v_payload ->> 'ticket_id')::uuid
    ) THEN
      RAISE EXCEPTION 'Support ticket not found.' USING ERRCODE = 'P0002';
    END IF;
    UPDATE public.marketplace_support_tickets
       SET assigned_to = nullif(v_payload ->> 'assignee_id', '')::uuid,
           revision = revision + 1, updated_at = now()
     WHERE id = (v_payload ->> 'ticket_id')::uuid;
    PERFORM public.admin_audit(
      'support.reply', 'support.assign', 'support_ticket', v_payload ->> 'ticket_id',
      'Support assignment changed',
      jsonb_build_object('assignee', v_payload ->> 'assignee_id', 'reason', v_reason)
    );
    RETURN jsonb_build_object('ok', true, 'action', v_action);
  END IF;

  IF v_action = 'support.excerpt' THEN
    PERFORM public.admin_require('support.excerpt.read');
    IF NOT v_settings.support_enabled THEN
      RAISE EXCEPTION 'Support operations are disabled in Settings.' USING ERRCODE = '42501';
    END IF;
    v_reason := public.admin_require_reason(v_payload ->> 'reason', 10, 500);

    IF to_regclass('public.conversations') IS NULL OR to_regclass('public.messages') IS NULL THEN
      RAISE EXCEPTION 'Conversation tables are not available in this environment.'
        USING ERRCODE = 'P0002';
    END IF;

    -- The conversation must belong to the ticket requester. There is no general
    -- message access: the excerpt is limited to 20 recent messages and is stored
    -- with the reason and an audit trail.
    IF NOT EXISTS (
      SELECT 1
        FROM public.marketplace_support_tickets t
        JOIN public.conversations c ON c.id = (v_payload ->> 'conversation_id')::uuid
       WHERE t.id = (v_payload ->> 'ticket_id')::uuid
         AND t.requester_id IN (c.buyer_id, c.seller_id)
    ) THEN
      RAISE EXCEPTION 'That conversation is not attached to this ticket requester.'
        USING ERRCODE = '42501';
    END IF;

    SELECT coalesce(jsonb_agg(to_jsonb(m) ORDER BY m.created_at DESC), '[]'::jsonb)
      INTO v_previous
      FROM (
        SELECT m.sender_id, left(m.body, 1000) AS body, m.created_at
          FROM public.messages m
         WHERE m.conversation_id = (v_payload ->> 'conversation_id')::uuid
         ORDER BY m.created_at DESC
         LIMIT 20
      ) m;

    v_reason := left(
      coalesce((SELECT string_agg(
        to_char(m.created_at, 'YYYY-MM-DD HH24:MI') || ' · ' || m.body, E'\n'
        ORDER BY m.created_at DESC
      ) FROM jsonb_to_recordset(v_previous) AS m(created_at timestamptz, body text)), ''),
      8000
    );
    IF v_reason = '' THEN
      RAISE EXCEPTION 'That conversation has no messages to excerpt.' USING ERRCODE = 'P0002';
    END IF;

    INSERT INTO public.marketplace_support_excerpts (ticket_id, actor_id, reason, excerpt)
    VALUES ((v_payload ->> 'ticket_id')::uuid, auth.uid(),
            public.admin_require_reason(v_payload ->> 'reason', 10, 500), v_reason)
    RETURNING id INTO v_id;

    PERFORM public.admin_audit(
      'support.excerpt.read', 'support.excerpt', 'support_ticket', v_payload ->> 'ticket_id',
      'Case-scoped conversation excerpt recorded',
      jsonb_build_object('excerpt_id', v_id, 'conversation_id', v_payload ->> 'conversation_id',
                         'reason', public.admin_require_reason(v_payload ->> 'reason', 10, 500))
    );
    RETURN jsonb_build_object('ok', true, 'action', v_action, 'excerpt_id', v_id, 'excerpt', v_reason);
  END IF;

  -- ======================= PROMOTIONS ====================================
  IF v_action IN ('promotions.approve', 'promotions.reject') THEN
    PERFORM public.admin_require('promotions.review');
    IF NOT v_settings.promotions_enabled THEN
      RAISE EXCEPTION 'Promotion review is disabled in Settings.' USING ERRCODE = '42501';
    END IF;
    v_reason := public.admin_require_reason(v_payload ->> 'reason');
    SELECT revision INTO v_revision
      FROM public.marketplace_promotion_reviews
     WHERE id = (v_payload ->> 'promotion_id')::uuid
     FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Promotion request not found.' USING ERRCODE = 'P0002';
    END IF;
    IF public.admin_revision(v_payload) IS NOT NULL
       AND v_revision <> public.admin_revision(v_payload) THEN
      PERFORM public.admin_conflict();
    END IF;
    UPDATE public.marketplace_promotion_reviews
       SET state = CASE WHEN v_action = 'promotions.approve' THEN 'approved' ELSE 'rejected' END,
           note = v_reason, reviewer_id = auth.uid(), revision = revision + 1, updated_at = now()
     WHERE id = (v_payload ->> 'promotion_id')::uuid;
    PERFORM public.admin_audit(
      'promotions.review', v_action, 'promotion', v_payload ->> 'promotion_id',
      'Promotion decision recorded', jsonb_build_object('reason', v_reason)
    );
    RETURN jsonb_build_object('ok', true, 'action', v_action);
  END IF;

  -- ======================= SUBSCRIPTIONS =================================
  IF v_action IN ('subscriptions.approve', 'subscriptions.reject') THEN
    PERFORM public.admin_require('finance.manage');
    IF NOT v_settings.finance_enabled THEN
      RAISE EXCEPTION 'Finance operations are disabled in Settings.' USING ERRCODE = '42501';
    END IF;
    v_reason := public.admin_require_reason(v_payload ->> 'reason');
    SELECT revision INTO v_revision
      FROM public.marketplace_subscription_requests
     WHERE id = (v_payload ->> 'subscription_id')::uuid
     FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Subscription request not found.' USING ERRCODE = 'P0002';
    END IF;
    IF public.admin_revision(v_payload) IS NOT NULL
       AND v_revision <> public.admin_revision(v_payload) THEN
      PERFORM public.admin_conflict();
    END IF;
    UPDATE public.marketplace_subscription_requests
       SET state = CASE WHEN v_action = 'subscriptions.approve' THEN 'approved' ELSE 'rejected' END,
           note = v_reason, reviewer_id = auth.uid(), revision = revision + 1, updated_at = now()
     WHERE id = (v_payload ->> 'subscription_id')::uuid;
    PERFORM public.admin_audit(
      'finance.manage', v_action, 'subscription', v_payload ->> 'subscription_id',
      'Subscription decision recorded', jsonb_build_object('reason', v_reason)
    );
    RETURN jsonb_build_object('ok', true, 'action', v_action);
  END IF;

  -- ======================= FINANCE =======================================
  IF v_action IN ('finance.credit', 'finance.refund') THEN
    PERFORM public.admin_require('finance.manage');
    IF NOT v_settings.finance_enabled THEN
      RAISE EXCEPTION 'Finance operations are disabled in Settings.' USING ERRCODE = '42501';
    END IF;
    v_reason := public.admin_require_reason(v_payload ->> 'reason');
    v_currency := upper(coalesce(nullif(v_payload ->> 'currency', ''), 'ZMW'));
    v_key := btrim(coalesce(v_payload ->> 'idempotency_key', ''));
    IF coalesce(v_payload ->> 'amount_minor', '') !~ '^[0-9]{1,12}$' THEN
      RAISE EXCEPTION 'Enter a positive amount in minor units.' USING ERRCODE = '22023';
    END IF;
    v_amount := (v_payload ->> 'amount_minor')::bigint;
    IF v_amount <= 0 THEN
      RAISE EXCEPTION 'Enter a positive amount in minor units.' USING ERRCODE = '22023';
    END IF;
    IF length(v_key) < 8 OR length(v_key) > 120 THEN
      RAISE EXCEPTION 'An idempotency key of 8 to 120 characters is required.' USING ERRCODE = '22023';
    END IF;
    IF v_amount > v_settings.low_risk_limit_minor AND NOT public.admin_is_owner() THEN
      RAISE EXCEPTION 'Amounts above the low-risk limit require the owner.'
        USING ERRCODE = '42501';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM auth.users WHERE id = (v_payload ->> 'user_id')::uuid) THEN
      RAISE EXCEPTION 'Account not found.' USING ERRCODE = 'P0002';
    END IF;

    INSERT INTO public.marketplace_finance_ledger
      (user_id, kind, amount_minor, currency, reason, reference, idempotency_key, created_by)
    VALUES
      ((v_payload ->> 'user_id')::uuid,
       CASE WHEN v_action = 'finance.credit' THEN 'credit' ELSE 'refund' END,
       v_amount, v_currency, v_reason, nullif(v_payload ->> 'reference', ''), v_key, auth.uid())
    ON CONFLICT (idempotency_key) DO NOTHING
    RETURNING id INTO v_id;
    GET DIAGNOSTICS v_rowcount = ROW_COUNT;

    IF v_rowcount = 0 THEN
      SELECT id INTO v_id FROM public.marketplace_finance_ledger WHERE idempotency_key = v_key;
      RETURN jsonb_build_object('ok', true, 'action', v_action, 'id', v_id, 'duplicate', true);
    END IF;

    PERFORM public.admin_audit(
      'finance.manage', v_action, 'user', v_payload ->> 'user_id',
      CASE WHEN v_action = 'finance.credit' THEN 'Account credit recorded'
           ELSE 'Account refund recorded' END,
      jsonb_build_object('ledger_id', v_id, 'amount_minor', v_amount,
                         'currency', v_currency, 'reason', v_reason)
    );
    RETURN jsonb_build_object('ok', true, 'action', v_action, 'id', v_id);
  END IF;

  -- ======================= STAFF =========================================
  IF v_action = 'staff.grant' THEN
    PERFORM public.admin_require('staff.manage');
    v_reason := public.admin_require_reason(v_payload ->> 'reason');
    IF (v_payload ->> 'role') NOT IN ('administrator', 'moderator', 'support', 'finance') THEN
      RAISE EXCEPTION 'Choose a non-owner staff role.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM auth.users
       WHERE id = (v_payload ->> 'user_id')::uuid AND email_confirmed_at IS NOT NULL
    ) THEN
      RAISE EXCEPTION 'The account must exist and have a confirmed email.' USING ERRCODE = 'P0002';
    END IF;
    INSERT INTO public.marketplace_admin_memberships
      (user_id, role, enabled, mfa_required, granted_by, revision)
    VALUES
      ((v_payload ->> 'user_id')::uuid, (v_payload ->> 'role')::public.admin_role,
       true, true, auth.uid(), 1)
    ON CONFLICT (user_id) DO UPDATE
      SET role = excluded.role, enabled = true, mfa_required = true,
          granted_by = auth.uid(), revision = public.marketplace_admin_memberships.revision + 1,
          updated_at = now()
      WHERE public.marketplace_admin_memberships.role <> 'owner';
    GET DIAGNOSTICS v_rowcount = ROW_COUNT;
    IF v_rowcount = 0 THEN
      RAISE EXCEPTION 'The owner membership cannot be changed here. Use owner transfer.'
        USING ERRCODE = '42501';
    END IF;
    PERFORM public.admin_audit(
      'staff.manage', 'staff.grant', 'admin_membership', v_payload ->> 'user_id',
      'Staff membership granted', jsonb_build_object('role', v_payload ->> 'role', 'reason', v_reason)
    );
    RETURN jsonb_build_object('ok', true, 'action', v_action);
  END IF;

  IF v_action = 'staff.update' THEN
    PERFORM public.admin_require('staff.manage');
    v_reason := public.admin_require_reason(v_payload ->> 'reason');
    IF (v_payload ->> 'role') NOT IN ('administrator', 'moderator', 'support', 'finance') THEN
      RAISE EXCEPTION 'Choose a non-owner staff role.' USING ERRCODE = '22023';
    END IF;
    SELECT role, revision INTO v_role, v_revision
      FROM public.marketplace_admin_memberships
     WHERE user_id = (v_payload ->> 'user_id')::uuid
     FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Staff membership not found.' USING ERRCODE = 'P0002';
    END IF;
    IF v_role = 'owner' THEN
      RAISE EXCEPTION 'The owner membership cannot be changed here.' USING ERRCODE = '42501';
    END IF;
    IF public.admin_revision(v_payload) IS NOT NULL
       AND v_revision <> public.admin_revision(v_payload) THEN
      PERFORM public.admin_conflict();
    END IF;
    UPDATE public.marketplace_admin_memberships
       SET role = (v_payload ->> 'role')::public.admin_role,
           enabled = coalesce((v_payload ->> 'enabled')::boolean, enabled),
           revision = revision + 1, updated_at = now()
     WHERE user_id = (v_payload ->> 'user_id')::uuid;
    PERFORM public.admin_audit(
      'staff.manage', 'staff.update', 'admin_membership', v_payload ->> 'user_id',
      'Staff membership updated',
      jsonb_build_object('role', v_payload ->> 'role', 'enabled', v_payload ->> 'enabled',
                         'reason', v_reason)
    );
    RETURN jsonb_build_object('ok', true, 'action', v_action);
  END IF;

  IF v_action = 'staff.revoke' THEN
    PERFORM public.admin_require('staff.manage');
    v_reason := public.admin_require_reason(v_payload ->> 'reason');
    SELECT role INTO v_role
      FROM public.marketplace_admin_memberships
     WHERE user_id = (v_payload ->> 'user_id')::uuid
     FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Staff membership not found.' USING ERRCODE = 'P0002';
    END IF;
    IF v_role = 'owner' THEN
      RAISE EXCEPTION 'The owner membership cannot be revoked here.' USING ERRCODE = '42501';
    END IF;
    UPDATE public.marketplace_admin_memberships
       SET enabled = false, revision = revision + 1, updated_at = now()
     WHERE user_id = (v_payload ->> 'user_id')::uuid;
    PERFORM public.admin_audit(
      'staff.manage', 'staff.revoke', 'admin_membership', v_payload ->> 'user_id',
      'Staff membership revoked', jsonb_build_object('reason', v_reason)
    );
    RETURN jsonb_build_object('ok', true, 'action', v_action);
  END IF;

  -- ======================= SETTINGS ======================================
  IF v_action = 'settings.update' THEN
    PERFORM public.admin_require('settings.write');
    v_reason := public.admin_require_reason(v_payload ->> 'reason');

    IF (v_payload ? 'enforcement_enabled'
        OR v_payload ? 'finance_enabled'
        OR v_payload ? 'low_risk_limit_minor')
       AND NOT public.admin_is_owner() THEN
      RAISE EXCEPTION 'Only the owner can change enforcement, finance or the low-risk limit.'
        USING ERRCODE = '42501';
    END IF;

    SELECT * INTO v_settings FROM public.marketplace_admin_settings WHERE singleton FOR UPDATE;
    IF v_revision IS NOT NULL AND v_settings.revision <> v_revision THEN
      PERFORM public.admin_conflict();
    END IF;

    UPDATE public.marketplace_admin_settings
       SET enforcement_enabled = coalesce((v_payload ->> 'enforcement_enabled')::boolean, enforcement_enabled),
           promotions_enabled = coalesce((v_payload ->> 'promotions_enabled')::boolean, promotions_enabled),
           support_enabled = coalesce((v_payload ->> 'support_enabled')::boolean, support_enabled),
           finance_enabled = coalesce((v_payload ->> 'finance_enabled')::boolean, finance_enabled),
           low_risk_limit_minor = coalesce(nullif(v_payload ->> 'low_risk_limit_minor', '')::bigint, low_risk_limit_minor),
           export_row_limit = coalesce(nullif(v_payload ->> 'export_row_limit', '')::integer, export_row_limit),
           revision = revision + 1,
           updated_by = auth.uid(),
           updated_at = now()
     WHERE singleton;

    PERFORM public.admin_audit(
      'settings.write', 'settings.update', 'settings', 'singleton',
      'Platform settings updated',
      jsonb_build_object('reason', v_reason, 'patch', v_payload)
    );
    RETURN jsonb_build_object('ok', true, 'action', v_action);
  END IF;

  RAISE EXCEPTION 'Unknown Control Centre action: %', v_action USING ERRCODE = '22023';
END;
$$;

REVOKE ALL ON FUNCTION public.admin_require_reason(text,integer,integer) FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_revision(jsonb) FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_conflict() FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_command(text,jsonb) FROM public, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION public.admin_command(text,jsonb) TO authenticated;

COMMIT;
