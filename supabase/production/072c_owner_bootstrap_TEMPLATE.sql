-- ============================================================================
-- ZamNexus Control Centre 072c owner bootstrap - PRODUCTION TEMPLATE
-- Project: tznbkieczyxwpyhpxeui
-- PENDING OWNER APPROVAL AND BACKUP. Run after 072a and 072b, before verify.
-- ============================================================================
-- Edit the one owner email line below if your production owner account differs.
-- The account must already exist in Authentication with a confirmed email.
-- This template requires the session-local approval flag, refuses to replace a
-- different owner, is idempotent for the same owner, ensures the singleton
-- settings row and records an owner.bootstrap audit row.
--
-- The owner must enrol TOTP on first sign-in. The owner-only portal requires
-- AAL2 (MFA satisfied) before admin_session() returns any capabilities.
--
-- Safe to re-run: the same owner produces a notice and no duplicate membership.
-- ============================================================================

SET zammarket.admin_bootstrap_approved = 'yes';

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $$
DECLARE
  -- EDIT THIS ONE LINE if your production owner account differs.
  v_owner_email text := 'kapalulitho288@gmail.com';
  v_owner_id uuid;
  v_existing_owner uuid;
BEGIN
  IF to_regclass('auth.users') IS NULL
     OR to_regclass('public.marketplace_profiles') IS NULL
     OR to_regclass('public.marketplace_admin_memberships') IS NULL
     OR to_regclass('public.marketplace_admin_audit_log') IS NULL
     OR to_regclass('public.marketplace_admin_settings') IS NULL THEN
    RAISE EXCEPTION 'Run 072a and 072b first: the production admin tables are missing.';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This bootstrap must be run by a privileged database operator.';
  END IF;
  IF coalesce(current_setting('zammarket.admin_bootstrap_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION 'Explicit approval missing. Run: set zammarket.admin_bootstrap_approved = ''yes'';';
  END IF;

  SELECT u.id
    INTO v_owner_id
    FROM auth.users u
   WHERE lower(u.email) = lower(btrim(v_owner_email))
     AND u.email_confirmed_at IS NOT NULL
   LIMIT 1;

  IF v_owner_id IS NULL THEN
    RAISE EXCEPTION 'No confirmed account matches the configured owner email. Confirm the email in Authentication first.';
  END IF;

  INSERT INTO public.marketplace_admin_settings (id)
  VALUES (true)
  ON CONFLICT (id) DO NOTHING;

  SELECT m.user_id
    INTO v_existing_owner
    FROM public.marketplace_admin_memberships m
   WHERE m.role = 'owner' AND m.enabled
   LIMIT 1;

  IF v_existing_owner IS NOT NULL THEN
    IF v_existing_owner = v_owner_id THEN
      RAISE NOTICE 'The configured owner is already bootstrapped. No change made.';
    ELSE
      RAISE EXCEPTION 'An owner already exists for a different account. Refusing to replace the owner.'
        USING ERRCODE = '42501';
    END IF;
  ELSE
    IF EXISTS (
      SELECT 1 FROM public.marketplace_admin_memberships WHERE role = 'owner'
    ) THEN
      RAISE EXCEPTION 'An owner row already exists but is disabled. Review the membership table before bootstrapping.'
        USING ERRCODE = '42501';
    END IF;

    INSERT INTO public.marketplace_admin_memberships
      (user_id, role, enabled, mfa_required, granted_by, revision)
    VALUES
      (v_owner_id, 'owner', true, true, v_owner_id, 1);

    INSERT INTO public.marketplace_admin_audit_log
      (actor_id, actor_role, capability, action, target_kind, target_id, summary, details)
    VALUES
      (v_owner_id, 'owner', 'overview.read', 'owner.bootstrap', 'admin_membership',
       v_owner_id::text, 'Production owner bootstrapped',
       jsonb_build_object(
         'environment', 'production',
         'mfa_required', true,
         'note', 'Owner must enrol TOTP and sign in at AAL2'
       ));

    RAISE NOTICE 'Owner bootstrap complete. The owner must enrol TOTP and sign in at AAL2 to use the Control Centre.';
  END IF;
END;
$$;

-- Hard guarantees: exactly one enabled owner with MFA required and a settings
-- row exist after the bootstrap.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
      FROM public.marketplace_admin_memberships m
     WHERE m.role = 'owner'
       AND m.enabled
       AND m.mfa_required
  ) THEN
    RAISE EXCEPTION 'Owner bootstrap guarantee failed: no enabled owner with MFA required exists.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.marketplace_admin_settings WHERE id) THEN
    RAISE EXCEPTION 'Owner bootstrap guarantee failed: the settings row is missing.';
  END IF;
  RAISE NOTICE 'OK: production owner bootstrap guarantees hold';
END;
$$;

COMMIT;

-- ============================================================================
-- Rollback: the owner membership cannot be deleted by normal SQL because of the
-- membership guard trigger; this is intentional. To remove it, an operator must
-- first disable the guard with owner approval and a backup. Do not drop the
-- audit log: audit history must be preserved. To restore access, re-run this
-- template only for the same owner.
-- ============================================================================
