-- ============================================================================
-- STEP 3 of 3 - Control Centre Phase 2+ operations layer (048, 049, 050) + 051 verify
-- STAGING ONLY (smikvwjgvuyiyxemsgzz). Never run against production.
-- ============================================================================

set zammarket.admin_phase2_approved = 'yes';

-- ============================================================================
-- ZamNexus Control Centre — Phase 2+ operations schema
-- STAGING ONLY. DO NOT RUN AGAINST PRODUCTION.
-- ============================================================================
-- Self-contained administrative data layer for the Control Centre sections.
-- It reuses the Phase 1 role/capability/audit foundation and deliberately does
-- NOT install the unapproved held marketplace drafts. Those remain separate
-- migrations with their own approvals.
--
-- Run order:
--   1. 047_control_centre_phase1_STAGING_ONLY.sql  (already applied)
--   2. 047 owner bootstrap + verification
--   3. This file, in one session after:
--        set zammarket.admin_phase2_approved = 'yes';
--   4. 049_control_centre_queries_STAGING_ONLY.sql
--   5. 050_control_centre_commands_STAGING_ONLY.sql
--   6. 051_control_centre_verify_READ_ONLY.sql
--
-- Defaults are fail-closed: public moderation enforcement is OFF and finance
-- commands are OFF until the owner enables them from Settings.
-- ============================================================================

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $$
BEGIN
  IF to_regclass('public.marketplace_admin_memberships') IS NULL
     OR to_regclass('public.marketplace_admin_audit_log') IS NULL THEN
    RAISE EXCEPTION 'Run 047 Phase 1 first: the admin foundation is missing.';
  END IF;
  IF coalesce(current_setting('zammarket.admin_phase2_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION
      'Explicit approval missing. Run: set zammarket.admin_phase2_approved = ''yes'';';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This migration must be run by a privileged database operator.';
  END IF;
  IF to_regclass('public.marketplace_admin_settings') IS NOT NULL THEN
    RAISE EXCEPTION 'Phase 2 operations schema already exists. Use the verification script.';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 1. Platform settings (singleton, owner-controlled)
-- ---------------------------------------------------------------------------
CREATE TABLE public.marketplace_admin_settings (
  singleton            boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  enforcement_enabled  boolean NOT NULL DEFAULT false,
  promotions_enabled   boolean NOT NULL DEFAULT true,
  support_enabled      boolean NOT NULL DEFAULT true,
  finance_enabled      boolean NOT NULL DEFAULT false,
  categories_version   integer NOT NULL DEFAULT 1 CHECK (categories_version > 0),
  low_risk_limit_minor bigint  NOT NULL DEFAULT 50000 CHECK (low_risk_limit_minor >= 0),
  export_row_limit     integer NOT NULL DEFAULT 5000 CHECK (export_row_limit BETWEEN 1 AND 20000),
  revision             bigint  NOT NULL DEFAULT 1 CHECK (revision > 0),
  updated_by           uuid,
  updated_at           timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.marketplace_admin_settings (singleton) VALUES (true);

-- ---------------------------------------------------------------------------
-- 2. Categories (versioned taxonomy; public app keeps its static fallback)
-- ---------------------------------------------------------------------------
CREATE TABLE public.marketplace_admin_categories (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  slug        text NOT NULL UNIQUE CHECK (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$' AND length(slug) BETWEEN 2 AND 60),
  label       text NOT NULL CHECK (length(btrim(label)) BETWEEN 2 AND 80),
  group_label text NOT NULL DEFAULT 'Marketplace' CHECK (length(btrim(group_label)) BETWEEN 2 AND 60),
  position    integer NOT NULL DEFAULT 100 CHECK (position BETWEEN 0 AND 100000),
  active      boolean NOT NULL DEFAULT true,
  revision    bigint NOT NULL DEFAULT 1 CHECK (revision > 0),
  created_by  uuid,
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.marketplace_admin_categories (slug, label, group_label, position) VALUES
  ('electronics', 'Electronics', 'Marketplace', 10),
  ('home-garden', 'Home & Garden', 'Marketplace', 20),
  ('fashion', 'Fashion & Beauty', 'Marketplace', 30),
  ('vehicles', 'Vehicles & Parts', 'Marketplace', 40),
  ('property', 'Property', 'Marketplace', 50),
  ('jobs', 'Jobs', 'Services', 60),
  ('services', 'Local Services', 'Services', 70),
  ('learning', 'Learning', 'Services', 80),
  ('events', 'Events', 'Services', 90),
  ('food', 'Food & Restaurants', 'Services', 100),
  ('agriculture', 'Agriculture', 'Marketplace', 110),
  ('digital', 'Digital & Software', 'Marketplace', 120)
ON CONFLICT (slug) DO NOTHING;

-- ---------------------------------------------------------------------------
-- 3. Reports / safety requests and review history
-- ---------------------------------------------------------------------------
CREATE TABLE public.marketplace_safety_requests (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reporter_id uuid,
  target_kind text NOT NULL CHECK (target_kind IN ('listing','user','business','message','other')),
  target_id   text NOT NULL CHECK (length(btrim(target_id)) BETWEEN 1 AND 200),
  owner_id    uuid,
  reason      text NOT NULL CHECK (length(btrim(reason)) BETWEEN 2 AND 120),
  details     text CHECK (details IS NULL OR length(details) <= 4000),
  state       text NOT NULL DEFAULT 'open' CHECK (state IN ('open','reviewing','resolved','dismissed')),
  priority    text NOT NULL DEFAULT 'normal' CHECK (priority IN ('low','normal','high')),
  assigned_to uuid,
  revision    bigint NOT NULL DEFAULT 1 CHECK (revision > 0),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX marketplace_safety_open_idx
  ON public.marketplace_safety_requests (state, priority, created_at DESC);

CREATE TABLE public.marketplace_review_events (
  id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  report_id  uuid NOT NULL REFERENCES public.marketplace_safety_requests(id) ON DELETE RESTRICT,
  revision   bigint NOT NULL,
  actor_id   uuid,
  action     text NOT NULL CHECK (length(btrim(action)) BETWEEN 2 AND 60),
  note       text CHECK (note IS NULL OR length(note) <= 2000),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.marketplace_business_verifications (
  organisation_id uuid PRIMARY KEY,
  state           text NOT NULL DEFAULT 'pending' CHECK (state IN ('pending','verified','rejected')),
  note            text CHECK (note IS NULL OR length(note) <= 2000),
  reviewer_id     uuid,
  revision        bigint NOT NULL DEFAULT 1 CHECK (revision > 0),
  updated_at      timestamptz NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- 4. Account restrictions and internal notes
-- ---------------------------------------------------------------------------
CREATE TABLE public.marketplace_admin_restrictions (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    uuid NOT NULL,
  kind       text NOT NULL CHECK (kind IN ('warning','restriction','suspension')),
  reason     text NOT NULL CHECK (length(btrim(reason)) BETWEEN 5 AND 500),
  state      text NOT NULL DEFAULT 'active' CHECK (state IN ('active','lifted','expired')),
  expires_at timestamptz,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  lifted_by  uuid,
  lifted_at  timestamptz,
  revision   bigint NOT NULL DEFAULT 1 CHECK (revision > 0)
);

CREATE INDEX marketplace_admin_restrictions_user
  ON public.marketplace_admin_restrictions (user_id, state, created_at DESC);

CREATE TABLE public.marketplace_admin_user_notes (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    uuid NOT NULL,
  note       text NOT NULL CHECK (length(btrim(note)) BETWEEN 3 AND 2000),
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- 5. Support tickets, events and case-scoped excerpts
-- ---------------------------------------------------------------------------
CREATE TABLE public.marketplace_support_tickets (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  requester_id uuid NOT NULL,
  subject      text NOT NULL CHECK (length(btrim(subject)) BETWEEN 3 AND 160),
  category     text NOT NULL DEFAULT 'general' CHECK (category IN ('general','account','billing','safety','technical','business')),
  state        text NOT NULL DEFAULT 'open' CHECK (state IN ('open','pending','resolved','closed')),
  priority     text NOT NULL DEFAULT 'normal' CHECK (priority IN ('low','normal','high')),
  assigned_to  uuid,
  revision     bigint NOT NULL DEFAULT 1 CHECK (revision > 0),
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX marketplace_support_tickets_state
  ON public.marketplace_support_tickets (state, priority, created_at DESC);

CREATE TABLE public.marketplace_support_events (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  ticket_id  uuid NOT NULL REFERENCES public.marketplace_support_tickets(id) ON DELETE RESTRICT,
  actor_id   uuid,
  visibility text NOT NULL DEFAULT 'internal' CHECK (visibility IN ('internal','requester')),
  body       text NOT NULL CHECK (length(btrim(body)) BETWEEN 1 AND 4000),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX marketplace_support_events_ticket
  ON public.marketplace_support_events (ticket_id, created_at);

CREATE TABLE public.marketplace_support_excerpts (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  ticket_id  uuid NOT NULL REFERENCES public.marketplace_support_tickets(id) ON DELETE RESTRICT,
  actor_id   uuid,
  reason     text NOT NULL CHECK (length(btrim(reason)) BETWEEN 10 AND 500),
  excerpt    text NOT NULL CHECK (length(excerpt) BETWEEN 1 AND 8000),
  created_at timestamptz NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- 6. Growth, subscriptions, finance ledger and commissions
-- ---------------------------------------------------------------------------
CREATE TABLE public.marketplace_plan_catalogue (
  code          text PRIMARY KEY CHECK (code ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  label         text NOT NULL CHECK (length(btrim(label)) BETWEEN 2 AND 80),
  monthly_minor bigint NOT NULL CHECK (monthly_minor >= 0),
  active        boolean NOT NULL DEFAULT true,
  position      integer NOT NULL DEFAULT 100
);

INSERT INTO public.marketplace_plan_catalogue (code, label, monthly_minor, position) VALUES
  ('free', 'Free', 0, 10),
  ('starter', 'Starter', 9900, 20),
  ('growth', 'Growth', 29900, 30)
ON CONFLICT (code) DO NOTHING;

CREATE TABLE public.marketplace_subscription_requests (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id    uuid NOT NULL,
  plan_code   text NOT NULL REFERENCES public.marketplace_plan_catalogue(code) ON DELETE RESTRICT,
  state       text NOT NULL DEFAULT 'pending' CHECK (state IN ('pending','approved','rejected')),
  note        text CHECK (note IS NULL OR length(note) <= 2000),
  reviewer_id uuid,
  revision    bigint NOT NULL DEFAULT 1 CHECK (revision > 0),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.marketplace_promotion_reviews (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id     uuid NOT NULL,
  title        text NOT NULL CHECK (length(btrim(title)) BETWEEN 3 AND 160),
  target_kind  text NOT NULL DEFAULT 'listing' CHECK (target_kind IN ('listing','business','category')),
  target_id    text,
  budget_minor bigint NOT NULL DEFAULT 0 CHECK (budget_minor >= 0),
  state        text NOT NULL DEFAULT 'pending' CHECK (state IN ('pending','approved','rejected')),
  note         text CHECK (note IS NULL OR length(note) <= 2000),
  reviewer_id  uuid,
  revision     bigint NOT NULL DEFAULT 1 CHECK (revision > 0),
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.marketplace_finance_ledger (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id         uuid NOT NULL,
  kind            text NOT NULL CHECK (kind IN ('credit','refund','adjustment')),
  amount_minor    bigint NOT NULL CHECK (amount_minor > 0),
  currency        text NOT NULL DEFAULT 'ZMW' CHECK (currency ~ '^[A-Z]{3}$'),
  reason          text NOT NULL CHECK (length(btrim(reason)) BETWEEN 5 AND 500),
  reference       text CHECK (reference IS NULL OR length(reference) <= 120),
  idempotency_key text NOT NULL UNIQUE CHECK (length(btrim(idempotency_key)) BETWEEN 8 AND 120),
  created_by      uuid,
  created_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX marketplace_finance_ledger_user
  ON public.marketplace_finance_ledger (user_id, created_at DESC);

CREATE TABLE public.marketplace_commission_entries (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id   uuid NOT NULL,
  amount_minor bigint NOT NULL CHECK (amount_minor >= 0),
  currency    text NOT NULL DEFAULT 'ZMW' CHECK (currency ~ '^[A-Z]{3}$'),
  source_kind text CHECK (source_kind IS NULL OR length(source_kind) <= 40),
  source_id   text,
  created_at  timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX marketplace_commission_seller
  ON public.marketplace_commission_entries (seller_id, created_at DESC);

-- ---------------------------------------------------------------------------
-- 7. Listing moderation state used by the public visibility policy
-- ---------------------------------------------------------------------------
CREATE TABLE public.marketplace_listing_moderation (
  listing_id text PRIMARY KEY,
  hidden     boolean NOT NULL DEFAULT false,
  reason     text CHECK (reason IS NULL OR length(reason) <= 500),
  revision   bigint NOT NULL DEFAULT 1 CHECK (revision > 0),
  updated_by uuid,
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- 8. RLS, grants and append-only guards
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  target text;
BEGIN
  FOREACH target IN ARRAY ARRAY[
    'marketplace_admin_settings',
    'marketplace_admin_categories',
    'marketplace_safety_requests',
    'marketplace_review_events',
    'marketplace_business_verifications',
    'marketplace_admin_restrictions',
    'marketplace_admin_user_notes',
    'marketplace_support_tickets',
    'marketplace_support_events',
    'marketplace_support_excerpts',
    'marketplace_plan_catalogue',
    'marketplace_subscription_requests',
    'marketplace_promotion_reviews',
    'marketplace_finance_ledger',
    'marketplace_commission_entries',
    'marketplace_listing_moderation'
  ] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', target);
    EXECUTE format('REVOKE ALL ON public.%I FROM public, anon, authenticated, service_role', target);
  END LOOP;
END;
$$;

CREATE FUNCTION public.admin_append_only()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  RAISE EXCEPTION 'This administrative record is append-only.'
    USING ERRCODE = '42501';
  RETURN NULL;
END;
$$;

CREATE TRIGGER marketplace_review_events_append_only
  BEFORE UPDATE OR DELETE ON public.marketplace_review_events
  FOR EACH ROW EXECUTE FUNCTION public.admin_append_only();

CREATE TRIGGER marketplace_finance_ledger_append_only
  BEFORE UPDATE OR DELETE ON public.marketplace_finance_ledger
  FOR EACH ROW EXECUTE FUNCTION public.admin_append_only();

CREATE TRIGGER marketplace_support_excerpts_append_only
  BEFORE UPDATE OR DELETE ON public.marketplace_support_excerpts
  FOR EACH ROW EXECUTE FUNCTION public.admin_append_only();

REVOKE ALL ON FUNCTION public.admin_append_only()
  FROM public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 9. Internal helpers (no client execute grants)
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.admin_role_of(p_user uuid)
RETURNS public.admin_role
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT m.role
    FROM public.marketplace_admin_memberships m
   WHERE m.user_id = p_user AND m.enabled
   LIMIT 1;
$$;

CREATE FUNCTION public.admin_is_owner()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT public.admin_role_of(auth.uid()) = 'owner';
$$;

CREATE FUNCTION public.admin_settings_row()
RETURNS public.marketplace_admin_settings
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT * FROM public.marketplace_admin_settings WHERE singleton;
$$;

-- Fails closed unless the caller is an enabled, aal2 member with the capability.
CREATE FUNCTION public.admin_require(p_capability text)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.' USING ERRCODE = '28000';
  END IF;
  IF NOT public.admin_has(p_capability) THEN
    RAISE EXCEPTION 'Capability % is not granted to this account.', p_capability
      USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE FUNCTION public.admin_audit(
  p_capability text,
  p_action text,
  p_target_kind text,
  p_target_id text,
  p_summary text,
  p_details jsonb DEFAULT '{}'::jsonb
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  INSERT INTO public.marketplace_admin_audit_log
    (actor_id, actor_role, capability, action, target_kind, target_id, summary, details)
  VALUES
    (auth.uid(), public.admin_role_of(auth.uid()), p_capability, p_action,
     p_target_kind, p_target_id, p_summary, coalesce(p_details, '{}'::jsonb));
END;
$$;

-- Hidden listings disappear from public reads only when enforcement is on.
CREATE FUNCTION public.moderation_hidden(p_listing text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT coalesce(
    (SELECT s.enforcement_enabled FROM public.marketplace_admin_settings s WHERE s.singleton),
    false
  ) AND EXISTS (
    SELECT 1 FROM public.marketplace_listing_moderation m
     WHERE m.listing_id = p_listing AND m.hidden
  );
$$;

DO $$
BEGIN
  IF to_regclass('public.listings') IS NOT NULL
     AND NOT EXISTS (
       SELECT 1 FROM pg_policies
        WHERE schemaname = 'public' AND tablename = 'listings'
          AND policyname = 'admin_listing_visibility'
     ) THEN
    EXECUTE $policy$
      CREATE POLICY admin_listing_visibility ON public.listings
        AS RESTRICTIVE FOR SELECT TO anon, authenticated
        USING (NOT public.moderation_hidden(id::text))
    $policy$;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_role_of(uuid) FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_is_owner() FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_settings_row() FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_require(text) FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_audit(text,text,text,text,text,jsonb) FROM public, anon, authenticated, service_role;
-- The restrictive listings policy calls this function as the querying role, so
-- anon and authenticated need EXECUTE. It reveals only whether one listing id is
-- moderated, never the settings row or the moderation record itself.
REVOKE ALL ON FUNCTION public.moderation_hidden(text) FROM public, service_role;
GRANT EXECUTE ON FUNCTION public.moderation_hidden(text) TO anon, authenticated;

COMMIT;

-- ============================================================================
-- Rollback (staging only, destroys operational records and ledger history):
--   begin;
--   drop policy if exists admin_listing_visibility on public.listings;
--   drop table if exists public.marketplace_listing_moderation;
--   drop table if exists public.marketplace_commission_entries;
--   drop table if exists public.marketplace_finance_ledger;
--   drop table if exists public.marketplace_promotion_reviews;
--   drop table if exists public.marketplace_subscription_requests;
--   drop table if exists public.marketplace_plan_catalogue;
--   drop table if exists public.marketplace_support_excerpts;
--   drop table if exists public.marketplace_support_events;
--   drop table if exists public.marketplace_support_tickets;
--   drop table if exists public.marketplace_admin_user_notes;
--   drop table if exists public.marketplace_admin_restrictions;
--   drop table if exists public.marketplace_business_verifications;
--   drop table if exists public.marketplace_review_events;
--   drop table if exists public.marketplace_safety_requests;
--   drop table if exists public.marketplace_admin_categories;
--   drop table if exists public.marketplace_admin_settings;
--   drop function if exists public.moderation_hidden(text);
--   drop function if exists public.admin_audit(text,text,text,text,text,jsonb);
--   drop function if exists public.admin_require(text);
--   drop function if exists public.admin_settings_row();
--   drop function if exists public.admin_is_owner();
--   drop function if exists public.admin_role_of(uuid);
--   drop function if exists public.admin_append_only();
--   commit;
-- Phase 1 objects (047) are intentionally left in place.
-- ============================================================================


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


-- ============================================================================
-- Control Centre Phase 2+ verification (READ ONLY)
-- Run in the staging SQL Editor after 049 and 050. Changes nothing.
-- ============================================================================

-- 1. Admin tables and RLS.
SELECT c.relname AS table_name,
       c.relrowsecurity AS rls_enabled,
       pg_get_userbyid(c.relowner) AS table_owner
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN (
    'marketplace_admin_settings', 'marketplace_admin_categories',
    'marketplace_safety_requests', 'marketplace_review_events',
    'marketplace_business_verifications', 'marketplace_admin_restrictions',
    'marketplace_admin_user_notes', 'marketplace_support_tickets',
    'marketplace_support_events', 'marketplace_support_excerpts',
    'marketplace_plan_catalogue', 'marketplace_subscription_requests',
    'marketplace_promotion_reviews', 'marketplace_finance_ledger',
    'marketplace_commission_entries', 'marketplace_listing_moderation'
  )
ORDER BY c.relname;
-- Expect 16 rows, every rls_enabled = true.

-- 2. No direct client grants on the new administrative tables.
SELECT table_name, grantee, string_agg(privilege_type, ', ' ORDER BY privilege_type) AS privileges
FROM information_schema.role_table_grants
WHERE table_schema = 'public'
  AND table_name IN (
    'marketplace_admin_settings', 'marketplace_admin_categories',
    'marketplace_safety_requests', 'marketplace_review_events',
    'marketplace_business_verifications', 'marketplace_admin_restrictions',
    'marketplace_admin_user_notes', 'marketplace_support_tickets',
    'marketplace_support_events', 'marketplace_support_excerpts',
    'marketplace_plan_catalogue', 'marketplace_subscription_requests',
    'marketplace_promotion_reviews', 'marketplace_finance_ledger',
    'marketplace_commission_entries', 'marketplace_listing_moderation'
  )
  AND grantee IN ('PUBLIC', 'anon', 'authenticated', 'service_role')
GROUP BY table_name, grantee
ORDER BY table_name, grantee;
-- Expect ZERO rows.

-- 3. Operational RPCs exist, are definer, and set an empty search_path.
SELECT p.proname AS function_name,
       pg_get_function_identity_arguments(p.oid) AS arguments,
       p.prosecdef AS security_definer,
       coalesce(array_to_string(p.proconfig, '; '), '<none>') AS function_settings
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'admin_query', 'admin_command', 'admin_support_thread',
    'admin_contact_reveal', 'admin_audit_export',
    'admin_role_of', 'admin_is_owner', 'admin_settings_row',
    'admin_require', 'admin_audit', 'moderation_hidden'
  )
ORDER BY p.proname;
-- Expect security_definer = true and search_path="" for every row.

-- 4. Client execute grants: only the intended RPCs, authenticated only.
SELECT p.proname AS function_name,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'admin_query', 'admin_command', 'admin_support_thread',
    'admin_contact_reveal', 'admin_audit_export'
  )
ORDER BY p.proname;
-- Expect anon=false and authenticated=true for all five.

-- 5. Defaults are fail-closed.
SELECT enforcement_enabled, finance_enabled, promotions_enabled,
       support_enabled, categories_version, low_risk_limit_minor,
       export_row_limit, revision
FROM public.marketplace_admin_settings;
-- Expect enforcement_enabled=false and finance_enabled=false.

-- 6. Seed data.
SELECT count(*) AS categories FROM public.marketplace_admin_categories;
SELECT code, label, monthly_minor, active FROM public.marketplace_plan_catalogue ORDER BY position;
-- Expect 12 categories and three plans.

-- 7. Append-only triggers.
SELECT c.relname AS table_name, t.tgname AS trigger_name
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN ('marketplace_review_events', 'marketplace_finance_ledger', 'marketplace_support_excerpts')
  AND NOT t.tgisinternal
ORDER BY c.relname;
-- Expect one append-only trigger per table.

-- 8. Public listing visibility policy exists and is restrictive.
SELECT polname, polpermissive, pg_get_expr(polqual, polrelid) AS using_expression
FROM pg_policy pol
JOIN pg_class c ON c.oid = pol.polrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relname = 'listings' AND polname = 'admin_listing_visibility';
-- Expect one restrictive policy referencing moderation_hidden.

-- 8b. Only the policy helper is callable by clients.
SELECT has_function_privilege('anon', 'public.moderation_hidden(text)', 'EXECUTE') AS anon_policy_helper,
       has_function_privilege('authenticated', 'public.moderation_hidden(text)', 'EXECUTE') AS authenticated_policy_helper,
       has_function_privilege('anon', 'public.admin_settings_row()', 'EXECUTE') AS anon_settings_row,
       has_function_privilege('authenticated', 'public.admin_audit(text,text,text,text,text,jsonb)', 'EXECUTE') AS authenticated_audit_write;
-- Expect true, true, false, false.

-- 9. Revision column on memberships (used by staff management).
SELECT column_name, data_type, column_default
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name = 'marketplace_admin_memberships'
  AND column_name = 'revision';
-- Expect bigint, default 1.

-- 10. Capability matrix must still match Phase 1.
SELECT role, count(*) AS capabilities
FROM public.marketplace_admin_capabilities
GROUP BY role
ORDER BY role;
-- Expected: owner 26, administrator 23, moderator 9, support 9, finance 12.

-- 11. No section RPC should be executable by anon.
DO $$
DECLARE
  bad integer;
BEGIN
  SELECT count(*) INTO bad
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname IN ('admin_query','admin_command','admin_support_thread','admin_contact_reveal','admin_audit_export')
    AND has_function_privilege('anon', p.oid, 'EXECUTE');
  IF bad > 0 THEN
    RAISE EXCEPTION 'FINDING: % operational RPC(s) are executable by anon', bad;
  END IF;
  RAISE NOTICE 'OK: no operational RPC is executable by anon';
END;
$$;
