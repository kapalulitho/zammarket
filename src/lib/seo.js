import { categoryInfo } from './categoryInfo.js';

// One place for the public site URL, route titles/descriptions, canonical URLs,
// robots directives and structured data. The same module is used at runtime by
// the React app and at build time by scripts/generate-seo-pages.mjs.
const envSiteUrl =
  (typeof import.meta !== 'undefined' && import.meta.env?.VITE_SITE_URL) ||
  (typeof process !== 'undefined' && process.env?.VITE_SITE_URL) ||
  '';
export const SITE_URL = String(envSiteUrl || 'https://zammarket.pages.dev').replace(/\/+$/, '');
export const SITE_NAME = 'ZamNexus';
export const DEFAULT_TITLE = 'ZamNexus — Shop Local, Sell Easy.';
export const DEFAULT_DESCRIPTION = 'Shop Local, Sell Easy. Discover your next favourite find, buy and sell products, and connect with local sellers across Zambia on ZamNexus.';
export const DEFAULT_IMAGE = `${SITE_URL}/icon-512.png`;
export const DEFAULT_IMAGE_ALT = 'ZamNexus — Shop Local, Sell Easy.';

const PUBLIC_PATH_RE = /^\/?(?:home|explore|services|food|property|stays|shops|delivery|logistics|agriculture|digital-products|events|jobs|learning|campuses|directory|more|advertise|safety)$/;
const STAY_PATH_RE = /^\/stay\/[a-z0-9][a-z0-9-]{2,79}$/;
const STORE_PATH_RE = /^\/store\/[a-z0-9][a-z0-9-]{2,79}$/;
const PRODUCT_ID_RE = /^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$/;

const CATEGORY_ROUTES = {
  '/explore': ['Explore', 'Products for Sale in Zambia'],
  '/services': ['Services', 'Professional Services in Zambia'],
  '/food': ['Food', 'Food & Restaurants in Zambia'],
  '/property': ['Property', 'Property for Sale & Rent in Zambia'],
  '/stays': ['Stays', 'Accommodation & Stays in Zambia'],
  '/shops': ['Shops', 'Shops & Local Businesses in Zambia'],
  '/delivery': ['Delivery', 'Parcel Delivery in Zambia'],
  '/logistics': ['Logistics', 'Transport & Logistics in Zambia'],
  '/agriculture': ['Agriculture', 'Agriculture & Farm Produce in Zambia'],
  '/digital-products': ['Digital', 'Digital Products in Zambia'],
  '/events': ['Events', 'Events in Zambia'],
  '/jobs': ['Jobs', 'Jobs & Vacancies in Zambia'],
  '/learning': ['Learning', 'Courses, Tutors & Training in Zambia'],
  '/campuses': ['Campuses', 'Campus Shops, Food & Student Deals in Zambia'],
};

function routePage(path, title, description, options = {}) {
  return {
    path,
    title: title === DEFAULT_TITLE ? title : `${title} | ${SITE_NAME}`,
    description: cleanDescription(description),
    canonicalPath: options.canonicalPath ?? path,
    priority: options.priority ?? '0.8',
    changefreq: options.changefreq ?? 'weekly',
  };
}

export const STATIC_PUBLIC_ROUTES = [
  routePage('/', DEFAULT_TITLE, DEFAULT_DESCRIPTION, { priority: '1.0', changefreq: 'daily' }),
  ...Object.entries(CATEGORY_ROUTES).map(([path, [key, title]]) =>
    routePage(path, title, categoryInfo[key]?.detail || categoryInfo[key]?.short || DEFAULT_DESCRIPTION, {
      priority: path === '/explore' ? '0.9' : '0.7',
      changefreq: path === '/explore' ? 'daily' : 'weekly',
    })
  ),
  routePage(
    '/directory',
    'All Services & Local Businesses in Zambia',
    'Explore every part of ZamNexus: products, property, vehicles, food, jobs, events, services, learning, agriculture and more across Zambia.',
    { priority: '0.6' }
  ),
  routePage(
    '/more',
    'Explore All ZamNexus Services',
    'Browse the full ZamNexus directory of marketplace sections, business tools, community services and local opportunities in Zambia.',
    { priority: '0.5' }
  ),
  routePage(
    '/advertise',
    'Advertise on ZamNexus | Reach Local Customers',
    'Promote your products, business or listing to local customers across Zambia on ZamNexus. Learn how sponsored placements and advertising work.',
    { priority: '0.5' }
  ),
  routePage(
    '/safety',
    'Safety Tips & Reporting',
    'Shop safely on ZamNexus. Learn how to meet in public places, spot suspicious listings and report a problem to the team.',
    { priority: '0.4' }
  ),
];

const HOME_ALIAS = routePage('/home', DEFAULT_TITLE, DEFAULT_DESCRIPTION, { priority: '0.9', changefreq: 'daily' });

const STATIC_ROUTE_BY_PATH = new Map([
  ...STATIC_PUBLIC_ROUTES.map(route => [route.path, route]),
  ['/home', { ...HOME_ALIAS, canonicalPath: '/' }],
]);

export function absoluteUrl(path = '/') {
  if (/^https?:\/\//i.test(path)) return path;
  const value = String(path || '/');
  if (value === '/') return `${SITE_URL}/`;
  return `${SITE_URL}${value.startsWith('/') ? '' : '/'}${value}`;
}

export function cleanDescription(value, max = 158) {
  const text = String(value || '').replace(/\s+/g, ' ').trim();
  if (text.length <= max) return text;
  const cut = text.slice(0, max - 1);
  const lastSpace = cut.lastIndexOf(' ');
  return `${(lastSpace > 80 ? cut.slice(0, lastSpace) : cut).replace(/[.,;:!?-]+$/, '')}…`;
}

export function defaultJsonLd() {
  const organizationId = `${SITE_URL}/#organization`;
  const websiteId = `${SITE_URL}/#website`;
  return {
    '@context': 'https://schema.org',
    '@graph': [
      {
        '@type': 'Organization',
        '@id': organizationId,
        name: SITE_NAME,
        url: `${SITE_URL}/`,
        logo: {
          '@type': 'ImageObject',
          url: DEFAULT_IMAGE,
          width: 512,
          height: 512,
        },
      },
      {
        '@type': 'WebSite',
        '@id': websiteId,
        url: `${SITE_URL}/`,
        name: SITE_NAME,
        description: DEFAULT_DESCRIPTION,
        inLanguage: 'en-ZM',
        publisher: { '@id': organizationId },
      },
    ],
  };
}

function firstImage(value) {
  if (!value) return null;
  let item = value;
  if (typeof item === 'string' && item.trim().startsWith('[')) {
    try { item = JSON.parse(item); } catch { /* keep original string */ }
  }
  if (Array.isArray(item)) item = item.find(Boolean);
  if (typeof item !== 'string' || !item.trim()) return null;
  const url = item.trim();
  if (/^https?:\/\//i.test(url)) return url;
  if (url.startsWith('//')) return `https:${url}`;
  return absoluteUrl(url.startsWith('/') ? url : `/${url}`);
}

function formatZmw(value) {
  const amount = Number(value);
  if (!Number.isFinite(amount) || amount < 0) return '';
  return `ZMW ${new Intl.NumberFormat('en-ZM', { maximumFractionDigits: 2 }).format(amount)}`;
}

function baseMeta(route, pathname) {
  const canonicalPath = route.canonicalPath ?? pathname;
  return {
    title: route.title,
    description: route.description,
    canonical: absoluteUrl(canonicalPath),
    robots: 'index,follow',
    type: 'website',
    image: DEFAULT_IMAGE,
    imageAlt: DEFAULT_IMAGE_ALT,
    jsonLd: defaultJsonLd(),
    route,
  };
}

export function routeMetadata(pathname = '/', search = '') {
  const raw = String(pathname || '/');
  const clean = raw.length > 1 ? raw.replace(/\/+$/, '') : raw;
  const path = clean === '' ? '/' : clean;
  const query = new URLSearchParams(String(search || ''));
  const hasProductParam = query.has('product');
  const productId = query.get('product');

  if (path === '/home' && productId && PRODUCT_ID_RE.test(productId)) {
    const canonical = absoluteUrl(`/home?product=${encodeURIComponent(productId)}`);
    return {
      title: `Product on ${SITE_NAME} | Buy and Sell Locally in Zambia`,
      description: DEFAULT_DESCRIPTION,
      canonical,
      robots: 'index,follow',
      type: 'product',
      image: DEFAULT_IMAGE,
      imageAlt: DEFAULT_IMAGE_ALT,
      jsonLd: defaultJsonLd(),
    };
  }

  if (path === '/home' && hasProductParam) {
    return {
      title: DEFAULT_TITLE,
      description: DEFAULT_DESCRIPTION,
      canonical: absoluteUrl('/'),
      robots: 'noindex,nofollow',
      type: 'website',
      image: DEFAULT_IMAGE,
      imageAlt: DEFAULT_IMAGE_ALT,
      jsonLd: defaultJsonLd(),
    };
  }

  const staticRoute = STATIC_ROUTE_BY_PATH.get(path);
  if (staticRoute && (path === '/' || PUBLIC_PATH_RE.test(path))) {
    return baseMeta(staticRoute, path);
  }

  if (STAY_PATH_RE.test(path)) {
    return {
      title: `Stay in Zambia | ${SITE_NAME}`,
      description: 'Find hotels, lodges, guesthouses and short stays across Zambia on ZamNexus.',
      canonical: absoluteUrl(path),
      robots: 'index,follow',
      type: 'website',
      image: DEFAULT_IMAGE,
      imageAlt: DEFAULT_IMAGE_ALT,
      jsonLd: defaultJsonLd(),
    };
  }

  if (STORE_PATH_RE.test(path)) {
    return {
      title: `Shop Local in Zambia | ${SITE_NAME}`,
      description: 'Browse products and connect with local sellers on ZamNexus.',
      canonical: absoluteUrl(path),
      robots: 'index,follow',
      type: 'website',
      image: DEFAULT_IMAGE,
      imageAlt: DEFAULT_IMAGE_ALT,
      jsonLd: defaultJsonLd(),
    };
  }

  if (path === '/categories') {
    return {
      ...routeMetadata('/explore'),
      canonical: absoluteUrl('/explore'),
      robots: 'noindex,follow',
    };
  }

  // Private workspaces, authentication screens and unknown paths are never
  // indexed. They stay self-canonical so they do not dilute public pages.
  return {
    title: DEFAULT_TITLE,
    description: DEFAULT_DESCRIPTION,
    canonical: absoluteUrl(path === '/' ? '/' : path),
    robots: 'noindex,nofollow',
    type: 'website',
    image: DEFAULT_IMAGE,
    imageAlt: DEFAULT_IMAGE_ALT,
    jsonLd: defaultJsonLd(),
  };
}

export function productMetadata(product) {
  const id = product?.id == null ? '' : String(product.id);
  if (!PRODUCT_ID_RE.test(id)) return routeMetadata('/explore');

  const titleText = String(product.title || 'Product').trim() || 'Product';
  const priceLabel = formatZmw(product.price);
  const place = String(product.location || '').replace(/,\s*Zambia\s*$/i, '').trim();
  const canonical = absoluteUrl(`/home?product=${encodeURIComponent(id)}`);
  const image = firstImage(product.image_urls || product.image_url) || DEFAULT_IMAGE;
  const description = cleanDescription(
    product.description ||
    [titleText, priceLabel, product.category, place].filter(Boolean).join(' · ') ||
    `Buy ${titleText} from a local seller in Zambia on ${SITE_NAME}.`
  );
  const status = String(product.status || '').toLowerCase();
  const available = !product.deleted_at && (!status || status === 'active');
  const amount = Number(product.price);
  const validPrice = Number.isFinite(amount) && amount >= 0;

  const productLd = {
    '@context': 'https://schema.org',
    '@type': 'Product',
    name: titleText,
    description,
    url: canonical,
    image: [image],
    ...(product.category ? { category: String(product.category) } : {}),
    ...(validPrice ? {
      offers: {
        '@type': 'Offer',
        url: canonical,
        price: amount.toFixed(2),
        priceCurrency: 'ZMW',
        availability: available ? 'https://schema.org/InStock' : 'https://schema.org/OutOfStock',
      },
    } : {}),
  };

  return {
    title: `${titleText}${priceLabel ? ` — ${priceLabel}` : ''} | ${SITE_NAME}`,
    description,
    canonical,
    robots: 'index,follow',
    type: 'product',
    image,
    imageAlt: titleText,
    jsonLd: productLd,
  };
}

export function stayMetadata(stay, slug) {
  const safeSlug = String(slug || '').toLowerCase();
  if (!/^[a-z0-9][a-z0-9-]{2,79}$/.test(safeSlug)) return routeMetadata('/stays');
  const name = String(stay?.title || 'Stay in Zambia').trim() || 'Stay in Zambia';
  const place = [stay?.area, stay?.city, stay?.province].filter(Boolean).join(', ');
  const description = cleanDescription(
    stay?.description ||
    `Discover ${name}${place ? ` in ${place}` : ''} and find stays across Zambia on ${SITE_NAME}.`
  );
  const canonical = absoluteUrl(`/stay/${safeSlug}`);
  const image = firstImage(stay?.photos) || DEFAULT_IMAGE;
  const priceLabel = stay?.price != null ? formatZmw(stay.price) : '';
  const jsonLd = {
    '@context': 'https://schema.org',
    '@type': 'LodgingBusiness',
    name,
    description,
    url: canonical,
    image: [image],
    ...(stay?.city || stay?.province || place ? {
      address: {
        '@type': 'PostalAddress',
        ...(stay?.area ? { streetAddress: String(stay.area) } : {}),
        ...(stay?.city ? { addressLocality: String(stay.city) } : {}),
        ...(stay?.province ? { addressRegion: String(stay.province) } : {}),
        addressCountry: 'ZM',
      },
    } : {}),
    ...(priceLabel ? { priceRange: priceLabel } : {}),
  };
  return {
    title: `${name}${place ? ` — ${place}` : ''} | ${SITE_NAME}`,
    description,
    canonical,
    robots: 'index,follow',
    type: 'website',
    image,
    imageAlt: name,
    jsonLd,
  };
}

export function storefrontMetadata(storefront, slug) {
  const safeSlug = String(slug || '').toLowerCase();
  if (!/^[a-z0-9][a-z0-9-]{2,79}$/.test(safeSlug)) return routeMetadata('/shops');
  const name = String(storefront?.business_name || storefront?.name || 'Local shop').trim() || 'Local shop';
  const place = String(storefront?.business_location || storefront?.location || '').trim();
  const description = cleanDescription(
    storefront?.tagline ||
    storefront?.description ||
    `Browse ${name}${place ? ` in ${place}` : ''} and connect with a local seller on ${SITE_NAME}.`
  );
  const canonical = absoluteUrl(`/store/${safeSlug}`);
  const image = firstImage(storefront?.cover_url || storefront?.logo_url) || DEFAULT_IMAGE;
  const jsonLd = {
    '@context': 'https://schema.org',
    '@type': 'Store',
    name,
    description,
    url: canonical,
    image: [image],
    ...(place ? {
      address: {
        '@type': 'PostalAddress',
        streetAddress: place,
        addressCountry: 'ZM',
      },
    } : {}),
  };
  return {
    title: `${name}${place ? ` — ${place}` : ''} | ${SITE_NAME}`,
    description,
    canonical,
    robots: 'index,follow',
    type: 'website',
    image,
    imageAlt: name,
    jsonLd,
  };
}

export function buildSitemapXml(entries = []) {
  const rows = entries
    .map(entry => (typeof entry === 'string' ? { loc: entry } : entry))
    .filter(entry => entry && entry.loc)
    .map(entry => {
      const parts = [`    <loc>${xmlEscape(entry.loc)}</loc>`];
      if (entry.lastmod) parts.push(`    <lastmod>${xmlEscape(entry.lastmod)}</lastmod>`);
      if (entry.changefreq) parts.push(`    <changefreq>${xmlEscape(entry.changefreq)}</changefreq>`);
      if (entry.priority) parts.push(`    <priority>${xmlEscape(entry.priority)}</priority>`);
      return `  <url>\n${parts.join('\n')}\n  </url>`;
    });
  return [
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">',
    ...rows,
    '</urlset>',
    '',
  ].join('\n');
}

export function publicSitemapEntries() {
  return STATIC_PUBLIC_ROUTES.map(route => ({
    loc: absoluteUrl(route.canonicalPath),
    changefreq: route.changefreq,
    priority: route.priority,
  }));
}

export function buildRobotsTxt() {
  const privatePaths = [
    '/control', '/admin', '/admin-review', '/signin', '/create-account',
    '/account', '/profile', '/workspace', '/messages', '/notifications',
    '/enquiries', '/cart', '/orders', '/order-centre', '/saved', '/compare',
    '/my-listings', '/my-activity', '/history', '/post', '/inventory',
    '/promotions', '/business', '/storefront', '/seller', '/digital-library',
  ];
  return [
    'User-agent: *',
    'Allow: /',
    'Disallow: /*-operations',
    ...privatePaths.map(path => `Disallow: ${path}`),
    '',
    `Sitemap: ${SITE_URL}/sitemap.xml`,
    '',
  ].join('\n');
}

function xmlEscape(value) {
  return String(value)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

function upsertMeta(doc, keyAttr, keyValue, content) {
  if (!content) return;
  const selector = `meta[${keyAttr}="${keyValue}"]`;
  let tag = doc.head.querySelector(selector);
  if (!tag) {
    tag = doc.createElement('meta');
    tag.setAttribute(keyAttr, keyValue);
    doc.head.appendChild(tag);
  }
  tag.setAttribute('content', content);
}

function upsertLink(doc, rel, href) {
  if (!href) return;
  let tag = doc.head.querySelector(`link[rel="${rel}"]`);
  if (!tag) {
    tag = doc.createElement('link');
    tag.setAttribute('rel', rel);
    doc.head.appendChild(tag);
  }
  tag.setAttribute('href', href);
}

export function applySeo(meta) {
  if (typeof document === 'undefined' || !meta) return;
  const doc = document;
  doc.title = meta.title;
  upsertMeta(doc, 'name', 'description', meta.description);
  upsertMeta(doc, 'name', 'robots', meta.robots);
  upsertLink(doc, 'canonical', meta.canonical);
  upsertMeta(doc, 'property', 'og:type', meta.type || 'website');
  upsertMeta(doc, 'property', 'og:site_name', SITE_NAME);
  upsertMeta(doc, 'property', 'og:locale', 'en_ZM');
  upsertMeta(doc, 'property', 'og:url', meta.canonical);
  upsertMeta(doc, 'property', 'og:title', meta.title);
  upsertMeta(doc, 'property', 'og:description', meta.description);
  upsertMeta(doc, 'property', 'og:image', meta.image || DEFAULT_IMAGE);
  upsertMeta(doc, 'property', 'og:image:alt', meta.imageAlt || DEFAULT_IMAGE_ALT);
  upsertMeta(doc, 'name', 'twitter:card', 'summary_large_image');
  upsertMeta(doc, 'name', 'twitter:title', meta.title);
  upsertMeta(doc, 'name', 'twitter:description', meta.description);
  upsertMeta(doc, 'name', 'twitter:image', meta.image || DEFAULT_IMAGE);
  upsertMeta(doc, 'name', 'twitter:image:alt', meta.imageAlt || DEFAULT_IMAGE_ALT);

  let script = doc.getElementById('zammarket-structured-data');
  if (!script) {
    script = doc.createElement('script');
    script.type = 'application/ld+json';
    script.id = 'zammarket-structured-data';
    doc.head.appendChild(script);
  }
  script.textContent = JSON.stringify(meta.jsonLd || defaultJsonLd()).replace(/</g, '\\u003c');
}

export function applyRouteSeo(pathname = '/', search = '') {
  applySeo(routeMetadata(pathname, search));
}
