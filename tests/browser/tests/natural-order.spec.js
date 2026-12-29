const { test, expect } = require('@playwright/test');
const { openVisualCompare, showAllRows, holdStep4 } = require('../support/helpers');

// Names come in File Explorer order, whatever the case: IMG_2 before IMG_10, "Trip 9" before "Trip 10".
// The made-up photos of Pictures\Order (and its copy) and the text files of Documents\Order A and Order B are in make-fixture.ps1.
// @pending: runs once step S9 (small-fixes) is on main. Until then: npx.cmd playwright test --grep-invert @pending
const EXPECTED_PHOTOS = ['IMG_1.jpg', 'IMG_2.jpg', 'IMG_10.jpg', 'IMG_11.jpg', 'img_20.jpg', 'Trip 9.jpg', 'Trip 10.jpg'];

test.describe('names in File Explorer order @pending', () => {
  test('the photos of a folder row in Visual compare are in Explorer order', async ({ page }) => {
    const review = await openVisualCompare(page);
    await showAllRows(review);
    const row = review.locator('section.group.folder', { hasText: 'Identical folders: “Order”' }).first();
    await expect(row).toBeVisible();
    await row.locator('button.fold').click();
    await expect(row.locator('.tiles img')).toHaveCount(EXPECTED_PHOTOS.length);
    const names = (await row.locator('.tiles button.thumb').evaluateAll(b => b.map(x => x.getAttribute('aria-label')))).map(l => l.replace(/^Look at /, '').replace(/ large$/, ''));
    expect(names).toEqual(EXPECTED_PHOTOS);
  });

  test('"Duplicates found so far" sorts names in Explorer order', async ({ request }) => {
    const release = await holdStep4(request);
    try {
      const reply = await request.post('/api/live-dups', { data: { category: 'All', sort: 'name', desc: false, offset: 0, limit: 500 } });
      expect(reply.ok()).toBeTruthy();
      const names = [...(await reply.text()).matchAll(/"Name":"((?:file|File)[^"]*\.txt)"/g)].map(m => m[1]);
      expect([...new Set(names)]).toEqual(['file1.txt', 'file2.txt', 'file10.txt', 'File11.txt']);
    } finally { await release(); }
  });
});
