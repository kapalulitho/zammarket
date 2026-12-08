-- ============================================================================
-- Control Centre Phase 1 — owner recovery TEMPLATE
-- STAGING ONLY. Break-glass, operator-run, audited. Not an application endpoint.
-- ============================================================================
-- Use when the current owner account is inaccessible and cannot be recovered
-- through normal Supabase Auth account recovery. Edit old_owner_id, new_owner_id
-- and reason, then run the whole file in one privileged SQL Editor session.
--
-- This script is intentionally not callable from the browser. It requires the
-- privileged database operator role, not anon/authenticated, and a confirmed
-- replacement auth account. It keeps the old row as a disabled administrator so
-- the audit trail and any granted_by references remain intact.
-- ============================================================================

SET zammarket.admin_phase1_approved = 'yes';
SET zammarket.admin_owner_recovery = 'yes';
SET zammarket.admin_owner_transfer = 'yes';

DO $$
DECLARE
  old_owner_id uuid := '00000000-0000-0000-0000-000000000000'; -- <-- current owner
  new_owner_id uuid := '00000000-0000-0000-0000-000000000000'; -- <-- replacement
  reason       text := 'Describe the verified recovery reason (10-2000 chars).';
  new_confirmed boolean;
  old_role public.admin_role;
BEGIN
  IF old_owner_id = '00000000-0000-0000-0000-000000000000'::uuid
     OR new_owner_id = '00000000-0000-0000-0000-000000000000'::uuid THEN
    RAISE EXCEPTION 'Replace both owner UUID placeholders before running.';
  END IF;
  IF reason = 'Describe the verified recovery reason (10-2000 chars).'
     OR length(btrim(reason)) NOT BETWEEN 10 AND 2000 THEN
    RAISE EXCEPTION 'Replace the reason with 10 to 2000 characters.';
  END IF;
  IF coalesce(current_setting('zammarket.admin_owner_recovery', true), '') <> 'yes'
     OR coalesce(current_setting('zammarket.admin_owner_transfer', true), '') <> 'yes' THEN
    RAISE EXCEPTION 'Recovery flags missing. Run the SET statements in this file.';
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'Owner recovery requires a privileged database operator.';
  END IF;
  IF old_owner_id = new_owner_id THEN
    RAISE EXCEPTION 'The replacement owner must be a different account.';
  END IF;

  SELECT role
    INTO old_role
    FROM public.marketplace_admin_memberships
   WHERE user_id = old_owner_id AND enabled
   FOR UPDATE;

  IF old_role IS DISTINCT FROM 'owner' THEN
    RAISE EXCEPTION 'The old_owner_id is not the enabled owner.';
  END IF;

  IF (SELECT count(*) FROM public.marketplace_admin_memberships WHERE role = 'owner') <> 1 THEN
    RAISE EXCEPTION 'Expected exactly one owner row before recovery.';
  END IF;

  SELECT email_confirmed_at IS NOT NULL
    INTO new_confirmed
    FROM auth.users
   WHERE id = new_owner_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No auth.users row exists for new_owner_id.';
  END IF;
  IF NOT new_confirmed THEN
    RAISE EXCEPTION 'The replacement account must have a confirmed email address.';
  END IF;

  -- Demote and disable the inaccessible owner. The transaction-local transfer
  -- flag lets the guard permit this one controlled change.
  UPDATE public.marketplace_admin_memberships
     SET role = 'administrator', enabled = false, updated_at = now()
   WHERE user_id = old_owner_id AND role = 'owner';

  -- Promote the confirmed replacement or create the owner row.
  INSERT INTO public.marketplace_admin_memberships
    (user_id, role, enabled, mfa_required, granted_by)
  VALUES
    (new_owner_id, 'owner', true, true, NULL)
  ON CONFLICT (user_id) DO UPDATE
    SET role = 'owner', enabled = true, mfa_required = true, updated_at = now();

  INSERT INTO public.marketplace_admin_audit_log
    (actor_id, actor_role, capability, action, target_kind, target_id, summary, details)
  VALUES
    (NULL, NULL, 'owner.transfer', 'owner.recovery', 'admin_membership',
     new_owner_id::text, 'Owner recovered by a privileged operator',
     jsonb_build_object(
       'method', 'sql_recovery',
       'previous_owner', old_owner_id,
       'new_owner', new_owner_id,
       'reason', btrim(reason)
     ));

  PERFORM set_config('zammarket.admin_owner_recovery', 'no', true);
  PERFORM set_config('zammarket.admin_owner_transfer', 'no', true);

  RAISE NOTICE 'Owner recovered. New owner: %. Complete TOTP enrolment and review the audit log.', new_owner_id;
END;
$$;

-- Verification (read only):
SELECT user_id, role, enabled, mfa_required, updated_at
FROM public.marketplace_admin_memberships
ORDER BY role, user_id;
