import ReplyTemplates from './ReplyTemplates';
import { Fragment, useEffect, useRef, useState } from 'react';
import { supabase, backendMode } from '../supabase';
import { Icon, EmptyArt } from './Design';
import MemberAvatar from './MemberAvatar';
import { useCommunityImage } from '../lib/useCommunityImage';
import { businessIdentitySupported, loadConversationBusinesses } from '../lib/businessIdentity';
import {
  clockTime,
  conversationTime,
  dayLabel,
  filterConversations,
  messagePreview,
  messageText,
  orderConversations,
  sellerReplySuggestions,
} from '../lib/messageTools';
import { markThreadRead, unreadMessages } from '../lib/messageReceipts';
import {
  conversationMuted,
  loadMasterMute,
  loadMutes,
  loadMessageNotificationPreferences,
  setConversationMuted,
  setMasterMessageMuted,
} from '../lib/messageNotifications';
import { publicMemberName } from '../lib/avatar';
import { accountKind, accountLabel } from '../lib/messagingIdentity';
import { loadPublicProfiles } from '../lib/publicProfiles';
import { money, listingPhotos } from '../lib/listings';
import { availability } from '../lib/availability';
import { watchMessages } from '../lib/messagesRealtime';

function BusinessAvatar({ path, name, size = 42, className = '' }) {
  const url = useCommunityImage(path, 'business-media');
  const initials = String(name || 'Business').split(/\s+/).slice(0, 2).map(part => part[0]).join('').toUpperCase() || 'B';
  return <span className={`member-avatar ${className}`.trim()}
    style={{ width: size, height: size, fontSize: Math.max(11, Math.round(size * 0.36)) }} aria-hidden="true">
    {url ? <img src={url} alt="" loading="lazy" /> : <span>{initials}</span>}
  </span>;
}

export default function Messages({
  user,
  profile: selfProfile = null,
  ready,
  initialConversation,
  initialDraft = '',
  unreadCounts = {},
  unreadRows = [],
  onOpenListing,
  onOpenSeller,
  onLogin,
}) {
  const [conversations, setConversations] = useState([]);
  const [listings, setListings] = useState({});
  const [latest, setLatest] = useState({});
  const [selected, setSelected] = useState(initialConversation ?? null);
  const [messages, setMessages] = useState([]);
  const [body, setBody] = useState(initialDraft);
  const [error, setError] = useState('');
  const [loading, setLoading] = useState(true);
  const [sending, setSending] = useState(false);
  const [refresh, setRefresh] = useState(0);
  const [hasOlder, setHasOlder] = useState(false);
  const [limit, setLimit] = useState(100);
  const [search, setSearch] = useState('');
  // Ids that were unread when this thread was opened, so the first genuinely
  // new message can carry a quiet divider before the existing flow marks read.
  const [newIds, setNewIds] = useState([]);
  // Public contact details of the other participant — only shown when they
  // chose to share their WhatsApp number, so in-app chat can hand over there.
  const [contact, setContact] = useState(null);
  // Registered public identities of everyone on the other side of a thread,
  // so conversation list, chat header and message bubbles show real names.
  const [profiles, setProfiles] = useState({});
  const [businesses, setBusinesses] = useState({});
  const [businessFilter, setBusinessFilter] = useState('all');
  const [preferences, setPreferences] = useState(() => ({
    master: loadMasterMute(),
    mutes: loadMutes(),
  }));
  const [failedListingPhoto, setFailedListingPhoto] = useState(null);
  const historyRef = useRef(null);
  const scrolledThread = useRef(null);
  const composerRef = useRef(null);
  // Whether the reader is following the newest message. Sending, or typing
  // while the thread sits at the bottom, keeps the conversation pinned there.
  const stickToBottom = useRef(true);

  const conversation = conversations.find(item => item.id === selected);
  const otherId = conversation && user ? (conversation.seller_id === user.id ? conversation.buyer_id : conversation.seller_id) : null;
  const otherProfile = otherId ? profiles[String(otherId)] || null : null;
  // A listing keeps the seller's public name from when it was published. It is
  // only a fallback for a participant whose public profile cannot be read.
  const listingNames = {};
  for (const listing of Object.values(listings)) {
    const sellerId = listing?.user_id ? String(listing.user_id) : '';
    const sellerName = String(listing?.seller_name || '').trim();
    if (sellerId && sellerName) listingNames[sellerId] = sellerName;
  }
  // Public display name of a participant: the registered brand/public name for
  // business accounts, the chosen public name for personal accounts.
  const party = id => profiles[String(id)] || null;
  const businessFor = id => businesses[String(id)] || null;
  const partyName = id => {
    const profile = party(id);
    if (profile) return publicMemberName(profile);
    return publicMemberName(null, listingNames[String(id)] || 'Marketplace member');
  };
  const partyAvatar = id => party(id)?.avatar_path || '';
  const otherName = otherId ? partyName(otherId) : 'Conversation';
  const otherLabel = accountLabel(otherProfile);
  const threadBusiness = conversation ? businessFor(conversation.id) : null;
  const counterpartBusiness = threadBusiness && conversation?.buyer_id === user?.id ? threadBusiness : null;
  const ownBusiness = threadBusiness && conversation?.seller_id === user?.id ? threadBusiness : null;
  const displayName = counterpartBusiness?.name || otherName;
  const displayLabel = counterpartBusiness ? 'Business account' : otherLabel;
  const selfName =
    String(selfProfile?.shop_name || '').trim() ||
    String(selfProfile?.username || '').trim() ||
    'You';
  const muted = conversationMuted(selected, preferences.mutes);
  const selectedListing = conversation ? listings[String(conversation.listing_id)] : null;
  const listingStatus = selectedListing
    ? (selectedListing.deleted_at ? 'Unavailable' : availability(selectedListing))
    : '';
  const canOpenListing = !!(selectedListing && !selectedListing.deleted_at && onOpenListing);

  useEffect(() => {
    if (!user?.id) return;
    let active = true;
    loadMessageNotificationPreferences(user.id).then(next => {
      if (active) setPreferences(next);
    });
    return () => {
      active = false;
    };
  }, [user?.id]);

  useEffect(() => {
    const sync = () => setPreferences({ master: loadMasterMute(), mutes: loadMutes() });
    window.addEventListener('zammarket-message-mutes', sync);
    return () => window.removeEventListener('zammarket-message-mutes', sync);
  }, []);

  useEffect(() => {
    if (!user || !ready) return;
    let active = true;
    async function load() {
      if (document.hidden) return;
      try {
        const { data, error: failure } = await supabase.from('conversations').select('*')
          .or(`buyer_id.eq.${user.id},seller_id.eq.${user.id}`).order('created_at', { ascending: false });
        if (failure) throw failure;
        if (active) { setConversations(data ?? []); setError(''); }
      } catch { if (active) setError('Unable to load conversations. Please retry.'); }
      finally { if (active) setLoading(false); }
    }
    load();
    const timer = setInterval(load, 5000);
    return () => { active = false; clearInterval(timer); };
  }, [user, ready, refresh]);

  // Product context: one batched lookup for every conversation's listing, so
  // both the inbox and the thread can show what each chat is actually about.
  const conversationKey = conversations.map(item => item.listing_id).join(',');
  const conversationIds = conversations.map(item => item.id).join(',');
  const otherKey = conversations.map(item => item.seller_id === user?.id ? item.buyer_id : item.seller_id).join(',');
  useEffect(() => {
    if (!user || !ready) return;
    const ids = [...new Set(conversations.map(item => item.seller_id === user.id ? item.buyer_id : item.seller_id).filter(Boolean))];
    if (!ids.length) { setProfiles({}); return; }
    let active = true;
    // Public identities come from the consent-filtered RPC: the profiles table
    // itself is only readable by its owner.
    loadPublicProfiles(ids)
      .then(next => { if (active) setProfiles(next); })
      .catch(() => { if (active) setProfiles({}); });
    return () => { active = false; };
  }, [user, ready, otherKey]);

  const businessKey = conversations.map(item => item.id).join(',');
  useEffect(() => {
    if (!user || !ready || !conversations.length || backendMode !== 'staging') { setBusinesses({}); return; }
    let active = true;
    businessIdentitySupported()
      .then(supported => supported ? loadConversationBusinesses() : {})
      .then(map => { if (active) setBusinesses(map || {}); })
      .catch(() => { if (active) setBusinesses({}); });
    return () => { active = false; };
  }, [user, ready, businessKey]);

  useEffect(() => {
    if (!user || !ready) return;
    const ids = [...new Set(conversations.map(item => item.listing_id).filter(Boolean))];
    if (!ids.length) { setListings({}); return; }
    let active = true;
    const base = 'id,title,price,image_urls,image_url,status,available_from,deleted_at';
    const rich = `${base},category,condition,location,description,user_id,seller_name`;
    const apply = data => {
      if (!active) return;
      const next = {};
      for (const row of data ?? []) next[String(row.id)] = row;
      setListings(next);
    };
    supabase.from('marketplace_listings')
      .select(rich).in('id', ids)
      .then(({ data, error: failure }) => {
        if (!active) return;
        if (!failure) { apply(data); return; }
        // Older deployments may not expose every detail column. The reference
        // still works with the core fields.
        supabase.from('marketplace_listings')
          .select(base).in('id', ids)
          .then(({ data: fallback }) => apply(fallback))
          .catch(() => { if (active) setListings({}); });
      })
      .catch(() => { if (active) setListings({}); });
    return () => { active = false; };
  }, [user, ready, conversationKey]);

  // Last message per conversation, so the inbox shows a real preview and time
  // instead of only the listing title.
  useEffect(() => {
    if (!user || !ready || !conversations.length) { setLatest({}); return; }
    let active = true;
    let timer;
    const ids = conversations.map(item => item.id);
    async function load() {
      if (document.hidden) return;
      try {
        const { data } = await supabase.from('messages')
          .select('id,conversation_id,sender_id,body,created_at')
          .in('conversation_id', ids)
          .order('created_at', { ascending: false })
          .limit(500);
        if (!active || !data) return;
        const next = {};
        for (const row of data) if (!next[row.conversation_id]) next[row.conversation_id] = row;
        setLatest(next);
      } catch {
        /* keep the last known previews */
      }
    }
    load();
    timer = setInterval(load, 5000);
    return () => { active = false; clearInterval(timer); };
  }, [user, ready, conversationIds, refresh]);

  // Shared WhatsApp contact of the person on the other side of this thread.
  // The public profile RPC already hides the number unless they chose to share it.
  useEffect(() => {
    setContact(null);
    if (!otherId || !user || !ready) return;
    let active = true;
    loadPublicProfiles([otherId])
      .then(rows => {
        if (!active) return;
        const shared = rows[String(otherId)]?.whatsapp;
        setContact(shared ? { whatsapp: shared } : null);
      })
      .catch(() => { if (active) setContact(null); });
    return () => { active = false; };
  }, [otherId, user, ready]);

  useEffect(() => {
    if (!selected || !user || !ready) return;
    let active = true;
    async function load() {
      if (document.hidden) return;
      try {
        const { data, error: failure } = await supabase.from('messages').select('*')
          .eq('conversation_id', selected).order('created_at', { ascending: false })
          .order('id', { ascending: false }).limit(limit + 1);
        if (failure) throw failure;
        if (active) {
          const rows = data ?? [];
          setHasOlder(rows.length > limit);
          setMessages(rows.slice(0, limit).reverse());
          setError('');
          // Opening this thread counts as reading it. On later refreshes only
          // mark read while the newest messages are actually in view, so a
          // person reading older messages is not shown as having read a reply
          // that arrived below the fold.
          const history = historyRef.current;
          const firstView = scrolledThread.current !== selected;
          const nearLatest = !history || history.scrollHeight - history.scrollTop - history.clientHeight < 80;
          if ((firstView || nearLatest) && unreadMessages(rows, user.id).length) {
            markThreadRead(selected, rows[0]?.created_at).then(marked => {
              if (!active || !marked) return;
              // The database now stores the receipt; reflect it immediately
              // instead of waiting for the next five-second refresh.
              const seenAt = new Date().toISOString();
              setMessages(current =>
                current.map(row =>
                  row.sender_id !== user.id && !row.read_at ? { ...row, read_at: seenAt } : row
                )
              );
            }).catch(() => {});
          }
        }
      } catch { if (active) setError('Unable to refresh messages. Please retry.'); }
    }
    load();
    // An open thread is polled faster than the rest of the app so a reply
    // appears within a couple of seconds even where realtime is not enabled.
    const timer = setInterval(load, 2000);
    return () => { active = false; clearInterval(timer); };
  }, [selected, user, ready, refresh, limit]);

  useEffect(() => {
    if (!selected) return;
    const ids = unreadRows
      .filter(row => row.conversation_id === selected)
      .map(row => String(row.id));
    setNewIds(current => (current.length ? current : ids));
  }, [selected, unreadRows]);

  // Keep the newest message in view: always when a thread is opened, and
  // whenever the reader is already at the bottom. Someone reading older
  // messages is left exactly where they are.
  const scrollToLatest = (behavior = 'auto') => {
    const node = historyRef.current;
    if (!node) return;
    if (typeof node.scrollTo === 'function') node.scrollTo({ top: node.scrollHeight, behavior });
    else node.scrollTop = node.scrollHeight;
  };

  useEffect(() => {
    if (!selected) return;
    if (scrolledThread.current !== selected) {
      scrollToLatest();
      scrolledThread.current = selected;
      stickToBottom.current = true;
      return;
    }
    if (stickToBottom.current) scrollToLatest();
  }, [messages.length, selected]);

  // The message box grows with the text up to six lines, the way a chat input
  // should, instead of hiding the rest of the sentence behind an inner scroll.
  useEffect(() => {
    const node = composerRef.current;
    if (!node) return;
    node.style.height = 'auto';
    node.style.height = `${Math.min(node.scrollHeight, 132)}px`;
  }, [body]);

  // Opening a conversation puts the cursor in the message box on a computer.
  // Phones are left alone so the keyboard does not cover the thread.
  useEffect(() => {
    if (!selected) return;
    if (window.matchMedia?.('(pointer: coarse)').matches) return;
    composerRef.current?.focus();
  }, [selected]);

  // Live delivery for the open thread and the inbox previews, so a reply lands
  // without waiting for the next poll. Updates carry the read receipt, which is
  // how the sender's "Seen" flips without a refresh.
  useEffect(() => {
    if (!user || !ready) return;
    return watchMessages((row, kind) => {
      if (kind === 'update') {
        setMessages(current => current.map(item => (
          item.id === row.id && row.read_at !== item.read_at ? { ...item, read_at: row.read_at ?? item.read_at } : item
        )));
        return;
      }
      setLatest(current => ({ ...current, [row.conversation_id]: row }));
      if (row.conversation_id !== selected) {
        window.dispatchEvent(new CustomEvent('zammarket-message-arrived', { detail: { conversationId: row.conversation_id } }));
        return;
      }
      // The sender already added their own message; the poll will confirm it.
      if (row.sender_id === user.id) return;
      setMessages(current => (current.some(item => item.id === row.id) ? current : [...current, row]));
      if (!stickToBottom.current) return;
      // It is on screen, so it has been read.
      markThreadRead(selected, row.created_at).then(marked => {
        if (!marked) return;
        const seenAt = new Date().toISOString();
        setMessages(current => current.map(item => (item.id === row.id ? { ...item, read_at: seenAt } : item)));
      }).catch(() => {});
    });
  }, [user, ready, selected]);

  function openThread(conversationId) {
    const ids = unreadRows
      .filter(row => row.conversation_id === conversationId)
      .map(row => String(row.id));
    setNewIds(ids);
    setSelected(conversationId);
    setMessages([]);
    setBody('');
    setLimit(100);
    // Reopening the same thread should still jump to its newest messages.
    scrolledThread.current = null;
  }

  async function toggleConversationMute() {
    if (!selected || !user) return;
    const next = !muted;
    const mutes = { ...preferences.mutes };
    if (next) mutes[String(selected)] = true;
    else delete mutes[String(selected)];
    setPreferences(current => ({ ...current, mutes }));
    await setConversationMuted(user.id, selected, next);
  }

  async function toggleMasterMute() {
    if (!user) return;
    const next = !preferences.master;
    setPreferences(current => ({ ...current, master: next }));
    await setMasterMessageMuted(user.id, next);
  }

  async function send(event) {
    event.preventDefault();
    if (!body.trim() || sending || !selected || !user || !ready) return;
    setSending(true); setError('');
    try {
      const session = await supabase.auth.getUser();
      if (session.error || session.data.user?.id !== user.id) throw new Error('Session changed');
      const { data: inserted, error: failure } = await supabase.from('messages')
        .insert({ conversation_id: selected, sender_id: user.id, body: messageText(body) })
        .select('*').single();
      if (failure) throw failure;
      setBody('');
      // Show the sent message straight away instead of waiting for a refresh.
      if (inserted) {
        stickToBottom.current = true;
        setMessages(current => (current.some(item => item.id === inserted.id) ? current : [...current, inserted]));
        setLatest(current => ({ ...current, [inserted.conversation_id]: inserted }));
      }
      scrollToLatest();
      if (!window.matchMedia?.('(pointer: coarse)').matches) composerRef.current?.focus();
      setRefresh(value => value + 1);
    } catch { setError('Message could not be confirmed as sent. Check the conversation before retrying.'); }
    finally { setSending(false); }
  }

  if (!user) return <section className="form-page centered-page"><EmptyArt name="message" /><span className="eyebrow">A GOOD CONVERSATION STARTS HERE</span><h1>Find it. Ask about it.</h1>
    <p>Sign in to contact sellers and read your conversations.</p>
    <button className="primary-button" onClick={onLogin}>Sign In</button></section>;
  if (!ready) return <section className="form-page centered-page"><EmptyArt name="message" /><h1>Conversations are coming.</h1>
    <p>We're getting messaging ready. In the meantime, keep exploring local finds.</p></section>;
  const listingPhoto = selectedListing ? listingPhotos(selectedListing)[0] : '';
  const showListingPhoto = listingPhoto && failedListingPhoto !== listingPhoto;
  const firstNewId = messages.find(message => message.sender_id !== user.id && newIds.includes(String(message.id)))?.id ?? null;
  const conversationNames = {};
  for (const item of conversations) {
    const participant = item.seller_id === user.id ? item.buyer_id : item.seller_id;
    conversationNames[item.id] = [businessFor(item.id)?.name, partyName(participant)].filter(Boolean).join(' ');
  }
  const businessOptions = [...new Map(Object.values(businesses)
    .map(row => [String(row.organisation_id), row.name])).entries()]
    .map(([id, name]) => ({ id, name }));
  const visibleConversations = businessFilter === 'all'
    ? conversations
    : conversations.filter(item => String(businessFor(item.id)?.organisation_id || '') === businessFilter);
  return <section className="messages-page">
    <div className={`messages-layout ${selected ? 'thread-open' : ''}`}><aside aria-label="Conversations">
      <header className="messages-inbox-head">
        <div><span className="eyebrow">INBOX</span><h1>Messages</h1></div>
        <button type="button" className="messages-alert-toggle" onClick={toggleMasterMute} aria-pressed={preferences.master}>
          <Icon name={preferences.master ? 'bell-off' : 'bell'} size={16} />
          {preferences.master ? 'Alerts off' : 'Alerts on'}
        </button>
      </header>
      <div className="messages-inbox-tools">
        <label>Find a conversation<input value={search} onChange={event => setSearch(event.target.value)} placeholder="Name or product title" /></label>
        {businessOptions.length > 1 && <div className="message-business-filter" role="group" aria-label="Filter conversations by business">
          <button type="button" className="text-button" aria-pressed={businessFilter === 'all'} onClick={() => setBusinessFilter('all')}>All businesses</button>
          {businessOptions.map(option => <button type="button" className="text-button" key={option.id} aria-pressed={businessFilter === option.id} onClick={() => setBusinessFilter(option.id)}>{option.name}</button>)}
        </div>}
        {error && <p className="messages-error" role="alert">{error} <button type="button" className="text-button" onClick={() => setRefresh(value => value + 1)}>Retry</button></p>}
      </div>
      <div className="conversation-list">
        {loading ? <p className="messages-list-state" role="status">Loading conversations...</p> : !conversations.length && <p className="messages-list-state">No conversations yet.</p>}
        {!loading && conversations.length > 0 && visibleConversations.length === 0 && <p className="messages-list-state">No conversations for this business yet.</p>}
      {orderConversations(filterConversations(visibleConversations, search, conversationNames), latest).map(item => {
        const other = item.seller_id === user.id ? item.buyer_id : item.seller_id;
        const business = businessFor(item.id);
        const display = business?.name || partyName(other);
        const unread = unreadCounts[item.id] ?? 0;
        const last = latest[item.id];
        const preview = messagePreview(last, user.id) || item.listing_title || 'Start the conversation';
        const kind = business ? 'business' : accountKind(party(other));
        return <button className={`conversation-button ${unread ? 'has-unread' : 'is-read'}`} key={item.id}
          aria-pressed={selected === item.id}
          aria-label={`${display}${kind === 'business' ? ', business account' : kind === 'personal' ? ', personal account' : ''}${unread ? `, ${unread} unread` : ''}: ${preview}`}
          onClick={() => openThread(item.id)}>
          {business ? <BusinessAvatar name={display} path={business.logo_path} size={42} className="conversation-avatar" /> : <MemberAvatar name={display} path={partyAvatar(other)} size={42} className="conversation-avatar" />}
          <span className="conversation-copy">
            <span className="conversation-top">
              <strong className="conversation-name">
                <span className="conversation-name-text">{display}</span>
                {kind === 'business' && <span className="conversation-kind">Business</span>}
              </strong>
              <time className="conversation-time" dateTime={last?.created_at || item.created_at}>
                {conversationTime(last?.created_at || item.created_at)}
              </time>
            </span>
            <span className="conversation-bottom">
              <span className="conversation-preview">{preview}</span>
              {unread > 0 && <span className="conversation-unread" aria-hidden="true">{unread > 9 ? '9+' : unread}</span>}
            </span>
          </span>
        </button>;
      })}
      </div>
    </aside><div className="message-thread">
      {selected ? <>
        <header className="thread-header">
          <button type="button" className="thread-back" aria-label="Back to conversations" onClick={() => setSelected(null)}>
            <Icon name="arrow-left" size={18} />
          </button>
          {counterpartBusiness ? <BusinessAvatar name={displayName} path={counterpartBusiness.logo_path} size={40} className="thread-avatar" /> : <MemberAvatar name={otherName} path={otherProfile?.avatar_path} size={40} className="thread-avatar" />}
          <div className="thread-identity">
            {otherId && onOpenSeller ? (
              <button type="button" className="thread-name" title={`Open ${displayName}'s profile`}
                onClick={() => onOpenSeller({ id: otherId, name: displayName })}>
                {displayName}
              </button>
            ) : (
              <strong>{displayName}</strong>
            )}
            {displayLabel && <small>{displayLabel}</small>}
            {ownBusiness && <small className="thread-business">Replying as {ownBusiness.name}</small>}
          </div>
          <div className="thread-actions">
            {otherId && onOpenSeller && (
              <button type="button" className="text-button thread-profile" onClick={() => onOpenSeller({ id: otherId, name: otherName })}>
                View profile
              </button>
            )}
            <button type="button" className={`mute-button ${muted ? 'is-muted' : ''}`} aria-pressed={muted}
              aria-label={muted ? 'Unmute this conversation' : 'Mute this conversation'} onClick={toggleConversationMute}>
              <Icon name={muted ? 'bell-off' : 'bell'} size={16} /> {muted ? 'Unmute' : 'Mute'}
            </button>
          </div>
        </header>
        {conversation?.listing_id && (selectedListing ? (
          canOpenListing ? (
            <button type="button" className="message-listing" onClick={() => onOpenListing(selectedListing)}
              aria-label={`Open listing ${selectedListing.title || conversation.listing_title || ''}`}>
              <span className="message-listing-photo" aria-hidden="true">
                {showListingPhoto ? <img src={listingPhoto} alt="" loading="lazy" onError={() => setFailedListingPhoto(listingPhoto)} /> : <Icon name="bag" size={20} />}
              </span>
              <span className="message-listing-body">
                <strong className="message-listing-title">{selectedListing.title || conversation.listing_title || 'Listing'}</strong>
                <span className="message-listing-meta">
                  {selectedListing.price != null && <span className="message-listing-price">{money(selectedListing.price)}</span>}
                  <span className="message-listing-type">{selectedListing.category || 'Product'}</span>
                  <span className={`availability-badge status-${listingStatus.toLowerCase().replaceAll(' ', '-')}`}>{listingStatus}</span>
                </span>
              </span>
              <span className="message-listing-open">View <Icon name="arrow" size={13} /></span>
            </button>
          ) : (
            <div className="message-listing is-unavailable">
              <span className="message-listing-photo" aria-hidden="true">
                {showListingPhoto ? <img src={listingPhoto} alt="" loading="lazy" onError={() => setFailedListingPhoto(listingPhoto)} /> : <Icon name="bag" size={20} />}
              </span>
              <span className="message-listing-body">
                <strong className="message-listing-title">{selectedListing.title || conversation.listing_title || 'Listing'}</strong>
                <span className="message-listing-meta">
                  <span className="message-listing-type">{selectedListing.category || 'Product'}</span>
                  <span>No longer available</span>
                </span>
              </span>
            </div>
          )
        ) : (
          <div className="message-listing is-unavailable">
            <span className="message-listing-photo" aria-hidden="true"><Icon name="bag" size={20} /></span>
            <span className="message-listing-body">
              <strong className="message-listing-title">{conversation.listing_title || 'Listing'}</strong>
              <span className="message-listing-meta">This listing is no longer available</span>
            </span>
          </div>
        ))}
        {contact?.whatsapp &&
          <div className="thread-contact">
            <span>WhatsApp {otherName} directly:</span>
            <a className="text-button" href={`https://wa.me/${contact.whatsapp.replace(/\D/g, '')}`} target="_blank" rel="noopener noreferrer">Open WhatsApp</a>
            <small>Shown because they chose to share it.</small>
          </div>}
        {hasOlder && <button type="button" className="text-button load-older" onClick={() => setLimit(value => value + 100)}>Load older messages</button>}
        <div className="message-history" role="log" aria-label="Conversation messages" aria-live="polite" ref={historyRef}
          onScroll={event => {
            const node = event.currentTarget;
            stickToBottom.current = node.scrollHeight - node.scrollTop - node.clientHeight < 80;
          }}>
          {messages.map((message, index) => {
            const mine = message.sender_id === user.id;
            const senderBusiness = mine ? ownBusiness : counterpartBusiness;
            const name = senderBusiness?.name || (mine ? selfName : partyName(message.sender_id));
            const avatar = senderBusiness ? '' : (mine ? selfProfile?.avatar_path : partyAvatar(message.sender_id));
            const previous = messages[index - 1];
            const showDay = !previous || dayLabel(previous.created_at) !== dayLabel(message.created_at);
            const showNew = firstNewId !== null && String(message.id) === String(firstNewId);
            return <Fragment key={message.id}>
              {showDay && <div className="message-day" role="separator"><span>{dayLabel(message.created_at)}</span></div>}
              {showNew && <div className="message-new" role="separator"><span>New messages</span></div>}
              <div className={`message ${mine ? 'mine' : 'theirs'}`}>
                {senderBusiness
                  ? <BusinessAvatar name={name} path={senderBusiness.logo_path} size={28} className="message-avatar" />
                  : <MemberAvatar name={name} path={avatar} size={28} className="message-avatar" />}
                <div className="message-stack">
                  {!mine && <span className="message-sender">{name}</span>}
                  <div className="message-bubble">{message.body}</div>
                  <span className="message-meta">
                    <time dateTime={message.created_at}>{clockTime(message.created_at)}</time>
                    {mine && <span className={`message-status ${message.read_at ? 'is-read' : ''}`}>
                      <Icon name={message.read_at ? 'check-double' : 'check'} size={12} />
                      {message.read_at ? 'Read' : 'Sent'}
                    </span>}
                  </span>
                </div>
              </div>
            </Fragment>;
          })}
          {!messages.length && <p className="message-empty">No messages yet.</p>}
        </div>
        {conversation?.seller_id === user.id && <details className="thread-replies"><summary>Quick reply suggestions</summary><p>These only fill the message box. Review before sending.</p>{sellerReplySuggestions.map(text => <button className="text-button" type="button" key={text} disabled={sending} onClick={() => setBody(text)}>{text}</button>)}</details>}
        <ReplyTemplates key={user.id} onUse={setBody} disabled={sending} />
        <form className="message-composer" onSubmit={send}>
          <label className="composer-field">
            <span className="sr-only">Write a message</span>
            <textarea
              ref={composerRef}
              required
              maxLength={4000}
              rows={1}
              value={body}
              placeholder="Write a message..."
              aria-label="Write a message"
              onChange={event => setBody(event.target.value)}
              onKeyDown={event => {
                if (event.key === 'Enter' && !event.shiftKey) {
                  event.preventDefault();
                  if (body.trim() && !sending) event.currentTarget.form?.requestSubmit();
                }
              }}
            />
          </label>
          <button
            className="primary-button composer-send"
            type="submit"
            disabled={sending || !body.trim()}
            aria-label={sending ? 'Sending message' : 'Send message'}
          >
            {sending ? <span aria-hidden="true">…</span> : <Icon name="send" size={18} />}
          </button>
        </form>
      </> : <p className="message-thread-empty">Select a conversation to read it.</p>}
    </div></div>
  </section>;
}
