// Pure helpers shared by the Control Centre UI and its tests. Nothing here
// imports the Supabase client, so it can be unit-tested in plain Node.

export const PAGE_SIZE = 25;

// Action -> capability required by the server. Mirrors 050 so the UI can hide
// actions the role cannot use; the server remains the authority.
export const ADMIN_ACTIONS = Object.freeze({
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
});

export function can(capabilities, capability) {
  return Array.isArray(capabilities) && capabilities.includes(capability);
}

export function canRun(capabilities, action) {
  const capability = ADMIN_ACTIONS[action];
  return Boolean(capability) && can(capabilities, capability);
}

export function friendlyAdminError(error) {
  const code = String(error?.code ?? '').toUpperCase();
  const message = String(error?.message ?? '');

  if (code === 'PGRST202' || code === '42883' || /admin_query|admin_command|admin_session/i.test(message)) {
    return 'The Control Centre service is not installed on this connection yet. An administrator must finish setup.';
  }
  if (code === 'PGRST301' || /jwt|token is expired/i.test(message)) {
    return 'Your session is no longer valid. Sign in again and retry.';
  }
  if (code === '28000') return 'Sign in again to continue.';
  if (code === '40001') return 'This record changed since you loaded it. Refresh and try again.';
  if (code === 'P0002') return /not found/i.test(message) ? message : 'That record no longer exists.';
  if (code === '42501') {
    if (/owner/i.test(message)) return message;
    if (/disabled/i.test(message)) return message;
    if (/attached to this ticket requester/i.test(message)) return message;
    return 'Your role does not allow that action.';
  }
  if (code === '22023' || code === '23505' || code === '23503' || code === '23514') {
    // Validation messages are authored by our own RPCs and safe to show.
    return message || 'Check the values and try again.';
  }
  if (/network|fetch|failed to fetch/i.test(message)) {
    return 'The Control Centre could not reach the server. Check the connection and retry.';
  }
  return 'The action could not be completed. Nothing was changed.';
}

export function formatMinor(minor, currency = 'ZMW') {
  const value = Number(minor);
  if (!Number.isFinite(value)) return '—';
  const amount = (value / 100).toLocaleString('en-ZM', {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  });
  return `${currency} ${amount}`;
}

export function parseAmountToMinor(value) {
  const text = String(value ?? '').trim().replace(/,/g, '');
  if (!/^\d{1,10}(\.\d{1,2})?$/.test(text)) {
    throw new Error('Enter an amount like 250 or 250.50.');
  }
  const [whole, fraction = ''] = text.split('.');
  const minor = Number(whole) * 100 + Number(fraction.padEnd(2, '0'));
  if (!Number.isSafeInteger(minor) || minor <= 0) {
    throw new Error('Enter an amount greater than zero.');
  }
  return minor;
}

export function slugify(value) {
  return String(value ?? '')
    .toLowerCase()
    .trim()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 60);
}

export function formatDate(value) {
  if (!value) return '—';
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return '—';
  return date.toLocaleString('en-ZM', {
    year: 'numeric', month: 'short', day: '2-digit', hour: '2-digit', minute: '2-digit',
  });
}

export function statusTone(value) {
  const state = String(value ?? '').toLowerCase();
  if (['verified', 'resolved', 'approved', 'active', 'open'].includes(state)) return 'ok';
  if (['pending', 'reviewing', 'warning', 'restriction'].includes(state)) return 'warn';
  if (['rejected', 'dismissed', 'suspension', 'closed', 'revoked', 'lifted'].includes(state)) return 'danger';
  return 'muted';
}

export function newIdempotencyKey() {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return `cc-${crypto.randomUUID()}`;
  }
  return `cc-${Date.now()}-${Math.random().toString(36).slice(2, 12)}`;
}

export function auditExportFilename(date = new Date()) {
  const stamp = date.toISOString().slice(0, 19).replace(/[:T]/g, '-');
  return `zammarket-audit-${stamp}.json`;
}

// Builds the settings command payload. Owner-only keys are omitted for other
// roles: the server deliberately rejects them even when unchanged.
export function settingsPatch({form, revision, isOwner, reason}) {
  const trimmed = String(reason ?? '').trim();
  if (trimmed.length < 5) {
    throw new Error('Add a reason of at least 5 characters.');
  }
  const patch = {
    promotions_enabled: Boolean(form?.promotions_enabled),
    support_enabled: Boolean(form?.support_enabled),
    export_row_limit: Number(form?.export_row_limit || 5000),
    revision: Number(revision),
    reason: trimmed,
  };
  if (isOwner) {
    patch.enforcement_enabled = Boolean(form?.enforcement_enabled);
    patch.finance_enabled = Boolean(form?.finance_enabled);
    patch.low_risk_limit_minor = parseAmountToMinor(form?.low_risk_limit);
  }
  return patch;
}
