import { supabase } from '../supabase';

// Message notification preferences.
//
// The app is useful before the optional database migration (043) is applied, so
// the device copy is always written first and the database is kept in step when
// it is available. Muting never touches the conversation itself: messages keep
// arriving and the thread stays reachable.
const MUTES_KEY = 'zammarket_message_mutes';
const MASTER_KEY = 'zammarket_message_master_mute';
const CHANGED = 'zammarket-message-mutes';

let databaseReady = null;

const readJson = (key, fallback) => {
  try {
    const value = JSON.parse(localStorage.getItem(key));
    return value && typeof value === 'object' ? value : fallback;
  } catch {
    return fallback;
  }
};

const writeJson = (key, value) => {
  try {
    localStorage.setItem(key, JSON.stringify(value));
  } catch {
    /* storage unavailable */
  }
};

const announce = () => {
  try {
    window.dispatchEvent(new CustomEvent(CHANGED));
  } catch {
    /* not in a browser */
  }
};

const missingTable = error =>
  !!error &&
  (error.code === 'PGRST205' ||
    error.code === '42P01' ||
    /message_notification_(settings|preferences)/i.test(String(error.message || '')));

export function loadMutes() {
  return readJson(MUTES_KEY, {});
}

export function conversationMuted(conversationId, mutes = loadMutes()) {
  return !!conversationId && mutes[String(conversationId)] === true;
}

export function loadMasterMute() {
  try {
    return localStorage.getItem(MASTER_KEY) === 'true';
  } catch {
    return false;
  }
}

export function saveMasterMute(muted) {
  try {
    localStorage.setItem(MASTER_KEY, muted ? 'true' : 'false');
  } catch {
    /* storage unavailable */
  }
  announce();
}

// True when an alert may be shown for this conversation right now.
export function messageAlertsEnabled(conversationId) {
  return !loadMasterMute() && !conversationMuted(conversationId);
}

export function mutedConversationCount(mutes = loadMutes()) {
  return Object.values(mutes).filter(Boolean).length;
}

// Merge database preferences without discarding a device-only choice.
export async function loadMessageNotificationPreferences(userId) {
  const local = { master: loadMasterMute(), mutes: loadMutes() };
  if (!userId || databaseReady === false) return local;
  try {
    const [preference, settings] = await Promise.all([
      supabase.from('message_notification_preferences').select('muted').eq('user_id', userId).maybeSingle(),
      supabase.from('message_notification_settings').select('conversation_id,muted').eq('user_id', userId),
    ]);
    const failure = preference.error || settings.error;
    if (failure) {
      if (missingTable(failure)) databaseReady = false;
      return local;
    }
    databaseReady = true;
    const mutes = { ...local.mutes };
    for (const row of settings.data ?? []) {
      if (row.muted) mutes[String(row.conversation_id)] = true;
      else delete mutes[String(row.conversation_id)];
    }
    const master = preference.data ? !!preference.data.muted : local.master;
    writeJson(MUTES_KEY, mutes);
    try {
      localStorage.setItem(MASTER_KEY, master ? 'true' : 'false');
    } catch {
      /* storage unavailable */
    }
    return { master, mutes };
  } catch {
    return local;
  }
}

export async function setConversationMuted(userId, conversationId, muted) {
  const mutes = { ...loadMutes() };
  if (muted) mutes[String(conversationId)] = true;
  else delete mutes[String(conversationId)];
  writeJson(MUTES_KEY, mutes);
  announce();
  if (!userId || databaseReady === false) return;
  try {
    const { error } = await supabase.from('message_notification_settings').upsert(
      {
        user_id: userId,
        conversation_id: conversationId,
        muted,
        updated_at: new Date().toISOString(),
      },
      { onConflict: 'user_id,conversation_id' }
    );
    if (missingTable(error)) databaseReady = false;
  } catch {
    /* the device copy already took effect */
  }
}

export async function setMasterMessageMuted(userId, muted) {
  saveMasterMute(muted);
  if (!userId || databaseReady === false) return;
  try {
    const { error } = await supabase.from('message_notification_preferences').upsert(
      { user_id: userId, muted, updated_at: new Date().toISOString() },
      { onConflict: 'user_id' }
    );
    if (missingTable(error)) databaseReady = false;
  } catch {
    /* the device copy already took effect */
  }
}

export const MESSAGE_PREFERENCE_EVENT = CHANGED;
