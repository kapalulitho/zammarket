import { supabase } from '../supabase';

// Public profiles of other people.
//
// `marketplace_profiles` is intentionally readable only by its owner, so a
// direct table lookup for another participant returns no row. The reviewed
// `public_seller_profile` function returns the consent-filtered public fields
// instead. Results are cached briefly because the inbox and the new-message
// alert both need the same small set of identities.
const PROFILE_TTL = 5 * 60 * 1000;
const EMPTY_TTL = 30 * 1000;
const cache = new Map();
const pending = new Map();

const shape = (id, value) => {
  if (!value || typeof value !== 'object') return null;
  return {
    ...value,
    id: value.id || String(id),
    username: String(value.username || ''),
    shop_name: String(value.shop_name || ''),
    account_type: String(value.account_type || ''),
    avatar_path: String(value.avatar_path || ''),
    whatsapp: String(value.whatsapp || ''),
  };
};

async function requestProfile(id) {
  try {
    const { data, error } = await supabase.rpc('public_seller_profile', { p_user_id: id });
    if (!error && data) return shape(id, data);
  } catch {
    /* fall through to the narrower owner-readable lookup */
  }

  // Older deployments may not have the public function yet. Never widen access:
  // RLS simply returns only a row the signed-in person is allowed to read.
  for (const columns of [
    'id,username,shop_name,account_type,avatar_path',
    'id,username,shop_name,account_type',
  ]) {
    try {
      const { data } = await supabase
        .from('marketplace_profiles')
        .select(columns)
        .eq('id', id)
        .maybeSingle();
      if (data) return shape(id, data);
    } catch {
      /* try the narrower column set */
    }
  }
  return null;
}

// Resolve several participant identities at once. The returned object is keyed
// by user id and always contains every requested id (null when no public
// profile is available).
export async function loadPublicProfiles(ids) {
  const unique = [...new Set((ids ?? []).filter(Boolean).map(String))];
  const result = {};
  await Promise.all(
    unique.map(async id => {
      const hit = cache.get(id);
      if (hit && Date.now() - hit.at < (hit.profile ? PROFILE_TTL : EMPTY_TTL)) {
        result[id] = hit.profile;
        return;
      }
      if (pending.has(id)) {
        result[id] = await pending.get(id);
        return;
      }
      const request = requestProfile(id)
        .then(profile => {
          cache.set(id, { profile, at: Date.now() });
          return profile;
        })
        .catch(() => null)
        .finally(() => pending.delete(id));
      pending.set(id, request);
      result[id] = await request;
    })
  );
  return result;
}

export function cachedPublicProfile(id) {
  const hit = cache.get(String(id));
  return hit?.profile ?? null;
}

// A saved profile change should be reflected without a full page reload.
export function clearPublicProfileCache(ids) {
  if (!ids) {
    cache.clear();
    return;
  }
  for (const id of ids) cache.delete(String(id));
}
