import test from 'node:test';
import assert from 'node:assert/strict';
import {
  ADMIN_ROLES,
  CONTROL_CAPABILITIES,
  CONTROL_SECTIONS,
  ROLE_LABELS,
  UNAVAILABLE_FEATURES,
  controlAccess,
  controlCentreBypassesProfile,
  controlErrorMessage,
  hasCapability,
  isControlPath,
  isSectionImplemented,
  maskContact,
  normaliseCapabilities,
  phaseLabel,
  visibleSections,
} from '../src/lib/controlCentre.js';
import {canonicalPath, pageFromPath, publicPath} from '../src/lib/routes.js';

const member = overrides => ({
  authenticated: true,
  member: true,
  enabled: true,
  role: 'owner',
  mfa_required: true,
  mfa_satisfied: true,
  authorized: true,
  capabilities: ['overview.read'],
  ...overrides,
});

test('roles and labels match the approved five-role model', () => {
  assert.deepEqual(ADMIN_ROLES, ['owner', 'administrator', 'moderator', 'support', 'finance']);
  assert.equal(Object.keys(ROLE_LABELS).length, 5);
  assert.equal(ROLE_LABELS.owner, 'Owner');
});

test('controlAccess fails closed for missing, anonymous and non-member payloads', () => {
  assert.equal(controlAccess(null).phase, 'error');
  assert.equal(controlAccess([]).phase, 'error');
  assert.equal(controlAccess({ authenticated: false }).phase, 'signed_out');
  assert.equal(controlAccess({ authenticated: true, member: false }).phase, 'not_member');
  assert.equal(controlAccess(member({ enabled: false, authorized: false })).phase, 'disabled');
});

test('controlAccess separates MFA-required from not-authorized', () => {
  const mfa = controlAccess(member({ mfa_satisfied: false, authorized: false }));
  assert.equal(mfa.phase, 'mfa_required');
  assert.equal(mfa.role, 'owner');
  assert.equal(mfa.roleLabel, 'Owner');

  const denied = controlAccess(member({ mfa_satisfied: true, authorized: false }));
  assert.equal(denied.phase, 'not_authorized');
});

test('controlAccess never authorises an unknown role or missing overview capability', () => {
  assert.equal(controlAccess(member({ role: 'intruder' })).phase, 'not_authorized');
  assert.equal(controlAccess(member({ capabilities: ['users.read'] })).phase, 'not_authorized');
  assert.equal(controlAccess(member({ capabilities: 'overview.read' })).phase, 'not_authorized');
});

test('strict owner-only access rejects every non-owner role, even with full capabilities', () => {
  for (const role of ['administrator', 'moderator', 'support', 'finance']) {
    const result = controlAccess(member({ role, capabilities: CONTROL_CAPABILITIES }));
    assert.equal(result.phase, 'not_authorized', `${role} must not enter`);
  }
  // A non-owner without MFA is still simply denied; do not invite them to enrol.
  assert.equal(
    controlAccess(member({ role: 'administrator', mfa_satisfied: false, authorized: false })).phase,
    'not_authorized',
  );

  const ownerWithoutMfa = controlAccess(member({ mfa_satisfied: false, authorized: false }));
  assert.equal(ownerWithoutMfa.phase, 'mfa_required');
  assert.equal(ownerWithoutMfa.role, 'owner');

  const owner = controlAccess(member({ capabilities: CONTROL_CAPABILITIES }));
  assert.equal(owner.phase, 'authorized');
  assert.equal(owner.role, 'owner');
});

test('controlAccess returns only known, de-duplicated capabilities', () => {
  const result = controlAccess(member({
    capabilities: ['overview.read', 'overview.read', 'listings.moderate', 'not.real', 7, null],
  }));
  assert.equal(result.phase, 'authorized');
  assert.deepEqual(result.capabilities, ['listings.moderate', 'overview.read']);
});

test('capability helpers reject malformed input', () => {
  assert.deepEqual(normaliseCapabilities(null), []);
  assert.deepEqual(normaliseCapabilities(['overview.read', 'overview.read']), ['overview.read']);
  assert.equal(hasCapability(['overview.read'], 'overview.read'), true);
  assert.equal(hasCapability(['overview.read'], 'finance.manage'), false);
  assert.equal(hasCapability(null, 'overview.read'), false);
  assert.equal(CONTROL_CAPABILITIES.includes('owner.transfer'), true);
  assert.equal(CONTROL_CAPABILITIES.includes('support.excerpt.read'), true);
});

test('visibleSections hides groups the role cannot read', () => {
  const owner = normaliseCapabilities(CONTROL_CAPABILITIES);
  const ownerGroups = visibleSections(owner);
  assert.equal(ownerGroups.length, CONTROL_SECTIONS.length);
  assert.equal(ownerGroups.flatMap(group => group.items).length, 11);

  const support = visibleSections([
    'overview.read', 'users.read', 'businesses.read', 'listings.read',
    'categories.read', 'reports.read', 'support.read', 'support.reply',
    'support.excerpt.read',
  ]);
  const supportIds = support.flatMap(group => group.items.map(item => item.id));
  assert.deepEqual(supportIds, ['overview', 'users', 'businesses', 'listings', 'categories', 'reports', 'support']);
  assert.equal(supportIds.includes('finance'), false);
  assert.equal(supportIds.includes('staff'), false);

  const moderator = visibleSections([
    'overview.read', 'users.read', 'users.restrict', 'businesses.read',
    'listings.read', 'listings.moderate', 'categories.read', 'reports.read', 'reports.resolve',
  ]);
  const moderatorIds = moderator.flatMap(group => group.items.map(item => item.id));
  assert.equal(moderatorIds.includes('support'), false);
  assert.equal(moderatorIds.includes('staff'), false);
  assert.equal(moderatorIds.includes('listings'), true);

  const finance = visibleSections([
    'overview.read', 'users.read', 'businesses.read', 'listings.read',
    'categories.read', 'promotions.read', 'promotions.review', 'finance.read',
    'finance.manage', 'reports.read', 'support.read', 'support.reply',
  ]);
  const financeIds = finance.flatMap(group => group.items.map(item => item.id));
  assert.equal(financeIds.includes('finance'), true);
  assert.equal(financeIds.includes('promotions'), false);
  assert.equal(financeIds.includes('subscriptions'), false);
  assert.equal(financeIds.includes('staff'), false);
  assert.equal(financeIds.includes('audit'), false);

  assert.deepEqual(visibleSections([]), []);
});

test('every Control Centre section is implemented in the staging operations layer', () => {
  const items = CONTROL_SECTIONS.flatMap(group => group.items);
  assert.deepEqual(items.map(item => item.id), [
    'overview', 'users', 'businesses', 'staff', 'listings', 'categories',
    'reports', 'support', 'finance', 'settings', 'audit',
  ]);
  for (const item of items) {
    assert.equal(isSectionImplemented(item), true, `${item.id} should be implemented`);
  }
  assert.equal(phaseLabel(1), 'Phase 1');
  assert.equal(phaseLabel(6), 'Phase 6');
  assert.equal(phaseLabel('x'), 'Planned');
});

test('promotions, subscriptions and analytics stay hidden until implemented', () => {
  const ids = CONTROL_SECTIONS.flatMap(group => group.items.map(item => item.id));
  for (const feature of UNAVAILABLE_FEATURES) {
    assert.equal(ids.includes(feature.id), false, `${feature.id} must stay out of the sidebar`);
  }
  assert.deepEqual(
    UNAVAILABLE_FEATURES.map(feature => feature.id),
    ['promotions', 'subscriptions', 'analytics'],
  );
});

test('contact details are hidden unless a capability allows them', () => {
  assert.equal(maskContact('+260 97 000 0000', false), 'Hidden — reason required');
  assert.equal(maskContact('+260 97 000 0000', true), '+260 97 000 0000');
  assert.equal(maskContact('', true), 'Not provided');
  assert.equal(maskContact(null, false), 'Not provided');
});

test('control paths and server errors are handled without leaking internals', () => {
  assert.equal(pageFromPath('/control'), 'Control Centre');
  assert.equal(pageFromPath('/admin'), 'Control Centre');
  assert.equal(pageFromPath('/admin-review'), 'Control Centre');
  assert.equal(canonicalPath('/admin'), '/control');
  assert.equal(canonicalPath('/admin-review'), '/control');
  assert.equal(canonicalPath('/control'), '/control');
  assert.equal(canonicalPath('/contact'), '/contact');
  assert.equal(publicPath('/control'), false);
  assert.equal(isControlPath('/control'), true);
  assert.equal(isControlPath('/control/users'), true);
  assert.equal(isControlPath('/controls'), false);
  assert.equal(isControlPath('/home'), false);

  assert.match(controlErrorMessage({ code: 'PGRST202' }), /not installed/i);
  assert.match(controlErrorMessage({ code: '42501', message: 'permission denied' }), /did not authorise/i);
  assert.doesNotMatch(controlErrorMessage(new Error('password=hunter2')), /hunter2/);
});

test('the Control Centre skips the marketplace profile gate only for verified accounts', () => {
  const verified = { id: 'u1', email_confirmed_at: '2026-11-26T00:00:00Z' };
  const unverified = { id: 'u2', email_confirmed_at: null };
  assert.equal(controlCentreBypassesProfile('/control', verified), true);
  assert.equal(controlCentreBypassesProfile('/control/users', verified), true);
  assert.equal(controlCentreBypassesProfile('/control', unverified), false);
  assert.equal(controlCentreBypassesProfile('/control', null), false);
  assert.equal(controlCentreBypassesProfile('/home', verified), false);
  assert.equal(controlCentreBypassesProfile('/controls', verified), false);
});
