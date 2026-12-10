import test from 'node:test';
import assert from 'node:assert/strict';
import {
  challengeTotp,
  describeAssurance,
  enrolTotp,
  loadMfaState,
  mfaErrorMessage,
  mfaSetupState,
  normaliseTotpCode,
  refreshAuthSession,
  summariseFactors,
  unenrollTotp,
  verifyTotp,
} from '../src/lib/adminMfa.js';

test('TOTP codes are normalised and validated as six digits', () => {
  assert.equal(normaliseTotpCode('123456'), '123456');
  assert.equal(normaliseTotpCode(' 123 456 '), '123456');
  assert.equal(normaliseTotpCode('123-456'), '123456');
  assert.throws(() => normaliseTotpCode('12345'));
  assert.throws(() => normaliseTotpCode('1234567'));
  assert.throws(() => normaliseTotpCode('abcdef'));
  assert.throws(() => normaliseTotpCode(''));
});

test('assurance levels describe whether AAL2 is satisfied', () => {
  assert.deepEqual(describeAssurance({ currentLevel: 'aal1', nextLevel: 'aal2' }), {
    currentLevel: 'aal1',
    nextLevel: 'aal2',
    satisfied: false,
    requiresMfa: true,
  });
  assert.equal(describeAssurance({ currentLevel: 'aal2', nextLevel: 'aal2' }).satisfied, true);
  assert.equal(describeAssurance(null).requiresMfa, true);
});

test('factor summaries distinguish verified and incomplete TOTP factors', () => {
  const summary = summariseFactors({
    all: [
      { id: 'a', factor_type: 'totp', status: 'verified' },
      { id: 'b', factor_type: 'totp', status: 'unverified' },
      { id: 'c', factor_type: 'webauthn', status: 'verified' },
    ],
  });
  assert.deepEqual(summary.verified.map(factor => factor.id), ['a']);
  assert.deepEqual(summary.unverified.map(factor => factor.id), ['b']);
  assert.equal(summary.hasVerified, true);
  assert.equal(summary.hasUnverified, true);

  const legacyShape = summariseFactors({ totp: [{ id: 't', factor_type: 'totp', status: 'verified' }] });
  assert.equal(legacyShape.hasVerified, true);
  assert.equal(summariseFactors(null).all.length, 0);
});

test('MFA setup state chooses enrol, verify or satisfied', () => {
  assert.equal(mfaSetupState({ assurance: null, factors: null }).phase, 'enrol');
  assert.equal(mfaSetupState({
    assurance: { currentLevel: 'aal1' },
    factors: { all: [{ factor_type: 'totp', status: 'verified' }] },
  }).phase, 'verify');
  assert.equal(mfaSetupState({
    assurance: { currentLevel: 'aal2' },
    factors: { all: [] },
  }).phase, 'satisfied');
});

test('MFA errors are mapped to safe, actionable messages', () => {
  assert.match(mfaErrorMessage(new Error('Invalid TOTP code entered')), /not valid/i);
  assert.match(mfaErrorMessage({ message: 'Factor not found' }), /no longer exists/i);
  assert.match(mfaErrorMessage({ message: 'For security purposes, you can only request this after 60 seconds' }), /Too many attempts/i);
  assert.match(mfaErrorMessage({ message: 'AAL2 required' }), /Verify your authenticator/i);
  assert.doesNotMatch(mfaErrorMessage(new Error('token=secret')), /secret/);
  assert.equal(mfaErrorMessage(null, 'Custom fallback'), 'Custom fallback');
});

test('loadMfaState combines assurance and factors through the auth client', async () => {
  const auth = {
    mfa: {
      getAuthenticatorAssuranceLevel: async () => ({ data: { currentLevel: 'aal1', nextLevel: 'aal2' }, error: null }),
      listFactors: async () => ({
        data: { all: [{ id: 'factor-1', factor_type: 'totp', status: 'verified' }] },
        error: null,
      }),
    },
  };
  const state = await loadMfaState(auth);
  assert.equal(state.phase, 'verify');
  assert.equal(state.factors.hasVerified, true);
  assert.equal(state.assurance.satisfied, false);
});

test('loadMfaState surfaces an auth error instead of pretending MFA passed', async () => {
  const auth = {
    mfa: {
      getAuthenticatorAssuranceLevel: async () => ({ data: null, error: { message: 'network down' } }),
      listFactors: async () => ({ data: { all: [] }, error: null }),
    },
  };
  await assert.rejects(() => loadMfaState(auth), /Could not read your MFA state/i);
});

test('enrolment returns the QR code and secret, and rejects an incomplete response', async () => {
  const auth = {
    mfa: {
      enroll: async ({ factorType, friendlyName }) => ({
        data: {
          id: 'factor-1',
          factor_type: factorType,
          friendly_name: friendlyName,
          totp: { qr_code: 'data:image/svg+xml;base64,abc', secret: 'ABCDEF', uri: 'otpauth://totp/x' },
        },
        error: null,
      }),
    },
  };
  const enrolment = await enrolTotp(auth);
  assert.equal(enrolment.factorId, 'factor-1');
  assert.equal(enrolment.secret, 'ABCDEF');
  assert.match(enrolment.qrCode, /^data:image/);

  const broken = { mfa: { enroll: async () => ({ data: { id: 'x' }, error: null }) } };
  await assert.rejects(() => enrolTotp(broken), /incomplete/i);
});

test('challenge and verify pass the right arguments and normalise the code', async () => {
  let challengeArgs;
  let verifyArgs;
  const auth = {
    mfa: {
      challenge: async args => { challengeArgs = args; return { data: { id: 'challenge-1' }, error: null }; },
      verify: async args => { verifyArgs = args; return { data: { access_token: 'x' }, error: null }; },
      unenroll: async args => { challengeArgs = args; return { data: {}, error: null }; },
    },
  };
  const challengeId = await challengeTotp(auth, 'factor-1');
  assert.equal(challengeId, 'challenge-1');
  assert.deepEqual(challengeArgs, { factorId: 'factor-1' });

  await verifyTotp(auth, 'factor-1', challengeId, ' 654 321 ');
  assert.deepEqual(verifyArgs, { factorId: 'factor-1', challengeId: 'challenge-1', code: '654321' });

  await unenrollTotp(auth, 'factor-2');
  assert.deepEqual(challengeArgs, { factorId: 'factor-2' });
});

test('refreshAuthSession refreshes the token and surfaces errors', async () => {
  const ok = { refreshSession: async () => ({ data: { session: {} }, error: null }) };
  assert.deepEqual(await refreshAuthSession(ok), { session: {} });

  const bad = { refreshSession: async () => ({ data: null, error: { message: 'expired' } }) };
  await assert.rejects(() => refreshAuthSession(bad), /expired/i);
});
