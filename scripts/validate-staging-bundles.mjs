// Proves the one-paste staging bundles execute end to end in disposable PGlite.
// Never connects to Supabase.
//
// Usage: node scripts/validate-staging-bundles.mjs
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import { PGlite } from '../.validation/node_modules/@electric-sql/pglite/dist/index.js';

const OWNER = 'c7cd7260-a020-4f6b-bc68-2f5a8974f39a';
const read = (rel) => fs.readFile(new URL(`../${rel}`, import.meta.url), 'utf8');

async function harness(db) {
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
}

// 1. The combined 052 + 053 bundle from a clean chain.
{
  const db = new PGlite();
  await harness(db);
  await db.exec(await read('ALL_IN_ONE_052_053.sql'));
  const state = (await db.query(`
    select
      exists (select 1 from information_schema.columns
               where table_schema = 'public' and table_name = 'business_organisations'
                 and column_name = 'verification_state') as spine,
      to_regprocedure('public.prepare_safety_submission(text,text,text,text)') is not null as intake,
      to_regclass('public.marketplace_notifications') is not null as notifications
  `)).rows[0];
  assert.equal(state.spine, true, '052 applied');
  assert.equal(state.intake, true, '053 applied');
  assert.equal(state.notifications, true, 'notification table created');
  await db.close();
  console.log('  ok  ALL_IN_ONE_052_053.sql applies both bundles in one paste');
}

// 2. The standalone 053 bundle after 052 is already applied.
{
  const db = new PGlite();
  await harness(db);
  await db.exec("set zammarket.coordination_052_approved = 'yes';\n" + await read('supabase/staging/052_coordination_spine_STAGING_ONLY.sql'));
  await db.exec(await read('supabase/staging/052_coordination_spine_VERIFY_READ_ONLY.sql'));
  await db.exec(await read('ALL_IN_ONE_053.sql'));
  const state = (await db.query(`
    select
      to_regprocedure('public.support_open(text,text,text)') is not null as intake,
      (select count(*)::int from pg_trigger where tgname like 'a1_marketplace_notification_%' and tgenabled = 'O') as triggers
  `)).rows[0];
  assert.equal(state.intake, true, '053 applied after 052');
  assert.equal(state.triggers, 8, 'all eight fan-out triggers installed');
  await db.close();
  console.log('  ok  ALL_IN_ONE_053.sql applies on top of an existing 052');
}

// 3. The standalone 052 bundle from a clean chain.
{
  const db = new PGlite();
  await harness(db);
  await db.exec(await read('ALL_IN_ONE_052.sql'));
  const state = (await db.query(`
    select
      exists (select 1 from information_schema.columns
               where table_schema = 'public' and table_name = 'business_organisations'
                 and column_name = 'verification_state') as spine,
      to_regprocedure('public.marketplace_account_state()') is not null as account_state,
      to_regclass('public.marketplace_notifications') is null as no_053
  `)).rows[0];
  assert.equal(state.spine, true, '052 applied');
  assert.equal(state.account_state, true, 'account state helper created');
  assert.equal(state.no_053, true, '052 bundle does not apply 053');
  await db.close();
  console.log('  ok  ALL_IN_ONE_052.sql applies on its own');
}

// 4. The 054 publication bundle: verify, switch on, publish, withdraw.
{
  const db = new PGlite();
  await harness(db);
  await db.exec(await read('ALL_IN_ONE_052_053.sql'));
  const SELLER = '11111111-1111-1111-1111-111111111111';
  const VERIFIED = 'aaaaaaaa-0000-0000-0000-000000000001';
  const UNVERIFIED = 'aaaaaaaa-0000-0000-0000-000000000002';
  await db.exec(`
    insert into auth.users values ('${SELLER}', 'seller@example.invalid', now());
    alter table public.business_organisations disable trigger user;
    insert into public.business_organisations (id, owner_id, kind, name, description, location)
    values ('${VERIFIED}', '${SELLER}', 'small_business',
            'Chilenje Hardware', 'Tools, paint and building supplies', 'Lusaka');
    insert into public.business_organisations (id, owner_id, kind, name, description, location)
    values ('${UNVERIFIED}', '${SELLER}', 'small_business',
            'Unverified Shop', 'A shop that has not been verified yet', 'Lusaka');
    alter table public.business_organisations enable trigger user;
    insert into public.marketplace_business_verifications (organisation_id, state, note, reviewer_id)
    values ('${VERIFIED}', 'verified', 'Documents checked at the counter', '${OWNER}');
  `);

  await db.exec(await read('ALL_IN_ONE_054.sql'));

  const state = (await db.query(`
    select
      to_regprocedure('public.admin_business_publish(jsonb)') is not null as publish_action,
      (select publish_profiles from public.business_foundation_settings where singleton) as channel,
      (select count(*)::int from public.public_business_profiles) as visible
  `)).rows[0];
  assert.equal(state.publish_action, true, '054 applied');
  assert.equal(state.channel, false, 'public directory starts off');
  assert.equal(state.visible, 0, 'nothing is public before approval');

  await db.exec(`select set_config('request.jwt.claim.sub', '${OWNER}', false);`);
  await db.exec(`select set_config('request.jwt.claims', '{"sub":"${OWNER}","aal":"aal2"}', false);`);

  const listing = (await db.query(`select public.admin_query('businesses') as result`)).rows[0].result;
  const verifiedRow = listing.rows.find(row => row.id === VERIFIED);
  assert.equal(verifiedRow?.status, 'draft', 'business list includes public status');

  const switched = (await db.query(
    `select public.admin_business_channel('{"enabled": true, "reason": "Owner approved the staging directory"}'::jsonb) as result`
  )).rows[0].result;
  assert.equal(switched.publish_profiles, true, 'owner switched the directory on');

  const published = (await db.query(
    `select public.admin_business_publish('{"action": "publish", "organisation_id": "${VERIFIED}", "reason": "Verification documents checked"}'::jsonb) as result`
  )).rows[0].result;
  assert.equal(published.status, 'published', 'verified business published');
  assert.equal(
    (await db.query('select count(*)::int as n from public.public_business_profiles')).rows[0].n,
    1,
    'published business is visible'
  );

  await assert.rejects(
    db.exec(`select public.admin_business_publish('{"action": "publish", "organisation_id": "${UNVERIFIED}", "reason": "Trying without verification"}'::jsonb);`),
    /Record a verification decision before publishing/,
    'unverified business cannot be published'
  );

  const withdrawn = (await db.query(
    `select public.admin_business_publish('{"action": "unpublish", "organisation_id": "${VERIFIED}", "reason": "Owner paused the listing"}'::jsonb) as result`
  )).rows[0].result;
  assert.equal(withdrawn.status, 'draft', 'business withdrawn to draft');
  assert.equal(
    (await db.query('select count(*)::int as n from public.public_business_profiles')).rows[0].n,
    0,
    'withdrawn business disappears from public reads'
  );

  const audit = (await db.query(`
    select array_agg(action order by action) as actions from public.marketplace_admin_audit_log
  `)).rows[0].actions;
  for (const action of ['businesses.publish', 'businesses.unpublish', 'settings.business_publication']) {
    assert.ok(audit.includes(action), `audit records ${action}`);
  }

  await db.close();
  console.log('  ok  ALL_IN_ONE_054.sql publishes only verified businesses, after owner approval, with audit');
}

// 5. The 055 community bundle: post, publish, enquire, reply, notify, restrict.
{
  const db = new PGlite();
  await harness(db);
  await db.exec(await read('ALL_IN_ONE_052_053.sql'));

  const MEMBER = '22222222-2222-2222-2222-222222222222';
  const ENQUIRER = '33333333-3333-3333-3333-333333333333';
  await db.exec(`
    insert into auth.users values
      ('${MEMBER}', 'member@example.invalid', now()),
      ('${ENQUIRER}', 'enquirer@example.invalid', now());
    insert into public.marketplace_profiles (id, username, shop_name, account_type)
    values
      ('${MEMBER}', 'member', 'Member Shop', 'individual'),
      ('${ENQUIRER}', 'enquirer', 'Enquirer Shop', 'individual');
  `);

  await db.exec(await read('ALL_IN_ONE_055.sql'));

  const capability = (await db.query(`select public.stage3_capabilities() as value`)).rows[0].value;
  assert.equal(capability.version, 2, 'capability probe reports the installed modules');
  assert.equal(capability.private_media, true, 'module media is advertised as private');

  await db.exec(`select set_config('request.jwt.claim.sub', '${MEMBER}', false);`);
  await db.exec(`set role authenticated;`);
  const entry = (await db.query(`
    insert into public.community_entries (kind, title, description, location, status, starts_at)
    values ('event', 'Market day', 'A community market with local makers.', 'Lusaka', 'published', now() + interval '7 days')
    returning id
  `)).rows[0].id;
  await db.exec(`reset role;`);

  await db.exec(`select set_config('request.jwt.claim.sub', '', false);`);
  await db.exec(`set role anon;`);
  assert.equal(
    (await db.query(`select count(*)::int as n from public.community_entries`)).rows[0].n,
    1,
    'anonymous readers see a published module listing'
  );
  await db.exec(`reset role;`);

  await db.exec(`select set_config('request.jwt.claim.sub', '${ENQUIRER}', false);`);
  await db.exec(`set role authenticated;`);
  const enquiry = (await db.query(`
    insert into public.module_enquiries (entry_id, body)
    values ('${entry}', 'Is there space for one more stall?')
    returning id
  `)).rows[0].id;
  await db.exec(`reset role;`);

  const enquiryRow = (await db.query(`
    select sender_id, recipient_id from public.module_enquiries where id = '${enquiry}'
  `)).rows[0];
  assert.equal(enquiryRow.sender_id, ENQUIRER, 'enquiry sender is recorded');
  assert.equal(enquiryRow.recipient_id, MEMBER, 'enquiry is routed to the listing owner');
  assert.equal(
    (await db.query(`
      select count(*)::int as n from public.marketplace_notifications
       where recipient_id = '${MEMBER}' and page = 'Enquiries'
    `)).rows[0].n,
    1,
    'the owner receives one enquiry notification'
  );

  await db.exec(`select set_config('request.jwt.claim.sub', '${MEMBER}', false);`);
  await db.exec(`set role authenticated;`);
  await db.exec(`update public.module_enquiries set reply = 'Yes, one stall is free.' where id = '${enquiry}';`);
  await db.exec(`reset role;`);
  assert.equal(
    (await db.query(`
      select count(*)::int as n from public.marketplace_notifications
       where recipient_id = '${ENQUIRER}' and page = 'Enquiries'
    `)).rows[0].n,
    1,
    'the enquirer receives one reply notification'
  );

  await db.exec(`
    insert into public.marketplace_admin_restrictions (user_id, kind, reason, state, created_by)
    values ('${ENQUIRER}', 'restriction', 'Repeated spam enquiries', 'active', '${MEMBER}');
  `);
  await db.exec(`select set_config('request.jwt.claim.sub', '${ENQUIRER}', false);`);
  await db.exec(`set role authenticated;`);
  await assert.rejects(
    db.exec(`insert into public.module_enquiries (entry_id, body) values ('${entry}', 'Another message');`),
    /restricted/,
    'a restricted account cannot send an enquiry'
  );
  await db.exec(`reset role;`);

  await db.exec(`select set_config('request.jwt.claim.sub', '${MEMBER}', false);`);
  await db.exec(`set role authenticated;`);
  await db.exec(`update public.community_entries set status = 'closed' where id = '${entry}';`);
  await db.exec(`reset role;`);
  await db.exec(`select set_config('request.jwt.claim.sub', '', false);`);
  await db.exec(`set role anon;`);
  assert.equal(
    (await db.query(`select count(*)::int as n from public.community_entries`)).rows[0].n,
    0,
    'a closed listing disappears from public reads without being deleted'
  );
  await db.exec(`reset role;`);

  await db.close();
  console.log('  ok  ALL_IN_ONE_055.sql opens modules, keeps enquiries private, notifies and blocks restricted accounts');
}

// 6. The combined 054 + 055 bundle in one paste.
{
  const db = new PGlite();
  await harness(db);
  await db.exec(await read('ALL_IN_ONE_052_053.sql'));
  await db.exec(await read('ALL_IN_ONE_054_055.sql'));
  const state = (await db.query(`
    select
      to_regprocedure('public.admin_business_publish(jsonb)') is not null as publication,
      to_regclass('public.community_entries') is not null as modules,
      (select publish_profiles from public.business_foundation_settings where singleton) as channel,
      public.stage3_capabilities() ->> 'version' as version
  `)).rows[0];
  assert.equal(state.publication, true, '054 applied in the combined bundle');
  assert.equal(state.modules, true, '055 applied in the combined bundle');
  assert.equal(state.channel, false, 'the public directory still starts off');
  assert.equal(String(state.version), '2', 'module capability reports version 2');
  await db.close();
  console.log('  ok  ALL_IN_ONE_054_055.sql applies both changes in one paste');
}

// 7. The 056 message bundle: receipts, participant check, mutes.
{
  const db = new PGlite();
  await harness(db);
  await db.exec(await read('ALL_IN_ONE_052_053.sql'));

  const BUYER = '44444444-4444-4444-4444-444444444444';
  const SELLER = '55555555-5555-5555-5555-555555555555';
  const STRANGER = '66666666-6666-6666-6666-666666666666';
  await db.exec(`
    insert into auth.users values
      ('${BUYER}', 'buyer@example.invalid', now()),
      ('${SELLER}', 'seller@example.invalid', now()),
      ('${STRANGER}', 'stranger@example.invalid', now());
    insert into public.conversations (id, listing_id, listing_title, buyer_id, seller_id)
    values ('cccccccc-cccc-cccc-cccc-cccccccccccc', 'listing-1', 'Second-hand desk', '${BUYER}', '${SELLER}');
    insert into public.messages (conversation_id, sender_id, body) values
      ('cccccccc-cccc-cccc-cccc-cccccccccccc', '${BUYER}', 'Is the desk still available?'),
      ('cccccccc-cccc-cccc-cccc-cccccccccccc', '${SELLER}', 'Yes, it is.');
  `);

  await db.exec(await read('ALL_IN_ONE_056.sql'));

  const state = (await db.query(`
    select
      exists (select 1 from information_schema.columns
               where table_schema = 'public' and table_name = 'messages'
                 and column_name = 'read_at') as receipt_column,
      to_regprocedure('public.mark_conversation_read(uuid,timestamptz)') is not null as receipt_function,
      (select count(*)::int from pg_class
        where relnamespace = 'public'::regnamespace
          and relname in ('message_notification_settings', 'message_notification_preferences')
          and relrowsecurity) as mute_tables,
      has_function_privilege('anon', 'public.mark_conversation_read(uuid,timestamptz)', 'EXECUTE') as anon_exec
  `)).rows[0];
  assert.equal(state.receipt_column, true, 'read receipts added');
  assert.equal(state.receipt_function, true, 'read function created');
  assert.equal(state.mute_tables, 2, 'both mute tables have row-level security');
  assert.equal(state.anon_exec, false, 'anonymous users cannot mark messages read');

  await db.exec(`select set_config('request.jwt.claim.sub', '${SELLER}', false);`);
  assert.equal(
    (await db.query(`select public.mark_conversation_read('cccccccc-cccc-cccc-cccc-cccccccccccc') as n`)).rows[0].n,
    1,
    'the recipient marks only the other party message as read'
  );
  assert.equal(
    (await db.query(`
      select count(*)::int as n from public.messages
       where conversation_id = 'cccccccc-cccc-cccc-cccc-cccccccccccc'
         and sender_id = '${SELLER}' and read_at is null
    `)).rows[0].n,
    1,
    'the recipient cannot mark their own message read'
  );

  await db.exec(`select set_config('request.jwt.claim.sub', '${STRANGER}', false);`);
  await assert.rejects(
    db.query(`select public.mark_conversation_read('cccccccc-cccc-cccc-cccc-cccccccccccc')`),
    /not part of this conversation/,
    'a stranger cannot mark a conversation read'
  );

  await db.exec(`select set_config('request.jwt.claim.sub', '${BUYER}', false);`);
  await db.exec(`set role authenticated;`);
  await db.exec(`
    insert into public.message_notification_preferences (user_id, muted) values ('${BUYER}', true);
    insert into public.message_notification_settings (user_id, conversation_id, muted)
    values ('${BUYER}', 'cccccccc-cccc-cccc-cccc-cccccccccccc', true);
  `);
  await db.exec(`reset role;`);

  await db.exec(`select set_config('request.jwt.claim.sub', '${SELLER}', false);`);
  await db.exec(`set role authenticated;`);
  assert.equal(
    (await db.query(`select count(*)::int as n from public.message_notification_preferences`)).rows[0].n,
    0,
    'mute preferences are private to their owner'
  );
  await db.exec(`reset role;`);

  await db.close();
  console.log('  ok  ALL_IN_ONE_056.sql adds receipts and private mutes without changing message content');
}

// 8. The combined 054 + 055 + 056 bundle in one paste.
{
  const db = new PGlite();
  await harness(db);
  await db.exec(await read('ALL_IN_ONE_052_053.sql'));
  await db.exec(await read('ALL_IN_ONE_054_055_056.sql'));
  const state = (await db.query(`
    select
      to_regprocedure('public.admin_business_publish(jsonb)') is not null as publication,
      to_regclass('public.community_entries') is not null as modules,
      exists (select 1 from information_schema.columns
               where table_schema = 'public' and table_name = 'messages'
                 and column_name = 'read_at') as receipts,
      (select publish_profiles from public.business_foundation_settings where singleton) as channel,
      public.stage3_capabilities() ->> 'version' as version
  `)).rows[0];
  assert.equal(state.publication, true, '054 applied in the combined bundle');
  assert.equal(state.modules, true, '055 applied in the combined bundle');
  assert.equal(state.receipts, true, '056 applied in the combined bundle');
  assert.equal(state.channel, false, 'the public directory still starts off');
  assert.equal(String(state.version), '2', 'module capability reports version 2');
  await db.close();
  console.log('  ok  ALL_IN_ONE_054_055_056.sql applies all three changes in one paste');
}

// 9. The 057 accommodation + storefront bundle: simple listing, advanced unit,
//    booking, public stay, branded storefront, collection and ownership guard.
{
  const db = new PGlite();
  await harness(db);
  await db.exec(await read('ALL_IN_ONE_052_053.sql'));
  await db.exec(await read('ALL_IN_ONE_054_055_056.sql'));

  const STRANGER = '77777777-7777-7777-7777-777777777777';
  const BUSINESS = 'bbbbbbbb-0000-0000-0000-000000000057';
  const PRODUCT = 'dddddddd-0000-0000-0000-000000000057';
  await db.exec(`
    insert into auth.users values ('${STRANGER}', 'stranger@example.invalid', now());
    insert into public.marketplace_profiles (id, username, shop_name, account_type, completed_at)
    values ('${OWNER}', 'owner', 'Owner Host', 'individual', now()),
           ('${STRANGER}', 'stranger', 'Stranger', 'individual', now());
    alter table public.business_organisations disable trigger user;
    insert into public.business_organisations (
      id, owner_id, kind, name, description, location, phone, whatsapp, public_email,
      status, verification_state
    ) values (
      '${BUSINESS}', '${OWNER}', 'small_business', 'Kapalu Home & Hardware',
      'Tools, paint and home supplies in Lusaka.', 'Lusaka', '+260970000000', '+260970000000',
      'shop@example.invalid', 'published', 'verified'
    );
    alter table public.business_organisations enable trigger user;
    update public.business_foundation_settings set publish_profiles = true where singleton;
    alter table public.listings disable trigger user;
    insert into public.listings (id, user_id, title, description, price, category, location, status, image_paths)
    values ('${PRODUCT}', '${OWNER}', 'Cordless drill kit', 'A complete cordless drill kit.', 1850, 'Home & Living', 'Lusaka', 'active', '{}');
    alter table public.listings enable trigger user;
  `);

  await db.exec(await read('ALL_IN_ONE_057.sql'));

  const capability = (await db.query(`select public.stage3_capabilities() as value`)).rows[0].value;
  assert.equal(capability.accommodation, true, 'accommodation capability is advertised');
  assert.equal(capability.storefront_designer, true, 'storefront designer capability is advertised');

  await db.exec(`select set_config('request.jwt.claim.sub', '${OWNER}', false);`);
  const stay = (await db.query(`
    select * from public.save_accommodation_listing('{
      "title": "Garden cottage in Kabulonga",
      "property_type": "cottage",
      "description": "A quiet self-contained cottage with a private garden and secure parking.",
      "province": "Lusaka",
      "city": "Lusaka",
      "area": "Kabulonga",
      "price": 650,
      "price_period": "night",
      "capacity_guests": 2,
      "bedrooms": 1,
      "beds": 1,
      "bathrooms": 1,
      "facilities": ["Wi-Fi", "Secure parking", "Kitchen"],
      "photos": ["https://example.invalid/cottage.jpg"],
      "availability_mode": "contact",
      "minimum_stay": 2,
      "contact_method": "message",
      "status": "published"
    }'::jsonb)
  `)).rows[0];
  assert.equal(stay.status, 'published', 'simple accommodation publishes without a building tree');
  assert.match(stay.slug, /^garden-cottage-in-kabulonga/, 'public stay URL is generated from the title');

  const unit = (await db.query(`
    select * from public.save_accommodation_unit(jsonb_build_object(
      'listing_id', '${stay.id}',
      'name', 'Garden room',
      'unit_type', 'room',
      'capacity', 2,
      'price', 650,
      'price_period', 'night',
      'status', 'active'
    ))
  `)).rows[0];
  assert.equal(unit.name, 'Garden room', 'advanced unit is stored');

  const booking = (await db.query(`
    select * from public.save_accommodation_booking(jsonb_build_object(
      'listing_id', '${stay.id}',
      'unit_id', '${unit.id}',
      'guest_name', 'Chanda Mwale',
      'guest_phone', '0971111111',
      'check_in', '2026-12-20',
      'check_out', '2026-12-23',
      'guests', 2,
      'status', 'confirmed'
    ))
  `)).rows[0];
  assert.equal(booking.status, 'confirmed', 'advanced booking is stored');
  await assert.rejects(
    db.query(`
      select public.save_accommodation_booking(jsonb_build_object(
        'listing_id', '${stay.id}',
        'unit_id', '${unit.id}',
        'guest_name', 'Overlap Guest',
        'check_in', '2026-12-21',
        'check_out', '2026-12-22',
        'status', 'confirmed'
      ))
    `),
    /overlap/,
    'overlapping confirmed bookings are rejected'
  );

  await db.exec(`select set_config('request.jwt.claim.sub', '', false);`);
  await db.exec(`set role anon;`);
  const publicStay = (await db.query(`
    select title, host_name, has_units from public.public_accommodation_listings where slug = '${stay.slug}'
  `)).rows[0];
  assert.equal(publicStay.title, 'Garden cottage in Kabulonga', 'published stay is publicly visible');
  assert.equal(publicStay.has_units, true, 'advanced units are visible on the public stay');
  assert.equal(
    (await db.query(`select count(*)::int as n from public.public_accommodation_units where listing_id = '${stay.id}'`)).rows[0].n,
    1,
    'public units are exposed through the filtered view'
  );
  await db.exec(`reset role;`);

  await db.exec(`select set_config('request.jwt.claim.sub', '${OWNER}', false);`);
  const storefront = (await db.query(`
    select * from public.save_business_storefront(jsonb_build_object(
      'organisation_id', '${BUSINESS}',
      'slug', 'kapalu-home-hardware',
      'template', 'retail',
      'theme', 'navy-gold',
      'tagline', 'Tools, paint and home essentials.',
      'about', 'Serving Lusaka with practical home and hardware supplies.',
      'sections', jsonb_build_array(
        jsonb_build_object('id', 'hero-1', 'type', 'hero', 'title', 'Everything for the home'),
        jsonb_build_object('id', 'featured-1', 'type', 'featured', 'title', 'Featured this week')
      ),
      'featured_listing_ids', jsonb_build_array('${PRODUCT}'),
      'status', 'published'
    ))
  `)).rows[0];
  assert.equal(storefront.status, 'published', 'approved business can publish its storefront');
  assert.equal(storefront.slug, 'kapalu-home-hardware', 'storefront URL is stable');

  const collection = (await db.query(`
    select * from public.save_storefront_collection(jsonb_build_object(
      'storefront_id', '${storefront.id}',
      'title', 'Workshop essentials',
      'description', 'The tools customers ask for most.',
      'listing_ids', jsonb_build_array('${PRODUCT}')
    ))
  `)).rows[0];
  assert.deepEqual(collection.listing_ids, [PRODUCT], 'collection references the existing product');

  await db.exec(`select set_config('request.jwt.claim.sub', '', false);`);
  await db.exec(`set role anon;`);
  const publicStore = (await db.query(`
    select business_name, slug, template from public.public_storefronts where slug = '${storefront.slug}'
  `)).rows[0];
  assert.equal(publicStore.business_name, 'Kapalu Home & Hardware', 'published storefront is publicly visible');
  assert.equal(
    (await db.query(`select count(*)::int as n from public.public_storefront_collections where storefront_id = '${storefront.id}'`)).rows[0].n,
    1,
    'public collections are visible with the storefront'
  );
  await db.exec(`reset role;`);

  await db.exec(`select set_config('request.jwt.claim.sub', '${STRANGER}', false);`);
  await assert.rejects(
    db.query(`select public.save_business_storefront(jsonb_build_object('organisation_id', '${BUSINESS}', 'slug', 'stolen-store'))`),
    /own business/,
    'another account cannot edit the storefront'
  );
  const conversation = (await db.query(`select public.start_stay_conversation('${stay.id}') as id`)).rows[0].id;
  assert.ok(conversation, 'a guest can start a private conversation about a stay');
  assert.equal(
    (await db.query(`select seller_id from public.conversations where id = '${conversation}'`)).rows[0].seller_id,
    OWNER,
    'the stay conversation is routed to the host'
  );

  await db.close();
  console.log('  ok  ALL_IN_ONE_057.sql adds simple stays, optional advanced records and branded storefronts');
}

// 8. Owner-only 058: the owner enters, a full-capability staff member does not.
{
  const db = new PGlite();
  await harness(db);
  const STAFF = '22222222-2222-2222-2222-222222222222';
  await db.exec(`insert into auth.users values ('${STAFF}', 'staff@example.invalid', now());`);
  await db.exec(`
    insert into public.marketplace_admin_memberships (user_id, role, enabled, mfa_required, granted_by)
    values ('${STAFF}', 'administrator', true, true, '${OWNER}');
  `);
  await db.exec("set zammarket.admin_owner_only_approved = 'yes';\n" + await read('supabase/staging/058_control_centre_owner_only_STAGING_ONLY.sql'));

  // The staff tables survive; nothing was dropped or rewritten.
  const retained = (await db.query(`
    select
      (select count(*)::int from public.marketplace_admin_memberships where user_id = '${STAFF}' and role = 'administrator') as staff,
      (select count(*)::int from public.marketplace_admin_capabilities where role = 'administrator') as capabilities
  `)).rows[0];
  assert.equal(retained.staff, 1, 'the staff membership is retained');
  assert.ok(retained.capabilities > 0, 'the way to grant future staff capability matrix is retained');

  // A staff account at AAL2 is still refused, even though it has capabilities.
  await db.exec(`select set_config('request.jwt.claim.sub', '${STAFF}', false);`);
  await db.exec(`select set_config('request.jwt.claims', '{"sub":"${STAFF}","aal":"aal2"}', false);`);
  await db.exec(`set role authenticated;`);
  const staffState = (await db.query(`select public.admin_access_state() as state`)).rows[0].state;
  const staffSession = (await db.query(`select public.admin_session() as session`)).rows[0].session;
  assert.equal(staffState.authorized, false, 'staff cannot be authorised');
  assert.equal(staffState.role, 'administrator', 'the staff role is still reported');
  assert.deepEqual(staffState.capabilities, [], 'staff receive no capabilities');
  assert.equal(staffSession.authorized, false, 'staff session is refused');
  assert.deepEqual(staffSession.capabilities, [], 'staff session exposes no capabilities');
  await assert.rejects(
    db.query(`select public.admin_has('overview.read')`),
    /permission denied/,
    'staff cannot call the authorisation helper directly'
  );
  await db.exec(`reset role;`);

  // The owner at AAL2 enters with the full owner capability set.
  await db.exec(`select set_config('request.jwt.claim.sub', '${OWNER}', false);`);
  await db.exec(`select set_config('request.jwt.claims', '{"sub":"${OWNER}","aal":"aal2"}', false);`);
  await db.exec(`set role authenticated;`);
  const ownerSession = (await db.query(`select public.admin_session() as session`)).rows[0].session;
  assert.equal(ownerSession.authorized, true, 'the owner at AAL2 is authorised');
  assert.equal(ownerSession.role, 'owner', 'the owner role is reported');
  assert.ok(ownerSession.capabilities.includes('overview.read'), 'the owner receives capabilities');
  await db.exec(`reset role;`);

  // The owner at AAL1 is held at the MFA gate and cannot read anything.
  await db.exec(`select set_config('request.jwt.claims', '{"sub":"${OWNER}","aal":"aal1"}', false);`);
  await db.exec(`set role authenticated;`);
  const aal1 = (await db.query(`select public.admin_session() as session`)).rows[0].session;
  assert.equal(aal1.authorized, false, 'AAL1 is not authorised');
  assert.equal(aal1.mfa_satisfied, false, 'AAL1 is told MFA is required');
  assert.deepEqual(aal1.capabilities, [], 'AAL1 receives no capabilities');
  await db.exec(`reset role;`);

  // Anonymous callers cannot execute the session RPC at all.
  await db.exec(`select set_config('request.jwt.claim.sub', '', false);`);
  await db.exec(`set role anon;`);
  await assert.rejects(
    db.query(`select public.admin_session()`),
    /permission denied/,
    'anonymous callers cannot call the session RPC'
  );
  await db.exec(`reset role;`);

  await db.close();
  console.log('  ok  058_control_centre_owner_only keeps staff tables but admits only the AAL2 owner');
}

console.log('Staging bundle validation passed.');
