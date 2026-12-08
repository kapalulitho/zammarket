import test from 'node:test';
import assert from 'node:assert/strict';
import {detailFromPath, pageFromPath, publicPath} from '../src/lib/routes.js';
import {stayInput, stayPath} from '../src/lib/accommodation.js';
import {cleanSections, cleanStorefrontPayload, newStorefrontDraft, storefrontPath, themeStyle} from '../src/lib/storefronts.js';

test('public stay and storefront addresses resolve to their section and stay public', () => {
  assert.deepEqual(detailFromPath('/stay/quiet-garden-cottage'), {kind: 'stay', slug: 'quiet-garden-cottage'});
  assert.deepEqual(detailFromPath('/store/kapalu-home'), {kind: 'store', slug: 'kapalu-home'});
  assert.equal(detailFromPath('/stays'), null);
  assert.equal(pageFromPath('/stay/quiet-garden-cottage'), 'Stays');
  assert.equal(pageFromPath('/store/kapalu-home'), 'Shops');
  assert.equal(publicPath('/stay/quiet-garden-cottage'), true);
  assert.equal(publicPath('/store/kapalu-home'), true);
});

test('shareable paths refuse unsafe slugs instead of guessing', () => {
  assert.equal(stayPath('quiet-garden-cottage'), '/stay/quiet-garden-cottage');
  assert.equal(storefrontPath('kapalu-home'), '/store/kapalu-home');
  assert.equal(stayPath('bad slug'), '/stays');
  assert.equal(storefrontPath('../../etc'), '/shops');
});

test('a simple stay publishes with the few fields a person renting one house has', () => {
  const payload = stayInput({
    title: 'Quiet garden cottage in Kabulonga',
    property_type: 'cottage',
    description: 'A quiet two-bedroom cottage with a garden, secure parking and fast Wi-Fi.',
    city: 'Lusaka',
    area: 'Kabulonga',
    price: '450',
    price_period: 'night',
    capacity_guests: '3',
    bedrooms: '2',
    facilities: ['Wi-Fi', 'Secure parking'],
    availability_mode: 'contact',
    contact_method: 'message',
    status: 'published',
  }, null, ['https://example.supabase.co/listing-images/owner/stays/a.jpg']);
  assert.equal(payload.status, 'published');
  assert.equal(payload.photos.length, 1);
  assert.equal(payload.capacity_guests, 3);
  assert.ok(!('owner_id' in payload), 'client input cannot choose an owner');
});

test('a stay cannot be published without a photo and rejects unsafe ones', () => {
  assert.throws(() => stayInput({
    title: 'Garden room', property_type: 'bedroom', city: 'Lusaka',
    description: 'A simple private bedroom with its own entrance and hot water.',
    price: '200', status: 'published',
  }, null, []), /at least one photo/i);
  const payload = stayInput({
    title: 'Garden room', property_type: 'bedroom', city: 'Lusaka',
    description: 'A simple private bedroom with its own entrance and hot water.',
    price: '200', status: 'draft',
  }, null, ['javascript:alert(1)', 'https://example.com/room.jpg']);
  assert.deepEqual(payload.photos, ['https://example.com/room.jpg']);
});

test('storefront sections are structured data and unsafe content is removed', () => {
  const sections = cleanSections([
    {id: 'one', type: 'hero', title: 'Welcome', body: '<script>alert(1)</script>', image_url: 'javascript:alert(1)'},
    {id: 'two', type: 'made-up', title: 'Shop'},
  ]);
  assert.equal(sections.length, 2);
  assert.equal(sections[0].image_url, '');
  assert.equal(sections[1].type, 'about');
  assert.ok(!JSON.stringify(sections).includes('<script>'));
});

test('storefront payload keeps approved defaults and only valid product ids', () => {
  const draft = newStorefrontDraft({id: '00000000-0000-0000-0000-000000000001', kind: 'company', name: 'Kapalu Studio'});
  assert.equal(draft.template, 'services');
  assert.ok(draft.sections.length >= 4);
  const payload = cleanStorefrontPayload({
    ...draft,
    template: 'not-a-template',
    theme: 'not-a-theme',
    logo_url: 'data:text/html;base64,abc',
    featured_listing_ids: ['abc123', '../unsafe', 'def-456'],
    sections: draft.sections,
  });
  assert.equal(payload.template, 'retail');
  assert.equal(payload.theme, 'navy-gold');
  assert.equal(payload.logo_url, null);
  assert.deepEqual(payload.featured_listing_ids, ['abc123', 'def-456']);
  assert.equal(themeStyle('not-a-theme')['--sf-accent'], '#C6A15B');
});
