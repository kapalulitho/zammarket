// Remembers what a guest was trying to do, so signing in returns them to the
// same place instead of dropping them on the home page.
const KEY = 'zammarket.account.intent';
const MAX_AGE = 1000 * 60 * 60 * 6; // six hours

function safePath(value) {
  const path = String(value || '');
  // Only same-site paths are accepted, never an absolute URL.
  return path.startsWith('/') && !path.startsWith('//') ? path : '';
}

export function currentPath() {
  if (typeof window === 'undefined') return '/';
  return window.location.pathname + window.location.search;
}

export function saveIntent(intent = {}) {
  if (typeof window === 'undefined') return null;
  const record = {
    path: safePath(intent.path) || currentPath(),
    action: String(intent.action || 'continue'),
    label: String(intent.label || ''),
    listingId: intent.listingId == null ? null : String(intent.listingId),
    page: intent.page ? String(intent.page) : '',
    createdAt: Date.now(),
  };
  try {
    sessionStorage.setItem(KEY, JSON.stringify(record));
  } catch {
    /* Private mode can block storage. The prompt still works without it. */
  }
  return record;
}

export function readIntent() {
  if (typeof window === 'undefined') return null;
  try {
    const raw = sessionStorage.getItem(KEY);
    if (!raw) return null;
    const record = JSON.parse(raw);
    if (!record || typeof record !== 'object') return null;
    if (!record.createdAt || Date.now() - record.createdAt > MAX_AGE) {
      sessionStorage.removeItem(KEY);
      return null;
    }
    record.path = safePath(record.path) || '/home';
    return record;
  } catch {
    return null;
  }
}

export function clearIntent() {
  if (typeof window === 'undefined') return;
  try {
    sessionStorage.removeItem(KEY);
  } catch {
    /* nothing to clear */
  }
}

export function nextParam(search = '') {
  try {
    return safePath(new URLSearchParams(search).get('next') || '');
  } catch {
    return '';
  }
}

export function withNext(path, search = '') {
  const next = nextParam(search) || safePath(readIntent()?.path) || safePath(currentPath());
  if (!next || next === path) return path;
  return `${path}${path.includes('?') ? '&' : '?'}next=${encodeURIComponent(next)}`;
}

export function returnPath(fallback = '/home') {
  if (typeof window === 'undefined') return fallback;
  const fromQuery = nextParam(window.location.search);
  if (fromQuery) return fromQuery;
  return safePath(readIntent()?.path) || fallback;
}

// The original action, if it can still be resumed on the page we return to.
export function pendingAction() {
  const intent = readIntent();
  return intent && intent.action && intent.action !== 'continue' ? intent : null;
}
