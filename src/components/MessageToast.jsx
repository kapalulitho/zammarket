import { useEffect, useRef, useState } from 'react';
import { Icon } from './Design';
import MemberAvatar from './MemberAvatar';
import { publicMemberName } from '../lib/avatar';
import { messageAlertsEnabled } from '../lib/messageNotifications';
import { cachedPublicProfile, loadPublicProfiles } from '../lib/publicProfiles';

// A quiet in-app alert for genuinely new messages. Existing unread messages are
// seeded on the first load so opening the app does not replay old alerts.
// Muted conversations and the master mute suppress the alert only; the message
// still arrives and stays readable in Messages.
export default function MessageToast({ user, rows = [], loaded = false, page, onOpen }) {
  const seen = useRef(new Set());
  const primed = useRef(false);
  const [toast, setToast] = useState(null);
  const [profile, setProfile] = useState(null);

  useEffect(() => {
    if (!user) {
      seen.current = new Set();
      primed.current = false;
      setToast(null);
      return;
    }
    if (!loaded) return;

    const incoming = rows.filter(row => row.sender_id !== user.id);
    const currentIds = incoming.map(row => String(row.id));

    if (!primed.current) {
      seen.current = new Set([...seen.current, ...currentIds]);
      primed.current = true;
      return;
    }

    const fresh = incoming.filter(row => !seen.current.has(String(row.id)));
    for (const id of currentIds) seen.current.add(id);
    if (!fresh.length || page === 'Messages') return;

    // Rows arrive newest first. Alert once for the newest unmuted conversation.
    const candidate = fresh.find(row => messageAlertsEnabled(row.conversation_id));
    if (!candidate) return;
    const count = fresh.filter(row => row.conversation_id === candidate.conversation_id).length;
    setToast({
      conversationId: candidate.conversation_id,
      senderId: candidate.sender_id,
      count,
    });
  }, [user, rows, loaded, page]);

  useEffect(() => {
    if (!toast?.senderId) {
      setProfile(null);
      return;
    }
    // Never show the previous sender while the new identity is loading.
    const known = cachedPublicProfile(toast.senderId);
    if (known) setProfile(known);
    else setProfile(null);
    let active = true;
    loadPublicProfiles([toast.senderId])
      .then(rows => {
        if (active) setProfile(rows[String(toast.senderId)] || null);
      })
      .catch(() => {
        if (active) setProfile(null);
      });
    return () => {
      active = false;
    };
  }, [toast?.senderId]);

  // Once the conversation is opened (or the message is read elsewhere), the
  // alert must not keep advertising an unread message.
  useEffect(() => {
    if (!toast) return;
    const stillUnread = rows.some(
      row => row.conversation_id === toast.conversationId && row.sender_id !== user?.id
    );
    if (!stillUnread || page === 'Messages') setToast(null);
  }, [toast, rows, page, user?.id]);

  useEffect(() => {
    if (!toast) return;
    const timer = setTimeout(() => setToast(null), 8000);
    return () => clearTimeout(timer);
  }, [toast]);

  if (!toast) return null;
  const name = publicMemberName(profile);

  return (
    <aside className="message-toast" role="status" aria-live="polite">
      <button
        type="button"
        className="message-toast-main"
        onClick={() => {
          const id = toast.conversationId;
          setToast(null);
          onOpen?.(id);
        }}
      >
        <MemberAvatar name={name} path={profile?.avatar_path} size={42} />
        <span className="message-toast-copy">
          <strong>{name}</strong>
          <small>{toast.count > 1 ? `${toast.count} new messages` : 'Sent you a message'}</small>
        </span>
      </button>
      <button
        type="button"
        className="message-toast-close"
        aria-label="Dismiss message alert"
        onClick={() => setToast(null)}
      >
        <Icon name="close" size={16} />
      </button>
    </aside>
  );
}
