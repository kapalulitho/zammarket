// Build-time technical SEO for the static Cloudflare Pages deployment:
// - writes a route-specific HTML shell for each public page so crawlers get
//   the right title, description, canonical URL and structured data without
//   needing to execute JavaScript;
// - writes sitemap.xml with static public routes plus currently published
//   product/stay/storefront URLs when the production REST endpoint answers;
// - writes robots.txt using the configured site URL.
import { readFile, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import {
  SITE_URL,
  STATIC_PUBLIC_ROUTES,
  routeMetadata,
  buildSitemapXml,
  buildRobotsTxt,
  publicSitemapEntries,
  absoluteUrl,
} from '../src/lib/seo.js';

const PRODUCTION_SUPABASE_URL = 'https://tznbkieczyxwpyhpxeui.supabase.co';
const PRODUCTION_SUPABASE_KEY = 'sb_publishable_05jgqWu7iWoWJfWvKeL_Mw_1nCmV7UJ';
const PRODUCT_ID_RE = /^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$/;
const SLUG_RE = /^[a-z0-9][a-z0-9-]{2,79}$/;

export function escapeHtml(value) {
  return String(value ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function escapeRegExp(value) {
  return String(value).replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

function replaceOrInsertMeta(html, attr, key, content, extraAttrs = new Set([attr])) {
  if (!content) return html;
  const existing = new RegExp(`<meta\\s+${escapeRegExp(attr)}="${escapeRegExp(key)}"[^>]*>`, 'i');
  const typeAttr = extraAttrs.has('property') ? 'property' : extraAttrs.has('name') ? 'name' : attr;
  const tag = `<meta ${typeAttr}="${escapeHtml(key)}" content="${escapeHtml(content)}" />`;
  if (existing.test(html)) return html.replace(existing, tag);
  return html.replace('</head>', `    ${tag}\n  </head>`);
}

function upsertMeta(html, attr, key, content) {
  return replaceOrInsertMeta(html, attr, key, content, new Set([attr]));
}

export function renderPageHtml(template, meta) {
  let html = template;
  html = html.replace(/<title>[\s\S]*?<\/title>/i, `<title>${escapeHtml(meta.title)}</title>`);

  const canonicalPattern = /<link\s+rel="canonical"[^>]*>/i;
  const canonicalTag = `<link rel="canonical" href="${escapeHtml(meta.canonical)}" />`;
  html = canonicalPattern.test(html)
    ? html.replace(canonicalPattern, canonicalTag)
    : html.replace('</head>', `    ${canonicalTag}\n  </head>`);

  html = upsertMeta(html, 'name', 'description', meta.description);
  html = upsertMeta(html, 'name', 'robots', meta.robots);
  html = upsertMeta(html, 'property', 'og:type', meta.type || 'website');
  html = upsertMeta(html, 'property', 'og:site_name', 'ZamNexus');
  html = upsertMeta(html, 'property', 'og:locale', 'en_ZM');
  html = upsertMeta(html, 'property', 'og:url', meta.canonical);
  html = upsertMeta(html, 'property', 'og:title', meta.title);
  html = upsertMeta(html, 'property', 'og:description', meta.description);
  html = upsertMeta(html, 'property', 'og:image', meta.image);
  html = upsertMeta(html, 'property', 'og:image:alt', meta.imageAlt);
  html = upsertMeta(html, 'name', 'twitter:card', 'summary_large_image');
  html = upsertMeta(html, 'name', 'twitter:title', meta.title);
  html = upsertMeta(html, 'name', 'twitter:description', meta.description);
  html = upsertMeta(html, 'name', 'twitter:image', meta.image);
  html = upsertMeta(html, 'name', 'twitter:image:alt', meta.imageAlt);

  const jsonLd = JSON.stringify(meta.jsonLd).replace(/</g, '\\u003c');
  const jsonLdPattern = /<script\s+type="application\/ld\+json"\s+id="zammarket-structured-data">[\s\S]*?<\/script>/i;
  const jsonLdTag = `<script type="application/ld+json" id="zammarket-structured-data">${jsonLd}</script>`;
  html = jsonLdPattern.test(html)
    ? html.replace(jsonLdPattern, jsonLdTag)
    : html.replace('</head>', `    ${jsonLdTag}\n  </head>`);
  return html;
}

async function fetchSupabaseRows(path) {
  const base = (process.env.VITE_SUPABASE_URL || PRODUCTION_SUPABASE_URL).replace(/\/+$/, '');
  const key = process.env.VITE_SUPABASE_ANON_KEY || process.env.VITE_SUPABASE_PUBLISHABLE_KEY || PRODUCTION_SUPABASE_KEY;
  try {
    const response = await fetch(`${base}/rest/v1/${path}`, {
      headers: { apikey: key, Authorization: `Bearer ${key}` },
      signal: AbortSignal.timeout(8000),
    });
    if (!response.ok) return [];
    const data = await response.json();
    return Array.isArray(data) ? data : [];
  } catch {
    return [];
  }
}

async function dynamicSitemapEntries() {
  const [listings, stays, storefronts] = await Promise.all([
    fetchSupabaseRows('marketplace_listings?select=id,created_at&deleted_at=is.null&status=eq.active&order=created_at.desc&limit=1000'),
    fetchSupabaseRows('public_accommodation_listings?select=slug&limit=500'),
    fetchSupabaseRows('public_storefronts?select=slug&limit=500'),
  ]);
  const entries = [];
  for (const row of listings) {
    const id = String(row?.id || '');
    if (!PRODUCT_ID_RE.test(id)) continue;
    entries.push({
      loc: absoluteUrl(`/home?product=${encodeURIComponent(id)}`),
      ...(row.created_at ? { lastmod: String(row.created_at) } : {}),
      changefreq: 'weekly',
      priority: '0.6',
    });
  }
  for (const row of stays) {
    const slug = String(row?.slug || '').toLowerCase();
    if (!SLUG_RE.test(slug)) continue;
    entries.push({ loc: absoluteUrl(`/stay/${slug}`), changefreq: 'weekly', priority: '0.6' });
  }
  for (const row of storefronts) {
    const slug = String(row?.slug || '').toLowerCase();
    if (!SLUG_RE.test(slug)) continue;
    entries.push({ loc: absoluteUrl(`/store/${slug}`), changefreq: 'weekly', priority: '0.6' });
  }
  return entries;
}

export async function buildSeoPages(root = process.cwd()) {
  const distDir = resolve(root, 'dist');
  const template = await readFile(resolve(distDir, 'index.html'), 'utf8');

  for (const route of STATIC_PUBLIC_ROUTES) {
    if (!route.path.startsWith('/') || route.path === '/') continue;
    const meta = routeMetadata(route.path);
    const html = renderPageHtml(template, meta);
    await writeFile(resolve(distDir, `${route.path.slice(1)}.html`), html, 'utf8');
  }

  const dynamicEntries = await dynamicSitemapEntries();
  const sitemap = buildSitemapXml([...publicSitemapEntries(), ...dynamicEntries]);
  await writeFile(resolve(distDir, 'sitemap.xml'), sitemap, 'utf8');
  await writeFile(resolve(distDir, 'robots.txt'), buildRobotsTxt(), 'utf8');

  console.log(`SEO pages generated for ${STATIC_PUBLIC_ROUTES.length} public routes (${SITE_URL}); sitemap entries: ${publicSitemapEntries().length + dynamicEntries.length}`);
}

if (process.argv[1] && pathToFileURL(resolve(process.argv[1])).href === import.meta.url) {
  await buildSeoPages();
}
