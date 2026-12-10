import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';

const read = path => readFile(path, 'utf8');

test('Phase 1 SQL is staging-guarded and does not bundle migration 043', async () => {
  const sql = await read('supabase/staging/047_control_centre_phase1_STAGING_ONLY.sql');
  assert.match(sql, /STAGING ONLY/);
  assert.match(sql, /business_organisations/);
  assert.match(sql, /zammarket\.admin_phase1_approved/);
  assert.match(sql, /current_user IN \('anon', 'authenticated'\)/);
  assert.doesNotMatch(sql, /\b043\b/);
  assert.doesNotMatch(sql, /read_at|message_notification/i);
});

test('Phase 1 SQL creates the role, membership, capability and audit objects', async () => {
  const sql = await read('supabase/staging/047_control_centre_phase1_STAGING_ONLY.sql');
  for (const required of [
    'CREATE TYPE public.admin_role',
    "'owner'",
    "'administrator'",
    "'moderator'",
    "'support'",
    "'finance'",
    'CREATE TABLE public.marketplace_admin_memberships',
    'CREATE TABLE public.marketplace_admin_capabilities',
    'CREATE TABLE public.marketplace_admin_audit_log',
    'CREATE UNIQUE INDEX marketplace_admin_single_owner',
    'CREATE FUNCTION public.admin_membership_guard',
    'CREATE FUNCTION public.admin_audit_immutable',
    'CREATE FUNCTION public.admin_has',
    'CREATE FUNCTION public.admin_access_state',
    'CREATE FUNCTION public.admin_session',
    'CREATE FUNCTION public.admin_transfer_owner',
    "coalesce(auth.jwt() ->> 'aal', '') = 'aal2'",
    'TRANSFER OWNER',
  ]) {
    assert.ok(sql.includes(required), `missing ${required}`);
  }
});

test('administrative tables are revoked from every client role', async () => {
  const sql = await read('supabase/staging/047_control_centre_phase1_STAGING_ONLY.sql');
  assert.match(sql, /REVOKE ALL ON public\.marketplace_admin_memberships\s+FROM public, anon, authenticated, service_role/);
  assert.match(sql, /REVOKE ALL ON public\.marketplace_admin_capabilities\s+FROM public, anon, authenticated, service_role/);
  assert.match(sql, /REVOKE ALL ON public\.marketplace_admin_audit_log\s+FROM public, anon, authenticated, service_role/);
  assert.doesNotMatch(sql, /GRANT (SELECT|INSERT|UPDATE|DELETE) ON public\.marketplace_admin_/);
});

test('owner bootstrap and recovery templates require explicit flags and confirmed accounts', async () => {
  const bootstrap = await read('supabase/staging/047_control_centre_owner_bootstrap_TEMPLATE.sql');
  assert.match(bootstrap, /zammarket\.admin_owner_bootstrap/);
  assert.match(bootstrap, /email_confirmed_at IS NOT NULL/);
  assert.match(bootstrap, /An owner already exists/);
  assert.match(bootstrap, /owner\.bootstrap/);

  const recovery = await read('supabase/staging/047_control_centre_owner_recovery_TEMPLATE.sql');
  assert.match(recovery, /zammarket\.admin_owner_recovery/);
  assert.match(recovery, /zammarket\.admin_owner_transfer/);
  assert.match(recovery, /email_confirmed_at IS NOT NULL/);
  assert.match(recovery, /owner\.recovery/);
  assert.match(recovery, /current_user IN \('anon', 'authenticated'\)/);
});

test('the staging runbook keeps 043, production and the operations layer in order', async () => {
  const runbook = await read('docs/CONTROL_CENTRE_PHASE1_STAGING_RUNBOOK.md');
  assert.match(runbook, /not yet (executed|applied)/i);
  assert.match(runbook, /043/);
  assert.match(runbook, /not a Control Centre dependency/i);
  assert.match(runbook, /Do not use the\s+production project/i);
  assert.match(runbook, /048_control_centre_schema_STAGING_ONLY\.sql/);
  assert.match(runbook, /049_control_centre_queries_STAGING_ONLY\.sql/);
  assert.match(runbook, /050_control_centre_commands_STAGING_ONLY\.sql/);
  assert.match(runbook, /051_control_centre_verify_READ_ONLY\.sql/);
  assert.match(runbook, /zammarket\.admin_phase2_approved/);
  assert.match(runbook, /No live payment/i);
});

test('Phase 2 schema is staging-only, self-contained and does not bundle held drafts', async () => {
  const sql = await read('supabase/staging/048_control_centre_schema_STAGING_ONLY.sql');
  assert.match(sql, /STAGING ONLY/);
  assert.match(sql, /zammarket\.admin_phase2_approved/);
  assert.match(sql, /current_user IN \('anon', 'authenticated'\)/);
  assert.match(sql, /to_regclass\('public\.marketplace_admin_memberships'\)/);
  assert.doesNotMatch(sql, /\b043\b/);
  for (const draft of ['024', '032', '034', '036', '038']) {
    assert.doesNotMatch(sql, new RegExp(`\\b${draft}\\b`), `must not bundle draft ${draft}`);
  }
});

test('Phase 2 schema creates the operational tables and seeds', async () => {
  const sql = await read('supabase/staging/048_control_centre_schema_STAGING_ONLY.sql');
  for (const table of [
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
    'marketplace_listing_moderation',
  ]) {
    assert.ok(
      sql.includes(`CREATE TABLE public.${table}`),
      `missing operational table ${table}`,
    );
  }
  assert.match(sql, /INSERT INTO public\.marketplace_admin_categories/);
  assert.match(sql, /INSERT INTO public\.marketplace_plan_catalogue/);
});

test('Phase 2 defaults are fail-closed and every table is revoked from clients', async () => {
  const sql = await read('supabase/staging/048_control_centre_schema_STAGING_ONLY.sql');
  assert.match(sql, /enforcement_enabled\s+boolean NOT NULL DEFAULT false/);
  assert.match(sql, /finance_enabled\s+boolean NOT NULL DEFAULT false/);
  assert.match(sql, /promotions_enabled\s+boolean NOT NULL DEFAULT true/);
  assert.match(sql, /support_enabled\s+boolean NOT NULL DEFAULT true/);
  assert.match(sql, /ENABLE ROW LEVEL SECURITY/);
  assert.match(sql, /REVOKE ALL ON public\.%I FROM public, anon, authenticated, service_role/);
  assert.doesNotMatch(sql, /GRANT (SELECT|INSERT|UPDATE|DELETE)/);
});

test('Phase 2 protects the audit trail and public listing visibility', async () => {
  const sql = await read('supabase/staging/048_control_centre_schema_STAGING_ONLY.sql');
  assert.match(sql, /CREATE FUNCTION public\.admin_append_only/);
  assert.match(sql, /BEFORE UPDATE OR DELETE ON public\.marketplace_review_events/);
  assert.match(sql, /BEFORE UPDATE OR DELETE ON public\.marketplace_finance_ledger/);
  assert.match(sql, /BEFORE UPDATE OR DELETE ON public\.marketplace_support_excerpts/);
  assert.match(sql, /CREATE FUNCTION public\.moderation_hidden/);
  assert.match(sql, /enforcement_enabled/);
  assert.match(sql, /CREATE POLICY admin_listing_visibility ON public\.listings/);
  assert.match(sql, /AS RESTRICTIVE FOR SELECT TO anon, authenticated/);
  assert.match(sql, /USING \(NOT public\.moderation_hidden\(id::text\)\)/);
  // The policy calls this helper as the querying role, so clients need EXECUTE;
  // every other internal helper stays revoked.
  assert.match(sql, /GRANT EXECUTE ON FUNCTION public\.moderation_hidden\(text\) TO anon, authenticated/);
  assert.match(sql, /REVOKE ALL ON FUNCTION public\.admin_audit\([^;]+FROM public, anon, authenticated, service_role/);
});

test('the read dispatcher checks a capability in every section branch', async () => {
  const sql = await read('supabase/staging/049_control_centre_queries_STAGING_ONLY.sql');
  assert.match(sql, /CREATE FUNCTION public\.admin_query\(/);
  for (const section of [
    'overview', 'users', 'businesses', 'listings', 'categories', 'reports',
    'support', 'promotions', 'finance', 'subscriptions', 'staff', 'settings', 'audit',
  ]) {
    assert.match(sql, new RegExp(`p_section = '${section}'`), `missing section ${section}`);
  }
  const requiredChecks = [
    'overview.read', 'users.read', 'businesses.read', 'listings.read',
    'categories.read', 'reports.read', 'support.read', 'promotions.read',
    'finance.read', 'staff.read', 'settings.read', 'audit.read',
  ];
  for (const capability of requiredChecks) {
    assert.match(sql, new RegExp(`admin_require\\('${capability.replace('.', '\\.')}'\\)`));
  }
  assert.match(sql, /CREATE FUNCTION public\.admin_support_thread/);
  assert.match(sql, /CREATE FUNCTION public\.admin_contact_reveal/);
  assert.match(sql, /users\.contact\.read/);
  assert.match(sql, /A recorded reason of 10 to 500 characters is required/);
  assert.match(sql, /CREATE FUNCTION public\.admin_audit_export/);
  assert.match(sql, /audit\.export/);
  assert.match(sql, /REVOKE ALL ON FUNCTION public\.admin_query/);
  assert.match(sql, /GRANT EXECUTE ON FUNCTION public\.admin_query\(text,text,integer,integer\) TO authenticated/);
  assert.doesNotMatch(sql, /GRANT EXECUTE[^;]*TO (anon|public|service_role)/i);
});

test('the command dispatcher enforces capability, revision, flags and owner thresholds', async () => {
  const sql = await read('supabase/staging/050_control_centre_commands_STAGING_ONLY.sql');
  assert.match(sql, /CREATE FUNCTION public\.admin_command\(/);
  for (const action of [
    'users.restrict', 'users.restriction.lift', 'users.note',
    'businesses.verify', 'listings.hide', 'listings.restore',
    'categories.upsert', 'categories.archive',
    'reports.claim', 'reports.resolve', 'reports.dismiss',
    'support.reply', 'support.status', 'support.assign', 'support.excerpt',
    'promotions.approve', 'promotions.reject',
    'subscriptions.approve', 'subscriptions.reject',
    'finance.credit', 'finance.refund',
    'staff.grant', 'staff.update', 'staff.revoke',
    'settings.update',
  ]) {
    assert.match(sql, new RegExp(`'${action.replace('.', '\\.')}'`), `missing action ${action}`);
  }
  assert.match(sql, /public\.admin_conflict\(\)/);
  assert.match(sql, /ERRCODE = '40001'/);
  assert.match(sql, /low_risk_limit_minor AND NOT public\.admin_is_owner\(\)/);
  assert.match(sql, /Only the owner can change enforcement, finance or the low-risk limit/);
  assert.match(sql, /IF NOT v_settings\.finance_enabled/);
  assert.match(sql, /IF NOT v_settings\.support_enabled/);
  assert.match(sql, /IF NOT v_settings\.promotions_enabled/);
  assert.match(sql, /ON CONFLICT \(idempotency_key\) DO NOTHING/);
  assert.match(sql, /public\.admin_audit\(/);
  assert.match(sql, /The owner membership cannot be changed here/);
  assert.match(sql, /GRANT EXECUTE ON FUNCTION public\.admin_command\(text,jsonb\) TO authenticated/);
  assert.doesNotMatch(sql, /GRANT EXECUTE[^;]*TO (anon|public|service_role)/i);
});

test('the Phase 2 verification script is read-only and checks the security surface', async () => {
  const sql = await read('supabase/staging/051_control_centre_verify_READ_ONLY.sql');
  assert.match(sql, /READ ONLY/);
  assert.doesNotMatch(sql, /^\s*(CREATE|ALTER|DROP)\s+(TABLE|FUNCTION|POLICY|TRIGGER|TYPE)/im);
  assert.doesNotMatch(sql, /^\s*(INSERT INTO|UPDATE\s+public\.|DELETE FROM)\s/im);
  assert.match(sql, /relrowsecurity/);
  assert.match(sql, /has_function_privilege\('anon'/);
  assert.match(sql, /has_function_privilege\('authenticated'/);
  assert.match(sql, /enforcement_enabled, finance_enabled/);
  assert.match(sql, /admin_listing_visibility/);
  assert.match(sql, /marketplace_admin_capabilities/);
  assert.match(sql, /moderation_hidden\(text\)/);
});

test('the owner-only hardening keeps staff tables but gates every admin RPC on the owner', async () => {
  const sql = await read('supabase/staging/058_control_centre_owner_only_STAGING_ONLY.sql');
  assert.match(sql, /STAGING ONLY/);
  assert.match(sql, /zammarket\.admin_owner_only_approved/);
  assert.match(sql, /current_user IN \('anon', 'authenticated'\)/);
  assert.match(sql, /CREATE OR REPLACE FUNCTION public\.admin_has/);
  assert.match(sql, /m\.role = 'owner'/);
  assert.match(sql, /member_record\.role = 'owner'/);
  assert.match(sql, /REVOKE ALL ON FUNCTION public\.admin_has/);
  assert.match(sql, /GRANT EXECUTE ON FUNCTION public\.admin_access_state\(\) TO authenticated/);
  assert.doesNotMatch(sql, /DROP TABLE|ALTER TABLE public\.marketplace_admin_memberships/);
  assert.doesNotMatch(sql, /GRANT EXECUTE[^;]*TO (anon|public|service_role)/i);

  const verify = await read('supabase/staging/058_control_centre_owner_only_VERIFY_READ_ONLY.sql');
  assert.match(verify, /READ ONLY/);
  assert.doesNotMatch(verify, /^\s*(CREATE|ALTER|DROP|INSERT|UPDATE|DELETE)\s/im);
  assert.match(verify, /m\.role = 'owner'/);
});

