import test from 'node:test';
import assert from 'node:assert/strict';
import { accountKind, accountLabel, memberAvatar, memberName } from '../src/lib/messagingIdentity.js';
import { filterConversations } from '../src/lib/messageTools.js';

test('registered shop and business names win over generic labels', () => {
  const business = { shop_name: '  Lusaka Fixture Shop  ', username: 'kaps', account_type: 'business' };
  assert.equal(memberName(business), 'Lusaka Fixture Shop');
  assert.equal(accountKind(business), 'business');
  assert.equal(accountLabel(business), 'Business account');

  const personal = { shop_name: 'Kapalu Mwale', username: 'kapalu', account_type: 'individual' };
  assert.equal(memberName(personal), 'Kapalu Mwale');
  assert.equal(accountKind(personal), 'personal');
  assert.equal(accountLabel(personal), 'Personal account');

  assert.equal(memberName({ username: 'fallback_handle' }), 'fallback_handle');
  assert.equal(memberName(null), 'Marketplace member');
  assert.equal(memberName(null, 'Hotel InterContinental'), 'Hotel InterContinental');
  assert.equal(accountKind({ account_type: 'BUSINESS' }), 'business');
  assert.equal(accountLabel({}), '');
  assert.equal(memberAvatar({ avatar_path: ' user/logo.png ' }), 'user/logo.png');
  assert.equal(memberAvatar(null), '');
});

test('conversation search matches the resolved participant identity', () => {
  const rows = [
    { id: 'a', listing_title: 'hotel' },
    { id: 'b', listing_title: 'trousers' },
  ];
  const names = { a: 'Lusaka Fixture Shop', b: 'Kapalu Mwale' };
  assert.deepEqual(filterConversations(rows, 'fixture', names).map(row => row.id), ['a']);
  assert.deepEqual(filterConversations(rows, 'kapalu', names).map(row => row.id), ['b']);
  assert.deepEqual(filterConversations(rows, 'trousers', names).map(row => row.id), ['b']);
  assert.deepEqual(filterConversations(rows, '', names).map(row => row.id), ['a', 'b']);
});
