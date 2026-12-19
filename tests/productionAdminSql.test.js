import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';

const read = path => readFile(path, 'utf8');

const CORE = 'supabase/production/072a_admin_core.sql';
const RPC = 'supabase/production/072b_admin_queries_commands.sql';
const BOOTSTRAP = 'supabase/production/072c_owner_bootstrap_TEMPLATE.sql';
const VERIFY = 'supabase/production/072_admin_verify_READ_ONLY.sql';

const SUPPORTED_CAPABILITIES = [
  'overview.read',
  'users.read',
  'users.contact.read',
  'listings.read',
  'listings.moderate',
  'audit.read',
  'audit.export',
];

const FORBIDDEN_DEPENDENCIES = [
  'business_organisations',
  'account_restricted',
  'account_suspended',
  'marketplace_notify',
];

const UNSUPPORTED_CAPABILITIES = [
  'businesses.read',
  'businesses.verify',
  'users.restrict',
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
  'owner.transfer',
];

test('production admin migrations exist, are approval-gated and transactional', async () => {
  for (const [path, flag] of [
    [CORE, 'zammarket.admin_072_approved'],
    [RPC, 'zammarket.admin_072_approved'],
    [BOOTSTRAP, 'zammarket.admin_bootstrap_approved'],
  ]) {
    const sql = await read(path);
    assert.match(sql, /PENDING OWNER APPROVAL/, `${path} must be marked pending approval`);
    assert.ok(sql.includes(`SET zammarket.${flag.split('.')[1]} = 'yes';`), `${path} missing approval flag`);
    assert.ok(sql.includes(`current_setting('${flag}', true)`), `${path} must check approval flag`);
    assert.match(sql, /BEGIN;/);
    assert.match(sql, /COMMIT;/);
    assert.match(sql, /SET LOCAL lock_timeout = '5s'/);
    assert.match(sql, /SET LOCAL statement_timeout = '60s'/);
    assert.match(sql, /current_user IN \('anon', 'authenticated'\)/);
  }
});

test('production 072a/072b/072c do not depend on staging-only objects or change flags', async () => {
  for (const path of [CORE, RPC, BOOTSTRAP]) {
    const sql = await read(path);
    for (const forbidden of FORBIDDEN_DEPENDENCIES) {
      assert.ok(
        !sql.includes(forbidden),
        `${path} must not reference staging-only dependency ${forbidden}`,
      );
    }
    assert.doesNotMatch(
      sql,
      /CREATE\s+(OR\s+REPLACE\s+)?FUNCTION\s+public\.stage3_capabilities/i,
      `${path} must not create or replace stage3_capabilities`,
    );
    assert.doesNotMatch(sql, /ALTER\s+FUNCTION\s+public\.stage3_capabilities/i);
  }
});

test('072a creates the admin tables with RLS and no client grants', async () => {
  const sql = await read(CORE);
  for (const table of [
    'marketplace_admin_memberships',
    'marketplace_admin_audit_log',
    'marketplace_admin_settings',
    'marketplace_listing_moderation',
  ]) {
    assert.match(sql, new RegExp(`CREATE TABLE IF NOT EXISTS public\\.${table}`));
    assert.match(sql, new RegExp(`ALTER TABLE public\\.${table} ENABLE ROW LEVEL SECURITY`));
    assert.match(
      sql,
      new RegExp(`REVOKE ALL ON public\\.${table}\\s+FROM public, anon, authenticated, service_role`),
    );
  }
  assert.match(sql, /CREATE UNIQUE INDEX IF NOT EXISTS marketplace_admin_single_owner/);
  assert.match(sql, /CREATE INDEX IF NOT EXISTS marketplace_admin_audit_recent/);
  assert.match(sql, /CREATE INDEX IF NOT EXISTS marketplace_admin_audit_actor/);
  assert.doesNotMatch(sql, /GRANT (SELECT|INSERT|UPDATE|DELETE) ON public\.marketplace_admin_/);
  assert.doesNotMatch(sql, /CREATE POLICY[^;]*ON public\.marketplace_admin_/i);

  for (const object of [
    'CREATE OR REPLACE FUNCTION public.admin_membership_guard()',
    'CREATE OR REPLACE FUNCTION public.admin_audit_immutable()',
    'CREATE OR REPLACE FUNCTION public.admin_has(',
    'CREATE OR REPLACE FUNCTION public.admin_access_state()',
    'CREATE OR REPLACE FUNCTION public.admin_session()',
    'CREATE OR REPLACE FUNCTION public.admin_audit(',
    'CREATE OR REPLACE FUNCTION public.admin_require(',
    'CREATE OR REPLACE FUNCTION public.moderation_hidden(',
  ]) {
    assert.ok(sql.includes(object), `072a missing ${object}`);
  }
  assert.match(sql, /CREATE TABLE IF NOT EXISTS public\.marketplace_admin_settings/);
  assert.match(sql, /enforcement_enabled\s+boolean NOT NULL DEFAULT true/);
  assert.match(sql, /promotions_enabled\s+boolean NOT NULL DEFAULT false/);
  assert.match(sql, /support_enabled\s+boolean NOT NULL DEFAULT false/);
  assert.match(sql, /finance_enabled\s+boolean NOT NULL DEFAULT false/);
  assert.match(sql, /INSERT INTO public\.marketplace_admin_settings \(id\)/);
  assert.match(sql, /ON CONFLICT \(id\) DO NOTHING/);
});

test('072a is owner-only, AAL2, closed capability set and audited', async () => {
  const sql = await read(CORE);
  assert.match(sql, /coalesce\(auth\.jwt\(\) ->> 'aal', ''\) = 'aal2'/);
  assert.match(sql, /m\.role = 'owner'/);
  assert.match(sql, /member_record\.role = 'owner'/);
  assert.match(sql, /'owner_only', true/);
  assert.match(sql, /action = 'session\.access'/);
  assert.match(sql, /'session\.access', 'control_centre'/);
  assert.match(sql, /interval '5 minutes'/);
  assert.match(sql, /BEFORE INSERT OR UPDATE OR DELETE ON public\.marketplace_admin_memberships/);
  assert.match(sql, /BEFORE UPDATE OR DELETE ON public\.marketplace_admin_audit_log/);
  assert.match(sql, /Administrative audit records are append-only/);

  const block = sql.match(/capabilities jsonb := jsonb_build_array\(([\s\S]*?)\);/);
  assert.ok(block, 'admin_session must define its capability list');
  const advertised = [...block[1].matchAll(/'([^']+)'/g)].map(match => match[1]).sort();
  assert.deepEqual(advertised, [...SUPPORTED_CAPABILITIES].sort());

  for (const capability of UNSUPPORTED_CAPABILITIES) {
    assert.ok(
      !sql.includes(`'${capability}'`),
      `072a must not advertise unsupported capability ${capability}`,
    );
  }
});

test('072a restricts listings through moderation_hidden and narrows grants', async () => {
  const sql = await read(CORE);
  assert.match(sql, /CREATE OR REPLACE FUNCTION public\.moderation_hidden\(p_listing text\)/);
  assert.match(sql, /s\.enforcement_enabled/);
  assert.match(sql, /m\.listing_id = p_listing AND m\.hidden/);
  assert.match(sql, /DROP POLICY IF EXISTS admin_listing_visibility ON public\.listings;/);
  assert.match(sql, /CREATE POLICY admin_listing_visibility ON public\.listings/);
  assert.match(sql, /AS RESTRICTIVE FOR SELECT TO anon, authenticated/);
  assert.match(sql, /USING \(NOT public\.moderation_hidden\(id::text\)\)/);

  assert.match(sql, /REVOKE ALL ON FUNCTION public\.admin_session\(\) FROM public, anon, authenticated, service_role/);
  assert.match(sql, /GRANT EXECUTE ON FUNCTION public\.admin_session\(\) TO authenticated/);
  assert.doesNotMatch(sql, /GRANT EXECUTE ON FUNCTION public\.admin_session\(\) TO (anon|public|service_role)/i);
  assert.match(sql, /GRANT EXECUTE ON FUNCTION public\.admin_access_state\(\) TO authenticated/);
  assert.doesNotMatch(sql, /GRANT EXECUTE ON FUNCTION public\.admin_access_state\(\) TO (anon|public|service_role)/i);

  for (const helper of [
    'public\\.admin_has\\(text\\)',
    'public\\.admin_require\\(text\\)',
    'public\\.admin_audit\\(text,text,text,text,text,jsonb\\)',
    'public\\.admin_role_of\\(uuid\\)',
    'public\\.admin_membership_guard\\(\\)',
    'public\\.admin_audit_immutable\\(\\)',
  ]) {
    assert.match(
      sql,
      new RegExp(`REVOKE ALL ON FUNCTION ${helper} FROM public, anon, authenticated, service_role`),
    );
    assert.doesNotMatch(
      sql,
      new RegExp(`GRANT EXECUTE ON FUNCTION ${helper} TO (anon|authenticated|public|service_role)`, 'i'),
    );
  }
  assert.match(sql, /REVOKE ALL ON FUNCTION public\.moderation_hidden\(text\) FROM public, anon, authenticated, service_role/);
  assert.match(sql, /GRANT EXECUTE ON FUNCTION public\.moderation_hidden\(text\) TO anon, authenticated/);
});

test('072b exposes only supported sections and the two listings moderation actions', async () => {
  const sql = await read(RPC);
  assert.match(sql, /CREATE OR REPLACE FUNCTION public\.admin_query\(/);
  assert.match(sql, /CREATE OR REPLACE FUNCTION public\.admin_command\(/);
  assert.match(sql, /CREATE OR REPLACE FUNCTION public\.admin_contact_reveal\(/);
  assert.match(sql, /CREATE OR REPLACE FUNCTION public\.admin_audit_export\(/);

  for (const section of ['overview', 'users', 'listings', 'audit']) {
    assert.match(sql, new RegExp(`p_section = '${section}'`));
  }
  assert.equal((sql.match(/IF p_section = /g) || []).length, 4);
  for (const capability of ['overview.read', 'users.read', 'listings.read', 'audit.read', 'users.contact.read', 'audit.export', 'listings.moderate']) {
    assert.ok(sql.includes(`'${capability}'`), `072b missing capability gate ${capability}`);
  }
  assert.match(sql, /RAISE EXCEPTION 'That section is not available\.' USING ERRCODE = '42501'/);

  assert.match(sql, /IF v_action IN \('listings\.hide', 'listings\.restore'\) THEN/);
  const actionBranches = [...sql.matchAll(/IF v_action (?:IN|=) (.+?) THEN/g)].map(match => match[1]);
  assert.deepEqual(actionBranches, [
    "('listings.hide', 'listings.restore')",
    "'listings.restore'",
  ]);
  assert.match(sql, /RAISE EXCEPTION 'That administrative action is not available\.' USING ERRCODE = '42501'/);
  assert.match(sql, /FROM public\.marketplace_listing_moderation[\s\S]*?FOR UPDATE/);
  assert.match(sql, /PERFORM public\.admin_conflict\(\)/);
  assert.match(sql, /USING ERRCODE = '40001'/);
  assert.match(sql, /'Listing not found\.' USING ERRCODE = 'P0002'/);
  assert.match(sql, /'Listing moderation not found\.' USING ERRCODE = 'P0002'/);
  assert.match(sql, /'users\.contact\.reveal'/);
  assert.match(sql, /A recorded reason of 10 to 500 characters is required/);
  assert.match(sql, /'audit\.export',\s*'audit\.export'/);
  assert.match(sql, /greatest\(\s*1,\s*least\(coalesce\(p_limit, 1000\), coalesce\(v_settings\.export_row_limit, 5000\)\)\s*\)/);
  assert.match(sql, /The export start must be before the end\./);

  assert.match(sql, /SECURITY DEFINER/);
  assert.match(sql, /SET search_path = ''/);
});

test('072b grants the RPCs to authenticated only and revokes helpers', async () => {
  const sql = await read(RPC);
  for (const signature of [
    'public\\.admin_query\\(text,text,integer,integer\\)',
    'public\\.admin_command\\(text,jsonb\\)',
    'public\\.admin_contact_reveal\\(uuid,text\\)',
    'public\\.admin_audit_export\\(timestamptz,timestamptz,integer\\)',
  ]) {
    assert.match(sql, new RegExp(`REVOKE ALL ON FUNCTION ${signature} FROM public, anon, authenticated, service_role`));
    assert.match(sql, new RegExp(`GRANT EXECUTE ON FUNCTION ${signature} TO authenticated`));
    assert.doesNotMatch(sql, new RegExp(`GRANT EXECUTE ON FUNCTION ${signature} TO (anon|public|service_role)`, 'i'));
  }
  for (const helper of [
    'public\\.admin_require_reason\\(text,integer,integer\\)',
    'public\\.admin_revision\\(jsonb\\)',
    'public\\.admin_conflict\\(\\)',
  ]) {
    assert.match(sql, new RegExp(`REVOKE ALL ON FUNCTION ${helper} FROM public, anon, authenticated, service_role`));
    assert.doesNotMatch(sql, new RegExp(`GRANT EXECUTE ON FUNCTION ${helper} TO (anon|authenticated|public|service_role)`, 'i'));
  }
});

test('072c owner bootstrap requires the configured confirmed owner and is auditable', async () => {
  const sql = await read(BOOTSTRAP);
  assert.match(sql, /v_owner_email text := 'kapalulitho288@gmail\.com';/);
  assert.match(sql, /edit the one owner email line/i);
  assert.match(sql, /lower\(u\.email\) = lower\(btrim\(v_owner_email\)\)/);
  assert.match(sql, /u\.email_confirmed_at IS NOT NULL/);
  assert.match(sql, /No confirmed account matches the configured owner email/);
  assert.match(sql, /already bootstrapped/);
  assert.match(sql, /An owner already exists for a different account/);
  assert.match(sql, /INSERT INTO public\.marketplace_admin_memberships/);
  assert.match(sql, /'owner', true, true, v_owner_id, 1/);
  assert.match(sql, /INSERT INTO public\.marketplace_admin_audit_log/);
  assert.match(sql, /'owner\.bootstrap'/);
  assert.match(sql, /'Production owner bootstrapped'/);
  assert.match(sql, /TOTP/);
  assert.match(sql, /AAL2/);
  assert.match(sql, /no enabled owner with MFA required exists/);
});

test('072 verification script is read-only and checks the security surface', async () => {
  const sql = await read(VERIFY);
  assert.match(sql, /READ ONLY/);
  assert.doesNotMatch(sql, /^\s*(CREATE|ALTER|DROP|INSERT|UPDATE|DELETE|GRANT|REVOKE|TRUNCATE)\b/im);
  assert.match(sql, /relrowsecurity/);
  assert.match(sql, /marketplace_admin_memberships/);
  assert.match(sql, /marketplace_admin_audit_log/);
  assert.match(sql, /marketplace_admin_settings/);
  assert.match(sql, /marketplace_listing_moderation/);
  assert.match(sql, /admin_listing_visibility/);
  assert.match(sql, /has_function_privilege\('anon'/);
  assert.match(sql, /has_function_privilege\('authenticated'/);
  assert.match(sql, /pg_get_functiondef\('public\.admin_has\(text\)'/);
  assert.match(sql, /owner\.bootstrap/);
  assert.match(sql, /public\.stage3_capabilities\(\)/);
  for (const dep of ['account_restricted', 'account_suspended', 'marketplace_notify']) {
    assert.ok(sql.includes(dep), `verify script should flag if staging-only dependency ${dep} appears`);
  }
  assert.match(sql, /Expect zero rows/);
});
