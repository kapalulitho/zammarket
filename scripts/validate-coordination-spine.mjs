// Disposable, in-memory PostgreSQL only. Never connects to Supabase.
//
// Proves the 052 coordination spine against the exact staging chain:
//   000 -> 009 -> 010 -> 012 -> 022 -> 023 -> 047 -> owner -> 048 -> 049 -> 050 -> 052
//
// It checks behaviour, not just object names:
//   - a suspended account cannot insert listings, messages, conversations or
//     business profiles;
//   - a suspended seller's listings vanish for the public but stay visible to
//     the seller;
//   - the account-state RPC returns the reason and appeal path;
//   - a verification decision reaches business_organisations and the public
//     probe, and the public view carries the state;
//   - a plan price edit never changes an existing request snapshot.
//
// Usage: node scripts/validate-coordination-spine.mjs
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import { PGlite } from '../.validation/node_modules/@electric-sql/pglite/dist/index.js';

const OWNER = 'c7cd7260-a020-4f6b-bc68-2f5a8974f39a';
const SELLER = '11111111-1111-1111-1111-111111111111';
const BUYER = '22222222-2222-2222-2222-222222222222';
const SUSPENDED = '33333333-3333-3333-3333-333333333333';

const read = (rel) => fs.readFile(new URL(`../${rel}`, import.meta.url), 'utf8');
const step = (msg) => console.log(`  ok  ${msg}`);

const db = new PGlite();

async function asRole(role, uid) {
  await db.exec(`reset role; set role ${role};`);
  await db.exec(`select set_config('request.jwt.claim.sub', '${uid ?? ''}', false);`);
  await db.exec(`select set_config('request.jwt.claims', '${uid ? JSON.stringify({ sub: uid, aal: 'aal2' }) : '{}'}', false);`);
}

async function asSuper() {
  await db.exec('reset role;');
  await db.exec("select set_config('request.jwt.claim.sub', '', false);");
  await db.exec("select set_config('request.jwt.claims', '{}', false);");
}

// ---------------------------------------------------------------------------
// 0. Supabase-shaped harness
// ---------------------------------------------------------------------------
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
  insert into auth.users values
    ('${OWNER}', 'owner@example.invalid', now()),
    ('${SELLER}', 'seller@example.invalid', now()),
    ('${BUYER}', 'buyer@example.invalid', now()),
    ('${SUSPENDED}', 'suspended@example.invalid', now());
`);

// ---------------------------------------------------------------------------
// 1. Apply the staging chain
// ---------------------------------------------------------------------------
await db.exec(await read('supabase/staging/000_empty_baseline_STAGING_ONLY_HOLD.sql'));
await db.exec(await read('supabase/review/009_backend_setup_PENDING_APPROVAL.sql'));
await db.exec(await read('supabase/review/010_profiles_registration_PENDING_APPROVAL.sql'));
await db.exec(await read('supabase/review/012_message_trigger_fix_PENDING_APPROVAL.sql'));
await db.exec(await read('supabase/review/022_business_foundation_HOLD_DRAFT.sql'));
await db.exec(await read('supabase/review/023_stays_logistics_HOLD_DRAFT.sql'));

await db.exec("set zammarket.admin_phase1_approved = 'yes';\n" + await read('supabase/staging/047_control_centre_phase1_STAGING_ONLY.sql'));
let bootstrap = await read('supabase/staging/047_control_centre_owner_bootstrap_TEMPLATE.sql');
bootstrap = bootstrap.replace(
  "owner_id uuid := '00000000-0000-0000-0000-000000000000'; -- <-- REPLACE",
  `owner_id uuid := '${OWNER}';`
);
await db.exec(bootstrap);

const phase2 = "set zammarket.admin_phase2_approved = 'yes';\n";
await db.exec(phase2 + await read('supabase/staging/048_control_centre_schema_STAGING_ONLY.sql'));
await db.exec(phase2 + await read('supabase/staging/049_control_centre_queries_STAGING_ONLY.sql'));
await db.exec(phase2 + await read('supabase/staging/050_control_centre_commands_STAGING_ONLY.sql'));
step('staging chain 000-050 applied');

// Profiles: complete members can post and message.
await db.exec(`
  insert into public.marketplace_profiles (id, username, shop_name, account_type) values
    ('${SELLER}', 'seller_one', 'Seller One Shop', 'individual'),
    ('${BUYER}', 'buyer_one', 'Buyer One', 'individual'),
    ('${SUSPENDED}', 'suspended_one', 'Suspended Shop', 'individual');
`);

// Preflight must run clean and report 052 absent.
await db.exec(await read('supabase/staging/052_coordination_spine_PREFLIGHT_READ_ONLY.sql'));
const pre = (await db.query(`
  select
    exists (select 1 from information_schema.columns
      where table_schema='public' and table_name='business_organisations'
        and column_name='verification_state') as verification_exists,
    to_regprocedure('public.marketplace_account_state()') is not null as account_state_exists
`)).rows[0];
assert.equal(pre.verification_exists, false);
assert.equal(pre.account_state_exists, false);
step('052 preflight runs clean and confirms 052 is not applied');

// ---------------------------------------------------------------------------
// 2. Apply 052
// ---------------------------------------------------------------------------
await db.exec("set zammarket.coordination_052_approved = 'yes';\n" + await read('supabase/staging/052_coordination_spine_STAGING_ONLY.sql'));
await db.exec(await read('supabase/staging/052_coordination_spine_VERIFY_READ_ONLY.sql'));
step('052 applied and its read-only verification runs clean');

// Re-running 052 must stop, not silently duplicate.
await assert.rejects(
  db.exec("set zammarket.coordination_052_approved = 'yes';\n" + await read('supabase/staging/052_coordination_spine_STAGING_ONLY.sql')),
  /052 already applied/
);
await db.exec('rollback').catch(() => {});
step('re-running 052 stops with an explicit already-applied error');

// ---------------------------------------------------------------------------
// 3. A suspended seller's listing is hidden publicly, visible to the seller
// ---------------------------------------------------------------------------
await asRole('authenticated', SUSPENDED);
await db.exec(`
  insert into public.listings (user_id, title, price, category, location, description)
  values ('${SUSPENDED}', 'Before suspension', 120, 'Electronics', 'Lusaka', 'A listing created before the suspension.');
`);
const listingId = (await db.query(`
  select id from public.listings where user_id = '${SUSPENDED}' order by created_at desc limit 1
`)).rows[0].id;

await asSuper();
await db.exec(`
  insert into public.marketplace_admin_restrictions (user_id, kind, reason, created_by)
  values ('${SUSPENDED}', 'suspension', 'Repeated policy violations in test data.', '${OWNER}');
`);

await asRole('anon');
const anonVisible = (await db.query(`select count(*)::int as n from public.listings where id = '${listingId}'`)).rows[0].n;
assert.equal(anonVisible, 0, 'suspended seller listings are hidden from anon');

await asRole('authenticated', SUSPENDED);
const ownVisible = (await db.query(`select count(*)::int as n from public.listings where id = '${listingId}'`)).rows[0].n;
assert.equal(ownVisible, 1, 'the suspended seller still sees their own listing');
step('suspension hides the listing from the public and keeps it visible to the owner');

// ---------------------------------------------------------------------------
// 4. A suspended account cannot create new records
// ---------------------------------------------------------------------------
await assert.rejects(
  db.exec(`
    insert into public.listings (user_id, title, price, category, location, description)
    values ('${SUSPENDED}', 'After suspension', 50, 'Electronics', 'Lusaka', 'This insert must be blocked.');
  `),
  /restricted and cannot create new records/
);
step('suspended account cannot insert a listing');

// Conversation exists from before the suspension; the suspended sender is blocked.
await asSuper();
const conversationId = (await db.query(`
  insert into public.conversations (listing_id, listing_title, buyer_id, seller_id)
  values ('${listingId}', 'Before suspension', '${BUYER}', '${SUSPENDED}')
  returning id
`)).rows[0].id;

await asRole('authenticated', SUSPENDED);
await assert.rejects(
  db.exec(`insert into public.messages (conversation_id, sender_id, body)
           values ('${conversationId}', '${SUSPENDED}', 'Blocked message')`),
  /restricted and cannot create new records/
);
step('suspended account cannot send a message');

// Conversations are created through start_conversation(), not a client insert.
await asRole('authenticated', SELLER);
const sellerListingId = (await db.query(`
  insert into public.listings (user_id, title, price, category, location, description)
  values ('${SELLER}', 'Seller listing', 75, 'Electronics', 'Lusaka', 'A listing a suspended buyer may try to message.')
  returning id
`)).rows[0].id;

await asRole('authenticated', SUSPENDED);
await assert.rejects(
  db.exec(`select public.start_conversation('${sellerListingId}')`),
  /restricted and cannot create new records/
);
step('suspended account cannot start a conversation');

await assert.rejects(
  db.exec(`insert into public.business_organisations (kind, name, description, location)
           values ('small_business', 'Suspended Shop', 'A business profile that must be blocked.', 'Lusaka')`),
  /restricted and cannot create new records/
);
step('suspended account cannot create a business profile');

// ---------------------------------------------------------------------------
// 5. The account-state RPC explains the restriction and the appeal path
// ---------------------------------------------------------------------------
const state = (await db.query('select public.marketplace_account_state() as value')).rows[0].value;
assert.equal(state.restricted, true);
assert.equal(state.kind, 'suspension');
assert.match(state.reason, /policy violations/);
assert.match(state.appeal, /support request/);
assert.match(state.appeal, /reference/);
step('marketplace_account_state() returns restriction, reason and appeal reference');

await asRole('authenticated', BUYER);
const clean = (await db.query('select public.marketplace_account_state() as value')).rows[0].value;
assert.equal(clean.restricted, false);
assert.equal(clean.kind, null);
step('an unrestricted account gets restricted=false');

// ---------------------------------------------------------------------------
// 6. Verification decision reaches the business row and the public probe
// ---------------------------------------------------------------------------
await asRole('authenticated', SELLER);
const organisationId = (await db.query(`
  insert into public.business_organisations (kind, name, description, location)
  values ('small_business', 'Seller One Ltd', 'A genuine business used for the verification test.', 'Lusaka')
  returning id
`)).rows[0].id;

await asSuper();
await db.exec(`
  insert into public.marketplace_business_verifications (organisation_id, state, note, reviewer_id)
  values ('${organisationId}', 'verified', 'Documents reviewed in test data.', '${OWNER}');
`);
const mirrored = (await db.query(`
  select verification_state from public.business_organisations where id = '${organisationId}'
`)).rows[0].verification_state;
assert.equal(mirrored, 'verified', 'the decision mirrors onto business_organisations');
step('a verification decision sets business_organisations.verification_state');

await asRole('anon');
const verifiedProbe = (await db.query(`select public.marketplace_business_verified('${SELLER}') as v`)).rows[0].v;
const buyerProbe = (await db.query(`select public.marketplace_business_verified('${BUYER}') as v`)).rows[0].v;
assert.equal(verifiedProbe, true, 'verified business is public');
assert.equal(buyerProbe, false, 'unverified account is not badged');
step('marketplace_business_verified() is true only for the verified owner');

const viewColumn = (await db.query(`
  select data_type from information_schema.columns
   where table_schema='public' and table_name='public_business_profiles'
     and column_name='verification_state'
`)).rows[0];
assert.equal(viewColumn.data_type, 'text');
step('public_business_profiles exposes verification_state');

// Rejection must also mirror.
await asSuper();
await db.exec(`
  update public.marketplace_business_verifications
     set state = 'rejected', note = 'Rejected in test data.'
   where organisation_id = '${organisationId}';
`);
const rejected = (await db.query(`
  select verification_state from public.business_organisations where id = '${organisationId}'
`)).rows[0].verification_state;
assert.equal(rejected, 'rejected');
step('a later rejection replaces the state');

// ---------------------------------------------------------------------------
// 7. Price snapshots are frozen against catalogue edits
// ---------------------------------------------------------------------------
await asSuper();
const requestId = (await db.query(`
  insert into public.marketplace_subscription_requests (owner_id, plan_code)
  values ('${SELLER}', 'starter')
  returning id, plan_label_snapshot, monthly_minor_snapshot
`)).rows[0];
assert.equal(requestId.plan_label_snapshot, 'Starter');
assert.equal(Number(requestId.monthly_minor_snapshot), 9900);
step('a new subscription request snapshots the current plan price');

await db.exec(`update public.marketplace_plan_catalogue set monthly_minor = 19900 where code = 'starter'`);
await db.exec(`update public.marketplace_subscription_requests set state = 'approved' where id = '${requestId.id}'`);
const frozen = (await db.query(`
  select plan_label_snapshot, monthly_minor_snapshot, state
    from public.marketplace_subscription_requests where id = '${requestId.id}'
`)).rows[0];
assert.equal(frozen.plan_label_snapshot, 'Starter');
assert.equal(Number(frozen.monthly_minor_snapshot), 9900, 'the agreed price must not follow the catalogue');
assert.equal(frozen.state, 'approved');
step('a plan price edit does not re-price an existing request');

// The live catalogue itself did change, so the app shows the new price.
const catalogue = (await db.query(`select monthly_minor from public.marketplace_plan_catalogue where code='starter'`)).rows[0];
assert.equal(Number(catalogue.monthly_minor), 19900);
step('the catalogue edit still applies to future requests');

// ---------------------------------------------------------------------------
// 8. Object-level guarantees
// ---------------------------------------------------------------------------
const objects = (await db.query(`
  select
    (select count(*)::int from pg_trigger t
      where t.tgname in ('a1_marketplace_listing_restriction','a1_marketplace_message_restriction',
                         'a1_marketplace_conversation_restriction','a1_business_org_restriction',
                         'a1_marketplace_business_verification_sync','a1_marketplace_subscription_snapshot')
        and not t.tgisinternal) as triggers,
    (select count(*)::int from pg_policies
      where schemaname='public' and tablename='listings'
        and policyname='account_suspension_visibility' and permissive='RESTRICTIVE') as policy,
    (select count(*)::int from pg_proc p
      where p.proname in ('account_restriction_kind','account_restricted','account_suspended',
                          'marketplace_account_state','marketplace_restriction_guard',
                          'marketplace_business_verification_sync','marketplace_business_verified',
                          'marketplace_subscription_snapshot_guard')
        and p.prosecdef and coalesce(array_to_string(p.proconfig, ','), '') = 'search_path=""') as definer_functions,
    (select count(*)::int from pg_proc p
      where p.proname in ('account_restriction_kind','account_restricted',
                          'marketplace_restriction_guard','marketplace_business_verification_sync',
                          'marketplace_subscription_snapshot_guard')
        and has_function_privilege('anon', p.oid, 'EXECUTE')) as anon_internal_exec
`)).rows[0];
assert.equal(objects.triggers, 6, 'six coordination triggers');
assert.equal(objects.policy, 1, 'one restrictive suspension policy');
assert.equal(objects.definer_functions, 8, 'eight definer helpers with an empty search_path');
assert.equal(objects.anon_internal_exec, 0, 'no internal helper is executable by anon');
step('objects: 6 triggers, 1 restrictive policy, 8 pinned definer helpers, no anon internals');

// The existing 009/010/048 policies are still present.
const preserved = (await db.query(`
  select count(*)::int as n from pg_policies
   where schemaname='public' and tablename='listings'
     and policyname in ('zammarket_listing_visibility_guard','zammarket_listing_read',
                        'zammarket_listing_insert_guard','zammarket_listing_insert',
                        'admin_listing_visibility','marketplace_member_listing_insert',
                        'marketplace_member_listing_update','marketplace_member_listing_delete')
`)).rows[0].n;
assert.equal(preserved, 8, 'all prior listing policies survive');
step('prior listing policies survive alongside the new restrictive policy');

await db.close();
console.log('Coordination spine validation passed: restrictions enforced, verification mirrored, prices frozen.');
