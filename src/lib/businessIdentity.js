import { supabase } from '../supabase';

// 059 is additive and staging-only. The app must keep working before the
// migration is applied, so every business-identity read is optional.
let supportPromise = null;

export function businessIdentitySupported() {
  if (!supportPromise) {
    supportPromise = supabase
      .from('marketplace_listings')
      .select('organisation_id')
      .limit(1)
      .then(({ error }) => !error)
      .catch(() => false);
  }
  return supportPromise;
}

export function businessIdentityMap(rows) {
  const map = {};
  for (const row of rows ?? []) {
    if (row?.conversation_id) map[String(row.conversation_id)] = row;
  }
  return map;
}

export async function loadConversationBusinesses() {
  const { data, error } = await supabase.rpc('my_conversation_businesses');
  if (error) throw error;
  return businessIdentityMap(data);
}
