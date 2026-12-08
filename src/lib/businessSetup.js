// Maps the plain-language choices a person sees ("A shop", "A workplace") onto the
// three organisation kinds the database accepts. No new columns, no new tables:
// a shop is a small business, a workplace is a company, and both stay drafts until
// an administrator approves them.
export const businessTypes = [
  {
    key: 'shop',
    kind: 'small_business',
    label: 'A shop',
    cta: 'Open a shop',
    summary: 'Sell products from a named storefront: clothes, food, hardware, electronics.',
  },
  {
    key: 'workplace',
    kind: 'company',
    label: 'A workplace',
    cta: 'Create a workplace',
    summary: 'Register an office, employer, workshop, clinic or company profile.',
  },
  {
    key: 'personal',
    kind: 'personal',
    label: 'Personal seller',
    cta: 'Sell as an individual',
    summary: 'Sell under your own name without a separate business identity.',
  },
];

const byKey = new Map(businessTypes.map((type) => [type.key, type]));
const byKind = new Map(businessTypes.map((type) => [type.kind, type]));

export function businessTypeByKey(key) {
  return byKey.get(key) ?? null;
}

export function businessTypeForKind(kind) {
  return byKind.get(kind) ?? byKind.get('personal');
}

export function kindForType(key) {
  const type = byKey.get(key);
  if (!type) throw new Error('Choose what you are creating: a shop, a workplace or a personal seller.');
  return type.kind;
}

// Values posted by the form carry the plain-language type; the database needs a kind.
export function setupValues(values) {
  const type = businessTypeByKey(values?.type);
  if (!type) throw new Error('Choose what you are creating: a shop, a workplace or a personal seller.');
  return { ...values, kind: type.kind };
}

const statusText = {
  draft: 'Draft — waiting for administrator review',
  published: 'Live',
  closed: 'Closed',
};

const verificationText = {
  unverified: 'Not verified',
  pending: 'Verification under review',
  verified: 'Verified business',
  rejected: 'Verification declined',
};

export function statusLabel(status) {
  return statusText[status] ?? 'Draft — waiting for administrator review';
}

export function verificationLabel(state) {
  return verificationText[state] ?? verificationText.unverified;
}

// A record is only publicly visible when it has been approved and published.
// Nothing a person creates here goes live on its own.
export function isPublic(row) {
  return row?.status === 'published';
}
