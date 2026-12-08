import test from 'node:test';
import assert from 'node:assert/strict';
import { clockTime, conversationTime, dayLabel, messagePreview, orderConversations } from '../src/lib/messageTools.js';
import { listingImageFit } from '../src/lib/listings.js';

test('message previews identify your own messages and collapse whitespace', () => {
  assert.equal(messagePreview({ sender_id: 'me', body: '  Hello\n\n seller ' }, 'me'), 'You: Hello seller');
  assert.equal(messagePreview({ sender_id: 'other', body: 'Is it available?' }, 'me'), 'Is it available?');
  assert.equal(messagePreview({ sender_id: 'me', body: '   ' }, 'me'), '');
  assert.equal(messagePreview(null, 'me'), '');
});

test('day labels use Zambia time and calendar boundaries', () => {
  const now = new Date('2026-11-19T10:00:00+02:00');
  assert.equal(dayLabel('2026-11-19T08:00:00+02:00', now), 'Today');
  assert.equal(dayLabel('2026-11-18T22:00:00+02:00', now), 'Yesterday');
  assert.equal(dayLabel('2026-11-17T12:00:00+02:00', now), '17 Nov');
  assert.equal(dayLabel('2025-12-31T12:00:00+02:00', now), '31 Dec 2025');
  assert.equal(dayLabel('not-a-date', now), '');
  assert.equal(clockTime('2026-11-19T08:05:00+02:00'), '08:05');
});

test('conversation times stay compact without losing the calendar date', () => {
  const now = new Date('2026-11-19T10:00:00+02:00');
  assert.equal(conversationTime('2026-11-19T08:05:00+02:00', now), '08:05');
  assert.equal(conversationTime('2026-11-18T22:00:00+02:00', now), 'Yesterday');
  assert.equal(conversationTime('2026-11-16T12:00:00+02:00', now), 'Mon');
  assert.equal(conversationTime('2026-11-02T12:00:00+02:00', now), '2 Nov');
  assert.equal(conversationTime('2025-12-31T12:00:00+02:00', now), '31 Dec 2025');
  assert.equal(conversationTime(null, now), '');
});

test('contextual photos fill the frame while isolated products stay uncropped', () => {
  assert.equal(listingImageFit({ category: 'Property' }), 'cover');
  assert.equal(listingImageFit({ category: 'Food' }), 'cover');
  assert.equal(listingImageFit({ category: 'Phones' }), 'contain');
  assert.equal(listingImageFit({ category: 'Fashion' }), 'contain');
  assert.equal(listingImageFit({}), 'contain');
  assert.equal(listingImageFit({ category: 'Property', image_fit: 'contain' }), 'contain');
  assert.equal(listingImageFit({ category: 'Phones', photo_fit: 'cover' }), 'cover');
});

test('conversations are ordered by their latest message', () => {
  const rows = [
    { id: 'old', created_at: '2026-11-01T08:00:00+00:00' },
    { id: 'new', created_at: '2026-11-02T08:00:00+00:00' },
    { id: 'bumped', created_at: '2026-10-01T08:00:00+00:00' },
    { id: 'broken', created_at: 'not-a-date' },
  ];
  const ordered = orderConversations(rows, {
    bumped: { created_at: '2026-11-20T09:00:00+00:00' },
  });
  assert.deepEqual(ordered.map(row => row.id), ['bumped', 'new', 'old', 'broken']);
  assert.deepEqual(rows.map(row => row.id), ['old', 'new', 'bumped', 'broken']);
  assert.deepEqual(orderConversations(undefined), []);
});
