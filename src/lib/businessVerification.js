import { supabase } from '../supabase';

// Verification is decided in the Control Centre and mirrored onto
// business_organisations by the 052 trigger. These helpers only read the result;
// they never grant a badge from local state.
const verifiedCache = new Map();
const VERIFIED_TTL = 5 * 60 * 1000;

export async function isBusinessVerified(userId) {
  if (!userId) return false;

  const cached = verifiedCache.get(userId);
  if (cached && Date.now() - cached.at < VERIFIED_TTL) return cached.value;

  try {
    const { data, error } = await supabase.rpc('marketplace_business_verified', {
      p_user: userId,
    });
    if (error) throw error;
    const value = data === true;
    verifiedCache.set(userId, { value, at: Date.now() });
    return value;
  } catch {
    // Before 052, or for a guest, absence is not verification.
    verifiedCache.set(userId, { value: false, at: Date.now() });
    return false;
  }
}

export async function loadOwnBusinessVerification(userId) {
  if (!userId) return null;

  try {
    const { data, error } = await supabase
      .from('business_organisations')
      .select('id,name,verification_state')
      .eq('owner_id', userId)
      .order('created_at', { ascending: false })
      .limit(1)
      .maybeSingle();
    if (error) throw error;
    return data ?? null;
  } catch {
    return null;
  }
}

export function clearBusinessVerification(userId) {
  if (userId) verifiedCache.delete(userId);
  else verifiedCache.clear();
}
