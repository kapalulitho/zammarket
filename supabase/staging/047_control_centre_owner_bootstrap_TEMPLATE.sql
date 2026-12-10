-- ============================================================================
-- Control Centre Phase 1 — first-owner bootstrap TEMPLATE
-- STAGING ONLY. Edit the UUID below, then run the whole file in one session.
-- ============================================================================
-- There is no owner-registration RPC and no self-promotion path. This script is
-- the controlled bootstrap. It refuses to run unless:
--   * the Phase 1 objects exist;
--   * the session is a privileged database operator, not a browser role;
--   * the explicit bootstrap flag is set;
--   * the account exists in auth.users and its email is confirmed;
--   * no owner row exists yet.
--
-- The partial unique index and the membership guard are the final backstops.
-- ============================================================================

-- Set both flags in the SAME SQL Editor session as the DO block.
SET zammarket.admin_phase1_approved = 'yes';
SET zammarket.admin_owner_bootstrap = 'yes';

DO $$
DECLARE
  owner_id uuid := '00000000-0000-0000-0000-000000000000'; -- <-- REPLACE
  owner_email_confirmed boolean;
BEGIN
  IF owner_id = '00000000-0000-0000-0000-000000000000'::uuid THEN
    RAISE EXCEPTION 'Replace the placeholder owner_id before running this template.';
  END IF;
  IF coalesce(current_setting('zammarket.admin_owner_bootstrap', true), '') <> 'yes' THEN
    RAISE EXCEPTION 'Bootstrap flag missing. Set zammarket.admin_owner_bootstrap = ''yes''.';
  END IF;
  IF coalesce(current_setting('zammarket.admin_phase1_approved', true), '') <> 'yes' THEN
    RAISE EXCEPTION 'Phase 1 approval flag missing.';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'This bootstrap requires a privileged database operator.';
  END IF;
  IF to_regclass('public.marketplace_admin_memberships') IS NULL THEN
    RAISE EXCEPTION 'Run 047_control_centre_phase1_STAGING_ONLY.sql first.';
  END IF;

  SELECT email_confirmed_at IS NOT NULL
    INTO owner_email_confirmed
    FROM auth.users
   WHERE id = owner_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No auth.users row exists for the supplied UUID.';
  END IF;
  IF NOT owner_email_confirmed THEN
    RAISE EXCEPTION 'The owner account must have a confirmed email address.';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.marketplace_admin_memberships WHERE role = 'owner'
  ) THEN
    RAISE EXCEPTION 'An owner already exists. Use the transfer or recovery procedure.';
  END IF;

  INSERT INTO public.marketplace_admin_memberships
    (user_id, role, enabled, mfa_required, granted_by)
  VALUES
    (owner_id, 'owner', true, true, NULL);

  INSERT INTO public.marketplace_admin_audit_log
    (actor_id, actor_role, capability, action, target_kind, target_id, summary, details)
  VALUES
    (owner_id, 'owner', NULL, 'owner.bootstrap', 'admin_membership', owner_id::text,
     'First owner bootstrapped by a privileged operator',
     jsonb_build_object('method', 'sql_bootstrap', 'mfa_required', true));

  RAISE NOTICE 'Owner bootstrapped for %. Sign in, open /control and enrol TOTP.', owner_id;
END;
$$;

-- Verification (read only):
SELECT user_id, role, enabled, mfa_required, created_at
FROM public.marketplace_admin_memberships
WHERE role = 'owner';
