import test from 'node:test';
import assert from 'node:assert/strict';

// authIntent reads the browser only when a function is called, so a small
// window shim is enough to exercise the real module in Node.
const store = new Map();
const storage = {
  getItem: key => (store.has(key) ? store.get(key) : null),
  setItem: (key, value) => store.set(key, String(value)),
  removeItem: key => store.delete(key),
};
globalThis.sessionStorage = storage;
globalThis.window = {
  location: { pathname: '/explore', search: '?sort=newest' },
  sessionStorage: storage,
};

const {
  currentPath,
  saveIntent,
  readIntent,
  clearIntent,
  nextParam,
  withNext,
  returnPath,
  pendingAction,
} = await import('../src/lib/authIntent.js');

test('current path keeps the query so a return visit lands in the same view', () => {
  assert.equal(currentPath(), '/explore?sort=newest');
});

test('an intent is saved with the action and listing and can be read back', () => {
  const record = saveIntent({ action: 'save', listingId: '42', page: 'Explore', label: 'save this listing' });
  assert.equal(record.path, '/explore?sort=newest');
  const stored = readIntent();
  assert.equal(stored.action, 'save');
  assert.equal(stored.listingId, '42');
  assert.equal(stored.page, 'Explore');
  assert.equal(pendingAction().action, 'save');
});

test('only same-site return paths are accepted', () => {
  saveIntent({ path: '//evil.example/steal', action: 'save' });
  assert.equal(readIntent().path, '/explore?sort=newest');
  assert.equal(nextParam('?next=https%3A%2F%2Fevil.example'), '');
  assert.equal(nextParam('?next=%2Ffood'), '/food');
  assert.equal(nextParam('not a query'), '');
});

test('withNext keeps a next parameter and refuses to loop back to itself', () => {
  clearIntent();
  assert.equal(withNext('/signin', '?next=%2Fmessages'), '/signin?next=%2Fmessages');
  assert.equal(withNext('/signin'), '/signin?next=%2Fexplore%3Fsort%3Dnewest');
  saveIntent({ path: '/signin', action: 'continue' });
  assert.equal(withNext('/signin'), '/signin');
});

test('returnPath prefers the explicit next parameter', () => {
  saveIntent({ path: '/property', action: 'enquire' });
  assert.equal(returnPath('/home'), '/property');
  globalThis.window.location.search = '?next=%2Fjobs';
  assert.equal(returnPath('/home'), '/jobs');
  globalThis.window.location.search = '';
});

test('expired intents are discarded instead of returning someone to a stale page', () => {
  saveIntent({ path: '/jobs', action: 'apply', listingId: '9' });
  const raw = JSON.parse(store.get('zammarket.account.intent'));
  raw.createdAt = Date.now() - 7 * 60 * 60 * 1000;
  store.set('zammarket.account.intent', JSON.stringify(raw));
  assert.equal(readIntent(), null);
  assert.equal(store.has('zammarket.account.intent'), false);
});

test('continue is not treated as a pending action and can be cleared', () => {
  saveIntent({ path: '/home', action: 'continue' });
  assert.equal(pendingAction(), null);
  saveIntent({ path: '/home', action: 'message', listingId: '5' });
  assert.equal(pendingAction().listingId, '5');
  clearIntent();
  assert.equal(readIntent(), null);
  assert.equal(pendingAction(), null);
});

test('corrupt storage fails closed', () => {
  store.set('zammarket.account.intent', '{not json');
  assert.equal(readIntent(), null);
});
