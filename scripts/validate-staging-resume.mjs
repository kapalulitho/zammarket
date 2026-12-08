// Disposable, in-memory PostgreSQL only. Never connects to Supabase.
//
// Reproduces the exact staging state that produced:
//   ERROR: 42P07: relation "listings" already exists
// (000 applied, then 009 applied, then 000 attempted again), then proves the
// safe resume path 010 -> 012 -> 022 -> 023 -> 047 -> owner -> 048 -> 049 -> 050
// and runs the 047/051 verification SQL against the result.
//
// Usage: node scripts/validate-staging-resume.mjs
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import { PGlite } from '../.validation/node_modules/@electric-sql/pglite/dist/index.js';

const OWNER = 'c7cd7260-a020-4f6b-bc68-2f5a8974f39a';
const read = (rel) => fs.readFile(new URL(`../${rel}`, import.meta.url), 'utf8');
const step = (msg) => console.log(`  ok  ${msg}`);

const db = new PGlite();

await db.exec(`
  create role anon;
  create role authenticated;
  create role service_role bypassrls;
  create schema auth;
  create schema storage;
  grant usage on schema auth, storage to anon, authenticated, service_role;
  grant usage on schema public to anon, authenticated, service_role;
  create table auth.users(id uuid primary key, email text, email_confirmed_at timestamptz);
  create function auth.uid() returns uuid language sql stable as
    $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
  create function auth.jwt() returns jsonb language sql stable as
    $$ select coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb, '{}'::jsonb) $$;
  grant execute on function auth.uid(), auth.jwt() to anon, authenticated, service_role;
  create table storage.buckets(id text primary key, name text, public boolean,
    file_size_limit bigint, allowed_mime_types text[]);
  create table storage.objects(id uuid default gen_random_uuid(), bucket_id text, name text);
  alter table storage.objects enable row level security;
  grant all on storage.objects to authenticated, service_role;
  create function storage.foldername(text) returns text[] language sql immutable as
    $$ select string_to_array($1, '/') $$;
  insert into auth.users values ('${OWNER}', 'owner@example.invalid', now());
`);

// ---------------------------------------------------------------------------
// 1. Rebuild the staging base exactly as it exists today: 000 then 009.
// ---------------------------------------------------------------------------
await db.exec(await read('supabase/staging/000_empty_baseline_STAGING_ONLY_HOLD.sql'));
step('000 applied on an empty project (listings, likes, listing-images bucket)');
await db.exec(await read('supabase/review/009_backend_setup_PENDING_APPROVAL.sql'));
step('009 applied (001 + 008 + 004 in one transaction)');

const fingerprint = (await db.query(`
  select
    (select count(*)::int from pg_attribute
      where attrelid = 'public.listings'::regclass and attnum > 0 and not attisdropped) as listing_columns,
    (select count(*)::int from pg_constraint where conrelid = 'public.listings'::regclass
      and contype <> 'n') as listing_constraints,
    (select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'listings') as listing_policies,
    (select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'likes') as like_policies,
    (select count(*)::int from pg_trigger where tgrelid = 'public.listings'::regclass and not tgisinternal) as listing_triggers,
    (select count(*)::int from pg_proc where pronamespace = 'public'::regnamespace) as public_functions,
    (select reloptions::text from pg_class where oid = to_regclass('public.marketplace_listings')) as view_options,
    (select count(*)::int from storage.buckets where id = 'listing-images') as bucket
`)).rows[0];
assert.equal(fingerprint.listing_columns, 25, 'live staging listings has 25 columns');
assert.equal(fingerprint.listing_constraints, 5, 'live staging listings has 5 constraints');
assert.equal(fingerprint.listing_policies, 4, 'live staging listings has 4 policies');
assert.equal(fingerprint.like_policies, 5, 'live staging likes has 5 policies');
assert.equal(fingerprint.listing_triggers, 2, 'live staging listings has 2 triggers');
assert.equal(fingerprint.public_functions, 6, 'live staging has the 6 functions from 009');
assert.match(fingerprint.view_options, /security_invoker=true/);
assert.equal(fingerprint.bucket, 1, 'listing-images bucket exists');
step(`rebuilt base matches live fingerprint (25 columns, 5 constraints, 4+5 policies, 2 triggers, 6 functions)`);

// ---------------------------------------------------------------------------
// 2. Reproduce the reported failure.
// ---------------------------------------------------------------------------
await assert.rejects(
  db.exec(await read('supabase/staging/000_empty_baseline_STAGING_ONLY_HOLD.sql')),
  /relation "listings" already exists/,
  '000 must fail with 42P07 once listings exists'
);
await db.exec('rollback').catch(() => {});
step('re-running 000 reproduces 42P07 relation "listings" already exists');

// 009 is not idempotent either: prove the second failure mode.
await assert.rejects(
  db.exec(await read('supabase/review/009_backend_setup_PENDING_APPROVAL.sql')),
  /(already exists|multiple primary keys|duplicate)/,
  '009 must also fail on a second run'
);
await db.exec('rollback').catch(() => {});
step('re-running 009 also fails (non-idempotent), confirming both must be skipped');

// ---------------------------------------------------------------------------
// 3. Resume preflight must clear the base and point at 010.
// ---------------------------------------------------------------------------
const pre = (await db.query(await read('supabase/staging/000b_base_resume_PREFLIGHT_READ_ONLY.sql'))).rows[0];
assert.equal(pre.base_objects_ok, true, 'base objects complete');
assert.equal(pre.resume_ready, true, 'resume ready');
assert.equal(pre.resume_at, '010');
assert.deepEqual(pre.blocking_reasons, []);
assert.deepEqual(pre.failed_checks, [], 'no failed checks on the healthy base');
assert.equal(pre.phase1_flag, '<unset>', 'preflight does not set the phase 1 flag');
assert.equal(pre.bootstrap_flag, '<unset>', 'preflight does not set the bootstrap flag');
assert.equal(pre.recovery_flag, '<unset>', 'preflight does not set the recovery flag');
assert.match(pre.status, /^READY - resume at 010$/);
assert.equal(pre.checks.listings_present, true);
step('000b resume preflight: one row with resume_at=010, flags <unset>, failed_checks=[]');

// The same gate must report clearly on an empty project instead of failing.
{
  const empty = new PGlite();
  await empty.exec(`
    create role anon; create role authenticated; create role service_role bypassrls;
    create schema auth; create schema storage;
    create table auth.users(id uuid primary key, email text, email_confirmed_at timestamptz);
    create table storage.buckets(id text primary key, name text, public boolean,
      file_size_limit bigint, allowed_mime_types text[]);
  `);
  const r = (await empty.query(await read('supabase/staging/000b_base_resume_PREFLIGHT_READ_ONLY.sql'))).rows[0];
  assert.equal(r.resume_at, '000');
  assert.equal(r.resume_ready, false);
  assert.equal(r.base_objects_ok, false);
  assert.ok(r.blocking_reasons.includes('listings_present'), 'reports the missing base table');
  assert.match(r.status, /^NOT READY/);
  await empty.close();
  step('000b on an empty project: resume_at=000, status NOT READY, missing base listed');
}

// ---------------------------------------------------------------------------
// 4. Apply the remaining chain in the documented order.
// ---------------------------------------------------------------------------
await db.exec(await read('supabase/review/010_profiles_registration_PENDING_APPROVAL.sql'));
assert.equal((await db.query("select to_regclass('public.marketplace_profiles') is not null as ok")).rows[0].ok, true);
step('010 applied (marketplace_profiles + guard functions + avatars bucket)');

const guardBefore = (await db.query(`
  select md5(pg_get_functiondef(p.oid)) as hash,
         strpos(pg_get_functiondef(p.oid), 'ELSIF tg_table_name=''conversations''') > 0 as fixed
  from pg_proc p where p.oid = to_regprocedure('public.marketplace_message_membership_guard()')
`)).rows[0];
await db.exec(await read('supabase/review/012_message_trigger_fix_PENDING_APPROVAL.sql'));
const guardAfter = (await db.query(`
  select md5(pg_get_functiondef(p.oid)) as hash,
         strpos(pg_get_functiondef(p.oid), 'ELSIF tg_table_name=''conversations''') > 0 as fixed
  from pg_proc p where p.oid = to_regprocedure('public.marketplace_message_membership_guard()')
`)).rows[0];
assert.equal(guardAfter.fixed, true, '012 installs the conversations branch');
step(`012 applied (guard hash before=${guardBefore.hash}, fixed=${guardBefore.fixed})`);

await db.exec(await read('supabase/review/022_business_foundation_HOLD_DRAFT.sql'));
assert.equal((await db.query("select to_regclass('public.business_organisations') is not null as ok")).rows[0].ok, true);
step('022 applied (business foundation + business-media bucket)');

await db.exec(await read('supabase/review/023_stays_logistics_HOLD_DRAFT.sql'));
assert.equal((await db.query("select to_regclass('public.business_service_entries') is not null as ok")).rows[0].ok, true);
step('023 applied (stays/logistics + business-service-media bucket)');

await db.exec("set zammarket.admin_phase1_approved = 'yes';\n" + await read('supabase/staging/047_control_centre_phase1_STAGING_ONLY.sql'));
assert.equal((await db.query("select to_regclass('public.marketplace_admin_memberships') is not null as ok")).rows[0].ok, true);
const caps = (await db.query(`select role::text as role, count(*)::int as n from public.marketplace_admin_capabilities group by role`)).rows;
const capMap = Object.fromEntries(caps.map((r) => [r.role, r.n]));
assert.deepEqual(capMap, { owner: 26, administrator: 23, moderator: 9, support: 9, finance: 12 });
step('047 applied (5 roles, capability counts 26/23/9/9/12)');

let bootstrap = await read('supabase/staging/047_control_centre_owner_bootstrap_TEMPLATE.sql');
bootstrap = bootstrap.replace(
  "owner_id uuid := '00000000-0000-0000-0000-000000000000'; -- <-- REPLACE",
  `owner_id uuid := '${OWNER}';`
);
assert.ok(!bootstrap.includes("owner_id uuid := '00000000-0000-0000-0000-000000000000'"));
await db.exec(bootstrap);
const ownerRow = (await db.query(`select user_id, role, enabled, mfa_required from public.marketplace_admin_memberships where role = 'owner'`)).rows[0];
assert.equal(ownerRow.user_id, OWNER);
assert.equal(ownerRow.enabled, true);
assert.equal(ownerRow.mfa_required, true);
step('owner bootstrap inserted exactly one enabled, MFA-required owner');

await db.exec(await read('supabase/staging/047_control_centre_phase1_VERIFY_READ_ONLY.sql'));
step('047 phase 1 verification SQL runs clean');

const phase2Flag = "set zammarket.admin_phase2_approved = 'yes';\n";
await db.exec(phase2Flag + await read('supabase/staging/048_control_centre_schema_STAGING_ONLY.sql'));
await db.exec(phase2Flag + await read('supabase/staging/049_control_centre_queries_STAGING_ONLY.sql'));
await db.exec(phase2Flag + await read('supabase/staging/050_control_centre_commands_STAGING_ONLY.sql'));
step('048, 049 and 050 applied with the phase 2 flag');

await db.exec(await read('supabase/staging/051_control_centre_verify_READ_ONLY.sql'));
step('051 phase 2 verification SQL runs clean');

// ---------------------------------------------------------------------------
// 5. Independent assertions for the 051 expectations.
// ---------------------------------------------------------------------------
const opsTables = [
  'marketplace_admin_settings', 'marketplace_admin_categories', 'marketplace_safety_requests',
  'marketplace_review_events', 'marketplace_business_verifications', 'marketplace_admin_restrictions',
  'marketplace_admin_user_notes', 'marketplace_support_tickets', 'marketplace_support_events',
  'marketplace_support_excerpts', 'marketplace_plan_catalogue', 'marketplace_subscription_requests',
  'marketplace_promotion_reviews', 'marketplace_finance_ledger', 'marketplace_commission_entries',
  'marketplace_listing_moderation',
];
const phase2 = (await db.query(`
  select
    (select count(*)::int from pg_class where relnamespace = 'public'::regnamespace
       and relkind = 'r' and relname = any($1)) as tables,
    (select count(*)::int from pg_class where relnamespace = 'public'::regnamespace
       and relkind = 'r' and relname = any($1) and relrowsecurity) as rls,
    (select count(*)::int from public.marketplace_admin_categories) as categories,
    (select count(*)::int from public.marketplace_plan_catalogue) as plans,
    (select enforcement_enabled from public.marketplace_admin_settings) as enforcement,
    (select finance_enabled from public.marketplace_admin_settings) as finance,
    (select count(*)::int from pg_proc p
       where p.pronamespace = 'public'::regnamespace
         and p.proname in ('admin_query','admin_command','admin_support_thread','admin_contact_reveal','admin_audit_export')
         and has_function_privilege('anon', p.oid, 'EXECUTE')) as anon_exec,
    (select count(*)::int from pg_proc p
       where p.pronamespace = 'public'::regnamespace
         and p.proname in ('admin_query','admin_command','admin_support_thread','admin_contact_reveal','admin_audit_export')
         and has_function_privilege('authenticated', p.oid, 'EXECUTE')) as authenticated_exec,
    (select count(*)::int from pg_proc p
       where p.pronamespace = 'public'::regnamespace
         and p.proname in ('admin_query','admin_command','admin_support_thread','admin_contact_reveal','admin_audit_export')
         and p.prosecdef and coalesce(array_to_string(p.proconfig, ','), '') like '%search_path=%') as definer_functions,
    (select count(*)::int from pg_proc p
       where p.pronamespace = 'public'::regnamespace
         and p.proname in ('admin_query','admin_command','admin_support_thread','admin_contact_reveal','admin_audit_export')
         and coalesce(array_to_string(p.proconfig, ','), '') = 'search_path=""') as empty_search_path,
    (select data_type from information_schema.columns
       where table_schema = 'public' and table_name = 'marketplace_admin_memberships'
         and column_name = 'revision') as revision_type,
    (select count(*)::int from pg_policies
       where schemaname = 'public' and tablename = 'listings'
         and policyname = 'admin_listing_visibility' and permissive = 'RESTRICTIVE') as listing_policy,
    (select count(*)::int from information_schema.role_table_grants
       where table_schema = 'public' and table_name = any($1)
         and grantee in ('anon','authenticated')) as client_table_grants
`, [opsTables])).rows[0];

assert.equal(phase2.tables, 16, '16 operations tables');
assert.equal(phase2.rls, 16, 'RLS on every operations table');
assert.equal(phase2.categories, 12, '12 seeded categories');
assert.equal(phase2.plans, 3, '3 seeded plans');
assert.equal(phase2.enforcement, false, 'enforcement fails closed');
assert.equal(phase2.finance, false, 'finance fails closed');
assert.equal(phase2.anon_exec, 0, 'anon cannot execute any operational RPC');
assert.equal(phase2.authenticated_exec, 5, 'authenticated can execute all five operational RPCs');
assert.equal(phase2.definer_functions, 5, 'all five operational RPCs are SECURITY DEFINER');
assert.equal(phase2.empty_search_path, 5, 'all five pin an empty search_path');
assert.equal(phase2.revision_type, 'bigint');
assert.equal(phase2.listing_policy, 1, 'restrictive admin_listing_visibility policy on listings');
assert.equal(phase2.client_table_grants, 0, 'no direct client table grants on operations tables');
step('051 expectations hold: 16 tables/RLS, 12 categories, 3 plans, fail-closed flags, no anon execute');

// The pre-009 marketplace objects are untouched by the Control Centre layer.
const preserved = (await db.query(`
  select
    (select count(*)::int from pg_class where relnamespace = 'public'::regnamespace and relname = 'marketplace_listings') as view_present,
    (select count(*)::int from pg_proc where pronamespace = 'public'::regnamespace
       and proname in ('manage_listing','start_conversation','zammarket_features',
                       'zammarket_listing_guard','zammarket_enforce_owner','zammarket_photo_unreferenced')) as base_functions,
    (select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'listings'
       and policyname in ('zammarket_listing_visibility_guard','zammarket_listing_read',
                          'zammarket_listing_insert_guard','zammarket_listing_insert')) as base_policies
`)).rows[0];
assert.equal(preserved.view_present, 1, 'marketplace_listings view preserved');
assert.equal(preserved.base_functions, 6, 'all 009 functions preserved');
assert.equal(preserved.base_policies, 4, 'all 009 listing policies preserved');
step('existing marketplace objects preserved (view, 6 functions, 4 policies)');

// The owner account is a personal account: no profile or business row was created.
const untouched = (await db.query(`
  select
    (select count(*)::int from public.marketplace_profiles) as profiles,
    (select count(*)::int from public.business_organisations) as businesses
`)).rows[0];
assert.equal(untouched.profiles, 0, 'owner account was not given a business profile');
assert.equal(untouched.businesses, 0, 'no business organisation created for the owner');
step('owner account untouched: 0 profiles, 0 business organisations');

await db.close();
console.log('Staging resume validation passed: 42P07 reproduced, safe resume at 010, full chain 010-051 applied and verified.');
