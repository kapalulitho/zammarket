// Supabase MFA helpers. Every function takes the auth client explicitly so the
// pure parts can be unit-tested without a browser or a Supabase URL.

export const MFA_FRIENDLY_NAME = 'ZamNexus Control Centre';

export function normaliseTotpCode(value) {
  const code = String(value ?? '').replace(/[\s-]/g, '');
  if (!/^\d{6}$/.test(code)) {
    throw new Error('Enter the six-digit code from your authenticator app.');
  }
  return code;
}

export function describeAssurance(data) {
  const currentLevel = data?.currentLevel ?? data?.current_level ?? null;
  const nextLevel = data?.nextLevel ?? data?.next_level ?? null;
  const satisfied = currentLevel === 'aal2';
  return {
    currentLevel,
    nextLevel,
    satisfied,
    requiresMfa: !satisfied,
  };
}

export function summariseFactors(data) {
  const all = Array.isArray(data?.all)
    ? data.all
    : Array.isArray(data?.totp)
      ? data.totp
      : Array.isArray(data)
        ? data
        : [];
  const totp = all.filter(factor => {
    const kind = String(factor?.factor_type ?? factor?.type ?? factor?.factorType ?? '').toLowerCase();
    return kind === 'totp';
  });
  const verified = totp.filter(factor => String(factor?.status ?? '').toLowerCase() === 'verified');
  const unverified = totp.filter(factor => String(factor?.status ?? '').toLowerCase() !== 'verified');
  return {
    all: totp,
    verified,
    unverified,
    hasVerified: verified.length > 0,
    hasUnverified: unverified.length > 0,
  };
}

export function mfaSetupState({ assurance, factors }) {
  const described = describeAssurance(assurance);
  const summary = summariseFactors(factors);
  if (described.satisfied) return { phase: 'satisfied', assurance: described, factors: summary };
  if (summary.hasVerified) return { phase: 'verify', assurance: described, factors: summary };
  return { phase: 'enrol', assurance: described, factors: summary };
}

export function mfaErrorMessage(error, fallback = 'MFA could not be completed. Try again.') {
  const message = String(error?.message ?? error ?? '');
  if (/invalid.*(totp|code)|(totp|code).*invalid/i.test(message)) {
    return 'That code is not valid. Use the newest code from your authenticator app.';
  }
  if (/expired/i.test(message)) return 'That code expired. Request a fresh challenge and try again.';
  if (/already.*verified/i.test(message)) return 'This authenticator is already verified. Refresh access.';
  if (/factor.*not found|no.*factor/i.test(message)) {
    return 'That authenticator setup no longer exists. Start setup again.';
  }
  if (/rate limit|too many|security purposes/i.test(message)) {
    return 'Too many attempts. Wait a minute, then try again.';
  }
  if (/aal2|assurance/i.test(message)) return 'Verify your authenticator code to continue.';
  return fallback;
}

async function unwrap(request, fallback) {
  const { data, error } = await request;
  if (error) throw new Error(mfaErrorMessage(error, fallback));
  return data;
}

export async function loadMfaState(auth) {
  if (!auth?.mfa) throw new Error('MFA is not available on this connection.');
  const [assuranceResult, factorsResult] = await Promise.all([
    auth.mfa.getAuthenticatorAssuranceLevel(),
    auth.mfa.listFactors(),
  ]);
  if (assuranceResult?.error) {
    throw new Error(mfaErrorMessage(assuranceResult.error, 'Could not read your MFA state.'));
  }
  if (factorsResult?.error) {
    throw new Error(mfaErrorMessage(factorsResult.error, 'Could not read your authenticators.'));
  }
  const setup = mfaSetupState({
    assurance: assuranceResult?.data,
    factors: factorsResult?.data,
  });
  return setup;
}

export async function enrolTotp(auth, friendlyName = MFA_FRIENDLY_NAME) {
  if (!auth?.mfa) throw new Error('MFA is not available on this connection.');
  const data = await unwrap(
    auth.mfa.enroll({ factorType: 'totp', friendlyName }),
    'Could not start authenticator setup.'
  );
  if (!data?.id || !data?.totp?.qr_code || !data?.totp?.secret) {
    throw new Error('The authenticator setup response was incomplete. Try again.');
  }
  return {
    factorId: data.id,
    friendlyName: data.friendly_name ?? friendlyName,
    qrCode: data.totp.qr_code,
    secret: data.totp.secret,
    uri: data.totp.uri ?? '',
  };
}

export async function challengeTotp(auth, factorId) {
  if (!auth?.mfa) throw new Error('MFA is not available on this connection.');
  if (!factorId) throw new Error('Choose an authenticator first.');
  const data = await unwrap(
    auth.mfa.challenge({ factorId }),
    'Could not start MFA verification.'
  );
  if (!data?.id) throw new Error('The MFA challenge response was incomplete. Try again.');
  return data.id;
}

export async function verifyTotp(auth, factorId, challengeId, code) {
  if (!auth?.mfa) throw new Error('MFA is not available on this connection.');
  if (!factorId || !challengeId) throw new Error('Start MFA verification again.');
  const normalised = normaliseTotpCode(code);
  return unwrap(
    auth.mfa.verify({ factorId, challengeId, code: normalised }),
    'That code could not be verified. Try the newest code.'
  );
}

export async function unenrollTotp(auth, factorId) {
  if (!auth?.mfa) throw new Error('MFA is not available on this connection.');
  if (!factorId) throw new Error('No authenticator was selected.');
  return unwrap(
    auth.mfa.unenroll({ factorId }),
    'The incomplete authenticator setup could not be removed.'
  );
}

export async function refreshAuthSession(auth) {
  if (typeof auth?.refreshSession !== 'function') return null;
  const { data, error } = await auth.refreshSession();
  if (error) throw new Error(mfaErrorMessage(error, 'Could not refresh your session after MFA.'));
  return data;
}
