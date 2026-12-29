const { test, expect } = require('@playwright/test');
const fs = require('fs');
const path = require('path');
const { readInfo, listFiles, REMOVED_FILE } = require('../support/common');

// Runs last (the file name sorts last): after all the clicking, every made-up file is still where it was made, except the
// files the removal test (yy-one-removal.spec.js, one per browser) moved on purpose. Those, and only those, are under
// <letter>:\_to_delete\<time>\ at their own path. Without that test, nothing was parked.
const below = (dir, p) => path.relative(dir, p).split(path.sep).join('/');

test('after all the clicking, no made-up file has moved or gone, but the one removed on purpose', async () => {
  const info = readInfo();
  const removed = fs.existsSync(REMOVED_FILE) ? JSON.parse(fs.readFileSync(REMOVED_FILE, 'utf8')) : [];
  const files = listFiles(info.fixtureDir).map(f => below(info.fixtureDir, f));
  const parked = files.filter(f => f.startsWith('_to_delete/')).map(f => f.replace(/^_to_delete\/[^/]+\//, '')).sort();
  const there = files.filter(f => !f.startsWith('_to_delete/'));
  expect(there.length, 'the other made-up files are all still there').toBe(info.fileCount - removed.length);
  expect(parked, 'only the files removed on purpose are parked').toEqual(removed.map(r => r.rel).sort());
  for (const r of removed) expect(there, 'a removed file is no longer in its place').not.toContain(r.rel);
});
