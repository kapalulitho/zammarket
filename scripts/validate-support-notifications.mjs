// Disposable, in-memory PostgreSQL only. Never connects to Supabase.
//
// Proves the 053 support + notification bundle against the exact staging chain:
//   000 -> 009 -> 010 -> 012 -> 022 -> 023 -> 047 -> owner -> 048 -> 049 -> 050
//   -> 052 -> 053
//
// It checks behaviour, not just object names:
//   - a user can file a report and read only their own reports;
//   - duplicate open reports are returned instead of duplicated;
//   - a user can open a support request and read their own thread;
//   - an admin requester-visible reply reaches the requester, an internal reply
//     does not;
//   - another user cannot read the thread;
//   - restrictions, verification, listing moderation, subscription decisions and
//     finance entries fan out as notifications;
//   - notification RLS keeps one user's rows away from another;
//   - no intake or internal helper is executable by anon.
//
// Usage: node scripts/validate-support-notifications.mjs
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import { PGlite } from '../.validation/node_modules/@electric-sql/pglite/dist/index.js';

const OWNER = 'c7cd7260-a020-4f6b-bc68-2f5a8974f39a';
const SELLER = '11111111-1111-1111-1111-111111111111';
const BUYER = '22222222-2222-2222-2222-222222222222';
const OTHER = '33333333-3333-3333-3333-333333333333';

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
    ('${OTHER}', 'other@example.invalid', now());
`);

// ---------------------------------------------------------------------------
// 1. Apply the staging chain through 052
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
await db.exec("set zammarket.coordination_052_approved = 'yes';\n" + await read('supabase/staging/052_coordination_spine_STAGING_ONLY.sql'));
step('staging chain 000-052 applied');

await db.exec(`
  insert into public.marketplace_profiles (id, username, shop_name, account_type) values
    ('${SELLER}', 'seller_one', 'Seller One Shop', 'individual'),
    ('${BUYER}', 'buyer_one', 'Buyer One', 'individual'),
    ('${OTHER}', 'other_one', 'Other One', 'individual');
`);

// A listing and a business owned by the seller, used by the fan-out tests.
await asRole('authenticated', SELLER);
const listingId = (await db.query(`
  insert into public.listings (user_id, title, price, category, location, description)
  values ('${SELLER}', 'Validation listing', 100, 'Electronics', 'Lusaka', 'A listing used by the 053 validation.')
  returning id
`)).rows[0].id;
const organisationId = (await db.query(`
  insert into public.business_organisations (kind, name, description, location)
  values ('small_business', 'Validation Ltd', 'A genuine business used by the 053 validation.', 'Lusaka')
  returning id
`)).rows[0].id;
step('seller owns a listing and a business for the fan-out tests');

// ---------------------------------------------------------------------------
// 2. Preflight, apply and verify 053
// ---------------------------------------------------------------------------
await asSuper();
await db.exec(await read('supabase/staging/053_support_notifications_PREFLIGHT_READ_ONLY.sql'));
const pre = (await db.query(`
  select
    to_regprocedure('public.prepare_safety_submission(text,text,text,text)') is not null as intake_exists,
    to_regprocedure('public.support_open(text,text,text)') is not null as support_exists
`)).rows[0];
assert.equal(pre.intake_exists, false);
assert.equal(pre.support_exists, false);
step('053 preflight runs clean and confirms 053 is not applied');

await db.exec("set zammarket.support_053_approved = 'yes';\n" + await read('supabase/staging/053_support_notifications_STAGING_ONLY.sql'));
await db.exec(await read('supabase/staging/053_support_notifications_VERIFY_READ_ONLY.sql'));
step('053 applied and its read-only verification runs clean');

await assert.rejects(
  db.exec("set zammarket.support_053_approved = 'yes';\n" + await read('supabase/staging/053_support_notifications_STAGING_ONLY.sql')),
  /053 already applied/
);
await db.exec('rollback').catch(() => {});
step('re-running 053 stops with an explicit already-applied error');

// ---------------------------------------------------------------------------
// 3. Report intake: owner resolution, dedupe, own-only reads
// ---------------------------------------------------------------------------
await asRole('authenticated', BUYER);
const report = (await db.query(`
  select public.prepare_safety_submission(
    'business_verification', '${organisationId}', 'Suspected scam',
    'A non-sensitive staging description of the reported issue for validation.'
  ) as value
`)).rows[0].value;
assert.equal(report.target_kind, 'business', 'business_verification maps to business');
assert.equal(report.duplicate, false);
assert.ok(report.id);
const reportId = report.id;

const duplicate = (await db.query(`
  select public.prepare_safety_submission(
    'business_verification', '${organisationId}', 'Suspected scam',
    'A non-sensitive staging description of the reported issue for validation.'
  ) as value
`)).rows[0].value;
assert.equal(duplicate.duplicate, true);
assert.equal(duplicate.id, reportId, 'the same open report is returned, not duplicated');
step('report intake resolves the business owner and blocks duplicate open reports');

await asSuper();
const resolvedOwner = (await db.query(`
  select owner_id from public.marketplace_safety_requests where id = '${reportId}'
`)).rows[0].owner_id;
assert.equal(resolvedOwner, SELLER);
step('the report records the business owner as the target owner');

await asRole('authenticated', BUYER);
const buyerReports = (await db.query('select public.my_safety_requests(50) as value')).rows[0].value;
assert.equal(buyerReports.length, 1);
assert.equal(buyerReports[0].id, reportId);

await asRole('authenticated', OTHER);
const otherReports = (await db.query('select public.my_safety_requests(50) as value')).rows[0].value;
assert.equal(otherReports.length, 0, 'another user cannot see the report');
step('my_safety_requests() returns only the caller’s own reports');

// The admin fan-out reached the owner, who holds reports.read.
await asSuper();
const ownerReportNote = (await db.query(`
  select count(*)::int as n from public.marketplace_notifications
   where recipient_id = '${OWNER}' and target_kind = 'safety_request' and target_id = '${reportId}'
`)).rows[0].n;
assert.equal(ownerReportNote, 1);
step('a new report notifies staff who hold reports.read');

// ---------------------------------------------------------------------------
// 4. Support intake, thread, replies and closure
// ---------------------------------------------------------------------------
await asRole('authenticated', BUYER);
const ticket = (await db.query(`
  select public.support_open(
    'Review my account restriction', 'account',
    'Please review the restriction recorded on my account for validation.'
  ) as value
`)).rows[0].value;
assert.ok(ticket.id);
const ticketId = ticket.id;

const received = (await db.query(`
  select count(*)::int as n from public.marketplace_notifications
   where recipient_id = '${BUYER}' and title = 'Support request received'
`)).rows[0].n;
assert.equal(received, 1);
step('opening a support request notifies the requester');

const thread = (await db.query(`select public.support_thread('${ticketId}') as value`)).rows[0].value;
assert.equal(thread.ticket.state, 'open');
assert.equal(thread.events.length, 1);
assert.equal(thread.events[0].mine, true);
step('the requester can read their own thread');

await asRole('authenticated', OTHER);
await assert.rejects(
  db.query(`select public.support_thread('${ticketId}')`),
  /Support ticket not found/
);
step('another user cannot read the thread');

await asRole('authenticated', OWNER);
const reply = (await db.query(`
  select public.admin_command('support.reply', jsonb_build_object(
    'ticket_id', '${ticketId}',
    'body', 'We are reviewing your request now.',
    'visibility', 'requester'
  )) as value
`)).rows[0].value;
assert.equal(reply.ok, true);
step('an administrator can record a requester-visible support reply');

await asRole('authenticated', BUYER);
const afterReply = (await db.query(`select public.support_thread('${ticketId}') as value`)).rows[0].value;
assert.equal(afterReply.events.length, 2);
assert.equal(afterReply.events[1].mine, false);
const replyNote = (await db.query(`
  select count(*)::int as n from public.marketplace_notifications
   where recipient_id = '${BUYER}' and title = 'Support replied'
`)).rows[0].n;
assert.equal(replyNote, 1);
step('the requester sees the reply and receives a notification');

await asRole('authenticated', OWNER);
await db.query(`
  select public.admin_command('support.reply', jsonb_build_object(
    'ticket_id', '${ticketId}',
    'body', 'Internal note that the requester must not see.',
    'visibility', 'internal'
  ))
`);
await db.query(`
  select public.admin_command('support.status', jsonb_build_object(
    'ticket_id', '${ticketId}', 'state', 'pending', 'reason', 'Awaiting more information.'
  ))
`);
step('an internal reply and a status change are recorded by staff');

await asRole('authenticated', BUYER);
const afterInternal = (await db.query(`select public.support_thread('${ticketId}') as value`)).rows[0].value;
assert.equal(afterInternal.events.length, 2, 'internal notes stay hidden');
assert.equal(afterInternal.ticket.state, 'pending');
const statusNote = (await db.query(`
  select count(*)::int as n from public.marketplace_notifications
   where recipient_id = '${BUYER}' and title = 'Support request updated'
`)).rows[0].n;
assert.equal(statusNote, 1);
step('internal notes stay hidden and the status change notifies the requester');

const replied = (await db.query(`
  select public.support_reply('${ticketId}', 'Here is the extra information you asked for.') as value
`)).rows[0].value;
assert.equal(replied.state, 'open');
step('the requester can reply and reopen a pending request');

const closed = (await db.query(`select public.support_close('${ticketId}') as value`)).rows[0].value;
assert.equal(closed.state, 'closed');
await assert.rejects(
  db.query(`select public.support_reply('${ticketId}', 'One more message.')`),
  /closed/
);
step('the requester can close the request, and a closed request rejects replies');

// ---------------------------------------------------------------------------
// 5. Decision fan-out: restriction, verification, listing, subscription, finance
// ---------------------------------------------------------------------------
await asSuper();
const restrictionId = (await db.query(`
  insert into public.marketplace_admin_restrictions (user_id, kind, reason, created_by)
  values ('${OTHER}', 'restriction', 'Validation restriction for notification fan-out.', '${OWNER}')
  returning id
`)).rows[0].id;
const restrictedNote = (await db.query(`
  select count(*)::int as n from public.marketplace_notifications
   where recipient_id = '${OTHER}' and title = 'Account restriction active'
`)).rows[0].n;
assert.equal(restrictedNote, 1);
await db.exec(`update public.marketplace_admin_restrictions set state = 'lifted', lifted_by = '${OWNER}', lifted_at = now() where id = '${restrictionId}'`);
const liftedNote = (await db.query(`
  select count(*)::int as n from public.marketplace_notifications
   where recipient_id = '${OTHER}' and title = 'Account restriction lifted'
`)).rows[0].n;
assert.equal(liftedNote, 1);
step('a restriction and its lifting each notify the affected account');

await asSuper();
await db.exec(`
  insert into public.marketplace_business_verifications (organisation_id, state, note, reviewer_id)
  values ('${organisationId}', 'verified', 'Validation decision.', '${OWNER}')
`);
const verifiedNote = (await db.query(`
  select count(*)::int as n from public.marketplace_notifications
   where recipient_id = '${SELLER}' and title = 'Business verification approved'
`)).rows[0].n;
assert.equal(verifiedNote, 1);
step('a verification decision notifies the business owner');

await asSuper();
await db.exec(`
  insert into public.marketplace_listing_moderation (listing_id, hidden, reason, updated_by)
  values ('${listingId}', true, 'Validation moderation decision.', '${OWNER}')
`);
const hiddenNote = (await db.query(`
  select count(*)::int as n from public.marketplace_notifications
   where recipient_id = '${SELLER}' and title = 'Listing visibility decision recorded'
`)).rows[0].n;
assert.equal(hiddenNote, 1);
step('a listing moderation decision notifies the seller');

await asSuper();
const subscriptionId = (await db.query(`
  insert into public.marketplace_subscription_requests (owner_id, plan_code)
  values ('${SELLER}', 'starter')
  returning id
`)).rows[0].id;
await db.exec(`update public.marketplace_subscription_requests set state = 'approved' where id = '${subscriptionId}'`);
const subscriptionNote = (await db.query(`
  select count(*)::int as n from public.marketplace_notifications
   where recipient_id = '${SELLER}' and title = 'Subscription request approved'
`)).rows[0].n;
assert.equal(subscriptionNote, 1);
step('a subscription decision notifies the owner');

await asSuper();
await db.exec(`
  insert into public.marketplace_finance_ledger
    (user_id, kind, amount_minor, currency, reason, idempotency_key, created_by)
  values ('${SELLER}', 'credit', 5000, 'ZMW', 'Validation credit entry.', 'validation-053-credit-1', '${OWNER}')
`);
const financeNote = (await db.query(`
  select count(*)::int as n from public.marketplace_notifications
   where recipient_id = '${SELLER}' and title = 'Account credit recorded'
`)).rows[0].n;
assert.equal(financeNote, 1);
step('a finance entry notifies the account holder');

// ---------------------------------------------------------------------------
// 6. Notification RLS: own rows only, read_at updates only on own rows
// ---------------------------------------------------------------------------
await asSuper();
const sellerNoteId = (await db.query(`
  select id from public.marketplace_notifications where recipient_id = '${SELLER}' limit 1
`)).rows[0].id;

await asRole('authenticated', BUYER);
const hiddenRow = await db.query(`
  update public.marketplace_notifications set read_at = now()
   where id = '${sellerNoteId}' returning id
`);
assert.equal(hiddenRow.rows.length, 0, 'another user cannot mark a seller notification read');
const buyerNote = (await db.query(`
  select id from public.marketplace_notifications limit 1
`)).rows[0];
assert.ok(buyerNote, 'the buyer can read their own notifications');
const ownRow = await db.query(`
  update public.marketplace_notifications set read_at = now()
   where id = '${buyerNote.id}' returning id
`);
assert.equal(ownRow.rows.length, 1, 'a user can mark their own notification read');
step('notification RLS exposes only the caller’s rows and read_at is self-service');

// ---------------------------------------------------------------------------
// 7. Object-level guarantees
// ---------------------------------------------------------------------------
await asSuper();
const objects = (await db.query(`
  select
    (select count(*)::int from pg_proc p
      where p.proname in ('prepare_safety_submission','my_safety_requests',
                          'support_open','support_my_tickets','support_thread',
                          'support_reply','support_close')
        and p.prosecdef
        and coalesce(array_to_string(p.proconfig, ','), '') = 'search_path=""'
        and has_function_privilege('authenticated', p.oid, 'EXECUTE')
        and not has_function_privilege('anon', p.oid, 'EXECUTE')) as intake_rpcs,
    (select count(*)::int from pg_proc p
      where p.proname in ('marketplace_notify','marketplace_notify_admins',
                          'marketplace_notification_restriction','marketplace_notification_verification',
                          'marketplace_notification_listing_moderation','marketplace_notification_subscription',
                          'marketplace_notification_finance','marketplace_notification_support_event',
                          'marketplace_notification_support_ticket','marketplace_notification_safety')
        and (has_function_privilege('anon', p.oid, 'EXECUTE')
             or has_function_privilege('authenticated', p.oid, 'EXECUTE'))) as exposed_internals,
    (select count(*)::int from pg_trigger t
      where t.tgname like 'a1_marketplace_notification_%' and t.tgenabled = 'O') as triggers,
    (select count(*)::int from pg_policies
      where schemaname = 'public' and tablename = 'marketplace_notifications') as notification_policies
`)).rows[0];
assert.equal(objects.intake_rpcs, 7, 'seven intake RPCs are signed-in only');
assert.equal(objects.exposed_internals, 0, 'no internal helper is executable by clients');
assert.equal(objects.triggers, 8, 'eight fan-out triggers');
assert.equal(objects.notification_policies, 2, 'read and mark-read policies');
step('objects: 7 intake RPCs, 8 triggers, 2 policies, no exposed internals');

// 053 must not have enabled enforcement or publishing.
const gates = (await db.query(`
  select enforcement_enabled, finance_enabled
    from public.marketplace_admin_settings where singleton
`)).rows[0];
assert.equal(gates.enforcement_enabled, false);
step('053 leaves listing enforcement disabled');

await db.close();
console.log('Support + notification validation passed: intake is own-only, decisions fan out, internal notes stay hidden.');
