import { supabase } from '../supabase';

// The Control Centre writes account restrictions; the application reads only its
// own state through marketplace_account_state(). The RPC always uses auth.uid(),
// so a signed-in user can never read another account's restriction.
//
// A short cache avoids calling the RPC on every navigation. The banner can force
// a refresh after an administrator acts.
const TTL = 60 * 1000;
let cache = { userId: null, value: null, at: 0 };

export async function loadAccountState(userId, force = false) {
  if (!userId) return null;
  if (!force && cache.userId === userId && Date.now() - cache.at < TTL) {
    return cache.value;
  }

  try {
    const { data, error } = await supabase.rpc('marketplace_account_state');
    if (error) throw error;
    cache = { userId, value: data ?? null, at: Date.now() };
    return cache.value;
  } catch {
    // The RPC is absent before 052 is applied, or the network is unavailable.
    // Absence must never look like a restriction.
    cache = { userId, value: null, at: Date.now() };
    return null;
  }
}

export function clearAccountState() {
  cache = { userId: null, value: null, at: 0 };
}
