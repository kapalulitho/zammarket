import { supabase } from '../supabase';
import { accountKind, accountLabel, memberName } from './messagingIdentity';

// Public avatar URL for a stored path. Avatars live in a public read bucket;
// the component falls back to initials if the file is missing.
export function avatarPublicUrl(path) {
  const value = String(path || '').trim();
  if (!value) return '';
  try {
    return supabase.storage.from('avatars').getPublicUrl(value).data?.publicUrl || '';
  } catch {
    return '';
  }
}

export function displayInitials(name) {
  const words = String(name || '')
    .trim()
    .split(/\s+/)
    .filter(Boolean);
  if (!words.length) return '?';
  if (words.length === 1) return words[0].slice(0, 2).toUpperCase();
  return (words[0][0] + words[words.length - 1][0]).toUpperCase();
}

// The registered public name comes first so a business brand is never replaced
// by a generic "Seller" label. Callers may pass a real fallback (for example a
// listing's seller name) when the public profile row is unavailable.
export function publicMemberName(profile, fallback = 'Marketplace member') {
  return memberName(profile, fallback);
}

export function publicAccountKind(profile) {
  return accountKind(profile);
}

export function publicAccountLabel(profile) {
  return accountLabel(profile);
}
