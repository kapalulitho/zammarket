-- ============================================================================
-- ZamNexus Control Centre — Phase 1 foundation
-- STAGING ONLY. DO NOT RUN AGAINST PRODUCTION.
-- ============================================================================
-- Creates the role enum, role-aware memberships, capability matrix, append-only
-- audit log, owner/last-owner guards and the four Phase 1 RPCs. It enables no
-- section operation, no moderation, no finance and no user mutation.
--
-- Run order:
--   1. 047_control_centre_phase1_PREFLIGHT_READ_ONLY.sql
--   2. This file, as ONE transaction, in the staging Supabase SQL Editor.
--   3. 047_control_centre_owner_bootstrap_TEMPLATE.sql (after editing the UUID)
--   4. 047_control_centre_phase1_VERIFY_READ_ONLY.sql
--
-- The explicit session flag is intentional. A copied file cannot be run by
-- accident, and the staging marker keeps this away from a production project.
-- ============================================================================

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- ---------------------------------------------------------------------------
-- 0. Staging-only, explicit-approval, single-run guards
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF to_regclass('public.business_organisations') IS NULL THEN
    RAISE EXCEPTION
      'Phase 1 is staging-only: public.business_organisations (staging marker 022) is missing.';
  END IF;
  IF coalesce(current_setting('zammarket.admin_phase1_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION
      'Explicit approval missing. Run: set zammarket.admin_phase1_approved = ''yes'';';
  END IF;
  IF to_regclass('public.marketplace_admin_memberships') IS NOT NULL THEN
    RAISE EXCEPTION
      'Phase 1 admin objects already exist. Run the verification script instead of re-applying.';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'Phase 1 must be run by a privileged database operator.';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 1. Roles
-- ---------------------------------------------------------------------------
CREATE TYPE public.admin_role AS ENUM (
  'owner',
  'administrator',
  'moderator',
  'support',
  'finance'
);

-- ---------------------------------------------------------------------------
-- 2. Membership table. No client grants and no RLS policies: reads happen only
--    through the definer RPCs at the bottom of this file.
-- ---------------------------------------------------------------------------
CREATE TABLE public.marketplace_admin_memberships (
  user_id      uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE RESTRICT,
  role         public.admin_role NOT NULL,
  enabled      boolean NOT NULL DEFAULT false,
  mfa_required boolean NOT NULL DEFAULT true,
  granted_by   uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  revision     bigint NOT NULL DEFAULT 1,
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.marketplace_admin_memberships ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.marketplace_admin_memberships
  FROM public, anon, authenticated, service_role;

-- At most one enabled owner. The guard trigger is stricter and prevents even a
-- second disabled owner row.
CREATE UNIQUE INDEX marketplace_admin_single_owner
  ON public.marketplace_admin_memberships (role)
  WHERE role = 'owner' AND enabled;

-- ---------------------------------------------------------------------------
-- 3. Capability matrix. Authority lives here, not in the browser.
-- ---------------------------------------------------------------------------
CREATE TABLE public.marketplace_admin_capabilities (
  role       public.admin_role NOT NULL,
  capability text NOT NULL CHECK (capability IN (
    'overview.read',
    'users.read',
    'users.contact.read',
    'users.restrict',
    'businesses.read',
    'businesses.verify',
    'listings.read',
    'listings.moderate',
    'categories.read',
    'categories.write',
    'promotions.read',
    'promotions.review',
    'finance.read',
    'finance.manage',
    'reports.read',
    'reports.resolve',
    'support.read',
    'support.reply',
    'support.excerpt.read',
    'staff.read',
    'staff.manage',
    'settings.read',
    'settings.write',
    'audit.read',
    'audit.export',
    'owner.transfer'
  )),
  PRIMARY KEY (role, capability)
);

ALTER TABLE public.marketplace_admin_capabilities ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.marketplace_admin_capabilities
  FROM public, anon, authenticated, service_role;

INSERT INTO public.marketplace_admin_capabilities (role, capability) VALUES
  -- OWNER: every capability.
  ('owner', 'overview.read'),
  ('owner', 'users.read'),
  ('owner', 'users.contact.read'),
  ('owner', 'users.restrict'),
  ('owner', 'businesses.read'),
  ('owner', 'businesses.verify'),
  ('owner', 'listings.read'),
  ('owner', 'listings.moderate'),
  ('owner', 'categories.read'),
  ('owner', 'categories.write'),
  ('owner', 'promotions.read'),
  ('owner', 'promotions.review'),
  ('owner', 'finance.read'),
  ('owner', 'finance.manage'),
  ('owner', 'reports.read'),
  ('owner', 'reports.resolve'),
  ('owner', 'support.read'),
  ('owner', 'support.reply'),
  ('owner', 'support.excerpt.read'),
  ('owner', 'staff.read'),
  ('owner', 'staff.manage'),
  ('owner', 'settings.read'),
  ('owner', 'settings.write'),
  ('owner', 'audit.read'),
  ('owner', 'audit.export'),
  ('owner', 'owner.transfer'),

  -- ADMINISTRATOR: operations, no ownership transfer, no audit export and no
  -- finance mutation without a separate owner approval path.
  ('administrator', 'overview.read'),
  ('administrator', 'users.read'),
  ('administrator', 'users.contact.read'),
  ('administrator', 'users.restrict'),
  ('administrator', 'businesses.read'),
  ('administrator', 'businesses.verify'),
  ('administrator', 'listings.read'),
  ('administrator', 'listings.moderate'),
  ('administrator', 'categories.read'),
  ('administrator', 'categories.write'),
  ('administrator', 'promotions.read'),
  ('administrator', 'promotions.review'),
  ('administrator', 'finance.read'),
  ('administrator', 'reports.read'),
  ('administrator', 'reports.resolve'),
  ('administrator', 'support.read'),
  ('administrator', 'support.reply'),
  ('administrator', 'support.excerpt.read'),
  ('administrator', 'staff.read'),
  ('administrator', 'staff.manage'),
  ('administrator', 'settings.read'),
  ('administrator', 'settings.write'),
  ('administrator', 'audit.read'),

  -- MODERATOR: content and report work, no finance, staff, settings or support
  -- inbox, and no ownership change.
  ('moderator', 'overview.read'),
  ('moderator', 'users.read'),
  ('moderator', 'users.restrict'),
  ('moderator', 'businesses.read'),
  ('moderator', 'listings.read'),
  ('moderator', 'listings.moderate'),
  ('moderator', 'categories.read'),
  ('moderator', 'reports.read'),
  ('moderator', 'reports.resolve'),

  -- SUPPORT: intake, replies and case-scoped excerpts. No enforcement.
  ('support', 'overview.read'),
  ('support', 'users.read'),
  ('support', 'businesses.read'),
  ('support', 'listings.read'),
  ('support', 'categories.read'),
  ('support', 'reports.read'),
  ('support', 'support.read'),
  ('support', 'support.reply'),
  ('support', 'support.excerpt.read'),

  -- FINANCE: revenue and billing support. No content enforcement or role change.
  ('finance', 'overview.read'),
  ('finance', 'users.read'),
  ('finance', 'businesses.read'),
  ('finance', 'listings.read'),
  ('finance', 'categories.read'),
  ('finance', 'promotions.read'),
  ('finance', 'promotions.review'),
  ('finance', 'finance.read'),
  ('finance', 'finance.manage'),
  ('finance', 'reports.read'),
  ('finance', 'support.read'),
  ('finance', 'support.reply');

-- ---------------------------------------------------------------------------
-- 4. Append-only audit log
-- ---------------------------------------------------------------------------
CREATE TABLE public.marketplace_admin_audit_log (
  id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  -- Intentionally not a foreign key: audit rows must survive account deletion
  -- and must never be rewritten by an ON DELETE action.
  actor_id      uuid,
  actor_role    public.admin_role,
  capability    text,
  action        text NOT NULL CHECK (length(btrim(action)) BETWEEN 3 AND 80),
  target_kind   text,
  target_id     text,
  summary       text NOT NULL CHECK (length(btrim(summary)) BETWEEN 3 AND 500),
  details       jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at    timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX marketplace_admin_audit_recent
  ON public.marketplace_admin_audit_log (created_at DESC);
CREATE INDEX marketplace_admin_audit_actor
  ON public.marketplace_admin_audit_log (actor_id, created_at DESC);

ALTER TABLE public.marketplace_admin_audit_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.marketplace_admin_audit_log
  FROM public, anon, authenticated, service_role;

CREATE FUNCTION public.admin_audit_immutable()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  RAISE EXCEPTION 'Administrative audit records are append-only.'
    USING ERRCODE = '42501';
  RETURN NULL;
END;
$$;

CREATE TRIGGER marketplace_admin_audit_append_only
  BEFORE UPDATE OR DELETE ON public.marketplace_admin_audit_log
  FOR EACH ROW EXECUTE FUNCTION public.admin_audit_immutable();

REVOKE ALL ON FUNCTION public.admin_audit_immutable()
  FROM public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 5. Owner / last-owner guard
--    Normal writes are blocked. Only the transaction-local transfer flag set by
--    admin_transfer_owner() or the documented recovery script can move ownership.
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.admin_membership_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  transfer_allowed boolean :=
    coalesce(current_setting('zammarket.admin_owner_transfer', true), '') = 'yes';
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
        RAISE EXCEPTION 'An owner already exists. Use admin_transfer_owner().'
          USING ERRCODE = '23505';
      END IF;
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'DELETE' THEN
    IF OLD.role = 'owner' AND NOT transfer_allowed THEN
      RAISE EXCEPTION 'The owner cannot be deleted. Use admin_transfer_owner().'
        USING ERRCODE = '42501';
    END IF;
    RETURN OLD;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.user_id IS DISTINCT FROM OLD.user_id AND NOT transfer_allowed THEN
      RAISE EXCEPTION 'Membership identity cannot be changed.'
        USING ERRCODE = '42501';
    END IF;
    IF OLD.role = 'owner' AND NOT transfer_allowed THEN
      RAISE EXCEPTION 'The owner row cannot be changed. Use admin_transfer_owner().'
        USING ERRCODE = '42501';
    END IF;
    IF NEW.role = 'owner' AND OLD.role IS DISTINCT FROM 'owner' AND NOT transfer_allowed THEN
      RAISE EXCEPTION 'Ownership changes require admin_transfer_owner().'
        USING ERRCODE = '42501';
    END IF;
    IF NEW.role = 'owner' AND NOT NEW.enabled THEN
      RAISE EXCEPTION 'The owner membership cannot be disabled.'
        USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER marketplace_admin_membership_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.marketplace_admin_memberships
  FOR EACH ROW EXECUTE FUNCTION public.admin_membership_guard();

REVOKE ALL ON FUNCTION public.admin_membership_guard()
  FROM public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 6. Capability check. Internal only; not granted to any client role.
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.admin_has(p_capability text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT
    auth.uid() IS NOT NULL
    AND coalesce(auth.jwt() ->> 'aal', '') = 'aal2'
    AND EXISTS (
      SELECT 1
        FROM public.marketplace_admin_memberships m
        JOIN public.marketplace_admin_capabilities c ON c.role = m.role
       WHERE m.user_id = auth.uid()
         AND m.enabled
         AND c.capability = p_capability
    );
$$;

REVOKE ALL ON FUNCTION public.admin_has(text) FROM public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 7. Own-state probe. Safe to call at aal1: it only describes the caller's own
--    membership and never returns capabilities unless the caller is authorised.
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.admin_access_state()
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
    'authorized', member_record.enabled AND mfa_ok,
    'capabilities', '[]'::jsonb
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_access_state() FROM public, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_access_state() TO authenticated;

-- ---------------------------------------------------------------------------
-- 8. The single authorised session entry point.
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.admin_session()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  state jsonb;
  capabilities jsonb;
  actor_role public.admin_role;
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

  SELECT coalesce(jsonb_agg(c.capability ORDER BY c.capability), '[]'::jsonb)
    INTO capabilities
    FROM public.marketplace_admin_memberships m
    JOIN public.marketplace_admin_capabilities c ON c.role = m.role
   WHERE m.user_id = auth.uid()
     AND m.enabled;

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
       jsonb_build_object('aal', 'aal2', 'environment', 'staging'));
  END IF;

  RETURN state || jsonb_build_object(
    'authorized', true,
    'capabilities', capabilities
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_session() FROM public, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_session() TO authenticated;

-- ---------------------------------------------------------------------------
-- 9. Ownership transfer. The only ownership-changing RPC.
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.admin_transfer_owner(
  p_new_owner uuid,
  p_confirmation text,
  p_note text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  caller_role public.admin_role;
  changed integer := 0;
BEGIN
  IF caller IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.' USING ERRCODE = '28000';
  END IF;
  IF coalesce(auth.jwt() ->> 'aal', '') <> 'aal2' THEN
    RAISE EXCEPTION 'MFA level 2 is required to transfer ownership.' USING ERRCODE = '42501';
  END IF;
  IF p_confirmation IS DISTINCT FROM 'TRANSFER OWNER' THEN
    RAISE EXCEPTION 'Type TRANSFER OWNER exactly to confirm.' USING ERRCODE = '22023';
  END IF;
  IF p_note IS NULL OR length(btrim(p_note)) NOT BETWEEN 10 AND 2000 THEN
    RAISE EXCEPTION 'An audit note of 10 to 2000 characters is required.' USING ERRCODE = '22023';
  END IF;

  SELECT role
    INTO caller_role
    FROM public.marketplace_admin_memberships
   WHERE user_id = caller AND enabled
   FOR UPDATE;

  IF caller_role IS DISTINCT FROM 'owner' THEN
    RAISE EXCEPTION 'Only the current owner may transfer ownership.' USING ERRCODE = '42501';
  END IF;
  IF p_new_owner IS NULL OR p_new_owner = caller THEN
    RAISE EXCEPTION 'Choose a different staff member as the new owner.' USING ERRCODE = '22023';
  END IF;
  IF NOT EXISTS (
    SELECT 1
      FROM public.marketplace_admin_memberships
     WHERE user_id = p_new_owner
       AND enabled
       AND role IN ('administrator', 'moderator', 'support', 'finance')
  ) THEN
    RAISE EXCEPTION 'The new owner must be an enabled staff member.' USING ERRCODE = '22023';
  END IF;

  PERFORM set_config('zammarket.admin_owner_transfer', 'yes', true);

  UPDATE public.marketplace_admin_memberships
     SET role = 'administrator', revision = revision + 1, updated_at = now()
   WHERE user_id = caller AND role = 'owner';

  UPDATE public.marketplace_admin_memberships
     SET role = 'owner', enabled = true, mfa_required = true,
         revision = revision + 1, updated_at = now()
   WHERE user_id = p_new_owner AND enabled;

  GET DIAGNOSTICS changed = ROW_COUNT;
  IF changed <> 1 THEN
    RAISE EXCEPTION 'Ownership transfer could not be confirmed.' USING ERRCODE = '40000';
  END IF;

  PERFORM set_config('zammarket.admin_owner_transfer', 'no', true);

  INSERT INTO public.marketplace_admin_audit_log
    (actor_id, actor_role, capability, action, target_kind, target_id, summary, details)
  VALUES
    (caller, 'owner', 'owner.transfer', 'owner.transfer', 'admin_membership',
     p_new_owner::text, 'Ownership transferred by the current owner',
     jsonb_build_object('previous_owner', caller, 'new_owner', p_new_owner, 'note', btrim(p_note)));

  RETURN jsonb_build_object(
    'transferred', true,
    'previous_owner', caller,
    'new_owner', p_new_owner
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_transfer_owner(uuid, text, text)
  FROM public, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_transfer_owner(uuid, text, text) TO authenticated;

COMMIT;

-- ============================================================================
-- After commit: run the owner bootstrap template, then the verification script.
-- Rollback (staging only, before any staff data exists):
--   begin;
--   drop function if exists public.admin_transfer_owner(uuid,text,text);
--   drop function if exists public.admin_session();
--   drop function if exists public.admin_access_state();
--   drop function if exists public.admin_has(text);
--   drop table if exists public.marketplace_admin_audit_log;
--   drop function if exists public.admin_audit_immutable();
--   drop function if exists public.admin_membership_guard();
--   drop table if exists public.marketplace_admin_capabilities;
--   drop table if exists public.marketplace_admin_memberships;
--   drop type if exists public.admin_role;
--   commit;
-- Dropping the audit log destroys audit history. Export it first if any exists.
-- ============================================================================
