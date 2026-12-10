import { supabase } from '../supabase';
import { loadReads, saveReads, markConversationRead as markLocalRead, unreadMessageRows } from './messageUnread';

// Message read receipts. The database column and RPC arrive with migration 043.
// Until an operator applies it, the app keeps the original local read marker so
// unread badges remain useful instead of breaking.
let receiptsSupported = null;

const missingColumn = error =>
  !!error &&
  (error.code === '42703' ||
    error.code === 'PGRST204' ||
    /read_at/i.test(String(error.message || '')));

const missingFunction = error =>
  !!error && (error.code === 'PGRST202' || error.code === '42883' || /mark_conversation_read/i.test(String(error.message || '')));

export function readReceiptsSupported() {
  return receiptsSupported === true;
}

// Ask the database once whether it has the read_at column. A participant-only
// permission error is not evidence that the column is missing.
export async function probeReadReceipts() {
  if (receiptsSupported !== null) return receiptsSupported;
  const { error } = await supabase.from('messages').select('id,read_at').limit(1);
  if (!error) {
    receiptsSupported = true;
  } else if (missingColumn(error)) {
    receiptsSupported = false;
  }
  return receiptsSupported === true;
}

const markLocally = (conversationId, newestCreatedAt) => {
  const before = loadReads();
  const after = markLocalRead(conversationId, before, newestCreatedAt);
  // The thread refreshes every five seconds. Do not re-announce a read that is
  // already stored, or every poll would trigger another unread recount.
  if (after[conversationId] === before[conversationId]) return false;
  saveReads(after);
  window.dispatchEvent(new CustomEvent('zammarket-messages-read', { detail: { conversationId, local: true } }));
  return false;
};

export async function markThreadRead(conversationId, newestCreatedAt) {
  if (!conversationId) return false;
  // Once the RPC is known to be absent, do not keep retrying it every poll.
  if (receiptsSupported === false) return markLocally(conversationId, newestCreatedAt);
  // Pass the newest message actually seen. A reply that arrives between render
  // and this call then stays unread instead of being silently consumed.
  const args = newestCreatedAt
    ? { p_conversation_id: conversationId, p_through: newestCreatedAt }
    : { p_conversation_id: conversationId };
  const { error } = await supabase.rpc('mark_conversation_read', args);
  if (!error) {
    receiptsSupported = true;
    window.dispatchEvent(new CustomEvent('zammarket-messages-read', { detail: { conversationId } }));
    return true;
  }
  if (missingFunction(error)) {
    receiptsSupported = false;
    // Keep the previous device-local behaviour until the migration is applied.
    return markLocally(conversationId, newestCreatedAt);
  }
  return false;
}

// Rows the signed-in person has received but not yet opened.
export function unreadMessages(rows, userId, receipts = readReceiptsSupported()) {
  return receipts
    ? unreadMessageRows(rows, userId, true)
    : unreadMessageRows(rows, userId, false, loadReads());
}

export function countByConversation(rows) {
  const counts = {};
  for (const row of rows) counts[row.conversation_id] = (counts[row.conversation_id] ?? 0) + 1;
  return counts;
}
