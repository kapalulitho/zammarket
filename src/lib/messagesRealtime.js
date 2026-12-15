import { supabase } from '../supabase';

// Chat should feel immediate: a message that arrives while the app is open is
// pushed into the thread instead of waiting for the five-second poll, and the
// sender sees "Seen" as soon as the other side reads it.
//
// Realtime is optional. If a deployment has not published the messages table,
// the channel simply stays silent and every caller keeps its polling fallback,
// so messaging still works exactly as before. Row-level security decides which
// rows this browser is allowed to receive.
const noop = () => {};

export function watchMessages(onChange) {
  if (typeof supabase.channel !== 'function' || typeof onChange !== 'function') return noop;
  let channel = null;
  try {
    channel = supabase.channel(`zammarket-messages-${Math.random().toString(36).slice(2, 10)}`);
    channel.on(
      'postgres_changes',
      { event: '*', schema: 'public', table: 'messages' },
      payload => {
        const row = payload?.new;
        if (!row || !row.conversation_id) return;
        onChange(row, payload.eventType === 'UPDATE' ? 'update' : 'insert');
      }
    );
    channel.subscribe();
  } catch {
    return noop;
  }
  return () => {
    try { supabase.removeChannel(channel); } catch { /* already closed */ }
  };
}
