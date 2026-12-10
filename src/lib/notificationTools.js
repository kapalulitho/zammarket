// Maps a notification's module to the page that can act on it. A notification
// may carry an explicit page; that always wins.
export const operationalNotificationPages = {
  account: 'Safety',
  support: 'Safety',
  safety: 'Safety',
  business: 'Business',
  listings: 'My Listings',
  finance: 'History',
  shopping: 'Order Centre',
  food: 'Food Operations',
  delivery: 'Delivery Operations',
  stay: 'Accommodation Operations',
  event: 'Event Operations',
  job: 'Job Operations',
  property: 'Property Operations',
  logistics: 'Logistics Operations',
  learning: 'Learning Operations',
  agriculture: 'Agriculture Operations',
  service: 'Service Operations',
  digital: 'Digital Operations',
  revenue: 'Revenue Operations'
};

function pageOf(row, fallback) {
  return row.page || (Object.hasOwn(operationalNotificationPages, row.module) ? operationalNotificationPages[row.module] : fallback);
}

// Supports both call shapes:
//   notificationRows(rows, userId)                     — one notification table
//   notificationRows(legacy, operational, userId)      — legacy + operational merge
export function notificationRows(legacyOrRows, operationalOrUserId, maybeUserId) {
  const merged = Array.isArray(operationalOrUserId);
  const legacy = merged ? legacyOrRows : [];
  const operational = merged ? operationalOrUserId : [];
  const userId = merged ? maybeUserId : operationalOrUserId;
  if (!userId) return [];

  return [
    ...legacy.map(row => ({...row, source: 'legacy', page: pageOf(row, 'Enquiries')})),
    ...operational.map(row => ({...row, source: 'operational', page: pageOf(row, 'History')})),
    ...(merged ? [] : legacyOrRows.map(row => ({...row, source: 'notification', page: pageOf(row, 'Notifications')})))
  ]
    .filter(row => row.recipient_id === userId)
    .sort((a, b) => String(b.created_at || '').localeCompare(String(a.created_at || '')));
}
