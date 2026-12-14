// The public business choices that decide which workspace tools appear.
// These are deliberately separate from `kind`, which only says whether the
// account is a shop, a workplace or a personal seller.
export const serviceTypes = [
  {key: 'shop', label: 'Shop', summary: 'Sell products and manage orders.'},
  {key: 'restaurant', label: 'Restaurant & food', summary: 'Manage a menu, food orders and opening details.'},
  {key: 'accommodation', label: 'Accommodation', summary: 'Manage rooms, availability and guest enquiries.'},
  {key: 'services', label: 'Professional services', summary: 'Offer services and respond to enquiries.'},
  {key: 'other', label: 'Other business', summary: 'A simple business profile and inbox.'},
];

const byKey = new Map(serviceTypes.map((type) => [type.key, type]));

export function serviceTypeByKey(key) {
  return byKey.get(key) ?? null;
}

export function serviceTypeLabel(value, fallback = 'Business') {
  return byKey.get(String(value ?? '').trim())?.label ?? fallback;
}

// Existing records have no service_type yet. Their account kind gives a safe
// starting dashboard that the owner can change in Edit details.
export function defaultServiceType(kind) {
  if (kind === 'small_business') return 'shop';
  if (kind === 'company') return 'services';
  return '';
}

export function serviceTypeForOrg(row) {
  const stored = String(row?.service_type ?? '').trim();
  if (byKey.has(stored)) return stored;
  return defaultServiceType(row?.kind);
}
