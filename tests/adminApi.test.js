import test from 'node:test';
import assert from 'node:assert/strict';
import {
  ADMIN_ACTIONS,
  auditExportFilename,
  can,
  canRun,
  formatDate,
  formatMinor,
  friendlyAdminError,
  newIdempotencyKey,
  parseAmountToMinor,
  settingsPatch,
  slugify,
  statusTone,
} from '../src/lib/adminHelpers.js';

test('every administrative action maps to the capability enforced by 050', () => {
  const expected = {
    'users.restrict': 'users.restrict',
    'users.restriction.lift': 'users.restrict',
    'users.note': 'users.restrict',
    'users.contact.reveal': 'users.contact.read',
    'businesses.verify': 'businesses.verify',
    'listings.hide': 'listings.moderate',
    'listings.restore': 'listings.moderate',
    'categories.upsert': 'categories.write',
    'categories.archive': 'categories.write',
    'reports.claim': 'reports.resolve',
    'reports.resolve': 'reports.resolve',
    'reports.dismiss': 'reports.resolve',
    'support.reply': 'support.reply',
    'support.status': 'support.reply',
    'support.assign': 'support.reply',
    'support.excerpt': 'support.excerpt.read',
    'promotions.approve': 'promotions.review',
    'promotions.reject': 'promotions.review',
    'subscriptions.approve': 'finance.manage',
    'subscriptions.reject': 'finance.manage',
    'finance.credit': 'finance.manage',
    'finance.refund': 'finance.manage',
    'staff.grant': 'staff.manage',
    'staff.update': 'staff.manage',
    'staff.revoke': 'staff.manage',
    'settings.update': 'settings.write',
  };
  assert.deepEqual({...ADMIN_ACTIONS}, expected);
  assert.ok(Object.isFrozen(ADMIN_ACTIONS));
});

test('canRun fails closed for unknown actions and missing capabilities', () => {
  const capabilities = ['listings.moderate', 'users.read'];
  assert.equal(can(capabilities, 'listings.moderate'), true);
  assert.equal(can(null, 'listings.moderate'), false);
  assert.equal(can('listings.moderate', 'listings.moderate'), false);
  assert.equal(canRun(capabilities, 'listings.hide'), true);
  assert.equal(canRun(capabilities, 'listings.restore'), true);
  assert.equal(canRun(capabilities, 'finance.credit'), false);
  assert.equal(canRun(capabilities, 'not.an.action'), false);
});

test('administrative errors are mapped without leaking internals', () => {
  assert.match(friendlyAdminError({code: 'PGRST202'}), /not installed/i);
  assert.match(friendlyAdminError({code: '42883'}), /not installed/i);
  assert.match(friendlyAdminError({code: 'PGRST301'}), /session is no longer valid/i);
  assert.match(friendlyAdminError({code: '28000'}), /Sign in again/i);
  assert.match(friendlyAdminError({code: '40001'}), /changed since you loaded it/i);
  assert.equal(friendlyAdminError({code: 'P0002', message: 'Report not found.'}), 'Report not found.');
  assert.match(friendlyAdminError({code: 'P0002', message: '?'}), /no longer exists/i);
  assert.match(friendlyAdminError({code: '42501', message: 'Owner only'}), /Owner only/);
  assert.match(friendlyAdminError({code: '42501', message: 'Finance operations are disabled'}), /disabled/);
  assert.match(friendlyAdminError({code: '42501', message: 'permission denied'}), /does not allow/i);
  assert.equal(
    friendlyAdminError({code: '22023', message: 'Choose warning, restriction or suspension.'}),
    'Choose warning, restriction or suspension.',
  );
  assert.match(friendlyAdminError({message: 'Failed to fetch'}), /could not reach the server/i);
  assert.match(friendlyAdminError({message: 'password=hunter2'}), /could not be completed/i);
  assert.doesNotMatch(friendlyAdminError({message: 'password=hunter2'}), /hunter2/);
  assert.match(friendlyAdminError(null), /could not be completed/i);
});

test('amounts are parsed to minor units with strict validation', () => {
  assert.equal(parseAmountToMinor('250'), 25000);
  assert.equal(parseAmountToMinor('250.5'), 25050);
  assert.equal(parseAmountToMinor('250.50'), 25050);
  assert.equal(parseAmountToMinor(' 1,000.05 '), 100005);
  assert.equal(parseAmountToMinor('0.01'), 1);

  for (const invalid of ['', '0', '0.00', '-5', '1.234', '1e5', 'abc', '.5', '1.', null, undefined]) {
    assert.throws(() => parseAmountToMinor(invalid), /amount/i, `should reject ${String(invalid)}`);
  }
});

test('money and dates are formatted for the Zambian locale', () => {
  assert.equal(formatMinor(25000), 'ZMW 250.00');
  assert.equal(formatMinor(1, 'USD'), 'USD 0.01');
  assert.equal(formatMinor(null), 'ZMW 0.00');
  assert.equal(formatMinor('nope'), '—');
  assert.equal(formatDate(null), '—');
  assert.equal(formatDate('not-a-date'), '—');
  assert.match(formatDate('2026-01-02T03:04:00Z'), /2026/);
});

test('slugs are lowercase, dashed and bounded', () => {
  assert.equal(slugify('Home & Garden'), 'home-garden');
  assert.equal(slugify('  --Food  &  Drink-- '), 'food-drink');
  assert.equal(slugify(''), '');
  assert.equal(slugify(null), '');
  assert.equal(slugify('A'.repeat(100)).length, 60);
});

test('status tones cover the operational vocabulary', () => {
  for (const value of ['verified', 'resolved', 'approved', 'active', 'open']) {
    assert.equal(statusTone(value), 'ok');
  }
  for (const value of ['pending', 'reviewing', 'warning', 'restriction']) {
    assert.equal(statusTone(value), 'warn');
  }
  for (const value of ['rejected', 'dismissed', 'suspension', 'closed', 'revoked', 'lifted']) {
    assert.equal(statusTone(value), 'danger');
  }
  assert.equal(statusTone('something-else'), 'muted');
  assert.equal(statusTone(null), 'muted');
});

test('idempotency keys and audit filenames are well formed', () => {
  const first = newIdempotencyKey();
  const second = newIdempotencyKey();
  assert.match(first, /^cc-/);
  assert.ok(first.length >= 8 && first.length <= 120);
  assert.notEqual(first, second);

  assert.equal(
    auditExportFilename(new Date('2026-01-02T03:04:05Z')),
    'zammarket-audit-2026-01-02-03-04-05.json',
  );
});

test('settings patches omit owner-only keys for non-owners', () => {
  const form = {
    enforcement_enabled: true,
    finance_enabled: true,
    promotions_enabled: false,
    support_enabled: true,
    low_risk_limit: '500.00',
    export_row_limit: '2500',
  };

  const administrator = settingsPatch({
    form, revision: 7, isOwner: false, reason: '  Routine staging change  ',
  });
  assert.deepEqual(administrator, {
    promotions_enabled: false,
    support_enabled: true,
    export_row_limit: 2500,
    revision: 7,
    reason: 'Routine staging change',
  });
  assert.equal('enforcement_enabled' in administrator, false);
  assert.equal('finance_enabled' in administrator, false);
  assert.equal('low_risk_limit_minor' in administrator, false);

  const owner = settingsPatch({
    form, revision: 7, isOwner: true, reason: 'Owner enables finance',
  });
  assert.equal(owner.enforcement_enabled, true);
  assert.equal(owner.finance_enabled, true);
  assert.equal(owner.low_risk_limit_minor, 50000);
  assert.equal(owner.export_row_limit, 2500);

  assert.throws(
    () => settingsPatch({form, revision: 7, isOwner: true, reason: 'no'}),
    /at least 5 characters/,
  );
  assert.throws(
    () => settingsPatch({
      form: {...form, low_risk_limit: '0'}, revision: 7, isOwner: true, reason: 'Owner change',
    }),
    /amount/i,
  );
});
