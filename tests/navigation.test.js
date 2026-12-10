import test from 'node:test';
import assert from 'node:assert/strict';
import {pageFromPath} from '../src/lib/routes.js';

test('the retired categories address resolves to the single Explore page', () => {
  assert.equal(pageFromPath('/categories'), 'Explore');
  assert.equal(pageFromPath('/explore'), 'Explore');
});
