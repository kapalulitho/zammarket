// Storefronts reuse the business record and the existing products. Nothing here
// duplicates a product or allows arbitrary code: a storefront is a template,
// an approved colour combination and an ordered list of typed sections.
import { shoppingCategoryLabel } from './marketplaceCategories.js';

export const storefrontTemplates = [
  {
    value: 'fashion',
    label: 'Fashion',
    summary: 'A lookbook cover, collections and featured outfits.',
    sections: ['hero', 'featured', 'collections', 'categories', 'about', 'contact'],
  },
  {
    value: 'electronics',
    label: 'Electronics',
    summary: 'Categories first, then featured devices and the full range.',
    sections: ['hero', 'categories', 'featured', 'products', 'about', 'contact'],
  },
  {
    value: 'furniture',
    label: 'Furniture',
    summary: 'Room collections with a calm, room-by-room layout.',
    sections: ['hero', 'collections', 'featured', 'about', 'contact'],
  },
  {
    value: 'grocery',
    label: 'Grocery',
    summary: 'Departments, everyday essentials and a promotion banner.',
    sections: ['hero', 'categories', 'products', 'banner', 'about', 'contact'],
  },
  {
    value: 'beauty',
    label: 'Beauty',
    summary: 'A soft cover, featured treatments and curated collections.',
    sections: ['hero', 'featured', 'collections', 'about', 'contact'],
  },
  {
    value: 'retail',
    label: 'General retail',
    summary: 'A balanced shop with featured products, categories and everything else.',
    sections: ['hero', 'featured', 'categories', 'products', 'about', 'contact'],
  },
  {
    value: 'services',
    label: 'Professional services',
    summary: 'Lead with the offer, then explain the business and how to get in touch.',
    sections: ['hero', 'featured', 'categories', 'about', 'contact'],
  },
  {
    value: 'food',
    label: 'Food',
    summary: 'Featured dishes, menu categories and a promotional banner.',
    sections: ['hero', 'featured', 'categories', 'products', 'banner', 'about', 'contact'],
  },
];

export const storefrontThemes = [
  {
    value: 'navy-gold', label: 'Midnight navy & champagne gold',
    colors: { bg: '#FFFFFF', surface: '#FFFFFF', ink: '#101C32', muted: '#718096', accent: '#C6A15B', accentInk: '#101C32', soft: '#F3F5F8' },
  },
  {
    value: 'forest-sand', label: 'Forest green & warm sand',
    colors: { bg: '#f6f3ea', surface: '#fffdf8', ink: '#1d3b2f', muted: '#6b6a5f', accent: '#2f6b4f', accentInk: '#ffffff', soft: '#e8efe7' },
  },
  {
    value: 'terracotta-cream', label: 'Terracotta & cream',
    colors: { bg: '#fbf3ec', surface: '#fffaf5', ink: '#4a2a1e', muted: '#7a6459', accent: '#b4552d', accentInk: '#ffffff', soft: '#f4e2d5' },
  },
  {
    value: 'slate-blue', label: 'Slate blue & white',
    colors: { bg: '#f1f4f7', surface: '#ffffff', ink: '#1c2a3a', muted: '#5f6b78', accent: '#2d5f8a', accentInk: '#ffffff', soft: '#e3ebf2' },
  },
  {
    value: 'rose-ivory', label: 'Rose & ivory',
    colors: { bg: '#fbf3f2', surface: '#fffafa', ink: '#3f2430', muted: '#7a6268', accent: '#a84b62', accentInk: '#ffffff', soft: '#f3e0e2' },
  },
  {
    value: 'charcoal-gold', label: 'Charcoal & soft gold',
    colors: { bg: '#f4f2ee', surface: '#ffffff', ink: '#202126', muted: '#6c6b70', accent: '#a8864f', accentInk: '#ffffff', soft: '#e9e5dc' },
  },
];

export const sectionTypes = [
  { value: 'hero', label: 'Welcome banner' },
  { value: 'featured', label: 'Featured products' },
  { value: 'collections', label: 'Collections' },
  { value: 'categories', label: 'Categories' },
  { value: 'banner', label: 'Promotion banner' },
  { value: 'about', label: 'About the business' },
  { value: 'contact', label: 'Contact and location' },
  { value: 'products', label: 'All products' },
];

const templateByValue = new Map(storefrontTemplates.map(item => [item.value, item]));
const themeByValue = new Map(storefrontThemes.map(item => [item.value, item]));
const sectionLabelByValue = new Map(sectionTypes.map(item => [item.value, item.label]));

const defaultTitles = {
  hero: 'Welcome',
  featured: 'Featured this week',
  collections: 'Shop by collection',
  categories: 'Shop by category',
  banner: 'A special offer',
  about: 'About us',
  contact: 'Visit or contact us',
  products: 'Everything in store',
};

export function templateFor(value) {
  return templateByValue.get(value) || templateByValue.get('retail');
}

export function themeFor(value) {
  return themeByValue.get(value) || themeByValue.get('navy-gold');
}

export function sectionLabel(value) {
  return sectionLabelByValue.get(value) || 'Section';
}

export function themeStyle(themeValue) {
  const colors = themeFor(themeValue).colors;
  return {
    '--sf-bg': colors.bg,
    '--sf-surface': colors.surface,
    '--sf-ink': colors.ink,
    '--sf-muted': colors.muted,
    '--sf-accent': colors.accent,
    '--sf-accent-ink': colors.accentInk,
    '--sf-soft': colors.soft,
  };
}

export function storefrontPath(slug) {
  const clean = String(slug || '').trim();
  if (!/^[a-z0-9][a-z0-9-]{2,79}$/.test(clean)) return '/shops';
  return `/store/${clean}`;
}

function sectionId(index) {
  return `section-${Date.now().toString(36)}-${index}`;
}

// The editor only accepts plain words. Removing tag-like sequences here keeps
// the stored configuration readable and means a section can never smuggle
// markup if another surface renders it later. React already escapes text.
function plainText(value, max) {
  return String(value ?? '')
    .replace(/<[a-zA-Z/!][^>]*>/g, '')
    .replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/g, '')
    .trim()
    .slice(0, max);
}

export function makeSection(type, title = '') {
  return {
    id: sectionId(Math.floor(Math.random() * 1000)),
    type: sectionTypes.some(item => item.value === type) ? type : 'about',
    title: String(title || defaultTitles[type] || '').slice(0, 120),
    body: '',
    image_url: '',
  };
}

export function defaultSections(templateValue) {
  return templateFor(templateValue).sections.map(type => makeSection(type, defaultTitles[type] || ''));
}

export function cleanSections(sections) {
  if (!Array.isArray(sections)) return [];
  return sections.slice(0, 12).map((section, index) => {
    const type = sectionTypes.some(item => item.value === section?.type) ? section.type : 'about';
    return {
      id: String(section?.id || sectionId(index)).replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 40) || sectionId(index),
      type,
      title: plainText(section?.title, 120),
      body: plainText(section?.body, 600),
      image_url: /^https:\/\/[^\s<>"]+$/i.test(String(section?.image_url || '')) ? String(section.image_url).slice(0, 1200) : '',
      collection_slug: String(section?.collection_slug || '').trim().slice(0, 60),
    };
  });
}

export function cleanStorefrontPayload(draft) {
  const template = templateFor(draft?.template).value;
  const theme = themeFor(draft?.theme).value;
  return {
    id: draft?.id || null,
    organisation_id: draft?.organisation_id || null,
    slug: String(draft?.slug || '').trim().toLowerCase().replace(/[^a-z0-9-]/g, '-').slice(0, 80),
    template,
    theme,
    tagline: plainText(draft?.tagline, 160),
    about: plainText(draft?.about, 3000),
    logo_url: /^https:\/\/[^\s<>"]+$/i.test(String(draft?.logo_url || '')) ? String(draft.logo_url).slice(0, 1200) : null,
    cover_url: /^https:\/\/[^\s<>"]+$/i.test(String(draft?.cover_url || '')) ? String(draft.cover_url).slice(0, 1200) : null,
    sections: cleanSections(draft?.sections),
    featured_listing_ids: [...new Set((Array.isArray(draft?.featured_listing_ids) ? draft.featured_listing_ids : []).map(String).filter(id => /^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$/.test(id)))].slice(0, 24),
    status: draft?.status === 'published' ? 'published' : 'draft',
  };
}

export function newStorefrontDraft(business) {
  const template = business?.kind === 'company' ? 'services' : 'retail';
  return {
    id: null,
    organisation_id: business?.id || null,
    slug: '',
    template,
    theme: 'navy-gold',
    tagline: '',
    about: '',
    logo_url: '',
    cover_url: '',
    sections: defaultSections(template),
    featured_listing_ids: [],
    status: 'draft',
  };
}

export function draftFromRow(row) {
  if (!row) return null;
  return {
    id: row.id,
    organisation_id: row.organisation_id,
    slug: row.slug,
    template: templateFor(row.template).value,
    theme: themeFor(row.theme).value,
    tagline: row.tagline || '',
    about: row.about || '',
    logo_url: row.logo_url || '',
    cover_url: row.cover_url || '',
    sections: cleanSections(row.sections),
    featured_listing_ids: Array.isArray(row.featured_listing_ids) ? row.featured_listing_ids : [],
    status: row.status === 'published' ? 'published' : 'draft',
    published_at: row.published_at || null,
  };
}

export function storefrontCategories(products) {
  return [...new Set((Array.isArray(products) ? products : []).map(item => shoppingCategoryLabel(item?.category)).filter(Boolean))].slice(0, 18);
}

export function storefrontProductIds(storefront, collections = []) {
  const ids = new Set((storefront?.featured_listing_ids || []).map(String));
  for (const collection of collections) {
    for (const id of collection?.listing_ids || []) ids.add(String(id));
  }
  return [...ids].slice(0, 96);
}
