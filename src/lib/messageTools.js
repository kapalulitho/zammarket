export function filterConversations(rows,search='',names={}){const terms=search.trim().toLowerCase().split(/\s+/).filter(Boolean);return rows.filter(row=>{const haystack=[row.listing_title,row.party_name,row.shop_name,row.username,names[row.id]].map(value=>String(value||'').toLowerCase()).join(' ');return terms.every(term=>haystack.includes(term));});}
export function messageText(value){const text=String(value??'').trim();if(!text||text.length>4000)throw new Error('Enter a message of 1–4,000 characters.');return text;}
export const sellerReplySuggestions=['Thanks for your interest. This item is still available.','Which town are you in, and when would you like to collect?','Please check the photos and description, and let me know what you would like to clarify.'];

// Presentation helpers for the inbox and thread. Every date is rendered in
// Zambia time, so a message sent at 23:30 in Lusaka never shows the next day.
const TZ = 'Africa/Lusaka';
const dayKeyFormatter = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, year: 'numeric', month: '2-digit', day: '2-digit' });
const clockFormatter = new Intl.DateTimeFormat('en-GB', { timeZone: TZ, hour: '2-digit', minute: '2-digit', hour12: false });
const shortDayFormatter = new Intl.DateTimeFormat('en-GB', { timeZone: TZ, day: 'numeric', month: 'short' });
const longDayFormatter = new Intl.DateTimeFormat('en-GB', { timeZone: TZ, day: 'numeric', month: 'short', year: 'numeric' });
const weekdayFormatter = new Intl.DateTimeFormat('en-GB', { timeZone: TZ, weekday: 'short' });
const yearFormatter = new Intl.DateTimeFormat('en-GB', { timeZone: TZ, year: 'numeric' });

const asDate = value => {
  if (value === null || value === undefined || value === '') return null;
  const date = value instanceof Date ? value : new Date(value);
  return Number.isNaN(date.getTime()) ? null : date;
};

export function localDayKey(value) {
  const date = asDate(value);
  return date ? dayKeyFormatter.format(date) : '';
}

export function clockTime(value) {
  const date = asDate(value);
  return date ? clockFormatter.format(date) : '';
}

// Today / Yesterday / a short date, with the year only when it is not this one.
export function dayLabel(value, now = new Date()) {
  const date = asDate(value);
  const current = asDate(now);
  if (!date || !current) return '';
  const key = localDayKey(date);
  if (key === localDayKey(current)) return 'Today';
  if (key === localDayKey(new Date(current.getTime() - 86400000))) return 'Yesterday';
  return yearFormatter.format(date) === yearFormatter.format(current)
    ? shortDayFormatter.format(date)
    : longDayFormatter.format(date);
}

// Compact time for the conversation list: time today, Yesterday, weekday within
// the last week, then a calendar date.
export function conversationTime(value, now = new Date()) {
  const date = asDate(value);
  const current = asDate(now);
  if (!date || !current) return '';
  const key = localDayKey(date);
  if (key === localDayKey(current)) return clockTime(date);
  if (key === localDayKey(new Date(current.getTime() - 86400000))) return 'Yesterday';
  const age = current.getTime() - date.getTime();
  if (age >= 0 && age < 6 * 86400000) return weekdayFormatter.format(date);
  return yearFormatter.format(date) === yearFormatter.format(current)
    ? shortDayFormatter.format(date)
    : longDayFormatter.format(date);
}

export function messagePreview(row, userId) {
  if (!row) return '';
  const text = String(row.body ?? '').replace(/\s+/g, ' ').trim();
  if (!text) return '';
  return (row.sender_id === userId ? 'You: ' : '') + text;
}

// Newest activity first: the last message when one is known, otherwise the
// conversation's own timestamp. Rows with no usable date sink to the bottom.
export function orderConversations(rows, latest = {}) {
  const stamp = row => {
    const value = latest[row.id]?.created_at || row.created_at || '';
    const date = new Date(value);
    return Number.isNaN(date.getTime()) ? 0 : date.getTime();
  };
  return [...(rows ?? [])].sort((a, b) => stamp(b) - stamp(a));
}
