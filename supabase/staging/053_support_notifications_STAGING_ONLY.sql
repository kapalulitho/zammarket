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
