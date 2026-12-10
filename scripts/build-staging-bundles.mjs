// Builds the one-paste staging bundles from the reviewed source files.
// Never connects to Supabase. Run: node scripts/build-staging-bundles.mjs
import fs from 'node:fs/promises';
import path from 'node:path';

const root = process.cwd();
const read = (rel) => fs.readFile(path.join(root, rel), 'utf8');

const banner = (title, lines) => [
  '-- ============================================================================',
  `-- ${title}`,
  '-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.',
  '-- Never run this against production tznbkieczyxwpyhpxeui.',
  '-- ============================================================================',
  ...lines.map(line => `-- ${line}`),
  '-- ============================================================================',
  ''
].join('\n');

const part = (label, body) => [
  '',
  '-- ----------------------------------------------------------------------------',
  `-- ${label}`,
  '-- ----------------------------------------------------------------------------',
  body,
  ''
].join('\n');

const p052 = {
  preflight: await read('supabase/staging/052_coordination_spine_PREFLIGHT_READ_ONLY.sql'),
  migration: await read('supabase/staging/052_coordination_spine_STAGING_ONLY.sql'),
  verify: await read('supabase/staging/052_coordination_spine_VERIFY_READ_ONLY.sql')
};
const p053 = {
  preflight: await read('supabase/staging/053_support_notifications_PREFLIGHT_READ_ONLY.sql'),
  migration: await read('supabase/staging/053_support_notifications_STAGING_ONLY.sql'),
  verify: await read('supabase/staging/053_support_notifications_VERIFY_READ_ONLY.sql')
};
const p054 = {
  preflight: await read('supabase/staging/054_business_publication_PREFLIGHT_READ_ONLY.sql'),
  migration: await read('supabase/staging/054_business_publication_STAGING_ONLY.sql'),
  verify: await read('supabase/staging/054_business_publication_VERIFY_READ_ONLY.sql')
};
const p055 = {
  preflight: await read('supabase/staging/055_community_modules_PREFLIGHT_READ_ONLY.sql'),
  migration: await read('supabase/staging/055_community_modules_STAGING_ONLY.sql'),
  verify: await read('supabase/staging/055_community_modules_VERIFY_READ_ONLY.sql')
};
const p056 = {
  preflight: await read('supabase/staging/056_message_receipts_PREFLIGHT_READ_ONLY.sql'),
  migration: await read('supabase/staging/056_message_receipts_STAGING_ONLY.sql'),
  verify: await read('supabase/staging/056_message_receipts_VERIFY_READ_ONLY.sql')
};
const p057 = {
  preflight: await read('supabase/staging/057_accommodation_storefronts_PREFLIGHT_READ_ONLY.sql'),
  migration: await read('supabase/staging/057_accommodation_storefronts_STAGING_ONLY.sql'),
  verify: await read('supabase/staging/057_accommodation_storefronts_VERIFY_READ_ONLY.sql')
};

const bundle052 = [
  banner('ZamNexus 052 coordination spine - ONE-PASTE STAGING BUNDLE', [
    'Use this only when 052 has not been applied.',
    'Contains, in order:',
    '  1. read-only preflight (confirms the chain and that 052 is absent)',
    '  2. the 052 migration with its explicit approval flag',
    '  3. read-only verification and hard guarantees',
    '',
    'Paste the whole file into the staging Supabase SQL Editor and run once.',
    'Expected final notice: "OK: coordination spine guarantees hold".',
    'Never run the migration file on its own: it needs the approval flag above it.',
    'If 053 is also pending, use ALL_IN_ONE_052_053.sql instead.'
  ]),
  part('PART 1 - PREFLIGHT 052 (READ ONLY)', p052.preflight),
  part('PART 2 - APPLY 052', "set zammarket.coordination_052_approved = 'yes';\n\n" + p052.migration),
  part('PART 3 - VERIFY 052 (READ ONLY)', p052.verify)
].join('\n');

const bundle053 = [
  banner('ZamNexus 053 support + notifications - ONE-PASTE STAGING BUNDLE', [
    'Contains, in order:',
    '  1. read-only preflight (confirms the chain, 052 applied, 053 absent)',
    '  2. the 053 migration with its explicit approval flag',
    '  3. read-only verification and hard guarantees',
    '',
    'Paste the whole file into the staging Supabase SQL Editor and run once.',
    'Expected final notice: "OK: support intake and notification guarantees hold".'
  ]),
  part('PART 1 - PREFLIGHT 053 (READ ONLY)', p053.preflight),
  part('PART 2 - APPLY 053', "set zammarket.support_053_approved = 'yes';\n\n" + p053.migration),
  part('PART 3 - VERIFY 053 (READ ONLY)', p053.verify)
].join('\n');

const bundle052053 = [
  banner('ZamNexus 052 + 053 - ONE-PASTE STAGING BUNDLE', [
    'Use this only when neither 052 nor 053 has been applied.',
    'Contains, in order:',
    '  1. 052 read-only preflight',
    '  2. 052 migration with its approval flag',
    '  3. 052 read-only verification',
    '  4. 053 read-only preflight (also stops if 052 failed)',
    '  5. 053 migration with its approval flag',
    '  6. 053 read-only verification',
    '',
    'Paste the whole file into the staging Supabase SQL Editor and run once.',
    'Expected final notice: "OK: support intake and notification guarantees hold".',
    'If 052 is already applied, use ALL_IN_ONE_053.sql instead.'
  ]),
  part('PART 1 - PREFLIGHT 052 (READ ONLY)', p052.preflight),
  part('PART 2 - APPLY 052', "set zammarket.coordination_052_approved = 'yes';\n\n" + p052.migration),
  part('PART 3 - VERIFY 052 (READ ONLY)', p052.verify),
  part('PART 4 - PREFLIGHT 053 (READ ONLY)', p053.preflight),
  part('PART 5 - APPLY 053', "set zammarket.support_053_approved = 'yes';\n\n" + p053.migration),
  part('PART 6 - VERIFY 053 (READ ONLY)', p053.verify)
].join('\n');

const bundle054 = [
  banner('ZamNexus 054 business publication - ONE-PASTE STAGING BUNDLE', [
    'Use this after 052 and 053 are applied.',
    'Contains, in order:',
    '  1. read-only preflight (confirms 049/050/052 and that 054 is absent)',
    '  2. the 054 migration with its explicit approval flag',
    '  3. read-only verification',
    '',
    'Paste the whole file into the staging Supabase SQL Editor and run once.',
    'Expected final notice: "OK: business publication guarantees hold".',
    'Nothing becomes public here: the public directory stays off until the owner',
    'switches it on in Control Centre > Businesses, and each business is published',
    'one at a time after it is verified.'
  ]),
  part('PART 1 - PREFLIGHT 054 (READ ONLY)', p054.preflight),
  part('PART 2 - APPLY 054', "set zammarket.publication_054_approved = 'yes';\n\n" + p054.migration),
  part('PART 3 - VERIFY 054 (READ ONLY)', p054.verify)
].join('\n');

const bundle055 = [
  banner('ZamNexus 055 community modules - ONE-PASTE STAGING BUNDLE', [
    'Use this after 052 and 053 are applied. 054 is independent.',
    'Contains, in order:',
    '  1. read-only preflight (confirms 052/053 and that 055 is absent)',
    '  2. the 055 migration with its explicit approval flag',
    '  3. read-only verification',
    '',
    'Paste the whole file into the staging Supabase SQL Editor and run once.',
    'Expected final notice: "OK: community module guarantees hold".',
    'This turns on Events, Jobs, Services and Learning posting, private',
    'enquiries, notifications and the private marketplace-media bucket.',
    'It does not publish anything by itself: a listing is public only when its',
    'owner chooses "Publish publicly".'
  ]),
  part('PART 1 - PREFLIGHT 055 (READ ONLY)', p055.preflight),
  part('PART 2 - APPLY 055', "set zammarket.community_055_approved = 'yes';\n\n" + p055.migration),
  part('PART 3 - VERIFY 055 (READ ONLY)', p055.verify)
].join('\n');

const bundle054055 = [
  banner('ZamNexus 054 + 055 - ONE-PASTE STAGING BUNDLE', [
    'Use this after 052 and 053 are applied.',
    'Contains, in order:',
    '  1. 054 read-only preflight',
    '  2. 054 business publication, with its approval flag',
    '  3. 054 read-only verification',
    '  4. 055 read-only preflight',
    '  5. 055 community modules, with its approval flag',
    '  6. 055 read-only verification',
    '',
    'Paste the whole file into the staging Supabase SQL Editor and run once.',
    'Expected final notice: "OK: community module guarantees hold".',
    '054 keeps the public business directory off; 055 makes Events, Jobs,',
    'Services and Learning live. Neither publishes anything automatically.'
  ]),
  part('PART 1 - PREFLIGHT 054 (READ ONLY)', p054.preflight),
  part('PART 2 - APPLY 054', "set zammarket.publication_054_approved = 'yes';\n\n" + p054.migration),
  part('PART 3 - VERIFY 054 (READ ONLY)', p054.verify),
  part('PART 4 - PREFLIGHT 055 (READ ONLY)', p055.preflight),
  part('PART 5 - APPLY 055', "set zammarket.community_055_approved = 'yes';\n\n" + p055.migration),
  part('PART 6 - VERIFY 055 (READ ONLY)', p055.verify)
].join('\n');

const bundle056 = [
  banner('ZamNexus 056 message receipts + alert muting - ONE-PASTE STAGING BUNDLE', [
    'Use this after 052 and 053 are applied. 054/055 are independent.',
    'Contains, in order:',
    '  1. read-only preflight (confirms the messaging tables and that 056 is absent)',
    '  2. the 056 migration with its explicit approval flag',
    '  3. read-only verification',
    '',
    'Paste the whole file into the staging Supabase SQL Editor and run once.',
    'Expected final notice: "OK: message receipt and alert guarantees hold".',
    'This adds read receipts and per-conversation / master alert mutes.',
    'It does not change message bodies, conversations or existing policies.'
  ]),
  part('PART 1 - PREFLIGHT 056 (READ ONLY)', p056.preflight),
  part('PART 2 - APPLY 056', "set zammarket.messages_056_approved = 'yes';\n\n" + p056.migration),
  part('PART 3 - VERIFY 056 (READ ONLY)', p056.verify)
].join('\n');

const bundle054055056 = [
  banner('ZamNexus 054 + 055 + 056 - ONE-PASTE STAGING BUNDLE', [
    'Use this after 052 and 053 are applied.',
    'Contains, in order:',
    '  1. 054 business publication, with preflight and verification',
    '  2. 055 community modules, with preflight and verification',
    '  3. 056 message receipts and alert muting, with preflight and verification',
    '',
    'Paste the whole file into the staging Supabase SQL Editor and run once.',
    'Expected final notice: "OK: message receipt and alert guarantees hold".',
    'Nothing becomes public automatically: the business directory stays off and',
    'module listings stay private until their owner publishes them.'
  ]),
  part('PART 1 - PREFLIGHT 054 (READ ONLY)', p054.preflight),
  part('PART 2 - APPLY 054', "set zammarket.publication_054_approved = 'yes';\n\n" + p054.migration),
  part('PART 3 - VERIFY 054 (READ ONLY)', p054.verify),
  part('PART 4 - PREFLIGHT 055 (READ ONLY)', p055.preflight),
  part('PART 5 - APPLY 055', "set zammarket.community_055_approved = 'yes';\n\n" + p055.migration),
  part('PART 6 - VERIFY 055 (READ ONLY)', p055.verify),
  part('PART 7 - PREFLIGHT 056 (READ ONLY)', p056.preflight),
  part('PART 8 - APPLY 056', "set zammarket.messages_056_approved = 'yes';\n\n" + p056.migration),
  part('PART 9 - VERIFY 056 (READ ONLY)', p056.verify)
].join('\n');

const bundle057 = [
  banner('ZamNexus 057 accommodation + business storefronts - ONE-PASTE STAGING BUNDLE', [
    'Use this after 052, 053, 054, 055 and 056 are applied.',
    'Contains, in order:',
    '  1. read-only preflight (confirms the chain and that 057 is absent)',
    '  2. the 057 migration with its explicit approval flag',
    '  3. read-only verification and hard guarantees',
    '',
    'Paste the whole file into the staging Supabase SQL Editor and run once.',
    'Expected final notice: "OK: accommodation and storefront guarantees hold".',
    'Nothing is published automatically: a host publishes a place themselves and',
    'a storefront can only go live after its business is verified and published.'
  ]),
  part('PART 1 - PREFLIGHT 057 (READ ONLY)', p057.preflight),
  part('PART 2 - APPLY 057', "set zammarket.accommodation_storefronts_057_approved = 'yes';\n\n" + p057.migration),
  part('PART 3 - VERIFY 057 (READ ONLY)', p057.verify)
].join('\n');

await fs.writeFile(path.join(root, 'ALL_IN_ONE_052.sql'), bundle052, 'utf8');
await fs.writeFile(path.join(root, 'ALL_IN_ONE_053.sql'), bundle053, 'utf8');
await fs.writeFile(path.join(root, 'ALL_IN_ONE_052_053.sql'), bundle052053, 'utf8');
await fs.writeFile(path.join(root, 'ALL_IN_ONE_054.sql'), bundle054, 'utf8');
await fs.writeFile(path.join(root, 'ALL_IN_ONE_055.sql'), bundle055, 'utf8');
await fs.writeFile(path.join(root, 'ALL_IN_ONE_054_055.sql'), bundle054055, 'utf8');
await fs.writeFile(path.join(root, 'ALL_IN_ONE_056.sql'), bundle056, 'utf8');
await fs.writeFile(path.join(root, 'ALL_IN_ONE_054_055_056.sql'), bundle054055056, 'utf8');
await fs.writeFile(path.join(root, 'ALL_IN_ONE_057.sql'), bundle057, 'utf8');
console.log(`ALL_IN_ONE_052.sql: ${Buffer.byteLength(bundle052)} bytes`);
console.log(`ALL_IN_ONE_053.sql: ${Buffer.byteLength(bundle053)} bytes`);
console.log(`ALL_IN_ONE_052_053.sql: ${Buffer.byteLength(bundle052053)} bytes`);
console.log(`ALL_IN_ONE_054.sql: ${Buffer.byteLength(bundle054)} bytes`);
console.log(`ALL_IN_ONE_055.sql: ${Buffer.byteLength(bundle055)} bytes`);
console.log(`ALL_IN_ONE_054_055.sql: ${Buffer.byteLength(bundle054055)} bytes`);
console.log(`ALL_IN_ONE_056.sql: ${Buffer.byteLength(bundle056)} bytes`);
console.log(`ALL_IN_ONE_054_055_056.sql: ${Buffer.byteLength(bundle054055056)} bytes`);
console.log(`ALL_IN_ONE_057.sql: ${Buffer.byteLength(bundle057)} bytes`);
