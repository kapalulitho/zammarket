import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import {
  SITE_URL,
  DEFAULT_TITLE,
  STATIC_PUBLIC_ROUTES,
  routeMetadata,
  productMetadata,
  stayMetadata,
  storefrontMetadata,
  publicSitemapEntries,
  buildSitemapXml,
  buildRobotsTxt,
  absoluteUrl,
  cleanDescription,
} from '../src/lib/seo.js';
import { escapeHtml, renderPageHtml } from '../scripts/generate-seo-pages.mjs';

test('public pages have unique titles, descriptions and self-canonical URLs', () => {
  const routes = STATIC_PUBLIC_ROUTES.map(route => routeMetadata(route.path));
  const canonicals = routes.map(meta => meta.canonical);
  assert.equal(new Set(canonicals).size, canonicals.length);
  for (const meta of routes) {
    assert.equal(meta.robots, 'index,follow');
    assert.ok(meta.title.length > 10);
    assert.ok(meta.description.length >= 30);
    assert.match(meta.canonical, new RegExp(`^${SITE_URL.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}/`));
  }
  const home = routeMetadata('/');
  assert.equal(home.title, DEFAULT_TITLE);
  assert.equal(home.canonical, `${SITE_URL}/`);
  assert.equal(routeMetadata('/home').canonical, `${SITE_URL}/`);
  assert.equal(routeMetadata('/explore').canonical, absoluteUrl('/explore'));
  assert.equal(routeMetadata('/explore').robots, 'index,follow');
});

test('private, retired and unknown routes are kept out of the index', () => {
  for (const path of ['/control', '/admin', '/signin', '/account', '/messages', '/workspace', '/cart', '/orders', '/my-listings', '/seller', '/food-operations', '/not-a-real-page']) {
    const meta = routeMetadata(path);
    assert.equal(meta.robots, 'noindex,nofollow', `${path} should be noindex`);
  }
  const categories = routeMetadata('/categories');
  assert.equal(categories.canonical, absoluteUrl('/explore'));
  assert.equal(categories.robots, 'noindex,follow');
  const invalidProduct = routeMetadata('/home', '?product=../bad');
  assert.equal(invalidProduct.robots, 'noindex,nofollow');
});

test('product pages get unique metadata and valid Product structured data', () => {
  const active = productMetadata({
    id: 'listing_123',
    title: 'Refurbished HP Laptop',
    description: 'Fast laptop with charger and bag.',
    price: 4500,
    category: 'Electronics',
    location: 'Lusaka, Zambia',
    image_urls: '["https://example.test/laptop.jpg"]',
    status: 'active',
  });
  assert.match(active.title, /Refurbished HP Laptop/);
  assert.match(active.title, /ZMW 4,500/);
  assert.equal(active.canonical, absoluteUrl('/home?product=listing_123'));
  assert.equal(active.robots, 'index,follow');
  assert.equal(active.type, 'product');
  assert.equal(active.image, 'https://example.test/laptop.jpg');
  assert.equal(active.jsonLd['@type'], 'Product');
  assert.equal(active.jsonLd.offers.priceCurrency, 'ZMW');
  assert.equal(active.jsonLd.offers.price, '4500.00');
  assert.equal(active.jsonLd.offers.availability, 'https://schema.org/InStock');

  const sold = productMetadata({ id: 'sold-1', title: 'Old phone', price: '250', status: 'sold' });
  assert.equal(sold.jsonLd.offers.availability, 'https://schema.org/OutOfStock');
  assert.equal(productMetadata({ id: 'bad id' }).canonical, absoluteUrl('/explore'));
});

test('stay and storefront pages build their own canonical metadata', () => {
  const stay = stayMetadata({ title: 'Garden Lodge', description: 'Quiet rooms near the city centre.', city: 'Lusaka', area: 'Kabulonga', province: 'Lusaka', photos: ['https://example.test/stay.jpg'], price: 650 }, 'garden-lodge');
  assert.equal(stay.title, 'Garden Lodge — Kabulonga, Lusaka, Lusaka | ZamNexus');
  assert.equal(stay.canonical, absoluteUrl('/stay/garden-lodge'));
  assert.equal(stay.robots, 'index,follow');
  assert.equal(stay.jsonLd['@type'], 'LodgingBusiness');
  assert.equal(stay.jsonLd.address.addressLocality, 'Lusaka');
  assert.equal(stay.image, 'https://example.test/stay.jpg');

  const store = storefrontMetadata({ business_name: 'Kaps Tools', tagline: 'Quality tools in Lusaka.', business_location: 'Lusaka', cover_url: 'https://example.test/shop.jpg' }, 'kaps-tools');
  assert.equal(store.title, 'Kaps Tools — Lusaka | ZamNexus');
  assert.equal(store.canonical, absoluteUrl('/store/kaps-tools'));
  assert.equal(store.robots, 'index,follow');
  assert.equal(store.jsonLd['@type'], 'Store');
  assert.equal(store.jsonLd.address.streetAddress, 'Lusaka');
});

test('sitemap and robots include public pages and exclude private routes', () => {
  const entries = publicSitemapEntries();
  const locs = entries.map(entry => entry.loc);
  assert.ok(locs.includes(`${SITE_URL}/`));
  assert.ok(locs.includes(`${SITE_URL}/explore`));
  assert.ok(!locs.includes(`${SITE_URL}/home`));
  for (const privatePath of ['/control', '/signin', '/messages', '/account']) {
    assert.ok(!locs.some(loc => loc.includes(privatePath)), `${privatePath} must not be in the sitemap`);
  }
  const xml = buildSitemapXml([
    { loc: 'https://example.test/home?product=1&x=2', lastmod: '2026-12-19T00:00:00Z' },
  ]);
  assert.match(xml, /<loc>https:\/\/example\.test\/home\?product=1&amp;x=2<\/loc>/);
  assert.match(xml, /<lastmod>2026-12-19T00:00:00Z<\/lastmod>/);

  const robots = buildRobotsTxt();
  assert.match(robots, /^Allow: \/$/m);
  assert.match(robots, /^Disallow: \/control$/m);
  assert.match(robots, /^Disallow: \/\*-operations$/m);
  assert.match(robots, new RegExp(`^Sitemap: ${SITE_URL.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}/sitemap\\.xml$`, 'm'));
});

test('static HTML prerender updates head tags safely', async () => {
  const template = await readFile(new URL('../index.html', import.meta.url), 'utf8');
  const meta = routeMetadata('/explore');
  const html = renderPageHtml(template, meta);
  assert.match(html, new RegExp(`<title>${meta.title.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}</title>`));
  assert.match(html, new RegExp(`<link rel="canonical" href="${meta.canonical.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}" />`));
  assert.match(html, /<meta name="description" content="[^"]*phones/i);
  assert.match(html, new RegExp(`<meta property="og:url" content="${meta.canonical.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}" />`));
  assert.match(html, /<meta property="og:image:alt" content="[^"]*" \/>/);
  assert.match(html, /id="zammarket-structured-data"/);
  assert.match(html, /"@type":"WebSite"/);
  assert.equal((html.match(/<title>/g) || []).length, 1);
  assert.equal((html.match(/rel="canonical"/g) || []).length, 1);
  assert.equal(escapeHtml('<script>&"'), '&lt;script&gt;&amp;&quot;');
});

test('descriptions are trimmed to a safe search snippet length', () => {
  const long = 'word '.repeat(80);
  const short = cleanDescription(long, 158);
  assert.ok(short.length <= 158);
  assert.ok(short.endsWith('…'));
});
