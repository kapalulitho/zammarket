import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import { countByConversation, probeReadReceipts, unreadMessages } from './messageReceipts';
import { watchMessages } from './messagesRealtime';

const EMPTY = { count: 0, byConversation: {}, rows: [], loaded: false };

// Live unread-message state for the Messages badge and the new-message alert.
// Row-level security limits the query to the signed-in person's conversations.
// When migration 043 is not applied yet, the local read marker keeps working.
export default function useUnreadMessages(user, ready) {
  const [state, setState] = useState(EMPTY);

  useEffect(() => {
    if (!user?.id || !ready) {
      setState(EMPTY);
      return;
    }
    let active = true;
    // A poll that started before a thread was read must not put its rows back
    // when it finally resolves. Every read event advances this generation.
    let generation = 0;

    async function poll() {
      if (document.hidden) return;
      const startedAt = generation;
      try {
        const receipts = await probeReadReceipts();
        const { data, error } = await supabase
          .from('messages')
          .select(receipts ? 'id,conversation_id,sender_id,created_at,read_at' : 'id,conversation_id,sender_id,created_at')
          .order('created_at', { ascending: false })
          .limit(1000);
        if (!active || error || startedAt !== generation) return;
        const rows = unreadMessages(data ?? [], user.id, receipts);
        setState({ count: rows.length, byConversation: countByConversation(rows), rows, loaded: true });
      } catch {
        /* keep the last known state */
      }
    }

    // A thread has just been opened or marked read: remove its rows immediately
    // so the badge and the list clear without waiting for the next poll.
    const onRead = event => {
      const conversationId = event?.detail?.conversationId;
      generation += 1;
      if (conversationId) {
        setState(current => {
          if (!current.loaded) return current;
          const rows = current.rows.filter(row => row.conversation_id !== conversationId);
          if (rows.length === current.rows.length) return current;
          return { count: rows.length, byConversation: countByConversation(rows), rows, loaded: true };
        });
      }
      poll();
    };
    const onVisible = () => {
      if (!document.hidden) poll();
    };

    poll();
    const timer = setInterval(poll, 5000);
    // Where realtime is enabled, the badge and the new-message alert update the
    // moment a message lands, on any page, instead of on the next poll.
    const stopWatching = watchMessages(onVisible);
    window.addEventListener('zammarket-messages-read', onRead);
    window.addEventListener('zammarket-message-arrived', onVisible);
    window.addEventListener('zammarket-message-mutes', poll);
    document.addEventListener('visibilitychange', onVisible);
    return () => {
      active = false;
      clearInterval(timer);
      stopWatching();
      window.removeEventListener('zammarket-messages-read', onRead);
      window.removeEventListener('zammarket-message-arrived', onVisible);
      window.removeEventListener('zammarket-message-mutes', poll);
      document.removeEventListener('visibilitychange', onVisible);
    };
  }, [user?.id, ready]);

  return state;
}
