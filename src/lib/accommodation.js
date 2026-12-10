import { money } from './listings.js';

// Plain-language choices for a person letting one house or one room. The
// advanced records (units, bookings, tasks, staff) stay optional and are only
// loaded when an owner turns advanced management on.
export const accommodationTypes = [
  { value: 'entire_house', label: 'Entire house', summary: 'The whole house is let as one place.' },
  { value: 'apartment', label: 'Apartment', summary: 'A self-contained flat or apartment.' },
  { value: 'holiday_home', label: 'Holiday home', summary: 'A furnished home for short stays.' },
  { value: 'cottage', label: 'Cottage', summary: 'A small house or garden cottage.' },
  { value: 'bedroom', label: 'Bedroom', summary: 'One private bedroom within a home.' },
  { value: 'spare_room', label: 'Spare room', summary: 'A simple room in a lived-in home.' },
  { value: 'shared_space', label: 'Shared space', summary: 'A shared room, lounge or communal space.' },
  { value: 'other', label: 'Other place', summary: 'Another straightforward accommodation arrangement.' },
];

export const pricePeriods = [
  { value: 'night', label: 'per night' },
  { value: 'week', label: 'per week' },
  { value: 'month', label: 'per month' },
  { value: 'total', label: 'total price' },
];

export const availabilityModes = [
  { value: 'always', label: 'Available now' },
  { value: 'dates', label: 'Available from a date' },
  { value: 'contact', label: 'Contact the host for availability' },
];

export const contactMethods = [
  { value: 'message', label: 'ZamNexus messages' },
  { value: 'whatsapp', label: 'WhatsApp' },
  { value: 'phone', label: 'Phone call' },
  { value: 'email', label: 'Email' },
];

export const facilityOptions = [
  'Wi-Fi', 'Kitchen', 'Secure parking', 'Air conditioning', 'Hot water',
  'Washing machine', 'Backup power', 'Swimming pool', 'Garden', 'Furnished',
  'En-suite bathroom', 'Television', 'Workspace', 'Pets allowed',
];

const typeLabels = new Map(accommodationTypes.map(item => [item.value, item.label]));
const periodLabels = new Map(pricePeriods.map(item => [item.value, item.label]));
const availabilityLabels = new Map(availabilityModes.map(item => [item.value, item.label]));
const contactLabels = new Map(contactMethods.map(item => [item.value, item.label]));

export function accommodationTypeLabel(value) {
  return typeLabels.get(value) || 'Accommodation';
}

const unitTypeLabels = new Map([
  ['room', 'Room'], ['suite', 'Suite'], ['apartment', 'Apartment'],
  ['bed', 'Bed'], ['whole_property', 'Whole property'], ['pitch', 'Pitch'],
]);

export function unitTypeLabel(value) {
  return unitTypeLabels.get(value) || 'Unit';
}

export function pricePeriodLabel(value) {
  return periodLabels.get(value) || 'per night';
}

export function availabilityLabel(value) {
  return availabilityLabels.get(value) || 'Contact the host';
}

export function contactMethodLabel(value) {
  return contactLabels.get(value) || 'ZamNexus messages';
}

export function stayPath(slug) {
  const clean = String(slug || '').trim();
  if (!/^[a-z0-9][a-z0-9-]{2,79}$/.test(clean)) return '/stays';
  return `/stay/${clean}`;
}

export function stayPriceLabel(stay) {
  const amount = Number(stay?.price);
  if (!Number.isFinite(amount)) return 'Ask the host';
  return `${money(amount)} ${pricePeriodLabel(stay?.price_period)}`;
}

export function stayPlace(stay) {
  return [stay?.area, stay?.city, stay?.province].filter(Boolean).join(', ') || 'Location not provided';
}

export function stayCapacity(stay) {
  const guests = Number(stay?.capacity_guests) || 1;
  const bedrooms = Number(stay?.bedrooms) || 0;
  return `${guests} guest${guests === 1 ? '' : 's'}${bedrooms ? ` · ${bedrooms} bedroom${bedrooms === 1 ? '' : 's'}` : ''}`;
}

export function stayAvailabilityLabel(stay) {
  if (stay?.availability_mode === 'dates' && stay?.available_from) {
    return `Available from ${stay.available_from}`;
  }
  return availabilityLabel(stay?.availability_mode);
}

export function emptyStay() {
  return {
    title: '',
    property_type: 'entire_house',
    description: '',
    province: '',
    city: '',
    area: '',
    price: '',
    price_period: 'night',
    capacity_guests: 1,
    bedrooms: 0,
    beds: 0,
    bathrooms: 0,
    facilities: [],
    photos: [],
    availability_mode: 'contact',
    available_from: '',
    minimum_stay: 1,
    contact_method: 'message',
    advanced_enabled: false,
  };
}

function wholeNumber(value, min, max, label) {
  const number = Number(value);
  if (!Number.isInteger(number) || number < min || number > max) {
    throw new Error(`${label} must be a whole number between ${min} and ${max}.`);
  }
  return number;
}

// Turns the simple editor form into the exact payload the staging function
// validates. The server remains the authority; this just gives fast, friendly
// messages before a round trip.
export function stayInput(values, existing = null, photos = []) {
  const title = String(values.title ?? '').trim();
  if (title.length < 3 || title.length > 140) throw new Error('Give the place a title between 3 and 140 characters.');

  const propertyType = String(values.property_type ?? '').trim();
  if (!accommodationTypes.some(item => item.value === propertyType)) throw new Error('Choose an accommodation type.');

  const description = String(values.description ?? '').trim();
  if (description.length < 20 || description.length > 6000) {
    throw new Error('Describe the place in 20 to 6,000 characters.');
  }

  const city = String(values.city ?? '').trim();
  if (city.length < 2 || city.length > 120) throw new Error('Enter the town or city.');

  const price = Number(values.price);
  if (!String(values.price ?? '').trim() || !Number.isFinite(price) || price < 0) {
    throw new Error('Enter a valid price.');
  }

  const pricePeriod = String(values.price_period ?? 'night');
  if (!pricePeriods.some(item => item.value === pricePeriod)) throw new Error('Choose a price period.');

  const availabilityMode = String(values.availability_mode ?? 'contact');
  if (!availabilityModes.some(item => item.value === availabilityMode)) throw new Error('Choose an availability arrangement.');

  const contactMethod = String(values.contact_method ?? 'message');
  if (!contactMethods.some(item => item.value === contactMethod)) throw new Error('Choose a contact method.');

  const availableFrom = availabilityMode === 'dates' ? String(values.available_from ?? '').trim() : '';
  if (availabilityMode === 'dates' && !/^\d{4}-\d{2}-\d{2}$/.test(availableFrom)) {
    throw new Error('Choose the first available date.');
  }

  const cleanPhotos = [...new Set((Array.isArray(photos) ? photos : []).filter(url => /^https:\/\/[^\s<>"]+$/i.test(String(url))))].slice(0, 12);
  if (String(values.status ?? 'draft') === 'published' && cleanPhotos.length === 0) {
    throw new Error('Add at least one photo before publishing.');
  }

  return {
    id: existing?.id || null,
    organisation_id: String(values.organisation_id ?? '').trim() || null,
    title,
    property_type: propertyType,
    description,
    province: String(values.province ?? '').trim().slice(0, 80),
    city,
    area: String(values.area ?? '').trim().slice(0, 120),
    price,
    price_period: pricePeriod,
    capacity_guests: wholeNumber(values.capacity_guests ?? 1, 1, 50, 'Guest capacity'),
    bedrooms: wholeNumber(values.bedrooms ?? 0, 0, 50, 'Bedrooms'),
    beds: wholeNumber(values.beds ?? 0, 0, 100, 'Beds'),
    bathrooms: wholeNumber(values.bathrooms ?? 0, 0, 50, 'Bathrooms'),
    facilities: [...new Set((Array.isArray(values.facilities) ? values.facilities : [values.facilities]).filter(Boolean).map(item => String(item).trim()).filter(Boolean))].slice(0, 30),
    photos: cleanPhotos,
    availability_mode: availabilityMode,
    available_from: availableFrom || null,
    minimum_stay: wholeNumber(values.minimum_stay ?? 1, 1, 365, 'Minimum stay'),
    contact_method: contactMethod,
    advanced_enabled: values.advanced_enabled === true || values.advanced_enabled === 'on',
    status: ['draft', 'published', 'paused'].includes(String(values.status ?? '')) ? String(values.status) : 'draft',
  };
}

export function stayError(error) {
  if (!error) return 'The change could not be confirmed. Refresh before retrying.';
  if (error.code === '42501') return error.message || 'This action is not permitted for this account.';
  if (error.code === '28000') return 'Sign in again before saving this place.';
  if (error.code === '22023') return error.message || 'Check the details and try again.';
  return error.message || 'The change could not be confirmed. Refresh before retrying.';
}
