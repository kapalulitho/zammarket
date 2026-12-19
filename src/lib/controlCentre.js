// Client-side descriptions only. Authorisation always comes from the server.
// This module never grants access; it decides which labels are worth rendering
// after `admin_session()` has already returned the caller's capabilities.

export const CONTROL_CENTRE_PATH = '/control';
export const CONTROL_CENTRE_PAGE = 'Control Centre';
export const CONTROL_ENVIRONMENT = 'production';

// The Control Centre authorises through admin_session() on the server, so it does
// not require a public marketplace profile. Only verified accounts skip the gate;
// an unconfirmed email still goes through the normal verification screen.
export function controlCentreBypassesProfile(path, user) {
  return isControlPath(path) && Boolean(user?.email_confirmed_at);
}

export const ADMIN_ROLES = Object.freeze([
  'owner',
  'administrator',
  'moderator',
  'support',
  'finance',
]);

export const ROLE_LABELS = Object.freeze({
  owner: 'Owner',
  administrator: 'Administrator',
  moderator: 'Moderator',
  support: 'Support',
  finance: 'Finance',
});

// Mirrors the SQL matrix in
// supabase/staging/047_control_centre_phase1_STAGING_ONLY.sql.
// Used only for documentation and tests; the browser never authorises with it.
export const CONTROL_CAPABILITIES = Object.freeze([
  'overview.read',
  'users.read',
  'users.contact.read',
  'users.restrict',
  'businesses.read',
  'businesses.verify',
  'listings.read',
  'listings.moderate',
  'categories.read',
  'categories.write',
  'promotions.read',
  'promotions.review',
  'finance.read',
  'finance.manage',
  'reports.read',
  'reports.resolve',
  'support.read',
  'support.reply',
  'support.excerpt.read',
  'staff.read',
  'staff.manage',
  'settings.read',
  'settings.write',
  'audit.read',
  'audit.export',
  'owner.transfer',
]);

export const CONTROL_SECTIONS = Object.freeze([
  {
    group: 'Overview',
    items: [
      { id: 'overview', label: 'Overview', capability: 'overview.read', phase: 1, implemented: true },
    ],
  },
  {
    group: 'People',
    items: [
      { id: 'users', label: 'Users', capability: 'users.read', phase: 2, implemented: true },
      { id: 'businesses', label: 'Businesses & verification', capability: 'businesses.read', phase: 3, implemented: true },
      { id: 'staff', label: 'Staff & roles', capability: 'staff.read', phase: 2, implemented: true },
    ],
  },
  {
    group: 'Marketplace',
    items: [
      { id: 'listings', label: 'Listings & services', capability: 'listings.read', phase: 3, implemented: true },
      { id: 'categories', label: 'Categories', capability: 'categories.read', phase: 6, implemented: true },
      { id: 'reports', label: 'Reports & disputes', capability: 'reports.read', phase: 3, implemented: true },
    ],
  },
  {
    group: 'Support',
    items: [
      { id: 'support', label: 'Support inbox', capability: 'support.read', phase: 4, implemented: true },
    ],
  },
  {
    group: 'Growth',
    items: [
      { id: 'finance', label: 'Finance ledger', capability: 'finance.read', phase: 5, implemented: true },
    ],
  },
  {
    group: 'Administration',
    items: [
      { id: 'settings', label: 'Platform settings', capability: 'settings.read', phase: 6, implemented: true },
      { id: 'audit', label: 'Security & audit', capability: 'audit.read', phase: 2, implemented: true },
    ],
  },
]);

// Sections that are deliberately not routed yet. They stay out of the sidebar
// until their backend exists, and the Overview names them so nobody mistakes an
// empty table for a working queue.
export const UNAVAILABLE_FEATURES = Object.freeze([
  { id: 'promotions', label: 'Advertising & promotions' },
  { id: 'subscriptions', label: 'Subscriptions' },
  { id: 'analytics', label: 'Analytics' },
]);

export function isControlPath(path) {
  const value = String(path ?? '');
  return value === CONTROL_CENTRE_PATH || value.startsWith(`${CONTROL_CENTRE_PATH}/`);
}

export function normaliseCapabilities(value) {
  if (!Array.isArray(value)) return [];
  const known = new Set(CONTROL_CAPABILITIES);
  return [...new Set(value.filter(item => typeof item === 'string' && known.has(item)))].sort();
}

export function hasCapability(capabilities, capability) {
  if (!Array.isArray(capabilities) || typeof capability !== 'string') return false;
  return capabilities.includes(capability);
}

// Turn the server payload into one explicit client phase. Missing or malformed
// fields fail closed.
export function controlAccess(payload) {
  if (!payload || typeof payload !== 'object' || Array.isArray(payload)) {
    return { phase: 'error', message: 'The Control Centre returned an unexpected response.' };
  }
  if (payload.authenticated !== true) return { phase: 'signed_out' };
  if (payload.member !== true) return { phase: 'not_member' };
  if (payload.enabled !== true) return { phase: 'disabled' };

  const role = ADMIN_ROLES.includes(payload.role) ? payload.role : null;
  const roleLabel = role ? ROLE_LABELS[role] : 'Staff';

  // Strict owner-only access. Staff roles stay in the database for future use,
  // but no other role may open the Control Centre, even if the server sends
  // capabilities for it.
  if (role !== 'owner') {
    return { phase: 'not_authorized', role, roleLabel };
  }

  if (payload.mfa_satisfied !== true) {
    return { phase: 'mfa_required', role, roleLabel, mfaRequired: payload.mfa_required !== false };
  }
  if (payload.authorized !== true) {
    return { phase: 'not_authorized', role, roleLabel };
  }

  const capabilities = normaliseCapabilities(payload.capabilities);
  if (!hasCapability(capabilities, 'overview.read')) {
    return { phase: 'not_authorized', role, roleLabel };
  }
  return { phase: 'authorized', role, roleLabel, capabilities };
}

export function visibleSections(capabilities) {
  return CONTROL_SECTIONS
    .map(group => ({
      group: group.group,
      items: group.items.filter(item => hasCapability(capabilities, item.capability)),
    }))
    .filter(group => group.items.length > 0);
}

export function phaseLabel(phase) {
  const value = Number(phase);
  return Number.isInteger(value) && value > 0 ? `Phase ${value}` : 'Planned';
}

export function isSectionImplemented(section) {
  return section?.implemented === true;
}

export function maskContact(value, canReveal) {
  if (value === null || value === undefined || String(value).trim() === '') return 'Not provided';
  return canReveal ? String(value) : 'Hidden — reason required';
}

export function controlErrorMessage(error) {
  const code = String(error?.code ?? '').toUpperCase();
  const message = String(error?.message ?? '');
  if (code === 'PGRST202' || code === '42883' || /admin_session/i.test(message)) {
    return 'The Control Centre service is not installed on this connection yet. An administrator must finish setup.';
  }
  if (code === '42501' || /permission|denied|not authorized/i.test(message)) {
    return 'The server did not authorise this Control Centre access.';
  }
  if (code === 'PGRST301' || /jwt|token/i.test(message)) {
    return 'Your session is no longer valid. Sign in again.';
  }
  return 'The Control Centre could not be reached. Check the connection and try again.';
}
