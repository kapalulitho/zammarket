import test from 'node:test';
import assert from 'node:assert/strict';
import {categoryInfo, accountInfo, moreGroups, moreSections, infoFor, taglineFor, labelFor, detailFor} from '../src/lib/categoryInfo.js';
import {marketplaceSections} from '../src/lib/marketplaceCategories.js';

test('every marketplace section has customer-facing copy and a real destination', () => {
  for (const [label, page] of marketplaceSections) {
    const info = categoryInfo[page];
    assert.ok(info, `missing copy for ${page}`);
    assert.equal(info.page, page);
    assert.ok(info.label.length >= 3, `${page} needs a label`);
    assert.ok(info.short.length >= 30, `${page} needs a useful short description`);
    assert.ok(info.detail.length >= 80, `${page} needs a full description`);
    assert.ok(info.actions.length >= 2, `${page} needs described actions`);
    assert.ok(info.cta.length >= 4, `${page} needs a call to action`);
    assert.ok(info.icon, `${page} needs an icon`);
    assert.ok(label.length > 0);
  }
});

test('category copy never exposes development language', () => {
  const all = [...Object.values(categoryInfo), ...Object.values(accountInfo)];
  for (const info of all) {
    const text = [info.label, info.short, info.detail, info.cta, ...(info.actions || [])].join(' ');
    assert.doesNotMatch(text, /\bbackend\b|\bsetup required\b|\blocal preview\b|\bmigration\b|\bpreview mode\b/i, text);
  }
});

test('More groups explain every destination once and stay reachable', () => {
  const seen = new Set();
  for (const group of moreGroups) {
    assert.ok(group.title && group.note, 'each group needs a title and a note');
    assert.ok(group.items.length > 0, `${group.title} must not be empty`);
    for (const item of group.items) {
      assert.ok(item, `missing item in ${group.title}`);
      assert.ok(item.page && item.icon && item.cta, `${item.label} is incomplete`);
      assert.ok(item.short.length >= 20, `${item.label} needs an explanation`);
      assert.ok(!seen.has(item.page), `${item.page} is listed twice`);
      seen.add(item.page);
    }
  }
  for (const page of ['Messages', 'Saved', 'Safety', 'Directory']) {
    assert.ok(seen.has(page), `${page} should appear in More`);
  }
});

test('copy lookups fall back safely for unknown pages', () => {
  assert.equal(infoFor('NotAPage'), null);
  assert.equal(taglineFor('NotAPage'), '');
  assert.equal(detailFor('NotAPage'), '');
  assert.equal(labelFor('NotAPage'), 'NotAPage');
  assert.equal(labelFor('Explore'), 'Products');
  assert.equal(taglineFor('Jobs'), categoryInfo.Jobs.short);
});

test('the compact More launcher lists every service once with a short label', () => {
  const pages = new Set();
  for (const group of moreSections) {
    assert.ok(group.title, 'each launcher group needs a title');
    assert.ok(group.items.length >= 2, `${group.title} needs tappable destinations`);
    for (const item of group.items) {
      assert.ok(item.page && item.icon && item.label, `${item.page} is incomplete`);
      assert.ok(item.label.length <= 14, `${item.label} should stay short on a phone`);
      assert.ok(!pages.has(item.page), `${item.page} is listed twice`);
      pages.add(item.page);
    }
  }
  for (const page of ['Jobs', 'Learning', 'Agriculture', 'Property', 'Delivery', 'Events', 'Food', 'Stays', 'Services', 'Logistics', 'Digital']) {
    assert.ok(pages.has(page), `${page} should appear in More`);
  }
});
