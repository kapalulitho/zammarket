import test from 'node:test';
import assert from 'node:assert/strict';
import {
  businessTypes,
  businessTypeByKey,
  businessTypeForKind,
  kindForType,
  setupValues,
  statusLabel,
  verificationLabel,
  isPublic,
} from '../src/lib/businessSetup.js';
import {businessPlanInput} from '../src/lib/businessFoundation.js';
import {defaultServiceType, serviceTypeForOrg, serviceTypeLabel, serviceTypes} from '../src/lib/serviceTypes.js';

const databaseKinds = ['personal', 'small_business', 'company'];

test('every visible choice maps to a kind the database accepts', () => {
  for (const type of businessTypes) {
    assert.ok(databaseKinds.includes(type.kind), `${type.key} must map to a stored kind`);
    assert.equal(kindForType(type.key), type.kind);
    assert.equal(businessTypeForKind(type.kind).key, type.key);
  }
});

test('a shop is a small business and a workplace is a company', () => {
  assert.equal(kindForType('shop'), 'small_business');
  assert.equal(kindForType('workplace'), 'company');
  assert.equal(kindForType('personal'), 'personal');
});

test('an unknown choice is refused instead of silently defaulting', () => {
  assert.throws(() => kindForType('hotel'), /Choose what you are creating/);
  assert.throws(() => setupValues({type: 'hotel', name: 'X'}), /Choose what you are creating/);
  assert.equal(businessTypeByKey('hotel'), null);
});

test('the form values are converted into a saveable business payload', () => {
  const values = setupValues({
    type: 'workplace',
    name: 'Chilenje Dental Rooms',
    description: 'A small dental practice serving Chilenje and Kabwata.',
    location: 'Lusaka, Chilenje',
    phone: '+260971234567',
    show_phone: true,
  });
  assert.equal(values.kind, 'company');
  assert.equal(values.type, 'workplace');
  assert.equal(values.show_phone, true);
});

test('a converted payload passes the same validation the save uses', () => {
  const payload = businessPlanInput(setupValues({
    type: 'shop',
    name: 'Chilenje Hardware',
    description: 'Building materials, tools and paint for local homes.',
    location: 'Lusaka, Chilenje',
    public_email: 'shop@example.com',
    show_location: true,
  }), 'owner@example.com');
  assert.equal(payload.kind, 'small_business');
  assert.equal(payload.public_email, 'shop@example.com');
  assert.equal(payload.show_location, true);
  assert.equal(payload.show_phone, false);
});

test('a shop cannot reuse the private login email as its public address', () => {
  const values = setupValues({
    type: 'shop',
    name: 'Chilenje Hardware',
    description: 'Building materials, tools and paint for local homes.',
    location: 'Lusaka, Chilenje',
    public_email: 'owner@example.com',
  });
  assert.throws(() => businessPlanInput(values, 'owner@example.com'), /different from your private login email/);
});

test('names and descriptions are held to the same limits as the database', () => {
  const base = {type: 'shop', location: 'Lusaka'};
  assert.throws(() => businessPlanInput(setupValues({...base, name: 'ab', description: 'long enough text here'}), ''), /Check name/);
  assert.throws(() => businessPlanInput(setupValues({...base, name: 'Valid name', description: 'short'}), ''), /Check description/);
});

test('nothing created here is public until it is published', () => {
  assert.equal(isPublic({status: 'draft'}), false);
  assert.equal(isPublic({status: 'published'}), true);
  assert.equal(isPublic(null), false);
});

test('every dashboard choice maps to a stored service type', () => {
  const stored = serviceTypes.map(type => type.key);
  assert.deepEqual(stored, ['shop', 'restaurant', 'accommodation', 'services', 'other']);
  for (const key of stored) assert.equal(serviceTypeForOrg({service_type: key, kind: 'small_business'}), key);
  assert.equal(serviceTypeForOrg({kind: 'small_business'}), 'shop');
  assert.equal(serviceTypeForOrg({kind: 'company'}), 'services');
  assert.equal(serviceTypeForOrg({kind: 'personal'}), '');
  assert.equal(defaultServiceType('small_business'), 'shop');
  assert.equal(serviceTypeLabel('restaurant'), 'Restaurant & food');
  assert.equal(serviceTypeLabel('', 'Personal seller'), 'Personal seller');
});

test('a business payload keeps a valid dashboard and clears it for personal sellers', () => {
  const base = {
    type: 'shop',
    name: 'Chilenje Kitchen',
    description: 'Simple meals prepared for collection in Chilenje.',
    location: 'Lusaka, Chilenje',
  };
  const restaurant = businessPlanInput(setupValues({...base, service_type: 'restaurant'}), '');
  assert.equal(restaurant.kind, 'small_business');
  assert.equal(restaurant.service_type, 'restaurant');
  assert.throws(() => businessPlanInput(setupValues({...base, service_type: 'hotel'}), ''), /business dashboard/);
  const personal = businessPlanInput(setupValues({...base, type: 'personal', service_type: 'shop'}), '');
  assert.equal(personal.kind, 'personal');
  assert.equal(personal.service_type, null);
});

test('people are shown plain review language, never raw enum values', () => {
  assert.match(statusLabel('draft'), /administrator review/);
  assert.match(statusLabel('published'), /Live/);
  assert.match(statusLabel(undefined), /administrator review/);
  assert.match(verificationLabel('verified'), /Verified/);
  assert.match(verificationLabel(undefined), /Not verified/);
});
