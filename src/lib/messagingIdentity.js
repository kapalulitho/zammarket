// Public identity shown in messages.
//
// Every registered account already has one public name in `marketplace_profiles`:
// `shop_name` is the brand for business accounts and the chosen public name for
// personal accounts. `account_type` is the only reliable way to tell the two
// apart, so it is kept separate from the displayed name.
const clean = value => String(value ?? '').trim();

export function accountKind(profile) {
  const value = clean(profile?.account_type).toLowerCase();
  if (value === 'business') return 'business';
  if (value === 'individual' || value === 'personal') return 'personal';
  return '';
}

export function memberName(profile, fallback = 'Marketplace member') {
  return clean(profile?.shop_name) || clean(profile?.username) || clean(fallback) || 'Marketplace member';
}

export function accountLabel(profile) {
  const kind = accountKind(profile);
  if (kind === 'business') return 'Business account';
  if (kind === 'personal') return 'Personal account';
  return '';
}

export function memberAvatar(profile) {
  return clean(profile?.avatar_path);
}
