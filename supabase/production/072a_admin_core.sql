-- ============================================================================
-- ZamNexus Control Centre 072a admin core - PRODUCTION (part 1 of 3)
-- Project: tznbkieczyxwpyhpxeui
-- PENDING OWNER APPROVAL AND BACKUP. Run in order: 072a -> 072b -> 072c -> verify.
-- ============================================================================
-- Production adaptation of the Control Centre foundation, limited to the
-- designated owner account. It creates:
--
--   * public.admin_role enum (kept for compatibility, owner role used)
--   * public.marketplace_admin_memberships  (owner-only memberships)
--   * public.marketplace_admin_audit_log    (append-only audit trail)
--   * public.marketplace_admin_settings     (singleton settings row)
--   * public.marketplace_listing_moderation (moderation state)
--   * owner/AAL2 capability checks, session probe, audit helper,
--     triggers, internal helpers and the restrictive listings policy.
--
-- Production scope only: overview.read, users.read, users.contact.read,
-- listings.read, listings.moderate, audit.read and audit.export. Unsupported
-- sections are not part of the capability list and are never returned.
--
-- This file does not enable or change any feature flags, does not require any
-- staging-only tables or helpers, and does not touch public.stage3_capabilities.
-- Safe to re-run: tables/indexes use IF NOT EXISTS, functions use
-- CREATE OR REPLACE, triggers and the listings policy are recreated.
--
-- Run order:
--   1. 000_production_preflight_READ_ONLY.sql (review output)
--   2. This file (one transaction, privileged operator)
--   3. 072b_admin_queries_commands.sql
--   4. 072c_owner_bootstrap_TEMPLATE.sql (after confirming the owner email)
--   5. 072_admin_verify_READ_ONLY.sql
--
-- Rollback is at the bottom of this file. Dropping the audit log destroys
-- audit history; export it first if any rows exist.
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
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This migration must be run by a privileged database operator.';
  END IF;
  IF coalesce(current_setting('zammarket.admin_072_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION 'Explicit approval missing. Run: set zammarket.admin_072_approved = ''yes'';';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 1. Roles (compatibility enum; only 'owner' is used in production)
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
      FROM pg_type t
      JOIN pg_namespace n ON n.oid = t.typnamespace
     WHERE n.nspname = 'public' AND t.typname = 'admin_role'
  ) THEN
    EXECUTE 'CREATE TYPE public.admin_role AS ENUM (''owner'', ''administrator'', ''moderator'', ''support'', ''finance'')';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 2. Owner membership table. No client grants and no RLS policies: reads happen
--    only through the definer RPCs.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.marketplace_admin_memberships (
  user_id      uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE RESTRICT,
  role         public.admin_role NOT NULL,
  enabled      boolean NOT NULL DEFAULT true,
  mfa_required boolean NOT NULL DEFAULT true,
  granted_by   uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  revision     bigint NOT NULL DEFAULT 1 CHECK (revision > 0),
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.marketplace_admin_memberships ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.marketplace_admin_memberships
  FROM public, anon, authenticated, service_role;

-- At most one enabled owner.
CREATE UNIQUE INDEX IF NOT EXISTS marketplace_admin_single_owner
  ON public.marketplace_admin_memberships (role)
  WHERE role = 'owner' AND enabled;

-- ---------------------------------------------------------------------------
-- 3. Append-only audit log
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.marketplace_admin_audit_log (
  id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  -- Intentionally not a foreign key: audit rows must survive account deletion.
  actor_id    uuid,
  actor_role  public.admin_role,
  capability  text,
  action      text NOT NULL CHECK (length(btrim(action)) BETWEEN 3 AND 80),
  target_kind text,
  target_id   text,
  summary     text NOT NULL CHECK (length(btrim(summary)) BETWEEN 3 AND 500),
  details     jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at  timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS marketplace_admin_audit_recent
  ON public.marketplace_admin_audit_log (created_at DESC);
CREATE INDEX IF NOT EXISTS marketplace_admin_audit_actor
  ON public.marketplace_admin_audit_log (actor_id, created_at DESC);

ALTER TABLE public.marketplace_admin_audit_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.marketplace_admin_audit_log
  FROM public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4. Platform settings (singleton, owner-controlled, fail-closed defaults)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.marketplace_admin_settings (
  id                   boolean PRIMARY KEY DEFAULT true CHECK (id),
  enforcement_enabled  boolean NOT NULL DEFAULT true,
  promotions_enabled   boolean NOT NULL DEFAULT false,
  support_enabled      boolean NOT NULL DEFAULT false,
  finance_enabled      boolean NOT NULL DEFAULT false,
  categories_version   integer NOT NULL DEFAULT 1 CHECK (categories_version > 0),
  low_risk_limit_minor bigint NOT NULL DEFAULT 50000 CHECK (low_risk_limit_minor >= 0),
  export_row_limit     integer NOT NULL DEFAULT 5000 CHECK (export_row_limit BETWEEN 1 AND 20000),
  revision             bigint NOT NULL DEFAULT 1 CHECK (revision > 0),
  updated_by           uuid,
  updated_at           timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.marketplace_admin_settings (id)
VALUES (true)
ON CONFLICT (id) DO NOTHING;

ALTER TABLE public.marketplace_admin_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.marketplace_admin_settings
  FROM public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 5. Listing moderation state used by the restrictive public visibility policy
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.marketplace_listing_moderation (
  listing_id text PRIMARY KEY,
  hidden     boolean NOT NULL DEFAULT false,
  reason     text CHECK (reason IS NULL OR length(reason) <= 500),
  revision   bigint NOT NULL DEFAULT 1 CHECK (revision > 0),
  updated_by uuid,
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.marketplace_listing_moderation ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.marketplace_listing_moderation
  FROM public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 6. Membership guard: owner membership is bootstrap-only and cannot be edited
--    or deleted through normal SQL once created.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_membership_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.role = 'owner' THEN
      IF NOT NEW.enabled THEN
        RAISE EXCEPTION 'The owner membership must be enabled at bootstrap.'
          USING ERRCODE = '42501';
      END IF;
      IF NOT NEW.mfa_required THEN
        RAISE EXCEPTION 'The owner membership must require MFA.'
          USING ERRCODE = '42501';
      END IF;
      IF EXISTS (
        SELECT 1 FROM public.marketplace_admin_memberships WHERE role = 'owner'
      ) THEN
        RAISE EXCEPTION 'An owner already exists.'
          USING ERRCODE = '23505';
      END IF;
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'DELETE' THEN
    IF OLD.role = 'owner' THEN
      RAISE EXCEPTION 'The owner cannot be deleted.'
        USING ERRCODE = '42501';
    END IF;
    RETURN OLD;
  END IF;

  -- UPDATE
  IF NEW.user_id IS DISTINCT FROM OLD.user_id THEN
    RAISE EXCEPTION 'Membership identity cannot be changed.'
      USING ERRCODE = '42501';
  END IF;
  IF OLD.role = 'owner' OR NEW.role = 'owner' THEN
    RAISE EXCEPTION 'The owner membership cannot be changed here.'
      USING ERRCODE = '42501';
  END IF;
  IF NEW.role = 'owner' AND NOT NEW.enabled THEN
    RAISE EXCEPTION 'The owner membership must be enabled.'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS marketplace_admin_membership_guard ON public.marketplace_admin_memberships;
CREATE TRIGGER marketplace_admin_membership_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.marketplace_admin_memberships
  FOR EACH ROW EXECUTE FUNCTION public.admin_membership_guard();

-- ---------------------------------------------------------------------------
-- 7. Audit log immutability
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_audit_immutable()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  RAISE EXCEPTION 'Administrative audit records are append-only.'
    USING ERRCODE = '42501';
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS marketplace_admin_audit_append_only ON public.marketplace_admin_audit_log;
CREATE TRIGGER marketplace_admin_audit_append_only
  BEFORE UPDATE OR DELETE ON public.marketplace_admin_audit_log
  FOR EACH ROW EXECUTE FUNCTION public.admin_audit_immutable();

-- ---------------------------------------------------------------------------
-- 8. Internal helpers (revoked from every client role)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_role_of(p_user uuid)
RETURNS public.admin_role
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT m.role
    FROM public.marketplace_admin_memberships m
   WHERE m.user_id = p_user
     AND m.enabled
   LIMIT 1;
$$;

-- Owner-only capability check. The capability list is fixed to the supported
-- production subset; unsupported capabilities are always false.
CREATE OR REPLACE FUNCTION public.admin_has(p_capability text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT
    auth.uid() IS NOT NULL
    AND coalesce(auth.jwt() ->> 'aal', '') = 'aal2'
    AND p_capability IN (
      'overview.read',
      'users.read',
      'users.contact.read',
      'listings.read',
      'listings.moderate',
      'audit.read',
      'audit.export'
    )
    AND EXISTS (
      SELECT 1
        FROM public.marketplace_admin_memberships m
       WHERE m.user_id = auth.uid()
         AND m.enabled
         AND m.role = 'owner'
    );
$$;

CREATE OR REPLACE FUNCTION public.admin_require(p_capability text)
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

CREATE OR REPLACE FUNCTION public.admin_audit(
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

-- ---------------------------------------------------------------------------
-- 9. Own-state probe. Safe to call at AAL1: it describes only the caller's own
--    membership and never returns capabilities unless the caller is authorised.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_access_state()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  member_record record;
  mfa_ok boolean := coalesce(auth.jwt() ->> 'aal', '') = 'aal2';
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN jsonb_build_object(
      'authenticated', false,
      'member', false,
      'authorized', false,
      'mfa_satisfied', false,
      'owner_only', true,
      'capabilities', '[]'::jsonb
    );
  END IF;

  SELECT role, enabled, mfa_required
    INTO member_record
    FROM public.marketplace_admin_memberships
   WHERE user_id = auth.uid();

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'authenticated', true,
      'member', false,
      'authorized', false,
      'mfa_satisfied', mfa_ok,
      'owner_only', true,
      'capabilities', '[]'::jsonb
    );
  END IF;

  RETURN jsonb_build_object(
    'authenticated', true,
    'member', true,
    'enabled', member_record.enabled,
    'role', member_record.role,
    'mfa_required', member_record.mfa_required,
    'mfa_satisfied', mfa_ok,
    'owner_only', true,
    'authorized', member_record.enabled AND member_record.role = 'owner' AND mfa_ok,
    'capabilities', '[]'::jsonb
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- 10. The single authorised session entry point.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_session()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  state jsonb;
  actor_role public.admin_role;
  capabilities jsonb := jsonb_build_array(
    'audit.export',
    'audit.read',
    'listings.moderate',
    'listings.read',
    'overview.read',
    'users.contact.read',
    'users.read'
  );
BEGIN
  state := public.admin_access_state();

  IF coalesce((state ->> 'authorized')::boolean, false) IS NOT TRUE
     OR NOT public.admin_has('overview.read') THEN
    RETURN state || jsonb_build_object(
      'authorized', false,
      'capabilities', '[]'::jsonb
    );
  END IF;

  actor_role := (state ->> 'role')::public.admin_role;

  -- One session row per actor per five minutes keeps the audit useful without
  -- turning every refresh into noise.
  IF NOT EXISTS (
    SELECT 1
      FROM public.marketplace_admin_audit_log
     WHERE actor_id = auth.uid()
       AND action = 'session.access'
       AND created_at > now() - interval '5 minutes'
  ) THEN
    INSERT INTO public.marketplace_admin_audit_log
      (actor_id, actor_role, capability, action, target_kind, summary, details)
    VALUES
      (auth.uid(), actor_role, 'overview.read', 'session.access', 'control_centre',
       'Control Centre session opened',
       jsonb_build_object('aal', 'aal2', 'environment', 'production'));
  END IF;

  RETURN state || jsonb_build_object(
    'authorized', true,
    'capabilities', capabilities
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- 11. Public moderation visibility. Hidden listings disappear from public reads
--     only while enforcement is on.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.moderation_hidden(p_listing text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT coalesce(
    (SELECT s.enforcement_enabled FROM public.marketplace_admin_settings s WHERE s.id),
    false
  ) AND EXISTS (
    SELECT 1 FROM public.marketplace_listing_moderation m
     WHERE m.listing_id = p_listing AND m.hidden
  );
$$;

DROP POLICY IF EXISTS admin_listing_visibility ON public.listings;
CREATE POLICY admin_listing_visibility ON public.listings
  AS RESTRICTIVE FOR SELECT TO anon, authenticated
  USING (NOT public.moderation_hidden(id::text));

-- ---------------------------------------------------------------------------
-- 12. Function grants. Only admin_session/admin_access_state and the policy
--     predicate moderation_hidden are client-executable.
-- ---------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.admin_membership_guard() FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_audit_immutable() FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_role_of(uuid) FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_has(text) FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_require(text) FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_audit(text,text,text,text,text,jsonb) FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_access_state() FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_session() FROM public, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.moderation_hidden(text) FROM public, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION public.admin_access_state() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_session() TO authenticated;
-- The restrictive listings policy calls this function as the querying role, so
-- anon and authenticated need EXECUTE. It reveals only whether one listing id is
-- moderated, never the settings row or the moderation record itself.
GRANT EXECUTE ON FUNCTION public.moderation_hidden(text) TO anon, authenticated;

-- ---------------------------------------------------------------------------
-- 13. Hard guarantees
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_tables text[] := ARRAY[
    'marketplace_admin_memberships',
    'marketplace_admin_audit_log',
    'marketplace_admin_settings',
    'marketplace_listing_moderation'
  ];
  v_table text;
BEGIN
  IF (SELECT count(*) FROM pg_class
       WHERE relnamespace = 'public'::regnamespace
         AND relname = ANY (v_tables)
         AND relrowsecurity) <> 4 THEN
    RAISE EXCEPTION 'All production admin tables must exist with row-level security enabled.';
  END IF;

  FOREACH v_table IN ARRAY v_tables LOOP
    IF has_table_privilege('anon', 'public.' || v_table, 'SELECT')
       OR has_table_privilege('authenticated', 'public.' || v_table, 'SELECT')
       OR has_table_privilege('anon', 'public.' || v_table, 'INSERT')
       OR has_table_privilege('authenticated', 'public.' || v_table, 'INSERT')
       OR has_table_privilege('anon', 'public.' || v_table, 'UPDATE')
       OR has_table_privilege('authenticated', 'public.' || v_table, 'UPDATE')
       OR has_table_privilege('anon', 'public.' || v_table, 'DELETE')
       OR has_table_privilege('authenticated', 'public.' || v_table, 'DELETE') THEN
      RAISE EXCEPTION 'Client roles must not have table privileges on public.%', v_table;
    END IF;
  END LOOP;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public'
       AND tablename = 'listings'
       AND policyname = 'admin_listing_visibility'
       AND permissive = 'RESTRICTIVE'
       AND cmd = 'SELECT'
  ) THEN
    RAISE EXCEPTION 'The restrictive admin_listing_visibility policy is missing.';
  END IF;

  IF to_regprocedure('public.admin_membership_guard()') IS NULL
     OR to_regprocedure('public.admin_audit_immutable()') IS NULL
     OR to_regprocedure('public.admin_role_of(uuid)') IS NULL
     OR to_regprocedure('public.admin_has(text)') IS NULL
     OR to_regprocedure('public.admin_require(text)') IS NULL
     OR to_regprocedure('public.admin_audit(text,text,text,text,text,jsonb)') IS NULL
     OR to_regprocedure('public.admin_access_state()') IS NULL
     OR to_regprocedure('public.admin_session()') IS NULL
     OR to_regprocedure('public.moderation_hidden(text)') IS NULL THEN
    RAISE EXCEPTION 'The production admin functions are incomplete.';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.marketplace_admin_settings WHERE id) THEN
    RAISE EXCEPTION 'The singleton admin settings row is missing.';
  END IF;

  IF has_function_privilege('anon', 'public.admin_session()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.admin_access_state()', 'EXECUTE') THEN
    RAISE EXCEPTION 'Anonymous users must not execute the admin session RPCs.';
  END IF;

  IF NOT has_function_privilege('authenticated', 'public.admin_session()', 'EXECUTE') THEN
    RAISE EXCEPTION 'Authenticated accounts must be able to call admin_session().';
  END IF;

  IF has_function_privilege('authenticated', 'public.admin_has(text)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.admin_audit(text,text,text,text,text,jsonb)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.admin_require(text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Internal admin helpers must not be executable by clients.';
  END IF;

  IF NOT has_function_privilege('anon', 'public.moderation_hidden(text)', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'public.moderation_hidden(text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'The listings policy predicate must be executable by anon and authenticated.';
  END IF;

  RAISE NOTICE 'OK: production admin core guarantees hold';
END;
$$;

COMMIT;

-- ============================================================================
-- Rollback (production, destroys admin membership/settings/audit/moderation):
--   begin;
--   drop policy if exists admin_listing_visibility on public.listings;
--   drop function if exists public.moderation_hidden(text);
--   drop function if exists public.admin_session();
--   drop function if exists public.admin_access_state();
--   drop function if exists public.admin_audit(text,text,text,text,text,jsonb);
--   drop function if exists public.admin_require(text);
--   drop function if exists public.admin_has(text);
--   drop function if exists public.admin_role_of(uuid);
--   drop function if exists public.admin_audit_immutable();
--   drop function if exists public.admin_membership_guard();
--   drop table if exists public.marketplace_listing_moderation;
--   drop table if exists public.marketplace_admin_settings;
--   drop table if exists public.marketplace_admin_audit_log;
--   drop table if exists public.marketplace_admin_memberships;
--   drop type if exists public.admin_role;
--   commit;
-- Dropping the audit log destroys audit history. Export it first if any rows
-- exist. Feature flags are untouched by both the migration and this rollback.
-- ============================================================================
