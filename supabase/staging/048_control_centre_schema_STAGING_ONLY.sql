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
